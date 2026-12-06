package upload

import (
	"context"
	"fmt"

	"github.com/jackc/pgx/v5"
)

// enqueueOutbox adds a calendar_outbox row for the task, so that the push
// worker brings the Google events of the task up to date.
func enqueueOutbox(ctx context.Context, tx pgx.Tx, taskID string) error {
	if _, err := tx.Exec(ctx, `INSERT INTO calendar_outbox (task_id) VALUES ($1)`, taskID); err != nil {
		return fmt.Errorf("enqueue outbox: %w", err)
	}
	return nil
}
