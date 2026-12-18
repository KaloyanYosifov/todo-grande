package google_test

import (
	"context"
	"errors"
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
	patched, err := c.PatchEvent(ctx, "primary", ev.ID, patch)
	if err != nil || patched.Summary != "Dentist (moved)" || patched.Etag == ev.Etag {
		t.Fatalf("patched = %+v %v", patched, err)
	}
	if err := c.DeleteEvent(ctx, "primary", ev.ID); err != nil {
		t.Fatal(err)
	}
	// A second delete of a gone event is not an error.
	if err := c.DeleteEvent(ctx, "primary", ev.ID); err != nil {
		t.Errorf("second delete: %v", err)
	}

	events, next, err := c.ListEvents(ctx, "primary", token, time.Time{}, time.Time{})
	if err != nil || len(events) != 1 || events[0].Status != "cancelled" || next == "" {
		t.Fatalf("delta = %+v %q %v", events, next, err)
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
