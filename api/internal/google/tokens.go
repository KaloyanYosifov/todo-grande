// Package google connects a user to Google Calendar: the OAuth flow, the
// sealed refresh token and a small Calendar API client.
package google

import (
	"context"
	"errors"
	"fmt"
	"net/http"

	"github.com/KaloyanYosifov/auth/secretbox"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
	"golang.org/x/oauth2"
)

var (
	// ErrNotConnected means the user has no stored Google refresh token.
	ErrNotConnected = errors.New("google: not connected")
	// ErrRevoked means Google refused the refresh token (invalid_grant).
	ErrRevoked = errors.New("google: access was revoked")
)

// RevokedMessage is the google_status error text of a revoked token.
const RevokedMessage = "Google access was revoked. Connect Google again."

// OAuthConfig returns the OAuth client config for the endpoints. Tests and
// the e2e stack point the endpoints at the fake.
func OAuthConfig(clientID, clientSecret, authURL, tokenURL, redirectURL string) *oauth2.Config {
	return &oauth2.Config{
		ClientID:     clientID,
		ClientSecret: clientSecret,
		Endpoint:     oauth2.Endpoint{AuthURL: authURL, TokenURL: tokenURL, AuthStyle: oauth2.AuthStyleInParams},
		RedirectURL:  redirectURL,
		Scopes:       Scopes,
	}
}

// Scopes are the only scopes that the app asks for.
var Scopes = []string{
	"https://www.googleapis.com/auth/calendar.app.created",
	"https://www.googleapis.com/auth/calendar.calendarlist.readonly",
	"https://www.googleapis.com/auth/calendar.events.readonly",
}

// Execer runs a statement. Both *pgxpool.Pool and pgx.Tx are Execers.
type Execer interface {
	Exec(ctx context.Context, sql string, args ...any) (pgconn.CommandTag, error)
}

// TokenStore keeps the refresh tokens sealed in google_accounts. It never
// logs a token.
type TokenStore struct {
	Pool  *pgxpool.Pool
	Key   []byte
	OAuth *oauth2.Config
}

// Save seals the refresh token and stores it for the user with status ok.
func (s *TokenStore) Save(ctx context.Context, db Execer, userID, refreshToken, scopes string) error {
	sealed, err := secretbox.Seal(s.Key, []byte(refreshToken), userID)
	if err != nil {
		return fmt.Errorf("seal token: %w", err)
	}
	_, err = db.Exec(ctx,
		`INSERT INTO google_accounts (user_id, refresh_token_sealed, scopes, status) VALUES ($1, $2, $3, 'ok')
		 ON CONFLICT (user_id) DO UPDATE SET refresh_token_sealed = EXCLUDED.refresh_token_sealed,
		     scopes = EXCLUDED.scopes, status = 'ok'`, userID, sealed, scopes)
	if err != nil {
		return fmt.Errorf("store token: %w", err)
	}
	return nil
}

// Load returns the refresh token of the user.
func (s *TokenStore) Load(ctx context.Context, userID string) (string, error) {
	var sealed []byte
	err := s.Pool.QueryRow(ctx,
		`SELECT refresh_token_sealed FROM google_accounts WHERE user_id = $1`, userID).Scan(&sealed)
	if errors.Is(err, pgx.ErrNoRows) || (err == nil && len(sealed) == 0) {
		return "", ErrNotConnected
	}
	if err != nil {
		return "", fmt.Errorf("load token: %w", err)
	}
	plain, err := secretbox.Open(s.Key, sealed, userID)
	if err != nil {
		return "", fmt.Errorf("open token: %w", err)
	}
	return string(plain), nil
}

// MarkRevoked sets the Google status of the user to revoked.
func (s *TokenStore) MarkRevoked(ctx context.Context, userID string) error {
	if _, err := s.Pool.Exec(ctx, `UPDATE google_accounts SET status = 'revoked' WHERE user_id = $1`, userID); err != nil {
		return fmt.Errorf("mark account revoked: %w", err)
	}
	_, err := s.Pool.Exec(ctx,
		`INSERT INTO google_status (user_id, status, error) VALUES ($1, 'revoked', $2)
		 ON CONFLICT (user_id) DO UPDATE SET status = 'revoked', error = EXCLUDED.error`, userID, RevokedMessage)
	if err != nil {
		return fmt.Errorf("mark status revoked: %w", err)
	}
	return nil
}

// TokenSource returns a token source for the user. A refresh that Google
// refuses with invalid_grant marks the user revoked and returns ErrRevoked.
func (s *TokenStore) TokenSource(ctx context.Context, userID string) (oauth2.TokenSource, error) {
	refresh, err := s.Load(ctx, userID)
	if err != nil {
		return nil, err
	}
	// The refresh does not use the request context, so it gets its own limit.
	oauthCtx := context.WithValue(context.Background(), oauth2.HTTPClient, &http.Client{Timeout: requestTimeout})
	base := s.OAuth.TokenSource(oauthCtx, &oauth2.Token{RefreshToken: refresh})
	return oauth2.ReuseTokenSource(nil, &revokeWatcher{ctx: ctx, store: s, userID: userID, base: base}), nil
}

type revokeWatcher struct {
	ctx    context.Context
	store  *TokenStore
	userID string
	base   oauth2.TokenSource
}

func (w *revokeWatcher) Token() (*oauth2.Token, error) {
	tok, err := w.base.Token()
	if err == nil {
		return tok, nil
	}
	var re *oauth2.RetrieveError
	if errors.As(err, &re) && re.ErrorCode == "invalid_grant" {
		if markErr := w.store.MarkRevoked(w.ctx, w.userID); markErr != nil {
			return nil, errors.Join(ErrRevoked, markErr)
		}
		return nil, ErrRevoked
	}
	return nil, err
}
