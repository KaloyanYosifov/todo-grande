-- +goose Up
-- The upload PATCH of syncupload sets updated_at.
ALTER TABLE user_settings ADD COLUMN updated_at timestamptz NOT NULL DEFAULT now();

-- +goose Down
ALTER TABLE user_settings DROP COLUMN updated_at;
