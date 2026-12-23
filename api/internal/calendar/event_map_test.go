package calendar_test

import (
	"testing"
	"time"

	"github.com/KaloyanYosifov/todo-grande/api/internal/calendar"
)

func ptr[T any](v T) *T { return &v }

func TestTaskToEvent(t *testing.T) {
	sofia, err := time.LoadLocation("Europe/Sofia")
	if err != nil {
		t.Fatal(err)
	}

	t.Run("timed", func(t *testing.T) {
		ev, err := calendar.TaskToEvent(calendar.Task{ID: "t1", Title: "Dentist", Date: ptr("2026-12-16"),
			Time: ptr("16:00"), DurationMin: ptr(60)}, sofia)
		if err != nil {
			t.Fatal(err)
		}
		if ev.Start.DateTime != "2026-12-16T16:00:00+02:00" || ev.End.DateTime != "2026-12-16T17:00:00+02:00" ||
			ev.Start.TimeZone != "Europe/Sofia" || ev.End.TimeZone != "Europe/Sofia" || ev.Start.Date != "" {
			t.Errorf("start, end = %+v, %+v", ev.Start, ev.End)
		}
		if ev.Summary != "Dentist" || ev.PrivateProps["taskId"] != "t1" {
			t.Errorf("summary, props = %q, %v", ev.Summary, ev.PrivateProps)
		}
	})

	t.Run("time with seconds", func(t *testing.T) {
		ev, err := calendar.TaskToEvent(calendar.Task{ID: "t1", Date: ptr("2026-12-16"), Time: ptr("16:00:00")}, sofia)
		if err != nil || ev.Start.DateTime != "2026-12-16T16:00:00+02:00" {
			t.Errorf("start = %+v, %v", ev.Start, err)
		}
	})

	t.Run("all day", func(t *testing.T) {
		ev, err := calendar.TaskToEvent(calendar.Task{ID: "t1", Date: ptr("2026-12-16")}, sofia)
		if err != nil {
			t.Fatal(err)
		}
		if ev.Start.Date != "2026-12-16" || ev.End.Date != "2026-12-17" || ev.Start.DateTime != "" {
			t.Errorf("start, end = %+v, %+v", ev.Start, ev.End)
		}
	})

	t.Run("default duration", func(t *testing.T) {
		ev, err := calendar.TaskToEvent(calendar.Task{ID: "t1", Date: ptr("2026-12-16"), Time: ptr("16:00")}, sofia)
		if err != nil || ev.End.DateTime != "2026-12-16T16:30:00+02:00" {
			t.Errorf("end = %+v, %v", ev.End, err)
		}
	})

	t.Run("reminders", func(t *testing.T) {
		ev, _ := calendar.TaskToEvent(calendar.Task{ID: "t1", Date: ptr("2026-12-16"), ReminderMin: ptr(30)}, sofia)
		if ev.Reminders.UseDefault || len(ev.Reminders.Overrides) != 1 ||
			ev.Reminders.Overrides[0].Method != "popup" || ev.Reminders.Overrides[0].Minutes != 30 {
			t.Errorf("reminders = %+v", ev.Reminders)
		}
		ev, _ = calendar.TaskToEvent(calendar.Task{ID: "t1", Date: ptr("2026-12-16")}, sofia)
		// "None" means no popup, not the default of the calendar.
		if ev.Reminders == nil || ev.Reminders.UseDefault || ev.Reminders.Overrides == nil || len(ev.Reminders.Overrides) != 0 {
			t.Errorf("no reminder = %+v", ev.Reminders)
		}
	})
}
