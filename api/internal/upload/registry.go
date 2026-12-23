// Package upload applies the PowerSync upload queue with the auth module
// syncupload registry and the todo-grande rules.
package upload

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"slices"
	"sync"

	"github.com/KaloyanYosifov/auth/syncupload"
	"github.com/jackc/pgx/v5"

	"github.com/KaloyanYosifov/todo-grande/api/internal/schema"
)

// memberOf is the SQL condition "the list is one of the user's lists".
func memberOf(listExpr, userParam string) string {
	return listExpr + " IN (SELECT list_id FROM list_members WHERE user_id = " + userParam + ")"
}

// Registry returns the tables that a client can write, with the todo-grande
// rules and the schema validator. All other synced tables are server-written,
// so an op on them gets unknown_table.
func Registry() syncupload.Registry {
	return syncupload.Registry{
		Tables: map[string]syncupload.Table{
			"lists": {
				Columns: syncupload.ColumnsOf(schema.List{}),
				Mode:    syncupload.ReadWrite,
				Scope: syncupload.CustomScope{
					Where: func(alias, userParam string) string { return memberOf(alias+".id", userParam) },
				},
			},
			"tasks": {
				Columns: syncupload.ColumnsOf(schema.Task{}),
				Mode:    syncupload.ReadWrite,
				Scope:   listScope(),
			},
			"notes": {
				// base_version is client-only. The rules read it and remove it.
				Columns: slices.DeleteFunc(syncupload.ColumnsOf(schema.Note{}), func(c string) bool { return c == "base_version" }),
				Mode:    syncupload.ReadWrite,
				Scope:   listScope(),
			},
			"calendars": {
				Columns: syncupload.ColumnsOf(schema.Calendar{}),
				Mode:    syncupload.PatchOnly,
				Scope:   syncupload.OwnerScope("user_id"),
			},
			"repeats": {
				// The server sets error.
				Columns: slices.DeleteFunc(syncupload.ColumnsOf(schema.Repeat{}), func(c string) bool { return c == "error" }),
				Mode:    syncupload.ReadWrite,
				Scope:   listScope(),
			},
			"user_settings": {
				Columns: syncupload.ColumnsOf(schema.UserSettings{}),
				Mode:    syncupload.PatchOnly,
				Scope:   syncupload.OwnerScope("user_id"),
			},
		},
		Rules:     Rules{},
		Validator: validator{},
	}
}

// listScope limits a task or a note to the lists of the user. A write that
// sets list_id needs membership in that list too, so that a move needs both
// lists.
func listScope() syncupload.CustomScope {
	return syncupload.CustomScope{
		Where: func(alias, userParam string) string { return memberOf(alias+".list_id", userParam) },
		Authorize: func(ctx context.Context, tx pgx.Tx, userID string, op syncupload.Op, _ map[string]any) *syncupload.Result {
			listID, ok := op.Data["list_id"].(string)
			if !ok {
				return nil
			}
			member, err := isMember(ctx, tx, listID, userID)
			if err != nil || !member {
				return reject("forbidden", "the user is not a member of the list")
			}
			return nil
		},
	}
}

func isMember(ctx context.Context, tx pgx.Tx, listID, userID string) (bool, error) {
	var ok bool
	err := tx.QueryRow(ctx,
		`SELECT EXISTS (SELECT 1 FROM list_members WHERE list_id = $1 AND user_id = $2)`, listID, userID).Scan(&ok)
	if err != nil {
		return false, fmt.Errorf("check membership: %w", err)
	}
	return ok, nil
}

var schemaValidator = sync.OnceValues(schema.NewValidator)

// validator checks the data of an op against the JSON schemas. It implements
// syncupload.Validator.
type validator struct{}

func (validator) ValidatePut(table string, data map[string]any) error {
	v, err := schemaValidator()
	if err != nil {
		return fmt.Errorf("schema validator: %w", err)
	}
	return v.ValidatePut(table, data)
}

func (validator) ValidatePatch(table string, data map[string]any) error {
	v, err := schemaValidator()
	if err != nil {
		return fmt.Errorf("schema validator: %w", err)
	}
	return v.ValidatePatch(table, data)
}

// ValidateUpload checks a whole upload body against upload.schema.json.
// Numbers stay json.Number, so that 1.0 and 1 stay different numbers.
func ValidateUpload(raw []byte) error {
	v, err := schemaValidator()
	if err != nil {
		return fmt.Errorf("schema validator: %w", err)
	}
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.UseNumber()
	var doc any
	if err := dec.Decode(&doc); err != nil {
		return err
	}
	if dec.More() {
		return errors.New("upload body has more than one JSON value")
	}
	return v.ValidateUpload(doc)
}
