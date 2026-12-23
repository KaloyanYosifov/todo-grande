package httpserver

import (
	"context"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"

	"github.com/KaloyanYosifov/auth/authverify/authverifytest"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/KaloyanYosifov/todo-grande/api/internal/config"
	"github.com/KaloyanYosifov/todo-grande/api/internal/schema"
	"github.com/KaloyanYosifov/todo-grande/api/internal/testutil"
)

const testUserID = "6f1c2a3b-4d5e-4f60-8a71-92b3c4d5e6f7"

// newTestHandler returns the api handler that trusts the tokens of issuer.
// The pool can be nil for tests that do not reach the database.
func newTestHandler(t *testing.T, issuer *authverifytest.Issuer, pool *pgxpool.Pool) http.Handler {
	t.Helper()
	ac := issuer.Config("tg-api")
	cfg := &config.Config{
		ListenAddr:  ":0",
		AuthIssuer:  ac.Issuer,
		AuthJWKSURL: ac.JWKSURL,
	}
	srv, err := New(cfg, slog.New(slog.NewTextHandler(io.Discard, nil)), pool, nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	return srv.Handler
}

func authorized(method, path, body, token string) *http.Request {
	req := httptest.NewRequest(method, path, strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer "+token)
	return req
}

func count(t *testing.T, pool *pgxpool.Pool, query string, args ...any) int {
	t.Helper()
	var n int
	if err := pool.QueryRow(context.Background(), query, args...).Scan(&n); err != nil {
		t.Fatalf("count: %v", err)
	}
	return n
}

func TestHealthz(t *testing.T) {
	rec := httptest.NewRecorder()
	newTestHandler(t, authverifytest.NewIssuer(t), nil).ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/healthz", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", rec.Code)
	}
}

func TestJWKSRouteIsGone(t *testing.T) {
	h := newTestHandler(t, authverifytest.NewIssuer(t), nil)
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/api/.well-known/jwks.json", nil))
	if rec.Code != http.StatusNotFound {
		t.Errorf("status = %d, want 404", rec.Code)
	}
}

func TestRequestWithCentralTokenProvisions(t *testing.T) {
	issuer := authverifytest.NewIssuer(t)
	pool := testutil.StartPostgres(t)
	h := newTestHandler(t, issuer, pool)

	tok := issuer.Token(t, testUserID, "bo@example.com", "tg-api", "tg-powersync")
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, authorized(http.MethodPost, "/api/lists/join", `{"code":"nope"}`, tok))
	if rec.Code != http.StatusNotFound {
		t.Fatalf("status = %d, want 404 (body %s)", rec.Code, rec.Body.String())
	}
	var body struct {
		Error string `json:"error"`
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &body)
	if body.Error != "invite_invalid" {
		t.Errorf("error = %q, want invite_invalid", body.Error)
	}
	if n := count(t, pool, `SELECT count(*) FROM users WHERE id = $1`, testUserID); n != 1 {
		t.Errorf("users rows = %d, want 1", n)
	}
	if n := count(t, pool, `SELECT count(*) FROM lists WHERE owner_id = $1 AND is_inbox`, testUserID); n != 1 {
		t.Errorf("inbox rows = %d, want 1", n)
	}
}

func TestWrongAudienceIsRefused(t *testing.T) {
	issuer := authverifytest.NewIssuer(t)
	pool := testutil.StartPostgres(t)
	h := newTestHandler(t, issuer, pool)

	tok := issuer.Token(t, testUserID, "bo@example.com", "mt-api")
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, authorized(http.MethodPost, "/api/lists/join", `{"code":"nope"}`, tok))
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("status = %d, want 401", rec.Code)
	}
	if n := count(t, pool, `SELECT count(*) FROM users WHERE id = $1`, testUserID); n != 0 {
		t.Errorf("users rows = %d, want 0", n)
	}
}

func TestSyncUploadUsesCentralUser(t *testing.T) {
	issuer := authverifytest.NewIssuer(t)
	pool := testutil.StartPostgres(t)
	h := newTestHandler(t, issuer, pool)

	const listID = "8c9d0e1f-2a3b-4c4d-9e5f-6a7b8c9d0e1f"
	upload := `{"schema_version":` + strconv.Itoa(schema.SchemaVersion) + `,"ops":[{"op":"PUT","table":"lists","id":"` + listID +
		`","data":{"owner_id":"` + testUserID + `","name":"Trip","is_inbox":false}}]}`
	tok := issuer.Token(t, testUserID, "bo@example.com", "tg-api", "tg-powersync")
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, authorized(http.MethodPost, uploadPath, upload, tok))
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200 (body %s)", rec.Code, rec.Body.String())
	}
	if n := count(t, pool, `SELECT count(*) FROM lists WHERE id = $1 AND owner_id = $2`, listID, testUserID); n != 1 {
		t.Errorf("list rows of the user = %d, want 1 (body %s)", n, rec.Body.String())
	}
}

func TestLimitBody(t *testing.T) {
	next := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(http.StatusNoContent) })
	cases := []struct {
		path string
		size int64
		want int
	}{
		{"/api/lists", maxBodyBytes + 1, http.StatusRequestEntityTooLarge},
		{"/api/lists", maxBodyBytes, http.StatusNoContent},
		{uploadPath, 4 << 20, http.StatusNoContent},
		{uploadPath, maxUploadBodyBytes + 1, http.StatusRequestEntityTooLarge},
	}
	for _, c := range cases {
		req := httptest.NewRequest(http.MethodPost, c.path, http.NoBody)
		req.ContentLength = c.size
		rec := httptest.NewRecorder()
		limitBody(next).ServeHTTP(rec, req)
		if rec.Code != c.want {
			t.Errorf("%s with %d bytes: status = %d, want %d", c.path, c.size, rec.Code, c.want)
		}
	}
}

func TestMeProvisions(t *testing.T) {
	issuer := authverifytest.NewIssuer(t)
	pool := testutil.StartPostgres(t)
	h := newTestHandler(t, issuer, pool)

	tok := issuer.Token(t, testUserID, "bo@example.com", "tg-api", "tg-powersync")
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, authorized(http.MethodPost, "/api/me", "", tok))
	if rec.Code != http.StatusNoContent {
		t.Fatalf("status = %d, want 204 (body %s)", rec.Code, rec.Body.String())
	}
	if n := count(t, pool, `SELECT count(*) FROM lists WHERE owner_id = $1 AND is_inbox`, testUserID); n != 1 {
		t.Errorf("inbox rows = %d, want 1", n)
	}
}

func TestMetricsShowTheRepeatCounters(t *testing.T) {
	rec := httptest.NewRecorder()
	MetricsHandler().ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/metrics", nil))
	for _, name := range []string{"todo_repeat_runs_total", "todo_repeat_failures_total"} {
		found := false
		for line := range strings.Lines(rec.Body.String()) {
			if strings.HasPrefix(line, name+" ") {
				found = true
			}
		}
		if !found {
			t.Errorf("no line starts with %s in:\n%s", name, rec.Body.String())
		}
	}
}
