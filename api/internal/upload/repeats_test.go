package upload_test

import (
	"context"
	"encoding/json"
	"io"
	"log/slog"
	"testing"
	"time"

	"github.com/KaloyanYosifov/auth/syncupload"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/KaloyanYosifov/todo-grande/api/internal/repeats"
	"github.com/KaloyanYosifov/todo-grande/api/internal/upload"
)

// repeatJSON is a weekly repeat on Tuesday with the changes. A change to nil
// removes the field.
func repeatJSON(list, userID string, changes map[string]any) string {
	data := map[string]any{
		"list_id": list, "mode": "fixed", "unit": "week", "every": 1, "weekdays": 2,
		"start_date": "2026-12-22", "title": "Take out the bins", "created_by": userID, "error": nil,
	}
	for k, v := range changes {
		if v == nil {
			delete(data, k)
		} else {
			data[k] = v
		}
	}
	raw, err := json.Marshal(data)
	if err != nil {
		panic(err)
	}
	return string(raw)
}

// putRepeat makes a repeat through an upload and returns its id.
func putRepeat(t *testing.T, pool *pgxpool.Pool, userID, list string, changes map[string]any) string {
	t.Helper()
	id := uuid.NewString()
	applied(t, apply(t, pool, userID, op("PUT", "repeats", id, repeatJSON(list, userID, changes))))
	return id
}

// isDue reports whether the repeat_state row of the repeat is due.
func isDue(t *testing.T, pool *pgxpool.Pool, repeatID string) bool {
	t.Helper()
	return count(t, pool, `SELECT count(*) FROM repeat_state WHERE repeat_id = $1 AND due_at <= now() AND attempts = 0`, repeatID) == 1
}

func notDue(t *testing.T, pool *pgxpool.Pool, repeatID string) {
	t.Helper()
	if _, err := pool.Exec(context.Background(),
		`UPDATE repeat_state SET due_at = now() + interval '1 hour', attempts = 2 WHERE repeat_id = $1`, repeatID); err != nil {
		t.Fatal(err)
	}
}

func TestCreateRepeat(t *testing.T) {
	pool := setup(t)
	repeatID := putRepeat(t, pool, userA, shared, nil)
	applied(t, apply(t, pool, userA, op("PUT", "tasks", taskID,
		`{"list_id":"`+shared+`","title":"Take out the bins","created_by":"`+userA+`","date":"2026-12-22",
		  "repeat_id":"`+repeatID+`","repeat_date":"2026-12-22"}`)))
	if n := count(t, pool, `SELECT count(*) FROM tasks WHERE id = $1 AND repeat_id = $2 AND repeat_date = '2026-12-22'`,
		taskID, repeatID); n != 1 {
		t.Errorf("tasks with the repeat = %d, want 1", n)
	}
	if n := count(t, pool, `SELECT count(*) FROM repeat_state`); n != 1 || !isDue(t, pool, repeatID) {
		t.Errorf("repeat_state rows = %d, want 1 that is due", n)
	}
}

// PowerSync sends an upload again after a lost answer.
func TestCreateRepeatAgainKeepsTheRow(t *testing.T) {
	pool := setup(t)
	repeatID := putRepeat(t, pool, userA, shared, nil)
	res := apply(t, pool, userA, op("PUT", "repeats", repeatID, repeatJSON(shared, userA, map[string]any{"title": "Other"})))
	want(t, res, syncupload.Ignored, "")
	if n := count(t, pool, `SELECT count(*) FROM repeats WHERE id = $1 AND title = 'Take out the bins'`, repeatID); n != 1 {
		t.Errorf("repeats with the first title = %d, want 1", n)
	}
	if n := count(t, pool, `SELECT count(*) FROM repeat_state`); n != 1 {
		t.Errorf("repeat_state rows = %d, want 1", n)
	}
}

// The second upload waits for the first one and then finds the repeat.
func TestCreateRepeatTwiceAtOnce(t *testing.T) {
	pool := setup(t)
	ctx := context.Background()
	repeatID := uuid.NewString()
	put := op("PUT", "repeats", repeatID, repeatJSON(shared, userA, nil))
	first, err := pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = first.Rollback(ctx) }()
	res, err := syncupload.ApplyOp(ctx, first, upload.Registry(), userA, put)
	if err != nil {
		t.Fatal(err)
	}
	applied(t, res)

	second := make(chan syncupload.Result, 1)
	go func() {
		tx, err := pool.Begin(ctx)
		if err != nil {
			second <- syncupload.Result{Code: err.Error()}
			return
		}
		defer func() { _ = tx.Rollback(ctx) }()
		res, err := syncupload.ApplyOp(ctx, tx, upload.Registry(), userA, put)
		if err == nil {
			err = tx.Commit(ctx)
		}
		if err != nil {
			res = syncupload.Result{Code: err.Error()}
		}
		second <- res
	}()
	time.Sleep(300 * time.Millisecond)
	if err := first.Commit(ctx); err != nil {
		t.Fatal(err)
	}
	want(t, <-second, syncupload.Ignored, "")
	if n := count(t, pool, `SELECT count(*) FROM repeat_state WHERE repeat_id = $1`, repeatID); n != 1 {
		t.Errorf("repeat_state rows = %d, want 1", n)
	}
}

func TestRepeatRules(t *testing.T) {
	pool := setup(t)
	put := func(userID, list string, changes map[string]any) syncupload.Result {
		return apply(t, pool, userID, op("PUT", "repeats", uuid.NewString(), repeatJSON(list, userID, changes)))
	}
	t.Run("a list of another user", func(t *testing.T) {
		rejected(t, put(userA, inboxB, nil), "forbidden")
	})
	t.Run("a wrong creator", func(t *testing.T) {
		rejected(t, put(userA, shared, map[string]any{"created_by": userB}), "forbidden")
	})
	t.Run("an assignee who is not a member", func(t *testing.T) {
		rejected(t, put(userA, inboxA, map[string]any{"assignee_id": userB}), "invalid_assignee")
	})
	t.Run("a turn with a person who is not a member", func(t *testing.T) {
		rejected(t, put(userA, inboxA, map[string]any{"assignee_id": userA, "turn_with_id": userB}), "invalid_assignee")
	})
	t.Run("a turn with no assignee", func(t *testing.T) {
		rejected(t, put(userA, shared, map[string]any{"turn_with_id": userB}), "invalid_record")
	})
	t.Run("a turn with the assignee", func(t *testing.T) {
		rejected(t, put(userA, shared, map[string]any{"assignee_id": userB, "turn_with_id": userB}), "invalid_record")
	})
	t.Run("fixed weeks with no weekdays", func(t *testing.T) {
		rejected(t, put(userA, shared, map[string]any{"weekdays": nil}), "invalid_record")
	})
	t.Run("fixed months with no day", func(t *testing.T) {
		rejected(t, put(userA, shared, map[string]any{"unit": "month", "weekdays": nil}), "invalid_record")
	})
	t.Run("an end date before the start", func(t *testing.T) {
		rejected(t, put(userA, shared, map[string]any{"end_date": "2026-12-21"}), "invalid_record")
	})
	t.Run("an error", func(t *testing.T) {
		rejected(t, put(userA, shared, map[string]any{"error": "Bad"}), "forbidden_field")
	})
	t.Run("a delete", func(t *testing.T) {
		repeatID := putRepeat(t, pool, userA, shared, nil)
		rejected(t, apply(t, pool, userA, op("DELETE", "repeats", repeatID, "")), "not_allowed")
	})
	if n := count(t, pool, `SELECT count(*) FROM repeat_state`); n != 1 {
		t.Errorf("repeat_state rows = %d, want only the one of the accepted repeat", n)
	}
}

func TestRepeatPatchOnlyStops(t *testing.T) {
	pool := setup(t)
	repeatID := putRepeat(t, pool, userA, shared, nil)
	notDue(t, pool, repeatID)
	applied(t, apply(t, pool, userB, op("PATCH", "repeats", repeatID, `{"deleted_at":"2026-12-22T10:00:00Z"}`)))
	if !isDue(t, pool, repeatID) {
		t.Error("the stop did not make the repeat due")
	}
	rejected(t, apply(t, pool, userA, op("PATCH", "repeats", repeatID, `{"title":"Other"}`)), "forbidden_field")
	rejected(t, apply(t, pool, userA, op("PATCH", "repeats", repeatID, `{"deleted_at":null}`)), "forbidden_field")
}

func TestTaskOfAForeignRepeat(t *testing.T) {
	pool := setup(t)
	repeatID := putRepeat(t, pool, userB, inboxB, nil)
	rejected(t, apply(t, pool, userA, op("PUT", "tasks", taskID,
		`{"list_id":"`+inboxA+`","title":"Take out the bins","created_by":"`+userA+`","repeat_id":"`+repeatID+`","repeat_date":"2026-12-22"}`)),
		"invalid_repeat")
}

func TestDoneMakesTheRepeatDue(t *testing.T) {
	pool := setup(t)
	repeatID := putRepeat(t, pool, userA, shared, nil)
	applied(t, apply(t, pool, userA, op("PUT", "tasks", taskID,
		`{"list_id":"`+shared+`","title":"Take out the bins","created_by":"`+userA+`","date":"2026-12-22",
		  "repeat_id":"`+repeatID+`","repeat_date":"2026-12-22"}`)))
	notDue(t, pool, repeatID)
	applied(t, apply(t, pool, userB, op("PATCH", "tasks", taskID, `{"title":"Bins"}`)))
	if isDue(t, pool, repeatID) {
		t.Error("a new title made the repeat due")
	}
	applied(t, apply(t, pool, userB, op("PATCH", "tasks", taskID, `{"done_at":"2026-12-22T10:00:00Z"}`)))
	if !isDue(t, pool, repeatID) {
		t.Error("done did not make the repeat due")
	}
	notDue(t, pool, repeatID)
	applied(t, apply(t, pool, userB, op("PATCH", "tasks", taskID, `{"done_at":null}`)))
	if !isDue(t, pool, repeatID) {
		t.Error("an undo did not make the repeat due")
	}
}

func TestDeleteNotesTheSkip(t *testing.T) {
	pool := setup(t)
	ctx := context.Background()
	repeatID := putRepeat(t, pool, userA, inboxA, map[string]any{"mode": "after_done", "unit": "month", "every": 3, "weekdays": nil})
	addTask := func(date string, done bool) string {
		t.Helper()
		id := uuid.NewString()
		var doneAt *time.Time
		if done {
			now := time.Now()
			doneAt = &now
		}
		if _, err := pool.Exec(ctx, `INSERT INTO tasks (id, list_id, title, date, done_at, created_by, repeat_id, repeat_date)
			VALUES ($1, $2, 'Water filter', $3::date, $4, $5, $6, $3::date)`, id, inboxA, date, doneAt, userA, repeatID); err != nil {
			t.Fatal(err)
		}
		return id
	}
	skippedOn := func() string {
		t.Helper()
		var s *string
		if err := pool.QueryRow(ctx, `SELECT skipped_on::text FROM repeat_state WHERE repeat_id = $1`, repeatID).Scan(&s); err != nil {
			t.Fatal(err)
		}
		if s == nil {
			return ""
		}
		return *s
	}
	today := time.Now().UTC()
	later := today.AddDate(0, 0, 10).Format(time.DateOnly)
	earlier := today.AddDate(0, 0, -5).Format(time.DateOnly)

	notDue(t, pool, repeatID)
	applied(t, apply(t, pool, userA, op("DELETE", "tasks", addTask(later, false), "")))
	if got := skippedOn(); got != later || !isDue(t, pool, repeatID) {
		t.Errorf("skip of a later date: skipped_on = %q, due %v, want %s and due", got, isDue(t, pool, repeatID), later)
	}

	applied(t, apply(t, pool, userA, op("DELETE", "tasks", addTask(earlier, false), "")))
	if got := skippedOn(); got != today.Format(time.DateOnly) {
		t.Errorf("skip of an earlier date: skipped_on = %q, want today %s", got, today.Format(time.DateOnly))
	}

	if _, err := pool.Exec(ctx, `UPDATE repeat_state SET skipped_on = NULL WHERE repeat_id = $1`, repeatID); err != nil {
		t.Fatal(err)
	}
	applied(t, apply(t, pool, userA, op("DELETE", "tasks", addTask(later, true), "")))
	if got := skippedOn(); got != "" {
		t.Errorf("the delete of a finished task set skipped_on = %q", got)
	}

	notDue(t, pool, repeatID)
	rejected(t, apply(t, pool, userB, op("DELETE", "tasks", addTask(later, false), "")), "forbidden")
	if got := skippedOn(); got != "" || isDue(t, pool, repeatID) {
		t.Errorf("the delete of a user who is not a member: skipped_on = %q, due %v", got, isDue(t, pool, repeatID))
	}
}

// day returns the date n days after today in UTC, the zone of a user with no settings.
func day(n int) string { return time.Now().UTC().AddDate(0, 0, n).Format(time.DateOnly) }

func daily(start string, changes map[string]any) map[string]any {
	out := map[string]any{"unit": "day", "weekdays": nil, "start_date": start}
	for k, v := range changes {
		out[k] = v
	}
	return out
}

func repeatEnd(t *testing.T, pool *pgxpool.Pool, id string) (end string, stopped bool) {
	t.Helper()
	if err := pool.QueryRow(context.Background(),
		`SELECT COALESCE(end_date::text, ''), deleted_at IS NOT NULL FROM repeats WHERE id = $1`, id).Scan(&end, &stopped); err != nil {
		t.Fatal(err)
	}
	return end, stopped
}

// A change of a future date and later keeps the dates before it.
func TestReplaceKeepsTheEarlierDates(t *testing.T) {
	pool := setup(t)
	old := putRepeat(t, pool, userA, shared, daily(day(-1), nil))
	notDue(t, pool, old)
	putRepeat(t, pool, userB, shared, daily(day(3), map[string]any{"replaces_id": old, "replaces_from": day(3)}))
	if end, stopped := repeatEnd(t, pool, old); end != day(2) || stopped {
		t.Errorf("old repeat = end %q, stopped %v, want %s and not stopped", end, stopped, day(2))
	}
	if !isDue(t, pool, old) {
		t.Error("the old repeat is not due")
	}
}

func TestReplaceStopsTheOldRepeat(t *testing.T) {
	pool := setup(t)
	for name, c := range map[string]struct {
		old  map[string]any
		from string
	}{
		"from today":          {daily(day(-3), nil), day(0)},
		"from a missed date":  {daily(day(-3), nil), day(-1)},
		"from the first date": {daily(day(5), nil), day(5)},
		"after done":          {daily(day(5), map[string]any{"mode": "after_done"}), day(9)},
	} {
		t.Run(name, func(t *testing.T) {
			old := putRepeat(t, pool, userA, shared, c.old)
			putRepeat(t, pool, userA, shared, daily(c.from, map[string]any{"replaces_id": old, "replaces_from": c.from}))
			if _, stopped := repeatEnd(t, pool, old); !stopped {
				t.Error("the old repeat is not stopped")
			}
		})
	}
}

// The old repeat goes on when the server refuses the new one.
func TestRejectedReplaceKeepsTheOldRepeat(t *testing.T) {
	pool := setup(t)
	old := putRepeat(t, pool, userA, shared, daily(day(-1), nil))
	notDue(t, pool, old)
	put := func(changes map[string]any) syncupload.Result {
		return apply(t, pool, userA, op("PUT", "repeats", uuid.NewString(), repeatJSON(shared, userA, daily(day(3), changes))))
	}
	rejected(t, put(map[string]any{"replaces_id": old, "replaces_from": day(3), "assignee_id": uuid.NewString()}), "invalid_assignee")
	rejected(t, put(map[string]any{"replaces_id": old}), "invalid_record")
	rejected(t, put(map[string]any{"replaces_from": day(3)}), "invalid_record")
	foreign := putRepeat(t, pool, userB, inboxB, daily(day(-1), nil))
	rejected(t, put(map[string]any{"replaces_id": foreign, "replaces_from": day(3)}), "invalid_repeat")
	for _, id := range []string{old, foreign} {
		if end, stopped := repeatEnd(t, pool, id); end != "" || stopped {
			t.Errorf("repeat = end %q, stopped %v, want no change", end, stopped)
		}
	}
	if isDue(t, pool, old) {
		t.Error("a rejected change made the old repeat due")
	}
}

// Two offline devices change the same repeat. The second change must not add
// a second copy of the later dates.
func TestSecondReplaceIsRejected(t *testing.T) {
	pool := setup(t)
	replace := func(old, from string, end any) syncupload.Result {
		return apply(t, pool, userB, op("PUT", "repeats", uuid.NewString(),
			repeatJSON(shared, userB, daily(from, map[string]any{"replaces_id": old, "replaces_from": from, "end_date": end}))))
	}
	old := putRepeat(t, pool, userA, shared, daily(day(-1), nil))
	applied(t, replace(old, day(5), nil))
	rejected(t, replace(old, day(2), nil), "repeat_changed")
	rejected(t, replace(old, day(7), day(9)), "repeat_changed")
	// The part that is left has its own end, so a change of it adds no second copy.
	applied(t, replace(old, day(2), day(4)))

	stopped := putRepeat(t, pool, userA, shared, daily(day(-1), nil))
	applied(t, apply(t, pool, userA, op("PATCH", "repeats", stopped, `{"deleted_at":"2026-12-22T10:00:00Z"}`)))
	rejected(t, replace(stopped, day(3), nil), "repeat_changed")
}

func TestRepeatTaskMovesToAnotherList(t *testing.T) {
	pool := setup(t)
	repeatID := putRepeat(t, pool, userA, shared, daily(day(4), map[string]any{"mode": "after_done"}))
	applied(t, apply(t, pool, userA, op("PUT", "tasks", taskID,
		`{"list_id":"`+shared+`","title":"Filter","created_by":"`+userA+`","date":"`+day(4)+`",
		  "repeat_id":"`+repeatID+`","repeat_date":"`+day(4)+`"}`)))
	rejected(t, apply(t, pool, userA, op("PATCH", "tasks", taskID, `{"list_id":"`+inboxA+`"}`)), "invalid_repeat")
	notDue(t, pool, repeatID)
	applied(t, apply(t, pool, userA, op("PATCH", "tasks", taskID, `{"list_id":"`+inboxA+`","repeat_id":null,"repeat_date":null}`)))
	if n := count(t, pool, `SELECT count(*) FROM repeat_state WHERE repeat_id = $1 AND skipped_on = $2::date`, repeatID, day(4)); n != 1 || !isDue(t, pool, repeatID) {
		t.Error("the move did not count as a skip")
	}
}

// chain is an old daily repeat with its open tasks for the next days, made by the worker.
type chain struct {
	t     *testing.T
	pool  *pgxpool.Pool
	maker *repeats.Maker
	old   string
}

func newChain(t *testing.T, changes map[string]any) *chain {
	t.Helper()
	pool := setup(t)
	c := &chain{t: t, pool: pool, maker: &repeats.Maker{Pool: pool, Logger: slog.New(slog.NewTextHandler(io.Discard, nil))}}
	c.old = putRepeat(t, pool, userA, shared, daily(day(0), changes))
	c.exec(`INSERT INTO tasks (list_id, title, date, assignee_id, created_by, repeat_id, repeat_date)
		SELECT list_id, title, start_date, assignee_id, created_by, id, start_date FROM repeats WHERE id = $1`, c.old)
	c.run()
	return c
}

func (c *chain) exec(sql string, args ...any) {
	c.t.Helper()
	if _, err := c.pool.Exec(context.Background(), sql, args...); err != nil {
		c.t.Fatalf("exec %q: %v", sql, err)
	}
}

func (c *chain) run() {
	c.t.Helper()
	c.exec(`UPDATE repeat_state SET due_at = now()`)
	if err := c.maker.RunOnce(context.Background()); err != nil {
		c.t.Fatal(err)
	}
}

func (c *chain) task(repeatID string, n int) string {
	c.t.Helper()
	var id string
	if err := c.pool.QueryRow(context.Background(),
		`SELECT id::text FROM tasks WHERE repeat_id = $1 AND repeat_date = $2`, repeatID, day(n)).Scan(&id); err != nil {
		c.t.Fatalf("task of day %d: %v", n, err)
	}
	return id
}

// later moves the task of day from to day to, as "and later" does, and returns the new repeat.
func (c *chain) later(repeatID string, from, to int, changes map[string]any) string {
	c.t.Helper()
	id := c.task(repeatID, from)
	all := map[string]any{"replaces_id": repeatID, "replaces_from": day(from)}
	for k, v := range changes {
		all[k] = v
	}
	next := putRepeat(c.t, c.pool, userA, shared, daily(day(to), all))
	applied(c.t, apply(c.t, c.pool, userA, op("PATCH", "tasks", id,
		`{"date":"`+day(to)+`","repeat_id":"`+next+`","repeat_date":"`+day(to)+`"}`)))
	c.run()
	return next
}

// open counts the open tasks on day n, in all repeats.
func (c *chain) open(n int) int {
	c.t.Helper()
	return count(c.t, c.pool, `SELECT count(*) FROM tasks WHERE date = $1 AND done_at IS NULL`, day(n))
}

func TestReplaceWithAnEarlierDateMakesNoDateTwice(t *testing.T) {
	c := newChain(t, map[string]any{"assignee_id": userA, "turn_with_id": userB})
	next := c.later(c.old, 4, 2, map[string]any{"assignee_id": userA, "turn_with_id": userB})
	for n, want := range map[int]int{0: 1, 1: 1, 2: 2, 3: 1, 4: 0, 5: 1, 6: 1} {
		// Day 2 has its own task and the one that the user moved there.
		if got := c.open(n); got != want {
			t.Errorf("open tasks on day %d = %d, want %d", n, got, want)
		}
	}
	if n := count(t, c.pool, `SELECT count(*) FROM tasks WHERE repeat_id = $1 AND repeat_date = $2 AND assignee_id = $3`,
		next, day(5), userB); n != 1 {
		t.Error("the turn after the moved date is not of the second person")
	}
}

func TestReplaceKeepsFinishedAndSkippedDates(t *testing.T) {
	c := newChain(t, nil)
	c.exec(`UPDATE tasks SET done_at = now() WHERE id = $1`, c.task(c.old, 3))
	applied(t, apply(t, c.pool, userB, op("DELETE", "tasks", c.task(c.old, 5), "")))
	next := c.later(c.old, 1, 1, nil)
	for n, want := range map[int]int{1: 1, 2: 1, 3: 0, 4: 1, 5: 0, 6: 1} {
		if got := c.open(n); got != want {
			t.Errorf("open tasks on day %d = %d, want %d", n, got, want)
		}
	}
	// A second change keeps them too.
	c.later(next, 2, 2, nil)
	if c.open(3) != 0 || c.open(5) != 0 || c.open(6) != 1 {
		t.Errorf("after a second change: open on day 3, 5, 6 = %d, %d, %d, want 0, 0, 1", c.open(3), c.open(5), c.open(6))
	}
}

// Two phones connect at the same moment.
func TestTwoReplacesAtOnce(t *testing.T) {
	pool := setup(t)
	ctx := context.Background()
	old := putRepeat(t, pool, userA, shared, daily(day(-1), nil))
	put := func(user, from string) syncupload.Op {
		return op("PUT", "repeats", uuid.NewString(),
			repeatJSON(shared, user, daily(from, map[string]any{"replaces_id": old, "replaces_from": from})))
	}
	first, err := pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = first.Rollback(ctx) }()
	res, err := syncupload.ApplyOp(ctx, first, upload.Registry(), userA, put(userA, day(5)))
	if err != nil {
		t.Fatal(err)
	}
	applied(t, res)
	second := make(chan syncupload.Result, 1)
	go func() {
		tx, err := pool.Begin(ctx)
		if err != nil {
			second <- syncupload.Result{Code: err.Error()}
			return
		}
		defer func() { _ = tx.Rollback(ctx) }()
		res, err := syncupload.ApplyOp(ctx, tx, upload.Registry(), userB, put(userB, day(2)))
		if err != nil {
			res = syncupload.Result{Code: err.Error()}
		}
		second <- res
	}()
	time.Sleep(300 * time.Millisecond)
	if err := first.Commit(ctx); err != nil {
		t.Fatal(err)
	}
	rejected(t, <-second, "repeat_changed")
}

func TestReplaceOfTheEarlierPart(t *testing.T) {
	c := newChain(t, nil)
	c.later(c.old, 5, 5, nil)
	put := func(from, start, end int) syncupload.Result {
		return apply(t, c.pool, userA, op("PUT", "repeats", uuid.NewString(), repeatJSON(shared, userA,
			daily(day(start), map[string]any{"replaces_id": c.old, "replaces_from": day(from), "end_date": day(end)}))))
	}
	rejected(t, put(7, 7, 7), "repeat_changed")
	// The last task of the part moves behind its end.
	applied(t, put(4, 6, 6))
	if end, stopped := repeatEnd(t, c.pool, c.old); end != day(3) || stopped {
		t.Errorf("old repeat = end %q, stopped %v, want %s", end, stopped, day(3))
	}
}

// The day of the person who makes the change counts, not of the one who made the repeat.
func TestReplaceUsesTheZoneOfTheUser(t *testing.T) {
	pool := setup(t)
	if _, err := pool.Exec(context.Background(), `INSERT INTO user_settings (user_id, time_zone)
		VALUES ($1, 'Pacific/Kiritimati'), ($2, 'Pacific/Pago_Pago')`, userA, userB); err != nil {
		t.Fatal(err)
	}
	pago, err := time.LoadLocation("Pacific/Pago_Pago")
	if err != nil {
		t.Fatal(err)
	}
	local := func(n int) string { return time.Now().In(pago).AddDate(0, 0, n).Format(time.DateOnly) }
	old := putRepeat(t, pool, userA, shared, daily(local(-3), nil))
	putRepeat(t, pool, userB, shared, daily(local(1), map[string]any{"replaces_id": old, "replaces_from": local(1)}))
	if end, stopped := repeatEnd(t, pool, old); end != local(0) || stopped {
		t.Errorf("old repeat = end %q, stopped %v, want %s and not stopped", end, stopped, local(0))
	}
}

func TestStopAlsoStopsTheLaterPart(t *testing.T) {
	c := newChain(t, nil)
	next := c.later(c.old, 5, 5, nil)
	last := c.later(next, 8, 8, nil)
	other := putRepeat(t, c.pool, userA, shared, daily(day(0), nil))
	applied(t, apply(t, c.pool, userB, op("PATCH", "repeats", next, `{"deleted_at":"2026-12-22T10:00:00Z"}`)))
	for name, id := range map[string]string{"earlier": c.old, "stopped": next, "later": last} {
		if _, stopped := repeatEnd(t, c.pool, id); !stopped {
			t.Errorf("the %s part is not stopped", name)
		}
	}
	if _, stopped := repeatEnd(t, c.pool, other); stopped {
		t.Error("the stop also stopped another repeat")
	}
	c.run()
	if n := count(t, c.pool, `SELECT count(*) FROM tasks WHERE repeat_id <> $1 AND done_at IS NULL`, other); n != 0 {
		t.Errorf("open tasks after the stop = %d, want 0", n)
	}
}

func TestUndoInAStoppedRepeatMakesAPlainTask(t *testing.T) {
	c := newChain(t, nil)
	id := c.task(c.old, 0)
	applied(t, apply(t, c.pool, userA, op("PATCH", "tasks", id, `{"done_at":"2026-12-22T10:00:00Z"}`)))
	applied(t, apply(t, c.pool, userB, op("PATCH", "repeats", c.old, `{"deleted_at":"2026-12-22T10:00:00Z"}`)))
	c.run()
	applied(t, apply(t, c.pool, userA, op("PATCH", "tasks", id, `{"done_at":null}`)))
	if n := count(t, c.pool, `SELECT count(*) FROM tasks WHERE id = $1 AND done_at IS NULL AND repeat_id IS NULL AND repeat_date IS NULL`, id); n != 1 {
		t.Error("the task is not a plain open task")
	}
}

// PowerSync sends an upload again after a lost answer. Another device can
// change the repeat in between.
func TestLateRetryKeepsTheNewerRepeat(t *testing.T) {
	c := newChain(t, nil)
	next := c.later(c.old, 0, 0, nil)
	last := c.later(next, 0, 0, nil)
	id := c.task(last, 0)
	applied(t, apply(t, c.pool, userA, op("PATCH", "tasks", id, `{"repeat_id":"`+next+`","repeat_date":"`+day(0)+`"}`)))
	if n := count(t, c.pool, `SELECT count(*) FROM tasks WHERE id = $1 AND repeat_id = $2`, id, last); n != 1 {
		t.Error("the late retry took the task out of the newer repeat")
	}
}
