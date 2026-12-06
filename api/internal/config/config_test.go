package config

import (
	"crypto/ed25519"
	"crypto/rand"
	"crypto/x509"
	"encoding/base64"
	"encoding/pem"
	"strings"
	"testing"
	"time"
)

func envFunc(env map[string]string) func(string) string {
	return func(key string) string { return env[key] }
}

func testKeyPEM(t *testing.T) string {
	t.Helper()
	_, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	der, err := x509.MarshalPKCS8PrivateKey(priv)
	if err != nil {
		t.Fatal(err)
	}
	return string(pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der}))
}

func key32() string {
	return base64.StdEncoding.EncodeToString(make([]byte, 32))
}

func validEnv(t *testing.T) map[string]string {
	t.Helper()
	return map[string]string{
		"DATABASE_URL":         "postgres://u:p@localhost:5432/todo",
		"PUBLIC_URL":           "https://todo.example.com",
		"JWT_PRIVATE_KEY_PEM":  testKeyPEM(t),
		"JWT_ISSUER":           "https://todo.example.com",
		"TOTP_ENC_KEY":         key32(),
		"SECRETBOX_KEY":        key32(),
		"GOOGLE_CLIENT_ID":     "client-id",
		"GOOGLE_CLIENT_SECRET": "client-secret",
	}
}

func TestLoadRequiresGoogle(t *testing.T) {
	env := validEnv(t)
	delete(env, "GOOGLE_CLIENT_ID")
	_, err := Load(envFunc(env))
	if err == nil || !strings.Contains(err.Error(), "GOOGLE_CLIENT_ID") {
		t.Fatalf("Load without GOOGLE_CLIENT_ID: got %v, want an error that names it", err)
	}
}

func TestLoadDefaults(t *testing.T) {
	cfg, err := Load(envFunc(validEnv(t)))
	if err != nil {
		t.Fatalf("Load: %v", err)
	}
	if cfg.GooglePollInterval != 3*time.Minute {
		t.Errorf("GooglePollInterval = %v, want 3m", cfg.GooglePollInterval)
	}
	if cfg.GoogleAuthURL != "https://accounts.google.com/o/oauth2/v2/auth" {
		t.Errorf("GoogleAuthURL = %q", cfg.GoogleAuthURL)
	}
	if cfg.GoogleTokenURL != "https://oauth2.googleapis.com/token" {
		t.Errorf("GoogleTokenURL = %q", cfg.GoogleTokenURL)
	}
	if cfg.GoogleAPIBase != "https://www.googleapis.com" {
		t.Errorf("GoogleAPIBase = %q", cfg.GoogleAPIBase)
	}
	if cfg.ListenAddr != ":8080" {
		t.Errorf("ListenAddr = %q, want :8080", cfg.ListenAddr)
	}
}
