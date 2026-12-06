package google_test

import (
	"context"
	"net/http"
	"net/http/httptest"
	"net/url"
	"testing"
	"time"

	"golang.org/x/oauth2"

	"github.com/KaloyanYosifov/todo-grande/api/internal/google"
	"github.com/KaloyanYosifov/todo-grande/api/internal/google/fake"
)

const (
	userA = "6f1c2a3b-4d5e-4f60-8a71-92b3c4d5e6f7"
	userB = "1b2c3d4e-5f6a-4b7c-8d9e-0f1a2b3c4d5e"
)

// testKey is a 32-byte key for the sealed tokens.
var testKey = []byte("0123456789abcdef0123456789abcdef")

// startFake serves a new fake Google server for the test.
func startFake(t *testing.T) (*fake.Server, *httptest.Server) {
	t.Helper()
	f := fake.New(fake.Options{})
	srv := httptest.NewServer(f)
	t.Cleanup(srv.Close)
	return f, srv
}

func oauthConfig(srv *httptest.Server) *oauth2.Config {
	return google.OAuthConfig("client-id", "client-secret",
		srv.URL+"/o/oauth2/v2/auth", srv.URL+"/token", "http://app.test/api/google/callback")
}

// signIn runs the auth code flow against the fake and returns the token.
func signIn(t *testing.T, srv *httptest.Server) *oauth2.Token {
	t.Helper()
	cfg := oauthConfig(srv)
	noRedirect := &http.Client{CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	resp, err := noRedirect.Get(cfg.AuthCodeURL("st"))
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	loc, err := url.Parse(resp.Header.Get("Location"))
	if err != nil {
		t.Fatal(err)
	}
	tok, err := cfg.Exchange(context.Background(), loc.Query().Get("code"))
	if err != nil {
		t.Fatalf("exchange: %v", err)
	}
	return tok
}

// newClient returns a client for a new fake account.
func newClient(t *testing.T) (*google.Client, *httptest.Server) {
	t.Helper()
	_, srv := startFake(t)
	tok := signIn(t, srv)
	c := google.NewClient(context.Background(), srv.URL, oauth2.StaticTokenSource(tok))
	c.Sleep = func(time.Duration) {}
	return c, srv
}
