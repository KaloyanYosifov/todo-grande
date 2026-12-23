package calendar

import (
	"context"
	"fmt"
	"log/slog"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

const (
	// pushBatch is the most outbox rows that one run claims.
	pushBatch = 50
	// claimLease keeps a claimed row from other runs while the push works.
	claimLease = 5 * time.Minute
)

// Counter is a metrics counter. The api passes the counters of httpserver.
type Counter interface {
	Inc(values ...string)
}

// backoff returns the wait before the next try after the given number of
// failed tries: 30 s, 2 min, 10 min, then 1 h.
func backoff(attempts int) time.Duration {
	switch attempts {
	case 1:
		return 30 * time.Second
	case 2:
		return 2 * time.Minute
	case 3:
		return 10 * time.Minute
	}
	return time.Hour
}

func inc(c Counter, values ...string) {
	if c != nil {
		c.Inc(values...)
	}
}

// runEvery calls once at each interval until ctx ends.
func runEvery(ctx context.Context, every time.Duration, logger *slog.Logger, name string, once func(context.Context) error) {
	t := time.NewTicker(every)
	defer t.Stop()
	for {
		if err := once(ctx); err != nil && ctx.Err() == nil {
			logger.Error(name, "error", err)
		}
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
	}
}

// outbox is a queue table of changed tasks. Each provider has its own table.
type outbox struct {
	pool     *pgxpool.Pool
	table    string
	now      func() time.Time
	logger   *slog.Logger
	name     string
	failures Counter
}

type claim struct {
	ids      []string
	attempts int
}

// run claims up to 50 due rows and pushes their tasks. A row is
// due by the clock of the pusher or of the database, so that a new row with
// the default next_attempt_at is due at once even when the clocks differ.
func (q outbox) run(ctx context.Context, push func(ctx context.Context, taskID string) error) error {
	now := q.now()
	claims := map[string]*claim{}
	var order []string
	err := pgx.BeginFunc(ctx, q.pool, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx,
			`SELECT id::text, task_id::text, attempts FROM `+q.table+`
			 WHERE next_attempt_at <= GREATEST($1, now()) ORDER BY created_at LIMIT $2 FOR UPDATE SKIP LOCKED`, now, pushBatch)
		if err != nil {
			return err
		}
		var ids []string
		for rows.Next() {
			var id, taskID string
			var attempts int
			if err := rows.Scan(&id, &taskID, &attempts); err != nil {
				return err
			}
			c, ok := claims[taskID]
			if !ok {
				c = &claim{}
				claims[taskID] = c
				order = append(order, taskID)
			}
			c.ids = append(c.ids, id)
			c.attempts = max(c.attempts, attempts)
			ids = append(ids, id)
		}
		if err := rows.Err(); err != nil {
			return err
		}
		_, err = tx.Exec(ctx, `UPDATE `+q.table+` SET next_attempt_at = $2 WHERE id = ANY($1::uuid[])`,
			ids, now.Add(claimLease))
		return err
	})
	if err != nil {
		return fmt.Errorf("claim outbox: %w", err)
	}

	for _, taskID := range order {
		c := claims[taskID]
		if err := push(ctx, taskID); err != nil {
			if ctx.Err() != nil {
				return ctx.Err()
			}
			inc(q.failures, "push")
			q.logger.Warn(q.name+" push failed, retry later", "task_id", taskID, "error", err)
			attempts := c.attempts + 1
			if err := q.retryLater(ctx, c.ids, attempts, now.Add(backoff(attempts))); err != nil {
				return err
			}
			continue
		}
		if _, err := q.pool.Exec(ctx, `DELETE FROM `+q.table+` WHERE id = ANY($1::uuid[])`, c.ids); err != nil {
			return fmt.Errorf("delete outbox rows: %w", err)
		}
	}
	return nil
}

// retryLater keeps one outbox row of the task with the new try count.
func (q outbox) retryLater(ctx context.Context, ids []string, attempts int, next time.Time) error {
	return pgx.BeginFunc(ctx, q.pool, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `DELETE FROM `+q.table+` WHERE id = ANY($1::uuid[])`, ids[1:]); err != nil {
			return err
		}
		_, err := tx.Exec(ctx, `UPDATE `+q.table+` SET attempts = $2, next_attempt_at = $3 WHERE id = $1`,
			ids[0], attempts, next)
		return err
	})
}
