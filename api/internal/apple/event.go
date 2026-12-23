package apple

import (
	"bytes"
	"errors"
	"fmt"
	"slices"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/emersion/go-ical"
)

const (
	// maxInstances is the most instances of one event that the app reads.
	maxInstances = 1000
	// maxTitle is the title limit of the task schema.
	maxTitle = 500
	// alarmUID marks the alarm of the app, so that alarms of the user stay.
	alarmUID = "todo-grande-reminder"
	// zoneStart is the start of the one rule in a zone definition of the app.
	zoneStart = "19700101T000000"
)

// Event is an event with the fields that the sync uses. An all-day event
// starts and ends at UTC midnight.
type Event struct {
	// Instance names one instance of a recurring event. It is empty for the
	// event itself.
	Instance string
	Title    string
	Location string
	Start    time.Time
	End      time.Time
	AllDay   bool
}

// Same reports whether the two events have the same title and time.
func (e Event) Same(o Event) bool {
	return e.Title == o.Title && e.AllDay == o.AllDay && e.Start.Equal(o.Start) && e.End.Equal(o.End)
}

// CleanTitle returns the title in the form that both a task and an event can
// hold.
func CleanTitle(s string) string {
	s = strings.TrimSpace(strings.ReplaceAll(s, "\r", ""))
	if utf8.RuneCountInString(s) > maxTitle {
		s = string([]rune(s)[:maxTitle])
	}
	return s
}

// dateTime parses a time property. A time with no zone, or with a zone that
// is not an IANA name, is in loc.
func dateTime(p *ical.Prop, loc *time.Location) (time.Time, bool, error) {
	if p == nil {
		return time.Time{}, false, errors.New("no time")
	}
	if p.ValueType() == ical.ValueDate || len(p.Value) == len("20060102") {
		t, err := time.Parse("20060102", p.Value)
		return t, true, err
	}
	if zone := p.Params.Get(ical.ParamTimezoneID); zone != "" {
		if tz, err := time.LoadLocation(zone); err == nil {
			loc = tz
		}
	}
	if strings.HasSuffix(p.Value, "Z") {
		t, err := time.Parse(utcTimeFormat, p.Value)
		return t, false, err
	}
	t, err := time.ParseInLocation("20060102T150405", p.Value, loc)
	return t, false, err
}

func readEvent(comp *ical.Component, loc *time.Location) (Event, error) {
	start, allDay, err := dateTime(comp.Props.Get(ical.PropDateTimeStart), loc)
	if err != nil {
		return Event{}, fmt.Errorf("event start: %w", err)
	}
	end := start
	if p := comp.Props.Get(ical.PropDateTimeEnd); p != nil {
		if end, _, err = dateTime(p, loc); err != nil {
			return Event{}, fmt.Errorf("event end: %w", err)
		}
	} else if p := comp.Props.Get(ical.PropDuration); p != nil {
		d, err := p.Duration()
		if err != nil {
			return Event{}, fmt.Errorf("event duration: %w", err)
		}
		end = start.Add(d)
	}
	if allDay && !end.After(start) {
		end = start.AddDate(0, 0, 1)
	}
	ev := Event{Start: start, End: end, AllDay: allDay}
	if title, err := comp.Props.Text(ical.PropSummary); err == nil {
		ev.Title = CleanTitle(title)
	}
	if location, err := comp.Props.Text(ical.PropLocation); err == nil {
		ev.Location = location
	}
	if p := comp.Props.Get(ical.PropRecurrenceID); p != nil {
		ev.Instance = p.Value
	}
	return ev, nil
}

// Instances returns the events of an object that Client.Events returned. It
// skips cancelled events and events that it cannot read.
func (o *Object) Instances(loc *time.Location) []Event {
	var out []Event
	for _, comp := range o.Data.Children {
		if comp.Name != ical.CompEvent {
			continue
		}
		if p := comp.Props.Get(ical.PropStatus); p != nil && strings.EqualFold(p.Value, string(ical.EventCancelled)) {
			continue
		}
		ev, err := readEvent(comp, loc)
		if err != nil {
			continue
		}
		if out = append(out, ev); len(out) == maxInstances {
			break
		}
	}
	return out
}

// master returns the event itself, not an exception of a recurring event.
func (o *Object) master() *ical.Component {
	for _, comp := range o.Data.Children {
		if comp.Name == ical.CompEvent && comp.Props.Get(ical.PropRecurrenceID) == nil {
			return comp
		}
	}
	return nil
}

// Event returns the event of the object.
func (o *Object) Event(loc *time.Location) (Event, error) {
	comp := o.master()
	if comp == nil {
		return Event{}, errors.New("the object has no event")
	}
	return readEvent(comp, loc)
}

// ModifiedAt returns when the event changed. The time from the server is
// better than the time from the calendar app, which a user can set. The
// result is never after now.
func (o *Object) ModifiedAt(now time.Time) time.Time {
	t := o.Modified
	if comp := o.master(); t.IsZero() && comp != nil {
		for _, name := range []string{ical.PropLastModified, ical.PropDateTimeStamp} {
			if v, _, err := dateTime(comp.Props.Get(name), time.UTC); err == nil {
				t = v
				break
			}
		}
	}
	if t.IsZero() || t.After(now) {
		return now
	}
	return t
}

// NewObject returns an object with an empty event.
func NewObject(href, uid string) *Object {
	cal := ical.NewCalendar()
	cal.Props.SetText(ical.PropVersion, "2.0")
	cal.Props.SetText(ical.PropProductID, "-//Todo Grande//Calendar sync//EN")
	ev := ical.NewComponent(ical.CompEvent)
	ev.Props.SetText(ical.PropUID, uid)
	cal.Children = append(cal.Children, ev)
	return &Object{Href: href, Data: cal}
}

// Matches reports whether the object already has the event and the reminder.
func (o *Object) Matches(want Event, reminderMin *int, loc *time.Location) bool {
	got, err := o.Event(loc)
	if err != nil {
		return false
	}
	if !got.Same(want) {
		return false
	}
	var minutes *int
	for _, child := range o.master().Children {
		if !isAppAlarm(child) {
			continue
		}
		if p := child.Props.Get(ical.PropTrigger); p != nil {
			if d, err := p.Duration(); err == nil {
				m := int(-d / time.Minute)
				minutes = &m
			}
		}
	}
	if minutes == nil || reminderMin == nil {
		return minutes == nil && reminderMin == nil
	}
	return *minutes == *reminderMin
}

func isAppAlarm(c *ical.Component) bool {
	p := c.Props.Get(ical.PropUID)
	return c.Name == ical.CompAlarm && p != nil && strings.EqualFold(p.Value, alarmUID)
}

// Set writes the title, the time and the reminder of a task to the event. All
// other data of the event stays.
func (o *Object) Set(want Event, reminderMin *int, loc *time.Location, now time.Time) error {
	ev := o.master()
	if ev == nil {
		return errors.New("the object has no event")
	}
	ev.Props.SetText(ical.PropSummary, want.Title)
	ev.Props.Del(ical.PropDuration)
	if want.AllDay {
		ev.Props.SetDate(ical.PropDateTimeStart, want.Start)
		ev.Props.SetDate(ical.PropDateTimeEnd, want.End)
	} else {
		ev.Props.SetDateTime(ical.PropDateTimeStart, want.Start.In(loc))
		ev.Props.SetDateTime(ical.PropDateTimeEnd, want.End.In(loc))
		o.addTimeZone(want.Start.In(loc))
	}
	ev.Props.SetDateTime(ical.PropDateTimeStamp, now.UTC())
	ev.Props.SetDateTime(ical.PropLastModified, now.UTC())
	sequence := 0
	if p := ev.Props.Get(ical.PropSequence); p != nil {
		if n, err := p.Int(); err == nil {
			sequence = n + 1
		}
	}
	seq := ical.NewProp(ical.PropSequence)
	seq.Value = strconv.Itoa(sequence)
	ev.Props.Set(seq)

	children := ev.Children[:0]
	for _, child := range ev.Children {
		if !isAppAlarm(child) {
			children = append(children, child)
		}
	}
	ev.Children = children
	if reminderMin != nil {
		alarm := ical.NewComponent(ical.CompAlarm)
		alarm.Props.SetText(ical.PropUID, alarmUID)
		alarm.Props.SetText(ical.PropAction, "DISPLAY")
		alarm.Props.SetText(ical.PropDescription, "Reminder")
		trigger := ical.NewProp(ical.PropTrigger)
		trigger.Value = "-PT" + strconv.Itoa(*reminderMin) + "M"
		alarm.Props.Set(trigger)
		ev.Children = append(ev.Children, alarm)
	}
	return nil
}

// addTimeZone adds the zone definition of a time, which the format requires.
// Calendar apps know the IANA name, so the offset at the event is enough.
func (o *Object) addTimeZone(at time.Time) {
	name := at.Location().String()
	if at.Location() == time.UTC {
		return
	}
	for i, child := range o.Data.Children {
		p := child.Props.Get(ical.PropTimezoneID)
		if child.Name != ical.CompTimezone || p == nil || p.Value != name {
			continue
		}
		if !isAppZone(child) {
			return
		}
		// The offset can differ at the new time of the event.
		o.Data.Children = slices.Delete(o.Data.Children, i, i+1)
		break
	}
	abbreviation, _ := at.Zone()
	rule := ical.NewComponent(ical.CompTimezoneStandard)
	rule.Props.SetText(ical.PropTimezoneName, abbreviation)
	for prop, value := range map[string]string{
		ical.PropDateTimeStart:      zoneStart,
		ical.PropTimezoneOffsetFrom: at.Format("-0700"),
		ical.PropTimezoneOffsetTo:   at.Format("-0700"),
	} {
		p := ical.NewProp(prop)
		p.Value = value
		rule.Props.Set(p)
	}
	zone := ical.NewComponent(ical.CompTimezone)
	zone.Props.SetText(ical.PropTimezoneID, name)
	zone.Children = append(zone.Children, rule)
	o.Data.Children = append([]*ical.Component{zone}, o.Data.Children...)
}

func isAppZone(zone *ical.Component) bool {
	if len(zone.Children) != 1 {
		return false
	}
	p := zone.Children[0].Props.Get(ical.PropDateTimeStart)
	return p != nil && p.Value == zoneStart
}

// Encode returns the object in the iCalendar format.
func (o *Object) Encode() ([]byte, error) {
	var buf bytes.Buffer
	if err := ical.NewEncoder(&buf).Encode(o.Data); err != nil {
		return nil, err
	}
	return fold(buf.Bytes()), nil
}

// fold breaks each line after 75 bytes at most, as RFC 5545 asks. The encoder
// writes long lines.
func fold(data []byte) []byte {
	var out bytes.Buffer
	for line := range bytes.SplitSeq(bytes.TrimSuffix(data, []byte("\r\n")), []byte("\r\n")) {
		for limit := 75; len(line) > limit; limit = 74 {
			cut := limit
			for !utf8.RuneStart(line[cut]) {
				cut--
			}
			out.Write(line[:cut])
			out.WriteString("\r\n ")
			line = line[cut:]
		}
		out.Write(line)
		out.WriteString("\r\n")
	}
	return out.Bytes()
}
