package google_test

import (
	"context"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"golang.org/x/oauth2"

	"github.com/KaloyanYosifov/todo-grande/api/internal/google"
)

func TestListCalendars(t *testing.T) {
	c, _ := newClient(t)
	cals, err := c.ListCalendars(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if len(cals) != 2 || cals[0].ID != "primary" || !cals[0].Primary || cals[1].Summary != "Work" {
		t.Errorf("calendars = %+v", cals)
	}
}

func TestCreateAppCalendar(t *testing.T) {
	c, _ := newClient(t)
	ctx := context.Background()
	cal, err := c.CreateCalendar(ctx, "Todo Grande", "Europe/Sofia")
	if err != nil {
		t.Fatal(err)
	}
	if cal.ID == "" || cal.Summary != "Todo Grande" {
		t.Fatalf("calendar = %+v", cal)
	}
	got, err := c.GetCalendar(ctx, cal.ID)
	if err != nil || got.ID != cal.ID {
		t.Errorf("GetCalendar = %+v, %v", got, err)
	}
	if _, err := c.GetCalendar(ctx, "missing"); !errors.Is(err, google.ErrNotFound) {
		t.Errorf("GetCalendar(missing) error = %v, want ErrNotFound", err)
	}
}

func timedEvent(summary string) google.Event {
	return google.Event{
		Summary:      summary,
		Start:        &google.EventTime{DateTime: "2026-12-16T15:00:00+02:00", TimeZone: "Europe/Sofia"},
		End:          &google.EventTime{DateTime: "2026-12-16T16:00:00+02:00", TimeZone: "Europe/Sofia"},
		Reminders:    &google.Reminders{Overrides: []google.Reminder{{Method: "popup", Minutes: 30}}},
		PrivateProps: map[string]string{"taskId": "t1"},
	}
}

func TestEventRoundTrip(t *testing.T) {
	c, _ := newClient(t)
	ctx := context.Background()

	ev, err := c.InsertEvent(ctx, "primary", timedEvent("Dentist"))
	if err != nil {
		t.Fatal(err)
	}
	if ev.ID == "" || ev.Etag == "" || ev.Updated.IsZero() || ev.PrivateProps["taskId"] != "t1" ||
		ev.Reminders == nil || len(ev.Reminders.Overrides) != 1 {
		t.Fatalf("inserted = %+v", ev)
	}

	events, token, err := c.ListEvents(ctx, "primary", "", time.Date(2026, 12, 1, 0, 0, 0, 0, time.UTC), time.Date(2027, 1, 1, 0, 0, 0, 0, time.UTC))
	if err != nil || len(events) != 1 || token == "" {
		t.Fatalf("full list = %+v %q %v", events, token, err)
	}

	patch := timedEvent("Dentist (moved)")
	patched, err := c.PatchEvent(ctx, "primary", ev.ID, "", patch)
	if err != nil || patched.Summary != "Dentist (moved)" || patched.Etag == ev.Etag {
		t.Fatalf("patched = %+v %v", patched, err)
	}
	if err := c.DeleteEvent(ctx, "primary", ev.ID, ""); err != nil {
		t.Fatal(err)
	}
	// A second delete of a gone event is not an error.
	if err := c.DeleteEvent(ctx, "primary", ev.ID, ""); err != nil {
		t.Errorf("second delete: %v", err)
	}

	events, next, err := c.ListEvents(ctx, "primary", token, time.Time{}, time.Time{})
	if err != nil || len(events) != 1 || events[0].Status != "cancelled" || next == "" {
		t.Fatalf("delta = %+v %q %v", events, next, err)
	}
}

func TestPatchClearsReminders(t *testing.T) {
	c, _ := newClient(t)
	ctx := context.Background()

	ev, err := c.InsertEvent(ctx, "primary", timedEvent("Dentist"))
	if err != nil {
		t.Fatal(err)
	}
	patch := timedEvent("Dentist")
	patch.Reminders = &google.Reminders{Overrides: []google.Reminder{}}
	patched, err := c.PatchEvent(ctx, "primary", ev.ID, "", patch)
	if err != nil {
		t.Fatal(err)
	}
	if patched.Reminders == nil || patched.Reminders.UseDefault || len(patched.Reminders.Overrides) != 0 {
		t.Errorf("reminders = %+v", patched.Reminders)
	}
}

func TestListEventsFollowsPages(t *testing.T) {
	c, _ := newClient(t)
	ctx := context.Background()
	c.PageSize = 2
	for _, s := range []string{"a", "b", "c", "d", "e"} {
		if _, err := c.InsertEvent(ctx, "work", timedEvent(s)); err != nil {
			t.Fatal(err)
		}
	}
	events, token, err := c.ListEvents(ctx, "work", "", time.Time{}, time.Time{})
	if err != nil || len(events) != 5 || token == "" {
		t.Fatalf("list = %d events, %q, %v", len(events), token, err)
	}
}

func Test410GivesErrSyncTokenGone(t *testing.T) {
	c, srv := newClient(t)
	ctx := context.Background()
	_, token, err := c.ListEvents(ctx, "primary", "", time.Time{}, time.Time{})
	if err != nil {
		t.Fatal(err)
	}
	resp, err := http.Post(srv.URL+"/_fake/expire-tokens", "", nil)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if _, _, err := c.ListEvents(ctx, "primary", token, time.Time{}, time.Time{}); !errors.Is(err, google.ErrSyncTokenGone) {
		t.Errorf("error = %v, want ErrSyncTokenGone", err)
	}
}

func Test429Retry(t *testing.T) {
	c, srv := newClient(t)
	var waits []time.Duration
	c.Sleep = func(d time.Duration) { waits = append(waits, d) }
	ctx := context.Background()

	fail := func(n string) {
		resp, err := http.Post(srv.URL+"/_fake/fail/"+n, "", nil)
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
	}
	fail("1")
	if _, err := c.ListCalendars(ctx); err != nil {
		t.Fatalf("one 429 then success: %v", err)
	}
	if len(waits) != 1 {
		t.Errorf("waits = %v, want one", waits)
	}

	fail("2")
	_, err := c.ListCalendars(ctx)
	var apiErr *google.APIError
	if !errors.As(err, &apiErr) || apiErr.Status != http.StatusTooManyRequests || !apiErr.Temporary() {
		t.Errorf("two 429s: error = %v, want a temporary 429 APIError", err)
	}
}

// Google needs the same parameters as the first read with a sync token, so
// recurring events stay single instances.
func TestListEventsWithSyncTokenKeepsSingleEvents(t *testing.T) {
	var query string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		query = r.URL.RawQuery
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"items":[],"nextSyncToken":"t2"}`))
	}))
	t.Cleanup(srv.Close)
	c := google.NewClient(context.Background(), srv.URL, oauth2.StaticTokenSource(&oauth2.Token{AccessToken: "x"}))
	if _, _, err := c.ListEvents(context.Background(), "work", "t1", time.Time{}, time.Time{}); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(query, "singleEvents=true") || !strings.Contains(query, "syncToken=t1") {
		t.Errorf("query = %q, want singleEvents=true with the sync token", query)
	}
}

func TestRateLimit403IsTemporary(t *testing.T) {
	c, srv := newClient(t)
	ctx := context.Background()
	for _, tc := range []struct {
		reason string
		want   bool
	}{
		{"rateLimitExceeded", true},
		{"userRateLimitExceeded", true},
		{"forbidden", false},
		{"", false},
	} {
		path := srv.URL + "/_fake/fail/1?status=403"
		if tc.reason != "" {
			path += "&reason=" + tc.reason
		}
		resp, err := http.Post(path, "", nil)
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		_, err = c.ListCalendars(ctx)
		var apiErr *google.APIError
		if !errors.As(err, &apiErr) || apiErr.Status != http.StatusForbidden {
			t.Fatalf("reason %q: error = %v, want a 403 APIError", tc.reason, err)
		}
		if apiErr.Temporary() != tc.want {
			t.Errorf("reason %q: Temporary() = %v, want %v", tc.reason, apiErr.Temporary(), tc.want)
		}
	}
}

// waitingServer answers only when the request context ends. It reads the
// body first, because the server sees a closed connection only after that.
func waitingServer(t *testing.T) *httptest.Server {
	t.Helper()
	srv := httptest.NewServer(http.HandlerFunc(func(_ http.ResponseWriter, r *http.Request) {
		_, _ = io.Copy(io.Discard, r.Body)
		<-r.Context().Done()
	}))
	t.Cleanup(srv.Close)
	return srv
}

func TestRequestTimeout(t *testing.T) {
	t.Cleanup(google.SetRequestTimeout(50 * time.Millisecond))
	srv := waitingServer(t)
	c := google.NewClient(context.Background(), srv.URL, oauth2.StaticTokenSource(&oauth2.Token{AccessToken: "x"}))
	start := time.Now()
	if _, err := c.ListCalendars(context.Background()); err == nil {
		t.Fatal("ListCalendars of a server that waits gave no error")
	}
	if d := time.Since(start); d > 2*time.Second {
		t.Errorf("ListCalendars took %v, want less than 2s", d)
	}
}

func TestTokenRequestTimeout(t *testing.T) {
	t.Cleanup(google.SetRequestTimeout(50 * time.Millisecond))
	pool := setupDB(t)
	srv := waitingServer(t)
	cfg := google.OAuthConfig("client-id", "client-secret", srv.URL+"/auth", srv.URL+"/token", "http://app.test/cb")
	store := &google.TokenStore{Pool: pool, Key: testKey, OAuth: cfg}
	ctx := context.Background()
	if err := store.Save(ctx, pool, userA, "refresh-a", ""); err != nil {
		t.Fatal(err)
	}
	ts, err := store.TokenSource(ctx, userA)
	if err != nil {
		t.Fatal(err)
	}
	start := time.Now()
	if _, err := ts.Token(); err == nil {
		t.Fatal("Token() of a token endpoint that waits gave no error")
	}
	if d := time.Since(start); d > 2*time.Second {
		t.Errorf("Token() took %v, want less than 2s", d)
	}
}

func TestLongRetryAfterDoesNotSleep(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Retry-After", "3600")
		w.WriteHeader(http.StatusTooManyRequests)
	}))
	t.Cleanup(srv.Close)
	c := google.NewClient(context.Background(), srv.URL, oauth2.StaticTokenSource(&oauth2.Token{AccessToken: "x"}))
	slept := false
	c.Sleep = func(time.Duration) { slept = true }
	_, err := c.ListCalendars(context.Background())
	var apiErr *google.APIError
	if !errors.As(err, &apiErr) || apiErr.Status != http.StatusTooManyRequests || !apiErr.Temporary() {
		t.Errorf("error = %v, want a temporary 429 APIError", err)
	}
	if slept {
		t.Error("Sleep was called for a Retry-After of one hour")
	}
}

func TestFindTaskEvent(t *testing.T) {
	c, _ := newClient(t)
	ctx := context.Background()
	first, err := c.InsertEvent(ctx, "primary", timedEvent("Dentist"))
	if err != nil {
		t.Fatal(err)
	}
	other := timedEvent("Gym")
	other.PrivateProps = map[string]string{google.TaskPropKey: "t2"}
	second, err := c.InsertEvent(ctx, "primary", other)
	if err != nil {
		t.Fatal(err)
	}
	got, err := c.FindTaskEvent(ctx, "primary", "t2")
	if err != nil || got.ID != second.ID {
		t.Errorf("FindTaskEvent(t2) = %+v, %v, want %s", got, err, second.ID)
	}
	if _, err := c.FindTaskEvent(ctx, "primary", "unknown"); !errors.Is(err, google.ErrNotFound) {
		t.Errorf("FindTaskEvent(unknown) error = %v, want ErrNotFound", err)
	}
	if err := c.DeleteEvent(ctx, "primary", first.ID, ""); err != nil {
		t.Fatal(err)
	}
	if _, err := c.FindTaskEvent(ctx, "primary", "t1"); !errors.Is(err, google.ErrNotFound) {
		t.Errorf("FindTaskEvent of a deleted event: error = %v, want ErrNotFound", err)
	}
}

func TestWritesWithAnEtagKeepAChangedEvent(t *testing.T) {
	c, _ := newClient(t)
	ctx := context.Background()
	old, err := c.InsertEvent(ctx, "primary", timedEvent("Dentist"))
	if err != nil {
		t.Fatal(err)
	}
	cur, err := c.PatchEvent(ctx, "primary", old.ID, old.Etag, timedEvent("Moved"))
	if err != nil {
		t.Fatalf("patch with the current etag: %v", err)
	}
	if _, err := c.PatchEvent(ctx, "primary", old.ID, old.Etag, timedEvent("Late")); !errors.Is(err, google.ErrChanged) {
		t.Errorf("patch with an old etag = %v, want ErrChanged", err)
	}
	if err := c.DeleteEvent(ctx, "primary", old.ID, old.Etag); !errors.Is(err, google.ErrChanged) {
		t.Errorf("delete with an old etag = %v, want ErrChanged", err)
	}
	got, err := c.GetEvent(ctx, "primary", old.ID)
	if err != nil || got.Summary != "Moved" || got.Etag != cur.Etag {
		t.Errorf("event = %+v, %v, want Moved with the last etag", got, err)
	}
	if _, err := c.GetEvent(ctx, "primary", "none"); !errors.Is(err, google.ErrNotFound) {
		t.Errorf("unknown event = %v, want ErrNotFound", err)
	}
}
