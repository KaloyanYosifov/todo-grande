package google

import (
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"

	"github.com/KaloyanYosifov/auth/authverify"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
	"golang.org/x/oauth2"
)

const (
	// AppCalendarName is the name of the calendar that the app makes for the tasks.
	AppCalendarName = "Todo Grande"
	// TaskPropKey is the private event property with the task id.
	TaskPropKey = "taskId"

	stateTTL        = 10 * time.Minute
	syncNowInterval = 10 * time.Second
)

// Service serves the connect, callback, disconnect and sync-now routes.
type Service struct {
	Pool    *pgxpool.Pool
	Tokens  *TokenStore
	APIBase string
	// PublicURL is the URL of the web app. The callback redirects there.
	PublicURL string
	Logger    *slog.Logger
	// Now is the clock. Nil means time.Now.
	Now func() time.Time
	// SyncNow polls Google once for the user. Nil does nothing.
	SyncNow func(ctx context.Context, userID string) error

	mu       sync.Mutex
	lastSync map[string]time.Time
}

// Register adds the routes. The callback has no auth: the state names the user.
func (s *Service) Register(mux *http.ServeMux, requireUser func(http.Handler) http.Handler) {
	mux.Handle("POST /api/google/connect", requireUser(http.HandlerFunc(s.connect)))
	mux.HandleFunc("GET /api/google/callback", s.callback)
	mux.Handle("POST /api/google/disconnect", requireUser(http.HandlerFunc(s.disconnect)))
	mux.Handle("POST /api/google/sync-now", requireUser(http.HandlerFunc(s.syncNow)))
}

func (s *Service) now() time.Time {
	if s.Now != nil {
		return s.Now()
	}
	return time.Now()
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func writeError(w http.ResponseWriter, status int, code string) {
	writeJSON(w, status, map[string]string{"error": code})
}

func (s *Service) connect(w http.ResponseWriter, r *http.Request) {
	raw := make([]byte, 32)
	if _, err := rand.Read(raw); err != nil {
		writeError(w, http.StatusInternalServerError, "internal")
		return
	}
	state := base64.RawURLEncoding.EncodeToString(raw)
	verifier := oauth2.GenerateVerifier()
	_, err := s.Pool.Exec(r.Context(),
		`INSERT INTO google_oauth_states (state, user_id, code_verifier, expires_at) VALUES ($1, $2, $3, $4)`,
		state, authverify.UserID(r.Context()), verifier, s.now().Add(stateTTL))
	if err != nil {
		s.Logger.Error("store oauth state", "error", err)
		writeError(w, http.StatusInternalServerError, "internal")
		return
	}
	u := s.Tokens.OAuth.AuthCodeURL(state, oauth2.AccessTypeOffline,
		oauth2.SetAuthURLParam("prompt", "consent"), oauth2.S256ChallengeOption(verifier))
	writeJSON(w, http.StatusOK, map[string]string{"url": u})
}

func (s *Service) redirect(w http.ResponseWriter, r *http.Request, query string) {
	http.Redirect(w, r, strings.TrimRight(s.PublicURL, "/")+"/#/settings?"+query, http.StatusFound)
}

func (s *Service) redirectError(w http.ResponseWriter, r *http.Request, reason string) {
	s.redirect(w, r, "google=error&reason="+url.QueryEscape(reason))
}

// takeState deletes the state and returns its user and verifier. An unknown
// or expired state gives ok false.
func (s *Service) takeState(ctx context.Context, state string) (userID, verifier string, ok bool, err error) {
	if state == "" {
		return "", "", false, nil
	}
	var expiresAt time.Time
	err = s.Pool.QueryRow(ctx,
		`DELETE FROM google_oauth_states WHERE state = $1 RETURNING user_id::text, code_verifier, expires_at`, state).
		Scan(&userID, &verifier, &expiresAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", "", false, nil
	}
	if err != nil {
		return "", "", false, err
	}
	return userID, verifier, s.now().Before(expiresAt), nil
}

func (s *Service) callback(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	userID, verifier, ok, err := s.takeState(r.Context(), q.Get("state"))
	if err != nil {
		s.Logger.Error("load oauth state", "error", err)
		s.redirectError(w, r, "internal")
		return
	}
	if q.Get("error") != "" {
		reason := "google"
		if q.Get("error") == "access_denied" {
			reason = "denied"
		}
		s.redirectError(w, r, reason)
		return
	}
	if !ok {
		s.redirectError(w, r, "state")
		return
	}
	tok, err := s.Tokens.OAuth.Exchange(r.Context(), q.Get("code"), oauth2.VerifierOption(verifier))
	if err != nil || tok.RefreshToken == "" {
		s.Logger.Warn("google code exchange failed", "user_id", userID, "error", errText(err))
		s.redirectError(w, r, "exchange")
		return
	}
	if err := s.finishConnect(r.Context(), userID, tok); err != nil {
		s.Logger.Error("google connect failed", "user_id", userID, "error", err)
		s.redirectError(w, r, "google")
		return
	}
	s.redirect(w, r, "google=connected")
}

// errText returns the error text without the answer body of a token error,
// which can hold a token.
func errText(err error) string {
	var re *oauth2.RetrieveError
	if errors.As(err, &re) {
		return "token endpoint error " + re.ErrorCode
	}
	if err == nil {
		return "no refresh token"
	}
	return err.Error()
}

// finishConnect finds or makes the app calendar, stores the token and the
// calendars, and sets the Google status to ok.
func (s *Service) finishConnect(ctx context.Context, userID string, tok *oauth2.Token) error {
	client := NewClient(ctx, s.APIBase, s.Tokens.OAuth.TokenSource(ctx, tok))

	var appCalID, timeZone string
	err := s.Pool.QueryRow(ctx,
		`SELECT COALESCE((SELECT app_calendar_id FROM google_accounts WHERE user_id = $1), ''),
		        COALESCE((SELECT time_zone FROM user_settings WHERE user_id = $1), '')`, userID).
		Scan(&appCalID, &timeZone)
	if err != nil {
		return fmt.Errorf("load account: %w", err)
	}
	if appCalID != "" {
		if _, err := client.GetCalendar(ctx, appCalID); errors.Is(err, ErrNotFound) {
			appCalID = ""
		} else if err != nil {
			return fmt.Errorf("get app calendar: %w", err)
		}
	}
	// The events of a reused app calendar, so that the push updates them.
	var found []Event
	if appCalID != "" {
		events, _, err := client.ListEvents(ctx, appCalID, "", time.Time{}, time.Time{})
		if err != nil {
			return fmt.Errorf("list app calendar events: %w", err)
		}
		for _, ev := range events {
			if ev.PrivateProps[TaskPropKey] != "" && ev.Status != "cancelled" {
				found = append(found, ev)
			}
		}
	}
	if appCalID == "" {
		cal, err := client.CreateCalendar(ctx, AppCalendarName, timeZone)
		if err != nil {
			return fmt.Errorf("create app calendar: %w", err)
		}
		appCalID = cal.ID
	}
	cals, err := client.ListCalendars(ctx)
	if err != nil {
		return fmt.Errorf("list calendars: %w", err)
	}
	if !containsCalendar(cals, appCalID) {
		cals = append(cals, Calendar{ID: appCalID, Summary: AppCalendarName})
	}

	tx, err := s.Pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	if err := s.Tokens.Save(ctx, tx, userID, tok.RefreshToken, strings.Join(Scopes, " ")); err != nil {
		return err
	}
	if _, err := tx.Exec(ctx, `UPDATE google_accounts SET app_calendar_id = $2 WHERE user_id = $1`, userID, appCalID); err != nil {
		return fmt.Errorf("store app calendar: %w", err)
	}
	for _, c := range cals {
		isApp := c.ID == appCalID
		_, err := tx.Exec(ctx,
			`INSERT INTO calendars (user_id, google_calendar_id, name, color, shown, is_app_calendar)
			 VALUES ($1, $2, $3, NULLIF($4, ''), $5, $6)
			 ON CONFLICT (user_id, google_calendar_id) DO UPDATE SET name = EXCLUDED.name, color = EXCLUDED.color,
			     shown = calendars.shown OR EXCLUDED.shown, is_app_calendar = EXCLUDED.is_app_calendar, updated_at = now()`,
			userID, c.ID, c.Summary, c.BackgroundColor, c.Primary || isApp, isApp)
		if err != nil {
			return fmt.Errorf("store calendar: %w", err)
		}
	}
	for _, ev := range found {
		_, err := tx.Exec(ctx,
			`INSERT INTO task_events (task_id, user_id, google_event_id, etag, status, updated_at)
			 SELECT t.id, $2, $3, $4, 'ok', t.updated_at FROM tasks t WHERE t.id::text = $1
			 ON CONFLICT (task_id, user_id) DO UPDATE SET google_event_id = EXCLUDED.google_event_id,
			     etag = EXCLUDED.etag, status = 'ok', error = NULL`,
			ev.PrivateProps[TaskPropKey], userID, ev.ID, ev.Etag)
		if err != nil {
			return fmt.Errorf("store found event: %w", err)
		}
	}
	// The push makes, updates or removes the events of the user's current
	// tasks. The event of an old task stays if it is correct already.
	if _, err := tx.Exec(ctx,
		`INSERT INTO calendar_outbox (task_id)
		 SELECT t.id FROM tasks t JOIN list_members m ON m.list_id = t.list_id AND m.user_id = $1
		 WHERE (t.date >= CURRENT_DATE - 1 AND t.deleted_at IS NULL AND (t.assignee_id IS NULL OR t.assignee_id = $1))
		    OR EXISTS (SELECT 1 FROM task_events te WHERE te.task_id = t.id AND te.user_id = $1)
		       AND NOT (t.date IS NOT NULL AND t.date < CURRENT_DATE - 1 AND t.deleted_at IS NULL AND (t.assignee_id IS NULL OR t.assignee_id = $1))`,
		userID); err != nil {
		return fmt.Errorf("enqueue outbox: %w", err)
	}
	_, err = tx.Exec(ctx,
		`INSERT INTO google_status (user_id, status, error) VALUES ($1, 'ok', NULL)
		 ON CONFLICT (user_id) DO UPDATE SET status = 'ok', error = NULL`, userID)
	if err != nil {
		return fmt.Errorf("store status: %w", err)
	}
	return tx.Commit(ctx)
}

func containsCalendar(cals []Calendar, id string) bool {
	for _, c := range cals {
		if c.ID == id {
			return true
		}
	}
	return false
}

// disconnect deletes the refresh token and the synced Google data of the
// user. The events stay in Google, and the calendar rows stay hidden, so a
// reconnect keeps the app calendar.
func (s *Service) disconnect(w http.ResponseWriter, r *http.Request) {
	ctx := r.Context()
	userID := authverify.UserID(ctx)
	err := pgx.BeginFunc(ctx, s.Pool, func(tx pgx.Tx) error {
		for _, stmt := range []string{
			`UPDATE google_accounts SET refresh_token_sealed = NULL WHERE user_id = $1`,
			`UPDATE calendars SET shown = false, updated_at = now() WHERE user_id = $1 AND provider = 'google'`,
			`DELETE FROM calendar_cursors WHERE calendar_id IN (SELECT id FROM calendars WHERE user_id = $1 AND provider = 'google')`,
			`DELETE FROM calendar_events WHERE calendar_id IN (SELECT id FROM calendars WHERE user_id = $1 AND provider = 'google')`,
			`DELETE FROM task_events WHERE user_id = $1`,
			`INSERT INTO google_status (user_id, status) VALUES ($1, 'not_connected')
			 ON CONFLICT (user_id) DO UPDATE SET status = 'not_connected', error = NULL, last_synced_at = NULL`,
		} {
			if _, err := tx.Exec(ctx, stmt, userID); err != nil {
				return err
			}
		}
		return nil
	})
	if err != nil {
		s.Logger.Error("google disconnect", "user_id", userID, "error", err)
		writeError(w, http.StatusInternalServerError, "internal")
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// syncNow polls Google for the user, at most once per 10 s.
func (s *Service) syncNow(w http.ResponseWriter, r *http.Request) {
	userID := authverify.UserID(r.Context())
	now := s.now()
	s.mu.Lock()
	if s.lastSync == nil {
		s.lastSync = map[string]time.Time{}
	}
	if last, ok := s.lastSync[userID]; ok && now.Sub(last) < syncNowInterval {
		s.mu.Unlock()
		writeError(w, http.StatusTooManyRequests, "rate_limited")
		return
	}
	s.lastSync[userID] = now
	s.mu.Unlock()

	if s.SyncNow != nil {
		if err := s.SyncNow(r.Context(), userID); err != nil {
			s.Logger.Warn("google sync now", "user_id", userID, "error", err)
			writeError(w, http.StatusBadGateway, "google_error")
			return
		}
	}
	w.WriteHeader(http.StatusNoContent)
}
