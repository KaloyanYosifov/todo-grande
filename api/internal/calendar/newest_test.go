package calendar_test

import (
	"testing"
	"time"
)

// at is a patch that moves a Google event to the clock time on 2026-12-16.
func at(clock, end string) map[string]any {
	return map[string]any{
		"start": map[string]any{"dateTime": "2026-12-16T" + clock + ":00+02:00"},
		"end":   map[string]any{"dateTime": "2026-12-16T" + end + ":00+02:00"},
	}
}

// bothPushed is a task at 15:00 of user A in Google and Apple Calendar.
func bothPushed(t *testing.T) *appleEnv {
	t.Helper()
	a := setupApple(t)
	a.connect(userA)
	a.connectApple(userA)
	a.addTask(inboxA, "2026-12-16", "15:00", nil)
	a.push()
	a.pushApple()
	a.poll()
	a.pollApple()
	a.backdateTask()
	return a
}

// wantClock checks the clock time of the task and of the Google event of A.
func (e *env) wantClock(want string) {
	e.t.Helper()
	date, clock, _, _ := e.taskState()
	if deref(date) != "2026-12-16" || deref(clock) != want {
		e.t.Errorf("task = %v %v, want 2026-12-16 %s", deref(date), deref(clock), want)
	}
	evs := e.events(userA)
	if len(evs) != 1 {
		e.t.Fatalf("google events = %d, want 1", len(evs))
	}
	start, err := time.Parse(time.RFC3339, evs[0].Start.DateTime)
	if err != nil {
		e.t.Fatal(err)
	}
	if got := start.In(time.FixedZone("", 2*3600)).Format("15:04"); got != want {
		e.t.Errorf("google event at %s, want %s", got, want)
	}
}

func TestNewestOfTwoCalendarsWins(t *testing.T) {
	for _, first := range []string{"apple", "google"} {
		t.Run("the poll reads "+first+" first", func(t *testing.T) {
			a := bothPushed(t)
			a.editApple(userA, "T150000", "T160000", "T153000", "T163000")
			// The CalDAV server gives the time of a change in whole seconds.
			time.Sleep(1100 * time.Millisecond)
			a.userEdit(a.events(userA)[0].ID, at("18:00", "18:30"))
			polls := []func(){a.pollApple, a.poll}
			if first == "google" {
				polls = []func(){a.poll, a.pollApple}
			}
			for _, poll := range polls {
				poll()
				a.push()
				a.pushApple()
			}
			a.wantClock("18:00")
		})
	}
}

func TestNewestOfTwoGoogleUsersWins(t *testing.T) {
	e := setup(t)
	e.connect(userA)
	e.connect(userB)
	e.addTask(shared, "2026-12-16", "15:00", nil)
	e.push()
	e.poll()
	e.backdateTask()
	// The poll reads B before A, because of the order of the user ids.
	e.fakePost("/_fake/events/"+e.appCal[userB]+"/"+e.events(userB)[0].ID, at("16:00", "16:30"))
	time.Sleep(20 * time.Millisecond)
	e.userEdit(e.events(userA)[0].ID, at("18:00", "18:30"))
	if err := e.poller.PollUser(e.ctx, userB); err != nil {
		t.Fatal(err)
	}
	e.push()
	e.poll()
	e.push()
	e.wantClock("18:00")
}

func TestPushKeepsANewerGoogleMoveAfterAnAppleDelete(t *testing.T) {
	a := bothPushed(t)
	events := a.appleEvents(userA)
	if err := a.device(userA, a.appCalendar(userA)).Delete(a.ctx, events[0].Href); err != nil {
		t.Fatal(err)
	}
	a.pollApple()
	if date, _, _, _ := a.taskState(); date != nil {
		t.Fatalf("date after the Apple delete = %v, want none", deref(date))
	}
	a.userEdit(a.events(userA)[0].ID, at("18:00", "18:30"))
	a.push()
	a.poll()
	a.push()
	a.wantClock("18:00")
}

func TestApplePushKeepsANewerMoveAfterAGoogleDelete(t *testing.T) {
	a := bothPushed(t)
	a.fakeDelete("/_fake/events/" + a.appCal[userA] + "/" + a.events(userA)[0].ID)
	a.poll()
	time.Sleep(1100 * time.Millisecond)
	a.editApple(userA, "T150000", "T160000", "T153000", "T163000")
	a.pushApple()
	a.pollApple()
	a.push()
	a.wantClock("16:00")
}

func TestPollKeepsANewerAppChangeAfterAGoogleDelete(t *testing.T) {
	e := setup(t)
	id := e.pushedEvent()
	e.fakeDelete("/_fake/events/" + e.appCal[userA] + "/" + id)
	e.exec(`UPDATE tasks SET time = '17:00', updated_at = now() + interval '1 second' WHERE id = $1`, taskID)
	e.poll()
	e.push()
	e.wantClock("17:00")
}

// The app change is newer than the Google change, so it replaces it.
func TestPushReplacesAnOlderGoogleChange(t *testing.T) {
	e := setup(t)
	id := e.pushedEvent()
	e.userEdit(id, at("16:00", "16:30"))
	e.exec(`UPDATE tasks SET time = '17:00', updated_at = now() + interval '1 second' WHERE id = $1`, taskID)
	e.enqueue()
	e.push()
	e.wantClock("17:00")
	if n := e.outboxRows(); n != 0 {
		t.Errorf("outbox rows = %d, want 0", n)
	}
}

// The answer of a patch is lost. The next push must not take that write for
// a change of the user.
func TestPushAfterALostPatchAnswer(t *testing.T) {
	e := setup(t)
	e.pushedEvent()
	e.exec(`UPDATE tasks SET time = '16:00' WHERE id = $1`, taskID)
	e.fakePost("/_fake/lose-patch/1", nil)
	e.enqueue()
	e.push()
	e.exec(`UPDATE tasks SET time = '17:00' WHERE id = $1`, taskID)
	e.exec(`UPDATE calendar_outbox SET next_attempt_at = now() - interval '1 minute'`)
	e.push()
	e.wantClock("17:00")
}
