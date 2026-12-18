package accounts_test

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"github.com/KaloyanYosifov/auth/authverify"
	"github.com/KaloyanYosifov/auth/authverify/authverifytest"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/KaloyanYosifov/todo-grande/api/internal/accounts"
	"github.com/KaloyanYosifov/todo-grande/api/internal/testutil"
)

const userID = "6f1c2a3b-4d5e-4f60-8a71-92b3c4d5e6f7"

// seedTables maps each table of the seed to its user column.
var seedTables = []struct{ table, column string }{
	{"users", "id"},
	{"lists", "owner_id"},
	{"list_members", "user_id"},
	{"user_settings", "user_id"},
	{"profiles", "user_id"},
	{"google_status", "user_id"},
}

func assertOneRowEach(t *testing.T, pool *pgxpool.Pool) {
	t.Helper()
	for _, s := range seedTables {
		var n int
		err := pool.QueryRow(context.Background(),
			`SELECT count(*) FROM `+s.table+` WHERE `+s.column+` = $1`, userID).Scan(&n)
		if err != nil {
			t.Fatalf("count %s: %v", s.table, err)
		}
		if n != 1 {
			t.Errorf("%s rows = %d, want 1", s.table, n)
		}
	}
}

func TestProvisionCreatesUserAndSeed(t *testing.T) {
	pool := testutil.StartPostgres(t)
	ctx := context.Background()
	if err := accounts.Provision(ctx, pool, userID, "ana@example.com"); err != nil {
		t.Fatalf("Provision: %v", err)
	}

	var email string
	if err := pool.QueryRow(ctx, `SELECT email FROM users WHERE id = $1`, userID).Scan(&email); err != nil {
		t.Fatalf("read user: %v", err)
	}
	if email != "ana@example.com" {
		t.Errorf("email = %q, want ana@example.com", email)
	}

	var listID, name string
	var isInbox bool
	err := pool.QueryRow(ctx,
		`SELECT id::text, name, is_inbox FROM lists WHERE owner_id = $1`, userID).Scan(&listID, &name, &isInbox)
	if err != nil {
		t.Fatalf("read inbox: %v", err)
	}
	if name != "Inbox" || !isInbox {
		t.Errorf("list = (%q, inbox %v), want (Inbox, true)", name, isInbox)
	}

	var role string
	err = pool.QueryRow(ctx,
		`SELECT role FROM list_members WHERE list_id = $1 AND user_id = $2`, listID, userID).Scan(&role)
	if err != nil {
		t.Fatalf("read list_members: %v", err)
	}
	if role != "owner" {
		t.Errorf("role = %q, want owner", role)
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

	var displayName string
	if err := pool.QueryRow(ctx,
		`SELECT display_name FROM profiles WHERE user_id = $1`, userID).Scan(&displayName); err != nil {
		t.Fatalf("read profile: %v", err)
	}
	if displayName != "ana" {
		t.Errorf("display_name = %q, want ana", displayName)
	}

	var status string
	if err := pool.QueryRow(ctx, `SELECT status FROM google_status WHERE user_id = $1`, userID).Scan(&status); err != nil {
		t.Fatalf("read google_status: %v", err)
	}
	if status != "not_connected" {
		t.Errorf("google_status = %q, want not_connected", status)
	}

	assertOneRowEach(t, pool)
}

func TestProvisionTwiceIsANoOp(t *testing.T) {
	pool := testutil.StartPostgres(t)
	ctx := context.Background()
	for i := range 2 {
		if err := accounts.Provision(ctx, pool, userID, "ana@example.com"); err != nil {
			t.Fatalf("Provision %d: %v", i, err)
		}
	}
	assertOneRowEach(t, pool)
}

func TestProvisionInParallel(t *testing.T) {
	pool := testutil.StartPostgres(t)
	ctx := context.Background()
	errs := make(chan error, 10)
	var wg sync.WaitGroup
	for range 10 {
		wg.Go(func() {
			errs <- accounts.Provision(ctx, pool, userID, "ana@example.com")
		})
	}
	wg.Wait()
	close(errs)
	for err := range errs {
		if err != nil {
			t.Errorf("Provision: %v", err)
		}
	}
	assertOneRowEach(t, pool)
}

// chain returns the handler chain of the api and a counter of the inner calls.
func chain(t *testing.T, pool *pgxpool.Pool, issuer *authverifytest.Issuer) (http.Handler, *int) {
	t.Helper()
	verifier, err := authverify.New(issuer.Config("tg-api"))
	if err != nil {
		t.Fatalf("authverify.New: %v", err)
	}
	calls := new(int)
	inner := http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		*calls++
		w.WriteHeader(http.StatusOK)
	})
	return verifier.RequireUser(accounts.Middleware(pool)(inner)), calls
}

func send(h http.Handler, token string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(http.MethodGet, "/api/me", nil)
	req.Header.Set("Authorization", "Bearer "+token)
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func TestMiddlewareProvisionsOnce(t *testing.T) {
	pool := testutil.StartPostgres(t)
	issuer := authverifytest.NewIssuer(t)
	h, calls := chain(t, pool, issuer)
	token := issuer.Token(t, userID, "ana@example.com", "tg-api")

	rec := send(h, token)
	if rec.Code != http.StatusOK || *calls != 1 {
		t.Fatalf("first request: status %d, inner calls %d, want 200 and 1", rec.Code, *calls)
	}
	var n int
	if err := pool.QueryRow(context.Background(),
		`SELECT count(*) FROM users WHERE id = $1`, userID).Scan(&n); err != nil {
		t.Fatalf("read user: %v", err)
	}
	if n != 1 {
		t.Fatalf("users rows = %d, want 1", n)
	}

	pool.Close()
	rec = send(h, token)
	if rec.Code != http.StatusOK || *calls != 2 {
		t.Fatalf("second request: status %d, inner calls %d, want 200 and 2", rec.Code, *calls)
	}
}

func TestMiddlewareDatabaseError(t *testing.T) {
	pool := testutil.StartPostgres(t)
	issuer := authverifytest.NewIssuer(t)
	h, calls := chain(t, pool, issuer)
	pool.Close()

	rec := send(h, issuer.Token(t, userID, "ana@example.com", "tg-api"))
	if rec.Code != http.StatusServiceUnavailable {
		t.Errorf("status = %d, want 503", rec.Code)
	}
	if got := strings.TrimSpace(rec.Body.String()); got != `{"error":"unavailable"}` {
		t.Errorf("body = %s, want {\"error\":\"unavailable\"}", got)
	}
	if *calls != 0 {
		t.Errorf("inner calls = %d, want 0", *calls)
	}
}
