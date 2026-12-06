package schema_test

import (
	"strings"
	"testing"

	"github.com/santhosh-tekuri/jsonschema/v6"

	"github.com/KaloyanYosifov/todo-grande/api/internal/schema"
)

const (
	recID  = "0b6f3c1e-8d2a-4c47-9a51-2f7e9d3b1a10"
	listID = "5a1d7e2c-3b4f-4e6a-8c9d-1f2e3a4b5c6d"
	userID = "9c8b7a6d-5e4f-4a3b-8c2d-1e0f9a8b7c6d"
)

func decode(t *testing.T, s string) any {
	t.Helper()
	v, err := jsonschema.UnmarshalJSON(strings.NewReader(s))
	if err != nil {
		t.Fatalf("decode %s: %v", s, err)
	}
	return v
}

func newValidator(t *testing.T) *schema.Validator {
	t.Helper()
	v, err := schema.NewValidator()
	if err != nil {
		t.Fatalf("NewValidator: %v", err)
	}
	return v
}

func TestValidatePutTask(t *testing.T) {
	v := newValidator(t)
	full := `{"id":"` + recID + `","list_id":"` + listID + `","title":"Buy tickets","body_md":null,` +
		`"done_at":null,"date":"2026-12-16","time":"16:00:00","duration_min":60,"reminder_min":30,` +
		`"assignee_id":"` + userID + `","created_by":"` + userID + `","note_id":null,"sort_key":"a0",` +
		`"created_at":"2026-12-06T10:00:00Z","updated_at":"2026-12-06T10:00:00Z","deleted_at":null}`
	if err := v.ValidatePut("tasks", decode(t, full)); err != nil {
		t.Errorf("full task rejected: %v", err)
	}

	noTitle := `{"id":"` + recID + `","list_id":"` + listID + `","created_by":"` + userID + `"}`
	err := v.ValidatePut("tasks", decode(t, noTitle))
	if err == nil || !strings.Contains(err.Error(), "title") {
		t.Errorf("task without title: got %v, want an error that names title", err)
	}
}

func TestValidatePatchNote(t *testing.T) {
	v := newValidator(t)
	if err := v.ValidatePatch("notes", decode(t, `{"body_md":"see [[Gift list]]","base_version":1}`)); err != nil {
		t.Errorf("note patch rejected: %v", err)
	}
}

func TestValidateUpload(t *testing.T) {
	v := newValidator(t)
	ok := `{"schema_version":1,"ops":[{"op":"DELETE","table":"tasks","id":"` + recID + `"}]}`
	if err := v.ValidateUpload(decode(t, ok)); err != nil {
		t.Errorf("valid upload rejected: %v", err)
	}
	for _, table := range []string{"lists", "tasks", "notes", "calendars", "user_settings"} {
		patch := `{"schema_version":1,"ops":[{"op":"PATCH","table":"` + table + `","id":"` + recID + `","data":{}}]}`
		if err := v.ValidateUpload(decode(t, patch)); err != nil {
			t.Errorf("PATCH of %s rejected: %v", table, err)
		}
	}
	if err := v.ValidateUpload(decode(t, `{"schema_version":1}`)); err == nil {
		t.Error("upload without ops accepted")
	}
}
