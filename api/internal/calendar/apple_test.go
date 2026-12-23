package calendar_test

import (
	"context"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/KaloyanYosifov/auth/authverify"
	"github.com/KaloyanYosifov/auth/authverify/authverifytest"
	"github.com/google/uuid"

	"github.com/KaloyanYosifov/todo-grande/api/internal/apple"
	"github.com/KaloyanYosifov/todo-grande/api/internal/calendar"
	"github.com/KaloyanYosifov/todo-grande/api/internal/httpserver"
	"github.com/KaloyanYosifov/todo-grande/api/internal/testutil"
)

const appPassword = "abcd-efgh-ijkl-mnop"

type appleEnv struct {
	*env
	icloud   *testutil.CalDAV
	accounts *apple.Accounts
	pusher   *calendar.ApplePusher
	poller   *calendar.ApplePoller
	call     func(userID, path, body string) (status int, answer string)
	// appleID is the Apple Account of each user.
	appleID map[string]string
}

func setupApple(t *testing.T) *appleEnv {
	t.Helper()
	e := setup(t)
	icloud := testutil.StartCalDAV(t)
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))
	accounts := &apple.Accounts{Pool: e.pool, Key: testKey, BaseURL: icloud.URL}
	a := &appleEnv{env: e, icloud: icloud, accounts: accounts,
		pusher: &calendar.ApplePusher{Pool: e.pool, Accounts: accounts, Logger: logger, Now: e.pusher.Now,
			Pushes: httpserver.ApplePushes, Failures: httpserver.AppleSyncFailures},
		poller: &calendar.ApplePoller{Pool: e.pool, Accounts: accounts, Logger: logger, Now: e.poller.Now,
			Failures: httpserver.AppleSyncFailures},
		appleID: map[string]string{userA: uuid.NewString(), userB: uuid.NewString()},
	}
	issuer := authverifytest.NewIssuer(t)
	verifier, err := authverify.New(issuer.Config("tg-api"))
	if err != nil {
		t.Fatal(err)
	}
	service := &apple.Service{Pool: e.pool, Accounts: accounts, Logger: logger, SyncNow: a.poller.PollUser,
		ClientIP: func(*http.Request) netip.Addr { return netip.MustParseAddr("192.0.2.1") }}
	mux := http.NewServeMux()
	service.Register(mux, verifier.RequireUser)
	a.call = func(userID, path, body string) (int, string) {
		req := httptest.NewRequest(http.MethodPost, path, strings.NewReader(body))
		req.Header.Set("Authorization", "Bearer "+issuer.Token(t, userID, "user@example.com", "tg-api"))
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, req)
		return rec.Code, rec.Body.String()
	}
	return a
}

func (a *appleEnv) connectApple(userID string) {
	a.t.Helper()
	if code, body := a.call(userID, "/api/apple/connect",
		`{"apple_id":"`+a.appleID[userID]+`","password":"`+appPassword+`"}`); code != http.StatusNoContent {
		a.t.Fatalf("connect = %d %s", code, body)
	}
}

func (a *appleEnv) pushApple() {
	a.t.Helper()
	a.exec(`UPDATE apple_outbox SET next_attempt_at = now() - interval '1 minute' WHERE attempts = 0`)
	if err := a.pusher.RunOnce(a.ctx); err != nil {
		a.t.Fatalf("apple push: %v", err)
	}
}

func (a *appleEnv) pollApple() {
	a.t.Helper()
	if err := a.poller.RunOnce(a.ctx); err != nil {
		a.t.Fatalf("apple poll: %v", err)
	}
}

// device returns a client that changes the calendar like the Calendar app of
// the user, and the href of the calendar.
func (a *appleEnv) device(userID, calendarHref string) *apple.Client {
	a.t.Helper()
	c, err := apple.NewClient(a.icloud.URL, a.appleID[userID], appPassword)
	if err != nil {
		a.t.Fatal(err)
	}
	c.AppCalendar = calendarHref
	return c
}

func (a *appleEnv) appCalendar(userID string) string {
	a.t.Helper()
	return strs(a.env, `SELECT app_calendar_href FROM apple_accounts WHERE user_id = $1`, userID)[0]
}

// appleEvents returns the events in the app calendar of the user.
func (a *appleEnv) appleEvents(userID string) []*apple.Object {
	a.t.Helper()
	c := a.device(userID, a.appCalendar(userID))
	etags, err := c.ETags(a.ctx, c.AppCalendar)
	if err != nil {
		a.t.Fatal(err)
	}
	var out []*apple.Object
	for href := range etags {
		obj, err := c.Get(a.ctx, href)
		if err != nil {
			a.t.Fatal(err)
		}
		out = append(out, obj)
	}
	return out
}

func text(t *testing.T, obj *apple.Object) string {
	t.Helper()
	data, err := obj.Encode()
	if err != nil {
		t.Fatal(err)
	}
	return string(data)
}

// editApple changes the only event of the user's app calendar with a text
// replace.
func (a *appleEnv) editApple(userID string, replace ...string) {
	a.t.Helper()
	events := a.appleEvents(userID)
	if len(events) != 1 {
		a.t.Fatalf("events = %d, want 1", len(events))
	}
	before := text(a.t, events[0])
	after := strings.NewReplacer(replace...).Replace(before)
	if after == before {
		a.t.Fatalf("the edit %v changed nothing in:\n%s", replace, before)
	}
	c := a.device(userID, a.appCalendar(userID))
	if _, err := c.Put(a.ctx, events[0].Href, events[0].ETag, []byte(after)); err != nil {
		a.t.Fatal(err)
	}
}

// pushedApple connects A, and pushes a task at 15:00 on 2026-12-16.
func (a *appleEnv) pushedApple() {
	a.t.Helper()
	a.connectApple(userA)
	a.addTask(inboxA, "2026-12-16", "15:00", nil)
	a.pushApple()
	a.pollApple()
	a.backdateTask()
}

func (a *appleEnv) appleOutbox() int {
	a.t.Helper()
	return a.count(`SELECT count(*) FROM apple_outbox WHERE task_id = $1`, taskID)
}

func (a *appleEnv) appleStatus(userID string) (status, message string) {
	a.t.Helper()
	if err := a.pool.QueryRow(a.ctx, `SELECT status, COALESCE(error, '') FROM apple_status WHERE user_id = $1`, userID).
		Scan(&status, &message); err != nil {
		a.t.Fatal(err)
	}
	return
}

func TestAppleConnect(t *testing.T) {
	a := setupApple(t)
	a.connectApple(userA)
	if status, _ := a.appleStatus(userA); status != "ok" {
		t.Errorf("status = %s, want ok", status)
	}
	if n := a.count(`SELECT count(*) FROM calendars WHERE user_id = $1 AND provider = 'apple' AND is_app_calendar AND shown
		AND name = 'Todo Grande'`, userA); n != 1 {
		t.Errorf("app calendars = %d, want 1", n)
	}
	if n := a.count(`SELECT count(*) FROM apple_accounts WHERE position($1::bytea IN password_sealed) > 0`, []byte(appPassword)); n != 0 {
		t.Error("the password is stored in clear text")
	}
	first := a.appCalendar(userA)
	a.connectApple(userA)
	if got := a.appCalendar(userA); got != first {
		t.Errorf("a new connection made a new calendar: %s, want %s", got, first)
	}
}

func TestAppleConnectRefuses(t *testing.T) {
	a := setupApple(t)
	for body, want := range map[string]string{
		`{`: "invalid_request",
		`{"apple_id":"","password":"` + appPassword + `"}`:                "invalid_apple_id",
		`{"apple_id":"a@example.com","password":"MyRealApplePassword1!"}`: "not_app_password",
	} {
		if code, answer := a.call(userA, "/api/apple/connect", body); code != http.StatusBadRequest || !strings.Contains(answer, want) {
			t.Errorf("connect %s = %d %s, want 400 %s", body, code, answer, want)
		}
	}
	if n := a.icloud.Requests("PROPFIND"); n != 0 {
		t.Errorf("%d requests reached iCloud", n)
	}
	valid := `{"apple_id":"a@example.com","password":"` + appPassword + `"}`
	a.icloud.Fail(http.StatusUnauthorized)
	if code, answer := a.call(userA, "/api/apple/connect", valid); code != http.StatusUnprocessableEntity ||
		!strings.Contains(answer, "apple_login_refused") {
		t.Errorf("connect with a refused login = %d %s", code, answer)
	}
	a.icloud.Fail(http.StatusServiceUnavailable)
	if code, _ := a.call(userA, "/api/apple/connect", valid); code != http.StatusBadGateway {
		t.Errorf("connect while iCloud is down = %d, want 502", code)
	}
	if n := a.count(`SELECT count(*) FROM apple_accounts`); n != 0 {
		t.Errorf("accounts = %d, want 0", n)
	}
	limited := false
	for range 12 {
		code, _ := a.call(userA, "/api/apple/connect", valid)
		limited = limited || code == http.StatusTooManyRequests
	}
	if !limited {
		t.Error("the route has no login limit")
	}
}

func TestApplePushCreatesAndUpdates(t *testing.T) {
	a := setupApple(t)
	a.connectApple(userA)
	a.exec(`INSERT INTO tasks (id, list_id, title, date, time, reminder_min, created_by)
		VALUES ($1, $2, 'Dentist', '2026-12-16', '15:00', 10, $3)`, taskID, inboxA, userA)
	a.enqueue()
	a.pushApple()
	events := a.appleEvents(userA)
	if len(events) != 1 {
		t.Fatalf("events = %d, want 1", len(events))
	}
	for _, line := range []string{"SUMMARY:Dentist", "DTSTART;TZID=Europe/Sofia:20261216T150000",
		"DTEND;TZID=Europe/Sofia:20261216T153000", "TRIGGER:-PT10M"} {
		if body := text(t, events[0]); !strings.Contains(body, line+"\r\n") {
			t.Errorf("no line %q in:\n%s", line, body)
		}
	}
	if n := a.count(`SELECT count(*) FROM apple_task_events te JOIN tasks t ON t.id = te.task_id
		WHERE te.status = 'ok' AND te.etag = $1 AND te.updated_at = t.updated_at`, events[0].ETag); n != 1 {
		t.Errorf("stored events = %d, want 1", n)
	}
	if n := a.appleOutbox(); n != 0 {
		t.Errorf("outbox rows = %d, want 0", n)
	}

	// Notes that the user adds in Apple Calendar survive a change in the app.
	a.editApple(userA, "SUMMARY:Dentist", "DESCRIPTION:Bring the card\r\nSUMMARY:Dentist")
	a.pollApple()
	a.exec(`UPDATE tasks SET title = 'Dentist at 4', time = '16:00', updated_at = now() WHERE id = $1`, taskID)
	a.enqueue()
	a.pushApple()
	updated := a.appleEvents(userA)
	if len(updated) != 1 || updated[0].Href != events[0].Href {
		t.Fatalf("events after the update = %d", len(updated))
	}
	for _, line := range []string{"SUMMARY:Dentist at 4", "DESCRIPTION:Bring the card", ":20261216T160000"} {
		if body := text(t, updated[0]); !strings.Contains(body, line+"\r\n") {
			t.Errorf("no line %q in:\n%s", line, body)
		}
	}

	// A push with no change writes nothing.
	puts := a.icloud.Requests("PUT")
	a.enqueue()
	a.pushApple()
	if n := a.icloud.Requests("PUT"); n != puts {
		t.Errorf("a push with no change sent %d writes", n-puts)
	}
}

func TestApplePushDoneClearsTheAlarm(t *testing.T) {
	a := setupApple(t)
	a.connectApple(userA)
	a.exec(`INSERT INTO tasks (id, list_id, title, date, time, reminder_min, created_by)
		VALUES ($1, $2, 'Dentist', '2026-12-16', '15:00', 10, $3)`, taskID, inboxA, userA)
	a.enqueue()
	a.pushApple()
	events := a.appleEvents(userA)
	if len(events) != 1 || !strings.Contains(text(t, events[0]), "TRIGGER:-PT10M\r\n") {
		t.Fatalf("events = %d", len(events))
	}

	a.editApple(userA, "END:VEVENT",
		"BEGIN:VALARM\r\nACTION:DISPLAY\r\nDESCRIPTION:Mine\r\nTRIGGER:-PT1H\r\nEND:VALARM\r\nEND:VEVENT")
	a.pollApple()
	a.exec(`UPDATE tasks SET done_at = now(), updated_at = now() WHERE id = $1`, taskID)
	a.enqueue()
	a.pushApple()
	events = a.appleEvents(userA)
	if len(events) != 1 {
		t.Fatalf("events of the done task = %d, want 1", len(events))
	}
	body := text(t, events[0])
	if strings.Contains(body, "TRIGGER:-PT10M\r\n") || !strings.Contains(body, "TRIGGER:-PT1H\r\n") {
		t.Errorf("the done task has the wrong alarms:\n%s", body)
	}

	a.exec(`UPDATE tasks SET done_at = NULL, updated_at = now() WHERE id = $1`, taskID)
	a.enqueue()
	a.pushApple()
	events = a.appleEvents(userA)
	if len(events) != 1 || !strings.Contains(text(t, events[0]), "TRIGGER:-PT10M\r\n") {
		t.Errorf("no alarm after undo in %d events", len(events))
	}
}

func TestApplePushAllDayAndRemove(t *testing.T) {
	a := setupApple(t)
	a.connectApple(userA)
	a.addTask(inboxA, "2026-12-16", "", nil)
	a.pushApple()
	events := a.appleEvents(userA)
	if len(events) != 1 || !strings.Contains(text(t, events[0]), "DTSTART;VALUE=DATE:20261216\r\n") ||
		!strings.Contains(text(t, events[0]), "DTEND;VALUE=DATE:20261217\r\n") {
		t.Fatalf("events = %d:\n%s", len(events), text(t, events[0]))
	}
	a.exec(`UPDATE tasks SET date = NULL WHERE id = $1`, taskID)
	a.enqueue()
	a.pushApple()
	if n := len(a.appleEvents(userA)); n != 0 {
		t.Errorf("events = %d, want 0", n)
	}
	if n := a.count(`SELECT count(*) FROM apple_task_events`); n != 0 {
		t.Errorf("apple_task_events = %d, want 0", n)
	}
}

// A lost answer of the first write must not make a second event.
func TestApplePushRetryUsesTheSameEvent(t *testing.T) {
	a := setupApple(t)
	a.pushedApple()
	a.exec(`UPDATE apple_task_events SET etag = NULL, status = 'pending'`)
	a.enqueue()
	a.pushApple()
	if n := len(a.appleEvents(userA)); n != 1 {
		t.Errorf("events = %d, want 1", n)
	}
	if n := a.count(`SELECT count(*) FROM apple_task_events WHERE status = 'ok' AND etag IS NOT NULL`); n != 1 {
		t.Errorf("ok rows = %d, want 1", n)
	}
}

func TestApplePollEditAndDelete(t *testing.T) {
	a := setupApple(t)
	a.pushedApple()
	a.editApple(userA, "SUMMARY:Dentist", "SUMMARY:Dentist (moved)", "20261216T150000", "20261217T160000", "20261216T153000", "20261217T170000")
	a.pollApple()
	date, clock, duration, title := a.taskState()
	if deref(date) != "2026-12-17" || deref(clock) != "16:00" || deref(duration) != 60 || title != "Dentist (moved)" {
		t.Errorf("task = %v %v %v %q", deref(date), deref(clock), deref(duration), title)
	}
	if n := a.count(`SELECT count(*) FROM apple_task_events te JOIN tasks t ON t.id = te.task_id WHERE te.updated_at > t.updated_at`); n != 1 {
		t.Error("the app does not show the move")
	}

	a.pushApple()
	href := a.appleEvents(userA)[0].Href
	if err := a.device(userA, a.appCalendar(userA)).Delete(a.ctx, href); err != nil {
		t.Fatal(err)
	}
	a.pollApple()
	if date, _, _, title := a.taskState(); date != nil || title != "Dentist (moved)" {
		t.Errorf("task after the delete = %v %q, want no date", deref(date), title)
	}
	if n := a.count(`SELECT count(*) FROM apple_task_events`); n != 0 {
		t.Errorf("apple_task_events = %d, want 0", n)
	}
}

func TestApplePollAppWinsWhenNewer(t *testing.T) {
	a := setupApple(t)
	a.pushedApple()
	a.editApple(userA, "SUMMARY:Dentist", "SUMMARY:Apple title")
	a.exec(`UPDATE tasks SET title = 'App title', updated_at = now() + interval '1 hour' WHERE id = $1`, taskID)
	a.pollApple()
	if _, _, _, title := a.taskState(); title != "App title" {
		t.Errorf("title = %q, want App title", title)
	}
	a.pushApple()
	if body := text(t, a.appleEvents(userA)[0]); !strings.Contains(body, "SUMMARY:App title") {
		t.Errorf("event:\n%s", body)
	}
}

// A push that comes before the poll does not overwrite a newer Apple change.
func TestApplePushKeepsANewerAppleChange(t *testing.T) {
	a := setupApple(t)
	a.pushedApple()
	a.editApple(userA, "SUMMARY:Dentist", "SUMMARY:Apple title")
	a.enqueue()
	a.pushApple()
	a.pollApple()
	if _, _, _, title := a.taskState(); title != "Apple title" {
		t.Errorf("title = %q, want Apple title", title)
	}
}

// A push with no app change does not bring back an event that the user
// deleted. A push with a newer app change does.
func TestApplePushAfterADelete(t *testing.T) {
	a := setupApple(t)
	a.pushedApple()
	remove := func() {
		t.Helper()
		if err := a.device(userA, a.appCalendar(userA)).Delete(a.ctx, a.appleEvents(userA)[0].Href); err != nil {
			t.Fatal(err)
		}
	}
	remove()
	a.exec(`UPDATE tasks SET title = 'Dentist at 3', updated_at = now() + interval '1 second' WHERE id = $1`, taskID)
	a.enqueue()
	a.pushApple()
	if n := len(a.appleEvents(userA)); n != 1 {
		t.Fatalf("events after an app change = %d, want 1", n)
	}
	remove()
	a.enqueue()
	a.pushApple()
	if n := len(a.appleEvents(userA)); n != 0 {
		t.Errorf("events after a push with no change = %d, want 0", n)
	}
	a.pollApple()
	if date, _, _, _ := a.taskState(); date != nil {
		t.Errorf("date = %v, want none", deref(date))
	}
}

func (a *appleEnv) retryApple() {
	a.t.Helper()
	a.exec(`UPDATE apple_outbox SET next_attempt_at = now() - interval '1 minute'`)
	a.pushApple()
}

// The app does not take its own write for a user change when the answer of
// the write is lost.
func TestAppleLostPutAnswerKeepsTheNewerAppChange(t *testing.T) {
	a := setupApple(t)
	a.pushedApple()
	a.exec(`UPDATE tasks SET title = 'v1' WHERE id = $1`, taskID)
	a.enqueue()
	a.icloud.FailPut(http.StatusGatewayTimeout, true)
	a.pushApple()
	a.exec(`UPDATE tasks SET title = 'v2' WHERE id = $1`, taskID)
	a.enqueue()
	a.pollApple()
	a.retryApple()
	a.pollApple()
	if _, _, _, title := a.taskState(); title != "v2" {
		t.Errorf("title = %q, want v2", title)
	}
	if body := text(t, a.appleEvents(userA)[0]); !strings.Contains(body, "SUMMARY:v2") {
		t.Errorf("event:\n%s", body)
	}
}

// iCloud answers 412 for the UID of an event that it had before.
func TestApplePushUsesANewUIDAfterARefusedOne(t *testing.T) {
	a := setupApple(t)
	a.connectApple(userA)
	a.addTask(inboxA, "2026-12-16", "15:00", nil)
	a.icloud.FailPut(http.StatusPreconditionFailed, false)
	a.pushApple()
	first := strs(a.env, `SELECT href FROM apple_task_events`)
	a.retryApple()
	events := a.appleEvents(userA)
	if len(events) != 1 || slices.Contains(first, events[0].Href) {
		t.Errorf("events = %d, want 1 with a new href", len(events))
	}
}

// The user edits the event between the read and the write of a push.
func TestApplePushConflictKeepsTheAppleChange(t *testing.T) {
	a := setupApple(t)
	a.pushedApple()
	a.exec(`UPDATE tasks SET title = 'App title', updated_at = now() - interval '1 minute' WHERE id = $1`, taskID)
	a.enqueue()
	a.icloud.FailPut(http.StatusPreconditionFailed, false)
	a.pushApple()
	a.editApple(userA, "SUMMARY:Dentist", "SUMMARY:Apple title")
	a.retryApple()
	a.pollApple()
	if _, _, _, title := a.taskState(); title != "Apple title" {
		t.Errorf("title = %q, want Apple title", title)
	}
}

// One event that iCloud cannot serve does not stop the other tasks.
func TestAppleOneBadEventDoesNotStopTheOthers(t *testing.T) {
	a := setupApple(t)
	a.pushedApple()
	const otherTask = "7b8c9d0e-1f2a-4b3c-8d4e-5f6a7b8c9d0e"
	a.exec(`UPDATE tasks SET title = 'Bad' WHERE id = $1`, taskID)
	a.enqueue()
	a.exec(`INSERT INTO tasks (id, list_id, title, date, created_by) VALUES ($1, $2, 'Good', '2026-12-17', $3)`, otherTask, inboxA, userA)
	a.exec(`INSERT INTO calendar_outbox (task_id) VALUES ($1)`, otherTask)
	a.icloud.FailPut(http.StatusInternalServerError, false)
	a.pushApple()
	if n := a.count(`SELECT count(*) FROM apple_task_events WHERE task_id = $1 AND status = 'ok'`, otherTask); n != 1 {
		t.Errorf("events of the other task = %d, want 1", n)
	}
	if n := a.appleOutbox(); n != 1 {
		t.Errorf("outbox rows of the bad task = %d, want 1", n)
	}
}

// After a refused login, the push must not delete the events of the user.
func TestAppleRevokedKeepsTheEvents(t *testing.T) {
	a := setupApple(t)
	a.pushedApple()
	old, err := a.accounts.Load(a.ctx, userA)
	if err != nil {
		t.Fatal(err)
	}
	a.icloud.Fail(http.StatusUnauthorized)
	a.pollApple()
	a.icloud.Fail(0)
	a.enqueue()
	a.pushApple()
	if n := len(a.appleEvents(userA)); n != 1 {
		t.Errorf("events = %d, want 1", n)
	}

	// A late 401 of the old password does not stop the new connection.
	a.connectApple(userA)
	if err := a.accounts.SetStatus(a.ctx, userA, old, "revoked", "late"); err != nil {
		t.Fatal(err)
	}
	if status, _ := a.appleStatus(userA); status != "ok" {
		t.Errorf("status = %s, want ok", status)
	}
}

func TestApplePollIgnoresItsOwnPush(t *testing.T) {
	a := setupApple(t)
	a.icloud.DropETag()
	a.pushedApple()
	a.exec(`UPDATE tasks SET title = 'Dentist at 3' WHERE id = $1`, taskID)
	a.enqueue()
	a.pushApple()
	puts := a.icloud.Requests("PUT")
	for range 3 {
		a.pollApple()
		a.pushApple()
	}
	if n := a.icloud.Requests("PUT"); n != puts {
		t.Errorf("%d more writes with no change", n-puts)
	}
	if n := a.appleOutbox(); n != 0 {
		t.Errorf("outbox rows = %d, want 0", n)
	}
}

func TestAppleDownDoesNotClearDatesOrStopGoogle(t *testing.T) {
	a := setupApple(t)
	a.connect(userA)
	a.pushedApple()
	a.push()
	a.icloud.Fail(http.StatusServiceUnavailable)
	a.pollApple()
	if date, _, _, _ := a.taskState(); date == nil {
		t.Error("an iCloud failure cleared the date")
	}
	if status, message := a.appleStatus(userA); status != "ok" || message == "" {
		t.Errorf("status = %s %q, want ok with a message", status, message)
	}

	a.exec(`UPDATE tasks SET title = 'Dentist at 5' WHERE id = $1`, taskID)
	a.enqueue()
	a.pushApple()
	a.push()
	if evs := a.events(userA); len(evs) != 1 || evs[0].Summary != "Dentist at 5" {
		t.Errorf("Google events = %+v", evs)
	}
	if n := a.count(`SELECT count(*) FROM apple_outbox WHERE attempts = 1`); n != 1 {
		t.Errorf("apple outbox rows with one try = %d, want 1", n)
	}

	a.icloud.Fail(0)
	a.exec(`UPDATE apple_outbox SET next_attempt_at = now() - interval '1 minute'`)
	a.pushApple()
	if body := text(t, a.appleEvents(userA)[0]); !strings.Contains(body, "SUMMARY:Dentist at 5") {
		t.Errorf("event after the outage:\n%s", body)
	}
	a.pollApple()
	if n := a.count(`SELECT count(*) FROM apple_status WHERE user_id = $1 AND error IS NULL AND last_synced_at IS NOT NULL`, userA); n != 1 {
		t.Error("the message stays after the outage")
	}
}

func TestAppleRefusedPasswordStopsTheSync(t *testing.T) {
	a := setupApple(t)
	a.pushedApple()
	a.icloud.Fail(http.StatusUnauthorized)
	a.pollApple()
	if status, message := a.appleStatus(userA); status != "revoked" || message == "" {
		t.Errorf("status = %s %q, want revoked with a message", status, message)
	}
	requests := a.icloud.Requests("PROPFIND")
	a.enqueue()
	a.pushApple()
	a.pollApple()
	if n := a.icloud.Requests("PROPFIND"); n != requests || a.icloud.Requests("GET") > 2 {
		t.Error("the sync still calls iCloud")
	}

	// A new connection uses the same calendar and event.
	a.icloud.Fail(0)
	// A connection sends only current tasks.
	a.exec(`UPDATE tasks SET title = 'Dentist at 6', date = CURRENT_DATE + 7, updated_at = now() WHERE id = $1`, taskID)
	a.connectApple(userA)
	a.pushApple()
	events := a.appleEvents(userA)
	if len(events) != 1 || !strings.Contains(text(t, events[0]), "SUMMARY:Dentist at 6") {
		t.Errorf("events after the new connection = %d", len(events))
	}
}

func TestAppleDeletedAppCalendar(t *testing.T) {
	a := setupApple(t)
	a.pushedApple()
	req, err := http.NewRequest(http.MethodDelete, a.appCalendar(userA), nil)
	if err != nil {
		t.Fatal(err)
	}
	req.SetBasicAuth(a.appleID[userA], appPassword)
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	a.pollApple()
	if status, message := a.appleStatus(userA); status != "error" || message != apple.CalendarGoneMessage {
		t.Errorf("status = %s %q", status, message)
	}
	if date, _, _, _ := a.taskState(); date == nil {
		t.Error("the deleted calendar cleared the date of the task")
	}
	// A connection sends only current tasks.
	a.exec(`UPDATE tasks SET date = CURRENT_DATE + 7 WHERE id = $1`, taskID)
	a.connectApple(userA)
	a.pushApple()
	if n := len(a.appleEvents(userA)); n != 1 {
		t.Errorf("events in the new calendar = %d, want 1", n)
	}
}

func TestAppleShownCalendars(t *testing.T) {
	a := setupApple(t)
	home := a.device(userA, "")
	homeURL, err := home.Home(a.ctx)
	if err != nil {
		t.Fatal(err)
	}
	work, err := home.CreateCalendar(a.ctx, homeURL, "Work")
	if err != nil {
		t.Fatal(err)
	}
	a.connectApple(userA)
	device := a.device(userA, work)
	put := func(name, etag string, lines ...string) string {
		t.Helper()
		body := strings.Join(append(append([]string{"BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//x//EN", "BEGIN:VEVENT",
			"UID:" + name, "DTSTAMP:20261201T000000Z"}, lines...), "END:VEVENT", "END:VCALENDAR", ""), "\r\n")
		tag, err := device.Put(a.ctx, work+name+".ics", etag, []byte(body))
		if err != nil {
			t.Fatal(err)
		}
		return tag
	}
	day := time.Now().UTC().AddDate(0, 0, 2).Format("20060102")
	etag := put("standup", "", "SUMMARY:Standup", "DTSTART:"+day+"T090000Z", "DTEND:"+day+"T091500Z", "RRULE:FREQ=DAILY;COUNT=3")
	put("holiday", "", "SUMMARY:Holiday", "DTSTART;VALUE=DATE:"+day)
	titles := func() []string {
		return strs(a.env, `SELECT ce.title FROM calendar_events ce JOIN calendars c ON c.id = ce.calendar_id
			WHERE c.name = 'Work' ORDER BY ce.title`)
	}
	a.pollApple()
	if got := titles(); !slices.Equal(got, []string{"Holiday", "Standup", "Standup", "Standup"}) {
		t.Fatalf("first poll = %v", got)
	}
	if n := a.count(`SELECT count(*) FROM calendar_events WHERE title = 'Holiday' AND all_day
		AND to_char(start_at AT TIME ZONE 'UTC', 'YYYYMMDD HH24:MI') = $1`, day+" 00:00"); n != 1 {
		t.Error("the all-day event does not start at UTC midnight")
	}

	// A poll with no change reads no calendar.
	reports := a.icloud.Requests("REPORT")
	a.pollApple()
	if n := a.icloud.Requests("REPORT"); n != reports {
		t.Errorf("a poll with no change sent %d reads", n-reports)
	}

	ids := strs(a.env, `SELECT id::text FROM calendar_events WHERE title = 'Holiday'`)
	put("standup", etag, "SUMMARY:Standup", "DTSTART:"+day+"T100000Z", "DTEND:"+day+"T101500Z", "RRULE:FREQ=DAILY;COUNT=2")
	a.pollApple()
	if got := titles(); !slices.Equal(got, []string{"Holiday", "Standup", "Standup"}) {
		t.Errorf("after the edit = %v", got)
	}
	if got := strs(a.env, `SELECT id::text FROM calendar_events WHERE title = 'Holiday'`); !slices.Equal(got, ids) {
		t.Error("the poll wrote a row that did not change")
	}

	a.exec(`UPDATE calendars SET shown = false WHERE name = 'Work'`)
	a.pollApple()
	if got := titles(); len(got) != 0 {
		t.Errorf("events of the hidden calendar = %v", got)
	}
	a.exec(`UPDATE calendars SET shown = true WHERE name = 'Work'`)
	a.pollApple()
	if got := titles(); len(got) != 3 {
		t.Errorf("events after show = %v", got)
	}
}

// A user with both providers has the same task in both calendars, and a
// change in one goes to the other. Then the sync comes to rest.
func TestAppleAndGoogleTogether(t *testing.T) {
	a := setupApple(t)
	a.connect(userA)
	a.pushedApple()
	a.push()
	a.poll()
	settle := func() {
		for range 3 {
			a.push()
			a.pushApple()
			a.poll()
			a.pollApple()
		}
	}
	a.userEdit(a.events(userA)[0].ID, map[string]any{"summary": "From Google"})
	settle()
	if body := text(t, a.appleEvents(userA)[0]); !strings.Contains(body, "SUMMARY:From Google") {
		t.Errorf("Apple event:\n%s", body)
	}

	a.backdateTask()
	a.editApple(userA, "SUMMARY:From Google", "SUMMARY:From Apple")
	settle()
	if evs := a.events(userA); len(evs) != 1 || evs[0].Summary != "From Apple" {
		t.Errorf("Google events = %+v", evs)
	}
	if n := a.outboxRows() + a.appleOutbox(); n != 0 {
		t.Errorf("outbox rows = %d, want 0", n)
	}
	puts := a.icloud.Requests("PUT")
	settle()
	if n := a.icloud.Requests("PUT"); n != puts {
		t.Errorf("the sync does not come to rest: %d more writes", n-puts)
	}

	// Each disconnect leaves the data of the other provider.
	a.exec(`DELETE FROM calendar_outbox`)
	if code, _ := a.call(userA, "/api/apple/disconnect", ""); code != http.StatusNoContent {
		t.Fatalf("disconnect = %d", code)
	}
	if n := a.count(`SELECT count(*) FROM calendars WHERE user_id = $1 AND provider = 'google' AND shown`, userA); n != 1 {
		t.Errorf("Google calendars after the Apple disconnect = %d, want 1", n)
	}
	if n := a.count(`SELECT count(*) FROM calendars WHERE provider = 'apple'`) +
		a.count(`SELECT count(*) FROM apple_task_events`) +
		a.count(`SELECT count(*) FROM apple_accounts WHERE password_sealed IS NOT NULL`); n != 0 {
		t.Errorf("Apple rows after the disconnect = %d, want 0", n)
	}
	if n := len(a.appleEvents(userA)); n != 1 {
		t.Errorf("the disconnect changed iCloud: %d events", n)
	}

	// A new connection finds the event again.
	a.connectApple(userA)
	a.pushApple()
	if n := len(a.appleEvents(userA)); n != 1 {
		t.Errorf("events after the new connection = %d, want 1", n)
	}
}

// A user who left the list cannot change its tasks from an old event.
func TestAppleFormerMemberCannotChangeATask(t *testing.T) {
	a := setupApple(t)
	a.connectApple(userB)
	a.addTask(shared, "2026-12-16", "15:00", nil)
	a.pushApple()
	a.pollApple()
	a.backdateTask()
	a.exec(`DELETE FROM list_members WHERE list_id = $1 AND user_id = $2`, shared, userB)
	a.editApple(userB, "SUMMARY:Dentist", "SUMMARY:Changed")
	a.pollApple()
	if _, _, _, title := a.taskState(); title != "Dentist" {
		t.Errorf("title = %q, want Dentist", title)
	}

	a.exec(`DELETE FROM apple_task_events`)
	a.connectApple(userB)
	if n := a.count(`SELECT count(*) FROM apple_task_events`); n != 0 {
		t.Errorf("a new connection took over %d events of another list", n)
	}
}

func TestApplePushOneUserFailsTheOtherWorks(t *testing.T) {
	a := setupApple(t)
	a.connectApple(userA)
	a.connectApple(userB)
	a.addTask(shared, "2026-12-16", "15:00", nil)
	a.exec(`UPDATE apple_accounts SET app_calendar_href = $2 WHERE user_id = $1`, userA, a.icloud.URL+"/missing/calendar/")
	a.pushApple()
	if n := len(a.appleEvents(userB)); n != 1 {
		t.Errorf("events of B = %d, want 1", n)
	}
	if n := a.count(`SELECT count(*) FROM apple_task_events WHERE user_id = $1 AND status = 'error' AND error <> ''`, userA); n != 1 {
		t.Errorf("error rows of A = %d, want 1", n)
	}
}

// iCloud refuses a write, and the user then changes the event. The retry must
// not overwrite that change.
func TestAppleRefusedPutKeepsALaterAppleChange(t *testing.T) {
	t.Run("move", func(t *testing.T) {
		a := setupApple(t)
		a.pushedApple()
		a.exec(`UPDATE tasks SET title = 'App title', updated_at = now() - interval '1 minute' WHERE id = $1`, taskID)
		a.enqueue()
		a.icloud.FailPut(http.StatusServiceUnavailable, false)
		a.pushApple()
		a.editApple(userA, "20261216T150000", "20261217T160000", "20261216T153000", "20261217T163000")
		a.retryApple()
		a.pollApple()
		if date, clock, _, _ := a.taskState(); deref(date) != "2026-12-17" || deref(clock) != "16:00" {
			t.Errorf("task = %v %v, want 2026-12-17 16:00", deref(date), deref(clock))
		}
	})
	t.Run("delete", func(t *testing.T) {
		a := setupApple(t)
		a.pushedApple()
		a.exec(`UPDATE tasks SET title = 'App title', updated_at = now() - interval '1 minute' WHERE id = $1`, taskID)
		a.enqueue()
		a.icloud.FailPut(http.StatusForbidden, false)
		a.pushApple()
		if err := a.device(userA, a.appCalendar(userA)).Delete(a.ctx, a.appleEvents(userA)[0].Href); err != nil {
			t.Fatal(err)
		}
		a.pollApple()
		if date, _, _, _ := a.taskState(); date != nil {
			t.Errorf("date = %v, want none", deref(date))
		}
	})
}

// A task has a clock time with no zone. An event that still has the old zone
// of the user did not move.
func TestAppleZoneChangeKeepsTheClockTime(t *testing.T) {
	a := setupApple(t)
	a.pushedApple()
	a.editApple(userA, "SUMMARY:Dentist", "DESCRIPTION:Bring the card\r\nSUMMARY:Dentist 2")
	a.exec(`UPDATE user_settings SET time_zone = 'America/New_York' WHERE user_id = $1`, userA)
	a.enqueue()
	a.pushApple()
	a.pollApple()
	if date, clock, _, title := a.taskState(); deref(date) != "2026-12-16" || deref(clock) != "15:00" || title != "Dentist 2" {
		t.Errorf("task = %v %v %q, want 2026-12-16 15:00 Dentist 2", deref(date), deref(clock), title)
	}
	a.pushApple()
	body := text(t, a.appleEvents(userA)[0])
	for _, line := range []string{"DTSTART;TZID=America/New_York:20261216T150000", "DESCRIPTION:Bring the card"} {
		if !strings.Contains(body, line+"\r\n") {
			t.Errorf("no line %q in:\n%s", line, body)
		}
	}
}

func TestApplePollDeleteKeepsANewerAppDate(t *testing.T) {
	a := setupApple(t)
	a.pushedApple()
	if err := a.device(userA, a.appCalendar(userA)).Delete(a.ctx, a.appleEvents(userA)[0].Href); err != nil {
		t.Fatal(err)
	}
	a.exec(`UPDATE tasks SET date = '2026-12-20', time = '09:00', updated_at = now() + interval '1 second' WHERE id = $1`, taskID)
	a.pollApple()
	if date, clock, _, _ := a.taskState(); deref(date) != "2026-12-20" || deref(clock) != "09:00" {
		t.Errorf("task = %v %v, want 2026-12-20 09:00", deref(date), deref(clock))
	}
	a.pushApple()
	events := a.appleEvents(userA)
	if len(events) != 1 || !strings.Contains(text(t, events[0]), ":20261220T090000") {
		t.Errorf("events = %d, want 1 on 2026-12-20", len(events))
	}
}

func TestApplePollCancelledIsNoFailure(t *testing.T) {
	a := setupApple(t)
	a.pushedApple()
	ctx, cancel := context.WithCancel(a.ctx)
	cancel()
	if err := a.poller.PollUser(ctx, userA); err == nil {
		t.Error("a cancelled poll gave no error")
	}
	if status, message := a.appleStatus(userA); status != "ok" || message != "" {
		t.Errorf("status = %s %q, want ok with no error", status, message)
	}
}

// After an outage, the next good poll sends the waiting pushes. They do not
// wait for the end of their retry time.
func TestAppleGoodPollSendsTheWaitingPushes(t *testing.T) {
	a := setupApple(t)
	a.pushedApple()
	a.exec(`UPDATE tasks SET title = 'New title' WHERE id = $1`, taskID)
	a.enqueue()
	a.icloud.Fail(http.StatusServiceUnavailable)
	a.pushApple()
	a.icloud.Fail(0)
	if got := strs(a.env, `SELECT status FROM apple_task_events`); !slices.Equal(got, []string{"pending"}) {
		t.Errorf("event status during the outage = %v, want pending", got)
	}
	a.pushApple()
	if body := text(t, a.appleEvents(userA)[0]); strings.Contains(body, "New title") {
		t.Fatal("the push did not wait")
	}
	a.pollApple()
	a.pushApple()
	if body := text(t, a.appleEvents(userA)[0]); !strings.Contains(body, "SUMMARY:New title") {
		t.Errorf("event after the poll:\n%s", body)
	}
	if got := strs(a.env, `SELECT status FROM apple_task_events`); !slices.Equal(got, []string{"ok"}) {
		t.Errorf("event status = %v, want ok", got)
	}
}

// A user leaves a shared list while the password is refused. The next
// connection removes the events of that list.
func TestAppleReconnectRemovesEventsOfALeftList(t *testing.T) {
	a := setupApple(t)
	a.connectApple(userB)
	a.addTask(shared, "2026-12-16", "15:00", nil)
	a.pushApple()
	a.exec(`UPDATE apple_status SET status = 'revoked' WHERE user_id = $1`, userB)
	a.exec(`DELETE FROM list_members WHERE list_id = $1 AND user_id = $2`, shared, userB)
	a.enqueue()
	a.pushApple()
	a.connectApple(userB)
	a.pushApple()
	if n := len(a.appleEvents(userB)); n != 0 {
		t.Errorf("events = %d, want 0", n)
	}
}

func TestAppleConnectQueuesOnlyCurrentTasks(t *testing.T) {
	a := setupApple(t)
	a.connectApple(userA)
	const oldTaskID = "3c4d5e6f-7081-4b92-8c3d-4e5f60718293"
	const oldOtherTaskID = "4d5e6f70-8192-4ca3-9d4e-5f6071829304"
	a.exec(`INSERT INTO tasks (id, list_id, title, date, assignee_id, created_by) VALUES
		($1, $4, 'Dentist', CURRENT_DATE + 7, NULL, $6),
		($2, $4, 'Gym', CURRENT_DATE - 7, NULL, $6),
		($3, $5, 'Bins', CURRENT_DATE - 7, $7, $6)`, taskID, oldTaskID, oldOtherTaskID, inboxA, shared, userA, userB)
	a.exec(`INSERT INTO apple_task_events (task_id, user_id, href, status) VALUES ($1, $2, 'old.ics', 'ok')`, oldOtherTaskID, userA)
	a.exec(`DELETE FROM apple_outbox`)
	a.connectApple(userA)
	if n := a.count(`SELECT count(*) FROM apple_outbox WHERE task_id = $1`, taskID); n != 1 {
		t.Errorf("outbox rows of a current task = %d, want 1", n)
	}
	if n := a.count(`SELECT count(*) FROM apple_outbox WHERE task_id = $1`, oldTaskID); n != 0 {
		t.Errorf("outbox rows of an old task = %d, want 0", n)
	}
	// The old event of a task of another person must go away.
	if n := a.count(`SELECT count(*) FROM apple_outbox WHERE task_id = $1`, oldOtherTaskID); n != 1 {
		t.Errorf("outbox rows of an old task with an event = %d, want 1", n)
	}
}

func TestApplePollDeletedRepeatEventSkipsTheDate(t *testing.T) {
	for _, mode := range []string{"fixed", "after_done"} {
		t.Run(mode, func(t *testing.T) {
			a := setupApple(t)
			a.connectApple(userA)
			a.connectApple(userB)
			a.addRepeatTask(mode)
			a.pushApple()
			if len(a.appleEvents(userA)) != 1 || len(a.appleEvents(userB)) != 1 {
				t.Fatal("the task has no event of A and B")
			}
			a.pollApple()
			a.backdateTask()
			if err := a.device(userA, a.appCalendar(userA)).Delete(a.ctx, a.appleEvents(userA)[0].Href); err != nil {
				t.Fatal(err)
			}
			a.pollApple()
			if n := a.count(`SELECT count(*) FROM tasks WHERE id = $1`, taskID); n != 0 {
				t.Errorf("tasks = %d, want 0", n)
			}
			if n := a.count(`SELECT count(*) FROM deleted_records WHERE table_name = 'tasks' AND id = $1 AND user_id = $2`,
				taskID, userA); n != 1 {
				t.Errorf("tombstones = %d, want 1", n)
			}
			if !a.repeatDue() {
				t.Error("the repeat is not due")
			}
			if mode == "after_done" {
				if n := a.count(`SELECT count(*) FROM repeat_state WHERE skipped_on = CURRENT_DATE + 14`); n != 1 {
					t.Error("skipped_on is not the date of the task")
				}
			}
			a.pushApple()
			if n := len(a.appleEvents(userB)); n != 0 {
				t.Errorf("events of B = %d, want 0", n)
			}
		})
	}
}
