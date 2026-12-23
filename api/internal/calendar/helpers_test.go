package calendar_test

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
	"golang.org/x/oauth2"

	"github.com/KaloyanYosifov/todo-grande/api/internal/calendar"
	"github.com/KaloyanYosifov/todo-grande/api/internal/google"
	"github.com/KaloyanYosifov/todo-grande/api/internal/google/fake"
	"github.com/KaloyanYosifov/todo-grande/api/internal/httpserver"
	"github.com/KaloyanYosifov/todo-grande/api/internal/testutil"
)

const (
	userA = "6f1c2a3b-4d5e-4f60-8a71-92b3c4d5e6f7"
	userB = "1b2c3d4e-5f6a-4b7c-8d9e-0f1a2b3c4d5e"
	userC = "2c3d4e5f-6a7b-4c8d-9e0f-1a2b3c4d5e6f"

	inboxA = "0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"
	shared = "3d4e5f6a-7b8c-4d9e-8f0a-1b2c3d4e5f6a"

	taskID = "6a7b8c9d-0e1f-4a2b-9c3d-4e5f6a7b8c9d"
)

var testKey = []byte("0123456789abcdef0123456789abcdef")

type env struct {
	t       *testing.T
	ctx     context.Context
	pool    *pgxpool.Pool
	fakeSrv *httptest.Server
	tokens  *google.TokenStore
	pusher  *calendar.Pusher
	poller  *calendar.Poller
	now     time.Time
	// refresh is the Google refresh token of each connected user.
	refresh map[string]string
	// appCal is the app calendar id of each connected user.
	appCal map[string]string
	// eventGets counts the GET requests of the API on an events path.
	eventGets atomic.Int64
}

// setup makes users A, B and C. A owns Inbox A and the shared list S, and B
// is a member of S. C is in no list. Each user is in Europe/Sofia. No user
// has Google connected yet.
func setup(t *testing.T) *env {
	t.Helper()
	pool := testutil.StartPostgres(t)
	ctx := context.Background()
	for _, stmt := range []string{
		`INSERT INTO users (id, email) VALUES
			('` + userA + `', 'a@example.com'),
			('` + userB + `', 'b@example.com'),
			('` + userC + `', 'c@example.com')`,
		`INSERT INTO user_settings (user_id, time_zone) VALUES
			('` + userA + `', 'Europe/Sofia'), ('` + userB + `', 'Europe/Sofia'), ('` + userC + `', 'Europe/Sofia')`,
		`INSERT INTO google_status (user_id) VALUES ('` + userA + `'), ('` + userB + `'), ('` + userC + `')`,
		`INSERT INTO lists (id, owner_id, name, is_inbox) VALUES
			('` + inboxA + `', '` + userA + `', 'Inbox', true),
			('` + shared + `', '` + userA + `', 'Us', false)`,
		`INSERT INTO list_members (list_id, user_id, role) VALUES
			('` + inboxA + `', '` + userA + `', 'owner'),
			('` + shared + `', '` + userA + `', 'owner'),
			('` + shared + `', '` + userB + `', 'member')`,
	} {
		if _, err := pool.Exec(ctx, stmt); err != nil {
			t.Fatalf("seed: %v", err)
		}
	}

	f := fake.New(fake.Options{})
	var eventGets *atomic.Int64
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodGet && strings.HasPrefix(r.URL.Path, "/calendar/v3/") && strings.HasSuffix(r.URL.Path, "/events") {
			eventGets.Add(1)
		}
		f.ServeHTTP(w, r)
	}))
	t.Cleanup(srv.Close)
	store := &google.TokenStore{Pool: pool, Key: testKey, OAuth: google.OAuthConfig("id", "secret",
		srv.URL+"/o/oauth2/v2/auth", srv.URL+"/token", "http://app.test/api/google/callback")}
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))
	e := &env{t: t, ctx: ctx, pool: pool, fakeSrv: srv, tokens: store,
		refresh: map[string]string{}, appCal: map[string]string{}}
	eventGets = &e.eventGets
	// The clock is the wall clock until a test sets e.now.
	clock := func() time.Time {
		if e.now.IsZero() {
			return time.Now()
		}
		return e.now
	}
	noSleep := func(time.Duration) {}
	e.pusher = &calendar.Pusher{Pool: pool, Tokens: store, APIBase: srv.URL, Logger: logger, Now: clock, Sleep: noSleep,
		Pushes: httpserver.GooglePushes, Failures: httpserver.GoogleSyncFailures}
	e.poller = &calendar.Poller{Pool: pool, Tokens: store, APIBase: srv.URL, Logger: logger, Now: clock, Sleep: noSleep,
		Failures: httpserver.GoogleSyncFailures}
	return e
}

func (e *env) exec(sql string, args ...any) {
	e.t.Helper()
	if _, err := e.pool.Exec(e.ctx, sql, args...); err != nil {
		e.t.Fatalf("exec %q: %v", sql, err)
	}
}

func (e *env) count(sql string, args ...any) int {
	e.t.Helper()
	var n int
	if err := e.pool.QueryRow(e.ctx, sql, args...).Scan(&n); err != nil {
		e.t.Fatalf("count %q: %v", sql, err)
	}
	return n
}

// connect signs the user in to a fake account of its own, stores the token,
// makes the app calendar and sets the Google status to ok.
func (e *env) connect(userID string) {
	e.t.Helper()
	cfg := e.tokens.OAuth
	noRedirect := &http.Client{CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	resp, err := noRedirect.Get(cfg.AuthCodeURL("st", oauth2.SetAuthURLParam("login_hint", userID)))
	if err != nil {
		e.t.Fatal(err)
	}
	resp.Body.Close()
	loc, err := url.Parse(resp.Header.Get("Location"))
	if err != nil {
		e.t.Fatal(err)
	}
	tok, err := cfg.Exchange(e.ctx, loc.Query().Get("code"))
	if err != nil {
		e.t.Fatal(err)
	}
	if err := e.tokens.Save(e.ctx, e.pool, userID, tok.RefreshToken, ""); err != nil {
		e.t.Fatal(err)
	}
	client := google.NewClient(e.ctx, e.fakeSrv.URL, cfg.TokenSource(e.ctx, tok))
	cal, err := client.CreateCalendar(e.ctx, google.AppCalendarName, "Europe/Sofia")
	if err != nil {
		e.t.Fatal(err)
	}
	e.exec(`UPDATE google_accounts SET app_calendar_id = $2 WHERE user_id = $1`, userID, cal.ID)
	e.exec(`INSERT INTO calendars (user_id, google_calendar_id, name, shown, is_app_calendar) VALUES ($1, $2, $3, true, true)`,
		userID, cal.ID, google.AppCalendarName)
	e.exec(`UPDATE google_status SET status = 'ok' WHERE user_id = $1`, userID)
	e.refresh[userID] = tok.RefreshToken
	e.appCal[userID] = cal.ID
}

// fakePost calls a control endpoint of the fake.
func (e *env) fakePost(path string, body any) {
	e.t.Helper()
	var r io.Reader
	if body != nil {
		raw, err := json.Marshal(body)
		if err != nil {
			e.t.Fatal(err)
		}
		r = bytes.NewReader(raw)
	}
	req, err := http.NewRequest(http.MethodPost, e.fakeSrv.URL+path, r)
	if err != nil {
		e.t.Fatal(err)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		e.t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode >= 300 {
		e.t.Fatalf("fake %s = %d", path, resp.StatusCode)
	}
}

func (e *env) fakeDelete(path string) {
	e.t.Helper()
	req, err := http.NewRequest(http.MethodDelete, e.fakeSrv.URL+path, nil)
	if err != nil {
		e.t.Fatal(err)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		e.t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode >= 300 {
		e.t.Fatalf("fake DELETE %s = %d", path, resp.StatusCode)
	}
}

// events returns the live events of the user's app calendar in the fake.
func (e *env) events(userID string) []fake.Event {
	e.t.Helper()
	return e.calendarEvents(e.appCal[userID])
}

func (e *env) calendarEvents(calendarID string) []fake.Event {
	e.t.Helper()
	resp, err := http.Get(e.fakeSrv.URL + "/_fake/events/" + url.PathEscape(calendarID))
	if err != nil {
		e.t.Fatal(err)
	}
	defer resp.Body.Close()
	var body struct {
		Items []fake.Event `json:"items"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&body); err != nil {
		e.t.Fatal(err)
	}
	return body.Items
}

// addTask stores a task in the list through SQL with one outbox row.
func (e *env) addTask(listID, date, clock string, assignee *string) {
	e.t.Helper()
	e.exec(`INSERT INTO tasks (id, list_id, title, date, time, assignee_id, created_by)
		VALUES ($1, $2, 'Dentist', NULLIF($3, '')::date, NULLIF($4, '')::time, $5, $6)`,
		taskID, listID, date, clock, assignee, userA)
	e.enqueue()
}

func (e *env) enqueue() {
	e.t.Helper()
	e.exec(`INSERT INTO calendar_outbox (task_id, next_attempt_at) VALUES ($1, now() - interval '1 minute')`, taskID)
}

func (e *env) push() {
	e.t.Helper()
	if err := e.pusher.RunOnce(e.ctx); err != nil {
		e.t.Fatalf("push: %v", err)
	}
}

func (e *env) poll() {
	e.t.Helper()
	if err := e.poller.RunOnce(e.ctx); err != nil {
		e.t.Fatalf("poll: %v", err)
	}
}

// googleClient returns a Google client of the connected user.
func (e *env) googleClient(userID string) *google.Client {
	e.t.Helper()
	ts, err := e.tokens.TokenSource(e.ctx, userID)
	if err != nil {
		e.t.Fatal(err)
	}
	return google.NewClient(e.ctx, e.fakeSrv.URL, ts)
}

// timedGoogleEvent is a one-hour event that starts at the full hour of at.
func timedGoogleEvent(summary string, at time.Time) google.Event {
	start := at.UTC().Truncate(time.Hour)
	return google.Event{
		Summary: summary,
		Start:   &google.EventTime{DateTime: start.Format(time.RFC3339)},
		End:     &google.EventTime{DateTime: start.Add(time.Hour).Format(time.RFC3339)},
	}
}

func strs(e *env, sql string, args ...any) []string {
	e.t.Helper()
	rows, err := e.pool.Query(e.ctx, sql, args...)
	if err != nil {
		e.t.Fatal(err)
	}
	out, err := pgx.CollectRows(rows, pgx.RowTo[string])
	if err != nil {
		e.t.Fatal(err)
	}
	return out
}
