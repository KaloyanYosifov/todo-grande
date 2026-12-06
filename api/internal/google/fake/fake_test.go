package fake_test

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"

	"github.com/KaloyanYosifov/todo-grande/api/internal/google/fake"
)

type client struct {
	t     *testing.T
	srv   *httptest.Server
	token string
}

func start(t *testing.T) (*client, *fake.Server) {
	t.Helper()
	now := time.Date(2026, 12, 6, 10, 0, 0, 0, time.UTC)
	f := fake.New(fake.Options{Now: func() time.Time { now = now.Add(time.Second); return now }})
	srv := httptest.NewServer(f)
	t.Cleanup(srv.Close)
	return &client{t: t, srv: srv}, f
}

func (c *client) do(method, path string, body any) (int, []byte, http.Header) {
	c.t.Helper()
	var r io.Reader
	if body != nil {
		raw, err := json.Marshal(body)
		if err != nil {
			c.t.Fatal(err)
		}
		r = bytes.NewReader(raw)
	}
	req, err := http.NewRequest(method, c.srv.URL+path, r)
	if err != nil {
		c.t.Fatal(err)
	}
	if c.token != "" {
		req.Header.Set("Authorization", "Bearer "+c.token)
	}
	cl := &http.Client{CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	resp, err := cl.Do(req)
	if err != nil {
		c.t.Fatal(err)
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(resp.Body)
	return resp.StatusCode, raw, resp.Header
}

func (c *client) tokenGrant(form url.Values) (int, map[string]any) {
	c.t.Helper()
	resp, err := http.PostForm(c.srv.URL+"/token", form)
	if err != nil {
		c.t.Fatal(err)
	}
	defer resp.Body.Close()
	var body map[string]any
	_ = json.NewDecoder(resp.Body).Decode(&body)
	return resp.StatusCode, body
}

// signIn runs the auth code flow and keeps the access token. It returns the
// refresh token.
func (c *client) signIn() string {
	c.t.Helper()
	status, _, h := c.do("GET", "/o/oauth2/v2/auth?redirect_uri="+url.QueryEscape("http://app.test/cb?x=1")+"&state=st1", nil)
	if status != http.StatusFound {
		c.t.Fatalf("auth status = %d, want 302", status)
	}
	loc, err := url.Parse(h.Get("Location"))
	if err != nil {
		c.t.Fatal(err)
	}
	if loc.Host != "app.test" || loc.Path != "/cb" || loc.Query().Get("state") != "st1" || loc.Query().Get("code") == "" {
		c.t.Fatalf("redirect = %s", loc)
	}
	status, body := c.tokenGrant(url.Values{"grant_type": {"authorization_code"}, "code": {loc.Query().Get("code")}})
	if status != http.StatusOK {
		c.t.Fatalf("token status = %d, body %v", status, body)
	}
	c.token, _ = body["access_token"].(string)
	rt, _ := body["refresh_token"].(string)
	if c.token == "" || rt == "" {
		c.t.Fatalf("token body = %v", body)
	}
	return rt
}

func decode[T any](t *testing.T, raw []byte) T {
	t.Helper()
	var v T
	if err := json.Unmarshal(raw, &v); err != nil {
		t.Fatalf("decode %s: %v", raw, err)
	}
	return v
}

type eventList struct {
	Items         []fake.Event `json:"items"`
	NextSyncToken string       `json:"nextSyncToken"`
	NextPageToken string       `json:"nextPageToken"`
}

func TestAuthAndToken(t *testing.T) {
	c, _ := start(t)
	rt := c.signIn()

	status, body := c.tokenGrant(url.Values{"grant_type": {"refresh_token"}, "refresh_token": {rt}})
	if status != http.StatusOK || body["access_token"] == "" || body["access_token"] == c.token {
		t.Fatalf("refresh = %d %v, want a new access token", status, body)
	}

	if status, _, _ := c.do("POST", "/_fake/revoke/"+rt, nil); status != http.StatusNoContent {
		t.Fatalf("revoke status = %d", status)
	}
	status, body = c.tokenGrant(url.Values{"grant_type": {"refresh_token"}, "refresh_token": {rt}})
	if status != http.StatusBadRequest || body["error"] != "invalid_grant" {
		t.Fatalf("revoked refresh = %d %v, want 400 invalid_grant", status, body)
	}
}

func TestRevokeAll(t *testing.T) {
	c, _ := start(t)
	rt := c.signIn()
	if status, _, _ := c.do("POST", "/_fake/revoke-all", nil); status != http.StatusNoContent {
		t.Fatalf("revoke-all status = %d", status)
	}
	status, body := c.tokenGrant(url.Values{"grant_type": {"refresh_token"}, "refresh_token": {rt}})
	if status != http.StatusBadRequest || body["error"] != "invalid_grant" {
		t.Fatalf("revoked refresh = %d %v, want 400 invalid_grant", status, body)
	}
	if status, _, _ := c.do("GET", "/calendar/v3/users/me/calendarList", nil); status != http.StatusUnauthorized {
		t.Fatalf("calendar list after revoke-all = %d, want 401", status)
	}
}

func TestCalendarList(t *testing.T) {
	c, _ := start(t)
	c.signIn()
	status, raw, _ := c.do("GET", "/calendar/v3/users/me/calendarList", nil)
	if status != http.StatusOK {
		t.Fatalf("status = %d", status)
	}
	list := decode[struct{ Items []fake.Calendar }](t, raw)
	if len(list.Items) != 2 || list.Items[0].ID != "primary" || list.Items[0].Summary != "Personal" ||
		list.Items[1].ID != "work" || list.Items[1].Summary != "Work" {
		t.Errorf("calendars = %+v", list.Items)
	}
}

func TestCalendarNeedsToken(t *testing.T) {
	c, _ := start(t)
	if status, _, _ := c.do("GET", "/calendar/v3/users/me/calendarList", nil); status != http.StatusUnauthorized {
		t.Errorf("status = %d, want 401", status)
	}
}

func TestInsertCalendar(t *testing.T) {
	c, _ := start(t)
	c.signIn()
	status, raw, _ := c.do("POST", "/calendar/v3/calendars", map[string]string{"summary": "Todo Grande"})
	if status != http.StatusOK {
		t.Fatalf("status = %d %s", status, raw)
	}
	cal := decode[fake.Calendar](t, raw)
	if cal.ID == "" || cal.Summary != "Todo Grande" {
		t.Fatalf("calendar = %+v", cal)
	}
	_, raw, _ = c.do("GET", "/calendar/v3/users/me/calendarList", nil)
	if list := decode[struct{ Items []fake.Calendar }](t, raw); len(list.Items) != 3 || list.Items[2].ID != cal.ID {
		t.Errorf("calendars = %+v", list.Items)
	}
	if status, _, _ := c.do("GET", "/calendar/v3/calendars/"+cal.ID, nil); status != http.StatusOK {
		t.Errorf("get calendar = %d", status)
	}
}

func newEvent(summary string) map[string]any {
	return map[string]any{
		"summary":            summary,
		"start":              map[string]string{"dateTime": "2026-12-16T15:00:00+02:00", "timeZone": "Europe/Sofia"},
		"end":                map[string]string{"dateTime": "2026-12-16T16:00:00+02:00", "timeZone": "Europe/Sofia"},
		"extendedProperties": map[string]any{"private": map[string]string{"taskId": "t1"}},
	}
}

func TestEventsCRUDAndSyncToken(t *testing.T) {
	c, _ := start(t)
	c.signIn()
	base := "/calendar/v3/calendars/primary/events"

	status, raw, _ := c.do("POST", base, newEvent("Dentist"))
	if status != http.StatusOK {
		t.Fatalf("insert = %d %s", status, raw)
	}
	ev := decode[fake.Event](t, raw)
	if ev.ID == "" || ev.Etag == "" || ev.ExtendedProperties.Private["taskId"] != "t1" {
		t.Fatalf("event = %+v", ev)
	}
	_, raw, _ = c.do("POST", base, newEvent("Gym"))
	gym := decode[fake.Event](t, raw)

	_, raw, _ = c.do("GET", base, nil)
	full := decode[eventList](t, raw)
	if len(full.Items) != 2 || full.NextSyncToken == "" {
		t.Fatalf("full list = %+v", full)
	}

	status, raw, _ = c.do("PATCH", base+"/"+ev.ID, map[string]any{"summary": "Dentist (moved)"})
	patched := decode[fake.Event](t, raw)
	if status != http.StatusOK || patched.Summary != "Dentist (moved)" || patched.Etag == ev.Etag ||
		patched.ExtendedProperties.Private["taskId"] != "t1" {
		t.Fatalf("patch = %d %+v", status, patched)
	}
	if status, _, _ := c.do("DELETE", base+"/"+gym.ID, nil); status != http.StatusNoContent {
		t.Fatalf("delete = %d", status)
	}

	_, raw, _ = c.do("GET", base+"?syncToken="+url.QueryEscape(full.NextSyncToken), nil)
	delta := decode[eventList](t, raw)
	if len(delta.Items) != 2 || delta.NextSyncToken == "" {
		t.Fatalf("delta = %+v", delta)
	}
	got := map[string]string{}
	for _, e := range delta.Items {
		got[e.ID] = e.Status
	}
	if got[ev.ID] != "confirmed" || got[gym.ID] != "cancelled" {
		t.Errorf("delta statuses = %v", got)
	}

	_, raw, _ = c.do("GET", base+"?syncToken="+url.QueryEscape(delta.NextSyncToken), nil)
	if empty := decode[eventList](t, raw); len(empty.Items) != 0 {
		t.Errorf("no-change delta = %+v", empty.Items)
	}

	if status, _, _ := c.do("POST", "/_fake/expire-tokens", nil); status != http.StatusNoContent {
		t.Fatalf("expire = %d", status)
	}
	if status, _, _ := c.do("GET", base+"?syncToken="+url.QueryEscape(delta.NextSyncToken), nil); status != http.StatusGone {
		t.Errorf("expired token = %d, want 410", status)
	}
}

func TestEventsPagesAndTimeRange(t *testing.T) {
	c, _ := start(t)
	c.signIn()
	base := "/calendar/v3/calendars/work/events"
	for _, s := range []string{"a", "b", "c"} {
		c.do("POST", base, newEvent(s))
	}
	_, raw, _ := c.do("GET", base+"?maxResults=2", nil)
	p1 := decode[eventList](t, raw)
	if len(p1.Items) != 2 || p1.NextPageToken == "" || p1.NextSyncToken != "" {
		t.Fatalf("page 1 = %+v", p1)
	}
	_, raw, _ = c.do("GET", base+"?maxResults=2&pageToken="+p1.NextPageToken, nil)
	p2 := decode[eventList](t, raw)
	if len(p2.Items) != 1 || p2.NextSyncToken == "" {
		t.Fatalf("page 2 = %+v", p2)
	}
	_, raw, _ = c.do("GET", base+"?timeMin="+url.QueryEscape("2026-12-17T00:00:00Z"), nil)
	if later := decode[eventList](t, raw); len(later.Items) != 0 {
		t.Errorf("timeMin filter = %+v", later.Items)
	}
}

func TestControlEndpoints(t *testing.T) {
	c, _ := start(t)
	c.signIn()
	base := "/calendar/v3/calendars/primary/events"
	_, raw, _ := c.do("POST", base, newEvent("Dentist"))
	ev := decode[fake.Event](t, raw)

	status, raw, _ := c.do("POST", "/_fake/events/primary/"+ev.ID,
		map[string]any{"start": map[string]string{"dateTime": "2026-12-16T16:00:00+02:00"}})
	moved := decode[fake.Event](t, raw)
	if status != http.StatusOK || moved.Start.DateTime != "2026-12-16T16:00:00+02:00" || moved.Etag == ev.Etag || moved.Updated <= ev.Updated {
		t.Fatalf("user edit = %d %+v", status, moved)
	}

	_, raw, _ = c.do("GET", "/_fake/events/primary", nil)
	if list := decode[eventList](t, raw); len(list.Items) != 1 || list.Items[0].ID != ev.ID {
		t.Errorf("fake list = %+v", list.Items)
	}

	if status, _, _ := c.do("DELETE", "/_fake/events/primary/"+ev.ID, nil); status != http.StatusNoContent {
		t.Fatalf("user delete = %d", status)
	}
	if status, _, _ := c.do("GET", base+"/"+ev.ID, nil); status != http.StatusOK {
		t.Errorf("get cancelled event = %d, want 200", status)
	}
	if status, _, _ := c.do("PATCH", base+"/"+ev.ID, map[string]any{"summary": "x"}); status != http.StatusGone {
		t.Errorf("patch deleted = %d, want 410", status)
	}

	if status, _, _ := c.do("POST", "/_fake/fail/2", nil); status != http.StatusNoContent {
		t.Fatalf("fail = %d", status)
	}
	for i := range 2 {
		status, _, h := c.do("GET", "/calendar/v3/users/me/calendarList", nil)
		if status != http.StatusTooManyRequests || h.Get("Retry-After") == "" {
			t.Errorf("call %d = %d, want 429 with Retry-After", i, status)
		}
	}
	if status, _, _ := c.do("GET", "/calendar/v3/users/me/calendarList", nil); status != http.StatusOK {
		t.Errorf("after failures = %d, want 200", status)
	}

	c.do("POST", "/_fake/fail/1?status=400", nil)
	status, raw, _ = c.do("GET", "/calendar/v3/users/me/calendarList", nil)
	if status != http.StatusBadRequest || !strings.Contains(string(raw), "fake failure") {
		t.Errorf("status failure = %d %s", status, raw)
	}
}
