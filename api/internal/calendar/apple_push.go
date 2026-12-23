package calendar

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"slices"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/KaloyanYosifov/todo-grande/api/internal/apple"
)

// ApplePusher sends task changes from apple_outbox to the iCloud calendars of
// the targets.
type ApplePusher struct {
	Pool     *pgxpool.Pool
	Accounts *apple.Accounts
	Logger   *slog.Logger
	// Now is the clock. Nil means time.Now.
	Now func() time.Time
	// Pushes counts the event writes, Failures the failed pushes (kind "push").
	Pushes   Counter
	Failures Counter
}

func (p *ApplePusher) now() time.Time {
	if p.Now != nil {
		return p.Now()
	}
	return time.Now()
}

// Run calls RunOnce every interval until ctx ends.
func (p *ApplePusher) Run(ctx context.Context, every time.Duration) {
	runEvery(ctx, every, p.Logger, "apple push", p.RunOnce)
}

// RunOnce pushes the tasks of the due outbox rows.
func (p *ApplePusher) RunOnce(ctx context.Context) error {
	run := &applePushRun{p: p, users: map[string]*appleUser{}}
	q := outbox{pool: p.Pool, table: "apple_outbox", now: p.now, logger: p.Logger, name: "apple", failures: p.Failures}
	return q.run(ctx, run.pushTask)
}

// appleUser is the iCloud account and the time zone of one user.
type appleUser struct {
	*apple.Account
	loc *time.Location
	// err stops the other pushes of the run for this user.
	err error
}

func loadAppleUser(ctx context.Context, pool *pgxpool.Pool, accounts *apple.Accounts, userID string) *appleUser {
	account, err := accounts.Load(ctx, userID)
	if err != nil {
		return &appleUser{err: err}
	}
	var zone string
	if err := pool.QueryRow(ctx,
		`SELECT COALESCE((SELECT time_zone FROM user_settings WHERE user_id = $1), 'UTC')`, userID).Scan(&zone); err != nil {
		return &appleUser{err: fmt.Errorf("load time zone: %w", err)}
	}
	loc, err := time.LoadLocation(zone)
	if err != nil {
		loc = time.UTC
	}
	return &appleUser{Account: account, loc: loc}
}

// appleEvent returns the event of a dated task.
func appleEvent(t Task, loc *time.Location) (apple.Event, error) {
	start, end, allDay, err := taskTimes(t, loc)
	if err != nil {
		return apple.Event{}, err
	}
	if allDay {
		start = time.Date(start.Year(), start.Month(), start.Day(), 0, 0, 0, 0, time.UTC)
		end = start.AddDate(0, 0, 1)
	}
	return apple.Event{Title: apple.CleanTitle(t.Title), Start: start, End: end, AllDay: allDay}, nil
}

type appleTaskEvent struct {
	taskID string
	userID string
	href   string
	etag   *string
	// syncedAt is the update time of the task at the last sync.
	syncedAt time.Time
}

type applePushRun struct {
	p     *ApplePusher
	users map[string]*appleUser
}

func (r *applePushRun) user(ctx context.Context, userID string) *appleUser {
	u, ok := r.users[userID]
	if !ok {
		u = loadAppleUser(ctx, r.p.Pool, r.p.Accounts, userID)
		r.users[userID] = u
	}
	return u
}

// pushTask brings the iCloud events of the task in line with the task. A
// failure for one user does not stop the others. It returns an error only
// when a later try can succeed.
func (r *applePushRun) pushTask(ctx context.Context, taskID string) error {
	task, err := loadTask(ctx, r.p.Pool, taskID)
	if err != nil {
		return err
	}
	var wanted []string
	if task != nil && !task.Deleted && task.Date != nil {
		if wanted, err = targets(ctx, r.p.Pool, "apple_status", task.ListID, task.AssigneeID); err != nil {
			return err
		}
	}
	rows, err := r.p.Pool.Query(ctx, `SELECT user_id::text, href, etag, updated_at FROM apple_task_events WHERE task_id = $1`, taskID)
	if err != nil {
		return fmt.Errorf("load task events: %w", err)
	}
	existing := map[string]*appleTaskEvent{}
	for rows.Next() {
		te := appleTaskEvent{taskID: taskID}
		if err := rows.Scan(&te.userID, &te.href, &te.etag, &te.syncedAt); err != nil {
			rows.Close()
			return err
		}
		existing[te.userID] = &te
	}
	if err := rows.Err(); err != nil {
		return err
	}

	var errs []error
	for userID, te := range existing {
		if !slices.Contains(wanted, userID) {
			errs = append(errs, r.remove(ctx, te, task))
		}
	}
	for _, userID := range wanted {
		errs = append(errs, r.upsert(ctx, task, userID, existing[userID]))
	}
	return errors.Join(errs...)
}

// failed handles an iCloud error. It returns the error when a later try can
// succeed, and permanent true when it cannot.
func (r *applePushRun) failed(ctx context.Context, u *appleUser, userID string, err error) (retry error, permanent bool) {
	var status *apple.StatusError
	switch {
	case errors.Is(err, apple.ErrRevoked):
		u.err = err
		inc(r.p.Failures, "push")
		return r.p.Accounts.SetStatus(ctx, userID, u.Account, "revoked", apple.RevokedMessage), false
	case errors.Is(err, apple.ErrConflict):
		return err, false
	case errors.Is(err, apple.ErrNotFound), errors.Is(err, apple.ErrTooLarge), errors.Is(err, apple.ErrUnreadable):
		return nil, true
	case errors.As(err, &status):
		if !status.Temporary() {
			return nil, true
		}
		if status.Status != http.StatusTooManyRequests && status.Status != http.StatusServiceUnavailable {
			// This can be a problem of one event, so the other tasks go on.
			return err, false
		}
	}
	u.err = err
	return err, false
}

// remove deletes the event of the user and the apple_task_events row. If the
// task only lost its date, a newer change of the user in Apple Calendar stays,
// and the poll brings it to the task.
func (r *applePushRun) remove(ctx context.Context, te *appleTaskEvent, task *Task) error {
	u := r.user(ctx, te.userID)
	switch {
	case errors.Is(u.err, apple.ErrRevoked):
		return nil
	case u.err != nil && !errors.Is(u.err, apple.ErrNotConnected):
		return u.err
	case u.err == nil:
		var err error
		if task != nil && !task.Deleted && task.Date == nil && te.etag != nil {
			var obj *apple.Object
			obj, err = u.Client.Get(ctx, te.href)
			switch {
			case errors.Is(err, apple.ErrNotFound):
				err = nil
			case err == nil && obj.ETag != *te.etag && obj.ModifiedAt(r.p.now()).After(task.UpdatedAt):
				return r.pollAgain(ctx, te)
			}
		}
		if err == nil {
			err = u.Client.Delete(ctx, te.href)
		}
		if err != nil {
			retry, permanent := r.failed(ctx, u, te.userID, err)
			if !permanent {
				return retry
			}
			r.p.Logger.Warn("apple delete failed", "task_id", te.taskID, "user_id", te.userID, "error", err)
			inc(r.p.Failures, "push")
		} else {
			inc(r.p.Pushes)
		}
	}
	_, err := r.p.Pool.Exec(ctx, `DELETE FROM apple_task_events WHERE task_id = $1 AND user_id = $2 AND href = $3`,
		te.taskID, te.userID, te.href)
	return err
}

// upsert writes the event of the task to the user's app calendar.
func (r *applePushRun) upsert(ctx context.Context, task *Task, userID string, te *appleTaskEvent) error {
	u := r.user(ctx, userID)
	switch {
	case errors.Is(u.err, apple.ErrRevoked), errors.Is(u.err, apple.ErrNotConnected):
		return nil
	case u.err != nil:
		return u.err
	}
	want, err := appleEvent(*task, u.loc)
	if err != nil {
		return err
	}
	fail := func(err error) error {
		retry, permanent := r.failed(ctx, u, userID, err)
		if permanent {
			return r.markError(ctx, te, err)
		}
		if _, dbErr := r.p.Pool.Exec(ctx,
			`UPDATE apple_task_events SET status = 'pending', error = NULL WHERE task_id = $1 AND user_id = $2`, task.ID, userID); dbErr != nil {
			return errors.Join(retry, dbErr)
		}
		return retry
	}

	var obj *apple.Object
	if te != nil {
		obj, err = u.Client.Get(ctx, te.href)
		switch {
		case errors.Is(err, apple.ErrNotFound) && te.etag != nil:
			if !task.UpdatedAt.After(te.syncedAt) {
				// The user deleted the event. The poll clears the date of the task.
				return r.pollAgain(ctx, te)
			}
			// The change in the app is newer. iCloud refuses the old UID now.
			te = nil
		case err != nil && !errors.Is(err, apple.ErrNotFound):
			return fail(err)
		}
	}
	if te == nil {
		te = &appleTaskEvent{taskID: task.ID, userID: userID}
		te.href, _ = apple.NewHref(u.AppCalendar, task.ID)
		if _, err := r.p.Pool.Exec(ctx,
			`INSERT INTO apple_task_events (task_id, user_id, href, updated_at) VALUES ($1, $2, $3, $4)
			 ON CONFLICT (task_id, user_id) DO UPDATE SET href = EXCLUDED.href, etag = NULL, status = 'pending', error = NULL`,
			te.taskID, te.userID, te.href, task.UpdatedAt); err != nil {
			return fmt.Errorf("store task event: %w", err)
		}
	}
	now := r.p.now()
	if obj != nil {
		if obj.Matches(want, task.ReminderMin, u.loc) {
			return r.stored(ctx, te, obj.ETag)
		}
		if te.etag != nil && *te.etag != obj.ETag && obj.ModifiedAt(now).After(task.UpdatedAt) {
			// The change in Apple Calendar is newer. The poll brings it to the task.
			return r.pollAgain(ctx, te)
		}
	}
	isNew := obj == nil
	if isNew {
		obj = apple.NewObject(te.href, apple.UIDOf(te.href))
	}
	if err := obj.Set(want, task.ReminderMin, u.loc, now); err != nil {
		return r.markError(ctx, te, err)
	}
	data, err := obj.Encode()
	if err != nil {
		return r.markError(ctx, te, err)
	}
	// With no etag, the poll does not take this write for a change of the user
	// when its answer is late or lost.
	if err := r.setETag(ctx, te, nil); err != nil {
		return err
	}
	etag, err := u.Client.Put(ctx, te.href, obj.ETag, data)
	switch {
	case errors.Is(err, apple.ErrConflict) && isNew:
		// iCloud refuses the UID of an event that it had before. The retry makes a new one.
		if _, dbErr := r.p.Pool.Exec(ctx, `DELETE FROM apple_task_events WHERE task_id = $1 AND user_id = $2 AND href = $3`,
			te.taskID, te.userID, te.href); dbErr != nil {
			return dbErr
		}
		return err
	case errors.Is(err, apple.ErrConflict):
		// The user changed the event after the read. The retry compares the two changes.
		return errors.Join(err, r.setETag(ctx, te, te.etag))
	case err != nil:
		if apple.Refused(err) {
			// The event is as before, so the poll and the retry must see a change of the user.
			if dbErr := r.setETag(ctx, te, te.etag); dbErr != nil {
				return errors.Join(err, dbErr)
			}
		}
		return fail(err)
	}
	inc(r.p.Pushes)
	return r.stored(ctx, te, etag)
}

func (r *applePushRun) setETag(ctx context.Context, te *appleTaskEvent, etag *string) error {
	if _, err := r.p.Pool.Exec(ctx,
		`UPDATE apple_task_events SET etag = $4 WHERE task_id = $1 AND user_id = $2 AND href = $3`,
		te.taskID, te.userID, te.href, etag); err != nil {
		return fmt.Errorf("store etag: %w", err)
	}
	return nil
}

// pollAgain makes the next poll read the app calendar of the user, also when
// an earlier poll saw its last change.
func (r *applePushRun) pollAgain(ctx context.Context, te *appleTaskEvent) error {
	_, err := r.p.Pool.Exec(ctx,
		`DELETE FROM calendar_cursors WHERE calendar_id IN (
		     SELECT id FROM calendars WHERE user_id = $1 AND provider = 'apple' AND is_app_calendar)`, te.userID)
	return err
}

// stored marks the event as in line with the task.
func (r *applePushRun) stored(ctx context.Context, te *appleTaskEvent, etag string) error {
	_, err := r.p.Pool.Exec(ctx,
		`UPDATE apple_task_events SET etag = $4, status = 'ok', error = NULL,
		     updated_at = GREATEST(updated_at, COALESCE((SELECT updated_at FROM tasks WHERE id = $1), now()))
		 WHERE task_id = $1 AND user_id = $2 AND href = $3`, te.taskID, te.userID, te.href, etag)
	if err != nil {
		return fmt.Errorf("store task event: %w", err)
	}
	return nil
}

// markError stores a push error that a retry cannot fix.
func (r *applePushRun) markError(ctx context.Context, te *appleTaskEvent, cause error) error {
	inc(r.p.Failures, "push")
	_, err := r.p.Pool.Exec(ctx,
		`UPDATE apple_task_events SET status = 'error', error = $4,
		     updated_at = GREATEST(updated_at, COALESCE((SELECT updated_at FROM tasks WHERE id = $1), now()))
		 WHERE task_id = $1 AND user_id = $2 AND href = $3`, te.taskID, te.userID, te.href, cause.Error())
	if err != nil {
		return fmt.Errorf("store push error: %w", err)
	}
	return nil
}
