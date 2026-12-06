// Package calendar syncs tasks with Google Calendar: the outbox pusher sends
// task changes to Google, and the poller brings Google changes back.
package calendar

import (
	"fmt"
	"time"

	"github.com/KaloyanYosifov/todo-grande/api/internal/google"
)

// DefaultDurationMin is the length of a timed task with no duration.
const DefaultDurationMin = 30

// TaskPropKey is the private event property that holds the task id.
const TaskPropKey = "taskId"

// Task is a task row with the fields that the sync uses. Date is YYYY-MM-DD
// and Time is HH:MM, both in the user's time zone.
type Task struct {
	ID          string
	ListID      string
	Title       string
	Date        *string
	Time        *string
	DurationMin *int
	ReminderMin *int
	AssigneeID  *string
	Deleted     bool
	UpdatedAt   time.Time
}

// TaskToEvent returns the Google event of a dated task in the time zone.
func TaskToEvent(t Task, loc *time.Location) (google.Event, error) {
	if t.Date == nil {
		return google.Event{}, fmt.Errorf("task %s has no date", t.ID)
	}
	day, err := time.ParseInLocation(time.DateOnly, *t.Date, loc)
	if err != nil {
		return google.Event{}, fmt.Errorf("task %s date: %w", t.ID, err)
	}
	ev := google.Event{
		Summary:      t.Title,
		PrivateProps: map[string]string{TaskPropKey: t.ID},
		Reminders:    &google.Reminders{UseDefault: true},
	}
	if t.ReminderMin != nil {
		ev.Reminders = &google.Reminders{Overrides: []google.Reminder{{Method: "popup", Minutes: *t.ReminderMin}}}
	}
	if t.Time == nil {
		ev.Start = &google.EventTime{Date: day.Format(time.DateOnly)}
		ev.End = &google.EventTime{Date: day.AddDate(0, 0, 1).Format(time.DateOnly)}
		return ev, nil
	}
	clock, err := time.Parse("15:04", (*t.Time)[:min(len(*t.Time), 5)])
	if err != nil {
		return google.Event{}, fmt.Errorf("task %s time: %w", t.ID, err)
	}
	start := time.Date(day.Year(), day.Month(), day.Day(), clock.Hour(), clock.Minute(), 0, 0, loc)
	duration := DefaultDurationMin
	if t.DurationMin != nil {
		duration = *t.DurationMin
	}
	end := start.Add(time.Duration(duration) * time.Minute)
	ev.Start = &google.EventTime{DateTime: start.Format(time.RFC3339), TimeZone: loc.String()}
	ev.End = &google.EventTime{DateTime: end.Format(time.RFC3339), TimeZone: loc.String()}
	return ev, nil
}
