package google_test

import (
	"context"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"net/url"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/KaloyanYosifov/auth/authverify"
	"github.com/KaloyanYosifov/auth/authverify/authverifytest"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/KaloyanYosifov/todo-grande/api/internal/google"
	"github.com/KaloyanYosifov/todo-grande/api/internal/google/fake"
)

const publicURL = "http://app.test"

type connectEnv struct {
	t       *testing.T
	pool    *pgxpool.Pool
	fake    *fake.Server
	fakeSrv *httptest.Server
	issuer  *authverifytest.Issuer
	mux     *http.ServeMux
	svc     *google.Service
	now     time.Time
}

func setupConnect(t *testing.T) *connectEnv {
	t.Helper()
	pool := setupDB(t)
	f, srv := startFake(t)
	e := &connectEnv{t: t, pool: pool, fake: f, fakeSrv: srv, issuer: authverifytest.NewIssuer(t),
		mux: http.NewServeMux(), now: time.Now()}
	verifier, err := authverify.New(e.issuer.Config("tg-api"))
	if err != nil {
		t.Fatal(err)
	}
	e.svc = &google.Service{
		Pool:      pool,
		Tokens:    &google.TokenStore{Pool: pool, Key: testKey, OAuth: oauthConfig(srv)},
		APIBase:   srv.URL,
		PublicURL: publicURL,
		Logger:    slog.New(slog.NewTextHandler(io.Discard, nil)),
		Now:       func() time.Time { return e.now },
	}
	e.svc.Register(e.mux, verifier.RequireUser)
	return e
}

func (e *connectEnv) do(userID, method, target string) *httptest.ResponseRecorder {
	e.t.Helper()
	req := httptest.NewRequest(method, target, nil)
	if userID != "" {
		tok := e.issuer.Token(e.t, userID, "user@example.com", "tg-api")
		req.Header.Set("Authorization", "Bearer "+tok)
	}
	rec := httptest.NewRecorder()
	e.mux.ServeHTTP(rec, req)
	return rec
}

// connectURL calls POST /api/google/connect and returns the auth URL.
func (e *connectEnv) connectURL(userID string) *url.URL {
	e.t.Helper()
	rec := e.do(userID, http.MethodPost, "/api/google/connect")
	if rec.Code != http.StatusOK {
		e.t.Fatalf("connect = %d %s", rec.Code, rec.Body.String())
	}
	var body struct {
		URL string `json:"url"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		e.t.Fatal(err)
	}
	u, err := url.Parse(body.URL)
	if err != nil {
		e.t.Fatal(err)
	}
	return u
}

// connect runs the whole flow for the user and returns the callback answer.
func (e *connectEnv) connect(userID string) *httptest.ResponseRecorder {
	e.t.Helper()
	authURL := e.connectURL(userID)
	noRedirect := &http.Client{CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	resp, err := noRedirect.Get(authURL.String())
	if err != nil {
		e.t.Fatal(err)
	}
	resp.Body.Close()
	cb, err := url.Parse(resp.Header.Get("Location"))
	if err != nil {
		e.t.Fatal(err)
	}
	if cb.Path != "/api/google/callback" {
		e.t.Fatalf("callback path = %s", cb.Path)
	}
	return e.do("", http.MethodGet, cb.RequestURI())
}

func location(t *testing.T, rec *httptest.ResponseRecorder) string {
	t.Helper()
	if rec.Code != http.StatusFound && rec.Code != http.StatusSeeOther {
		t.Fatalf("status = %d, want a redirect (body %s)", rec.Code, rec.Body.String())
	}
	return rec.Header().Get("Location")
}

func (e *connectEnv) count(sql string, args ...any) int {
	e.t.Helper()
	var n int
	if err := e.pool.QueryRow(context.Background(), sql, args...).Scan(&n); err != nil {
		e.t.Fatalf("count %q: %v", sql, err)
	}
	return n
}

func TestConnectURL(t *testing.T) {
	e := setupConnect(t)
	u := e.connectURL(userA)
	q := u.Query()
	if q.Get("access_type") != "offline" || q.Get("prompt") != "consent" || q.Get("code_challenge_method") != "S256" ||
		q.Get("code_challenge") == "" || q.Get("state") == "" {
		t.Errorf("auth URL query = %v", q)
	}
	scopes := strings.Fields(q.Get("scope"))
	slices.Sort(scopes)
	wantScopes := []string{
		"https://www.googleapis.com/auth/calendar.app.created",
		"https://www.googleapis.com/auth/calendar.calendarlist.readonly",
		"https://www.googleapis.com/auth/calendar.events.readonly",
	}
	if !slices.Equal(scopes, wantScopes) {
		t.Errorf("scopes = %v, want %v", scopes, wantScopes)
	}
	var expires time.Time
	err := e.pool.QueryRow(context.Background(),
		`SELECT expires_at FROM google_oauth_states WHERE state = $1 AND user_id = $2`, q.Get("state"), userA).Scan(&expires)
	if err != nil {
		t.Fatalf("state row: %v", err)
	}
	if d := expires.Sub(e.now); d < 9*time.Minute || d > 11*time.Minute {
		t.Errorf("state expires in %v, want 10 minutes", d)
	}
}

func TestCallbackSuccess(t *testing.T) {
	e := setupConnect(t)
	if got := location(t, e.connect(userA)); got != publicURL+"/#/settings?google=connected" {
		t.Fatalf("redirect = %s", got)
	}
	var sealed []byte
	var appCal string
	err := e.pool.QueryRow(context.Background(),
		`SELECT refresh_token_sealed, app_calendar_id FROM google_accounts WHERE user_id = $1`, userA).Scan(&sealed, &appCal)
	if err != nil || len(sealed) == 0 || appCal == "" {
		t.Fatalf("google_accounts = (%d bytes, %q), %v", len(sealed), appCal, err)
	}
	rows, err := e.pool.Query(context.Background(),
		`SELECT google_calendar_id, shown, is_app_calendar FROM calendars WHERE user_id = $1 ORDER BY google_calendar_id`, userA)
	if err != nil {
		t.Fatal(err)
	}
	got := map[string][2]bool{}
	for rows.Next() {
		var id string
		var shown, isApp bool
		if err := rows.Scan(&id, &shown, &isApp); err != nil {
			t.Fatal(err)
		}
		got[id] = [2]bool{shown, isApp}
	}
	want := map[string][2]bool{"primary": {true, false}, "work": {false, false}, appCal: {true, true}}
	if len(got) != 3 || got["primary"] != want["primary"] || got["work"] != want["work"] || got[appCal] != want[appCal] {
		t.Errorf("calendars = %v, want %v", got, want)
	}
	if n := e.count(`SELECT count(*) FROM google_status WHERE user_id = $1 AND status = 'ok'`, userA); n != 1 {
		t.Errorf("google_status ok rows = %d, want 1", n)
	}
	if n := e.count(`SELECT count(*) FROM google_oauth_states`); n != 0 {
		t.Errorf("state rows = %d, want 0", n)
	}
}

func TestCallbackBadState(t *testing.T) {
	e := setupConnect(t)
	want := publicURL + "/#/settings?google=error&reason=state"
	if got := location(t, e.do("", http.MethodGet, "/api/google/callback?code=x&state=unknown")); got != want {
		t.Errorf("unknown state redirect = %s", got)
	}

	state := e.connectURL(userA).Query().Get("state")
	e.now = e.now.Add(11 * time.Minute)
	if got := location(t, e.do("", http.MethodGet, "/api/google/callback?code=x&state="+url.QueryEscape(state))); got != want {
		t.Errorf("expired state redirect = %s", got)
	}
	if n := e.count(`SELECT count(*) FROM google_accounts`); n != 0 {
		t.Errorf("google_accounts rows = %d, want 0", n)
	}
}

func TestCallbackDenied(t *testing.T) {
	e := setupConnect(t)
	state := e.connectURL(userA).Query().Get("state")
	got := location(t, e.do("", http.MethodGet, "/api/google/callback?error=access_denied&state="+url.QueryEscape(state)))
	if got != publicURL+"/#/settings?google=error&reason=denied" {
		t.Errorf("redirect = %s", got)
	}
	if n := e.count(`SELECT count(*) FROM google_accounts`); n != 0 {
		t.Errorf("google_accounts rows = %d, want 0", n)
	}
}

func TestReconnectKeepsCalendar(t *testing.T) {
	e := setupConnect(t)
	location(t, e.connect(userA))
	appCal := func() string {
		var id string
		if err := e.pool.QueryRow(context.Background(), `SELECT app_calendar_id FROM google_accounts WHERE user_id = $1`, userA).Scan(&id); err != nil {
			t.Fatal(err)
		}
		return id
	}
	first := appCal()
	location(t, e.connect(userA))
	if second := appCal(); second != first {
		t.Errorf("app calendar = %s after reconnect, want %s", second, first)
	}
	if n := e.count(`SELECT count(*) FROM calendars WHERE user_id = $1 AND is_app_calendar`, userA); n != 1 {
		t.Errorf("app calendars = %d, want 1", n)
	}
}

// A reconnect finds the events of the reused app calendar again, so the push
// updates them and does not make a second event. Each dated task goes to the
// outbox.
func TestReconnectFindsEventsAndQueuesTasks(t *testing.T) {
	e := setupConnect(t)
	ctx := context.Background()
	const listID = "9a8b7c6d-5e4f-4a3b-8c2d-1e0f9a8b7c6d"
	const taskID = "2b3c4d5e-6f70-4a81-9b2c-3d4e5f607182"
	const oldTaskID = "3c4d5e6f-7081-4b92-8c3d-4e5f60718293"
	const oldOtherTaskID = "4d5e6f70-8192-4ca3-9d4e-5f6071829304"
	const undatedTaskID = "5e6f7081-92a3-4db4-8e5f-607182930415"
	_, err := e.pool.Exec(ctx, `
		INSERT INTO lists (id, owner_id, name, is_inbox) VALUES ('`+listID+`', '`+userA+`', 'Inbox', true);
		INSERT INTO list_members (list_id, user_id, role) VALUES ('`+listID+`', '`+userA+`', 'owner');
		INSERT INTO tasks (id, list_id, title, date, assignee_id, created_by) VALUES
			('`+taskID+`', '`+listID+`', 'Dentist', CURRENT_DATE + 7, NULL, '`+userA+`'),
			('`+oldTaskID+`', '`+listID+`', 'Gym', CURRENT_DATE - 7, NULL, '`+userA+`'),
			('`+oldOtherTaskID+`', '`+listID+`', 'Bins', CURRENT_DATE - 7, '`+userB+`', '`+userA+`'),
			('`+undatedTaskID+`', '`+listID+`', 'Paint', NULL, NULL, '`+userA+`');
		INSERT INTO task_events (task_id, user_id, google_event_id, status) VALUES
			('`+oldOtherTaskID+`', '`+userA+`', 'ev-old', 'ok'),
			('`+undatedTaskID+`', '`+userA+`', 'ev-undated', 'ok')`)
	if err != nil {
		t.Fatal(err)
	}
	location(t, e.connect(userA))
	if n := e.count(`SELECT count(*) FROM calendar_outbox WHERE task_id = $1`, taskID); n != 1 {
		t.Errorf("outbox rows after connect = %d, want 1", n)
	}
	if n := e.count(`SELECT count(*) FROM calendar_outbox WHERE task_id = $1`, oldTaskID); n != 0 {
		t.Errorf("outbox rows of an old task after connect = %d, want 0", n)
	}
	// The old event of a task of another person must go away.
	if n := e.count(`SELECT count(*) FROM calendar_outbox WHERE task_id = $1`, oldOtherTaskID); n != 1 {
		t.Errorf("outbox rows of an old task with an event after connect = %d, want 1", n)
	}
	// The event of a task that lost its date must go away.
	if n := e.count(`SELECT count(*) FROM calendar_outbox WHERE task_id = $1`, undatedTaskID); n != 1 {
		t.Errorf("outbox rows of an undated task with an event after connect = %d, want 1", n)
	}

	var appCal string
	if err := e.pool.QueryRow(ctx, `SELECT app_calendar_id FROM google_accounts WHERE user_id = $1`, userA).Scan(&appCal); err != nil {
		t.Fatal(err)
	}
	ts, err := e.svc.Tokens.TokenSource(ctx, userA)
	if err != nil {
		t.Fatal(err)
	}
	ev, err := google.NewClient(ctx, e.fakeSrv.URL, ts).InsertEvent(ctx, appCal, google.Event{
		Summary:      "Dentist",
		Start:        &google.EventTime{Date: time.Now().AddDate(0, 0, 7).Format(time.DateOnly)},
		End:          &google.EventTime{Date: time.Now().AddDate(0, 0, 8).Format(time.DateOnly)},
		PrivateProps: map[string]string{google.TaskPropKey: taskID},
	})
	if err != nil {
		t.Fatal(err)
	}
	if rec := e.do(userA, http.MethodPost, "/api/google/disconnect"); rec.Code != http.StatusNoContent {
		t.Fatalf("disconnect = %d", rec.Code)
	}
	location(t, e.connect(userA))
	if n := e.count(`SELECT count(*) FROM task_events WHERE task_id = $1 AND user_id = $2 AND google_event_id = $3`,
		taskID, userA, ev.ID); n != 1 {
		t.Errorf("task_events of the found event = %d, want 1", n)
	}
}

func TestDisconnect(t *testing.T) {
	e := setupConnect(t)
	location(t, e.connect(userA))
	ctx := context.Background()
	_, err := e.pool.Exec(ctx, `
		INSERT INTO calendar_events (user_id, calendar_id, google_event_id, title, start_at, end_at)
		SELECT user_id, id, 'ev1', 'Dentist', now(), now() + interval '1 hour' FROM calendars
		WHERE user_id = $1 AND google_calendar_id = 'primary'`, userA)
	if err != nil {
		t.Fatal(err)
	}
	_, err = e.pool.Exec(ctx,
		`INSERT INTO task_events (task_id, user_id, google_event_id, status) VALUES (gen_random_uuid(), $1, 'ev2', 'ok')`, userA)
	if err != nil {
		t.Fatal(err)
	}

	if rec := e.do(userA, http.MethodPost, "/api/google/disconnect"); rec.Code != http.StatusNoContent {
		t.Fatalf("disconnect = %d %s", rec.Code, rec.Body.String())
	}
	if n := e.count(`SELECT count(*) FROM google_accounts WHERE user_id = $1 AND refresh_token_sealed IS NOT NULL`, userA); n != 0 {
		t.Errorf("stored tokens = %d, want 0", n)
	}
	if n := e.count(`SELECT count(*) FROM calendars WHERE user_id = $1`, userA); n != 3 {
		t.Errorf("calendars = %d, want 3", n)
	}
	if n := e.count(`SELECT count(*) FROM calendars WHERE user_id = $1 AND shown`, userA); n != 0 {
		t.Errorf("shown calendars = %d, want 0", n)
	}
	if n := e.count(`SELECT count(*) FROM calendar_events WHERE user_id = $1`, userA) + e.count(`SELECT count(*) FROM task_events WHERE user_id = $1`, userA); n != 0 {
		t.Errorf("events left = %d, want 0", n)
	}
	if n := e.count(`SELECT count(*) FROM google_status WHERE user_id = $1 AND status = 'not_connected'`, userA); n != 1 {
		t.Errorf("not_connected rows = %d, want 1", n)
	}
}

func TestSyncNowRateLimit(t *testing.T) {
	e := setupConnect(t)
	var calls []string
	e.svc.SyncNow = func(_ context.Context, userID string) error {
		calls = append(calls, userID)
		return nil
	}
	if rec := e.do(userA, http.MethodPost, "/api/google/sync-now"); rec.Code != http.StatusNoContent {
		t.Fatalf("first = %d", rec.Code)
	}
	if rec := e.do(userA, http.MethodPost, "/api/google/sync-now"); rec.Code != http.StatusTooManyRequests {
		t.Errorf("second = %d, want 429", rec.Code)
	}
	if rec := e.do(userB, http.MethodPost, "/api/google/sync-now"); rec.Code != http.StatusNoContent {
		t.Errorf("other user = %d, want 204", rec.Code)
	}
	e.now = e.now.Add(11 * time.Second)
	if rec := e.do(userA, http.MethodPost, "/api/google/sync-now"); rec.Code != http.StatusNoContent {
		t.Errorf("after 11 s = %d, want 204", rec.Code)
	}
	if len(calls) != 3 {
		t.Errorf("SyncNow calls = %v, want 3", calls)
	}
}
