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

func inc(c Counter, values ...string) {
	if c != nil {
		c.Inc(values...)
	}
}

// Run calls RunOnce every interval until ctx ends.
func (p *Pusher) Run(ctx context.Context, every time.Duration) {
	t := time.NewTicker(every)
	defer t.Stop()
	for {
		if err := p.RunOnce(ctx); err != nil && ctx.Err() == nil {
			p.Logger.Error("google push", "error", err)
		}
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
	}
}

type claim struct {
	ids      []string
	attempts int
}

// RunOnce claims up to 50 due outbox rows and pushes their tasks. A row is
// due by the clock of the pusher or of the database, so that a new row with
// the default next_attempt_at is due at once even when the clocks differ.
func (p *Pusher) RunOnce(ctx context.Context) error {
	now := p.now()
	claims := map[string]*claim{}
	var order []string
	err := pgx.BeginFunc(ctx, p.Pool, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx,
			`SELECT id::text, task_id::text, attempts FROM calendar_outbox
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
		_, err = tx.Exec(ctx, `UPDATE calendar_outbox SET next_attempt_at = $2 WHERE id = ANY($1::uuid[])`,
			ids, now.Add(claimLease))
		return err
	})
	if err != nil {
		return fmt.Errorf("claim outbox: %w", err)
	}

	run := &pushRun{p: p, users: map[string]*userCtx{}}
	for _, taskID := range order {
		c := claims[taskID]
		if err := run.pushTask(ctx, taskID); err != nil {
			if ctx.Err() != nil {
				return ctx.Err()
			}
			inc(p.Failures, "push")
			p.Logger.Warn("google push failed, retry later", "task_id", taskID, "error", err)
			attempts := c.attempts + 1
			if err := p.retryLater(ctx, c.ids, attempts, now.Add(backoff(attempts))); err != nil {
				return err
			}
			continue
		}
		if _, err := p.Pool.Exec(ctx, `DELETE FROM calendar_outbox WHERE id = ANY($1::uuid[])`, c.ids); err != nil {
			return fmt.Errorf("delete outbox rows: %w", err)
		}
	}
	return nil
}

// retryLater keeps one outbox row of the task with the new try count.
func (p *Pusher) retryLater(ctx context.Context, ids []string, attempts int, next time.Time) error {
	return pgx.BeginFunc(ctx, p.Pool, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `DELETE FROM calendar_outbox WHERE id = ANY($1::uuid[])`, ids[1:]); err != nil {
			return err
		}
		_, err := tx.Exec(ctx, `UPDATE calendar_outbox SET attempts = $2, next_attempt_at = $3 WHERE id = $1`,
			ids[0], attempts, next)
		return err
	})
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
}

// loadTask returns the task, or nil when it does not exist. A task in a
// deleted list counts as deleted.
func loadTask(ctx context.Context, q interface {
	QueryRow(context.Context, string, ...any) pgx.Row
}, taskID string) (*Task, error) {
	t := Task{ID: taskID}
	err := q.QueryRow(ctx,
		`SELECT t.list_id::text, t.title, t.date::text, to_char(t.time, 'HH24:MI'), t.duration_min, t.reminder_min,
		        t.assignee_id::text, t.deleted_at IS NOT NULL OR l.deleted_at IS NOT NULL, t.updated_at
		 FROM tasks t JOIN lists l ON l.id = t.list_id WHERE t.id = $1`, taskID).
		Scan(&t.ListID, &t.Title, &t.Date, &t.Time, &t.DurationMin, &t.ReminderMin, &t.AssigneeID, &t.Deleted, &t.UpdatedAt)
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
	rows, err := pool.Query(ctx, `SELECT user_id::text, google_event_id FROM task_events WHERE task_id = $1`, taskID)
	if err != nil {
		return fmt.Errorf("load task events: %w", err)
	}
	existing := map[string]taskEvent{}
	for rows.Next() {
		var te taskEvent
		if err := rows.Scan(&te.userID, &te.eventID); err != nil {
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
		if err := r.remove(ctx, taskID, te); err != nil {
			return err
		}
	}
	for _, userID := range wanted {
		if err := r.upsert(ctx, task, userID, existing[userID].eventID); err != nil {
			return err
		}
	}
	return nil
}

// remove deletes the event of the user and the task_events row.
func (r *pushRun) remove(ctx context.Context, taskID string, te taskEvent) error {
	u := r.user(ctx, te.userID)
	switch {
	case errors.Is(u.err, google.ErrRevoked):
		return nil
	case u.err != nil && !errors.Is(u.err, google.ErrNotConnected):
		return u.err
	case u.err == nil && te.eventID != nil && u.appCal != "":
		if err := u.client.DeleteEvent(ctx, u.appCal, *te.eventID); err != nil {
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

// upsert writes the event of the task to the user's app calendar.
func (r *pushRun) upsert(ctx context.Context, task *Task, userID string, eventID *string) error {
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
	var out google.Event
	if eventID != nil {
		out, err = u.client.PatchEvent(ctx, u.appCal, *eventID, ev)
		if errors.Is(err, google.ErrNotFound) {
			eventID = nil
		}
	}
	if eventID == nil {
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
