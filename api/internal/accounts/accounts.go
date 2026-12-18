// Package accounts creates the local row and the seed of a user on the first
// request.
package accounts

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"sync"

	"github.com/KaloyanYosifov/auth/authverify"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Provision creates the users row of a user and seeds the data of a new user:
// the personal Inbox list with its owner row, the settings, the profile and
// the Google status. If the user exists, it does nothing. A parallel call for
// the same user waits on the unique id, so the seed runs one time.
func Provision(ctx context.Context, pool *pgxpool.Pool, userID, email string) error {
	return pgx.BeginFunc(ctx, pool, func(tx pgx.Tx) error {
		var id string
		err := tx.QueryRow(ctx,
			`INSERT INTO users (id, email) VALUES ($1, $2) ON CONFLICT (id) DO NOTHING RETURNING id`,
			userID, email).Scan(&id)
		if errors.Is(err, pgx.ErrNoRows) {
			return nil
		}
		if err != nil {
			return fmt.Errorf("create user: %w", err)
		}
		return seed(ctx, tx, userID, email)
	})
}

func seed(ctx context.Context, tx pgx.Tx, userID, email string) error {
	name, _, _ := strings.Cut(email, "@")

	var listID string
	err := tx.QueryRow(ctx,
		`INSERT INTO lists (owner_id, name, is_inbox) VALUES ($1, 'Inbox', true) RETURNING id`, userID).
		Scan(&listID)
	if err != nil {
		return fmt.Errorf("create inbox: %w", err)
	}
	steps := []struct {
		what string
		sql  string
		args []any
	}{
		{"inbox owner", `INSERT INTO list_members (list_id, user_id, role) VALUES ($1, $2, 'owner')`, []any{listID, userID}},
		{"settings", `INSERT INTO user_settings (user_id, time_zone, week_start) VALUES ($1, 'UTC', 1)`, []any{userID}},
		{"profile", `INSERT INTO profiles (user_id, display_name) VALUES ($1, $2)`, []any{userID, name}},
		{"google status", `INSERT INTO google_status (user_id, status) VALUES ($1, 'not_connected')`, []any{userID}},
	}
	for _, s := range steps {
		if _, err := tx.Exec(ctx, s.sql, s.args...); err != nil {
			return fmt.Errorf("create %s: %w", s.what, err)
		}
	}
	return nil
}

// Middleware provisions the user of the request before next runs. It must run
// after authverify.RequireUser. It remembers the users that it provisioned in
// this process, so that it calls the database one time per user. If Provision
// fails, it writes 503 unavailable.
func Middleware(pool *pgxpool.Pool) func(http.Handler) http.Handler {
	var done sync.Map
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			userID := authverify.UserID(r.Context())
			if _, ok := done.Load(userID); !ok {
				if err := Provision(r.Context(), pool, userID, authverify.Email(r.Context())); err != nil {
					w.Header().Set("Content-Type", "application/json")
					w.WriteHeader(http.StatusServiceUnavailable)
					_, _ = w.Write([]byte(`{"error":"unavailable"}`))
					return
				}
				done.Store(userID, struct{}{})
			}
			next.ServeHTTP(w, r)
		})
	}
}
