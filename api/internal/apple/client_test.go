package apple

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"

	"github.com/KaloyanYosifov/todo-grande/api/internal/testutil"
)

func newTestClient(t *testing.T) (*Client, *testutil.CalDAV, string) {
	t.Helper()
	srv := testutil.StartCalDAV(t)
	c, err := NewClient(srv.URL, uuid.NewString(), "pw")
	if err != nil {
		t.Fatal(err)
	}
	home, err := c.Home(t.Context())
	if err != nil {
		t.Fatalf("Home: %v", err)
	}
	c.AppCalendar, err = c.CreateCalendar(t.Context(), home, "Todo & Grande")
	if err != nil {
		t.Fatalf("CreateCalendar: %v", err)
	}
	return c, srv, home
}

func TestResolveAllowsOnlyTheCalDAVHosts(t *testing.T) {
	icloud, err := NewClient("https://caldav.icloud.com", "a@example.com", "pw")
	if err != nil {
		t.Fatal(err)
	}
	for href, want := range map[string]string{
		"/123/principal/": "https://caldav.icloud.com/123/principal/",
		"https://p42-caldav.icloud.com:443/123/calendars/": "https://p42-caldav.icloud.com/123/calendars/",
		"/a%40b/": "https://caldav.icloud.com/a@b/",
	} {
		got, err := icloud.resolve(icloud.base, href)
		if err != nil || got.String() != want {
			t.Errorf("resolve(%q) = %v, %v, want %q", href, got, err, want)
		}
	}
	for _, href := range []string{
		"https://evil.example/", "http://p42-caldav.icloud.com/", "https://icloud.com.evil.example/",
		"https://evilicloud.com/", "//evil.example/x", "https://p42-caldav.icloud.com:8443/", "https://u:p@caldav.icloud.com/",
	} {
		if got, err := icloud.resolve(icloud.base, href); err == nil {
			t.Errorf("resolve(%q) = %v, want an error", href, got)
		}
	}
	// A server that is not iCloud does not get the iCloud hosts.
	local := &url.URL{Scheme: "http", Host: "localhost:5232", Path: "/"}
	c := &Client{base: local}
	if _, err := c.resolve(local, "https://p42-caldav.icloud.com/"); err == nil {
		t.Error("a local server resolved an iCloud host")
	}
}

func TestClientDoesNotFollowRedirects(t *testing.T) {
	reached := false
	other := httptest.NewServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) { reached = true }))
	defer other.Close()
	srv := httptest.NewServer(http.RedirectHandler(other.URL, http.StatusFound))
	defer srv.Close()
	c, err := NewClient(srv.URL, "a@example.com", "pw")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := c.Home(t.Context()); err == nil || reached {
		t.Errorf("Home = %v, reached the other server = %v", err, reached)
	}
}

func TestClientErrors(t *testing.T) {
	c, srv, home := newTestClient(t)
	for status, want := range map[int]error{401: ErrRevoked, 404: ErrNotFound, 412: ErrConflict} {
		srv.Fail(status)
		if _, err := c.Calendars(t.Context(), home); !errors.Is(err, want) {
			t.Errorf("status %d = %v, want %v", status, err, want)
		}
	}
	for status, temporary := range map[int]bool{403: false, 429: true, 503: true} {
		srv.Fail(status)
		var se *StatusError
		if _, err := c.Calendars(t.Context(), home); !errors.As(err, &se) || se.Temporary() != temporary {
			t.Errorf("status %d = %v, want temporary %v", status, err, temporary)
		}
	}
}

func TestCalendars(t *testing.T) {
	c, _, home := newTestClient(t)
	for path, body := range map[string]string{
		"work": `<d:displayname>Work</d:displayname><a:calendar-color>#1BADF8FF</a:calendar-color>` +
			`<c:supported-calendar-component-set><c:comp name="VEVENT"/></c:supported-calendar-component-set>`,
		"reminders": `<d:displayname>Reminders</d:displayname>` +
			`<c:supported-calendar-component-set><c:comp name="VTODO"/></c:supported-calendar-component-set>`,
	} {
		if _, err := c.do(t.Context(), "MKCALENDAR", home+path+"/", nil,
			[]byte(`<c:mkcalendar`+xmlNamespaces+`><d:set><d:prop>`+body+`</d:prop></d:set></c:mkcalendar>`)); err != nil {
			t.Fatal(err)
		}
	}
	cals, err := c.Calendars(t.Context(), home)
	if err != nil {
		t.Fatal(err)
	}
	got := map[string]Calendar{}
	for _, cal := range cals {
		got[cal.Name] = cal
	}
	if len(got) != 2 || got["Work"].Color != "#1BADF8" || got["Work"].Tag == "" || got["Todo & Grande"].Href != c.AppCalendar {
		t.Errorf("calendars = %+v, want Work and Todo & Grande", cals)
	}
	for href, want := range map[string]bool{c.AppCalendar: true, home + "missing/": false} {
		if ok, err := c.CalendarExists(t.Context(), href); err != nil || ok != want {
			t.Errorf("CalendarExists(%s) = %v, %v, want %v", href, ok, err, want)
		}
	}
}

func TestShortColor(t *testing.T) {
	for in, want := range map[string]string{"#1BADF8FF": "#1BADF8", "#1badf8": "#1badf8", "": "", "blue": "", "#GGGGGG": "", "1234567": ""} {
		if got := shortColor(in); got != want {
			t.Errorf("shortColor(%q) = %q, want %q", in, got, want)
		}
	}
}

func testObject(t *testing.T, c *Client, title string) (*Object, []byte) {
	t.Helper()
	href, uid := NewHref(c.AppCalendar, uuid.NewString())
	obj := NewObject(href, uid)
	start := time.Date(2026, 12, 16, 13, 0, 0, 0, time.UTC)
	if err := obj.Set(Event{Title: title, Start: start, End: start.Add(time.Hour)}, nil, time.UTC, start); err != nil {
		t.Fatal(err)
	}
	data, err := obj.Encode()
	if err != nil {
		t.Fatal(err)
	}
	return obj, data
}

func TestPutGetDelete(t *testing.T) {
	c, srv, _ := newTestClient(t)
	obj, data := testObject(t, c, "Dentist")
	etag, err := c.Put(t.Context(), obj.Href, "", data)
	if err != nil || etag == "" {
		t.Fatalf("Put = %q, %v", etag, err)
	}
	if _, err := c.Put(t.Context(), obj.Href, "", data); !errors.Is(err, ErrConflict) {
		t.Errorf("Put of an existing event = %v, want ErrConflict", err)
	}
	if _, err := c.Put(t.Context(), obj.Href, `"old"`, data); !errors.Is(err, ErrConflict) {
		t.Errorf("Put with an old etag = %v, want ErrConflict", err)
	}
	got, err := c.Get(t.Context(), obj.Href)
	if err != nil || got.ETag != etag || got.Href != obj.Href || got.Modified.IsZero() {
		t.Fatalf("Get = %+v, %v", got, err)
	}
	etags, err := c.ETags(t.Context(), c.AppCalendar)
	if err != nil || len(etags) != 1 || etags[obj.Href] != etag {
		t.Errorf("ETags = %v, %v", etags, err)
	}
	srv.DropETag()
	again, err := c.Put(t.Context(), obj.Href, etag, data)
	if err != nil || again == "" {
		t.Errorf("Put with no ETag in the answer = %q, %v", again, err)
	}
	for range 2 {
		if err := c.Delete(t.Context(), obj.Href); err != nil {
			t.Errorf("Delete: %v", err)
		}
	}
	if _, err := c.Get(t.Context(), obj.Href); !errors.Is(err, ErrNotFound) {
		t.Errorf("Get after Delete = %v, want ErrNotFound", err)
	}
}

func TestWritesStayInTheAppCalendar(t *testing.T) {
	c, srv, home := newTestClient(t)
	_, data := testObject(t, c, "Dentist")
	for _, href := range []string{home + "work/a.ics", c.AppCalendar, c.AppCalendar + "../work/a.ics", c.AppCalendar + "..", home} {
		if _, err := c.Put(t.Context(), href, "", data); err == nil {
			t.Errorf("Put(%s) was allowed", href)
		}
		if err := c.Delete(t.Context(), href); err == nil {
			t.Errorf("Delete(%s) was allowed", href)
		}
	}
	if n := srv.Requests("PUT") + srv.Requests("DELETE"); n != 0 {
		t.Errorf("%d write requests reached the server", n)
	}
	c.AppCalendar = ""
	if err := c.Delete(context.Background(), "/a.ics"); err == nil {
		t.Error("Delete with no app calendar was allowed")
	}
}

func TestEventsExpandsRecurringEvents(t *testing.T) {
	c, _, _ := newTestClient(t)
	sofia, err := time.LoadLocation("Europe/Sofia")
	if err != nil {
		t.Fatal(err)
	}
	put := func(name string, lines ...string) {
		t.Helper()
		body := strings.Join(append(append([]string{"BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//x//EN", "BEGIN:VEVENT",
			"UID:" + name, "DTSTAMP:20261201T000000Z"}, lines...), "END:VEVENT", "END:VCALENDAR", ""), "\r\n")
		if _, err := c.Put(t.Context(), c.AppCalendar+name+".ics", "", []byte(body)); err != nil {
			t.Fatalf("put %s: %v", name, err)
		}
	}
	put("weekly", "SUMMARY:Standup", "DTSTART;TZID=Europe/Sofia:20261207T090000", "DTEND;TZID=Europe/Sofia:20261207T093000",
		"RRULE:FREQ=WEEKLY", "EXDATE;TZID=Europe/Sofia:20261221T090000", "LOCATION:Office")
	put("holiday", "SUMMARY:Holiday", "DTSTART;VALUE=DATE:20261224", "DTEND;VALUE=DATE:20261227")
	put("old", "SUMMARY:Old", "DTSTART:20200101T090000Z", "DTEND:20200101T100000Z")

	objects, err := c.Events(t.Context(), c.AppCalendar,
		time.Date(2026, 12, 13, 0, 0, 0, 0, time.UTC), time.Date(2026, 12, 31, 0, 0, 0, 0, time.UTC))
	if err != nil {
		t.Fatal(err)
	}
	got := map[string]Event{}
	for _, obj := range objects {
		for _, ev := range obj.Instances(sofia) {
			got[ev.Title+" "+ev.Start.UTC().Format("2006-01-02T15:04")] = ev
		}
	}
	for _, want := range []string{"Standup 2026-12-14T07:00", "Standup 2026-12-28T07:00", "Holiday 2026-12-24T00:00"} {
		if _, ok := got[want]; !ok {
			t.Errorf("no instance %q", want)
		}
	}
	if len(got) != 3 {
		t.Errorf("instances = %v, want 3", got)
	}
	standup := got["Standup 2026-12-14T07:00"]
	if standup.Instance == "" || standup.Location != "Office" || standup.End.Sub(standup.Start) != 30*time.Minute {
		t.Errorf("standup = %+v", standup)
	}
	holiday := got["Holiday 2026-12-24T00:00"]
	if !holiday.AllDay || holiday.End.Format(time.DateOnly) != "2026-12-27" {
		t.Errorf("holiday = %+v", holiday)
	}
}
