package db_test

import (
	"context"
	"slices"
	"testing"

	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/KaloyanYosifov/todo-grande/api/internal/testutil"
)

var syncedTables = []string{
	"calendar_events", "calendars", "google_status", "list_members", "lists", "note_conflicts",
	"note_links", "note_tags", "notes", "profiles", "task_events", "tasks", "user_settings",
}

var serverTables = []string{
	"google_accounts", "calendar_cursors", "calendar_outbox", "google_oauth_states", "list_invites",
	"users", "invites", "recovery_codes", "refresh_tokens", "deleted_records",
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
		`INSERT INTO users (id, email, password_hash, role) VALUES ($1, 'a@example.com', 'x', 'user')`, userID)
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
