// Package calendar syncs tasks with Google Calendar and Apple Calendar. For
// each provider, a pusher sends task changes to the calendars, and a poller
// brings calendar changes back.
package calendar

import (
	"fmt"
	"time"

	"github.com/KaloyanYosifov/todo-grande/api/internal/google"
)

// DefaultDurationMin is the length of a timed task with no duration.
const DefaultDurationMin = 30

// TaskPropKey is the private event property that holds the task id.
const TaskPropKey = google.TaskPropKey

// Task is a task row with the fields that the sync uses. Date is YYYY-MM-DD
// and Time is HH:MM, both in the user's time zone. ReminderMin is nil for a
// done task and for a task with no time.
type Task struct {
	ID          string
	ListID      string
	Title       string
	Date        *string
	Time        *string
	DurationMin *int
	ReminderMin *int
	AssigneeID  *string
	RepeatID    *string
	Done        bool
	Deleted     bool
	UpdatedAt   time.Time
}

// taskTimes returns the start and the end of a dated task in the time zone. A
// task with no time is all day, from midnight to midnight.
func taskTimes(t Task, loc *time.Location) (start, end time.Time, allDay bool, err error) {
	if t.Date == nil {
		return start, end, false, fmt.Errorf("task %s has no date", t.ID)
	}
	day, err := time.ParseInLocation(time.DateOnly, *t.Date, loc)
	if err != nil {
		return start, end, false, fmt.Errorf("task %s date: %w", t.ID, err)
	}
	if t.Time == nil {
		return day, day.AddDate(0, 0, 1), true, nil
	}
	clock, err := time.Parse("15:04", (*t.Time)[:min(len(*t.Time), 5)])
	if err != nil {
		return start, end, false, fmt.Errorf("task %s time: %w", t.ID, err)
	}
	start = time.Date(day.Year(), day.Month(), day.Day(), clock.Hour(), clock.Minute(), 0, 0, loc)
	duration := DefaultDurationMin
	if t.DurationMin != nil {
		duration = *t.DurationMin
	}
	return start, start.Add(time.Duration(duration) * time.Minute), false, nil
}

// TaskToEvent returns the Google event of a dated task in the time zone.
func TaskToEvent(t Task, loc *time.Location) (google.Event, error) {
	start, end, allDay, err := taskTimes(t, loc)
	if err != nil {
		return google.Event{}, err
	}
	ev := google.Event{
		Summary:      t.Title,
		PrivateProps: map[string]string{TaskPropKey: t.ID},
		Reminders:    &google.Reminders{Overrides: []google.Reminder{}},
	}
	if t.ReminderMin != nil {
		ev.Reminders = &google.Reminders{Overrides: []google.Reminder{{Method: "popup", Minutes: *t.ReminderMin}}}
	}
	if allDay {
		ev.Start = &google.EventTime{Date: start.Format(time.DateOnly)}
		ev.End = &google.EventTime{Date: end.Format(time.DateOnly)}
		return ev, nil
	}
	ev.Start = &google.EventTime{DateTime: start.Format(time.RFC3339), TimeZone: loc.String()}
	ev.End = &google.EventTime{DateTime: end.Format(time.RFC3339), TimeZone: loc.String()}
	return ev, nil
}
