package repeats_test

import (
	"context"
	"io"
	"log/slog"
	"slices"
	"sync/atomic"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/KaloyanYosifov/todo-grande/api/internal/repeats"
	"github.com/KaloyanYosifov/todo-grande/api/internal/testutil"
)

const (
	userA  = "6f1c2a3b-4d5e-4f60-8a71-92b3c4d5e6f7"
	userB  = "1b2c3d4e-5f6a-4b7c-8d9e-0f1a2b3c4d5e"
	shared = "3d4e5f6a-7b8c-4d9e-8f0a-1b2c3d4e5f6a"
)

type counter struct{ n atomic.Int64 }

func (c *counter) Inc(...string) { c.n.Add(1) }

type makerEnv struct {
	t        *testing.T
	ctx      context.Context
	pool     *pgxpool.Pool
	maker    *repeats.Maker
	now      time.Time
	runs     *counter
	failures *counter
}

// setupMaker makes users A and B in Europe/Sofia, who share a list. The clock
// is 2027-03-01 12:00 UTC, a Monday.
func setupMaker(t *testing.T) *makerEnv {
	t.Helper()
	pool := testutil.StartPostgres(t)
	e := &makerEnv{t: t, ctx: context.Background(), pool: pool,
		now: time.Date(2027, 3, 1, 12, 0, 0, 0, time.UTC), runs: &counter{}, failures: &counter{}}
	e.exec(`INSERT INTO users (id, email) VALUES ($1, 'a@example.com'), ($2, 'b@example.com')`, userA, userB)
	e.exec(`INSERT INTO user_settings (user_id, time_zone) VALUES ($1, 'Europe/Sofia'), ($2, 'Europe/Sofia')`, userA, userB)
	e.exec(`INSERT INTO lists (id, owner_id, name) VALUES ($1, $2, 'Us')`, shared, userA)
	e.exec(`INSERT INTO list_members (list_id, user_id, role) VALUES ($1, $2, 'owner'), ($1, $3, 'member')`,
		shared, userA, userB)
	e.maker = &repeats.Maker{Pool: pool, Logger: slog.New(slog.NewTextHandler(io.Discard, nil)),
		Now: func() time.Time { return e.now }, Runs: e.runs, Failures: e.failures}
	return e
}

func (e *makerEnv) exec(sql string, args ...any) {
	e.t.Helper()
	if _, err := e.pool.Exec(e.ctx, sql, args...); err != nil {
		e.t.Fatalf("exec %q: %v", sql, err)
	}
}

func (e *makerEnv) count(sql string, args ...any) int {
	e.t.Helper()
	var n int
	if err := e.pool.QueryRow(e.ctx, sql, args...).Scan(&n); err != nil {
		e.t.Fatalf("count %q: %v", sql, err)
	}
	return n
}

func (e *makerEnv) strs(sql string, args ...any) []string {
	e.t.Helper()
	rows, err := e.pool.Query(e.ctx, sql, args...)
	if err != nil {
		e.t.Fatal(err)
	}
	out, err := pgx.CollectRows(rows, pgx.RowTo[string])
	if err != nil {
		e.t.Fatal(err)
	}
	return out
}

type spec struct {
	title    string
	mode     string
	unit     string
	every    int
	weekdays *int
	monthDay *int
	start    string
	end      *string
	assignee *string
	turnWith *string
}

func ptr[T any](v T) *T { return &v }

// weekly is a fixed repeat each Tuesday from 2027-03-02.
func weekly() spec {
	return spec{title: "Bins", mode: "fixed", unit: "week", every: 1, weekdays: ptr(2), start: "2027-03-02"}
}

// addRepeat stores a repeat of A in the shared list with its first task and
// its due repeat_state row, and returns the repeat id.
func (e *makerEnv) addRepeat(s spec) string {
	e.t.Helper()
	var id string
	err := e.pool.QueryRow(e.ctx,
		`INSERT INTO repeats (list_id, mode, unit, every, weekdays, month_day, start_date, end_date, title, body_md,
			time, duration_min, reminder_min, assignee_id, turn_with_id, created_by)
		 VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, 'Bring bags', '18:00', 20, 15, $10, $11, $12) RETURNING id::text`,
		shared, s.mode, s.unit, s.every, s.weekdays, s.monthDay, s.start, s.end, s.title, s.assignee, s.turnWith, userA).
		Scan(&id)
	if err != nil {
		e.t.Fatal(err)
	}
	e.exec(`INSERT INTO repeat_state (repeat_id) VALUES ($1)`, id)
	e.exec(`INSERT INTO tasks (list_id, title, body_md, date, time, duration_min, reminder_min, assignee_id, created_by,
			repeat_id, repeat_date)
		 VALUES ($1, $2, 'Bring bags', $3, '18:00', 20, 15, $4, $5, $6, $3)`, shared, s.title, s.start, s.assignee, userA, id)
	return id
}

func (e *makerEnv) run() {
	e.t.Helper()
	if err := e.maker.RunOnce(e.ctx); err != nil {
		e.t.Fatalf("run: %v", err)
	}
}

// due makes the repeat due again.
func (e *makerEnv) due(id string) {
	e.t.Helper()
	e.exec(`UPDATE repeat_state SET due_at = now() - interval '1 minute' WHERE repeat_id = $1`, id)
}

// open returns the repeat dates of the open tasks of the repeat.
func (e *makerEnv) open(id string) []string {
	e.t.Helper()
	return e.strs(`SELECT repeat_date::text FROM tasks WHERE repeat_id = $1 AND done_at IS NULL ORDER BY repeat_date`, id)
}

// taskOn returns the id of the task of the repeat date.
func (e *makerEnv) taskOn(id, date string) string {
	e.t.Helper()
	ids := e.strs(`SELECT id::text FROM tasks WHERE repeat_id = $1 AND repeat_date = $2`, id, date)
	if len(ids) != 1 {
		e.t.Fatalf("tasks on %s = %d, want 1", date, len(ids))
	}
	return ids[0]
}

func (e *makerEnv) assignee(id, date string) string {
	e.t.Helper()
	got := e.strs(`SELECT COALESCE(assignee_id::text, '') FROM tasks WHERE repeat_id = $1 AND repeat_date = $2`, id, date)
	if len(got) != 1 {
		e.t.Fatalf("tasks on %s = %d, want 1", date, len(got))
	}
	return got[0]
}

func (e *makerEnv) remove(taskID string) {
	e.t.Helper()
	if err := pgx.BeginFunc(e.ctx, e.pool, func(tx pgx.Tx) error {
		return repeats.RemoveTask(e.ctx, tx, taskID)
	}); err != nil {
		e.t.Fatal(err)
	}
}

func (e *makerEnv) outbox() int {
	e.t.Helper()
	return e.count(`SELECT count(*) FROM calendar_outbox`)
}

func wantDates(t *testing.T, got []string, want ...string) {
	t.Helper()
	if !slices.Equal(got, want) {
		t.Errorf("dates = %v, want %v", got, want)
	}
}

func TestMakerFillsTheWindow(t *testing.T) {
	e := setupMaker(t)
	id := e.addRepeat(weekly())
	e.run()
	wantDates(t, e.open(id), "2027-03-02", "2027-03-09", "2027-03-16", "2027-03-23")
	if n := e.count(`SELECT count(*) FROM tasks t WHERE repeat_id = $1 AND repeat_date > '2027-03-02'
		AND title = 'Bins' AND list_id = $2 AND time = '18:00' AND duration_min = 20 AND reminder_min = 15
		AND body_md = 'Bring bags' AND created_by = $3 AND note_id IS NULL AND assignee_id IS NULL
		AND EXISTS (SELECT 1 FROM calendar_outbox o WHERE o.task_id = t.id)`, id, shared, userA); n != 3 {
		t.Errorf("new tasks with the fields of the repeat and an outbox row = %d, want 3", n)
	}
}

func TestMakerWindowEndCounts(t *testing.T) {
	e := setupMaker(t)
	id := e.addRepeat(spec{title: "Vitamins", mode: "fixed", unit: "day", every: 1, start: "2027-03-01"})
	e.run()
	got := e.open(id)
	if len(got) != 29 || got[len(got)-1] != "2027-03-29" {
		t.Errorf("dates = %v, want 29 up to 2027-03-29", got)
	}
}

func TestMakerTwiceChangesNothing(t *testing.T) {
	e := setupMaker(t)
	id := e.addRepeat(weekly())
	e.run()
	tasks, outbox := e.count(`SELECT count(*) FROM tasks`), e.outbox()
	e.due(id)
	e.run()
	if n := e.count(`SELECT count(*) FROM tasks`); n != tasks {
		t.Errorf("tasks = %d, want %d", n, tasks)
	}
	if n := e.outbox(); n != outbox {
		t.Errorf("outbox rows = %d, want %d", n, outbox)
	}
}

func TestMakerMovesTheWindow(t *testing.T) {
	e := setupMaker(t)
	id := e.addRepeat(weekly())
	e.run()
	e.now = e.now.AddDate(0, 0, 7)
	e.run()
	wantDates(t, e.open(id), "2027-03-02", "2027-03-09", "2027-03-16", "2027-03-23", "2027-03-30")
}

func TestMakerAfterDowntime(t *testing.T) {
	e := setupMaker(t)
	id := e.addRepeat(weekly())
	e.now = e.now.AddDate(0, 0, 60)
	e.run()
	wantDates(t, e.open(id), "2027-03-02", "2027-05-04", "2027-05-11", "2027-05-18", "2027-05-25")
}

func TestMakerKeepsASkippedDate(t *testing.T) {
	e := setupMaker(t)
	id := e.addRepeat(weekly())
	e.run()
	e.remove(e.taskOn(id, "2027-03-09"))
	e.due(id)
	e.run()
	e.now = e.now.AddDate(0, 0, 7)
	e.run()
	wantDates(t, e.open(id), "2027-03-02", "2027-03-16", "2027-03-23", "2027-03-30")
}

func TestMakerKeepsAMovedDate(t *testing.T) {
	e := setupMaker(t)
	id := e.addRepeat(weekly())
	e.run()
	e.exec(`UPDATE tasks SET date = '2027-03-10' WHERE repeat_id = $1 AND repeat_date = '2027-03-09'`, id)
	e.due(id)
	e.run()
	if n := e.count(`SELECT count(*) FROM tasks WHERE repeat_id = $1 AND date = '2027-03-09'`, id); n != 0 {
		t.Errorf("tasks on 2027-03-09 = %d, want 0", n)
	}
	if n := e.count(`SELECT count(*) FROM tasks WHERE repeat_id = $1`, id); n != 4 {
		t.Errorf("tasks = %d, want 4", n)
	}
}

func TestMakerMakesTheNextMonthlyDate(t *testing.T) {
	rent := spec{title: "Rent", mode: "fixed", unit: "month", every: 1, monthDay: ptr(1), start: "2027-03-01"}
	t.Run("after done", func(t *testing.T) {
		e := setupMaker(t)
		id := e.addRepeat(rent)
		e.run()
		wantDates(t, e.open(id), "2027-03-01")
		e.exec(`UPDATE tasks SET done_at = now() WHERE repeat_id = $1`, id)
		e.due(id)
		e.run()
		wantDates(t, e.open(id), "2027-04-01")
	})
	t.Run("missed", func(t *testing.T) {
		e := setupMaker(t)
		id := e.addRepeat(rent)
		e.now = time.Date(2027, 3, 2, 12, 0, 0, 0, time.UTC)
		e.run()
		wantDates(t, e.open(id), "2027-03-01", "2027-04-01")
	})
}

func TestMakerTurns(t *testing.T) {
	s := weekly()
	s.assignee, s.turnWith = ptr(userA), ptr(userB)
	t.Run("in turn", func(t *testing.T) {
		e := setupMaker(t)
		id := e.addRepeat(s)
		e.run()
		for date, want := range map[string]string{
			"2027-03-02": userA, "2027-03-09": userB, "2027-03-16": userA, "2027-03-23": userB,
		} {
			if got := e.assignee(id, date); got != want {
				t.Errorf("assignee on %s = %s, want %s", date, got, want)
			}
		}
	})
	t.Run("a skip counts as a turn", func(t *testing.T) {
		e := setupMaker(t)
		id := e.addRepeat(s)
		e.now = time.Date(2027, 2, 15, 12, 0, 0, 0, time.UTC)
		e.run()
		wantDates(t, e.open(id), "2027-03-02", "2027-03-09")
		e.remove(e.taskOn(id, "2027-03-09"))
		e.now = time.Date(2027, 3, 1, 12, 0, 0, 0, time.UTC)
		e.run()
		if got := e.assignee(id, "2027-03-16"); got != userA {
			t.Errorf("assignee on 2027-03-16 = %s, want A", got)
		}
	})
}

func TestMakerEndDate(t *testing.T) {
	e := setupMaker(t)
	s := weekly()
	s.end = ptr("2027-03-16")
	id := e.addRepeat(s)
	e.run()
	wantDates(t, e.open(id), "2027-03-02", "2027-03-09", "2027-03-16")
}

// afterDone is a repeat of 3 months after done from 2027-03-01, with turns.
func afterDone() spec {
	return spec{title: "Filter", mode: "after_done", unit: "month", every: 3, start: "2027-03-01",
		assignee: ptr(userA), turnWith: ptr(userB)}
}

// finished adds a repeat of afterDone, finishes its first task at 2027-03-01
// 22:30 UTC, which is 2 March in Sofia, and runs the maker.
func (e *makerEnv) finished() string {
	e.t.Helper()
	id := e.addRepeat(afterDone())
	e.run()
	wantDates(e.t, e.open(id), "2027-03-01")
	e.exec(`UPDATE tasks SET done_at = '2027-03-01 22:30:00+00' WHERE repeat_id = $1`, id)
	e.due(id)
	e.now = time.Date(2027, 3, 2, 8, 0, 0, 0, time.UTC)
	e.run()
	return id
}

func TestMakerAfterDone(t *testing.T) {
	e := setupMaker(t)
	id := e.finished()
	wantDates(t, e.open(id), "2027-06-02")
	if got := e.assignee(id, "2027-06-02"); got != userB {
		t.Errorf("assignee = %s, want B", got)
	}
}

// undo clears the done_at of the first task and runs the maker.
func (e *makerEnv) undo(id string) {
	e.t.Helper()
	e.exec(`UPDATE tasks SET done_at = NULL WHERE repeat_id = $1 AND repeat_date = '2027-03-01'`, id)
	e.due(id)
	e.run()
}

func TestMakerUndo(t *testing.T) {
	e := setupMaker(t)
	id := e.finished()
	made := e.taskOn(id, "2027-06-02")
	e.exec(`DELETE FROM calendar_outbox`)
	e.undo(id)
	wantDates(t, e.open(id), "2027-03-01")
	if n := e.count(`SELECT count(*) FROM deleted_records WHERE table_name = 'tasks' AND id = $1`, made); n != 1 {
		t.Errorf("tombstones = %d, want 1", n)
	}
	if n := e.count(`SELECT count(*) FROM calendar_outbox WHERE task_id = $1`, made); n != 1 {
		t.Errorf("outbox rows of the removed task = %d, want 1", n)
	}
	e.exec(`UPDATE tasks SET done_at = '2027-03-01 22:30:00+00' WHERE repeat_id = $1`, id)
	e.due(id)
	e.run()
	wantDates(t, e.open(id), "2027-06-02")
	if got := e.assignee(id, "2027-06-02"); got != userB {
		t.Errorf("assignee = %s, want B", got)
	}
}

func TestMakerUndoKeepsAChangedTask(t *testing.T) {
	e := setupMaker(t)
	id := e.finished()
	e.exec(`UPDATE tasks SET title = 'Filter (new)', updated_at = now() + interval '1 minute'
		WHERE repeat_id = $1 AND repeat_date = '2027-06-02'`, id)
	e.undo(id)
	wantDates(t, e.open(id), "2027-03-01", "2027-06-02")
}

func TestMakerAfterDoneSkip(t *testing.T) {
	e := setupMaker(t)
	id := e.addRepeat(afterDone())
	e.remove(e.taskOn(id, "2027-03-01"))
	e.exec(`UPDATE repeat_state SET skipped_on = '2027-03-05' WHERE repeat_id = $1`, id)
	e.run()
	wantDates(t, e.open(id), "2027-06-05")
}

func TestMakerAfterDoneEndDate(t *testing.T) {
	e := setupMaker(t)
	s := spec{title: "Water", mode: "after_done", unit: "week", every: 1, start: "2027-03-01", end: ptr("2027-03-07")}
	id := e.addRepeat(s)
	e.exec(`UPDATE tasks SET done_at = '2027-03-01 10:00:00+00' WHERE repeat_id = $1`, id)
	e.run()
	wantDates(t, e.open(id))
}

func TestMakerAfterDoneEarly(t *testing.T) {
	e := setupMaker(t)
	id := e.addRepeat(spec{title: "Water", mode: "after_done", unit: "day", every: 1, start: "2027-03-02"})
	e.exec(`UPDATE tasks SET done_at = '2027-03-01 10:00:00+00' WHERE repeat_id = $1`, id)
	e.run()
	wantDates(t, e.open(id), "2027-03-03")
}

func TestMakerStop(t *testing.T) {
	e := setupMaker(t)
	id := e.addRepeat(weekly())
	e.run()
	e.exec(`UPDATE tasks SET done_at = now() WHERE repeat_id = $1 AND repeat_date = '2027-03-02'`, id)
	e.exec(`DELETE FROM calendar_outbox`)
	e.exec(`UPDATE repeats SET deleted_at = now() WHERE id = $1`, id)
	e.due(id)
	e.run()
	wantDates(t, e.open(id))
	if n := e.count(`SELECT count(*) FROM tasks WHERE repeat_id = $1`, id); n != 1 {
		t.Errorf("finished tasks = %d, want 1", n)
	}
	if n := e.count(`SELECT count(*) FROM deleted_records WHERE table_name = 'tasks'`); n != 3 {
		t.Errorf("tombstones = %d, want 3", n)
	}
	if n := e.outbox(); n != 3 {
		t.Errorf("outbox rows = %d, want 3", n)
	}
	if n := e.count(`SELECT count(*) FROM repeat_state WHERE repeat_id = $1`, id); n != 0 {
		t.Errorf("repeat_state rows = %d, want 0", n)
	}
}

// An upload locks the task first and then the repeat state, so the maker must
// do the same.
func TestMakerStopWhileAnUploadFinishesATask(t *testing.T) {
	e := setupMaker(t)
	id := e.addRepeat(weekly())
	e.run()
	e.exec(`UPDATE repeats SET deleted_at = now() WHERE id = $1`, id)
	e.due(id)
	finished := e.taskOn(id, "2027-03-09")

	upload, err := e.pool.Begin(e.ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = upload.Rollback(e.ctx) }()
	if _, err := upload.Exec(e.ctx, `SELECT 1 FROM tasks WHERE id = $1 FOR UPDATE`, finished); err != nil {
		t.Fatal(err)
	}
	if _, err := upload.Exec(e.ctx, `UPDATE tasks SET done_at = now() WHERE id = $1`, finished); err != nil {
		t.Fatal(err)
	}
	ran := make(chan error, 1)
	go func() { ran <- e.maker.RunOnce(e.ctx) }()
	time.Sleep(300 * time.Millisecond)
	if err := repeats.MarkTaskDue(e.ctx, upload, userA, finished); err != nil {
		t.Fatalf("upload: %v", err)
	}
	if err := upload.Commit(e.ctx); err != nil {
		t.Fatalf("upload: %v", err)
	}
	if err := <-ran; err != nil {
		t.Fatal(err)
	}
	if n := e.failures.n.Load(); n != 0 {
		t.Errorf("failures = %d, want 0", n)
	}
	wantDates(t, e.open(id))
	if n := e.count(`SELECT count(*) FROM tasks WHERE id = $1`, finished); n != 1 {
		t.Error("the finished task is gone")
	}
}

func TestMakerErrorDoesNotStopOthers(t *testing.T) {
	e := setupMaker(t)
	daily := spec{title: "Bad", mode: "fixed", unit: "day", every: 1, start: "2027-03-01"}
	bad := e.addRepeat(daily)
	daily.title = "Good"
	good := e.addRepeat(daily)
	e.exec(`ALTER TABLE tasks ADD CONSTRAINT no_bad CHECK (title <> 'Bad') NOT VALID`)
	e.run()
	var msg *string
	var attempts int
	var dueAt time.Time
	if err := e.pool.QueryRow(e.ctx, `SELECT r.error, s.attempts, s.due_at FROM repeats r
		JOIN repeat_state s ON s.repeat_id = r.id WHERE r.id = $1`, bad).Scan(&msg, &attempts, &dueAt); err != nil {
		t.Fatal(err)
	}
	if msg == nil || *msg != "The next dates could not be made. The server tries again." {
		t.Errorf("error = %v", msg)
	}
	if attempts != 1 || !dueAt.After(e.now) {
		t.Errorf("attempts = %d, due_at = %v, want 1 and after %v", attempts, dueAt, e.now)
	}
	if n := len(e.open(good)); n != 29 {
		t.Errorf("tasks of Good = %d, want 29", n)
	}
	if e.failures.n.Load() != 1 || e.runs.n.Load() != 1 {
		t.Errorf("failures = %d, runs = %d, want 1 and 1", e.failures.n.Load(), e.runs.n.Load())
	}

	e.exec(`ALTER TABLE tasks DROP CONSTRAINT no_bad`)
	e.due(bad)
	e.run()
	if n := e.count(`SELECT count(*) FROM repeats WHERE id = $1 AND error IS NULL`, bad); n != 1 {
		t.Error("the error is still set")
	}
	if n := len(e.open(bad)); n != 29 {
		t.Errorf("tasks of Bad = %d, want 29", n)
	}
}

func TestMakerDeletedList(t *testing.T) {
	e := setupMaker(t)
	id := e.addRepeat(weekly())
	e.exec(`UPDATE lists SET deleted_at = now() WHERE id = $1`, shared)
	e.run()
	wantDates(t, e.open(id), "2027-03-02")
}

func TestMakerSetsTheNextRun(t *testing.T) {
	e := setupMaker(t)
	id := e.addRepeat(weekly())
	e.run()
	var dueAt time.Time
	if err := e.pool.QueryRow(e.ctx, `SELECT due_at FROM repeat_state WHERE repeat_id = $1`, id).Scan(&dueAt); err != nil {
		t.Fatal(err)
	}
	if want := e.now.Add(time.Hour); !dueAt.Equal(want) {
		t.Errorf("due_at = %v, want %v", dueAt, want)
	}
	if e.runs.n.Load() != 1 {
		t.Errorf("runs = %d, want 1", e.runs.n.Load())
	}
}

// A change of a later date sets end_date on the repeat that it replaces.
func TestMakerRemovesOpenDatesAfterTheEnd(t *testing.T) {
	e := setupMaker(t)
	id := e.addRepeat(weekly())
	e.run()
	e.exec(`DELETE FROM calendar_outbox`)
	e.exec(`UPDATE repeats SET end_date = '2027-03-15' WHERE id = $1`, id)
	e.due(id)
	e.run()
	wantDates(t, e.open(id), "2027-03-02", "2027-03-09")
	if n := e.outbox(); n != 2 {
		t.Errorf("outbox rows = %d, want 2", n)
	}
	e.due(id)
	e.run()
	wantDates(t, e.open(id), "2027-03-02", "2027-03-09")
}

// The first task can be gone before the first run, when another person skipped it.
func TestMakerAfterDoneWithNoFirstTask(t *testing.T) {
	e := setupMaker(t)
	id := e.addRepeat(spec{title: "Filter", mode: "after_done", unit: "month", every: 3, start: "2027-03-05"})
	e.exec(`DELETE FROM tasks WHERE repeat_id = $1`, id)
	e.run()
	wantDates(t, e.open(id), "2027-06-05")
}

// A member leaves while the maker runs. No new task names that member.
func TestMakerWaitsForAChangeOfTheTurns(t *testing.T) {
	e := setupMaker(t)
	s := weekly()
	s.assignee, s.turnWith = ptr(userA), ptr(userB)
	id := e.addRepeat(s)
	tx, err := e.pool.Begin(e.ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = tx.Rollback(e.ctx) }()
	if _, err := tx.Exec(e.ctx, `UPDATE repeats SET assignee_id = NULL, turn_with_id = NULL WHERE id = $1`, id); err != nil {
		t.Fatal(err)
	}
	ended := make(chan error, 1)
	go func() { ended <- e.maker.RunOnce(e.ctx) }()
	time.Sleep(300 * time.Millisecond)
	if err := tx.Commit(e.ctx); err != nil {
		t.Fatal(err)
	}
	if err := <-ended; err != nil {
		t.Fatal(err)
	}
	if n := e.count(`SELECT count(*) FROM tasks WHERE repeat_id = $1 AND assignee_id = $2`, id, userB); n != 0 {
		t.Errorf("tasks of the member who left = %d, want 0", n)
	}
	if n := len(e.open(id)); n != 4 {
		t.Errorf("open tasks = %d, want 4", n)
	}
}

// The task was finished long before its date, so the next task has an earlier date.
func TestMakerUndoOfAnEarlyDone(t *testing.T) {
	e := setupMaker(t)
	id := e.addRepeat(spec{title: "Filter", mode: "after_done", unit: "week", every: 1, start: "2027-03-20"})
	first := e.taskOn(id, "2027-03-20")
	e.exec(`UPDATE tasks SET done_at = '2027-03-01 10:00Z', updated_at = now() + interval '1 second' WHERE id = $1`, first)
	e.run()
	wantDates(t, e.open(id), "2027-03-08")
	e.exec(`UPDATE tasks SET done_at = NULL, updated_at = now() + interval '1 second' WHERE id = $1`, first)
	e.due(id)
	e.run()
	wantDates(t, e.open(id), "2027-03-20")
}
