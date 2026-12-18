package upload

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/http"

	"github.com/KaloyanYosifov/auth/authverify"
	"github.com/KaloyanYosifov/auth/syncupload"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/KaloyanYosifov/todo-grande/api/internal/notes"
)

// checkNote runs the version rule of a note write. An edit that starts from
// an old version becomes a note_conflicts row, so that no edit is lost. A
// write that changes the body or the list replaces the links and tags of the
// note.
func checkNote(ctx context.Context, tx pgx.Tx, userID string, op syncupload.Op) (*syncupload.Result, error) {
	if op.Op == syncupload.OpDelete {
		return nil, nil
	}
	baseVersion, hasBase := intValue(op.Data["base_version"])
	delete(op.Data, "base_version")
	// The server owns the version.
	delete(op.Data, "version")

	var version int
	var listID, body string
	err := tx.QueryRow(ctx,
		`SELECT version, list_id::text, body_md FROM notes
		 WHERE id = $1 AND `+memberOf("list_id", "$2")+` FOR UPDATE`, op.ID, userID).
		Scan(&version, &listID, &body)
	switch {
	case errors.Is(err, pgx.ErrNoRows):
		// A new note, or a note that the user may not change. The write
		// rejects the second case.
		if op.Op == syncupload.OpPatch {
			return nil, nil
		}
		version = 0
	case err != nil:
		return nil, fmt.Errorf("load note: %w", err)
	}

	newBody, bodyChanged := op.Data["body_md"].(string)
	// A PUT always carries body_md. The same body is no body edit.
	if bodyChanged && version > 0 && newBody == body {
		bodyChanged = false
	}
	newList, listChanged := op.Data["list_id"].(string)
	if listChanged && version > 0 && newList == listID {
		listChanged = false
	}
	// A body edit of an existing note that does not start from its version,
	// or that gives no version, becomes a conflict copy. The copy goes to the
	// list that the note has after this write.
	if version > 0 && bodyChanged && (!hasBase || baseVersion != version) {
		conflictList := listID
		if listChanged {
			conflictList = newList
		}
		_, err := tx.Exec(ctx,
			`INSERT INTO note_conflicts (note_id, list_id, body_md, author_id) VALUES ($1, $2, $3, $4)`,
			op.ID, conflictList, newBody, userID)
		if err != nil {
			return nil, fmt.Errorf("store conflict: %w", err)
		}
		// A PATCH keeps its other fields. A PUT writes all columns, so it
		// is ignored as a whole.
		delete(op.Data, "body_md")
		if op.Op != syncupload.OpPatch || len(op.Data) == 0 {
			return &syncupload.Result{Status: syncupload.Ignored}, nil
		}
		bodyChanged = false
	}
	op.Data["version"] = version + 1

	if listChanged && version > 0 {
		// The conflict copies follow the note, so that only members of its
		// current list see and resolve them.
		if _, err := tx.Exec(ctx, `UPDATE note_conflicts SET list_id = $2 WHERE note_id = $1`, op.ID, newList); err != nil {
			return nil, fmt.Errorf("move conflicts: %w", err)
		}
	}
	if !bodyChanged && !listChanged {
		return nil, nil
	}
	if bodyChanged {
		body = newBody
	}
	if listChanged {
		listID = newList
	}
	return nil, replaceLinksAndTags(ctx, tx, op.ID, listID, body)
}

// replaceLinksAndTags stores the links and tags of body for the note. A link
// gets the id of the note with that title in the same list, if there is one.
func replaceLinksAndTags(ctx context.Context, tx pgx.Tx, noteID, listID, body string) error {
	parsed := notes.Parse(body)
	if _, err := tx.Exec(ctx, `DELETE FROM note_links WHERE note_id = $1`, noteID); err != nil {
		return fmt.Errorf("delete links: %w", err)
	}
	if _, err := tx.Exec(ctx, `DELETE FROM note_tags WHERE note_id = $1`, noteID); err != nil {
		return fmt.Errorf("delete tags: %w", err)
	}
	for _, title := range parsed.Links {
		_, err := tx.Exec(ctx,
			`INSERT INTO note_links (note_id, list_id, to_title, to_note_id)
			 VALUES ($1, $2, $3, (SELECT id FROM notes WHERE list_id = $2 AND title = $3 AND deleted_at IS NULL
			                      ORDER BY created_at LIMIT 1))`,
			noteID, listID, title)
		if err != nil {
			return fmt.Errorf("insert link: %w", err)
		}
	}
	for _, tag := range parsed.Tags {
		_, err := tx.Exec(ctx, `INSERT INTO note_tags (note_id, list_id, tag) VALUES ($1, $2, $3)`, noteID, listID, tag)
		if err != nil {
			return fmt.Errorf("insert tag: %w", err)
		}
	}
	return nil
}

// intValue reads an integer from decoded JSON.
func intValue(v any) (int, bool) {
	switch n := v.(type) {
	case json.Number:
		i, err := n.Int64()
		return int(i), err == nil
	case float64:
		return int(n), n == float64(int(n))
	case int:
		return n, true
	case int64:
		return int(n), true
	}
	return 0, false
}

// RegisterConflictRoutes mounts POST /api/notes/{id}/conflicts/{cid}/resolve
// with the body {"keep": "mine"|"theirs"}. "theirs" deletes the conflict
// copy. "mine" writes the copy as the next version of the note and deletes
// it. Only members of the note's list can call it.
func RegisterConflictRoutes(mux *http.ServeMux, requireUser func(http.Handler) http.Handler, pool *pgxpool.Pool, logger *slog.Logger) {
	mux.Handle("POST /api/notes/{id}/conflicts/{cid}/resolve", requireUser(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Keep string `json:"keep"`
		}
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<10)).Decode(&body); err != nil ||
			(body.Keep != "mine" && body.Keep != "theirs") {
			writeError(w, http.StatusBadRequest, "invalid_request")
			return
		}
		err := resolveConflict(r.Context(), pool, authverify.UserID(r.Context()), r.PathValue("id"), r.PathValue("cid"), body.Keep == "mine")
		switch {
		case errors.Is(err, errConflictNotFound):
			writeError(w, http.StatusNotFound, "not_found")
		case errors.Is(err, errForbidden):
			writeError(w, http.StatusForbidden, "forbidden")
		case err != nil:
			logger.Error("resolve note conflict", "error", err)
			writeError(w, http.StatusInternalServerError, "internal")
		default:
			w.WriteHeader(http.StatusNoContent)
		}
	})))
}

var (
	errConflictNotFound = errors.New("conflict not found")
	errForbidden        = errors.New("forbidden")
)

func writeError(w http.ResponseWriter, status int, code string) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(map[string]string{"error": code})
}

func resolveConflict(ctx context.Context, pool *pgxpool.Pool, userID, noteID, conflictID string, keepMine bool) error {
	return pgx.BeginFunc(ctx, pool, func(tx pgx.Tx) error {
		var listID, body string
		var member bool
		// The membership check uses the current list of the note, not the
		// list at the time of the edit.
		err := tx.QueryRow(ctx,
			`SELECT n.list_id::text, c.body_md,
			        EXISTS (SELECT 1 FROM list_members m WHERE m.list_id = n.list_id AND m.user_id = $3)
			 FROM note_conflicts c JOIN notes n ON n.id = c.note_id
			 WHERE c.id::text = $2 AND c.note_id::text = $1 FOR UPDATE OF c, n`,
			noteID, conflictID, userID).Scan(&listID, &body, &member)
		if errors.Is(err, pgx.ErrNoRows) {
			return errConflictNotFound
		}
		if err != nil {
			return fmt.Errorf("load conflict: %w", err)
		}
		if !member {
			return errForbidden
		}
		if keepMine {
			err := tx.QueryRow(ctx,
				`UPDATE notes SET body_md = $2, version = version + 1, updated_at = now() WHERE id = $1
				 RETURNING list_id::text`, noteID, body).Scan(&listID)
			if errors.Is(err, pgx.ErrNoRows) {
				return errConflictNotFound
			}
			if err != nil {
				return fmt.Errorf("write note: %w", err)
			}
			if err := replaceLinksAndTags(ctx, tx, noteID, listID, body); err != nil {
				return err
			}
		}
		_, err = tx.Exec(ctx, `DELETE FROM note_conflicts WHERE id = $1`, conflictID)
		return err
	})
}
