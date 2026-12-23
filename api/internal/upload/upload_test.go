package upload_test

import (
	"context"
	"encoding/json"
	"slices"
	"strings"
	"testing"

	"github.com/KaloyanYosifov/auth/syncupload"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/KaloyanYosifov/todo-grande/api/internal/testutil"
	"github.com/KaloyanYosifov/todo-grande/api/internal/upload"
)

const (
	userA = "6f1c2a3b-4d5e-4f60-8a71-92b3c4d5e6f7"
	userB = "1b2c3d4e-5f6a-4b7c-8d9e-0f1a2b3c4d5e"

	inboxA = "0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"
	inboxB = "2c3d4e5f-6a7b-4c8d-9e0f-1a2b3c4d5e6f"
	shared = "3d4e5f6a-7b8c-4d9e-8f0a-1b2c3d4e5f6a"

	calendarA = "4e5f6a7b-8c9d-4e0f-9a1b-2c3d4e5f6a7b"
	calendarB = "5f6a7b8c-9d0e-4f1a-8b2c-3d4e5f6a7b8c"

	taskID = "6a7b8c9d-0e1f-4a2b-9c3d-4e5f6a7b8c9d"
	noteID = "7b8c9d0e-1f2a-4b3c-8d4e-5f6a7b8c9d0e"
	listID = "8c9d0e1f-2a3b-4c4d-9e5f-6a7b8c9d0e1f"
)

// setup makes users A and B. A owns Inbox A and the shared list S, B is a
// member of S, and B owns Inbox B. Each user has one Google calendar.
func setup(t *testing.T) *pgxpool.Pool {
	t.Helper()
	pool := testutil.StartPostgres(t)
	_, err := pool.Exec(context.Background(), `
		INSERT INTO users (id, email) VALUES
			('`+userA+`', 'a@example.com'),
			('`+userB+`', 'b@example.com');
		INSERT INTO lists (id, owner_id, name, is_inbox) VALUES
			('`+inboxA+`', '`+userA+`', 'Inbox', true),
			('`+inboxB+`', '`+userB+`', 'Inbox', true),
			('`+shared+`', '`+userA+`', 'Us', false);
		INSERT INTO list_members (list_id, user_id, role) VALUES
			('`+inboxA+`', '`+userA+`', 'owner'),
			('`+inboxB+`', '`+userB+`', 'owner'),
			('`+shared+`', '`+userA+`', 'owner'),
			('`+shared+`', '`+userB+`', 'member');
		INSERT INTO calendars (id, user_id, google_calendar_id, name, shown) VALUES
			('`+calendarA+`', '`+userA+`', 'primary', 'Personal', false),
			('`+calendarB+`', '`+userB+`', 'primary', 'Personal', false)`)
	if err != nil {
		t.Fatalf("seed: %v", err)
	}
	return pool
}

// op builds an upload op. The data is decoded with UseNumber, like the upload handler does.
func op(kind, table, id, data string) syncupload.Op {
	o := syncupload.Op{Op: kind, Table: table, ID: id}
	if data != "" {
		dec := json.NewDecoder(strings.NewReader(data))
		dec.UseNumber()
		if err := dec.Decode(&o.Data); err != nil {
			panic(err)
		}
	}
	return o
}

func apply(t *testing.T, pool *pgxpool.Pool, userID string, o syncupload.Op) syncupload.Result {
	t.Helper()
	ctx := context.Background()
	tx, err := pool.Begin(ctx)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	defer func() { _ = tx.Rollback(ctx) }()
	res, err := syncupload.ApplyOp(ctx, tx, upload.Registry(), userID, o)
	if err != nil {
		t.Fatalf("ApplyOp %s %s: %v", o.Op, o.Table, err)
	}
	if err := tx.Commit(ctx); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return res
}

func want(t *testing.T, res syncupload.Result, status syncupload.Status, code string) {
	t.Helper()
	if res.Status != status || res.Code != code {
		t.Fatalf("result = %+v, want status %d code %q", res, status, code)
	}
}

func applied(t *testing.T, res syncupload.Result) {
	t.Helper()
	want(t, res, syncupload.Applied, "")
}

func rejected(t *testing.T, res syncupload.Result, code string) {
	t.Helper()
	want(t, res, syncupload.Rejected, code)
}

func taskJSON(list, userID string) string {
	return `{"list_id":"` + list + `","title":"Buy tickets","created_by":"` + userID + `"}`
}

func count(t *testing.T, pool *pgxpool.Pool, sql string, args ...any) int {
	t.Helper()
	var n int
	if err := pool.QueryRow(context.Background(), sql, args...).Scan(&n); err != nil {
		t.Fatalf("count %q: %v", sql, err)
	}
	return n
}

func TestTaskInOwnList(t *testing.T) {
	pool := setup(t)
	applied(t, apply(t, pool, userA, op("PUT", "tasks", taskID, taskJSON(inboxA, userA))))
	applied(t, apply(t, pool, userA, op("PATCH", "tasks", taskID, `{"title":"Buy train tickets"}`)))
	applied(t, apply(t, pool, userA, op("DELETE", "tasks", taskID, "")))
}

func TestTaskInSharedList(t *testing.T) {
	pool := setup(t)
	applied(t, apply(t, pool, userB, op("PUT", "tasks", taskID, taskJSON(shared, userB))))
	if n := count(t, pool, `SELECT count(*) FROM tasks WHERE id = $1 AND list_id = $2`, taskID, shared); n != 1 {
		t.Errorf("A sees %d tasks in S, want 1", n)
	}
}

func TestTaskInForeignList(t *testing.T) {
	pool := setup(t)
	rejected(t, apply(t, pool, userB, op("PUT", "tasks", taskID, taskJSON(inboxA, userB))), "forbidden")
}

func TestTaskMoveNeedsBothLists(t *testing.T) {
	pool := setup(t)
	applied(t, apply(t, pool, userB, op("PUT", "tasks", taskID, taskJSON(shared, userB))))
	rejected(t, apply(t, pool, userB, op("PATCH", "tasks", taskID, `{"list_id":"`+inboxA+`"}`)), "forbidden")
}

func TestAssigneeMustBeMember(t *testing.T) {
	pool := setup(t)
	data := `{"list_id":"` + inboxB + `","title":"Call","created_by":"` + userB + `","assignee_id":"` + userA + `"}`
	rejected(t, apply(t, pool, userB, op("PUT", "tasks", taskID, data)), "invalid_assignee")
}

func TestForeignTaskPatchHidesMembers(t *testing.T) {
	pool := setup(t)
	applied(t, apply(t, pool, userA, op("PUT", "tasks", taskID, taskJSON(inboxA, userA))))
	for _, assignee := range []string{userA, userB} {
		rejected(t, apply(t, pool, userB, op("PATCH", "tasks", taskID, `{"assignee_id":"`+assignee+`"}`)), "forbidden")
	}
	rejected(t, apply(t, pool, userB, op("PATCH", "tasks", taskID, `{"created_by":"`+userB+`"}`)), "forbidden")
}

func TestCreateList(t *testing.T) {
	pool := setup(t)
	data := `{"owner_id":"` + userA + `","name":"Trip","is_inbox":false}`
	applied(t, apply(t, pool, userA, op("PUT", "lists", listID, data)))
	if n := count(t, pool, `SELECT count(*) FROM list_members WHERE list_id = $1 AND user_id = $2 AND role = 'owner'`, listID, userA); n != 1 {
		t.Errorf("owner rows = %d, want 1", n)
	}
	rejected(t, apply(t, pool, userB, op("PATCH", "lists", listID, `{"name":"Mine"}`)), "forbidden")
}

func TestInboxRules(t *testing.T) {
	pool := setup(t)
	rejected(t, apply(t, pool, userA, op("DELETE", "lists", inboxA, "")), "inbox_protected")
	rejected(t, apply(t, pool, userA, op("PATCH", "lists", shared, `{"is_inbox":true}`)), "forbidden_field")
}

func TestListDeleteOwnerOnly(t *testing.T) {
	pool := setup(t)
	rejected(t, apply(t, pool, userB, op("DELETE", "lists", shared, "")), "forbidden")
	if n := count(t, pool, `SELECT count(*) FROM lists WHERE id = $1`, shared); n != 1 {
		t.Errorf("lists S = %d, want 1", n)
	}
}

func TestServerTablesRejected(t *testing.T) {
	pool := setup(t)
	for _, table := range []string{"list_members", "note_conflicts", "task_events", "calendar_events", "google_status", "profiles"} {
		t.Run(table, func(t *testing.T) {
			rejected(t, apply(t, pool, userA, op("PATCH", table, taskID, `{"id":"`+taskID+`"}`)), "unknown_table")
		})
	}
}

func TestUserSettingsTimeZone(t *testing.T) {
	pool := setup(t)
	var idA, idB string
	if err := pool.QueryRow(context.Background(),
		`INSERT INTO user_settings (user_id, time_zone) VALUES ($1, 'UTC'), ($2, 'UTC') RETURNING id`, userA, userB).Scan(&idA); err != nil {
		t.Fatalf("seed settings: %v", err)
	}
	if err := pool.QueryRow(context.Background(), `SELECT id FROM user_settings WHERE user_id = $1`, userB).Scan(&idB); err != nil {
		t.Fatal(err)
	}
	applied(t, apply(t, pool, userA, op("PATCH", "user_settings", idA, `{"time_zone":"Europe/Berlin","week_start":1}`)))
	if n := count(t, pool, `SELECT count(*) FROM user_settings WHERE id = $1 AND time_zone = 'Europe/Berlin'`, idA); n != 1 {
		t.Errorf("time zone not stored")
	}
	rejected(t, apply(t, pool, userA, op("PATCH", "user_settings", idA, `{"time_zone":"Mars/Base"}`)), "invalid_time_zone")
	rejected(t, apply(t, pool, userA, op("PATCH", "user_settings", idA, `{"user_id":"`+userB+`"}`)), "forbidden")
	rejected(t, apply(t, pool, userA, op("PATCH", "user_settings", idB, `{"time_zone":"Europe/Berlin"}`)), "forbidden")
	rejected(t, apply(t, pool, userA, op("PUT", "user_settings", idA, `{"user_id":"`+userA+`","time_zone":"UTC","week_start":1}`)), "not_allowed")
}

// The Google events of the user keep their clock time in the new zone.
func TestTimeZoneChangeQueuesThePush(t *testing.T) {
	pool := setup(t)
	ctx := context.Background()
	var id string
	if err := pool.QueryRow(ctx,
		`INSERT INTO user_settings (user_id, time_zone) VALUES ($1, 'Europe/Sofia') RETURNING id`, userA).Scan(&id); err != nil {
		t.Fatal(err)
	}
	// An old task keeps its event: a new zone does not change the past.
	const oldTaskID = "7b8c9d0e-1f2a-4b3c-8d4e-5f6a7b8c9d0e"
	if _, err := pool.Exec(ctx, `
		INSERT INTO tasks (id, list_id, title, date, time, created_by) VALUES
			('`+taskID+`', '`+inboxA+`', 'Dentist', CURRENT_DATE + 7, '16:00', '`+userA+`'),
			('`+oldTaskID+`', '`+inboxA+`', 'Gym', CURRENT_DATE - 7, '16:00', '`+userA+`');
		INSERT INTO task_events (task_id, user_id, google_event_id, status) VALUES
			('`+taskID+`', '`+userA+`', 'ev1', 'ok'), ('`+oldTaskID+`', '`+userA+`', 'ev2', 'ok')`); err != nil {
		t.Fatal(err)
	}
	applied(t, apply(t, pool, userA, op("PATCH", "user_settings", id, `{"week_start":0}`)))
	if n := count(t, pool, `SELECT count(*) FROM calendar_outbox`); n != 0 {
		t.Errorf("outbox rows after a week start change = %d, want 0", n)
	}
	applied(t, apply(t, pool, userA, op("PATCH", "user_settings", id, `{"time_zone":"Europe/London"}`)))
	if n := count(t, pool, `SELECT count(*) FROM calendar_outbox WHERE task_id = $1`, taskID); n != 1 {
		t.Errorf("outbox rows after a time zone change = %d, want 1", n)
	}
	if n := count(t, pool, `SELECT count(*) FROM calendar_outbox`); n != 1 {
		t.Errorf("all outbox rows after a time zone change = %d, want 1", n)
	}

	// A user with only Apple Calendar.
	if _, err := pool.Exec(ctx, `DELETE FROM task_events; DELETE FROM calendar_outbox; DELETE FROM apple_outbox;
		INSERT INTO apple_task_events (task_id, user_id, href, status) VALUES ('`+taskID+`', '`+userA+`', 'h', 'ok')`); err != nil {
		t.Fatal(err)
	}
	applied(t, apply(t, pool, userA, op("PATCH", "user_settings", id, `{"time_zone":"Europe/Berlin"}`)))
	if n := count(t, pool, `SELECT count(*) FROM apple_outbox WHERE task_id = $1`, taskID); n != 1 {
		t.Errorf("apple outbox rows after a time zone change = %d, want 1", n)
	}
}

func TestCalendarShownOnly(t *testing.T) {
	pool := setup(t)
	applied(t, apply(t, pool, userA, op("PATCH", "calendars", calendarA, `{"shown":true}`)))
	rejected(t, apply(t, pool, userA, op("PATCH", "calendars", calendarA, `{"name":"Mine"}`)), "forbidden_field")
	rejected(t, apply(t, pool, userA, op("PATCH", "calendars", calendarB, `{"shown":true}`)), "forbidden")
}

// putNote stores a note in S with the version through SQL.
func putNote(t *testing.T, pool *pgxpool.Pool, version int, body string) {
	t.Helper()
	_, err := pool.Exec(context.Background(),
		`INSERT INTO notes (id, list_id, title, body_md, version) VALUES ($1, $2, 'Plans', $3, $4)`,
		noteID, shared, body, version)
	if err != nil {
		t.Fatalf("insert note: %v", err)
	}
}

func noteState(t *testing.T, pool *pgxpool.Pool) (int, string) {
	t.Helper()
	var version int
	var body string
	if err := pool.QueryRow(context.Background(), `SELECT version, body_md FROM notes WHERE id = $1`, noteID).
		Scan(&version, &body); err != nil {
		t.Fatalf("read note: %v", err)
	}
	return version, body
}

func strs(t *testing.T, pool *pgxpool.Pool, sql string, args ...any) []string {
	t.Helper()
	rows, err := pool.Query(context.Background(), sql, args...)
	if err != nil {
		t.Fatalf("query %q: %v", sql, err)
	}
	defer rows.Close()
	var out []string
	for rows.Next() {
		var s string
		if err := rows.Scan(&s); err != nil {
			t.Fatal(err)
		}
		out = append(out, s)
	}
	slices.Sort(out)
	return out
}

func TestNoteVersionMatch(t *testing.T) {
	pool := setup(t)
	putNote(t, pool, 1, "old #draft")
	body := "see [[Gift list]] #travel"
	applied(t, apply(t, pool, userB, op("PATCH", "notes", noteID, `{"body_md":"`+body+`","base_version":1}`)))

	version, got := noteState(t, pool)
	if version != 2 || got != body {
		t.Errorf("note = (%d, %q), want (2, %q)", version, got, body)
	}
	if links := strs(t, pool, `SELECT to_title FROM note_links WHERE note_id = $1`, noteID); !slices.Equal(links, []string{"Gift list"}) {
		t.Errorf("links = %v, want [Gift list]", links)
	}
	if tags := strs(t, pool, `SELECT tag FROM note_tags WHERE note_id = $1`, noteID); !slices.Equal(tags, []string{"travel"}) {
		t.Errorf("tags = %v, want [travel]", tags)
	}
}

func TestNoteVersionConflict(t *testing.T) {
	pool := setup(t)
	putNote(t, pool, 2, "version two")
	want(t, apply(t, pool, userB, op("PATCH", "notes", noteID, `{"body_md":"my edit","base_version":1}`)), syncupload.Ignored, "")

	version, got := noteState(t, pool)
	if version != 2 || got != "version two" {
		t.Errorf("note = (%d, %q), want (2, version two)", version, got)
	}
	var body, author, list string
	var n int
	err := pool.QueryRow(context.Background(),
		`SELECT count(*) OVER (), body_md, author_id::text, list_id::text FROM note_conflicts WHERE note_id = $1`, noteID).
		Scan(&n, &body, &author, &list)
	if err != nil {
		t.Fatalf("read conflict: %v", err)
	}
	if n != 1 || body != "my edit" || author != userB || list != shared {
		t.Errorf("conflict = (%d, %q, %s, %s), want (1, my edit, B, S)", n, body, author, list)
	}
}

func TestNoteLinkFollowsTarget(t *testing.T) {
	pool := setup(t)
	const targetID = "9d0e1f2a-3b4c-4d5e-8f6a-7b8c9d0e1f2a"
	applied(t, apply(t, pool, userA, op("PUT", "notes", noteID,
		`{"list_id":"`+shared+`","title":"Trip","body_md":"[[Gift list]]"}`)))
	target := func() string {
		t.Helper()
		var id *string
		if err := pool.QueryRow(context.Background(),
			`SELECT to_note_id::text FROM note_links WHERE note_id = $1`, noteID).Scan(&id); err != nil {
			t.Fatalf("read link: %v", err)
		}
		if id == nil {
			return ""
		}
		return *id
	}
	if got := target(); got != "" {
		t.Fatalf("target before the note exists = %q, want none", got)
	}

	applied(t, apply(t, pool, userB, op("PUT", "notes", targetID,
		`{"list_id":"`+shared+`","title":"Gift list","body_md":""}`)))
	if got := target(); got != targetID {
		t.Errorf("target after create = %q, want %s", got, targetID)
	}
	applied(t, apply(t, pool, userB, op("PATCH", "notes", targetID, `{"title":"Gifts"}`)))
	if got := target(); got != "" {
		t.Errorf("target after rename = %q, want none", got)
	}
	applied(t, apply(t, pool, userB, op("PATCH", "notes", targetID, `{"title":"Gift list"}`)))
	applied(t, apply(t, pool, userB, op("PATCH", "notes", targetID, `{"deleted_at":"2026-12-06T10:00:00Z"}`)))
	if got := target(); got != "" {
		t.Errorf("target after soft delete = %q, want none", got)
	}
}

func TestNotePutNew(t *testing.T) {
	pool := setup(t)
	data := `{"list_id":"` + shared + `","title":"Trip","body_md":"[[Gift list]] #travel #home","version":7}`
	applied(t, apply(t, pool, userA, op("PUT", "notes", noteID, data)))
	if version, _ := noteState(t, pool); version != 1 {
		t.Errorf("version = %d, want 1", version)
	}
	if links := strs(t, pool, `SELECT to_title FROM note_links WHERE note_id = $1 AND list_id = $2`, noteID, shared); !slices.Equal(links, []string{"Gift list"}) {
		t.Errorf("links = %v, want [Gift list]", links)
	}
	if tags := strs(t, pool, `SELECT tag FROM note_tags WHERE note_id = $1 AND list_id = $2`, noteID, shared); !slices.Equal(tags, []string{"home", "travel"}) {
		t.Errorf("tags = %v, want [home travel]", tags)
	}
}

func TestTaskWriteEnqueuesOutbox(t *testing.T) {
	pool := setup(t)
	outbox := func() int {
		return count(t, pool, `SELECT count(*) FROM calendar_outbox WHERE task_id = $1`, taskID)
	}
	applied(t, apply(t, pool, userA, op("PUT", "tasks", taskID, taskJSON(inboxA, userA))))
	if n := outbox(); n != 1 {
		t.Fatalf("after PUT: outbox = %d, want 1", n)
	}
	applied(t, apply(t, pool, userA, op("PATCH", "tasks", taskID, `{"date":"2026-12-16"}`)))
	if n := outbox(); n != 2 {
		t.Fatalf("after PATCH: outbox = %d, want 2", n)
	}
	applied(t, apply(t, pool, userA, op("DELETE", "tasks", taskID, "")))
	if n := outbox(); n != 3 {
		t.Fatalf("after DELETE: outbox = %d, want 3", n)
	}
}

func TestListSoftDeleteOwnerOnly(t *testing.T) {
	pool := setup(t)
	rejected(t, apply(t, pool, userB, op("PATCH", "lists", shared, `{"deleted_at":"2026-12-06T10:00:00Z"}`)), "forbidden")
	rejected(t, apply(t, pool, userA, op("PATCH", "lists", inboxA, `{"deleted_at":"2026-12-06T10:00:00Z"}`)), "inbox_protected")
	data := `{"owner_id":"` + userA + `","name":"Us","is_inbox":false,"deleted_at":"2026-12-06T10:00:00Z"}`
	rejected(t, apply(t, pool, userB, op("PUT", "lists", shared, data)), "forbidden")
	if n := count(t, pool, `SELECT count(*) FROM lists WHERE deleted_at IS NOT NULL`); n != 0 {
		t.Errorf("deleted lists = %d, want 0", n)
	}
	applied(t, apply(t, pool, userA, op("PATCH", "lists", shared, `{"deleted_at":"2026-12-06T10:00:00Z"}`)))
}

func TestTaskCreatedByIsUser(t *testing.T) {
	pool := setup(t)
	rejected(t, apply(t, pool, userB, op("PUT", "tasks", taskID, taskJSON(shared, userA))), "forbidden")
	applied(t, apply(t, pool, userB, op("PUT", "tasks", taskID, taskJSON(shared, userB))))
	rejected(t, apply(t, pool, userB, op("PATCH", "tasks", taskID, `{"created_by":"`+userA+`"}`)), "forbidden_field")
	rejected(t, apply(t, pool, userA, op("PUT", "tasks", taskID, taskJSON(shared, userA))), "forbidden_field")
	// A member edits the task of another member.
	applied(t, apply(t, pool, userA, op("PUT", "tasks", taskID, taskJSON(shared, userB))))
}

func TestListDeleteEnqueuesOutbox(t *testing.T) {
	pool := setup(t)
	applied(t, apply(t, pool, userA, op("PUT", "tasks", taskID,
		`{"list_id":"`+shared+`","title":"Trip","created_by":"`+userA+`","date":"2026-12-16"}`)))
	if _, err := pool.Exec(context.Background(), `DELETE FROM calendar_outbox`); err != nil {
		t.Fatal(err)
	}
	applied(t, apply(t, pool, userA, op("DELETE", "lists", shared, "")))
	if n := count(t, pool, `SELECT count(*) FROM calendar_outbox WHERE task_id = $1`, taskID); n != 1 {
		t.Errorf("outbox rows = %d, want 1", n)
	}
}

func TestNoteConflictKeepsOtherFields(t *testing.T) {
	pool := setup(t)
	putNote(t, pool, 2, "version two")
	applied(t, apply(t, pool, userB, op("PATCH", "notes", noteID, `{"body_md":"my edit","title":"Trip","base_version":1}`)))
	var title, body string
	if err := pool.QueryRow(context.Background(), `SELECT title, body_md FROM notes WHERE id = $1`, noteID).Scan(&title, &body); err != nil {
		t.Fatal(err)
	}
	if title != "Trip" || body != "version two" {
		t.Errorf("note = (%q, %q), want (Trip, version two)", title, body)
	}
	if n := count(t, pool, `SELECT count(*) FROM note_conflicts WHERE note_id = $1 AND body_md = 'my edit'`, noteID); n != 1 {
		t.Errorf("conflicts = %d, want 1", n)
	}
}

func TestNoteBodyWithoutBaseIsConflict(t *testing.T) {
	pool := setup(t)
	putNote(t, pool, 2, "version two")
	want(t, apply(t, pool, userB, op("PATCH", "notes", noteID, `{"body_md":"my edit"}`)), syncupload.Ignored, "")
	if version, got := noteState(t, pool); version != 2 || got != "version two" {
		t.Errorf("note = (%d, %q), want (2, version two)", version, got)
	}
	if n := count(t, pool, `SELECT count(*) FROM note_conflicts WHERE note_id = $1`, noteID); n != 1 {
		t.Errorf("conflicts = %d, want 1", n)
	}
}

func TestNoteStaleBaseSameBodyKeepsTitle(t *testing.T) {
	pool := setup(t)
	putNote(t, pool, 2, "version two")
	data := `{"list_id":"` + shared + `","title":"Trip","body_md":"version two","base_version":1}`
	applied(t, apply(t, pool, userB, op("PUT", "notes", noteID, data)))
	var title string
	if err := pool.QueryRow(context.Background(), `SELECT title FROM notes WHERE id = $1`, noteID).Scan(&title); err != nil {
		t.Fatal(err)
	}
	if title != "Trip" {
		t.Errorf("title = %q, want Trip", title)
	}
	if n := count(t, pool, `SELECT count(*) FROM note_conflicts WHERE note_id = $1`, noteID); n != 0 {
		t.Errorf("conflicts = %d, want 0", n)
	}
}

func TestNoteMoveMovesConflicts(t *testing.T) {
	pool := setup(t)
	putNote(t, pool, 2, "version two")
	if _, err := pool.Exec(context.Background(),
		`INSERT INTO note_conflicts (note_id, list_id, body_md, author_id) VALUES ($1, $2, 'older edit', $3)`,
		noteID, shared, userB); err != nil {
		t.Fatal(err)
	}
	applied(t, apply(t, pool, userA, op("PATCH", "notes", noteID, `{"list_id":"`+inboxA+`","body_md":"stale edit","base_version":1}`)))
	if n := count(t, pool, `SELECT count(*) FROM note_conflicts WHERE note_id = $1 AND list_id = $2`, noteID, inboxA); n != 2 {
		t.Errorf("conflicts in the new list = %d, want 2", n)
	}
	if n := count(t, pool, `SELECT count(*) FROM note_conflicts WHERE list_id = $1`, shared); n != 0 {
		t.Errorf("conflicts in the old list = %d, want 0", n)
	}
}

func TestListSoftDeleteEnqueuesOutbox(t *testing.T) {
	pool := setup(t)
	applied(t, apply(t, pool, userA, op("PUT", "tasks", taskID,
		`{"list_id":"`+shared+`","title":"Trip","created_by":"`+userA+`","date":"2026-12-16"}`)))
	if _, err := pool.Exec(context.Background(), `DELETE FROM calendar_outbox`); err != nil {
		t.Fatal(err)
	}
	applied(t, apply(t, pool, userA, op("PATCH", "lists", shared, `{"deleted_at":"2026-12-06T10:00:00Z"}`)))
	if n := count(t, pool, `SELECT count(*) FROM calendar_outbox WHERE task_id = $1`, taskID); n != 1 {
		t.Errorf("outbox rows = %d, want 1", n)
	}
}
