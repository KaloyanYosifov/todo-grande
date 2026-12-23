package calendar_test

import (
	"testing"
	"time"

	"github.com/KaloyanYosifov/todo-grande/api/internal/google"
)

// taskState returns the date, the time (HH:MM), the duration and the title of the task.
func (e *env) taskState() (date, clock *string, duration *int, title string) {
	e.t.Helper()
	err := e.pool.QueryRow(e.ctx,
		`SELECT date::text, to_char(time, 'HH24:MI'), duration_min, title FROM tasks WHERE id = $1`, taskID).
		Scan(&date, &clock, &duration, &title)
	if err != nil {
		e.t.Fatal(err)
	}
	return
}

func deref[T any](p *T) any {
	if p == nil {
		return nil
	}
	return *p
}

// pushedEvent pushes a task in Inbox A at 15:00 on 2026-12-16 and returns
// the event id in A's app calendar.
func (e *env) pushedEvent() string {
	e.t.Helper()
	e.connect(userA)
	e.addTask(inboxA, "2026-12-16", "15:00", nil)
	e.push()
	evs := e.events(userA)
	if len(evs) != 1 {
		e.t.Fatalf("events = %+v", evs)
	}
	// The first poll reads the app calendar and stores its sync token.
	e.poll()
	e.backdateTask()
	return evs[0].ID
}

// backdateTask moves the task's updated_at one minute back. The database
// clock in the Colima VM can run a little ahead of the clock of the fake.
func (e *env) backdateTask() {
	e.t.Helper()
	e.exec(`UPDATE tasks SET updated_at = now() - interval '1 minute' WHERE id = $1`, taskID)
}

func (e *env) userEdit(eventID string, patch any) {
	e.t.Helper()
	e.fakePost("/_fake/events/"+e.appCal[userA]+"/"+eventID, patch)
}

func (e *env) outboxRows() int {
	e.t.Helper()
	return e.count(`SELECT count(*) FROM calendar_outbox WHERE task_id = $1`, taskID)
}

func TestPollTaskEventTimeChange(t *testing.T) {
	e := setup(t)
	id := e.pushedEvent()
	e.userEdit(id, map[string]any{
		"start": map[string]string{"dateTime": "2026-12-16T16:00:00+02:00", "timeZone": "Europe/Sofia"},
		"end":   map[string]string{"dateTime": "2026-12-16T16:30:00+02:00", "timeZone": "Europe/Sofia"},
	})
	e.poll()
	date, clock, _, _ := e.taskState()
	if deref(date) != "2026-12-16" || deref(clock) != "16:00" {
		t.Errorf("task = %v %v, want 2026-12-16 16:00", deref(date), deref(clock))
	}
	if n := e.outboxRows(); n != 1 {
		t.Errorf("outbox rows = %d, want 1", n)
	}
}

func TestPollTitleChange(t *testing.T) {
	e := setup(t)
	id := e.pushedEvent()
	e.userEdit(id, map[string]any{"summary": "Dentist (moved)"})
	e.poll()
	if _, _, _, title := e.taskState(); title != "Dentist (moved)" {
		t.Errorf("title = %q", title)
	}
}

func TestPollAppWinsWhenNewer(t *testing.T) {
	e := setup(t)
	id := e.pushedEvent()
	e.exec(`UPDATE tasks SET title = 'App title', updated_at = now() + interval '1 hour' WHERE id = $1`, taskID)
	e.userEdit(id, map[string]any{"summary": "Google title"})
	e.poll()
	if _, _, _, title := e.taskState(); title != "App title" {
		t.Errorf("title = %q, want App title", title)
	}
	if n := e.outboxRows(); n != 1 {
		t.Errorf("outbox rows = %d, want 1", n)
	}
	e.push()
	if evs := e.events(userA); len(evs) != 1 || evs[0].Summary != "App title" {
		t.Errorf("Google event = %+v, want App title", evs)
	}
}

func TestPollOwnEchoIgnored(t *testing.T) {
	e := setup(t)
	e.pushedEvent()
	// A push after an app change writes a new etag. The poll sees that etag.
	e.exec(`UPDATE tasks SET title = 'Dentist at 3' WHERE id = $1`, taskID)
	e.enqueue()
	e.push()
	var before time.Time
	if err := e.pool.QueryRow(e.ctx, `SELECT updated_at FROM tasks WHERE id = $1`, taskID).Scan(&before); err != nil {
		t.Fatal(err)
	}
	e.poll()
	var after time.Time
	if err := e.pool.QueryRow(e.ctx, `SELECT updated_at FROM tasks WHERE id = $1`, taskID).Scan(&after); err != nil {
		t.Fatal(err)
	}
	if !after.Equal(before) {
		t.Errorf("updated_at changed from %v to %v", before, after)
	}
	if n := e.outboxRows(); n != 0 {
		t.Errorf("outbox rows = %d, want 0", n)
	}
}

func TestPollDeletedEvent(t *testing.T) {
	e := setup(t)
	id := e.pushedEvent()
	e.fakeDelete("/_fake/events/" + e.appCal[userA] + "/" + id)
	e.poll()
	date, clock, _, title := e.taskState()
	if date != nil || clock != nil || title != "Dentist" {
		t.Errorf("task = %v %v %q, want no date and no time", deref(date), deref(clock), title)
	}
	if n := e.count(`SELECT count(*) FROM task_events WHERE task_id = $1 AND user_id = $2`, taskID, userA); n != 0 {
		t.Errorf("task_events = %d, want 0", n)
	}
	if n := e.outboxRows(); n != 1 {
		t.Errorf("outbox rows = %d, want 1", n)
	}
}

func TestPollAllDayToTimed(t *testing.T) {
	e := setup(t)
	e.connect(userA)
	e.addTask(inboxA, "2026-12-16", "", nil)
	e.push()
	e.poll()
	e.backdateTask()
	id := e.events(userA)[0].ID
	e.userEdit(id, map[string]any{
		"start": map[string]string{"dateTime": "2026-12-17T09:00:00+02:00", "timeZone": "Europe/Sofia"},
		"end":   map[string]string{"dateTime": "2026-12-17T10:30:00+02:00", "timeZone": "Europe/Sofia"},
	})
	e.poll()
	date, clock, duration, _ := e.taskState()
	if deref(date) != "2026-12-17" || deref(clock) != "09:00" || deref(duration) != 90 {
		t.Errorf("task = %v %v %v, want 2026-12-17 09:00 90", deref(date), deref(clock), deref(duration))
	}
}

func TestPollShownCalendars(t *testing.T) {
	e := setup(t)
	e.connect(userA)
	e.exec(`INSERT INTO calendars (user_id, google_calendar_id, name, shown) VALUES ($1, 'work', 'Work', true)`, userA)
	client := e.googleClient(userA)
	now := time.Now()
	inRange, err := client.InsertEvent(e.ctx, "work", timedGoogleEvent("Standup", now.AddDate(0, 0, 2)))
	if err != nil {
		t.Fatal(err)
	}
	if _, err := client.InsertEvent(e.ctx, "work", timedGoogleEvent("Old", now.AddDate(0, 0, -40))); err != nil {
		t.Fatal(err)
	}
	if _, err := client.InsertEvent(e.ctx, "work", timedGoogleEvent("Far", now.AddDate(0, 0, 400))); err != nil {
		t.Fatal(err)
	}
	workEvents := func() []string {
		return strs(e, `SELECT ce.title FROM calendar_events ce JOIN calendars c ON c.id = ce.calendar_id
			WHERE c.google_calendar_id = 'work' ORDER BY ce.title`)
	}

	e.poll()
	if got := workEvents(); len(got) != 1 || got[0] != "Standup" {
		t.Fatalf("first poll = %v, want [Standup]", got)
	}

	if _, err := client.PatchEvent(e.ctx, "work", inRange.ID, "", timedGoogleEvent("Standup (late)", now.AddDate(0, 0, 2))); err != nil {
		t.Fatal(err)
	}
	if _, err := client.InsertEvent(e.ctx, "work", timedGoogleEvent("Review", now.AddDate(0, 0, 3))); err != nil {
		t.Fatal(err)
	}
	e.poll()
	if got := workEvents(); len(got) != 2 || got[0] != "Review" || got[1] != "Standup (late)" {
		t.Fatalf("second poll = %v", got)
	}
	if err := client.DeleteEvent(e.ctx, "work", inRange.ID, ""); err != nil {
		t.Fatal(err)
	}
	e.poll()
	if got := workEvents(); len(got) != 1 || got[0] != "Review" {
		t.Fatalf("after delete = %v", got)
	}

	e.exec(`UPDATE calendars SET shown = false WHERE user_id = $1 AND google_calendar_id = 'work'`, userA)
	e.poll()
	if got := workEvents(); len(got) != 0 {
		t.Errorf("hidden calendar events = %v", got)
	}
}

func TestPoll410Resync(t *testing.T) {
	e := setup(t)
	e.connect(userA)
	e.exec(`INSERT INTO calendars (user_id, google_calendar_id, name, shown) VALUES ($1, 'work', 'Work', true)`, userA)
	client := e.googleClient(userA)
	if _, err := client.InsertEvent(e.ctx, "work", timedGoogleEvent("Standup", time.Now().AddDate(0, 0, 2))); err != nil {
		t.Fatal(err)
	}
	e.poll()
	e.fakePost("/_fake/expire-tokens", nil)
	e.poll()
	if n := e.count(`SELECT count(*) FROM calendar_events WHERE user_id = $1`, userA); n != 1 {
		t.Errorf("calendar_events = %d, want 1", n)
	}
}

func TestPollUnknownEventInAppCalendar(t *testing.T) {
	e := setup(t)
	e.pushedEvent()
	client := e.googleClient(userA)
	if _, err := client.InsertEvent(e.ctx, e.appCal[userA], timedGoogleEvent("Lunch", time.Now().AddDate(0, 0, 1))); err != nil {
		t.Fatal(err)
	}
	e.poll()
	if n := e.count(`SELECT count(*) FROM tasks`); n != 1 {
		t.Errorf("tasks = %d, want 1", n)
	}
	if n := e.count(`SELECT count(*) FROM calendar_events`); n != 0 {
		t.Errorf("calendar_events = %d, want 0", n)
	}
	if n := e.outboxRows(); n != 0 {
		t.Errorf("outbox rows = %d, want 0", n)
	}
}

func TestPollStatus(t *testing.T) {
	e := setup(t)
	e.connect(userA)
	e.poll()
	if n := e.count(`SELECT count(*) FROM google_status WHERE user_id = $1 AND status = 'ok' AND last_synced_at IS NOT NULL`, userA); n != 1 {
		t.Errorf("synced status rows = %d, want 1", n)
	}
	e.fakePost("/_fake/revoke/"+e.refresh[userA], nil)
	e.poll()
	var status, msg string
	if err := e.pool.QueryRow(e.ctx, `SELECT status, COALESCE(error, '') FROM google_status WHERE user_id = $1`, userA).
		Scan(&status, &msg); err != nil {
		t.Fatal(err)
	}
	if status != "revoked" || msg == "" {
		t.Errorf("status = (%s, %q), want revoked with an error text", status, msg)
	}
}

// An all-day event starts at UTC midnight of its date, so each device reads
// the same date from start_at in any zone.
func TestPollAllDayEventIsUTCMidnight(t *testing.T) {
	e := setup(t)
	e.connect(userA)
	e.exec(`UPDATE user_settings SET time_zone = 'Europe/Sofia' WHERE user_id = $1`, userA)
	e.exec(`INSERT INTO calendars (user_id, google_calendar_id, name, shown) VALUES ($1, 'work', 'Work', true)`, userA)
	day := time.Now().AddDate(0, 0, 2).Format(time.DateOnly)
	next := time.Now().AddDate(0, 0, 3).Format(time.DateOnly)
	if _, err := e.googleClient(userA).InsertEvent(e.ctx, "work", google.Event{
		Summary: "Holiday",
		Start:   &google.EventTime{Date: day},
		End:     &google.EventTime{Date: next},
	}); err != nil {
		t.Fatal(err)
	}
	e.poll()
	got := strs(e, `SELECT to_char(start_at AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI') FROM calendar_events WHERE title = 'Holiday'`)
	if len(got) != 1 || got[0] != day+" 00:00" {
		t.Errorf("start_at in UTC = %v, want [%s 00:00]", got, day)
	}
}

// A Google move stays newer than the task edit after the push that follows
// it, so the app shows the moved border.
func TestPollMoveSurvivesThePush(t *testing.T) {
	e := setup(t)
	id := e.pushedEvent()
	e.userEdit(id, map[string]any{
		"start": map[string]string{"dateTime": "2026-12-16T16:00:00+02:00", "timeZone": "Europe/Sofia"},
		"end":   map[string]string{"dateTime": "2026-12-16T16:30:00+02:00", "timeZone": "Europe/Sofia"},
	})
	e.poll()
	e.push()
	if n := e.count(`SELECT count(*) FROM task_events te JOIN tasks t ON t.id = te.task_id
		WHERE te.task_id = $1 AND te.updated_at > t.updated_at`, taskID); n == 0 {
		t.Error("task_events.updated_at is not newer than the task after the push")
	}
}

// A poll between the assignee change and its push sees the old event of A as
// deleted. The task is no longer for A, so it keeps its date.
func TestPollCancelledEventOfAnOldTargetKeepsTheDate(t *testing.T) {
	e := setup(t)
	e.connect(userA)
	e.connect(userB)
	e.addTask(shared, "2026-12-16", "15:00", ptr(userA))
	e.push()
	e.poll()
	id := e.events(userA)[0].ID
	e.exec(`UPDATE tasks SET assignee_id = $2 WHERE id = $1`, taskID, userB)
	e.fakeDelete("/_fake/events/" + e.appCal[userA] + "/" + id)
	e.poll()
	date, clock, _, _ := e.taskState()
	if deref(date) != "2026-12-16" || deref(clock) != "15:00" {
		t.Errorf("task = %v %v, want 2026-12-16 15:00", deref(date), deref(clock))
	}
}

const repeatID = "7b8c9d0e-1f2a-4b3c-8d4e-5f6a7b8c9d0e"

// addRepeatTask stores a repeat of A in the shared list with its first open
// task in 14 days, due one hour from now, and one outbox row.
func (e *env) addRepeatTask(mode string) {
	e.t.Helper()
	var weekdays any
	if mode == "fixed" {
		weekdays = 2
	}
	e.exec(`INSERT INTO repeats (id, list_id, mode, unit, every, weekdays, start_date, title, time, created_by)
		VALUES ($1, $2, $3, 'week', 1, $4, CURRENT_DATE + 14, 'Bins', '15:00', $5)`, repeatID, shared, mode, weekdays, userA)
	e.exec(`INSERT INTO repeat_state (repeat_id, due_at) VALUES ($1, now() + interval '1 hour')`, repeatID)
	e.exec(`INSERT INTO tasks (id, list_id, title, date, time, repeat_id, repeat_date, created_by)
		VALUES ($1, $2, 'Bins', CURRENT_DATE + 14, '15:00', $3, CURRENT_DATE + 14, $4)`, taskID, shared, repeatID, userA)
	e.enqueue()
}

// repeatDue reports if the repeat is due now.
func (e *env) repeatDue() bool {
	e.t.Helper()
	return e.count(`SELECT count(*) FROM repeat_state WHERE repeat_id = $1 AND due_at <= now()`, repeatID) == 1
}

// pushedRepeatEvent pushes an open repeat task to A and B and returns the id
// of the event of A.
func (e *env) pushedRepeatEvent(mode string) string {
	e.t.Helper()
	e.connect(userA)
	e.connect(userB)
	e.addRepeatTask(mode)
	e.push()
	if len(e.events(userA)) != 1 || len(e.events(userB)) != 1 {
		e.t.Fatalf("events = %+v %+v", e.events(userA), e.events(userB))
	}
	e.poll()
	e.backdateTask()
	return e.events(userA)[0].ID
}

func TestPollDeletedRepeatEventSkipsTheDate(t *testing.T) {
	e := setup(t)
	id := e.pushedRepeatEvent("fixed")
	e.fakeDelete("/_fake/events/" + e.appCal[userA] + "/" + id)
	e.poll()
	if n := e.count(`SELECT count(*) FROM tasks WHERE id = $1`, taskID); n != 0 {
		t.Errorf("tasks = %d, want 0", n)
	}
	if n := e.count(`SELECT count(*) FROM deleted_records WHERE table_name = 'tasks' AND id = $1 AND user_id = $2`,
		taskID, userA); n != 1 {
		t.Errorf("tombstones = %d, want 1", n)
	}
	if !e.repeatDue() {
		t.Error("the repeat is not due")
	}
	e.push()
	if evs := e.events(userB); len(evs) != 0 {
		t.Errorf("events of B = %+v, want none", evs)
	}
}

func TestPollDeletedAfterDoneEventNotesTheSkip(t *testing.T) {
	e := setup(t)
	id := e.pushedRepeatEvent("after_done")
	e.fakeDelete("/_fake/events/" + e.appCal[userA] + "/" + id)
	e.poll()
	if n := e.count(`SELECT count(*) FROM tasks WHERE id = $1`, taskID); n != 0 {
		t.Errorf("tasks = %d, want 0", n)
	}
	if n := e.count(`SELECT count(*) FROM repeat_state WHERE repeat_id = $1 AND skipped_on = CURRENT_DATE + 14`, repeatID); n != 1 {
		t.Error("skipped_on is not the date of the task")
	}
	if !e.repeatDue() {
		t.Error("the repeat is not due")
	}
}

func TestPollDeletedEventOfADoneRepeatTask(t *testing.T) {
	e := setup(t)
	id := e.pushedRepeatEvent("fixed")
	e.exec(`UPDATE tasks SET done_at = now() - interval '1 minute' WHERE id = $1`, taskID)
	e.fakeDelete("/_fake/events/" + e.appCal[userA] + "/" + id)
	e.poll()
	date, clock, _, title := e.taskState()
	if date != nil || clock != nil || title != "Bins" {
		t.Errorf("task = %v %v %q, want no date and no time", deref(date), deref(clock), title)
	}
	if n := e.count(`SELECT count(*) FROM deleted_records WHERE id = $1`, taskID); n != 0 {
		t.Errorf("tombstones = %d, want 0", n)
	}
}

// An upload finishes the task while the poll reads the deleted event.
func TestPollKeepsATaskThatWasJustFinished(t *testing.T) {
	e := setup(t)
	id := e.pushedRepeatEvent("fixed")
	e.fakeDelete("/_fake/events/" + e.appCal[userA] + "/" + id)
	tx, err := e.pool.Begin(e.ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = tx.Rollback(e.ctx) }()
	if _, err := tx.Exec(e.ctx, `UPDATE tasks SET done_at = now() WHERE id = $1`, taskID); err != nil {
		t.Fatal(err)
	}
	ended := make(chan error, 1)
	go func() { ended <- e.poller.RunOnce(e.ctx) }()
	time.Sleep(500 * time.Millisecond)
	if err := tx.Commit(e.ctx); err != nil {
		t.Fatal(err)
	}
	if err := <-ended; err != nil {
		t.Fatal(err)
	}
	if n := e.count(`SELECT count(*) FROM tasks WHERE id = $1 AND done_at IS NOT NULL`, taskID); n != 1 {
		t.Error("the finished task is gone")
	}
}
