package repeats

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"slices"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

const (
	// makeBatch is the most repeats that one run handles.
	makeBatch = 50
	// windowDays is the number of days after today that get their tasks.
	windowDays = 28
	nextRun    = time.Hour

	failText = "The next dates could not be made. The server tries again."
)

// Counter is a metrics counter. The api passes the counters of httpserver.
type Counter interface {
	Inc(values ...string)
}

// Maker makes the later tasks of the due repeats.
type Maker struct {
	Pool   *pgxpool.Pool
	Logger *slog.Logger
	// Now is the clock. Nil means time.Now.
	Now      func() time.Time
	Runs     Counter
	Failures Counter
}

// Run calls RunOnce at once and then at each interval until ctx ends.
func (m *Maker) Run(ctx context.Context, every time.Duration) {
	t := time.NewTicker(every)
	defer t.Stop()
	for {
		if err := m.RunOnce(ctx); err != nil && ctx.Err() == nil {
			m.Logger.Error("repeat maker", "error", err)
		}
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
	}
}

// RunOnce handles up to 50 due repeats, each in its own transaction. A
// repeat is due by the clock of the maker or of the database.
func (m *Maker) RunOnce(ctx context.Context) error {
	now := time.Now()
	if m.Now != nil {
		now = m.Now()
	}
	rows, err := m.Pool.Query(ctx,
		`SELECT repeat_id::text FROM repeat_state WHERE due_at <= GREATEST($1, now()) ORDER BY due_at LIMIT $2`,
		now, makeBatch)
	if err != nil {
		return fmt.Errorf("load due repeats: %w", err)
	}
	ids, err := pgx.CollectRows(rows, pgx.RowTo[string])
	if err != nil {
		return fmt.Errorf("load due repeats: %w", err)
	}
	for _, id := range ids {
		err := pgx.BeginFunc(ctx, m.Pool, func(tx pgx.Tx) error { return m.makeOne(ctx, tx, id, now) })
		if err == nil {
			continue
		}
		if ctx.Err() != nil {
			return ctx.Err()
		}
		inc(m.Failures)
		m.Logger.Error("repeat failed", "repeat_id", id, "error", err)
		if err := m.fail(ctx, id, now); err != nil {
			return err
		}
	}
	inc(m.Runs)
	return nil
}

// fail stores the error text and waits 1 minute, 10 minutes and then 1 hour.
func (m *Maker) fail(ctx context.Context, id string, now time.Time) error {
	return pgx.BeginFunc(ctx, m.Pool, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx,
			`UPDATE repeat_state SET attempts = attempts + 1, due_at = $2::timestamptz + CASE attempts
				WHEN 0 THEN interval '1 minute' WHEN 1 THEN interval '10 minutes' ELSE interval '1 hour' END
			 WHERE repeat_id = $1`, id, now); err != nil {
			return fmt.Errorf("delay repeat: %w", err)
		}
		if _, err := tx.Exec(ctx, `UPDATE repeats SET error = $2 WHERE id = $1`, id, failText); err != nil {
			return fmt.Errorf("set repeat error: %w", err)
		}
		return nil
	})
}

type state struct {
	madeUntil *time.Time
	made      int
	skippedOn *time.Time
	skipDates []time.Time
}

// makeOne handles one repeat. It does nothing if another run has the lock or
// the repeat is no longer due.
func (m *Maker) makeOne(ctx context.Context, tx pgx.Tx, id string, now time.Time) error {
	// All writers lock the repeat, then its tasks, then its state. The same
	// order here prevents a deadlock when the maker removes open tasks.
	if _, err := tx.Exec(ctx, `SELECT 1 FROM repeats WHERE id = $1 FOR SHARE`, id); err != nil {
		return fmt.Errorf("lock repeat: %w", err)
	}
	if err := lockOpenTasks(ctx, tx, id); err != nil {
		return err
	}
	var st state
	err := tx.QueryRow(ctx,
		`SELECT made_until, made, skipped_on, skip_dates FROM repeat_state
		 WHERE repeat_id = $1 AND due_at <= GREATEST($2, now()) FOR UPDATE SKIP LOCKED`, id, now).
		Scan(&st.madeUntil, &st.made, &st.skippedOn, &st.skipDates)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil
	}
	if err != nil {
		return fmt.Errorf("lock repeat state: %w", err)
	}

	r, err := loadRule(ctx, tx, id)
	if err != nil {
		return err
	}
	var stopped, listDeleted, hasError bool
	var zone *string
	if err := tx.QueryRow(ctx,
		`SELECT r.deleted_at IS NOT NULL, l.deleted_at IS NOT NULL, r.error IS NOT NULL, s.time_zone
		 FROM repeats r JOIN lists l ON l.id = r.list_id
		 LEFT JOIN user_settings s ON s.user_id = r.created_by WHERE r.id = $1`, id).
		Scan(&stopped, &listDeleted, &hasError, &zone); err != nil {
		return fmt.Errorf("load repeat: %w", err)
	}

	if stopped {
		return stop(ctx, tx, id)
	}
	if r.EndDate != nil {
		if err := removeOpen(ctx, tx, id, r.EndDate); err != nil {
			return err
		}
	}
	if !listDeleted {
		today := today(zone, now)
		if r.Mode == ModeAfterDone {
			err = makeAfterDone(ctx, tx, id, r, &st, today, zone)
		} else {
			err = makeFixed(ctx, tx, id, r, &st, today)
		}
		if err != nil {
			return err
		}
	}
	if _, err := tx.Exec(ctx,
		`UPDATE repeat_state SET due_at = $2, attempts = 0, made_until = $3, made = $4 WHERE repeat_id = $1`,
		id, now.Add(nextRun), st.madeUntil, st.made); err != nil {
		return fmt.Errorf("update repeat state: %w", err)
	}
	if hasError {
		if _, err := tx.Exec(ctx, `UPDATE repeats SET error = NULL WHERE id = $1`, id); err != nil {
			return fmt.Errorf("clear repeat error: %w", err)
		}
	}
	return nil
}

// loadRule returns the rule of the repeat.
func loadRule(ctx context.Context, tx pgx.Tx, id string) (Rule, error) {
	var r Rule
	var weekdays, monthDay *int
	if err := tx.QueryRow(ctx,
		`SELECT mode, unit, every, weekdays, month_day, start_date, end_date, replaces_from,
		        assignee_id::text, turn_with_id::text FROM repeats WHERE id = $1`, id).
		Scan(&r.Mode, &r.Unit, &r.Every, &weekdays, &monthDay, &r.StartDate, &r.EndDate, &r.ReplacesFrom,
			&r.AssigneeID, &r.TurnWithID); err != nil {
		return r, fmt.Errorf("load rule: %w", err)
	}
	if weekdays != nil {
		r.Weekdays = *weekdays
	}
	if monthDay != nil {
		r.MonthDay = *monthDay
	}
	return r, nil
}

// stop removes the open tasks of a stopped repeat and its state.
func stop(ctx context.Context, tx pgx.Tx, id string) error {
	if err := removeOpen(ctx, tx, id, nil); err != nil {
		return err
	}
	if _, err := tx.Exec(ctx, `DELETE FROM repeat_state WHERE repeat_id = $1`, id); err != nil {
		return fmt.Errorf("delete repeat state: %w", err)
	}
	return nil
}

// removeOpen removes the open tasks with a repeat date after the given date,
// or all open tasks if it is nil.
func removeOpen(ctx context.Context, tx pgx.Tx, id string, after *time.Time) error {
	rows, err := tx.Query(ctx,
		`SELECT id::text FROM tasks WHERE repeat_id = $1 AND done_at IS NULL AND deleted_at IS NULL
		   AND ($2::date IS NULL OR repeat_date > $2::date)`, id, after)
	if err != nil {
		return fmt.Errorf("load open tasks: %w", err)
	}
	ids, err := pgx.CollectRows(rows, pgx.RowTo[string])
	if err != nil {
		return fmt.Errorf("load open tasks: %w", err)
	}
	for _, taskID := range ids {
		if err := RemoveTask(ctx, tx, taskID); err != nil {
			return err
		}
	}
	return nil
}

// makeFixed makes the dates of the window after made_until. With no such
// date and no open task from today on, it makes the next date of the rule.
func makeFixed(ctx context.Context, tx pgx.Tx, id string, r Rule, st *state, today time.Time) error {
	madeUntil := r.StartDate
	if st.madeUntil != nil {
		madeUntil = *st.madeUntil
	}
	end := today.AddDate(0, 0, windowDays)
	made := false
	for n, d := range r.Dates() {
		if !d.After(madeUntil) || d.Before(today) {
			continue
		}
		if d.After(end) {
			if made {
				break
			}
			var open bool
			if err := tx.QueryRow(ctx,
				`SELECT EXISTS (SELECT 1 FROM tasks WHERE repeat_id = $1 AND done_at IS NULL AND deleted_at IS NULL
				   AND repeat_date >= $2)`, id, today).Scan(&open); err != nil {
				return fmt.Errorf("find open task: %w", err)
			}
			if open {
				break
			}
		}
		if slices.ContainsFunc(st.skipDates, d.Equal) {
			continue
		}
		if err := insertTask(ctx, tx, id, d, r.AssigneeOf(n)); err != nil {
			return err
		}
		madeUntil, made = d, true
		if d.After(end) {
			break
		}
	}
	if made {
		st.madeUntil = &madeUntil
	}
	return nil
}

// makeAfterDone makes the next task when the repeat has no open task. After
// an undo, it removes the newer of two open tasks if nobody changed it.
func makeAfterDone(ctx context.Context, tx pgx.Tx, id string, r Rule, st *state, day time.Time, zone *string) error {
	type openTask struct {
		id        string
		unchanged bool
	}
	rows, err := tx.Query(ctx,
		`SELECT id::text, created_at = updated_at FROM tasks
		 WHERE repeat_id = $1 AND done_at IS NULL AND deleted_at IS NULL ORDER BY created_at DESC, repeat_date DESC`, id)
	if err != nil {
		return fmt.Errorf("load open tasks: %w", err)
	}
	open, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (openTask, error) {
		var t openTask
		err := row.Scan(&t.id, &t.unchanged)
		return t, err
	})
	if err != nil {
		return fmt.Errorf("load open tasks: %w", err)
	}
	if len(open) >= 2 && open[0].unchanged {
		st.made = max(st.made-1, 0)
		return RemoveTask(ctx, tx, open[0].id)
	}
	if len(open) > 0 {
		return nil
	}

	var lastDone *time.Time
	if err := tx.QueryRow(ctx, `SELECT max(done_at) FROM tasks WHERE repeat_id = $1`, id).Scan(&lastDone); err != nil {
		return fmt.Errorf("load last done: %w", err)
	}
	var base *time.Time
	if lastDone != nil {
		d := today(zone, *lastDone)
		base = &d
	}
	if st.skippedOn != nil && (base == nil || st.skippedOn.After(*base)) {
		base = st.skippedOn
	}
	if base == nil {
		// The first task is gone with no note of a skip.
		base = &r.StartDate
	}
	d := After(*base, r.Unit, r.Every)
	if d.Before(day) {
		d = day
	}
	for {
		var taken bool
		if err := tx.QueryRow(ctx,
			`SELECT EXISTS (SELECT 1 FROM tasks WHERE repeat_id = $1 AND repeat_date = $2)`, id, d).Scan(&taken); err != nil {
			return fmt.Errorf("find task on date: %w", err)
		}
		if !taken {
			break
		}
		d = d.AddDate(0, 0, 1)
	}
	if r.EndDate != nil && d.After(*r.EndDate) {
		return nil
	}
	st.made++
	return insertTask(ctx, tx, id, d, r.AssigneeOf(st.made))
}

// insertTask makes the task of the repeat date with the fields of the repeat
// and queues its calendar push. A date that has a task already is left as is.
func insertTask(ctx context.Context, tx pgx.Tx, id string, date time.Time, assignee *string) error {
	var taskID string
	err := tx.QueryRow(ctx,
		`INSERT INTO tasks (list_id, title, body_md, date, time, duration_min, reminder_min, assignee_id, created_by,
			repeat_id, repeat_date)
		 SELECT list_id, title, body_md, $2::date, time, duration_min, reminder_min, $3::uuid, created_by, id, $2::date
		 FROM repeats WHERE id = $1
		 ON CONFLICT (repeat_id, repeat_date) DO NOTHING RETURNING id::text`,
		id, date.Format(time.DateOnly), assignee).Scan(&taskID)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil
	}
	if err != nil {
		return fmt.Errorf("insert task: %w", err)
	}
	if _, err := tx.Exec(ctx, `INSERT INTO calendar_outbox (task_id) VALUES ($1)`, taskID); err != nil {
		return fmt.Errorf("queue new task: %w", err)
	}
	return nil
}

func inc(c Counter) {
	if c != nil {
		c.Inc()
	}
}
