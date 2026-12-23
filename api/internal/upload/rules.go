package upload

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"time"

	"github.com/KaloyanYosifov/auth/syncupload"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"

	"github.com/KaloyanYosifov/todo-grande/api/internal/repeats"
)

// Rules are the todo-grande rules of the upload. They run after the
// validation and the scope check, and before the write.
type Rules struct{}

func reject(code, msg string) *syncupload.Result {
	return &syncupload.Result{Status: syncupload.Rejected, Code: code, Message: msg}
}

// MapPgError keeps the generic mapping of syncupload.
func (Rules) MapPgError(string, *pgconn.PgError) *syncupload.Result {
	return nil
}

// Check runs the rules of the table of op. op.Data has no id or timestamps
// at this point, and calendars have no user_id.
func (Rules) Check(ctx context.Context, tx pgx.Tx, userID string, op syncupload.Op) (*syncupload.Result, error) {
	switch op.Table {
	case "lists":
		return checkList(ctx, tx, userID, op)
	case "tasks":
		return checkTask(ctx, tx, userID, op)
	case "notes":
		return checkNote(ctx, tx, userID, op)
	case "repeats":
		return checkRepeat(ctx, tx, userID, op)
	case "calendars":
		for k := range op.Data {
			if k != "shown" {
				return reject("forbidden_field", fmt.Sprintf("calendars does not accept field %q", k)), nil
			}
		}
	case "user_settings":
		for k, v := range op.Data {
			switch k {
			case "week_start":
			case "time_zone":
				// The Google push reads the zone with time.LoadLocation.
				if zone, _ := v.(string); zone == "" || zone == "Local" {
					return reject("invalid_time_zone", "time_zone is not an IANA time zone"), nil
				} else if _, err := time.LoadLocation(zone); err != nil {
					return reject("invalid_time_zone", "time_zone is not an IANA time zone"), nil
				} else if err := queueZoneChange(ctx, tx, userID, op.ID, zone); err != nil {
					return nil, err
				}
			default:
				return reject("forbidden_field", fmt.Sprintf("user_settings does not accept field %q", k)), nil
			}
		}
	}
	return nil, nil
}

// queueZoneChange puts the current tasks with a calendar event of the user in
// the outbox when the zone changes, so that the events keep their clock time.
// The day before today counts as current, for the other time zones.
func queueZoneChange(ctx context.Context, tx pgx.Tx, userID, settingsID, zone string) error {
	_, err := tx.Exec(ctx,
		`INSERT INTO calendar_outbox (task_id)
		 SELECT te.task_id FROM (
		     SELECT task_id FROM task_events WHERE user_id = $1
		     UNION SELECT task_id FROM apple_task_events WHERE user_id = $1) te
		 JOIN tasks t ON t.id = te.task_id AND t.date >= CURRENT_DATE - 1
		 WHERE EXISTS (
		     SELECT 1 FROM user_settings s
		     WHERE s.id::text = $2 AND s.user_id = $1 AND s.time_zone IS DISTINCT FROM $3)`,
		userID, settingsID, zone)
	if err != nil {
		return fmt.Errorf("queue zone change: %w", err)
	}
	return nil
}

// checkList checks the owner and Inbox rules of a list.
func checkList(ctx context.Context, tx pgx.Tx, userID string, op syncupload.Op) (*syncupload.Result, error) {
	var ownerID string
	var isInbox, isDeleted bool
	var role *string
	err := tx.QueryRow(ctx,
		`SELECT l.owner_id::text, l.is_inbox, l.deleted_at IS NOT NULL, m.role FROM lists l
		 LEFT JOIN list_members m ON m.list_id = l.id AND m.user_id = $2
		 WHERE l.id = $1 FOR UPDATE OF l`, op.ID, userID).Scan(&ownerID, &isInbox, &isDeleted, &role)
	exists := true
	if errors.Is(err, pgx.ErrNoRows) {
		exists = false
	} else if err != nil {
		return nil, fmt.Errorf("load list: %w", err)
	}

	// deleteRule is the rule for a delete, and for a change of deleted_at.
	deleteRule := func() *syncupload.Result {
		switch {
		case role == nil:
			return reject("forbidden", "the user is not a member of the list")
		case isInbox:
			return reject("inbox_protected", "an Inbox list cannot be deleted")
		case *role != "owner":
			return reject("forbidden", "only the owner can delete a list")
		}
		return nil
	}

	switch op.Op {
	case syncupload.OpDelete:
		if !exists {
			return nil, nil
		}
		if res := deleteRule(); res != nil {
			return res, nil
		}
		// The tasks of the list go with it (ON DELETE CASCADE). Their outbox
		// rows let the push worker remove their Google events.
		return nil, enqueueListOutbox(ctx, tx, op.ID)

	case syncupload.OpPatch:
		for _, field := range []string{"is_inbox", "owner_id"} {
			if _, ok := op.Data[field]; ok {
				return reject("forbidden_field", "a list does not accept a change of "+field), nil
			}
		}
		if v, ok := op.Data["deleted_at"]; ok && exists {
			if res := deleteRule(); res != nil {
				return res, nil
			}
			if (v != nil) != isDeleted {
				return nil, enqueueListOutbox(ctx, tx, op.ID)
			}
		}
		return nil, nil
	}

	// PUT
	newOwner, _ := op.Data["owner_id"].(string)
	newInbox, _ := op.Data["is_inbox"].(bool)
	if exists {
		if !strings.EqualFold(newOwner, ownerID) || newInbox != isInbox {
			return reject("forbidden_field", "a list does not accept a change of owner_id or is_inbox"), nil
		}
		if v, ok := op.Data["deleted_at"]; ok && (v != nil) != isDeleted {
			if res := deleteRule(); res != nil {
				return res, nil
			}
			return nil, enqueueListOutbox(ctx, tx, op.ID)
		}
		return nil, nil
	}
	if !strings.EqualFold(newOwner, userID) {
		return reject("forbidden", "owner_id does not match the logged in user"), nil
	}
	if newInbox {
		return reject("forbidden_field", "the server creates the Inbox list"), nil
	}
	// The list_members key to lists is deferred, so the owner row can come first.
	if _, err := tx.Exec(ctx,
		`INSERT INTO list_members (list_id, user_id, role) VALUES ($1, $2, 'owner')`, op.ID, userID); err != nil {
		return nil, fmt.Errorf("add owner: %w", err)
	}
	return nil, nil
}

// checkTask checks the creator and the assignee, and adds an outbox row for
// each task op.
func checkTask(ctx context.Context, tx pgx.Tx, userID string, op syncupload.Op) (*syncupload.Result, error) {
	if op.Op != syncupload.OpDelete {
		var listID, assigneeID, createdBy, repeatID *string
		var done bool
		// A task in a list of another user counts as missing, so the answer
		// does not tell the caller who is a member of that list.
		err := tx.QueryRow(ctx,
			`SELECT list_id::text, assignee_id::text, created_by::text, repeat_id::text, done_at IS NOT NULL FROM tasks
			 WHERE id = $1 AND list_id IN (SELECT list_id FROM list_members WHERE user_id = $2)`, op.ID, userID).
			Scan(&listID, &assigneeID, &createdBy, &repeatID, &done)
		exists := err == nil
		if err != nil && !errors.Is(err, pgx.ErrNoRows) {
			return nil, fmt.Errorf("load task: %w", err)
		}
		if !exists && op.Op == syncupload.OpPatch {
			// The scoped UPDATE rejects the op.
			return nil, nil
		}
		newCreator, hasCreator := op.Data["created_by"]
		newCreatorID, _ := newCreator.(string)
		switch {
		case !exists && op.Op == syncupload.OpPut && !strings.EqualFold(newCreatorID, userID):
			return reject("forbidden", "created_by does not match the logged in user"), nil
		case exists && hasCreator && !strings.EqualFold(newCreatorID, *createdBy):
			return reject("forbidden_field", "a task does not accept a change of created_by"), nil
		}
		if v, ok := op.Data["list_id"].(string); ok {
			listID = &v
		}
		if v, ok := op.Data["assignee_id"]; ok {
			s, isString := v.(string)
			assigneeID = nil
			if isString {
				assigneeID = &s
			}
		}
		if assigneeID != nil && listID != nil {
			member, err := isMember(ctx, tx, *listID, *assigneeID)
			if err != nil {
				return nil, err
			}
			if !member {
				return reject("invalid_assignee", "the assignee is not a member of the list"), nil
			}
		}
		oldRepeat := repeatID
		newRepeat, setsRepeat := op.Data["repeat_id"]
		_, setsList := op.Data["list_id"]
		if setsRepeat {
			if newRepeat == nil && repeatID != nil {
				// The task leaves its repeat, so the repeat goes on as after a skip.
				if err := repeats.NoteSkip(ctx, tx, userID, op.ID); err != nil {
					return nil, err
				}
			}
			repeatID = nil
			if s, ok := newRepeat.(string); ok {
				repeatID = &s
			}
		}
		// A stop of the repeat removes its tasks, so all of them are in its list.
		if repeatID != nil && (setsRepeat || setsList) {
			var own bool
			if err := tx.QueryRow(ctx,
				`SELECT EXISTS (SELECT 1 FROM repeats WHERE id = $1 AND list_id = $3 AND `+memberOf("list_id", "$2")+`)`,
				*repeatID, userID, listID).Scan(&own); err != nil {
				return nil, fmt.Errorf("check repeat: %w", err)
			}
			if !own {
				return reject("invalid_repeat", "the repeat is not in the list of the task"), nil
			}
		}
		doneAt, setsDone := op.Data["done_at"]
		undo := setsDone && doneAt == nil && done
		if repeatID != nil && (setsRepeat || undo) {
			if err := leaveStoppedRepeat(ctx, tx, op, oldRepeat, *repeatID, undo); err != nil {
				return nil, err
			}
		}
		if _, ok := op.Data["done_at"]; ok {
			if err := repeats.MarkTaskDue(ctx, tx, userID, op.ID); err != nil {
				return nil, err
			}
		}
	} else if err := repeats.NoteSkip(ctx, tx, userID, op.ID); err != nil {
		// The skip runs before the write, because the DELETE removes the row.
		return nil, err
	}
	return nil, enqueueOutbox(ctx, tx, op.ID)
}

// leaveStoppedRepeat keeps an open task out of a stopped repeat, where it is
// hidden for good. An undo makes it a plain task. A late retry of an upload
// does not take it out of the newer repeat that it has now.
func leaveStoppedRepeat(ctx context.Context, tx pgx.Tx, op syncupload.Op, oldRepeat *string, repeatID string, undo bool) error {
	var stopped bool
	if err := tx.QueryRow(ctx, `SELECT deleted_at IS NOT NULL FROM repeats WHERE id = $1`, repeatID).Scan(&stopped); err != nil {
		return fmt.Errorf("load repeat of task: %w", err)
	}
	switch {
	case !stopped:
	case oldRepeat != nil && !strings.EqualFold(*oldRepeat, repeatID):
		delete(op.Data, "repeat_id")
		delete(op.Data, "repeat_date")
	case undo || oldRepeat == nil:
		op.Data["repeat_id"], op.Data["repeat_date"] = nil, nil
	}
	return nil
}

// checkRepeat checks a repeat. A saved rule never changes: a PATCH can only
// stop the repeat, and a PUT of an id that exists changes nothing.
func checkRepeat(ctx context.Context, tx pgx.Tx, userID string, op syncupload.Op) (*syncupload.Result, error) {
	if op.Op == syncupload.OpDelete {
		return reject("not_allowed", "a repeat stops with deleted_at"), nil
	}
	// The server sets error. The registry does not have the column.
	if v, ok := op.Data["error"]; ok {
		if v != nil {
			return reject("forbidden_field", "the server sets error"), nil
		}
		delete(op.Data, "error")
	}
	if op.Op == syncupload.OpPatch {
		for k, v := range op.Data {
			if k != "deleted_at" || v == nil {
				return reject("forbidden_field", fmt.Sprintf("a repeat accepts only a stop, not a change of %q", k)), nil
			}
		}
		if err := repeats.StopParts(ctx, tx, userID, op.ID); err != nil {
			return nil, err
		}
		// The scoped UPDATE rejects a repeat of another user.
		return nil, repeats.MarkDue(ctx, tx, op.ID)
	}

	var exists bool
	if err := tx.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM repeats WHERE id = $1)`, op.ID).Scan(&exists); err != nil {
		return nil, fmt.Errorf("load repeat: %w", err)
	}
	if exists {
		return &syncupload.Result{Status: syncupload.Ignored}, nil
	}
	if creator, _ := op.Data["created_by"].(string); !strings.EqualFold(creator, userID) {
		return reject("forbidden", "created_by does not match the logged in user"), nil
	}
	listID, _ := op.Data["list_id"].(string)
	assigneeID, _ := op.Data["assignee_id"].(string)
	turnWithID, _ := op.Data["turn_with_id"].(string)
	for _, personID := range []string{assigneeID, turnWithID} {
		if personID == "" {
			continue
		}
		member, err := isMember(ctx, tx, listID, personID)
		if err != nil {
			return nil, err
		}
		if !member {
			return reject("invalid_assignee", "the assignee is not a member of the list"), nil
		}
	}
	mode, _ := op.Data["mode"].(string)
	unit, _ := op.Data["unit"].(string)
	start, _ := op.Data["start_date"].(string)
	end, _ := op.Data["end_date"].(string)
	replacesID, _ := op.Data["replaces_id"].(string)
	replacesFrom, _ := op.Data["replaces_from"].(string)
	switch {
	case turnWithID != "" && (assigneeID == "" || strings.EqualFold(turnWithID, assigneeID)):
		return reject("invalid_record", "turn_with_id needs another person in assignee_id"), nil
	case mode == repeats.ModeFixed && unit == repeats.UnitWeek && op.Data["weekdays"] == nil:
		return reject("invalid_record", "a fixed weekly repeat needs weekdays"), nil
	case mode == repeats.ModeFixed && (unit == repeats.UnitMonth || unit == repeats.UnitYear) && op.Data["month_day"] == nil:
		return reject("invalid_record", "a fixed monthly or yearly repeat needs month_day"), nil
	case end != "" && end < start:
		return reject("invalid_record", "end_date is before start_date"), nil
	case (replacesID == "") != (replacesFrom == ""):
		return reject("invalid_record", "replaces_id and replaces_from belong together"), nil
	}
	// The key of repeat_state to repeats is deferred, so this row can come first.
	// A conflict is the same PUT in an upload that ran at the same time.
	tag, err := tx.Exec(ctx, `INSERT INTO repeat_state (repeat_id) VALUES ($1) ON CONFLICT (repeat_id) DO NOTHING`, op.ID)
	if err != nil {
		return nil, fmt.Errorf("add repeat state: %w", err)
	}
	if tag.RowsAffected() == 0 {
		return &syncupload.Result{Status: syncupload.Ignored}, nil
	}
	if replacesID != "" {
		// In one op, so that the old repeat goes on if the new one is rejected.
		refused, err := repeats.Replace(ctx, tx, userID, repeats.Replacement{
			OldID: replacesID, NewID: op.ID, From: replacesFrom, NewStart: start, NewEnd: end})
		if err != nil {
			return nil, err
		}
		if refused.Code != "" {
			return reject(refused.Code, refused.Message), nil
		}
	}
	return nil, nil
}

// enqueueListOutbox adds an outbox row for each dated task of the list. The
// push worker then removes the Google events of the tasks of a deleted list,
// or adds them back when the list comes back.
func enqueueListOutbox(ctx context.Context, tx pgx.Tx, listID string) error {
	if _, err := tx.Exec(ctx,
		`INSERT INTO calendar_outbox (task_id)
		 SELECT id FROM tasks WHERE list_id = $1 AND date IS NOT NULL`, listID); err != nil {
		return fmt.Errorf("enqueue outbox: %w", err)
	}
	return nil
}
