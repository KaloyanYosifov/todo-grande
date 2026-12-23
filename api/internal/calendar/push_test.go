package calendar_test

import (
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"slices"
	"testing"
	"time"

	"github.com/KaloyanYosifov/auth/authverify"
	"github.com/KaloyanYosifov/auth/authverify/authverifytest"

	"github.com/KaloyanYosifov/todo-grande/api/internal/calendar"
	"github.com/KaloyanYosifov/todo-grande/api/internal/httpserver"
)

func (e *env) targets() []string {
	e.t.Helper()
	var listID string
	var assignee *string
	if err := e.pool.QueryRow(e.ctx, `SELECT list_id::text, assignee_id::text FROM tasks WHERE id = $1`, taskID).
		Scan(&listID, &assignee); err != nil {
		e.t.Fatal(err)
	}
	got, err := calendar.Targets(e.ctx, e.pool, listID, assignee)
	if err != nil {
		e.t.Fatal(err)
	}
	slices.Sort(got)
	return got
}

func TestTargetsAssignee(t *testing.T) {
	e := setup(t)
	e.connect(userA)
	e.connect(userB)
	e.addTask(shared, "2026-12-16", "15:00", ptr(userB))
	if got := e.targets(); !slices.Equal(got, []string{userB}) {
		t.Errorf("targets = %v, want [B]", got)
	}
}

func TestTargetsAllMembers(t *testing.T) {
	e := setup(t)
	e.connect(userA)
	e.connect(userB)
	e.connect(userC)
	e.addTask(shared, "2026-12-16", "15:00", nil)
	want := []string{userA, userB}
	slices.Sort(want)
	if got := e.targets(); !slices.Equal(got, want) {
		t.Errorf("targets = %v, want %v", got, want)
	}
	e.exec(`UPDATE google_status SET status = 'revoked' WHERE user_id = $1`, userB)
	if got := e.targets(); !slices.Equal(got, []string{userA}) {
		t.Errorf("targets with B revoked = %v, want [A]", got)
	}
}

func TestPushCreates(t *testing.T) {
	e := setup(t)
	e.connect(userA)
	e.connect(userB)
	e.addTask(shared, "2026-12-16", "15:00", nil)
	e.push()
	for _, u := range []string{userA, userB} {
		evs := e.events(u)
		if len(evs) != 1 || evs[0].Summary != "Dentist" || evs[0].ExtendedProperties.Private["taskId"] != taskID {
			t.Fatalf("events of %s = %+v", u, evs)
		}
		var etag string
		if err := e.pool.QueryRow(e.ctx,
			`SELECT etag FROM task_events WHERE task_id = $1 AND user_id = $2 AND status = 'ok' AND google_event_id = $3`,
			taskID, u, evs[0].ID).Scan(&etag); err != nil {
			t.Fatalf("task_events of %s: %v", u, err)
		}
		if etag != evs[0].Etag {
			t.Errorf("etag = %s, want %s", etag, evs[0].Etag)
		}
	}
	if n := e.count(`SELECT count(*) FROM calendar_outbox`); n != 0 {
		t.Errorf("outbox rows = %d, want 0", n)
	}
	if httpserver.GooglePushes.Value() == 0 {
		t.Error("todo_google_pushes_total did not grow")
	}
}

func TestPushUpdates(t *testing.T) {
	e := setup(t)
	e.connect(userA)
	e.addTask(inboxA, "2026-12-16", "15:00", nil)
	e.push()
	first := e.events(userA)
	e.exec(`UPDATE tasks SET title = 'Dentist at 4' WHERE id = $1`, taskID)
	e.enqueue()
	e.push()
	evs := e.events(userA)
	if len(evs) != 1 || evs[0].ID != first[0].ID || evs[0].Summary != "Dentist at 4" {
		t.Errorf("events = %+v", evs)
	}
}

func TestPushRemovesWhenNoDate(t *testing.T) {
	e := setup(t)
	e.connect(userA)
	e.addTask(inboxA, "2026-12-16", "", nil)
	e.push()
	e.exec(`UPDATE tasks SET date = NULL WHERE id = $1`, taskID)
	e.enqueue()
	e.push()
	if evs := e.events(userA); len(evs) != 0 {
		t.Errorf("events = %+v, want none", evs)
	}
	if n := e.count(`SELECT count(*) FROM task_events WHERE task_id = $1`, taskID); n != 0 {
		t.Errorf("task_events = %d, want 0", n)
	}
}

func TestPushRemovesWhenDeleted(t *testing.T) {
	e := setup(t)
	e.connect(userA)
	e.addTask(inboxA, "2026-12-16", "15:00", nil)
	e.push()
	e.exec(`DELETE FROM tasks WHERE id = $1`, taskID)
	e.enqueue()
	e.push()
	if evs := e.events(userA); len(evs) != 0 {
		t.Errorf("events = %+v, want none", evs)
	}
	if n := e.count(`SELECT count(*) FROM task_events WHERE task_id = $1`, taskID); n != 0 {
		t.Errorf("task_events = %d, want 0", n)
	}
}

func TestPushRemovesWhenListDeleted(t *testing.T) {
	e := setup(t)
	e.connect(userA)
	e.addTask(inboxA, "2026-12-16", "15:00", nil)
	e.push()
	e.exec(`UPDATE lists SET deleted_at = now() WHERE id = $1`, inboxA)
	e.enqueue()
	e.push()
	if evs := e.events(userA); len(evs) != 0 {
		t.Errorf("events = %+v, want none", evs)
	}
}

func TestPushRetargets(t *testing.T) {
	e := setup(t)
	e.connect(userA)
	e.connect(userB)
	e.addTask(shared, "2026-12-16", "15:00", ptr(userA))
	e.push()
	if len(e.events(userA)) != 1 || len(e.events(userB)) != 0 {
		t.Fatalf("before: A %d, B %d events", len(e.events(userA)), len(e.events(userB)))
	}
	e.exec(`UPDATE tasks SET assignee_id = $2 WHERE id = $1`, taskID, userB)
	e.enqueue()
	e.push()
	if len(e.events(userA)) != 0 || len(e.events(userB)) != 1 {
		t.Errorf("after: A %d, B %d events", len(e.events(userA)), len(e.events(userB)))
	}
}

func TestPushError(t *testing.T) {
	e := setup(t)
	e.connect(userA)
	e.addTask(inboxA, "2026-12-16", "15:00", nil)
	before := httpserver.GoogleSyncFailures.Value("push")
	e.fakePost("/_fake/fail/1?status=400", nil)
	e.push()
	var status, msg string
	if err := e.pool.QueryRow(e.ctx, `SELECT status, COALESCE(error, '') FROM task_events WHERE task_id = $1 AND user_id = $2`,
		taskID, userA).Scan(&status, &msg); err != nil {
		t.Fatal(err)
	}
	if status != "error" || msg == "" {
		t.Errorf("task_events = (%s, %q), want error with a message", status, msg)
	}
	if n := e.count(`SELECT count(*) FROM calendar_outbox`); n != 0 {
		t.Errorf("outbox rows = %d, want 0", n)
	}
	if httpserver.GoogleSyncFailures.Value("push") != before+1 {
		t.Errorf("failures = %d, want %d", httpserver.GoogleSyncFailures.Value("push"), before+1)
	}
}

func TestPushRetryLater(t *testing.T) {
	e := setup(t)
	e.connect(userA)
	e.addTask(inboxA, "2026-12-16", "15:00", nil)
	e.now = time.Now()
	wantDelays := []time.Duration{30 * time.Second, 2 * time.Minute, 10 * time.Minute, time.Hour, time.Hour}
	for i, delay := range wantDelays {
		// The client retries a 429 once, so two failures make the push fail.
		e.fakePost("/_fake/fail/2", nil)
		e.push()
		var attempts int
		var next time.Time
		if err := e.pool.QueryRow(e.ctx, `SELECT attempts, next_attempt_at FROM calendar_outbox WHERE task_id = $1`, taskID).
			Scan(&attempts, &next); err != nil {
			t.Fatalf("try %d: %v", i+1, err)
		}
		if attempts != i+1 {
			t.Errorf("try %d: attempts = %d", i+1, attempts)
		}
		if d := next.Sub(e.now); d < delay-time.Second || d > delay+time.Second {
			t.Errorf("try %d: next attempt in %v, want %v", i+1, d, delay)
		}
		// The row is not due before next_attempt_at.
		e.push()
		if n := e.count(`SELECT attempts FROM calendar_outbox WHERE task_id = $1`, taskID); n != i+1 {
			t.Fatalf("try %d: a push before the due time changed the row", i+1)
		}
		e.now = next.Add(time.Second)
	}
	e.push()
	if n := e.count(`SELECT count(*) FROM calendar_outbox`); n != 0 {
		t.Errorf("outbox rows after success = %d, want 0", n)
	}
	if len(e.events(userA)) != 1 {
		t.Error("the event was not made after the retry")
	}
}

func TestPushRevoked(t *testing.T) {
	e := setup(t)
	e.connect(userA)
	e.connect(userB)
	e.addTask(shared, "2026-12-16", "15:00", nil)
	e.fakePost("/_fake/revoke/"+e.refresh[userA], nil)
	e.push()
	if n := e.count(`SELECT count(*) FROM google_status WHERE user_id = $1 AND status = 'revoked'`, userA); n != 1 {
		t.Errorf("A status revoked rows = %d, want 1", n)
	}
	if len(e.events(userB)) != 1 {
		t.Errorf("B events = %d, want 1", len(e.events(userB)))
	}
	if n := e.count(`SELECT count(*) FROM calendar_outbox`); n != 0 {
		t.Errorf("outbox rows = %d, want 0", n)
	}
}

func TestRetryEndpoint(t *testing.T) {
	e := setup(t)
	e.exec(`INSERT INTO tasks (id, list_id, title, created_by) VALUES ($1, $2, 'Dentist', $3)`, taskID, shared, userA)

	issuer := authverifytest.NewIssuer(t)
	verifier, err := authverify.New(issuer.Config("tg-api"))
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	calendar.RegisterRetry(mux, verifier.RequireUser, e.pool, slog.New(slog.NewTextHandler(io.Discard, nil)))

	do := func(userID string) int {
		tok := issuer.Token(t, userID, "user@example.com", "tg-api")
		req := httptest.NewRequest(http.MethodPost, "/api/tasks/"+taskID+"/google-retry", nil)
		req.Header.Set("Authorization", "Bearer "+tok)
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, req)
		return rec.Code
	}
	if code := do(userB); code != http.StatusAccepted {
		t.Errorf("member = %d, want 202", code)
	}
	if n := e.count(`SELECT count(*) FROM calendar_outbox WHERE task_id = $1`, taskID); n != 1 {
		t.Errorf("outbox rows = %d, want 1", n)
	}
	if code := do(userC); code != http.StatusForbidden {
		t.Errorf("non-member = %d, want 403", code)
	}
	if n := e.count(`SELECT count(*) FROM calendar_outbox WHERE task_id = $1`, taskID); n != 1 {
		t.Errorf("outbox rows after the non-member = %d, want 1", n)
	}
}

// The app shows a task as moved in Google only when task_events.updated_at is
// newer than the task edit, so a push keeps the two equal.
func TestPushKeepsTaskEditTime(t *testing.T) {
	e := setup(t)
	e.connect(userA)
	e.addTask(inboxA, "2026-12-16", "15:00", nil)
	e.exec(`UPDATE tasks SET updated_at = now() - interval '1 hour' WHERE id = $1`, taskID)
	e.push()
	if n := e.count(`SELECT count(*) FROM task_events te JOIN tasks t ON t.id = te.task_id
		WHERE te.task_id = $1 AND te.updated_at = t.updated_at`, taskID); n != 1 {
		t.Errorf("task_events with the task edit time after a push = %d, want 1", n)
	}
	e.fakePost("/_fake/fail/1?status=400", nil)
	e.exec(`UPDATE tasks SET title = 'Dentist at 4', updated_at = now() - interval '30 minutes' WHERE id = $1`, taskID)
	e.enqueue()
	e.push()
	if n := e.count(`SELECT count(*) FROM task_events te JOIN tasks t ON t.id = te.task_id
		WHERE te.task_id = $1 AND te.status = 'error' AND te.updated_at = t.updated_at`, taskID); n != 1 {
		t.Errorf("task_events with the task edit time after a push error = %d, want 1", n)
	}
}

func TestPushDoneClearsTheReminder(t *testing.T) {
	e := setup(t)
	e.connect(userA)
	e.addTask(inboxA, "2026-12-16", "15:00", nil)
	e.exec(`UPDATE tasks SET reminder_min = 15 WHERE id = $1`, taskID)
	e.push()
	first := e.events(userA)
	if len(first) != 1 || first[0].Reminders == nil || len(first[0].Reminders.Overrides) != 1 ||
		first[0].Reminders.Overrides[0].Minutes != 15 {
		t.Fatalf("events = %+v", first)
	}

	e.exec(`UPDATE tasks SET done_at = now() WHERE id = $1`, taskID)
	e.enqueue()
	e.push()
	evs := e.events(userA)
	if len(evs) != 1 || evs[0].ID != first[0].ID {
		t.Fatalf("events of the done task = %+v", evs)
	}
	if evs[0].Reminders != nil && len(evs[0].Reminders.Overrides) != 0 {
		t.Errorf("reminders of the done task = %+v", evs[0].Reminders)
	}

	e.exec(`UPDATE tasks SET done_at = NULL WHERE id = $1`, taskID)
	e.enqueue()
	e.push()
	evs = e.events(userA)
	if len(evs) != 1 || evs[0].Reminders == nil || len(evs[0].Reminders.Overrides) != 1 ||
		evs[0].Reminders.Overrides[0].Minutes != 15 {
		t.Errorf("events after undo = %+v", evs)
	}
}

// A reminder counts from the time of the task.
func TestPushAllDayHasNoReminder(t *testing.T) {
	e := setup(t)
	e.connect(userA)
	e.addTask(inboxA, "2026-12-16", "", nil)
	e.exec(`UPDATE tasks SET reminder_min = 15 WHERE id = $1`, taskID)
	e.push()
	evs := e.events(userA)
	if len(evs) != 1 || evs[0].Reminders == nil || len(evs[0].Reminders.Overrides) != 0 {
		t.Errorf("events = %+v, want 1 with no reminder", evs)
	}
}

func TestPushKeepsTheRowOnA403RateLimit(t *testing.T) {
	e := setup(t)
	e.connect(userA)
	e.addTask(inboxA, "2026-12-16", "15:00", nil)
	e.fakePost("/_fake/fail/1?status=403&reason=rateLimitExceeded", nil)
	e.push()
	if n := e.count(`SELECT attempts FROM calendar_outbox WHERE task_id = $1`, taskID); n != 1 {
		t.Errorf("outbox attempts = %d, want 1", n)
	}
	if n := e.count(`SELECT count(*) FROM task_events WHERE task_id = $1 AND status = 'error'`, taskID); n != 0 {
		t.Errorf("task_events with status error = %d, want 0", n)
	}
}

func TestPushAfterALostAnswerMakesNoSecondEvent(t *testing.T) {
	e := setup(t)
	e.connect(userA)
	e.addTask(inboxA, "2026-12-16", "15:00", nil)
	e.fakePost("/_fake/lose-insert/1", nil)
	e.push()
	if n := e.count(`SELECT count(*) FROM calendar_outbox`); n != 1 {
		t.Fatalf("outbox rows after the lost answer = %d, want 1", n)
	}
	e.exec(`UPDATE calendar_outbox SET next_attempt_at = now() - interval '1 minute'`)
	e.push()
	evs := e.events(userA)
	if len(evs) != 1 {
		t.Fatalf("events = %d, want 1", len(evs))
	}
	if n := e.count(`SELECT count(*) FROM task_events WHERE task_id = $1 AND user_id = $2 AND google_event_id = $3 AND status = 'ok'`,
		taskID, userA, evs[0].ID); n != 1 {
		t.Errorf("task_events with the event id and status ok = %d, want 1", n)
	}
	if n := e.count(`SELECT count(*) FROM calendar_outbox`); n != 0 {
		t.Errorf("outbox rows = %d, want 0", n)
	}
}

func TestRemoveAfterALostAnswerDeletesTheEvent(t *testing.T) {
	e := setup(t)
	e.connect(userA)
	e.addTask(inboxA, "2026-12-16", "15:00", nil)
	e.fakePost("/_fake/lose-insert/1", nil)
	e.push()
	if len(e.events(userA)) != 1 {
		t.Fatal("the lost insert made no event")
	}
	e.exec(`UPDATE tasks SET date = NULL, time = NULL WHERE id = $1`, taskID)
	e.exec(`UPDATE calendar_outbox SET next_attempt_at = now() - interval '1 minute'`)
	e.push()
	if evs := e.events(userA); len(evs) != 0 {
		t.Errorf("events = %+v, want none", evs)
	}
	if n := e.count(`SELECT count(*) FROM task_events`); n != 0 {
		t.Errorf("task_events = %d, want 0", n)
	}
}

func TestFirstPushDoesNotSearch(t *testing.T) {
	e := setup(t)
	e.connect(userA)
	e.addTask(inboxA, "2026-12-16", "15:00", nil)
	e.eventGets.Store(0)
	e.push()
	if len(e.events(userA)) != 1 {
		t.Fatal("the push made no event")
	}
	if n := e.eventGets.Load(); n != 0 {
		t.Errorf("GET requests on the events path = %d, want 0", n)
	}
}
