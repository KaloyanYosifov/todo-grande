// Package config reads the api settings from the environment.
package config

import (
	"encoding/base64"
	"errors"
	"fmt"
	"net/netip"
	"net/url"
	"strings"
	"time"
)

// The real Google endpoints. The e2e stack points the settings at fakegoogle.
const (
	DefaultGoogleAuthURL  = "https://accounts.google.com/o/oauth2/v2/auth"
	DefaultGoogleTokenURL = "https://oauth2.googleapis.com/token" // #nosec G101 -- a public endpoint, not a credential
	DefaultGoogleAPIBase  = "https://www.googleapis.com"
)

// DefaultAppleCalDAVURL is the iCloud calendar server. The e2e stack points
// the setting at Radicale.
const DefaultAppleCalDAVURL = "https://caldav.icloud.com"

type Config struct {
	DatabaseURL       string
	ListenAddr        string
	PublicURL         string
	TrustedProxyCIDRs []netip.Prefix
	CORSOrigins       []string

	// AuthIssuer is the issuer of the central auth service, with no trailing slash.
	AuthIssuer string
	// AuthJWKSURL is where the api reads the public keys of the auth service.
	AuthJWKSURL string

	// SecretboxKey seals the Google refresh tokens and the Apple passwords.
	SecretboxKey []byte

	GoogleClientID     string
	GoogleClientSecret string
	GoogleAuthURL      string
	GoogleTokenURL     string
	GoogleAPIBase      string
	// GooglePollInterval is how often the poller reads the Google calendars.
	GooglePollInterval time.Duration

	AppleCalDAVURL string
	// ApplePollInterval is how often the poller reads the Apple calendars.
	ApplePollInterval time.Duration
}

// Load reads the configuration through getenv (os.Getenv in production).
// The returned error names every missing or invalid variable.
func Load(getenv func(string) string) (*Config, error) {
	var errs []error
	required := func(name string) string {
		v := strings.TrimSpace(getenv(name))
		if v == "" {
			errs = append(errs, fmt.Errorf("%s is required", name))
		}
		return v
	}

	cfg := &Config{
		DatabaseURL: required("DATABASE_URL"),
		ListenAddr:  strings.TrimSpace(getenv("LISTEN_ADDR")),
		PublicURL:   required("PUBLIC_URL"),
		CORSOrigins: splitList(getenv("CORS_ORIGINS")),

		GoogleClientID:     required("GOOGLE_CLIENT_ID"),
		GoogleClientSecret: required("GOOGLE_CLIENT_SECRET"),
		GoogleAuthURL:      DefaultGoogleAuthURL,
		GoogleTokenURL:     DefaultGoogleTokenURL,
		GoogleAPIBase:      DefaultGoogleAPIBase,
		GooglePollInterval: 3 * time.Minute,

		AppleCalDAVURL:    DefaultAppleCalDAVURL,
		ApplePollInterval: 3 * time.Minute,
	}
	if cfg.ListenAddr == "" {
		cfg.ListenAddr = ":8080"
	}

	if v := required("SECRETBOX_KEY"); v != "" {
		key, err := base64.StdEncoding.DecodeString(v)
		switch {
		case err != nil:
			errs = append(errs, fmt.Errorf("SECRETBOX_KEY: not valid base64: %w", err))
		case len(key) != 32:
			errs = append(errs, fmt.Errorf("SECRETBOX_KEY: must decode to 32 bytes, got %d", len(key)))
		default:
			cfg.SecretboxKey = key
		}
	}

	for name, dst := range map[string]*string{
		"AUTH_ISSUER":   &cfg.AuthIssuer,
		"AUTH_JWKS_URL": &cfg.AuthJWKSURL,
	} {
		if v := required(name); v != "" {
			if u, err := url.Parse(v); err != nil || u.Scheme == "" || u.Host == "" {
				errs = append(errs, fmt.Errorf("%s: must be an absolute URL with a scheme and a host", name))
			}
			*dst = v
		}
	}
	cfg.AuthIssuer = strings.TrimRight(cfg.AuthIssuer, "/")

	for name, dst := range map[string]*string{
		"GOOGLE_AUTH_URL":  &cfg.GoogleAuthURL,
		"GOOGLE_TOKEN_URL": &cfg.GoogleTokenURL,
		"GOOGLE_API_BASE":  &cfg.GoogleAPIBase,
		"APPLE_CALDAV_URL": &cfg.AppleCalDAVURL,
	} {
		if v := strings.TrimSpace(getenv(name)); v != "" {
			u, err := url.Parse(v)
			if err != nil || u.Scheme == "" || u.Host == "" {
				errs = append(errs, fmt.Errorf("%s: must be an absolute URL with a scheme and a host", name))
			}
			if name == "APPLE_CALDAV_URL" && err == nil && u.Scheme != "https" && strings.HasSuffix(u.Hostname(), ".icloud.com") {
				errs = append(errs, fmt.Errorf("%s: iCloud needs https, because each request has the password", name))
			}
			*dst = strings.TrimRight(v, "/")
		}
	}

	for name, dst := range map[string]*time.Duration{
		"GOOGLE_POLL_INTERVAL": &cfg.GooglePollInterval,
		"APPLE_POLL_INTERVAL":  &cfg.ApplePollInterval,
	} {
		if v := strings.TrimSpace(getenv(name)); v != "" {
			d, err := time.ParseDuration(v)
			switch {
			case err != nil:
				errs = append(errs, fmt.Errorf("%s: %w", name, err))
			case d <= 0:
				errs = append(errs, fmt.Errorf("%s: must be greater than 0", name))
			default:
				*dst = d
			}
		}
	}

	for _, s := range splitList(getenv("TRUSTED_PROXY_CIDRS")) {
		p, err := netip.ParsePrefix(s)
		if err != nil {
			errs = append(errs, fmt.Errorf("TRUSTED_PROXY_CIDRS: %w", err))
			continue
		}
		cfg.TrustedProxyCIDRs = append(cfg.TrustedProxyCIDRs, p.Masked())
	}

	if len(errs) > 0 {
		return nil, errors.Join(errs...)
	}
	return cfg, nil
}

func splitList(s string) []string {
	var out []string
	for _, part := range strings.Split(s, ",") {
		if part = strings.TrimSpace(part); part != "" {
			out = append(out, part)
		}
	}
	return out
}
