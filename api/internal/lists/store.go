// Package lists serves the list invite codes, join, leave and member removal.
package lists

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base32"
	"errors"
	"fmt"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// InviteTTL is how long a list invite code is valid.
const InviteTTL = 7 * 24 * time.Hour

var (
	ErrNotFound         = errors.New("list not found")
	ErrForbidden        = errors.New("forbidden")
	ErrInboxNotShared   = errors.New("an Inbox list cannot be shared")
	ErrInviteInvalid    = errors.New("invite code is not valid")
	ErrInviteUsed       = errors.New("invite code was already used")
	ErrInviteExpired    = errors.New("invite code expired")
	ErrOwnerCannotLeave = errors.New("the owner cannot leave the list")
	ErrMemberNotFound   = errors.New("member not found")
)

// Store keeps the list invites and members in PostgreSQL.
type Store struct {
	pool *pgxpool.Pool
}

func NewStore(pool *pgxpool.Pool) *Store {
	return &Store{pool: pool}
}

// CreateInvite makes a one-time invite code for the list. Only the owner can
// make one, and an Inbox list cannot be shared. The server stores only the
// SHA-256 of the code.
func (s *Store) CreateInvite(ctx context.Context, userID, listID string, now time.Time) (string, time.Time, error) {
	var ownerID string
	var isInbox bool
	err := s.pool.QueryRow(ctx,
		`SELECT owner_id, is_inbox FROM lists
		 WHERE id = $1 AND deleted_at IS NULL
		   AND EXISTS (SELECT 1 FROM list_members WHERE list_id = $1 AND user_id = $2)`,
		listID, userID).Scan(&ownerID, &isInbox)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", time.Time{}, ErrNotFound
	}
	if err != nil {
		return "", time.Time{}, fmt.Errorf("load list: %w", err)
	}
	if ownerID != userID {
		return "", time.Time{}, ErrForbidden
	}
	if isInbox {
		return "", time.Time{}, ErrInboxNotShared
	}

	raw := make([]byte, 16)
	if _, err := rand.Read(raw); err != nil {
		return "", time.Time{}, fmt.Errorf("random code: %w", err)
	}
	code := base32.StdEncoding.WithPadding(base32.NoPadding).EncodeToString(raw)
	expiresAt := now.Add(InviteTTL).UTC().Truncate(time.Second)
	_, err = s.pool.Exec(ctx,
		`INSERT INTO list_invites (code_hash, list_id, created_by, expires_at) VALUES ($1, $2, $3, $4)`,
		hashCode(code), listID, userID, expiresAt)
	if err != nil {
		return "", time.Time{}, fmt.Errorf("store invite: %w", err)
	}
	return code, expiresAt, nil
}

// Join uses the invite code and makes the user a member of its list. A user
// who is already a member stays a member, and the code stays unused.
func (s *Store) Join(ctx context.Context, userID, code string, now time.Time) (string, error) {
	code = normalizeCode(code)
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return "", err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var listID string
	var expiresAt time.Time
	var usedAt *time.Time
	err = tx.QueryRow(ctx,
		`SELECT i.list_id, i.expires_at, i.used_at FROM list_invites i
		 JOIN lists l ON l.id = i.list_id AND l.deleted_at IS NULL
		 WHERE i.code_hash = $1 FOR UPDATE OF i`, hashCode(code)).Scan(&listID, &expiresAt, &usedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", ErrInviteInvalid
	}
	if err != nil {
		return "", fmt.Errorf("load invite: %w", err)
	}
	switch {
	case usedAt != nil:
		return "", ErrInviteUsed
	case !now.Before(expiresAt):
		return "", ErrInviteExpired
	}

	tag, err := tx.Exec(ctx,
		`INSERT INTO list_members (list_id, user_id, role) VALUES ($1, $2, 'member')
		 ON CONFLICT (list_id, user_id) DO NOTHING`, listID, userID)
	if err != nil {
		return "", fmt.Errorf("add member: %w", err)
	}
	if tag.RowsAffected() == 0 {
		// The user is already a member. The code stays free for the person
		// it was made for.
		return listID, nil
	}
	// A task with no assignee goes to each member, so the new member needs
	// the events of the dated tasks of the list.
	if _, err := tx.Exec(ctx,
		`INSERT INTO calendar_outbox (task_id)
		 SELECT id FROM tasks WHERE list_id = $1 AND date IS NOT NULL AND assignee_id IS NULL`, listID); err != nil {
		return "", fmt.Errorf("enqueue outbox: %w", err)
	}
	if _, err := tx.Exec(ctx,
		`UPDATE list_invites SET used_at = $2 WHERE code_hash = $1`, hashCode(code), now); err != nil {
		return "", fmt.Errorf("use invite: %w", err)
	}
	if err := tx.Commit(ctx); err != nil {
		return "", err
	}
	return listID, nil
}

// RemoveMember removes targetID from the list. A member can remove only
// themself, and the owner can remove any member but cannot leave. The tasks
// of the list that were assigned to the removed user lose their assignee, and
// each dated task of the list gets an outbox row, so that the push worker
// removes the events from the calendar of the removed user.
func (s *Store) RemoveMember(ctx context.Context, actorID, listID, targetID string) error {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var actorRole string
	var listDeleted bool
	err = tx.QueryRow(ctx,
		`SELECT m.role, l.deleted_at IS NOT NULL FROM list_members m JOIN lists l ON l.id = m.list_id
		 WHERE m.list_id = $1 AND m.user_id = $2 FOR NO KEY UPDATE OF l`, listID, actorID).Scan(&actorRole, &listDeleted)
	if errors.Is(err, pgx.ErrNoRows) {
		return ErrNotFound
	}
	if err != nil {
		return fmt.Errorf("load actor role: %w", err)
	}
	switch {
	case listDeleted && actorID != targetID:
		// A member can still leave a deleted list. Other changes wait until the owner restores it.
		return ErrNotFound
	case actorID == targetID && actorRole == "owner":
		return ErrOwnerCannotLeave
	case actorID != targetID && actorRole != "owner":
		return ErrForbidden
	}

	tag, err := tx.Exec(ctx, `DELETE FROM list_members WHERE list_id = $1 AND user_id = $2`, listID, targetID)
	if err != nil {
		return fmt.Errorf("delete member: %w", err)
	}
	if tag.RowsAffected() == 0 {
		return ErrMemberNotFound
	}
	// The repeats change before the tasks, in the lock order of the repeat worker.
	// Turns that name the user stop, and the open tasks of that repeat lose their assignee.
	// Two statements, so that the second one sees the tasks of a worker that ran before the first one.
	rows, err := tx.Query(ctx,
		`UPDATE repeats SET assignee_id = NULL, turn_with_id = NULL, updated_at = now()
		 WHERE list_id = $1 AND turn_with_id IS NOT NULL AND $2 IN (assignee_id, turn_with_id)
		 RETURNING id::text`, listID, targetID)
	if err != nil {
		return fmt.Errorf("stop turns: %w", err)
	}
	stopped, err := pgx.CollectRows(rows, pgx.RowTo[string])
	if err != nil {
		return fmt.Errorf("stop turns: %w", err)
	}
	if _, err := tx.Exec(ctx,
		`UPDATE tasks SET assignee_id = NULL, updated_at = now()
		 WHERE repeat_id = ANY($1::uuid[]) AND done_at IS NULL AND assignee_id IS NOT NULL`, stopped); err != nil {
		return fmt.Errorf("clear turns: %w", err)
	}
	if _, err := tx.Exec(ctx,
		`UPDATE repeats SET assignee_id = NULL, updated_at = now() WHERE list_id = $1 AND assignee_id = $2`,
		listID, targetID); err != nil {
		return fmt.Errorf("clear repeat assignee: %w", err)
	}
	if _, err := tx.Exec(ctx,
		`UPDATE tasks SET assignee_id = NULL, updated_at = now() WHERE list_id = $1 AND assignee_id = $2`,
		listID, targetID); err != nil {
		return fmt.Errorf("clear assignee: %w", err)
	}
	if _, err := tx.Exec(ctx,
		`INSERT INTO calendar_outbox (task_id)
		 SELECT id FROM tasks WHERE list_id = $1 AND date IS NOT NULL`, listID); err != nil {
		return fmt.Errorf("enqueue outbox: %w", err)
	}
	return tx.Commit(ctx)
}

// normalizeCode accepts a code typed in lower case or with spaces and dashes.
func normalizeCode(code string) string {
	return strings.ToUpper(strings.NewReplacer(" ", "", "-", "", "\t", "", "\n", "").Replace(code))
}

func hashCode(code string) []byte {
	sum := sha256.Sum256([]byte(code))
	return sum[:]
}
