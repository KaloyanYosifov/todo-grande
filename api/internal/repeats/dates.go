// Package repeats makes the tasks of a repeat: the dates of a rule, the
// state of a repeat and the worker.
package repeats

import (
	"iter"
	"time"
)

// The modes and units of a repeat.
const (
	ModeFixed     = "fixed"
	ModeAfterDone = "after_done"

	UnitDay   = "day"
	UnitWeek  = "week"
	UnitMonth = "month"
	UnitYear  = "year"
)

// Rule is a repeat rule. Dates are midnight UTC, so that a clock change has
// no effect.
type Rule struct {
	Mode  string
	Unit  string
	Every int
	// Weekdays is the sum of 1 for Monday to 64 for Sunday, for fixed weeks.
	Weekdays int
	// MonthDay is the day of the month for fixed months and years.
	MonthDay  int
	StartDate time.Time
	EndDate   *time.Time
	// ReplacesFrom is the last date that this rule does not make, because its
	// first task had that date in the replaced repeat.
	ReplacesFrom *time.Time
	// AssigneeID has the even occurrences, TurnWithID the odd ones.
	AssigneeID *string
	TurnWithID *string
}

// Dates yields the dates of a fixed rule after StartDate with their
// occurrence numbers, from 1. It stops after EndDate.
func (r Rule) Dates() iter.Seq2[int, time.Time] {
	return func(yield func(int, time.Time) bool) {
		if r.Every < 1 {
			return
		}
		n := 0
		emit := func(d time.Time) bool {
			if !d.After(r.StartDate) || (r.ReplacesFrom != nil && !d.After(*r.ReplacesFrom)) {
				return true
			}
			if r.EndDate != nil && d.After(*r.EndDate) {
				return false
			}
			n++
			return yield(n, d)
		}
		switch r.Unit {
		case UnitDay:
			for k := 1; ; k++ {
				if !emit(r.StartDate.AddDate(0, 0, k*r.Every)) {
					return
				}
			}
		case UnitWeek:
			if r.Weekdays&127 == 0 {
				return
			}
			monday := r.StartDate.AddDate(0, 0, -(int(r.StartDate.Weekday())+6)%7)
			for w := 0; ; w += r.Every {
				for i := range 7 {
					if r.Weekdays&(1<<i) != 0 && !emit(monday.AddDate(0, 0, w*7+i)) {
						return
					}
				}
			}
		case UnitMonth, UnitYear:
			step := r.Every
			if r.Unit == UnitYear {
				step *= 12
			}
			first := time.Date(r.StartDate.Year(), r.StartDate.Month(), 1, 0, 0, 0, 0, time.UTC)
			for k := 0; ; k += step {
				if !emit(dayOfMonth(first.AddDate(0, k, 0), r.MonthDay)) {
					return
				}
			}
		}
	}
}

// After adds the wait to the date. Months and years keep the day, or use the
// last day of a shorter month.
func After(d time.Time, unit string, every int) time.Time {
	switch unit {
	case UnitWeek:
		return d.AddDate(0, 0, 7*every)
	case UnitMonth, UnitYear:
		months := every
		if unit == UnitYear {
			months *= 12
		}
		first := time.Date(d.Year(), d.Month(), 1, 0, 0, 0, 0, time.UTC)
		return dayOfMonth(first.AddDate(0, months, 0), d.Day())
	default:
		return d.AddDate(0, 0, every)
	}
}

// dayOfMonth returns the day of the month of first, or its last day.
func dayOfMonth(first time.Time, day int) time.Time {
	last := first.AddDate(0, 1, -1).Day()
	return first.AddDate(0, 0, min(day, last)-1)
}

// AssigneeOf returns the person of the occurrence number.
func (r Rule) AssigneeOf(n int) *string {
	if r.TurnWithID != nil && n%2 == 1 {
		return r.TurnWithID
	}
	return r.AssigneeID
}
