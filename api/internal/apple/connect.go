package apple

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"net/netip"
	"path"
	"regexp"
	"strings"
	"sync"
	"time"

	"github.com/KaloyanYosifov/auth/authverify"
	"github.com/KaloyanYosifov/auth/ratelimit"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

const (
	// AppCalendarName is the name of the calendar that the app makes for the tasks.
	AppCalendarName = "Todo Grande"

	maxBodyBytes    = 4 << 10
	connectTimeout  = 25 * time.Second
	syncNowInterval = 10 * time.Second
)

// Service serves the connect, disconnect and sync-now routes.
type Service struct {
	Pool     *pgxpool.Pool
	Accounts *Accounts
	Logger   *slog.Logger
	ClientIP func(*http.Request) netip.Addr
	// SyncNow polls iCloud once for the user. Nil does nothing.
	SyncNow func(ctx context.Context, userID string) error

	limiterOnce sync.Once
	limiter     *ratelimit.IPLimiter

	// connecting has the users with a connect that runs now.
	connecting sync.Map

	mu       sync.Mutex
	lastSync map[string]time.Time
}

// Register adds the routes.
func (s *Service) Register(mux *http.ServeMux, requireUser func(http.Handler) http.Handler) {
	mux.Handle("POST /api/apple/connect", requireUser(http.HandlerFunc(s.connect)))
	mux.Handle("POST /api/apple/disconnect", requireUser(http.HandlerFunc(s.disconnect)))
	mux.Handle("POST /api/apple/sync-now", requireUser(http.HandlerFunc(s.syncNow)))
}

func writeError(w http.ResponseWriter, status int, code string) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(map[string]string{"error": code})
}

// allowConnect limits the logins per user and per client IP, so that the
// route cannot guess passwords.
func (s *Service) allowConnect(r *http.Request) bool {
	s.limiterOnce.Do(func() { s.limiter = ratelimit.NewIPLimiter() })
	now := time.Now()
	return s.limiter.Allow(authverify.UserID(r.Context()), now) && s.limiter.Allow(s.ClientIP(r).String(), now)
}

var appPassword = regexp.MustCompile(`^[a-z]{16}$`)

// normalizePassword accepts an app-specific password with or without its
// dashes. Another value is not an app-specific password, so it never leaves
// the server.
func normalizePassword(s string) (string, bool) {
	s = strings.ToLower(strings.NewReplacer("-", "", " ", "").Replace(strings.TrimSpace(s)))
	if !appPassword.MatchString(s) {
		return "", false
	}
	return s[:4] + "-" + s[4:8] + "-" + s[8:12] + "-" + s[12:], true
}

func (s *Service) connect(w http.ResponseWriter, r *http.Request) {
	if !s.allowConnect(r) {
		writeError(w, http.StatusTooManyRequests, "rate_limited")
		return
	}
	var body struct {
		AppleID  string `json:"apple_id"`
		Password string `json:"password"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxBodyBytes)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_request")
		return
	}
	appleID := strings.TrimSpace(body.AppleID)
	// A colon ends the user name in a Basic login.
	if appleID == "" || len(appleID) > 320 || strings.ContainsAny(appleID, ":\r\n") {
		writeError(w, http.StatusBadRequest, "invalid_apple_id")
		return
	}
	password, ok := normalizePassword(body.Password)
	if !ok {
		writeError(w, http.StatusBadRequest, "not_app_password")
		return
	}

	userID := authverify.UserID(r.Context())
	if _, busy := s.connecting.LoadOrStore(userID, true); busy {
		writeError(w, http.StatusTooManyRequests, "rate_limited")
		return
	}
	defer s.connecting.Delete(userID)
	// A failed connect also removes the new calendar before it answers.
	_ = http.NewResponseController(w).SetWriteDeadline(time.Now().Add(connectTimeout + requestTimeout + 5*time.Second))
	ctx, cancel := context.WithTimeout(r.Context(), connectTimeout)
	defer cancel()
	err := s.finishConnect(ctx, userID, appleID, password)
	switch {
	case err == nil:
		w.WriteHeader(http.StatusNoContent)
	case errors.Is(err, ErrRevoked):
		// Not 401: the app refreshes its own login on a 401.
		writeError(w, http.StatusUnprocessableEntity, "apple_login_refused")
	default:
		s.Logger.Error("apple connect failed", "user_id", userID, "error", err)
		writeError(w, http.StatusBadGateway, "apple_error")
	}
}

// finishConnect logs in, finds or makes the app calendar, stores the account
// and the calendars, and sets the Apple status to ok.
func (s *Service) finishConnect(ctx context.Context, userID, appleID, password string) (err error) {
	client, err := NewClient(s.Accounts.BaseURL, appleID, password)
	if err != nil {
		return err
	}
	home, err := client.Home(ctx)
	if err != nil {
		return fmt.Errorf("find calendars: %w", err)
	}
	cals, err := client.Calendars(ctx, home)
	if err != nil {
		return fmt.Errorf("list calendars: %w", err)
	}

	var appCal string
	err = s.Pool.QueryRow(ctx, `SELECT app_calendar_href FROM apple_accounts WHERE user_id = $1`, userID).Scan(&appCal)
	if err != nil && !errors.Is(err, pgx.ErrNoRows) {
		return fmt.Errorf("load account: %w", err)
	}
	reused := false
	for _, c := range cals {
		reused = reused || c.Href == appCal
	}
	// The events of a reused app calendar, so that the push updates them.
	found := map[string]string{}
	if reused {
		if found, err = client.ETags(ctx, appCal); err != nil {
			return fmt.Errorf("list app calendar events: %w", err)
		}
	} else {
		appCal, err = client.CreateCalendar(ctx, home, AppCalendarName)
		defer func() {
			if err == nil || appCal == "" {
				return
			}
			// The next try makes a new calendar, so this one must not stay.
			cleanCtx, cancel := context.WithTimeout(context.WithoutCancel(ctx), requestTimeout)
			defer cancel()
			if cleanErr := client.deleteCalendar(cleanCtx, appCal); cleanErr != nil {
				s.Logger.Warn("apple connect left a calendar", "user_id", userID, "error", cleanErr)
			}
		}()
		if err != nil {
			return fmt.Errorf("create app calendar: %w", err)
		}
		cals = append(cals, Calendar{Href: appCal, Name: AppCalendarName})
	}

	return pgx.BeginFunc(ctx, s.Pool, func(tx pgx.Tx) error {
		if err := s.Accounts.Save(ctx, tx, userID, appleID, password, home, appCal); err != nil {
			return err
		}
		if err := StoreCalendars(ctx, tx, userID, cals, appCal); err != nil {
			return err
		}
		if !reused {
			if _, err := tx.Exec(ctx, `DELETE FROM apple_task_events WHERE user_id = $1`, userID); err != nil {
				return fmt.Errorf("delete old task events: %w", err)
			}
		}
		for href, etag := range found {
			taskID, ok := taskOfHref(href)
			if !ok {
				continue
			}
			// The user can name a file, so the task must be in a list of the user.
			if _, err := tx.Exec(ctx,
				`INSERT INTO apple_task_events (task_id, user_id, href, etag, status, updated_at)
				 SELECT t.id, $2, $3, $4, 'ok', t.updated_at FROM tasks t
				 JOIN list_members m ON m.list_id = t.list_id AND m.user_id = $2
				 WHERE t.id::text = $1
				 ON CONFLICT (task_id, user_id) DO NOTHING`, taskID, userID, href, etag); err != nil {
				return fmt.Errorf("store found event: %w", err)
			}
		}
		// The push makes, updates or removes the events of the user's current
		// tasks. An event can also belong to a list that the user left. The
		// event of an old task stays if it is correct already.
		if _, err := tx.Exec(ctx,
			`INSERT INTO apple_outbox (task_id)
			 SELECT t.id FROM tasks t JOIN list_members m ON m.list_id = t.list_id AND m.user_id = $1
			 WHERE t.date >= CURRENT_DATE - 1 AND t.deleted_at IS NULL AND (t.assignee_id IS NULL OR t.assignee_id = $1)
			 UNION SELECT te.task_id FROM apple_task_events te WHERE te.user_id = $1 AND NOT EXISTS (
			     SELECT 1 FROM tasks t JOIN list_members m ON m.list_id = t.list_id AND m.user_id = $1
			     WHERE t.id = te.task_id AND t.date < CURRENT_DATE - 1 AND t.deleted_at IS NULL
			       AND (t.assignee_id IS NULL OR t.assignee_id = $1))`, userID); err != nil {
			return fmt.Errorf("enqueue outbox: %w", err)
		}
		if _, err := tx.Exec(ctx,
			`INSERT INTO apple_status (user_id, status, error) VALUES ($1, 'ok', NULL)
			 ON CONFLICT (user_id) DO UPDATE SET status = 'ok', error = NULL`, userID); err != nil {
			return fmt.Errorf("store status: %w", err)
		}
		return nil
	})
}

// StoreCalendars writes the calendars of the user. It deletes the calendars
// that are not on the server, and writes only rows that changed.
func StoreCalendars(ctx context.Context, tx pgx.Tx, userID string, cals []Calendar, appCalendar string) error {
	hrefs := make([]string, 0, len(cals))
	for _, c := range cals {
		hrefs = append(hrefs, c.Href)
		if _, err := tx.Exec(ctx,
			`INSERT INTO calendars (user_id, google_calendar_id, name, color, shown, is_app_calendar, provider)
			 VALUES ($1, $2, $3, NULLIF($4, ''), true, $5, 'apple')
			 ON CONFLICT (user_id, google_calendar_id) DO UPDATE SET name = EXCLUDED.name, color = EXCLUDED.color,
			     is_app_calendar = EXCLUDED.is_app_calendar, updated_at = now()
			 WHERE (calendars.name, calendars.color, calendars.is_app_calendar)
			     IS DISTINCT FROM (EXCLUDED.name, EXCLUDED.color, EXCLUDED.is_app_calendar)`,
			userID, c.Href, c.Name, c.Color, c.Href == appCalendar); err != nil {
			return fmt.Errorf("store calendar: %w", err)
		}
	}
	if _, err := tx.Exec(ctx,
		`DELETE FROM calendars WHERE user_id = $1 AND provider = 'apple' AND google_calendar_id <> ALL($2)`,
		userID, hrefs); err != nil {
		return fmt.Errorf("delete old calendars: %w", err)
	}
	return nil
}

// NewHref returns the href and the UID of a new event of the task. Both start
// with the task id, so that a new connection finds the events again. The
// random part is new each time, because iCloud refuses a UID that it knows.
func NewHref(appCalendar, taskID string) (href, uid string) {
	uid = taskID + "." + strings.ReplaceAll(uuid.NewString(), "-", "")
	return appCalendar + uid + ".ics", uid
}

// UIDOf returns the UID of an href from NewHref.
func UIDOf(href string) string {
	return strings.TrimSuffix(path.Base(href), ".ics")
}

func taskOfHref(href string) (string, bool) {
	id, _, ok := strings.Cut(UIDOf(href), ".")
	return id, ok && uuid.Validate(id) == nil && len(id) == 36
}

// disconnect deletes the password and the synced iCloud data of the user. The
// events stay in iCloud, and the href of the app calendar stays, so that a
// new connection uses the same calendar.
func (s *Service) disconnect(w http.ResponseWriter, r *http.Request) {
	ctx := r.Context()
	userID := authverify.UserID(ctx)
	err := pgx.BeginFunc(ctx, s.Pool, func(tx pgx.Tx) error {
		for _, stmt := range []string{
			`UPDATE apple_accounts SET password_sealed = NULL WHERE user_id = $1`,
			`DELETE FROM calendars WHERE user_id = $1 AND provider = 'apple'`,
			`DELETE FROM apple_task_events WHERE user_id = $1`,
			`UPDATE apple_status SET status = 'not_connected', error = NULL, last_synced_at = NULL WHERE user_id = $1`,
		} {
			if _, err := tx.Exec(ctx, stmt, userID); err != nil {
				return err
			}
		}
		return nil
	})
	if err != nil {
		s.Logger.Error("apple disconnect", "user_id", userID, "error", err)
		writeError(w, http.StatusInternalServerError, "internal")
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// syncNow polls iCloud for the user, at most once per 10 s.
func (s *Service) syncNow(w http.ResponseWriter, r *http.Request) {
	userID := authverify.UserID(r.Context())
	now := time.Now()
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
		ctx, cancel := context.WithTimeout(r.Context(), connectTimeout)
		defer cancel()
		if err := s.SyncNow(ctx, userID); err != nil {
			s.Logger.Warn("apple sync now", "user_id", userID, "error", err)
			writeError(w, http.StatusBadGateway, "apple_error")
			return
		}
	}
	w.WriteHeader(http.StatusNoContent)
}
