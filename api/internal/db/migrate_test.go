package db_test

import (
	"context"
	"errors"
	"slices"
	"testing"

	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/KaloyanYosifov/todo-grande/api/internal/testutil"
)

var syncedTables = []string{
	"apple_status", "apple_task_events",
	"calendar_events", "calendars", "google_status", "list_members", "lists", "note_conflicts",
	"note_links", "note_tags", "notes", "profiles", "repeats", "task_events", "tasks", "user_settings",
}

var serverTables = []string{
	"google_accounts", "calendar_cursors", "calendar_outbox", "google_oauth_states", "list_invites",
	"users", "deleted_records", "apple_accounts", "apple_outbox", "repeat_state",
}

func TestCoreTablesAndPublication(t *testing.T) {
	pool := testutil.StartPostgres(t)
	ctx := context.Background()

	for _, table := range append(slices.Clone(syncedTables), serverTables...) {
		var exists bool
		err := pool.QueryRow(ctx, "SELECT to_regclass('public.' || $1) IS NOT NULL", table).Scan(&exists)
		if err != nil {
			t.Fatalf("check table %s: %v", table, err)
		}
		if !exists {
			t.Errorf("table %s does not exist", table)
		}
	}

	rows, err := pool.Query(ctx,
		"SELECT tablename FROM pg_publication_tables WHERE pubname = 'powersync' ORDER BY tablename")
	if err != nil {
		t.Fatalf("query publication: %v", err)
	}
	var published []string
	for rows.Next() {
		var name string
		if err := rows.Scan(&name); err != nil {
			t.Fatalf("scan publication table: %v", err)
		}
		published = append(published, name)
	}
	if err := rows.Err(); err != nil {
		t.Fatalf("read publication tables: %v", err)
	}
	if !slices.Equal(published, syncedTables) {
		t.Errorf("publication powersync has %v, want %v", published, syncedTables)
	}

	for _, table := range syncedTables {
		if !hasPrivilege(t, pool, table, "SELECT") {
			t.Errorf("powersync_repl has no SELECT on %s", table)
		}
	}
	for _, table := range serverTables {
		if hasPrivilege(t, pool, table, "SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER") {
			t.Errorf("powersync_repl has a privilege on server table %s", table)
		}
	}
}

func TestListMembersFKDeferred(t *testing.T) {
	pool := testutil.StartPostgres(t)
	ctx := context.Background()

	const userID = "6f1c2a3b-4d5e-4f60-8a71-92b3c4d5e6f7"
	const listID = "0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"
	_, err := pool.Exec(ctx,
		`INSERT INTO users (id, email) VALUES ($1, 'a@example.com')`, userID)
	if err != nil {
		t.Fatalf("insert user: %v", err)
	}

	tx, err := pool.Begin(ctx)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	defer func() { _ = tx.Rollback(ctx) }()
	if _, err := tx.Exec(ctx,
		`INSERT INTO list_members (list_id, user_id, role) VALUES ($1, $2, 'owner')`, listID, userID); err != nil {
		t.Fatalf("insert list_members first: %v", err)
	}
	if _, err := tx.Exec(ctx,
		`INSERT INTO lists (id, owner_id, name, is_inbox) VALUES ($1, $2, 'Inbox', true)`, listID, userID); err != nil {
		t.Fatalf("insert list: %v", err)
	}
	if err := tx.Commit(ctx); err != nil {
		t.Fatalf("commit: %v", err)
	}
}

func TestMigrateCreatesShadowUsers(t *testing.T) {
	pool := testutil.StartPostgres(t)
	ctx := context.Background()

	rows, err := pool.Query(ctx, `SELECT column_name FROM information_schema.columns
		WHERE table_schema = 'public' AND table_name = 'users' ORDER BY column_name`)
	if err != nil {
		t.Fatalf("query users columns: %v", err)
	}
	var columns []string
	for rows.Next() {
		var name string
		if err := rows.Scan(&name); err != nil {
			t.Fatalf("scan column: %v", err)
		}
		columns = append(columns, name)
	}
	if err := rows.Err(); err != nil {
		t.Fatalf("read columns: %v", err)
	}
	if want := []string{"created_at", "email", "id"}; !slices.Equal(columns, want) {
		t.Errorf("users has columns %v, want %v", columns, want)
	}

	for table, want := range map[string]bool{
		"deleted_records":      true,
		"sync_db_version":      true,
		"go_shares_db_version": false,
	} {
		var exists bool
		if err := pool.QueryRow(ctx, "SELECT to_regclass('public.' || $1) IS NOT NULL", table).Scan(&exists); err != nil {
			t.Fatalf("check table %s: %v", table, err)
		}
		if exists != want {
			t.Errorf("table %s exists = %v, want %v", table, exists, want)
		}
	}

	const userID = "3c2b1a09-8f7e-4d6c-9b5a-4e3d2c1b0a99"
	if _, err := pool.Exec(ctx, `INSERT INTO users (id, email) VALUES ($1, 'a@example.com')`, userID); err != nil {
		t.Fatalf("insert user: %v", err)
	}
	_, err = pool.Exec(ctx, `INSERT INTO users (id, email) VALUES ($1, 'b@example.com')`, userID)
	var pgErr *pgconn.PgError
	if !errors.As(err, &pgErr) || pgErr.Code != "23505" {
		t.Errorf("second insert of the same id: got %v, want a unique violation", err)
	}
}

func hasPrivilege(t *testing.T, pool *pgxpool.Pool, table, privs string) bool {
	t.Helper()
	var ok bool
	err := pool.QueryRow(context.Background(),
		"SELECT has_table_privilege('powersync_repl', 'public.' || $1, $2)", table, privs).Scan(&ok)
	if err != nil {
		t.Fatalf("check privilege on %s: %v", table, err)
	}
	return ok
}

func TestOneTaskForEachRepeatDate(t *testing.T) {
	pool := testutil.StartPostgres(t)
	ctx := context.Background()

	const userID = "6f1c2a3b-4d5e-4f60-8a71-92b3c4d5e6f7"
	const listID = "0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"
	const repeatID = "1d2e3f40-5a6b-4c7d-8e9f-0a1b2c3d4e5f"
	_, err := pool.Exec(ctx, `
		INSERT INTO users (id, email) VALUES ('`+userID+`', 'a@example.com');
		INSERT INTO lists (id, owner_id, name, is_inbox) VALUES ('`+listID+`', '`+userID+`', 'Inbox', true);
		INSERT INTO list_members (list_id, user_id, role) VALUES ('`+listID+`', '`+userID+`', 'owner');
		INSERT INTO repeats (id, list_id, mode, unit, every, start_date, title, created_by)
			VALUES ('`+repeatID+`', '`+listID+`', 'after_done', 'day', 1, '2026-12-22', 'Vitamins', '`+userID+`')`)
	if err != nil {
		t.Fatalf("seed: %v", err)
	}
	insert := func(repeatID, repeatDate *string) error {
		_, err := pool.Exec(ctx, `INSERT INTO tasks (list_id, title, created_by, repeat_id, repeat_date)
			VALUES ($1, 'Vitamins', $2, $3, $4::date)`, listID, userID, repeatID, repeatDate)
		return err
	}
	id, date := repeatID, "2026-12-22"
	if err := insert(&id, &date); err != nil {
		t.Fatalf("first task: %v", err)
	}
	err = insert(&id, &date)
	var pgErr *pgconn.PgError
	if !errors.As(err, &pgErr) || pgErr.Code != "23505" {
		t.Errorf("second task of the same repeat date: got %v, want a unique violation", err)
	}
	for i := range 2 {
		if err := insert(nil, nil); err != nil {
			t.Errorf("task %d with no repeat: %v", i+1, err)
		}
	}
}
