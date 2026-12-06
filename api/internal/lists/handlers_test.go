package lists_test

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"strings"
	"testing"
	"time"

	"github.com/KaloyanYosifov/go-shares/auth"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/KaloyanYosifov/todo-grande/api/internal/lists"
	"github.com/KaloyanYosifov/todo-grande/api/internal/testutil"
)

const (
	ownerID  = "6f1c2a3b-4d5e-4f60-8a71-92b3c4d5e6f7"
	memberID = "1b2c3d4e-5f6a-4b7c-8d9e-0f1a2b3c4d5e"
	otherID  = "2c3d4e5f-6a7b-4c8d-9e0f-1a2b3c4d5e6f"

	inboxID  = "0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"
	sharedID = "3d4e5f6a-7b8c-4d9e-8f0a-1b2c3d4e5f6a"

	issuer = "https://todo.example.com"
)

type env struct {
	t      *testing.T
	pool   *pgxpool.Pool
	tokens *auth.Tokens
	mux    *http.ServeMux
	now    time.Time
}

// setup makes three users. The owner has an Inbox and the shared list "Us",
// where memberID is a member. otherID is in no list.
func setup(t *testing.T) *env {
	t.Helper()
	pool := testutil.StartPostgres(t)
	ctx := context.Background()
	_, err := pool.Exec(ctx, `
		INSERT INTO users (id, email, password_hash, role) VALUES
			('`+ownerID+`', 'owner@example.com', 'x', 'user'),
			('`+memberID+`', 'member@example.com', 'x', 'user'),
			('`+otherID+`', 'other@example.com', 'x', 'user');
		INSERT INTO lists (id, owner_id, name, is_inbox) VALUES
			('`+inboxID+`', '`+ownerID+`', 'Inbox', true),
			('`+sharedID+`', '`+ownerID+`', 'Us', false);
		INSERT INTO list_members (list_id, user_id, role) VALUES
			('`+inboxID+`', '`+ownerID+`', 'owner'),
			('`+sharedID+`', '`+ownerID+`', 'owner'),
			('`+sharedID+`', '`+memberID+`', 'member')`)
	if err != nil {
		t.Fatalf("seed: %v", err)
	}

	_, key, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	cfg := auth.Config{
		Issuer:            issuer,
		Audiences:         auth.Audiences{API: "tg-api", Sync: "tg-powersync", MFA: "tg-mfa"},
		TOTPIssuer:        "Todo Grande",
		RefreshCookieName: "tg_refresh",
		CSRFValue:         "todo-grande",
	}
	e := &env{t: t, pool: pool, tokens: auth.NewTokens(key, issuer, cfg.Audiences), mux: http.NewServeMux(), now: time.Now()}
	authHandlers := auth.NewHandlers(auth.Deps{
		Pool:     pool,
		Tokens:   e.tokens,
		ClientIP: func(*http.Request) netip.Addr { return netip.MustParseAddr("127.0.0.1") },
		Config:   cfg,
		Now:      func() time.Time { return e.now },
	})
	h := lists.NewHandlers(pool, slog.New(slog.NewTextHandler(io.Discard, nil)),
		func(*http.Request) netip.Addr { return netip.MustParseAddr("127.0.0.1") })
	h.Now = func() time.Time { return e.now }
	h.Register(e.mux, authHandlers.RequireUser)
	return e
}

func (e *env) do(userID, method, path string, body any) *httptest.ResponseRecorder {
	e.t.Helper()
	var r io.Reader
	if body != nil {
		raw, err := json.Marshal(body)
		if err != nil {
			e.t.Fatal(err)
		}
		r = bytes.NewReader(raw)
	}
	req := httptest.NewRequest(method, path, r)
	tok, err := e.tokens.IssueAccessToken(userID, e.now)
	if err != nil {
		e.t.Fatal(err)
	}
	req.Header.Set("Authorization", "Bearer "+tok)
	rec := httptest.NewRecorder()
	e.mux.ServeHTTP(rec, req)
	return rec
}

func expect(t *testing.T, rec *httptest.ResponseRecorder, status int, code string) {
	t.Helper()
	if rec.Code != status {
		t.Fatalf("status = %d, want %d (body %s)", rec.Code, status, rec.Body.String())
	}
	if code == "" {
		return
	}
	var body struct {
		Error string `json:"error"`
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &body)
	if body.Error != code {
		t.Errorf("error = %q, want %q", body.Error, code)
	}
}

func (e *env) invite(userID, listID string) string {
	e.t.Helper()
	rec := e.do(userID, http.MethodPost, "/api/lists/"+listID+"/invites", nil)
	expect(e.t, rec, http.StatusOK, "")
	var body struct {
		Code      string    `json:"code"`
		ExpiresAt time.Time `json:"expires_at"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil || body.Code == "" {
		e.t.Fatalf("invite body %s: %v", rec.Body.String(), err)
	}
	return body.Code
}

func (e *env) role(listID, userID string) string {
	e.t.Helper()
	var role string
	err := e.pool.QueryRow(context.Background(),
		`SELECT COALESCE((SELECT role FROM list_members WHERE list_id = $1 AND user_id = $2), '')`, listID, userID).
		Scan(&role)
	if err != nil {
		e.t.Fatalf("read role: %v", err)
	}
	return role
}

// addAssignedTask adds a dated task in the shared list that is assigned to userID.
func (e *env) addAssignedTask(userID string) string {
	e.t.Helper()
	var id string
	err := e.pool.QueryRow(context.Background(),
		`INSERT INTO tasks (list_id, title, date, assignee_id, created_by)
		 VALUES ($1, 'Buy tickets', '2026-12-16', $2, $3) RETURNING id`, sharedID, userID, ownerID).Scan(&id)
	if err != nil {
		e.t.Fatalf("insert task: %v", err)
	}
	return id
}

// checkUnassigned checks that the task has no assignee and one outbox row.
func (e *env) checkUnassigned(taskID string) {
	e.t.Helper()
	var assigned bool
	var outbox int
	err := e.pool.QueryRow(context.Background(),
		`SELECT assignee_id IS NOT NULL, (SELECT count(*) FROM calendar_outbox WHERE task_id = $1)
		 FROM tasks WHERE id = $1`, taskID).Scan(&assigned, &outbox)
	if err != nil {
		e.t.Fatalf("read task: %v", err)
	}
	if assigned {
		e.t.Error("task is still assigned to the removed user")
	}
	if outbox != 1 {
		e.t.Errorf("calendar_outbox rows = %d, want 1", outbox)
	}
}

func TestCreateInviteOwnerOnly(t *testing.T) {
	e := setup(t)
	expect(t, e.do(memberID, http.MethodPost, "/api/lists/"+sharedID+"/invites", nil), http.StatusForbidden, "forbidden")
}

func TestCreateInviteInboxRefused(t *testing.T) {
	e := setup(t)
	expect(t, e.do(ownerID, http.MethodPost, "/api/lists/"+inboxID+"/invites", nil), http.StatusBadRequest, "inbox_not_shareable")
}

func TestJoin(t *testing.T) {
	e := setup(t)
	code := e.invite(ownerID, sharedID)

	rec := e.do(otherID, http.MethodPost, "/api/lists/join", map[string]string{"code": code})
	expect(t, rec, http.StatusOK, "")
	var body struct {
		ListID string `json:"list_id"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil || body.ListID != sharedID {
		t.Fatalf("join body = %s, want list_id %s", rec.Body.String(), sharedID)
	}
	if got := e.role(sharedID, otherID); got != "member" {
		t.Errorf("role = %q, want member", got)
	}

	expect(t, e.do(memberID, http.MethodPost, "/api/lists/join", map[string]string{"code": code}), http.StatusGone, "invite_used")
}

func TestJoinExpired(t *testing.T) {
	e := setup(t)
	code := e.invite(ownerID, sharedID)
	e.now = e.now.Add(7*24*time.Hour + time.Minute)
	expect(t, e.do(otherID, http.MethodPost, "/api/lists/join", map[string]string{"code": code}), http.StatusGone, "invite_expired")
	if got := e.role(sharedID, otherID); got != "" {
		t.Errorf("role = %q, want no membership", got)
	}
}

func TestLeave(t *testing.T) {
	e := setup(t)
	task := e.addAssignedTask(memberID)
	expect(t, e.do(memberID, http.MethodDelete, "/api/lists/"+sharedID+"/members/"+memberID, nil), http.StatusNoContent, "")
	if got := e.role(sharedID, memberID); got != "" {
		t.Errorf("role = %q, want no membership", got)
	}
	e.checkUnassigned(task)
}

func TestOwnerRemovesMember(t *testing.T) {
	e := setup(t)
	task := e.addAssignedTask(memberID)
	expect(t, e.do(ownerID, http.MethodDelete, "/api/lists/"+sharedID+"/members/"+memberID, nil), http.StatusNoContent, "")
	if got := e.role(sharedID, memberID); got != "" {
		t.Errorf("role = %q, want no membership", got)
	}
	e.checkUnassigned(task)
}

func TestMemberCannotRemoveOther(t *testing.T) {
	e := setup(t)
	expect(t, e.do(memberID, http.MethodDelete, "/api/lists/"+sharedID+"/members/"+ownerID, nil), http.StatusForbidden, "forbidden")
	if got := e.role(sharedID, ownerID); got != "owner" {
		t.Errorf("owner role = %q, want owner", got)
	}
}

func TestOwnerCannotLeave(t *testing.T) {
	e := setup(t)
	expect(t, e.do(ownerID, http.MethodDelete, "/api/lists/"+sharedID+"/members/"+ownerID, nil), http.StatusBadRequest, "owner_cannot_leave")
}

func TestJoinTypedCode(t *testing.T) {
	e := setup(t)
	code := e.invite(ownerID, sharedID)
	typed := " " + strings.ToLower(code[:4]) + "-" + code[4:] + "\n"
	expect(t, e.do(otherID, http.MethodPost, "/api/lists/join", map[string]string{"code": typed}), http.StatusOK, "")
	if got := e.role(sharedID, otherID); got != "member" {
		t.Errorf("role = %q, want member", got)
	}
}

func TestLeaveDeletedList(t *testing.T) {
	e := setup(t)
	if _, err := e.pool.Exec(context.Background(), `UPDATE lists SET deleted_at = now() WHERE id = $1`, sharedID); err != nil {
		t.Fatal(err)
	}
	expect(t, e.do(ownerID, http.MethodDelete, "/api/lists/"+sharedID+"/members/"+memberID, nil), http.StatusNotFound, "")
	expect(t, e.do(memberID, http.MethodDelete, "/api/lists/"+sharedID+"/members/"+memberID, nil), http.StatusNoContent, "")
	if got := e.role(sharedID, memberID); got != "" {
		t.Errorf("role = %q, want no membership", got)
	}
}

func TestJoinAsMemberKeepsCode(t *testing.T) {
	e := setup(t)
	code := e.invite(ownerID, sharedID)
	expect(t, e.do(ownerID, http.MethodPost, "/api/lists/join", map[string]string{"code": code}), http.StatusOK, "")
	expect(t, e.do(otherID, http.MethodPost, "/api/lists/join", map[string]string{"code": code}), http.StatusOK, "")
	if got := e.role(sharedID, otherID); got != "member" {
		t.Errorf("role = %q, want member", got)
	}
}

func TestJoinEnqueuesDatedTasks(t *testing.T) {
	e := setup(t)
	var taskID string
	err := e.pool.QueryRow(context.Background(),
		`INSERT INTO tasks (list_id, title, date, created_by) VALUES ($1, 'Trip', '2026-12-16', $2) RETURNING id`,
		sharedID, ownerID).Scan(&taskID)
	if err != nil {
		t.Fatal(err)
	}
	code := e.invite(ownerID, sharedID)
	expect(t, e.do(otherID, http.MethodPost, "/api/lists/join", map[string]string{"code": code}), http.StatusOK, "")
	var n int
	if err := e.pool.QueryRow(context.Background(), `SELECT count(*) FROM calendar_outbox WHERE task_id = $1`, taskID).Scan(&n); err != nil {
		t.Fatal(err)
	}
	if n != 1 {
		t.Errorf("outbox rows = %d, want 1", n)
	}
}
