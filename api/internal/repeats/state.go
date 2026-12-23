package repeats

import (
	"context"
	"errors"
	"fmt"
	"slices"
	"time"

	"github.com/jackc/pgx/v5"
)

// MarkDue makes the worker run the repeat at its next run.
func MarkDue(ctx context.Context, tx pgx.Tx, repeatID string) error {
	if _, err := tx.Exec(ctx,
		`UPDATE repeat_state SET due_at = now(), attempts = 0 WHERE repeat_id = $1`, repeatID); err != nil {
		return fmt.Errorf("mark repeat due: %w", err)
	}
	return nil
}

// Refused says why Replace changed nothing. The zero value means success.
type Refused struct{ Code, Message string }

// Replacement is a new repeat that takes over the dates of an old one from a
// date on. Dates are YYYY-MM-DD, and NewEnd is empty for no end.
type Replacement struct {
	OldID, NewID, From, NewStart, NewEnd string
}

// Replace ends the old repeat on the day before From. An old repeat with
// nothing worth keeping before From stops: after_done has one open task, and
// the due dates before a due date are missed. The repeat_state row of the new
// repeat must exist.
func Replace(ctx context.Context, tx pgx.Tx, userID string, p Replacement) (Refused, error) {
	// The lock is a statement of its own, so that the next one sees what the
	// upload that held the lock before has changed.
	if _, err := tx.Exec(ctx, `SELECT 1 FROM repeats WHERE id = $1 FOR NO KEY UPDATE`, p.OldID); err != nil {
		return Refused{}, fmt.Errorf("lock replaced repeat: %w", err)
	}
	var zone *string
	var stopped, replaced bool
	err := tx.QueryRow(ctx,
		`SELECT (SELECT time_zone FROM user_settings WHERE user_id = $2), r.deleted_at IS NOT NULL,
		        EXISTS (SELECT 1 FROM repeats n WHERE n.replaces_id = r.id)
		 FROM repeats r WHERE r.id = $1 AND r.list_id IN (SELECT list_id FROM list_members WHERE user_id = $2)`,
		p.OldID, userID).Scan(&zone, &stopped, &replaced)
	if errors.Is(err, pgx.ErrNoRows) {
		return Refused{"invalid_repeat", "the repeat is not in a list of the user"}, nil
	}
	if err != nil {
		return Refused{}, fmt.Errorf("load replaced repeat: %w", err)
	}
	r, err := loadRule(ctx, tx, p.OldID)
	if err != nil {
		return Refused{}, err
	}
	overlaps := false
	if replaced {
		// Another repeat has the dates after the end already. A task that moves
		// behind the end alone is no overlap.
		overlaps = r.EndDate == nil
		if !overlaps {
			end := r.EndDate.Format(time.DateOnly)
			overlaps = p.From > end || (p.NewEnd != p.NewStart && (p.NewEnd == "" || p.NewEnd > end))
		}
	}
	if stopped || overlaps {
		return Refused{"repeat_changed", "This repeat has a newer change. Open its latest date and make your change there."}, nil
	}
	// The same lock order as the maker: the repeat, its tasks, its state.
	if err := lockOpenTasks(ctx, tx, p.OldID); err != nil {
		return Refused{}, err
	}
	if err := keepClosedDates(ctx, tx, r, p); err != nil {
		return Refused{}, err
	}
	if r.Mode == ModeAfterDone || p.From <= r.StartDate.Format(time.DateOnly) || p.From <= today(zone, time.Now()).Format(time.DateOnly) {
		_, err = tx.Exec(ctx, `UPDATE repeats SET deleted_at = now(), updated_at = now() WHERE id = $1`, p.OldID)
	} else {
		_, err = tx.Exec(ctx,
			`UPDATE repeats SET end_date = LEAST(end_date, $2::date - 1), updated_at = now() WHERE id = $1`, p.OldID, p.From)
	}
	if err != nil {
		return Refused{}, fmt.Errorf("end replaced repeat: %w", err)
	}
	return Refused{}, MarkDue(ctx, tx, p.OldID)
}

// keepClosedDates tells the new repeat which later dates of the old one were
// finished or skipped, so that they do not come back.
func keepClosedDates(ctx context.Context, tx pgx.Tx, r Rule, p Replacement) error {
	if r.Mode != ModeFixed {
		return nil
	}
	var madeUntil *time.Time
	var closed []time.Time
	if err := tx.QueryRow(ctx, `SELECT made_until, skip_dates FROM repeat_state WHERE repeat_id = $1`, p.OldID).
		Scan(&madeUntil, &closed); err != nil {
		return fmt.Errorf("load replaced state: %w", err)
	}
	if madeUntil != nil {
		rows, err := tx.Query(ctx, `SELECT repeat_date FROM tasks
			WHERE repeat_id = $1 AND done_at IS NULL AND deleted_at IS NULL`, p.OldID)
		if err != nil {
			return fmt.Errorf("load open dates: %w", err)
		}
		open, err := pgx.CollectRows(rows, pgx.RowTo[time.Time])
		if err != nil {
			return fmt.Errorf("load open dates: %w", err)
		}
		for _, d := range r.Dates() {
			if d.After(*madeUntil) {
				break
			}
			if d.Format(time.DateOnly) > p.From && !slices.ContainsFunc(open, d.Equal) {
				closed = append(closed, d)
			}
		}
	}
	if _, err := tx.Exec(ctx, `UPDATE repeat_state SET skip_dates = $2 WHERE repeat_id = $1`, p.NewID, closed); err != nil {
		return fmt.Errorf("keep closed dates: %w", err)
	}
	return nil
}

// lockOpenTasks locks the open tasks of the repeat.
func lockOpenTasks(ctx context.Context, tx pgx.Tx, repeatID string) error {
	if _, err := tx.Exec(ctx,
		`SELECT 1 FROM tasks WHERE repeat_id = $1 AND done_at IS NULL AND deleted_at IS NULL FOR UPDATE`, repeatID); err != nil {
		return fmt.Errorf("lock open tasks: %w", err)
	}
	return nil
}

// StopParts stops the parts of the repeat that came before and after it
// through changes of "this and later", if the user is a member of their lists.
func StopParts(ctx context.Context, tx pgx.Tx, userID, repeatID string) error {
	if _, err := tx.Exec(ctx,
		`WITH RECURSIVE parts AS (
		     SELECT id, replaces_id FROM repeats
		     WHERE id = $1 AND list_id IN (SELECT list_id FROM list_members WHERE user_id = $2)
		     UNION
		     SELECT r.id, r.replaces_id FROM repeats r JOIN parts p ON r.replaces_id = p.id OR r.id = p.replaces_id),
		 stopped AS (
		     UPDATE repeats SET deleted_at = now(), updated_at = now()
		     WHERE id IN (SELECT id FROM parts) AND id <> $1 AND deleted_at IS NULL
		       AND list_id IN (SELECT list_id FROM list_members WHERE user_id = $2)
		     RETURNING id)
		 UPDATE repeat_state SET due_at = now(), attempts = 0 WHERE repeat_id IN (SELECT id FROM stopped)`,
		repeatID, userID); err != nil {
		return fmt.Errorf("stop other parts: %w", err)
	}
	return nil
}

// MarkTaskDue marks the repeat of the task as due, if the user is a member of
// the list of the task.
func MarkTaskDue(ctx context.Context, tx pgx.Tx, userID, taskID string) error {
	if _, err := tx.Exec(ctx,
		`UPDATE repeat_state rs SET due_at = now(), attempts = 0 FROM tasks t
		 WHERE t.id = $2 AND t.repeat_id = rs.repeat_id
		   AND t.list_id IN (SELECT list_id FROM list_members WHERE user_id = $1)`, userID, taskID); err != nil {
		return fmt.Errorf("mark task repeat due: %w", err)
	}
	return nil
}

// NoteSkip notes the skip of an open task of a repeat and marks the repeat as
// due, if the user is a member of the list of the task. For after_done,
// skipped_on is the later of today and the date of the task.
func NoteSkip(ctx context.Context, tx pgx.Tx, userID, taskID string) error {
	return noteSkip(ctx, tx, &userID, taskID)
}

// SkipTask notes the skip of an open task of a repeat with no member check,
// and removes the task.
func SkipTask(ctx context.Context, tx pgx.Tx, taskID string) error {
	if err := noteSkip(ctx, tx, nil, taskID); err != nil {
		return err
	}
	return RemoveTask(ctx, tx, taskID)
}

// RemoveTask deletes the task, writes its tombstone and queues its calendar
// push. The tombstone makes a late change from an offline device "ignored".
func RemoveTask(ctx context.Context, tx pgx.Tx, taskID string) error {
	if _, err := tx.Exec(ctx,
		`INSERT INTO deleted_records (table_name, id, user_id)
		 SELECT 'tasks', id, created_by FROM tasks WHERE id = $1
		 ON CONFLICT (table_name, id) DO NOTHING`, taskID); err != nil {
		return fmt.Errorf("insert task tombstone: %w", err)
	}
	if _, err := tx.Exec(ctx, `INSERT INTO calendar_outbox (task_id) VALUES ($1)`, taskID); err != nil {
		return fmt.Errorf("queue removed task: %w", err)
	}
	if _, err := tx.Exec(ctx, `DELETE FROM tasks WHERE id = $1`, taskID); err != nil {
		return fmt.Errorf("delete task: %w", err)
	}
	return nil
}

// noteSkip checks the membership of the user, if userID is not nil.
func noteSkip(ctx context.Context, tx pgx.Tx, userID *string, taskID string) error {
	var repeatID, mode string
	var date *time.Time
	var zone *string
	err := tx.QueryRow(ctx,
		`SELECT r.id::text, r.mode, t.date, s.time_zone FROM tasks t
		 JOIN repeats r ON r.id = t.repeat_id
		 LEFT JOIN user_settings s ON s.user_id = r.created_by
		 WHERE t.id = $2 AND t.done_at IS NULL
		   AND ($1::uuid IS NULL OR t.list_id IN (SELECT list_id FROM list_members WHERE user_id = $1::uuid))`,
		userID, taskID).
		Scan(&repeatID, &mode, &date, &zone)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil
	}
	if err != nil {
		return fmt.Errorf("load skipped task: %w", err)
	}
	if mode != ModeAfterDone {
		return MarkDue(ctx, tx, repeatID)
	}
	skipped := today(zone, time.Now())
	if date != nil && date.After(skipped) {
		skipped = *date
	}
	if _, err := tx.Exec(ctx,
		`UPDATE repeat_state SET skipped_on = $2, due_at = now(), attempts = 0 WHERE repeat_id = $1`,
		repeatID, skipped.Format(time.DateOnly)); err != nil {
		return fmt.Errorf("note skip: %w", err)
	}
	return nil
}

// today is the day of now in the zone, as midnight UTC. A missing or unknown
// zone is UTC.
func today(zone *string, now time.Time) time.Time {
	loc := time.UTC
	if zone != nil {
		if l, err := time.LoadLocation(*zone); err == nil {
			loc = l
		}
	}
	y, m, d := now.In(loc).Date()
	return time.Date(y, m, d, 0, 0, 0, 0, time.UTC)
}
