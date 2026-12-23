package repeats_test

import (
	"encoding/json"
	"os"
	"testing"
	"time"

	"github.com/KaloyanYosifov/todo-grande/api/internal/repeats"
)

type dateCases struct {
	Fixed []struct {
		Name string `json:"name"`
		Rule struct {
			Mode      string  `json:"mode"`
			Unit      string  `json:"unit"`
			Every     int     `json:"every"`
			Weekdays  int     `json:"weekdays"`
			MonthDay  int     `json:"month_day"`
			StartDate string  `json:"start_date"`
			EndDate   *string `json:"end_date"`
		} `json:"rule"`
		Dates []string `json:"dates"`
		All   bool     `json:"all"`
	} `json:"fixed"`
	After []struct {
		Date   string `json:"date"`
		Unit   string `json:"unit"`
		Every  int    `json:"every"`
		Result string `json:"result"`
	} `json:"after"`
}

func day(t *testing.T, s string) time.Time {
	t.Helper()
	d, err := time.Parse(time.DateOnly, s)
	if err != nil {
		t.Fatal(err)
	}
	return d
}

func TestRepeatDates(t *testing.T) {
	raw, err := os.ReadFile("../../../schema/testdata/repeat_dates.json")
	if err != nil {
		t.Fatal(err)
	}
	var cases dateCases
	if err := json.Unmarshal(raw, &cases); err != nil {
		t.Fatal(err)
	}
	for _, c := range cases.Fixed {
		t.Run(c.Name, func(t *testing.T) {
			rule := repeats.Rule{Mode: c.Rule.Mode, Unit: c.Rule.Unit, Every: c.Rule.Every, Weekdays: c.Rule.Weekdays,
				MonthDay: c.Rule.MonthDay, StartDate: day(t, c.Rule.StartDate)}
			if c.Rule.EndDate != nil {
				end := day(t, *c.Rule.EndDate)
				rule.EndDate = &end
			}
			// One more than the cases, to see the end of a rule with all its dates.
			var got []string
			for n, d := range rule.Dates() {
				if n != len(got)+1 {
					t.Errorf("date %s has the occurrence %d, want %d", d.Format(time.DateOnly), n, len(got)+1)
				}
				got = append(got, d.Format(time.DateOnly))
				if len(got) > len(c.Dates) {
					break
				}
			}
			if c.All && len(got) != len(c.Dates) {
				t.Errorf("dates = %v, want only %v", got, c.Dates)
			}
			if !c.All && len(got) > len(c.Dates) {
				got = got[:len(c.Dates)]
			}
			if len(got) != len(c.Dates) {
				t.Fatalf("dates = %v, want %v", got, c.Dates)
			}
			for i := range got {
				if got[i] != c.Dates[i] {
					t.Errorf("dates = %v, want %v", got, c.Dates)
					break
				}
			}
		})
	}
	for _, c := range cases.After {
		t.Run(c.Date+" plus "+c.Unit, func(t *testing.T) {
			if got := repeats.After(day(t, c.Date), c.Unit, c.Every).Format(time.DateOnly); got != c.Result {
				t.Errorf("After(%s, %d %s) = %s, want %s", c.Date, c.Every, c.Unit, got, c.Result)
			}
		})
	}
}

func TestAssigneeOf(t *testing.T) {
	a, b := "a", "b"
	withTurns := repeats.Rule{AssigneeID: &a, TurnWithID: &b}
	noTurns := repeats.Rule{AssigneeID: &a}
	for n, want := range []string{"a", "b", "a", "b"} {
		if got := withTurns.AssigneeOf(n); got == nil || *got != want {
			t.Errorf("with turns: AssigneeOf(%d) = %v, want %s", n, got, want)
		}
		if got := noTurns.AssigneeOf(n); got == nil || *got != "a" {
			t.Errorf("with no turns: AssigneeOf(%d) = %v, want a", n, got)
		}
	}
}
