package google_test

import (
	"bytes"
	"context"
	"errors"
	"net/http"
	"testing"

	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/KaloyanYosifov/todo-grande/api/internal/google"
	"github.com/KaloyanYosifov/todo-grande/api/internal/testutil"
)

// setupDB makes users A and B with a google_status row each.
func setupDB(t *testing.T) *pgxpool.Pool {
	t.Helper()
	pool := testutil.StartPostgres(t)
	_, err := pool.Exec(context.Background(), `
		INSERT INTO users (id, email, password_hash, role) VALUES
			('`+userA+`', 'a@example.com', 'x', 'user'),
			('`+userB+`', 'b@example.com', 'x', 'user');
		INSERT INTO google_status (user_id) VALUES ('`+userA+`'), ('`+userB+`')`)
	if err != nil {
		t.Fatalf("seed: %v", err)
	}
	return pool
}

func TestSaveAndLoadSealed(t *testing.T) {
	pool := setupDB(t)
	_, srv := startFake(t)
	store := &google.TokenStore{Pool: pool, Key: testKey, OAuth: oauthConfig(srv)}
	ctx := context.Background()
	const token = "refresh-plain-value"
	if err := store.Save(ctx, pool, userA, token, "scope-a scope-b"); err != nil {
		t.Fatal(err)
	}
	var sealed []byte
	if err := pool.QueryRow(ctx, `SELECT refresh_token_sealed FROM google_accounts WHERE user_id = $1`, userA).Scan(&sealed); err != nil {
		t.Fatal(err)
	}
	if len(sealed) == 0 || bytes.Contains(sealed, []byte(token)) {
		t.Fatalf("sealed token holds the plain token")
	}
	got, err := store.Load(ctx, userA)
	if err != nil || got != token {
		t.Fatalf("Load = %q, %v", got, err)
	}
	if _, err := store.Load(ctx, userB); !errors.Is(err, google.ErrNotConnected) {
		t.Errorf("Load(B) error = %v, want ErrNotConnected", err)
	}
}

func TestRevokedMarksStatus(t *testing.T) {
	pool := setupDB(t)
	_, srv := startFake(t)
	store := &google.TokenStore{Pool: pool, Key: testKey, OAuth: oauthConfig(srv)}
	ctx := context.Background()

	tok := signIn(t, srv)
	if err := store.Save(ctx, pool, userA, tok.RefreshToken, ""); err != nil {
		t.Fatal(err)
	}
	ts, err := store.TokenSource(ctx, userA)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := ts.Token(); err != nil {
		t.Fatalf("first token: %v", err)
	}

	resp, err := http.Post(srv.URL+"/_fake/revoke/"+tok.RefreshToken, "", nil)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()

	ts, err = store.TokenSource(ctx, userA)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := ts.Token(); !errors.Is(err, google.ErrRevoked) {
		t.Fatalf("token error = %v, want ErrRevoked", err)
	}
	var account, status string
	err = pool.QueryRow(ctx,
		`SELECT a.status, s.status FROM google_accounts a JOIN google_status s USING (user_id) WHERE user_id = $1`, userA).
		Scan(&account, &status)
	if err != nil {
		t.Fatal(err)
	}
	if account != "revoked" || status != "revoked" {
		t.Errorf("status = (%s, %s), want revoked", account, status)
	}

	// The client turns the token error into ErrRevoked too.
	c := google.NewClient(ctx, srv.URL, ts)
	if _, err := c.ListCalendars(ctx); !errors.Is(err, google.ErrRevoked) {
		t.Errorf("client error = %v, want ErrRevoked", err)
	}
}
