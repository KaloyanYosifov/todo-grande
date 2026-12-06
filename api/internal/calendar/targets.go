package calendar

import (
	"context"
	"fmt"

	"github.com/jackc/pgx/v5"
)

// Querier runs a query. Both *pgxpool.Pool and pgx.Tx are Queriers.
type Querier interface {
	Query(ctx context.Context, sql string, args ...any) (pgx.Rows, error)
}

// Targets returns the users whose Google calendar gets the event of a task:
// the assignee, or with no assignee each member of the list. Only users with
// Google status ok count.
func Targets(ctx context.Context, q Querier, listID string, assigneeID *string) ([]string, error) {
	var rows pgx.Rows
	var err error
	if assigneeID != nil {
		rows, err = q.Query(ctx,
			`SELECT s.user_id::text FROM google_status s
			 JOIN list_members m ON m.user_id = s.user_id AND m.list_id = $1
			 WHERE s.user_id = $2 AND s.status = 'ok'`, listID, *assigneeID)
	} else {
		rows, err = q.Query(ctx,
			`SELECT s.user_id::text FROM google_status s
			 JOIN list_members m ON m.user_id = s.user_id AND m.list_id = $1
			 WHERE s.status = 'ok'`, listID)
	}
	if err != nil {
		return nil, fmt.Errorf("load targets: %w", err)
	}
	users, err := pgx.CollectRows(rows, pgx.RowTo[string])
	if err != nil {
		return nil, fmt.Errorf("load targets: %w", err)
	}
	return users, nil
}
