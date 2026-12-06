// Package accounts seeds the data of a new user.
package accounts

import (
	"context"
	"fmt"
	"strings"

	"github.com/KaloyanYosifov/go-shares/users"
	"github.com/jackc/pgx/v5"
)

// OnInviteConfirmed seeds the data of a new user: the personal Inbox list
// with its owner row, the settings, the profile and the Google status. It is
// the go-shares auth.Deps.OnInviteConfirmed hook and runs in the transaction
// of the invite confirm. The display name comes from the invite meta, or else
// from the part of the email before "@".
func OnInviteConfirmed(ctx context.Context, tx pgx.Tx, userID string, inv users.Invite) error {
	name := strings.TrimSpace(inv.Meta["display_name"])
	if name == "" {
		name, _, _ = strings.Cut(inv.Email, "@")
	}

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
