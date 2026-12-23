package apple

import (
	"strings"
	"testing"
	"time"

	"github.com/emersion/go-ical"
)

// userEvent is an event that a user changed in Apple Calendar: it has notes,
// an alarm and the alarm of the app.
const userEvent = `BEGIN:VCALENDAR
VERSION:2.0
PRODID:-//Apple Inc.//iOS 27.0//EN
BEGIN:VEVENT
UID:abc
DTSTAMP:20261201T100000Z
LAST-MODIFIED:20261202T100000Z
SEQUENCE:3
SUMMARY:Dentist\, city
DESCRIPTION:Bring the card
DTSTART;TZID=Europe/Sofia:20261216T150000
DURATION:PT1H
X-APPLE-TRAVEL-ADVISORY-BEHAVIOR:AUTOMATIC
BEGIN:VALARM
UID:user-alarm
ACTION:DISPLAY
DESCRIPTION:Mine
TRIGGER:-PT2H
END:VALARM
BEGIN:VALARM
UID:todo-grande-reminder
ACTION:DISPLAY
DESCRIPTION:Reminder
TRIGGER:-PT10M
END:VALARM
END:VEVENT
END:VCALENDAR
`

func parse(t *testing.T, body string) *Object {
	t.Helper()
	data, err := ical.NewDecoder(strings.NewReader(strings.ReplaceAll(body, "\n", "\r\n"))).Decode()
	if err != nil {
		t.Fatal(err)
	}
	return &Object{Data: data}
}

func sofia(t *testing.T) *time.Location {
	t.Helper()
	loc, err := time.LoadLocation("Europe/Sofia")
	if err != nil {
		t.Fatal(err)
	}
	return loc
}

func ptr[T any](v T) *T { return &v }

func TestSetKeepsTheDataOfTheUser(t *testing.T) {
	loc := sofia(t)
	obj := parse(t, userEvent)
	start := time.Date(2026, 12, 17, 9, 0, 0, 0, loc)
	want := Event{Title: "Dentist; new", Start: start, End: start.Add(45 * time.Minute)}
	if obj.Matches(want, ptr(10), loc) {
		t.Error("Matches before Set")
	}
	if err := obj.Set(want, ptr(30), loc, start); err != nil {
		t.Fatal(err)
	}
	data, err := obj.Encode()
	if err != nil {
		t.Fatal(err)
	}
	text := strings.ReplaceAll(string(data), "\r\n ", "")
	for _, line := range []string{
		`SUMMARY:Dentist\; new`, "DESCRIPTION:Bring the card", "X-APPLE-TRAVEL-ADVISORY-BEHAVIOR:AUTOMATIC", "TRIGGER:-PT2H",
		"TRIGGER:-PT30M", "SEQUENCE:4", "TZID:Europe/Sofia", "TZOFFSETTO:+0200",
	} {
		if !strings.Contains(text, line+"\r\n") {
			t.Errorf("no line %q in:\n%s", line, text)
		}
	}
	for _, gone := range []string{"DURATION", "-PT10M"} {
		if strings.Contains(text, gone) {
			t.Errorf("%q is still in:\n%s", gone, text)
		}
	}
	again := parse(t, strings.ReplaceAll(string(data), "\r\n", "\n"))
	if !again.Matches(want, ptr(30), loc) || again.Matches(want, nil, loc) || again.Matches(want, ptr(10), loc) {
		t.Error("the written event does not match the task")
	}
}

func TestSetUpdatesTheZoneOffset(t *testing.T) {
	loc := sofia(t)
	obj := NewObject("", "abc")
	for start, offset := range map[time.Time]string{
		time.Date(2026, 12, 16, 9, 0, 0, 0, loc): "+0200",
		time.Date(2027, 7, 16, 9, 0, 0, 0, loc):  "+0300",
	} {
		if err := obj.Set(Event{Title: "a", Start: start, End: start.Add(time.Hour)}, nil, loc, start); err != nil {
			t.Fatal(err)
		}
		data, err := obj.Encode()
		if err != nil {
			t.Fatal(err)
		}
		if text := string(data); strings.Count(text, "BEGIN:VTIMEZONE") != 1 || !strings.Contains(text, "TZOFFSETTO:"+offset) {
			t.Errorf("at %v want one zone with %s:\n%s", start, offset, text)
		}
	}
}

func TestSetEscapesTheTitle(t *testing.T) {
	obj := NewObject("", "abc")
	start := time.Date(2026, 12, 16, 0, 0, 0, 0, time.UTC)
	title := CleanTitle("Lunch\r\nATTENDEE:mailto:x@example.com\r\nEND:VEVENT")
	want := Event{Title: title, Start: start, End: start.AddDate(0, 0, 1), AllDay: true}
	if err := obj.Set(want, nil, time.UTC, start); err != nil {
		t.Fatal(err)
	}
	data, err := obj.Encode()
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(data), "\nATTENDEE") || strings.Count(string(data), "\r\nEND:VEVENT") != 1 {
		t.Errorf("the title added lines:\n%s", data)
	}
	if !parse(t, strings.ReplaceAll(string(data), "\r\n", "\n")).Matches(want, nil, time.UTC) {
		t.Error("the title did not survive")
	}
}

func TestEncodeFoldsLongLines(t *testing.T) {
	obj := NewObject("", "abc")
	start := time.Date(2026, 12, 16, 0, 0, 0, 0, time.UTC)
	want := Event{Title: strings.Repeat("Зъболекар ", 30) + "x", Start: start, End: start.AddDate(0, 0, 1), AllDay: true}
	if err := obj.Set(want, nil, time.UTC, start); err != nil {
		t.Fatal(err)
	}
	data, err := obj.Encode()
	if err != nil {
		t.Fatal(err)
	}
	for _, line := range strings.Split(string(data), "\r\n") {
		if len(line) > 75 {
			t.Errorf("line of %d bytes: %q", len(line), line)
		}
	}
	if !parse(t, strings.ReplaceAll(string(data), "\r\n", "\n")).Matches(want, nil, time.UTC) {
		t.Error("the title did not survive the folds")
	}
}

func TestModifiedAt(t *testing.T) {
	now := time.Date(2026, 12, 20, 0, 0, 0, 0, time.UTC)
	obj := parse(t, userEvent)
	if got := obj.ModifiedAt(now); !got.Equal(time.Date(2026, 12, 2, 10, 0, 0, 0, time.UTC)) {
		t.Errorf("from LAST-MODIFIED = %v", got)
	}
	obj.Modified = time.Date(2026, 12, 3, 0, 0, 0, 0, time.UTC)
	if got := obj.ModifiedAt(now); !got.Equal(obj.Modified) {
		t.Errorf("from the server = %v", got)
	}
	obj.Modified = now.AddDate(1, 0, 0)
	if got := obj.ModifiedAt(now); !got.Equal(now) {
		t.Errorf("a future time = %v, want now", got)
	}
}

func TestReadEventZones(t *testing.T) {
	loc := sofia(t)
	for name, tc := range map[string]struct{ start, want string }{
		"UTC":          {"DTSTART:20261216T130000Z", "2026-12-16T13:00:00Z"},
		"IANA zone":    {"DTSTART;TZID=America/New_York:20261216T080000", "2026-12-16T13:00:00Z"},
		"Windows zone": {"DTSTART;TZID=FLE Standard Time:20261216T150000", "2026-12-16T13:00:00Z"},
		"no zone":      {"DTSTART:20261216T150000", "2026-12-16T13:00:00Z"},
	} {
		obj := parse(t, strings.ReplaceAll(userEvent, "DTSTART;TZID=Europe/Sofia:20261216T150000", tc.start))
		ev, err := obj.Event(loc)
		if err != nil || ev.Start.UTC().Format(time.RFC3339) != tc.want || ev.End.Sub(ev.Start) != time.Hour {
			t.Errorf("%s = %+v, %v, want start %s", name, ev, err, tc.want)
		}
	}
}

func TestInstancesSkipsCancelledEvents(t *testing.T) {
	obj := parse(t, strings.ReplaceAll(userEvent, "SEQUENCE:3", "STATUS:CANCELLED"))
	if got := obj.Instances(time.UTC); len(got) != 0 {
		t.Errorf("instances = %+v, want none", got)
	}
}

func TestNormalizePassword(t *testing.T) {
	for _, in := range []string{"abcd-efgh-ijkl-mnop", "abcdefghijklmnop", " ABCD-efgh-ijkl-mnop "} {
		if got, ok := normalizePassword(in); !ok || got != "abcd-efgh-ijkl-mnop" {
			t.Errorf("normalizePassword(%q) = %q, %v", in, got, ok)
		}
	}
	for _, in := range []string{"", "MyRealPassword1!", "abcd-efgh-ijkl", "abcd-efgh-ijkl-mnop-qrst"} {
		if _, ok := normalizePassword(in); ok {
			t.Errorf("normalizePassword(%q) was accepted", in)
		}
	}
}

func TestTaskOfHref(t *testing.T) {
	const task = "6a7b8c9d-0e1f-4a2b-9c3d-4e5f6a7b8c9d"
	href, uid := NewHref("https://p1-caldav.icloud.com/1/calendars/x/", task)
	if got, ok := taskOfHref(href); !ok || got != task || UIDOf(href) != uid {
		t.Errorf("taskOfHref(%s) = %q, %v", href, got, ok)
	}
	if _, ok := taskOfHref("https://p1-caldav.icloud.com/1/calendars/x/E0F1.ics"); ok {
		t.Error("an event of the user has a task")
	}
}
