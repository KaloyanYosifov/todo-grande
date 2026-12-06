package httpserver

import (
	"crypto/ed25519"
	"crypto/rand"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"slices"
	"testing"
	"time"

	"github.com/KaloyanYosifov/go-shares/auth"
	"github.com/golang-jwt/jwt/v5"

	"github.com/KaloyanYosifov/todo-grande/api/internal/config"
)

const testIssuer = "https://todo.example.com"

func newTestHandler(t *testing.T) http.Handler {
	t.Helper()
	_, key, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	cfg := &config.Config{
		ListenAddr:    ":0",
		JWTPrivateKey: key,
		JWTIssuer:     testIssuer,
	}
	return New(cfg, slog.New(slog.NewTextHandler(io.Discard, nil)), nil, nil).Handler
}

func TestHealthz(t *testing.T) {
	rec := httptest.NewRecorder()
	newTestHandler(t).ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/healthz", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", rec.Code)
	}
}

func TestJWKS(t *testing.T) {
	rec := httptest.NewRecorder()
	newTestHandler(t).ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/api/.well-known/jwks.json", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", rec.Code)
	}
	var set struct {
		Keys []map[string]string `json:"keys"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &set); err != nil {
		t.Fatalf("decode JWKS: %v", err)
	}
	if len(set.Keys) != 1 {
		t.Fatalf("JWKS has %d keys, want 1", len(set.Keys))
	}
}

func TestAccessTokenAudiences(t *testing.T) {
	_, key, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	tokens := auth.NewTokens(key, testIssuer, AuthConfig(testIssuer).Audiences)
	raw, err := tokens.IssueAccessToken("user-1", time.Now())
	if err != nil {
		t.Fatal(err)
	}
	var claims jwt.RegisteredClaims
	if _, _, err := jwt.NewParser().ParseUnverified(raw, &claims); err != nil {
		t.Fatalf("parse token: %v", err)
	}
	aud := []string(claims.Audience)
	slices.Sort(aud)
	if !slices.Equal(aud, []string{"tg-api", "tg-powersync"}) {
		t.Errorf("audiences = %v, want [tg-api tg-powersync]", aud)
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
