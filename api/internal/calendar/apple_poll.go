package calendar

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"slices"
	"sync"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/KaloyanYosifov/todo-grande/api/internal/apple"
	"github.com/KaloyanYosifov/todo-grande/api/internal/repeats"
)

const (
	// applePollTimeout is the longest poll of one user.
	applePollTimeout = 2 * time.Minute

	appleRetryMessage = "iCloud did not answer correctly. The app tries again in a few minutes."
)

// ApplePoller reads the iCloud calendars of each connected user. Changes of
// task events go back to the tasks, and the events of shown calendars go to
// calendar_events.
type ApplePoller struct {
	Pool     *pgxpool.Pool
	Accounts *apple.Accounts
	Logger   *slog.Logger
	// Now is the clock. Nil means time.Now.
	Now func() time.Time
	// Failures counts the failed polls (kind "poll").
	Failures Counter

	// running has one lock per user, so that the loop and sync-now do not poll
	// the same user together.
	running sync.Map
}

func (p *ApplePoller) now() time.Time {
	if p.Now != nil {
		return p.Now()
	}
	return time.Now()
}

// Run calls RunOnce every interval until ctx ends.
func (p *ApplePoller) Run(ctx context.Context, every time.Duration) {
	runEvery(ctx, every, p.Logger, "apple poll", p.RunOnce)
}

// RunOnce polls each user with Apple status ok, one user at a time.
func (p *ApplePoller) RunOnce(ctx context.Context) error {
	rows, err := p.Pool.Query(ctx, `SELECT user_id::text FROM apple_status WHERE status = 'ok' ORDER BY user_id`)
	if err != nil {
		return fmt.Errorf("load users: %w", err)
	}
	users, err := pgx.CollectRows(rows, pgx.RowTo[string])
	if err != nil {
		return fmt.Errorf("load users: %w", err)
	}
	for _, userID := range users {
		if err := p.PollUser(ctx, userID); err != nil && ctx.Err() != nil {
			return ctx.Err()
		}
	}
	return nil
}

// errCalendarGone means that the app calendar is not in iCloud.
var errCalendarGone = errors.New("the app calendar is not in iCloud")

// PollUser polls the calendars of one user. A refused password or a deleted
// app calendar stops the sync until the user connects again. After another
// error the next poll tries again.
func (p *ApplePoller) PollUser(ctx context.Context, userID string) error {
	lock, _ := p.running.LoadOrStore(userID, &sync.Mutex{})
	if !lock.(*sync.Mutex).TryLock() {
		return nil
	}
	defer lock.(*sync.Mutex).Unlock()

	pollCtx, cancel := context.WithTimeout(ctx, applePollTimeout)
	defer cancel()
	u := loadAppleUser(pollCtx, p.Pool, p.Accounts, userID)
	if errors.Is(u.err, apple.ErrRevoked) {
		return nil
	}
	err := u.err
	if err == nil {
		err = p.pollUser(pollCtx, u, userID)
	}
	if ctx.Err() != nil {
		// The caller stopped the poll. That is no failure of iCloud.
		return ctx.Err()
	}
	switch {
	case err == nil:
		if _, err := p.Pool.Exec(ctx,
			`UPDATE apple_status SET last_synced_at = $2, error = NULL WHERE user_id = $1 AND status = 'ok'`, userID, p.now()); err != nil {
			return err
		}
		return p.sendWaiting(ctx, userID)
	case errors.Is(err, apple.ErrNotConnected):
		return nil
	case errors.Is(err, apple.ErrRevoked):
		inc(p.Failures, "poll")
		return p.Accounts.SetStatus(ctx, userID, u.Account, "revoked", apple.RevokedMessage)
	case errors.Is(err, errCalendarGone):
		inc(p.Failures, "poll")
		return p.Accounts.SetStatus(ctx, userID, u.Account, "error", apple.CalendarGoneMessage)
	}
	inc(p.Failures, "poll")
	p.Logger.Warn("apple poll failed", "user_id", userID, "error", err)
	if _, dbErr := p.Pool.Exec(context.WithoutCancel(ctx),
		`UPDATE apple_status SET error = $2 WHERE user_id = $1 AND status = 'ok'`, userID, appleRetryMessage); dbErr != nil {
		return errors.Join(err, dbErr)
	}
	return err
}

// sendWaiting makes the failed pushes of the user's tasks due, because iCloud
// answers again.
func (p *ApplePoller) sendWaiting(ctx context.Context, userID string) error {
	_, err := p.Pool.Exec(ctx,
		`UPDATE apple_outbox o SET next_attempt_at = now()
		 WHERE o.attempts > 0 AND o.next_attempt_at > now() AND EXISTS (
		     SELECT 1 FROM tasks t JOIN list_members m ON m.list_id = t.list_id AND m.user_id = $1
		     WHERE t.id = o.task_id)`, userID)
	if err != nil {
		return fmt.Errorf("send waiting pushes: %w", err)
	}
	return nil
}

type applePollCalendar struct {
	id     string
	href   string
	shown  bool
	isApp  bool
	cursor string
}

func (p *ApplePoller) pollUser(ctx context.Context, u *appleUser, userID string) error {
	remote, err := u.Client.Calendars(ctx, u.Home)
	if err != nil {
		return fmt.Errorf("list calendars: %w", err)
	}
	tags := map[string]string{}
	for _, c := range remote {
		tags[c.Href] = c.Tag
	}
	if _, ok := tags[u.AppCalendar]; !ok {
		exists, err := u.Client.CalendarExists(ctx, u.AppCalendar)
		switch {
		case err != nil:
			return fmt.Errorf("find app calendar: %w", err)
		case !exists:
			return errCalendarGone
		}
		// The list is not complete, so it must not delete calendars.
		return errors.New("the calendar list has no app calendar")
	}

	var cals []applePollCalendar
	err = pgx.BeginFunc(ctx, p.Pool, func(tx pgx.Tx) error {
		// A disconnect or a new connection during the poll wins.
		if err := p.Accounts.Lock(ctx, tx, userID, u.Account); err != nil {
			return err
		}
		if err := apple.StoreCalendars(ctx, tx, userID, remote, u.AppCalendar); err != nil {
			return err
		}
		rows, err := tx.Query(ctx,
			`SELECT c.id::text, c.google_calendar_id, c.shown, c.is_app_calendar, COALESCE(k.sync_token, '')
			 FROM calendars c LEFT JOIN calendar_cursors k ON k.calendar_id = c.id
			 WHERE c.user_id = $1 AND c.provider = 'apple' ORDER BY c.is_app_calendar DESC, c.google_calendar_id`, userID)
		if err != nil {
			return err
		}
		cals, err = pgx.CollectRows(rows, func(r pgx.CollectableRow) (applePollCalendar, error) {
			var c applePollCalendar
			return c, r.Scan(&c.id, &c.href, &c.shown, &c.isApp, &c.cursor)
		})
		return err
	})
	if err != nil {
		return fmt.Errorf("store calendars: %w", err)
	}

	// One calendar that fails does not stop the others.
	var errs []error
	for _, c := range cals {
		err := p.pollCalendar(ctx, u, userID, c, tags[c.href])
		if errors.Is(err, apple.ErrRevoked) || ctx.Err() != nil {
			return err
		}
		errs = append(errs, err)
	}
	return errors.Join(errs...)
}

func (p *ApplePoller) pollCalendar(ctx context.Context, u *appleUser, userID string, c applePollCalendar, tag string) error {
	if !c.shown && !c.isApp {
		return pgx.BeginFunc(ctx, p.Pool, func(tx pgx.Tx) error { return dropEvents(ctx, tx, c.id) })
	}
	// The day is part of the cursor, so that the time range moves each day.
	cursor := tag + "|" + p.now().UTC().Format(time.DateOnly)
	if tag != "" && cursor == c.cursor {
		return nil
	}
	var err error
	if c.isApp {
		err = p.pollTasks(ctx, u, userID)
	} else {
		err = p.pollEvents(ctx, u, userID, c)
	}
	if err != nil {
		return err
	}
	_, err = p.Pool.Exec(ctx,
		`INSERT INTO calendar_cursors (calendar_id, sync_token) SELECT id, $2 FROM calendars WHERE id = $1
		 ON CONFLICT (calendar_id) DO UPDATE SET sync_token = EXCLUDED.sync_token`, c.id, cursor)
	return err
}

// pollEvents brings calendar_events in line with a shown calendar. It writes
// only rows that changed, because each write goes to the devices.
func (p *ApplePoller) pollEvents(ctx context.Context, u *appleUser, userID string, c applePollCalendar) error {
	now := p.now()
	objects, err := u.Client.Events(ctx, c.href, now.Add(-pollBack), now.Add(pollAhead))
	if err != nil {
		return fmt.Errorf("read calendar: %w", err)
	}
	return pgx.BeginFunc(ctx, p.Pool, func(tx pgx.Tx) error {
		keep := []string{}
		for _, obj := range objects {
			for _, ev := range obj.Instances(u.loc) {
				id := obj.Href
				if ev.Instance != "" {
					id += "#" + ev.Instance
				}
				keep = append(keep, id)
				if _, err := tx.Exec(ctx,
					`INSERT INTO calendar_events (user_id, calendar_id, google_event_id, title, start_at, end_at, all_day, location)
					 VALUES ($1, $2, $3, $4, $5, $6, $7, NULLIF($8, ''))
					 ON CONFLICT (calendar_id, google_event_id) DO UPDATE SET title = EXCLUDED.title, start_at = EXCLUDED.start_at,
					     end_at = EXCLUDED.end_at, all_day = EXCLUDED.all_day, location = EXCLUDED.location
					 WHERE (calendar_events.title, calendar_events.start_at, calendar_events.end_at, calendar_events.all_day,
					        calendar_events.location)
					     IS DISTINCT FROM (EXCLUDED.title, EXCLUDED.start_at, EXCLUDED.end_at, EXCLUDED.all_day, EXCLUDED.location)`,
					userID, c.id, id, ev.Title, ev.Start, ev.End, ev.AllDay, ev.Location); err != nil {
					return fmt.Errorf("store calendar event: %w", err)
				}
			}
		}
		_, err := tx.Exec(ctx, `DELETE FROM calendar_events WHERE calendar_id = $1 AND google_event_id <> ALL($2)`, c.id, keep)
		return err
	})
}

// pollTasks finds the task events that changed or are gone in the app
// calendar, and brings the changes to the tasks.
func (p *ApplePoller) pollTasks(ctx context.Context, u *appleUser, userID string) error {
	// The rows load before the list, so an event that a push makes in between
	// does not look deleted. Events of another connection are not in this list.
	rows, err := p.Pool.Query(ctx,
		`SELECT task_id::text, user_id::text, href, etag, updated_at FROM apple_task_events
		 WHERE user_id = $1 AND etag IS NOT NULL AND starts_with(href, $2)`, userID, u.AppCalendar)
	if err != nil {
		return fmt.Errorf("load task events: %w", err)
	}
	known, err := pgx.CollectRows(rows, func(r pgx.CollectableRow) (appleTaskEvent, error) {
		var te appleTaskEvent
		return te, r.Scan(&te.taskID, &te.userID, &te.href, &te.etag, &te.syncedAt)
	})
	if err != nil {
		return fmt.Errorf("load task events: %w", err)
	}
	etags, err := u.Client.ETags(ctx, u.AppCalendar)
	if err != nil {
		return fmt.Errorf("list task events: %w", err)
	}
	// One event that fails does not stop the others.
	var errs []error
	for _, te := range known {
		if etags[te.href] == *te.etag {
			continue
		}
		// This read also confirms a delete. A list that is not complete must not
		// clear the date of a task.
		obj, err := u.Client.Get(ctx, te.href)
		switch {
		case errors.Is(err, apple.ErrNotFound):
			err = p.applyDelete(ctx, te)
		case err == nil:
			err = p.applyChange(ctx, u.loc, te, obj)
		}
		if errors.Is(err, apple.ErrRevoked) || ctx.Err() != nil {
			return err
		}
		if err != nil {
			errs = append(errs, fmt.Errorf("task %s: %w", te.taskID, err))
		}
	}
	return errors.Join(errs...)
}

// lockTask locks the row and its task, and returns the task when the event is
// still the one that the poll read. A user who is no longer a target gets
// target false: that user must not change the task.
func lockTask(ctx context.Context, tx pgx.Tx, te appleTaskEvent) (task *Task, target, current bool, err error) {
	tag, err := tx.Exec(ctx,
		`SELECT 1 FROM apple_task_events WHERE task_id = $1 AND user_id = $2 AND href = $3 AND etag = $4 FOR UPDATE`,
		te.taskID, te.userID, te.href, te.etag)
	if err != nil || tag.RowsAffected() == 0 {
		return nil, false, false, err
	}
	// The lock waits for an upload of the task, so the reads below see it.
	if _, err := tx.Exec(ctx, `SELECT 1 FROM tasks WHERE id = $1 FOR UPDATE`, te.taskID); err != nil {
		return nil, false, false, err
	}
	if task, err = loadTask(ctx, tx, te.taskID); err != nil || task == nil || task.Deleted {
		return nil, false, true, err
	}
	users, err := targets(ctx, tx, "apple_status", task.ListID, task.AssigneeID)
	return task, slices.Contains(users, te.userID), true, err
}

// applyDelete clears the date of a task whose event the user deleted, or
// skips the date of an open repeat task. Another task stays. After a newer
// change in the app, the push makes the event again.
func (p *ApplePoller) applyDelete(ctx context.Context, te appleTaskEvent) error {
	return pgx.BeginFunc(ctx, p.Pool, func(tx pgx.Tx) error {
		task, target, current, err := lockTask(ctx, tx, te)
		if err != nil || !current {
			return err
		}
		if _, err := tx.Exec(ctx, `DELETE FROM apple_task_events WHERE task_id = $1 AND user_id = $2`, te.taskID, te.userID); err != nil {
			return err
		}
		if task == nil || !target {
			return nil
		}
		if task.UpdatedAt.After(te.syncedAt) {
			return enqueueTask(ctx, tx, te.taskID)
		}
		if task.RepeatID != nil && !task.Done {
			return repeats.SkipTask(ctx, tx, te.taskID)
		}
		if _, err := tx.Exec(ctx,
			`UPDATE tasks SET date = NULL, time = NULL, updated_at = now() WHERE id = $1`, te.taskID); err != nil {
			return err
		}
		return enqueueTask(ctx, tx, te.taskID)
	})
}

// applyChange brings a changed event to its task. The newer change wins.
func (p *ApplePoller) applyChange(ctx context.Context, loc *time.Location, te appleTaskEvent, obj *apple.Object) error {
	ev, err := obj.Event(loc)
	if err != nil {
		p.Logger.Warn("apple event is not readable", "task_id", te.taskID, "user_id", te.userID, "error", err)
		return nil
	}
	return pgx.BeginFunc(ctx, p.Pool, func(tx pgx.Tx) error {
		task, target, current, err := lockTask(ctx, tx, te)
		if err != nil || !current || task == nil || !target {
			return err
		}
		if ev.Title == "" {
			ev.Title = task.Title
		}
		if want, err := appleEvent(*task, loc); err == nil {
			// A task has a clock time with no zone. An event with that clock time
			// in the old zone of the user did not move.
			zone := ev.Start.Location()
			old, err := appleEvent(*task, zone)
			oldZone := err == nil && !ev.AllDay && zone != time.UTC && zone.String() != loc.String() &&
				ev.Start.Equal(old.Start) && ev.End.Equal(old.End)
			if oldZone {
				ev.Start, ev.End = want.Start, want.End
			}
			if ev.Same(want) {
				if _, err := tx.Exec(ctx, `UPDATE apple_task_events SET etag = $3 WHERE task_id = $1 AND user_id = $2`,
					te.taskID, te.userID, obj.ETag); err != nil || !oldZone {
					return err
				}
				return enqueueTask(ctx, tx, te.taskID)
			}
		}
		modified := obj.ModifiedAt(p.now())
		if !modified.After(task.UpdatedAt) {
			// The app change is newer. The push writes it back to iCloud.
			return enqueueTask(ctx, tx, te.taskID)
		}
		if err := updateTask(ctx, tx, te.taskID, ev.Title, ev.Start, ev.End, ev.AllDay, loc, modified); err != nil {
			return fmt.Errorf("update task from iCloud: %w", err)
		}
		// Later than the task time, so that the app shows the move.
		if _, err := tx.Exec(ctx,
			`UPDATE apple_task_events SET etag = $3, status = 'ok', error = NULL,
			     updated_at = GREATEST(now(), $4::timestamptz + interval '1 millisecond')
			 WHERE task_id = $1 AND user_id = $2`, te.taskID, te.userID, obj.ETag, modified); err != nil {
			return err
		}
		return enqueueTask(ctx, tx, te.taskID)
	})
}

// enqueueTask puts the task in the queues of both providers.
func enqueueTask(ctx context.Context, tx pgx.Tx, taskID string) error {
	_, err := tx.Exec(ctx, `INSERT INTO calendar_outbox (task_id) VALUES ($1)`, taskID)
	return err
}
