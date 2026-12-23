package calendar

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"time"

	"github.com/KaloyanYosifov/auth/authverify"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/KaloyanYosifov/todo-grande/api/internal/google"
)

// Pusher sends task changes from calendar_outbox to the Google calendars of
// the targets.
type Pusher struct {
	Pool    *pgxpool.Pool
	Tokens  *google.TokenStore
	APIBase string
	Logger  *slog.Logger
	// Now is the clock. Nil means time.Now.
	Now func() time.Time
	// Sleep is passed to the Google clients. Nil means time.Sleep.
	Sleep func(time.Duration)
	// Pushes counts the event writes, Failures the failed pushes (kind "push").
	Pushes   Counter
	Failures Counter
}

func (p *Pusher) now() time.Time {
	if p.Now != nil {
		return p.Now()
	}
	return time.Now()
}

// Run calls RunOnce every interval until ctx ends.
func (p *Pusher) Run(ctx context.Context, every time.Duration) {
	runEvery(ctx, every, p.Logger, "google push", p.RunOnce)
}

// RunOnce pushes the tasks of the due outbox rows.
func (p *Pusher) RunOnce(ctx context.Context) error {
	run := &pushRun{p: p, users: map[string]*userCtx{}}
	q := outbox{pool: p.Pool, table: "calendar_outbox", now: p.now, logger: p.Logger, name: "google", failures: p.Failures}
	return q.run(ctx, run.pushTask)
}

// userCtx is the Google client and settings of one user for one run.
type userCtx struct {
	client *google.Client
	appCal string
	loc    *time.Location
	err    error
}

type pushRun struct {
	p     *Pusher
	users map[string]*userCtx
}

// user returns the client of the user. A user with no token or no app
// calendar gives google.ErrNotConnected.
func (r *pushRun) user(ctx context.Context, userID string) *userCtx {
	if u, ok := r.users[userID]; ok {
		return u
	}
	u := &userCtx{}
	r.users[userID] = u
	u.client, u.appCal, u.loc, u.err = newUserClient(ctx, r.p.Pool, r.p.Tokens, r.p.APIBase, r.p.Sleep, userID)
	return u
}

// newUserClient returns the Google client, the app calendar id and the time
// zone of the user.
func newUserClient(ctx context.Context, pool *pgxpool.Pool, tokens *google.TokenStore, apiBase string,
	sleep func(time.Duration), userID string) (*google.Client, string, *time.Location, error) {
	var appCal, tz string
	err := pool.QueryRow(ctx,
		`SELECT COALESCE(a.app_calendar_id, ''), COALESCE(s.time_zone, 'UTC')
		 FROM google_accounts a LEFT JOIN user_settings s USING (user_id) WHERE a.user_id = $1`, userID).Scan(&appCal, &tz)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, "", nil, google.ErrNotConnected
	}
	if err != nil {
		return nil, "", nil, err
	}
	loc, err := time.LoadLocation(tz)
	if err != nil {
		loc = time.UTC
	}
	ts, err := tokens.TokenSource(ctx, userID)
	if err != nil {
		return nil, "", nil, err
	}
	client := google.NewClient(ctx, apiBase, ts)
	if sleep != nil {
		client.Sleep = sleep
	}
	return client, appCal, loc, nil
}

type taskEvent struct {
	userID  string
	eventID *string
	// etag is nil before the first write, and after a write with no answer.
	etag *string
}

// loadTask returns the task, or nil when it does not exist. A task in a
// deleted list counts as deleted.
func loadTask(ctx context.Context, q interface {
	QueryRow(context.Context, string, ...any) pgx.Row
}, taskID string) (*Task, error) {
	t := Task{ID: taskID}
	err := q.QueryRow(ctx,
		`SELECT t.list_id::text, t.title, t.date::text, to_char(t.time, 'HH24:MI'), t.duration_min,
		        CASE WHEN t.done_at IS NULL AND t.time IS NOT NULL THEN t.reminder_min END,
		        t.assignee_id::text, t.repeat_id::text, t.done_at IS NOT NULL,
		        t.deleted_at IS NOT NULL OR l.deleted_at IS NOT NULL, t.updated_at
		 FROM tasks t JOIN lists l ON l.id = t.list_id WHERE t.id = $1`, taskID).
		Scan(&t.ListID, &t.Title, &t.Date, &t.Time, &t.DurationMin, &t.ReminderMin, &t.AssigneeID, &t.RepeatID, &t.Done,
			&t.Deleted, &t.UpdatedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, fmt.Errorf("load task: %w", err)
	}
	return &t, nil
}

// pushTask brings the Google events of the task in line with the task. It
// returns an error only when a later try can succeed.
func (r *pushRun) pushTask(ctx context.Context, taskID string) error {
	pool := r.p.Pool
	task, err := loadTask(ctx, pool, taskID)
	if err != nil {
		return err
	}
	var wanted []string
	if task != nil && !task.Deleted && task.Date != nil {
		if wanted, err = Targets(ctx, pool, task.ListID, task.AssigneeID); err != nil {
			return err
		}
	}
	rows, err := pool.Query(ctx, `SELECT user_id::text, google_event_id, etag FROM task_events WHERE task_id = $1`, taskID)
	if err != nil {
		return fmt.Errorf("load task events: %w", err)
	}
	existing := map[string]taskEvent{}
	for rows.Next() {
		var te taskEvent
		if err := rows.Scan(&te.userID, &te.eventID, &te.etag); err != nil {
			rows.Close()
			return err
		}
		existing[te.userID] = te
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return err
	}

	isWanted := map[string]bool{}
	for _, u := range wanted {
		isWanted[u] = true
	}
	for userID, te := range existing {
		if isWanted[userID] {
			continue
		}
		if err := r.remove(ctx, taskID, te, task); err != nil {
			return err
		}
	}
	for _, userID := range wanted {
		te, hasRow := existing[userID]
		if err := r.upsert(ctx, task, userID, hasRow, te); err != nil {
			return err
		}
	}
	return nil
}

// remove deletes the event of the user and the task_events row. A row with no
// event id may have an event from an insert whose answer was lost. If the task
// only lost its date, a newer change of the user in Google stays, and the poll
// brings it to the task.
func (r *pushRun) remove(ctx context.Context, taskID string, te taskEvent, task *Task) error {
	u := r.user(ctx, te.userID)
	if u.err == nil && te.eventID == nil && u.appCal != "" {
		found, err := u.client.FindTaskEvent(ctx, u.appCal, taskID)
		switch {
		case err == nil:
			te.eventID = &found.ID
		case errors.Is(err, google.ErrRevoked):
			u.err = err
			return nil
		case !errors.Is(err, google.ErrNotFound) && isTemporary(err):
			return err
		}
	}
	switch {
	case errors.Is(u.err, google.ErrRevoked):
		return nil
	case u.err != nil && !errors.Is(u.err, google.ErrNotConnected):
		return u.err
	case u.err == nil && te.eventID != nil && u.appCal != "":
		etag := ""
		if task != nil && !task.Deleted && task.Date == nil && te.etag != nil {
			etag = *te.etag
		}
		err := u.client.DeleteEvent(ctx, u.appCal, *te.eventID, etag)
		if errors.Is(err, google.ErrChanged) {
			cur, getErr := u.client.GetEvent(ctx, u.appCal, *te.eventID)
			switch {
			case getErr != nil && !errors.Is(getErr, google.ErrNotFound):
				err = getErr
			case getErr == nil && cur.Updated.After(task.UpdatedAt):
				return nil
			default:
				err = u.client.DeleteEvent(ctx, u.appCal, *te.eventID, cur.Etag)
			}
		}
		if err != nil {
			if errors.Is(err, google.ErrRevoked) {
				u.err = err
				return nil
			}
			if isTemporary(err) {
				return err
			}
			r.p.Logger.Warn("google delete failed", "task_id", taskID, "user_id", te.userID, "error", err)
			inc(r.p.Failures, "push")
		} else {
			inc(r.p.Pushes)
		}
	}
	_, err := r.p.Pool.Exec(ctx, `DELETE FROM task_events WHERE task_id = $1 AND user_id = $2`, taskID, te.userID)
	return err
}

func isTemporary(err error) bool {
	var apiErr *google.APIError
	if errors.As(err, &apiErr) {
		return apiErr.Temporary()
	}
	// A network error.
	return !errors.Is(err, google.ErrNotFound) && !errors.Is(err, google.ErrRevoked)
}

// upsert writes the event of the task to the user's app calendar. A
// task_events row with no event id means that an earlier insert may have
// made the event, so upsert searches for it first. A change of the user in
// Google that is newer than the task stays, and the poll brings it to the task.
func (r *pushRun) upsert(ctx context.Context, task *Task, userID string, hasRow bool, te taskEvent) error {
	u := r.user(ctx, userID)
	switch {
	case errors.Is(u.err, google.ErrRevoked), errors.Is(u.err, google.ErrNotConnected):
		return nil
	case u.err != nil:
		return u.err
	}
	ev, err := TaskToEvent(*task, u.loc)
	if err != nil {
		return r.markError(ctx, task.ID, userID, err)
	}
	eventID := te.eventID
	var out google.Event
	switch {
	case !hasRow:
		_, err = r.p.Pool.Exec(ctx,
			`INSERT INTO task_events (task_id, user_id, status, updated_at)
			 VALUES ($1, $2, 'pending', COALESCE((SELECT updated_at FROM tasks WHERE id = $1), now()))
			 ON CONFLICT (task_id, user_id) DO NOTHING`, task.ID, userID)
		if err != nil {
			return fmt.Errorf("store pending task event: %w", err)
		}
	case eventID == nil:
		found, findErr := u.client.FindTaskEvent(ctx, u.appCal, task.ID)
		if findErr == nil {
			eventID = &found.ID
		} else if !errors.Is(findErr, google.ErrNotFound) {
			err = findErr
		}
	}
	if err == nil && eventID != nil {
		var newer bool
		out, newer, err = r.patch(ctx, u, task, userID, *eventID, te.etag, ev)
		if newer {
			return nil
		}
		if errors.Is(err, google.ErrNotFound) {
			eventID, err = nil, nil
		}
	}
	if err == nil && eventID == nil {
		out, err = u.client.InsertEvent(ctx, u.appCal, ev)
	}
	switch {
	case errors.Is(err, google.ErrRevoked):
		u.err = err
		return nil
	case err != nil && isTemporary(err):
		return err
	case err != nil:
		return r.markError(ctx, task.ID, userID, err)
	}
	inc(r.p.Pushes)
	_, err = r.p.Pool.Exec(ctx,
		`INSERT INTO task_events (task_id, user_id, google_event_id, etag, status, error, updated_at)
		 VALUES ($1, $2, $3, $4, 'ok', NULL, COALESCE((SELECT updated_at FROM tasks WHERE id = $1), now()))
		 ON CONFLICT (task_id, user_id) DO UPDATE SET google_event_id = EXCLUDED.google_event_id,
		     etag = EXCLUDED.etag, status = 'ok', error = NULL,
		     updated_at = GREATEST(task_events.updated_at, EXCLUDED.updated_at)`,
		task.ID, userID, out.ID, out.Etag)
	if err != nil {
		return fmt.Errorf("store task event: %w", err)
	}
	return nil
}

// patch writes the event if it still has the etag of the last sync. If the
// user changed it after the task, patch writes nothing and newer is true.
func (r *pushRun) patch(ctx context.Context, u *userCtx, task *Task, userID, eventID string, etag *string, ev google.Event) (out google.Event, newer bool, err error) {
	if etag == nil {
		out, err = u.client.PatchEvent(ctx, u.appCal, eventID, "", ev)
		return out, false, err
	}
	setETag := func(v *string) error {
		_, err := r.p.Pool.Exec(ctx, `UPDATE task_events SET etag = $3 WHERE task_id = $1 AND user_id = $2`, task.ID, userID, v)
		return err
	}
	// With no etag, the next push does not take this write for a change of the
	// user when its answer is lost.
	if err := setETag(nil); err != nil {
		return out, false, fmt.Errorf("clear etag: %w", err)
	}
	out, err = u.client.PatchEvent(ctx, u.appCal, eventID, *etag, ev)
	if errors.Is(err, google.ErrChanged) {
		var cur google.Event
		cur, err = u.client.GetEvent(ctx, u.appCal, eventID)
		switch {
		case err != nil:
		case cur.Updated.After(task.UpdatedAt):
			return out, true, setETag(etag)
		case cur.Status == "cancelled":
			err = google.ErrNotFound
		default:
			out, err = u.client.PatchEvent(ctx, u.appCal, eventID, cur.Etag, ev)
		}
	}
	var refused *google.APIError
	if errors.Is(err, google.ErrChanged) || (errors.As(err, &refused) && refused.Status < 500) {
		// Google did not do the write, so the event is as before.
		if dbErr := setETag(etag); dbErr != nil {
			return out, false, errors.Join(err, dbErr)
		}
	}
	return out, false, err
}

// markError stores a push error that a retry cannot fix.
func (r *pushRun) markError(ctx context.Context, taskID, userID string, cause error) error {
	inc(r.p.Failures, "push")
	msg := cause.Error()
	var apiErr *google.APIError
	if errors.As(cause, &apiErr) {
		msg = apiErr.Message
	}
	_, err := r.p.Pool.Exec(ctx,
		`INSERT INTO task_events (task_id, user_id, status, error, updated_at) VALUES ($1, $2, 'error', $3, COALESCE((SELECT updated_at FROM tasks WHERE id = $1), now()))
		 ON CONFLICT (task_id, user_id) DO UPDATE SET status = 'error', error = EXCLUDED.error,
		     updated_at = GREATEST(task_events.updated_at, EXCLUDED.updated_at)`,
		taskID, userID, msg)
	if err != nil {
		return fmt.Errorf("store push error: %w", err)
	}
	return nil
}

// RegisterRetry mounts POST /api/tasks/{id}/google-retry. A list member can
// ask for a new push of the task.
func RegisterRetry(mux *http.ServeMux, requireUser func(http.Handler) http.Handler, pool *pgxpool.Pool, logger *slog.Logger) {
	mux.Handle("POST /api/tasks/{id}/google-retry", requireUser(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		tag, err := pool.Exec(r.Context(),
			`INSERT INTO calendar_outbox (task_id)
			 SELECT t.id FROM tasks t JOIN list_members m ON m.list_id = t.list_id AND m.user_id = $2
			 WHERE t.id::text = $1`, r.PathValue("id"), authverify.UserID(r.Context()))
		if err != nil {
			logger.Error("google retry", "error", err)
			http.Error(w, `{"error":"internal"}`, http.StatusInternalServerError)
			return
		}
		if tag.RowsAffected() == 0 {
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(http.StatusForbidden)
			_, _ = w.Write([]byte(`{"error":"forbidden"}`))
			return
		}
		w.WriteHeader(http.StatusAccepted)
	})))
}
