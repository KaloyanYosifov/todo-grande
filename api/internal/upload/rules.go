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

// queueZoneChange puts the tasks with a Google event of the user in the
// outbox when the zone changes, so that the events keep their clock time.
func queueZoneChange(ctx context.Context, tx pgx.Tx, userID, settingsID, zone string) error {
	_, err := tx.Exec(ctx,
		`INSERT INTO calendar_outbox (task_id)
		 SELECT te.task_id FROM task_events te
		 WHERE te.user_id = $1 AND EXISTS (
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
		var listID, assigneeID, createdBy *string
		// A task in a list of another user counts as missing, so the answer
		// does not tell the caller who is a member of that list.
		err := tx.QueryRow(ctx,
			`SELECT list_id::text, assignee_id::text, created_by::text FROM tasks
			 WHERE id = $1 AND list_id IN (SELECT list_id FROM list_members WHERE user_id = $2)`, op.ID, userID).
			Scan(&listID, &assigneeID, &createdBy)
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
	}
	return nil, enqueueOutbox(ctx, tx, op.ID)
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
