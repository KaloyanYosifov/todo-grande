-- +goose Up
-- Existing rows are Google rows. For an Apple row, google_calendar_id and
-- calendar_events.google_event_id hold the CalDAV URL: installed apps read
-- these columns, so they keep their names.
ALTER TABLE calendars ADD COLUMN provider text NOT NULL DEFAULT 'google' CHECK (provider IN ('google', 'apple'));

CREATE TABLE apple_status (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id        uuid NOT NULL UNIQUE REFERENCES users (id) ON DELETE CASCADE,
    status         text NOT NULL DEFAULT 'not_connected'
                   CHECK (status IN ('not_connected', 'ok', 'revoked', 'error')),
    last_synced_at timestamptz,
    error          text
);

-- Like task_events, this table has no foreign key to tasks. The row exists
-- before the first write to iCloud, so that a retry uses the same href. A row
-- with no etag has no confirmed event yet.
CREATE TABLE apple_task_events (
    id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    task_id    uuid NOT NULL,
    user_id    uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    href       text NOT NULL,
    etag       text,
    status     text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'ok', 'error')),
    error      text,
    updated_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (task_id, user_id)
);

-- Server-only tables. They are never synced.

CREATE TABLE apple_accounts (
    user_id           uuid PRIMARY KEY REFERENCES users (id) ON DELETE CASCADE,
    apple_id          text NOT NULL,
    password_sealed   bytea,
    home_url          text NOT NULL,
    app_calendar_href text NOT NULL
);

CREATE TABLE apple_outbox (
    id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    task_id         uuid NOT NULL,
    created_at      timestamptz NOT NULL DEFAULT now(),
    attempts        integer NOT NULL DEFAULT 0,
    next_attempt_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX apple_outbox_due_idx ON apple_outbox (next_attempt_at);

-- Each changed task goes to both queues. The queues are separate, so that a
-- failure of one provider does not delay the other.
-- +goose StatementBegin
CREATE FUNCTION copy_to_apple_outbox() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO apple_outbox (task_id) SELECT DISTINCT task_id FROM new_rows;
    RETURN NULL;
END
$$;
-- +goose StatementEnd

CREATE TRIGGER calendar_outbox_copy_to_apple
    AFTER INSERT ON calendar_outbox REFERENCING NEW TABLE AS new_rows
    FOR EACH STATEMENT EXECUTE FUNCTION copy_to_apple_outbox();

ALTER PUBLICATION powersync ADD TABLE apple_status, apple_task_events;
GRANT SELECT ON apple_status, apple_task_events TO powersync_repl;

-- +goose Down
REVOKE SELECT ON apple_status, apple_task_events FROM powersync_repl;
ALTER PUBLICATION powersync DROP TABLE apple_status, apple_task_events;
DROP TRIGGER calendar_outbox_copy_to_apple ON calendar_outbox;
DROP FUNCTION copy_to_apple_outbox();
DROP TABLE apple_outbox;
DROP TABLE apple_accounts;
DROP TABLE apple_task_events;
DROP TABLE apple_status;
DELETE FROM calendars WHERE provider = 'apple';
ALTER TABLE calendars DROP COLUMN provider;
