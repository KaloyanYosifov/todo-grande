package accounts_test

import (
	"context"
	"testing"

	"github.com/KaloyanYosifov/go-shares/users"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/KaloyanYosifov/todo-grande/api/internal/accounts"
	"github.com/KaloyanYosifov/todo-grande/api/internal/testutil"
)

const userID = "6f1c2a3b-4d5e-4f60-8a71-92b3c4d5e6f7"

func confirm(t *testing.T, pool *pgxpool.Pool, inv users.Invite) {
	t.Helper()
	ctx := context.Background()
	tx, err := pool.Begin(ctx)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	defer func() { _ = tx.Rollback(ctx) }()
	if _, err := tx.Exec(ctx,
		`INSERT INTO users (id, email, password_hash, role) VALUES ($1, $2, 'x', 'user')`, userID, inv.Email); err != nil {
		t.Fatalf("insert user: %v", err)
	}
	if err := accounts.OnInviteConfirmed(ctx, tx, userID, inv); err != nil {
		t.Fatalf("OnInviteConfirmed: %v", err)
	}
	if err := tx.Commit(ctx); err != nil {
		t.Fatalf("commit: %v", err)
	}
}

func displayName(t *testing.T, pool *pgxpool.Pool) string {
	t.Helper()
	var name string
	if err := pool.QueryRow(context.Background(),
		`SELECT display_name FROM profiles WHERE user_id = $1`, userID).Scan(&name); err != nil {
		t.Fatalf("read profile: %v", err)
	}
	return name
}

func TestOnInviteConfirmed(t *testing.T) {
	pool := testutil.StartPostgres(t)
	ctx := context.Background()
	confirm(t, pool, users.Invite{Email: "kalo@example.com", Role: "user", Meta: map[string]string{"display_name": "Kalo"}})

	var listID, name string
	var lists int
	err := pool.QueryRow(ctx,
		`SELECT count(*) OVER (), id::text, name FROM lists WHERE owner_id = $1 AND is_inbox`, userID).
		Scan(&lists, &listID, &name)
	if err != nil {
		t.Fatalf("read inbox: %v", err)
	}
	if lists != 1 || name != "Inbox" {
		t.Errorf("inbox lists = %d with name %q, want 1 named Inbox", lists, name)
	}
	var total int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM lists`).Scan(&total); err != nil {
		t.Fatal(err)
	}
	if total != 1 {
		t.Errorf("lists = %d, want 1", total)
	}

	var members int
	var role string
	err = pool.QueryRow(ctx,
		`SELECT count(*) OVER (), role FROM list_members WHERE list_id = $1 AND user_id = $2`, listID, userID).
		Scan(&members, &role)
	if err != nil {
		t.Fatalf("read list_members: %v", err)
	}
	if members != 1 || role != "owner" {
		t.Errorf("list_members = %d with role %q, want 1 owner", members, role)
	}

	var tz string
	var weekStart int
	if err := pool.QueryRow(ctx,
		`SELECT time_zone, week_start FROM user_settings WHERE user_id = $1`, userID).Scan(&tz, &weekStart); err != nil {
		t.Fatalf("read user_settings: %v", err)
	}
	if tz != "UTC" || weekStart != 1 {
		t.Errorf("user_settings = (%q, %d), want (UTC, 1)", tz, weekStart)
	}

	if got := displayName(t, pool); got != "Kalo" {
		t.Errorf("display_name = %q, want Kalo", got)
	}

	var status string
	if err := pool.QueryRow(ctx, `SELECT status FROM google_status WHERE user_id = $1`, userID).Scan(&status); err != nil {
		t.Fatalf("read google_status: %v", err)
	}
	if status != "not_connected" {
		t.Errorf("google_status = %q, want not_connected", status)
	}
}

func TestOnInviteConfirmedNoName(t *testing.T) {
	pool := testutil.StartPostgres(t)
	confirm(t, pool, users.Invite{Email: "partner@example.com", Role: "user", Meta: map[string]string{}})
	if got := displayName(t, pool); got != "partner" {
		t.Errorf("display_name = %q, want partner", got)
	}
}
