package lists

import (
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"net/netip"
	"time"

	"github.com/KaloyanYosifov/auth/authverify"
	"github.com/KaloyanYosifov/auth/ratelimit"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"
)

const maxBodyBytes = 4 << 10

// Handlers serve the list routes. All of them need a logged in user.
type Handlers struct {
	store    *Store
	logger   *slog.Logger
	limiter  *ratelimit.IPLimiter
	clientIP func(*http.Request) netip.Addr
	// Now is the clock of the handlers. Nil means time.Now.
	Now func() time.Time
}

func NewHandlers(pool *pgxpool.Pool, logger *slog.Logger, clientIP func(*http.Request) netip.Addr) *Handlers {
	return &Handlers{
		store:    NewStore(pool),
		logger:   logger,
		limiter:  ratelimit.NewIPLimiter(),
		clientIP: clientIP,
	}
}

// Register adds the routes to mux behind requireUser.
func (h *Handlers) Register(mux *http.ServeMux, requireUser func(http.Handler) http.Handler) {
	mux.Handle("POST /api/lists/{id}/invites", requireUser(h.rateLimited(h.createInvite)))
	mux.Handle("POST /api/lists/join", requireUser(h.rateLimited(h.join)))
	mux.Handle("DELETE /api/lists/{id}/members/{userId}", requireUser(http.HandlerFunc(h.removeMember)))
}

func (h *Handlers) now() time.Time {
	if h.Now != nil {
		return h.Now()
	}
	return time.Now()
}

// rateLimited limits the invite and join calls per client IP, so that the
// codes cannot be guessed.
func (h *Handlers) rateLimited(next http.HandlerFunc) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !h.limiter.Allow(h.clientIP(r).String(), h.now()) {
			writeError(w, http.StatusTooManyRequests, "rate_limited")
			return
		}
		next(w, r)
	})
}

func (h *Handlers) createInvite(w http.ResponseWriter, r *http.Request) {
	listID := r.PathValue("id")
	if !isUUID(listID) {
		writeError(w, http.StatusNotFound, "not_found")
		return
	}
	code, expiresAt, err := h.store.CreateInvite(r.Context(), authverify.UserID(r.Context()), listID, h.now())
	if err != nil {
		h.writeStoreError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"code": code, "expires_at": expiresAt})
}

func (h *Handlers) join(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Code string `json:"code"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxBodyBytes)).Decode(&body); err != nil || body.Code == "" {
		writeError(w, http.StatusBadRequest, "invalid_request")
		return
	}
	listID, err := h.store.Join(r.Context(), authverify.UserID(r.Context()), body.Code, h.now())
	if err != nil {
		h.writeStoreError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{"list_id": listID})
}

func (h *Handlers) removeMember(w http.ResponseWriter, r *http.Request) {
	listID, targetID := r.PathValue("id"), r.PathValue("userId")
	if !isUUID(listID) || !isUUID(targetID) {
		writeError(w, http.StatusNotFound, "not_found")
		return
	}
	if err := h.store.RemoveMember(r.Context(), authverify.UserID(r.Context()), listID, targetID); err != nil {
		h.writeStoreError(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (h *Handlers) writeStoreError(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, ErrNotFound), errors.Is(err, ErrMemberNotFound):
		writeError(w, http.StatusNotFound, "not_found")
	case errors.Is(err, ErrForbidden):
		writeError(w, http.StatusForbidden, "forbidden")
	case errors.Is(err, ErrInboxNotShared):
		writeError(w, http.StatusBadRequest, "inbox_not_shareable")
	case errors.Is(err, ErrOwnerCannotLeave):
		writeError(w, http.StatusBadRequest, "owner_cannot_leave")
	case errors.Is(err, ErrInviteInvalid):
		writeError(w, http.StatusNotFound, "invite_invalid")
	case errors.Is(err, ErrInviteUsed):
		writeError(w, http.StatusGone, "invite_used")
	case errors.Is(err, ErrInviteExpired):
		writeError(w, http.StatusGone, "invite_expired")
	default:
		h.logger.Error("lists", "err", err)
		writeError(w, http.StatusInternalServerError, "internal")
	}
}

func isUUID(s string) bool {
	_, err := uuid.Parse(s)
	return err == nil && len(s) == 36
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func writeError(w http.ResponseWriter, status int, code string) {
	writeJSON(w, status, map[string]string{"error": code})
}
