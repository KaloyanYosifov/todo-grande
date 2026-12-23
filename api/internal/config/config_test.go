package config

import (
	"encoding/base64"
	"strings"
	"testing"
	"time"
)

func envFunc(env map[string]string) func(string) string {
	return func(key string) string { return env[key] }
}

func key32() string {
	return base64.StdEncoding.EncodeToString(make([]byte, 32))
}

func validEnv(t *testing.T) map[string]string {
	t.Helper()
	return map[string]string{
		"DATABASE_URL":         "postgres://u:p@localhost:5432/todo",
		"PUBLIC_URL":           "https://todo.example.com",
		"AUTH_ISSUER":          "https://auth.example.com",
		"AUTH_JWKS_URL":        "http://auth-server:8080/keys",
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

func TestLoadAuthSettings(t *testing.T) {
	cfg, err := Load(envFunc(validEnv(t)))
	if err != nil {
		t.Fatalf("Load: %v", err)
	}
	if cfg.AuthIssuer != "https://auth.example.com" {
		t.Errorf("AuthIssuer = %q, want https://auth.example.com", cfg.AuthIssuer)
	}
	if cfg.AuthJWKSURL != "http://auth-server:8080/keys" {
		t.Errorf("AuthJWKSURL = %q, want http://auth-server:8080/keys", cfg.AuthJWKSURL)
	}
}

func TestLoadAuthSettingsRequired(t *testing.T) {
	env := validEnv(t)
	delete(env, "AUTH_ISSUER")
	delete(env, "AUTH_JWKS_URL")
	_, err := Load(envFunc(env))
	if err == nil {
		t.Fatal("Load without the auth settings: got no error")
	}
	for _, want := range []string{"AUTH_ISSUER is required", "AUTH_JWKS_URL is required"} {
		if !strings.Contains(err.Error(), want) {
			t.Errorf("error %q does not contain %q", err, want)
		}
	}
}

func TestLoadAuthSettingsMustBeURLs(t *testing.T) {
	for _, name := range []string{"AUTH_ISSUER", "AUTH_JWKS_URL"} {
		t.Run(name, func(t *testing.T) {
			env := validEnv(t)
			env[name] = "auth.example.com"
			_, err := Load(envFunc(env))
			want := name + ": must be an absolute URL with a scheme and a host"
			if err == nil || !strings.Contains(err.Error(), want) {
				t.Fatalf("Load with %s=auth.example.com: got %v, want %q", name, err, want)
			}
		})
	}
}

func TestLoadAppleSettings(t *testing.T) {
	env := validEnv(t)
	cfg, err := Load(envFunc(env))
	if err != nil {
		t.Fatalf("Load: %v", err)
	}
	if cfg.AppleCalDAVURL != "https://caldav.icloud.com" || cfg.ApplePollInterval != 3*time.Minute {
		t.Errorf("defaults = %q, %v", cfg.AppleCalDAVURL, cfg.ApplePollInterval)
	}
	env["APPLE_CALDAV_URL"], env["APPLE_POLL_INTERVAL"] = "http://fakeicloud:5232/", "2s"
	if cfg, err = Load(envFunc(env)); err != nil {
		t.Fatalf("Load: %v", err)
	}
	if cfg.AppleCalDAVURL != "http://fakeicloud:5232" || cfg.ApplePollInterval != 2*time.Second {
		t.Errorf("settings = %q, %v", cfg.AppleCalDAVURL, cfg.ApplePollInterval)
	}
	env["APPLE_CALDAV_URL"] = "http://caldav.icloud.com"
	if _, err = Load(envFunc(env)); err == nil || !strings.Contains(err.Error(), "https") {
		t.Errorf("Load with iCloud over http = %v", err)
	}
	env["APPLE_CALDAV_URL"], env["APPLE_POLL_INTERVAL"] = "fakeicloud", "0s"
	_, err = Load(envFunc(env))
	if err == nil || !strings.Contains(err.Error(), "APPLE_CALDAV_URL") || !strings.Contains(err.Error(), "APPLE_POLL_INTERVAL") {
		t.Errorf("Load with bad Apple settings = %v", err)
	}
}
