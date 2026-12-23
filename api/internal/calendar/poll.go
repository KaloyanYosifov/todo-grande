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

	"github.com/KaloyanYosifov/todo-grande/api/internal/google"
	"github.com/KaloyanYosifov/todo-grande/api/internal/repeats"
)

const (
	// pollBack and pollAhead are the range of the first read of a calendar.
	pollBack  = 30 * 24 * time.Hour
	pollAhead = 365 * 24 * time.Hour
)

// Poller reads the Google calendars of each connected user. Changes of task
// events go back to the tasks, and the events of shown calendars go to
// calendar_events.
type Poller struct {
	Pool    *pgxpool.Pool
	Tokens  *google.TokenStore
	APIBase string
	Logger  *slog.Logger
	// Now is the clock. Nil means time.Now.
	Now func() time.Time
	// Sleep is passed to the Google clients. Nil means time.Sleep.
	Sleep func(time.Duration)
	// Failures counts the failed polls (kind "poll").
	Failures Counter

	// mu lets one poll run at a time, so that the loop and sync-now do not
	// change the same rows together.
	mu sync.Mutex
}

func (p *Poller) now() time.Time {
	if p.Now != nil {
		return p.Now()
	}
	return time.Now()
}

// Run calls RunOnce every interval until ctx ends.
func (p *Poller) Run(ctx context.Context, every time.Duration) {
	runEvery(ctx, every, p.Logger, "google poll", p.RunOnce)
}

// RunOnce polls each user with Google status ok, one user at a time.
func (p *Poller) RunOnce(ctx context.Context) error {
	rows, err := p.Pool.Query(ctx, `SELECT user_id::text FROM google_status WHERE status = 'ok' ORDER BY user_id`)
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

// PollUser polls the calendars of one user. A revoked token sets the status
// to revoked. Other Google errors are logged and counted, and the next poll
// tries again.
func (p *Poller) PollUser(ctx context.Context, userID string) error {
	p.mu.Lock()
	defer p.mu.Unlock()
	err := p.pollUser(ctx, userID)
	switch {
	case err == nil:
		_, err = p.Pool.Exec(ctx,
			`UPDATE google_status SET last_synced_at = $2, error = NULL WHERE user_id = $1 AND status = 'ok'`, userID, p.now())
		return err
	case errors.Is(err, google.ErrRevoked):
		inc(p.Failures, "poll")
		// The token source has set the status. This also covers a token
		// that was revoked before this run.
		return p.Tokens.MarkRevoked(ctx, userID)
	case errors.Is(err, google.ErrNotConnected):
		return nil
	}
	inc(p.Failures, "poll")
	p.Logger.Warn("google poll failed", "user_id", userID, "error", err)
	return err
}

type pollCalendar struct {
	id       string
	googleID string
	shown    bool
	isApp    bool
	cursor   string
}

func (p *Poller) pollUser(ctx context.Context, userID string) error {
	client, _, loc, err := newUserClient(ctx, p.Pool, p.Tokens, p.APIBase, p.Sleep, userID)
	if err != nil {
		return err
	}
	rows, err := p.Pool.Query(ctx,
		`SELECT c.id::text, c.google_calendar_id, c.shown, c.is_app_calendar, COALESCE(k.sync_token, '')
		 FROM calendars c LEFT JOIN calendar_cursors k ON k.calendar_id = c.id
		 WHERE c.user_id = $1 AND c.provider = 'google' ORDER BY c.is_app_calendar DESC, c.google_calendar_id`, userID)
	if err != nil {
		return fmt.Errorf("load calendars: %w", err)
	}
	cals, err := pgx.CollectRows(rows, func(r pgx.CollectableRow) (pollCalendar, error) {
		var c pollCalendar
		return c, r.Scan(&c.id, &c.googleID, &c.shown, &c.isApp, &c.cursor)
	})
	if err != nil {
		return fmt.Errorf("load calendars: %w", err)
	}
	for _, c := range cals {
		if !c.shown && !c.isApp {
			if err := p.dropCalendar(ctx, c.id); err != nil {
				return err
			}
			continue
		}
		if err := p.pollCalendar(ctx, client, userID, loc, c); err != nil {
			return err
		}
	}
	return nil
}

// dropCalendar deletes the events and the cursor of a hidden calendar.
func (p *Poller) dropCalendar(ctx context.Context, calendarID string) error {
	return pgx.BeginFunc(ctx, p.Pool, func(tx pgx.Tx) error { return dropEvents(ctx, tx, calendarID) })
}

func dropEvents(ctx context.Context, tx pgx.Tx, calendarID string) error {
	if _, err := tx.Exec(ctx, `DELETE FROM calendar_events WHERE calendar_id = $1`, calendarID); err != nil {
		return err
	}
	_, err := tx.Exec(ctx, `DELETE FROM calendar_cursors WHERE calendar_id = $1`, calendarID)
	return err
}

func (p *Poller) pollCalendar(ctx context.Context, client *google.Client, userID string, loc *time.Location, c pollCalendar) error {
	full := c.cursor == ""
	now := p.now()
	events, next, err := client.ListEvents(ctx, c.googleID, c.cursor, now.Add(-pollBack), now.Add(pollAhead))
	if errors.Is(err, google.ErrSyncTokenGone) {
		full = true
		events, next, err = client.ListEvents(ctx, c.googleID, "", now.Add(-pollBack), now.Add(pollAhead))
	}
	if err != nil {
		return fmt.Errorf("list events of %s: %w", c.googleID, err)
	}
	return pgx.BeginFunc(ctx, p.Pool, func(tx pgx.Tx) error {
		if c.isApp {
			for _, ev := range events {
				if err := applyTaskEvent(ctx, tx, userID, loc, ev); err != nil {
					return err
				}
			}
		} else if err := storeCalendarEvents(ctx, tx, userID, c.id, events, full); err != nil {
			return err
		}
		if next == "" {
			return nil
		}
		_, err := tx.Exec(ctx,
			`INSERT INTO calendar_cursors (calendar_id, sync_token) VALUES ($1, $2)
			 ON CONFLICT (calendar_id) DO UPDATE SET sync_token = EXCLUDED.sync_token`, c.id, next)
		return err
	})
}

// eventRange returns the start and end of an event, and whether it is all-day.
func eventRange(ev google.Event) (start, end time.Time, allDay bool, err error) {
	parse := func(t *google.EventTime) (time.Time, bool, error) {
		if t == nil {
			return time.Time{}, false, errors.New("no time")
		}
		// An all-day date has no zone. UTC midnight keeps the same date on each device.
		if t.Date != "" {
			v, err := time.ParseInLocation(time.DateOnly, t.Date, time.UTC)
			return v, true, err
		}
		v, err := time.Parse(time.RFC3339, t.DateTime)
		return v, false, err
	}
	if start, allDay, err = parse(ev.Start); err != nil {
		return
	}
	end, _, err = parse(ev.End)
	return
}

// storeCalendarEvents writes the events of a shown calendar. A full read
// replaces all events of the calendar.
func storeCalendarEvents(ctx context.Context, tx pgx.Tx, userID, calendarID string,
	events []google.Event, full bool) error {
	if full {
		if _, err := tx.Exec(ctx, `DELETE FROM calendar_events WHERE calendar_id = $1`, calendarID); err != nil {
			return err
		}
	}
	for _, ev := range events {
		if ev.Status == "cancelled" {
			if _, err := tx.Exec(ctx, `DELETE FROM calendar_events WHERE calendar_id = $1 AND google_event_id = $2`,
				calendarID, ev.ID); err != nil {
				return err
			}
			continue
		}
		start, end, allDay, err := eventRange(ev)
		if err != nil {
			continue
		}
		_, err = tx.Exec(ctx,
			`INSERT INTO calendar_events (user_id, calendar_id, google_event_id, title, start_at, end_at, all_day, location)
			 VALUES ($1, $2, $3, $4, $5, $6, $7, NULLIF($8, ''))
			 ON CONFLICT (calendar_id, google_event_id) DO UPDATE SET title = EXCLUDED.title, start_at = EXCLUDED.start_at,
			     end_at = EXCLUDED.end_at, all_day = EXCLUDED.all_day, location = EXCLUDED.location`,
			userID, calendarID, ev.ID, ev.Summary, start, end, allDay, ev.Location)
		if err != nil {
			return fmt.Errorf("store calendar event: %w", err)
		}
	}
	return nil
}

// updateTask writes the title and the time of a changed event to the task.
func updateTask(ctx context.Context, tx pgx.Tx, taskID, title string, start, end time.Time, allDay bool,
	loc *time.Location, updated time.Time) error {
	if allDay {
		_, err := tx.Exec(ctx,
			`UPDATE tasks SET title = $2, date = $3, time = NULL, updated_at = $4 WHERE id = $1`,
			taskID, title, start.Format(time.DateOnly), updated)
		return err
	}
	local := start.In(loc)
	duration := int(end.Sub(start).Minutes())
	_, err := tx.Exec(ctx,
		`UPDATE tasks SET title = $2, date = $3, time = $4::time, duration_min = $5, updated_at = $6 WHERE id = $1`,
		taskID, title, local.Format(time.DateOnly), local.Format("15:04"), max(duration, 1), updated)
	return err
}

// applyTaskEvent brings a change of a task event in the user's app calendar
// back to the task. The newer change wins.
func applyTaskEvent(ctx context.Context, tx pgx.Tx, userID string, loc *time.Location, ev google.Event) error {
	taskID := ev.PrivateProps[TaskPropKey]
	if taskID == "" {
		return nil
	}
	var eventID, etag *string
	err := tx.QueryRow(ctx,
		`SELECT google_event_id, etag FROM task_events WHERE task_id::text = $1 AND user_id = $2 FOR UPDATE`, taskID, userID).
		Scan(&eventID, &etag)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil
	}
	if err != nil {
		return fmt.Errorf("load task event: %w", err)
	}
	if eventID == nil || *eventID != ev.ID {
		return nil
	}
	enqueue := func() error {
		_, err := tx.Exec(ctx, `INSERT INTO calendar_outbox (task_id) VALUES ($1)`, taskID)
		return err
	}

	// The lock waits for an upload of the task, so the checks below see it.
	if _, err := tx.Exec(ctx, `SELECT 1 FROM tasks WHERE id = $1 FOR UPDATE`, taskID); err != nil {
		return fmt.Errorf("lock task: %w", err)
	}

	if ev.Status == "cancelled" {
		// The push removes the event of a user who is no longer a target,
		// so that delete does not clear the date.
		task, err := loadTask(ctx, tx, taskID)
		if err != nil {
			return err
		}
		if task != nil {
			targets, err := Targets(ctx, tx, task.ListID, task.AssigneeID)
			if err != nil {
				return err
			}
			if !slices.Contains(targets, userID) {
				_, err := tx.Exec(ctx, `DELETE FROM task_events WHERE task_id = $1 AND user_id = $2`, taskID, userID)
				return err
			}
			if task.Date != nil && !ev.Updated.IsZero() && task.UpdatedAt.After(ev.Updated) {
				// The app change is newer than the delete. The push makes the event again.
				if _, err := tx.Exec(ctx, `DELETE FROM task_events WHERE task_id = $1 AND user_id = $2`, taskID, userID); err != nil {
					return err
				}
				return enqueue()
			}
			// The delete of an open repeat task skips its date.
			if task.RepeatID != nil && !task.Done && !task.Deleted {
				if err := repeats.SkipTask(ctx, tx, taskID); err != nil {
					return err
				}
				_, err := tx.Exec(ctx, `DELETE FROM task_events WHERE task_id = $1 AND user_id = $2`, taskID, userID)
				return err
			}
		}
		// A delete in Google, or a move to another calendar: the task
		// keeps its row and loses its date.
		if _, err := tx.Exec(ctx,
			`UPDATE tasks SET date = NULL, time = NULL, updated_at = now() WHERE id = $1`, taskID); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `DELETE FROM task_events WHERE task_id = $1 AND user_id = $2`, taskID, userID); err != nil {
			return err
		}
		return enqueue()
	}
	if etag != nil && *etag == ev.Etag {
		// The echo of the app's own push.
		return nil
	}

	task, err := loadTask(ctx, tx, taskID)
	if err != nil || task == nil || task.Deleted {
		return err
	}
	if !ev.Updated.After(task.UpdatedAt) {
		// The app change is newer. The push writes it back to Google.
		return enqueue()
	}
	start, end, allDay, err := eventRange(ev)
	if err != nil {
		return nil
	}
	if err := updateTask(ctx, tx, taskID, ev.Summary, start, end, allDay, loc, ev.Updated); err != nil {
		return fmt.Errorf("update task from Google: %w", err)
	}
	if _, err := tx.Exec(ctx,
		// Later than the task time from Google, so the app shows the move even
		// when the Google clock runs ahead of the database clock.
		`UPDATE task_events SET etag = $3, updated_at = GREATEST(now(), $4::timestamptz + interval '1 millisecond')
		 WHERE task_id = $1 AND user_id = $2`,
		taskID, userID, ev.Etag, ev.Updated); err != nil {
		return err
	}
	return enqueue()
}
