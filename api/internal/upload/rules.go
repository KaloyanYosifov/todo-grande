package upload

import (
	"context"
	"errors"
	"fmt"
	"strings"

	"github.com/KaloyanYosifov/go-shares/syncupload"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

// Rules are the todo-grande rules of the upload. They run after the
// validation and the scope check, and before the write.
type Rules struct{}

func reject(code, msg string) *syncupload.Result {
	return &syncupload.Result{Status: syncupload.Rejected, Code: code, Message: msg}
}

// MapPgError keeps the generic mapping of go-shares.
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
		return checkTask(ctx, tx, op)
	case "notes":
		return checkNote(ctx, tx, userID, op)
	case "calendars":
		for k := range op.Data {
			if k != "shown" {
				return reject("forbidden_field", fmt.Sprintf("calendars does not accept field %q", k)), nil
			}
		}
	}
	return nil, nil
}

// checkList checks the owner and Inbox rules of a list.
func checkList(ctx context.Context, tx pgx.Tx, userID string, op syncupload.Op) (*syncupload.Result, error) {
	var ownerID string
	var isInbox bool
	var role *string
	err := tx.QueryRow(ctx,
		`SELECT l.owner_id::text, l.is_inbox, m.role FROM lists l
		 LEFT JOIN list_members m ON m.list_id = l.id AND m.user_id = $2
		 WHERE l.id = $1 FOR UPDATE OF l`, op.ID, userID).Scan(&ownerID, &isInbox, &role)
	exists := true
	if errors.Is(err, pgx.ErrNoRows) {
		exists = false
	} else if err != nil {
		return nil, fmt.Errorf("load list: %w", err)
	}

	switch op.Op {
	case syncupload.OpDelete:
		switch {
		case !exists:
			return nil, nil
		case role == nil:
			return reject("forbidden", "the user is not a member of the list"), nil
		case isInbox:
			return reject("inbox_protected", "an Inbox list cannot be deleted"), nil
		case *role != "owner":
			return reject("forbidden", "only the owner can delete a list"), nil
		}
		return nil, nil

	case syncupload.OpPatch:
		for _, field := range []string{"is_inbox", "owner_id"} {
			if _, ok := op.Data[field]; ok {
				return reject("forbidden_field", "a list does not accept a change of "+field), nil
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

// checkTask checks the assignee and adds an outbox row for each task op.
func checkTask(ctx context.Context, tx pgx.Tx, op syncupload.Op) (*syncupload.Result, error) {
	if op.Op != syncupload.OpDelete {
		var listID, assigneeID *string
		err := tx.QueryRow(ctx, `SELECT list_id::text, assignee_id::text FROM tasks WHERE id = $1`, op.ID).
			Scan(&listID, &assigneeID)
		if err != nil && !errors.Is(err, pgx.ErrNoRows) {
			return nil, fmt.Errorf("load task: %w", err)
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
