// Package httpserver builds the api HTTP server: routes and middleware.
package httpserver

import (
	"bytes"
	"encoding/json"
	"log/slog"
	"net/http"
	"net/netip"
	"slices"
	"strings"
	"time"

	"github.com/KaloyanYosifov/auth/authverify"
	"github.com/KaloyanYosifov/auth/httpx"
	"github.com/KaloyanYosifov/auth/syncupload"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/KaloyanYosifov/todo-grande/api/internal/accounts"
	"github.com/KaloyanYosifov/todo-grande/api/internal/apple"
	"github.com/KaloyanYosifov/todo-grande/api/internal/calendar"
	"github.com/KaloyanYosifov/todo-grande/api/internal/config"
	"github.com/KaloyanYosifov/todo-grande/api/internal/google"
	"github.com/KaloyanYosifov/todo-grande/api/internal/lists"
	"github.com/KaloyanYosifov/todo-grande/api/internal/repeats"
	"github.com/KaloyanYosifov/todo-grande/api/internal/schema"
	"github.com/KaloyanYosifov/todo-grande/api/internal/upload"
)

const maxBodyBytes = 1 << 20

// maxUploadBodyBytes is the body limit of POST /api/sync/upload. A note body
// can have 200000 characters (up to about 1 MB as JSON), and one PowerSync
// transaction can hold several notes. A 413 on a valid batch would stop the
// upload queue for good, so this limit is much higher than maxBodyBytes.
const (
	uploadPath         = "/api/sync/upload"
	maxUploadBodyBytes = 16 << 20
	uploadTimeout      = 2 * time.Minute
)

// New returns an http.Server with the routes and the middleware. The pollers
// serve the sync-now routes. They can be nil in tests.
// The caller calls ListenAndServe and Shutdown.
func New(cfg *config.Config, logger *slog.Logger, pool *pgxpool.Pool, poller *calendar.Poller,
	applePoller *calendar.ApplePoller) (*http.Server, error) {
	verifier, err := authverify.New(authverify.Config{Issuer: cfg.AuthIssuer, JWKSURL: cfg.AuthJWKSURL, Audience: "tg-api"})
	if err != nil {
		return nil, err
	}
	// The token check runs first, then the users row and the seed of a new user.
	provision := accounts.Middleware(pool)
	requireUser := func(next http.Handler) http.Handler { return verifier.RequireUser(provision(next)) }

	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/plain; charset=utf-8")
		_, _ = w.Write([]byte("ok"))
	})
	// The web nginx proxies only /api/, so /metrics is reachable only in the cluster.
	mux.Handle("GET /metrics", MetricsHandler())

	// The app calls this route before each sync connect, so that a new user
	// gets the Inbox before the first download.
	mux.Handle("POST /api/me", requireUser(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusNoContent)
	})))

	clientIP := func(r *http.Request) netip.Addr { return httpx.ClientIP(r, cfg.TrustedProxyCIDRs) }
	lists.NewHandlers(pool, logger, clientIP).Register(mux, requireUser)
	googleService := GoogleService(cfg, logger, pool)
	if poller != nil {
		googleService.SyncNow = poller.PollUser
	}
	googleService.Register(mux, requireUser)
	appleService := &apple.Service{Pool: pool, Accounts: AppleAccounts(cfg, pool), Logger: logger, ClientIP: clientIP}
	if applePoller != nil {
		appleService.SyncNow = applePoller.PollUser
	}
	appleService.Register(mux, requireUser)
	calendar.RegisterRetry(mux, requireUser, pool, logger)
	upload.RegisterConflictRoutes(mux, requireUser, pool, logger)
	mux.Handle("POST "+uploadPath, requireUser(countRejects(
		syncupload.NewUploadHandler(pool, logger, upload.Registry(), syncupload.HandlerConfig{
			MaxBodyBytes:     maxUploadBodyBytes,
			MinSchemaVersion: schema.MinSupportedSchemaVersion,
			ValidateUpload:   upload.ValidateUpload,
		}))))

	var handler http.Handler = mux
	handler = limitBody(handler)
	handler = cors(cfg.CORSOrigins, handler)
	handler = securityHeaders(handler)
	handler = logRequests(logger, handler)

	return &http.Server{
		Addr:              cfg.ListenAddr,
		Handler:           handler,
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       15 * time.Second,
		WriteTimeout:      30 * time.Second,
		IdleTimeout:       60 * time.Second,
		ErrorLog:          slog.NewLogLogger(logger.Handler(), slog.LevelWarn),
	}, nil
}

// TokenStore returns the store of the sealed Google refresh tokens.
func TokenStore(cfg *config.Config, pool *pgxpool.Pool) *google.TokenStore {
	redirect := strings.TrimRight(cfg.PublicURL, "/") + "/api/google/callback"
	return &google.TokenStore{
		Pool: pool,
		Key:  cfg.SecretboxKey,
		OAuth: google.OAuthConfig(cfg.GoogleClientID, cfg.GoogleClientSecret,
			cfg.GoogleAuthURL, cfg.GoogleTokenURL, redirect),
	}
}

// GoogleService returns the connect, callback, disconnect and sync-now routes.
func GoogleService(cfg *config.Config, logger *slog.Logger, pool *pgxpool.Pool) *google.Service {
	return &google.Service{
		Pool:      pool,
		Tokens:    TokenStore(cfg, pool),
		APIBase:   cfg.GoogleAPIBase,
		PublicURL: cfg.PublicURL,
		Logger:    logger,
	}
}

// Pusher returns the outbox pusher with the api counters.
func Pusher(cfg *config.Config, logger *slog.Logger, pool *pgxpool.Pool) *calendar.Pusher {
	return &calendar.Pusher{
		Pool:     pool,
		Tokens:   TokenStore(cfg, pool),
		APIBase:  cfg.GoogleAPIBase,
		Logger:   logger,
		Pushes:   GooglePushes,
		Failures: GoogleSyncFailures,
	}
}

// RepeatMaker returns the worker that makes the tasks of repeats, with the api
// counters.
func RepeatMaker(logger *slog.Logger, pool *pgxpool.Pool) *repeats.Maker {
	return &repeats.Maker{Pool: pool, Logger: logger, Runs: RepeatRuns, Failures: RepeatFailures}
}

// Poller returns the Google poller with the api counters.
func Poller(cfg *config.Config, logger *slog.Logger, pool *pgxpool.Pool) *calendar.Poller {
	return &calendar.Poller{
		Pool:     pool,
		Tokens:   TokenStore(cfg, pool),
		APIBase:  cfg.GoogleAPIBase,
		Logger:   logger,
		Failures: GoogleSyncFailures,
	}
}

// AppleAccounts returns the store of the sealed Apple passwords.
func AppleAccounts(cfg *config.Config, pool *pgxpool.Pool) *apple.Accounts {
	return &apple.Accounts{Pool: pool, Key: cfg.SecretboxKey, BaseURL: cfg.AppleCalDAVURL}
}

// ApplePusher returns the Apple outbox pusher with the api counters.
func ApplePusher(cfg *config.Config, logger *slog.Logger, pool *pgxpool.Pool) *calendar.ApplePusher {
	return &calendar.ApplePusher{
		Pool:     pool,
		Accounts: AppleAccounts(cfg, pool),
		Logger:   logger,
		Pushes:   ApplePushes,
		Failures: AppleSyncFailures,
	}
}

// ApplePoller returns the Apple poller with the api counters.
func ApplePoller(cfg *config.Config, logger *slog.Logger, pool *pgxpool.Pool) *calendar.ApplePoller {
	return &calendar.ApplePoller{
		Pool:     pool,
		Accounts: AppleAccounts(cfg, pool),
		Logger:   logger,
		Failures: AppleSyncFailures,
	}
}

// countRejects counts the rejected ops of each upload answer in
// todo_upload_rejects_total. It keeps a copy of the body of a 200 answer.
func countRejects(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		rec := &bodyRecorder{ResponseWriter: w, status: http.StatusOK}
		next.ServeHTTP(rec, r)
		if rec.status != http.StatusOK {
			return
		}
		var body struct {
			Rejected []struct {
				Code string `json:"code"`
			} `json:"rejected"`
		}
		if err := json.Unmarshal(rec.body.Bytes(), &body); err != nil {
			return
		}
		for _, rej := range body.Rejected {
			UploadRejects.Inc(rej.Code)
		}
	})
}

type bodyRecorder struct {
	http.ResponseWriter
	status int
	body   bytes.Buffer
}

func (b *bodyRecorder) WriteHeader(code int) {
	b.status = code
	b.ResponseWriter.WriteHeader(code)
}

func (b *bodyRecorder) Write(p []byte) (int, error) {
	b.body.Write(p)
	return b.ResponseWriter.Write(p)
}

func (b *bodyRecorder) Unwrap() http.ResponseWriter { return b.ResponseWriter }

func securityHeaders(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		h := w.Header()
		h.Set("X-Content-Type-Options", "nosniff")
		h.Set("Cache-Control", "no-store")
		h.Set("Referrer-Policy", "no-referrer")
		next.ServeHTTP(w, r)
	})
}

// limitBody rejects a declared Content-Length above the limit before routing,
// so that the 413 does not depend on the handler. MaxBytesReader covers
// bodies without a Content-Length. The sync upload has a higher limit.
func limitBody(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		limit := int64(maxBodyBytes)
		if r.URL.Path == uploadPath {
			limit = maxUploadBodyBytes
			// A 16 MiB batch on a slow phone link needs more than ReadTimeout.
			rc := http.NewResponseController(w)
			deadline := time.Now().Add(uploadTimeout)
			_ = rc.SetReadDeadline(deadline)
			_ = rc.SetWriteDeadline(deadline.Add(30 * time.Second))
		}
		if r.ContentLength > limit {
			w.Header().Set("Connection", "close")
			http.Error(w, "request body too large", http.StatusRequestEntityTooLarge)
			return
		}
		r.Body = http.MaxBytesReader(w, r.Body, limit)
		next.ServeHTTP(w, r)
	})
}

func cors(origins []string, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		origin := r.Header.Get("Origin")
		w.Header().Add("Vary", "Origin")
		if origin == "" || !slices.Contains(origins, origin) {
			next.ServeHTTP(w, r)
			return
		}
		h := w.Header()
		h.Set("Access-Control-Allow-Origin", origin)
		h.Set("Access-Control-Allow-Credentials", "true")
		if r.Method == http.MethodOptions && r.Header.Get("Access-Control-Request-Method") != "" {
			h.Set("Access-Control-Allow-Methods", "GET, POST, PUT, PATCH, DELETE")
			h.Set("Access-Control-Allow-Headers", "Authorization, Content-Type, X-Requested-With")
			h.Set("Access-Control-Max-Age", "600")
			w.WriteHeader(http.StatusNoContent)
			return
		}
		next.ServeHTTP(w, r)
	})
}

type statusRecorder struct {
	http.ResponseWriter
	status int
}

func (s *statusRecorder) WriteHeader(code int) {
	s.status = code
	s.ResponseWriter.WriteHeader(code)
}

func (s *statusRecorder) Unwrap() http.ResponseWriter { return s.ResponseWriter }

// logRequests logs method, path, status and duration. It never logs headers,
// query strings or bodies, because they can carry tokens and codes.
func logRequests(logger *slog.Logger, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		rec := &statusRecorder{ResponseWriter: w, status: http.StatusOK}
		next.ServeHTTP(rec, r)
		logger.Info("request",
			"method", r.Method,
			"path", r.URL.Path,
			"status", rec.status,
			"duration_ms", time.Since(start).Milliseconds(),
		)
	})
}
