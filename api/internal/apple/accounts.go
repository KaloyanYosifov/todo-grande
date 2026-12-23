package apple

import (
	"context"
	"errors"
	"fmt"

	"github.com/KaloyanYosifov/auth/secretbox"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

var (
	// ErrNotConnected means the user has no stored password.
	ErrNotConnected = errors.New("icloud: not connected")
	// ErrRevoked means iCloud refused the Apple Account or the password (401).
	ErrRevoked = errors.New("icloud: the login was refused")
)

const (
	// RevokedMessage is the apple_status error text of a refused password.
	RevokedMessage = "Apple refused the app-specific password. Connect Apple Calendar again."
	// CalendarGoneMessage is the apple_status error text of a deleted app calendar.
	CalendarGoneMessage = "The Todo Grande calendar is not in iCloud. Connect Apple Calendar again."
)

// Account is the stored iCloud account of a user.
type Account struct {
	Client      *Client
	Home        string
	AppCalendar string
	// sealed names this connection. A new connection has another value.
	sealed []byte
}

// Accounts keeps the app-specific passwords sealed in apple_accounts. It never
// logs a password.
type Accounts struct {
	Pool *pgxpool.Pool
	Key  []byte
	// BaseURL is the CalDAV server.
	BaseURL string
}

// sealedFor is the associated data of the seal. It differs from the one of
// the Google token, so that neither secret opens as the other.
func sealedFor(userID string) string { return "apple:" + userID }

// Save seals the password and stores the account of the user.
func (a *Accounts) Save(ctx context.Context, tx pgx.Tx, userID, appleID, password, home, appCalendar string) error {
	sealed, err := secretbox.Seal(a.Key, []byte(password), sealedFor(userID))
	if err != nil {
		return fmt.Errorf("seal password: %w", err)
	}
	_, err = tx.Exec(ctx,
		`INSERT INTO apple_accounts (user_id, apple_id, password_sealed, home_url, app_calendar_href)
		 VALUES ($1, $2, $3, $4, $5)
		 ON CONFLICT (user_id) DO UPDATE SET apple_id = EXCLUDED.apple_id, password_sealed = EXCLUDED.password_sealed,
		     home_url = EXCLUDED.home_url, app_calendar_href = EXCLUDED.app_calendar_href`,
		userID, appleID, sealed, home, appCalendar)
	if err != nil {
		return fmt.Errorf("store account: %w", err)
	}
	return nil
}

// Load returns the account of the user. It returns ErrNotConnected with no
// password, and ErrRevoked when the user must connect again.
func (a *Accounts) Load(ctx context.Context, userID string) (*Account, error) {
	var appleID, home, appCalendar string
	var sealed []byte
	var ok bool
	err := a.Pool.QueryRow(ctx,
		`SELECT a.apple_id, a.password_sealed, a.home_url, a.app_calendar_href, s.status = 'ok'
		 FROM apple_accounts a JOIN apple_status s USING (user_id) WHERE a.user_id = $1`, userID).
		Scan(&appleID, &sealed, &home, &appCalendar, &ok)
	if errors.Is(err, pgx.ErrNoRows) || (err == nil && len(sealed) == 0) {
		return nil, ErrNotConnected
	}
	if err != nil {
		return nil, fmt.Errorf("load account: %w", err)
	}
	if !ok {
		return nil, ErrRevoked
	}
	password, err := secretbox.Open(a.Key, sealed, sealedFor(userID))
	if err != nil {
		return nil, fmt.Errorf("open password: %w", err)
	}
	client, err := NewClient(a.BaseURL, appleID, string(password))
	if err != nil {
		return nil, err
	}
	client.AppCalendar = appCalendar
	return &Account{Client: client, Home: home, AppCalendar: appCalendar, sealed: sealed}, nil
}

// Lock keeps the connection of the account until tx ends. It returns
// ErrNotConnected when the user disconnected or connected again after Load.
func (a *Accounts) Lock(ctx context.Context, tx pgx.Tx, userID string, account *Account) error {
	tag, err := tx.Exec(ctx,
		`SELECT 1 FROM apple_accounts WHERE user_id = $1 AND password_sealed = $2 FOR UPDATE`, userID, account.sealed)
	if err != nil {
		return fmt.Errorf("lock account: %w", err)
	}
	if tag.RowsAffected() == 0 {
		return ErrNotConnected
	}
	return nil
}

// SetStatus stores a status that stops the sync until the user connects
// again. It does nothing when the user connected again after Load.
func (a *Accounts) SetStatus(ctx context.Context, userID string, account *Account, status, message string) error {
	if _, err := a.Pool.Exec(ctx,
		`UPDATE apple_status s SET status = $3, error = $4 FROM apple_accounts a
		 WHERE s.user_id = $1 AND s.status = 'ok' AND a.user_id = s.user_id AND a.password_sealed = $2`,
		userID, account.sealed, status, message); err != nil {
		return fmt.Errorf("set apple status: %w", err)
	}
	return nil
}
