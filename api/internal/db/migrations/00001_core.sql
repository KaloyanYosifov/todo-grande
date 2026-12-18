-- +goose Up
CREATE EXTENSION IF NOT EXISTS citext;

-- The auth service owns the users. This table holds one row for each user who used Todo Grande.
CREATE TABLE users (
    id         uuid PRIMARY KEY,
    email      citext NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);

-- Synced tables. Each one has a uuid id column, because PowerSync keys its
-- rows by id.

CREATE TABLE lists (
    id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    owner_id   uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    name       text NOT NULL,
    color      text,
    is_inbox   boolean NOT NULL DEFAULT false,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    deleted_at timestamptz
);

-- Each user has one personal Inbox list.
CREATE UNIQUE INDEX lists_one_inbox_idx ON lists (owner_id) WHERE is_inbox;

CREATE TABLE list_members (
    id      uuid NOT NULL UNIQUE DEFAULT gen_random_uuid(),
    list_id uuid NOT NULL REFERENCES lists (id) ON DELETE CASCADE DEFERRABLE INITIALLY DEFERRED,
    user_id uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    role    text NOT NULL CHECK (role IN ('owner', 'member')),
    PRIMARY KEY (list_id, user_id)
);

CREATE INDEX list_members_user_idx ON list_members (user_id);

CREATE TABLE profiles (
    id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id      uuid NOT NULL UNIQUE REFERENCES users (id) ON DELETE CASCADE,
    display_name text NOT NULL
);

CREATE TABLE user_settings (
    id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id    uuid NOT NULL UNIQUE REFERENCES users (id) ON DELETE CASCADE,
    time_zone  text NOT NULL DEFAULT 'UTC',
    week_start integer NOT NULL DEFAULT 1 CHECK (week_start BETWEEN 0 AND 6)
);

CREATE TABLE notes (
    id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    list_id    uuid NOT NULL REFERENCES lists (id) ON DELETE CASCADE,
    title      text NOT NULL DEFAULT '',
    body_md    text NOT NULL DEFAULT '',
    version    integer NOT NULL DEFAULT 1,
    daily_date date,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    deleted_at timestamptz
);

CREATE INDEX notes_list_idx ON notes (list_id);

CREATE TABLE tasks (
    id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    list_id      uuid NOT NULL REFERENCES lists (id) ON DELETE CASCADE,
    title        text NOT NULL,
    body_md      text,
    done_at      timestamptz,
    date         date,
    time         time,
    duration_min integer CHECK (duration_min > 0),
    reminder_min integer CHECK (reminder_min >= 0),
    assignee_id  uuid REFERENCES users (id) ON DELETE SET NULL,
    created_by   uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    note_id      uuid REFERENCES notes (id) ON DELETE SET NULL,
    sort_key     text,
    created_at   timestamptz NOT NULL DEFAULT now(),
    updated_at   timestamptz NOT NULL DEFAULT now(),
    deleted_at   timestamptz
);

CREATE INDEX tasks_list_idx ON tasks (list_id);
CREATE INDEX tasks_date_idx ON tasks (date);

CREATE TABLE note_conflicts (
    id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    note_id    uuid NOT NULL REFERENCES notes (id) ON DELETE CASCADE,
    list_id    uuid NOT NULL REFERENCES lists (id) ON DELETE CASCADE,
    body_md    text NOT NULL,
    author_id  uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    created_at timestamptz NOT NULL DEFAULT now()
);

-- The note_id keys of note_links and note_tags are deferred: the upload
-- rules write the links and tags of a new note before the note row.
CREATE TABLE note_links (
    id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    note_id    uuid NOT NULL REFERENCES notes (id) ON DELETE CASCADE DEFERRABLE INITIALLY DEFERRED,
    list_id    uuid NOT NULL REFERENCES lists (id) ON DELETE CASCADE,
    to_title   text NOT NULL,
    to_note_id uuid REFERENCES notes (id) ON DELETE SET NULL
);

CREATE INDEX note_links_note_idx ON note_links (note_id);
CREATE INDEX note_links_to_title_idx ON note_links (to_title);

CREATE TABLE note_tags (
    id      uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    note_id uuid NOT NULL REFERENCES notes (id) ON DELETE CASCADE DEFERRABLE INITIALLY DEFERRED,
    list_id uuid NOT NULL REFERENCES lists (id) ON DELETE CASCADE,
    tag     text NOT NULL,
    UNIQUE (note_id, tag)
);

CREATE TABLE calendars (
    id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id            uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    google_calendar_id text NOT NULL,
    name               text NOT NULL,
    color              text,
    shown              boolean NOT NULL DEFAULT false,
    is_app_calendar    boolean NOT NULL DEFAULT false,
    created_at         timestamptz NOT NULL DEFAULT now(),
    updated_at         timestamptz NOT NULL DEFAULT now(),
    UNIQUE (user_id, google_calendar_id)
);

CREATE TABLE calendar_events (
    id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id         uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    calendar_id     uuid NOT NULL REFERENCES calendars (id) ON DELETE CASCADE,
    google_event_id text NOT NULL,
    title           text NOT NULL DEFAULT '',
    start_at        timestamptz NOT NULL,
    end_at          timestamptz NOT NULL,
    all_day         boolean NOT NULL DEFAULT false,
    location        text,
    UNIQUE (calendar_id, google_event_id)
);

CREATE INDEX calendar_events_user_start_idx ON calendar_events (user_id, start_at);

-- task_events has no foreign key to tasks: after a task DELETE, the push
-- worker still needs the rows to delete the Google events.
CREATE TABLE task_events (
    id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    task_id         uuid NOT NULL,
    user_id         uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    google_event_id text,
    etag            text,
    status          text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'ok', 'error')),
    error           text,
    updated_at      timestamptz NOT NULL DEFAULT now(),
    UNIQUE (task_id, user_id)
);

CREATE TABLE google_status (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id        uuid NOT NULL UNIQUE REFERENCES users (id) ON DELETE CASCADE,
    status         text NOT NULL DEFAULT 'not_connected'
                   CHECK (status IN ('not_connected', 'ok', 'revoked', 'error')),
    last_synced_at timestamptz,
    error          text
);

-- Server-only tables. They are never synced.

CREATE TABLE google_accounts (
    user_id              uuid PRIMARY KEY REFERENCES users (id) ON DELETE CASCADE,
    refresh_token_sealed bytea,
    scopes               text NOT NULL DEFAULT '',
    app_calendar_id      text,
    status               text NOT NULL DEFAULT 'ok' CHECK (status IN ('ok', 'revoked'))
);

CREATE TABLE calendar_cursors (
    calendar_id uuid PRIMARY KEY REFERENCES calendars (id) ON DELETE CASCADE,
    sync_token  text NOT NULL
);

-- calendar_outbox has no foreign key to tasks, for the same reason as task_events.
CREATE TABLE calendar_outbox (
    id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    task_id         uuid NOT NULL,
    created_at      timestamptz NOT NULL DEFAULT now(),
    attempts        integer NOT NULL DEFAULT 0,
    next_attempt_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX calendar_outbox_due_idx ON calendar_outbox (next_attempt_at);

CREATE TABLE google_oauth_states (
    state         text PRIMARY KEY,
    user_id       uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    code_verifier text NOT NULL,
    expires_at    timestamptz NOT NULL
);

CREATE TABLE list_invites (
    code_hash  bytea PRIMARY KEY,
    list_id    uuid NOT NULL REFERENCES lists (id) ON DELETE CASCADE,
    created_by uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    expires_at timestamptz NOT NULL,
    used_at    timestamptz
);

-- PowerSync replicates the synced tables through the publication.

-- +goose StatementBegin
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'powersync_repl') THEN
        RAISE EXCEPTION 'role powersync_repl does not exist: create it (LOGIN, REPLICATION) before you run the migrations';
    END IF;
END
$$;
-- +goose StatementEnd

CREATE PUBLICATION powersync FOR TABLE
    lists, list_members, profiles, user_settings, tasks, notes, note_conflicts, note_links, note_tags,
    calendars, calendar_events, task_events, google_status;

GRANT SELECT ON
    lists, list_members, profiles, user_settings, tasks, notes, note_conflicts, note_links, note_tags,
    calendars, calendar_events, task_events, google_status
TO powersync_repl;

-- +goose Down
REVOKE SELECT ON
    lists, list_members, profiles, user_settings, tasks, notes, note_conflicts, note_links, note_tags,
    calendars, calendar_events, task_events, google_status
FROM powersync_repl;
DROP PUBLICATION powersync;
DROP TABLE list_invites;
DROP TABLE google_oauth_states;
DROP TABLE calendar_outbox;
DROP TABLE calendar_cursors;
DROP TABLE google_accounts;
DROP TABLE google_status;
DROP TABLE task_events;
DROP TABLE calendar_events;
DROP TABLE calendars;
DROP TABLE note_tags;
DROP TABLE note_links;
DROP TABLE note_conflicts;
DROP TABLE tasks;
DROP TABLE notes;
DROP TABLE user_settings;
DROP TABLE profiles;
DROP TABLE list_members;
DROP TABLE lists;
DROP TABLE users;
DROP EXTENSION citext;
