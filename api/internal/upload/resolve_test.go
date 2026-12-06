package upload_test

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/KaloyanYosifov/go-shares/auth"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/KaloyanYosifov/todo-grande/api/internal/httpserver"
	"github.com/KaloyanYosifov/todo-grande/api/internal/upload"
)

const userC = "2c3d4e5f-6a7b-4c8d-9e0f-1a2b3c4d5e6f"

// resolveMux returns the conflict route and a function that calls it.
func resolveMux(t *testing.T, pool *pgxpool.Pool) func(userID, conflictID, body string) int {
	t.Helper()
	_, key, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	cfg := httpserver.AuthConfig("http://app.test")
	tokens := auth.NewTokens(key, cfg.Issuer, cfg.Audiences)
	authHandlers := auth.NewHandlers(auth.Deps{
		Pool:     pool,
		Tokens:   tokens,
		ClientIP: func(*http.Request) netip.Addr { return netip.MustParseAddr("127.0.0.1") },
		Config:   cfg,
	})
	mux := http.NewServeMux()
	upload.RegisterConflictRoutes(mux, authHandlers.RequireUser, pool, slog.New(slog.NewTextHandler(io.Discard, nil)))
	return func(userID, conflictID, body string) int {
		tok, err := tokens.IssueAccessToken(userID, time.Now())
		if err != nil {
			t.Fatal(err)
		}
		req := httptest.NewRequest(http.MethodPost, "/api/notes/"+noteID+"/conflicts/"+conflictID+"/resolve", strings.NewReader(body))
		req.Header.Set("Authorization", "Bearer "+tok)
		req.Header.Set("Content-Type", "application/json")
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, req)
		return rec.Code
	}
}

// addConflict stores a conflict copy of the note in S and returns its id.
func addConflict(t *testing.T, pool *pgxpool.Pool, body string) string {
	t.Helper()
	var id string
	err := pool.QueryRow(context.Background(),
		`INSERT INTO note_conflicts (note_id, list_id, body_md, author_id) VALUES ($1, $2, $3, $4) RETURNING id`,
		noteID, shared, body, userB).Scan(&id)
	if err != nil {
		t.Fatal(err)
	}
	return id
}

func TestResolveConflict(t *testing.T) {
	t.Run("theirs", func(t *testing.T) {
		pool := setup(t)
		putNote(t, pool, 2, "version two")
		call := resolveMux(t, pool)
		cid := addConflict(t, pool, "my edit #trip")
		if code := call(userB, cid, `{"keep":"theirs"}`); code != http.StatusNoContent {
			t.Fatalf("status = %d, want 204", code)
		}
		if version, body := noteState(t, pool); version != 2 || body != "version two" {
			t.Errorf("note = (%d, %q), want (2, version two)", version, body)
		}
		if n := count(t, pool, `SELECT count(*) FROM note_conflicts`); n != 0 {
			t.Errorf("conflicts = %d, want 0", n)
		}
	})

	t.Run("mine", func(t *testing.T) {
		pool := setup(t)
		putNote(t, pool, 2, "version two")
		call := resolveMux(t, pool)
		cid := addConflict(t, pool, "my edit #trip [[Gift list]]")
		if code := call(userA, cid, `{"keep":"mine"}`); code != http.StatusNoContent {
			t.Fatalf("status = %d, want 204", code)
		}
		if version, body := noteState(t, pool); version != 3 || body != "my edit #trip [[Gift list]]" {
			t.Errorf("note = (%d, %q), want (3, my edit)", version, body)
		}
		if tags := strs(t, pool, `SELECT tag FROM note_tags WHERE note_id = $1`, noteID); !slices.Equal(tags, []string{"trip"}) {
			t.Errorf("tags = %v, want [trip]", tags)
		}
		if links := strs(t, pool, `SELECT to_title FROM note_links WHERE note_id = $1`, noteID); !slices.Equal(links, []string{"Gift list"}) {
			t.Errorf("links = %v, want [Gift list]", links)
		}
		if n := count(t, pool, `SELECT count(*) FROM note_conflicts`); n != 0 {
			t.Errorf("conflicts = %d, want 0", n)
		}
	})

	t.Run("non-member", func(t *testing.T) {
		pool := setup(t)
		if _, err := pool.Exec(context.Background(),
			`INSERT INTO users (id, email, password_hash, role) VALUES ($1, 'c@example.com', 'x', 'user')`, userC); err != nil {
			t.Fatal(err)
		}
		putNote(t, pool, 2, "version two")
		call := resolveMux(t, pool)
		cid := addConflict(t, pool, "my edit")
		if code := call(userC, cid, `{"keep":"mine"}`); code != http.StatusForbidden {
			t.Errorf("status = %d, want 403", code)
		}
		if n := count(t, pool, `SELECT count(*) FROM note_conflicts`); n != 1 {
			t.Errorf("conflicts = %d, want 1", n)
		}
	})

	t.Run("note moved to a list of another user", func(t *testing.T) {
		pool := setup(t)
		putNote(t, pool, 2, "version two")
		call := resolveMux(t, pool)
		cid := addConflict(t, pool, "my edit")
		// The conflict copy still names S, but the note is now in Inbox A.
		if _, err := pool.Exec(context.Background(), `UPDATE notes SET list_id = $2 WHERE id = $1`, noteID, inboxA); err != nil {
			t.Fatal(err)
		}
		if code := call(userB, cid, `{"keep":"mine"}`); code != http.StatusForbidden {
			t.Errorf("status = %d, want 403", code)
		}
		if version, body := noteState(t, pool); version != 2 || body != "version two" {
			t.Errorf("note = (%d, %q), want (2, version two)", version, body)
		}
	})

	t.Run("bad keep", func(t *testing.T) {
		pool := setup(t)
		putNote(t, pool, 2, "version two")
		call := resolveMux(t, pool)
		cid := addConflict(t, pool, "my edit")
		if code := call(userA, cid, `{"keep":"both"}`); code != http.StatusBadRequest {
			t.Errorf("status = %d, want 400", code)
		}
	})
}
