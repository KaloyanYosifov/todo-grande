-- +goose Up
CREATE TABLE repeats (
    id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    list_id       uuid NOT NULL REFERENCES lists (id) ON DELETE CASCADE,
    mode          text NOT NULL CHECK (mode IN ('fixed', 'after_done')),
    unit          text NOT NULL CHECK (unit IN ('day', 'week', 'month', 'year')),
    every         integer NOT NULL CHECK (every BETWEEN 1 AND 365),
    weekdays      integer CHECK (weekdays BETWEEN 1 AND 127),
    month_day     integer CHECK (month_day BETWEEN 1 AND 31),
    start_date    date NOT NULL,
    end_date      date,
    title         text NOT NULL,
    body_md       text,
    time          time,
    duration_min  integer CHECK (duration_min > 0),
    reminder_min  integer CHECK (reminder_min >= 0),
    assignee_id   uuid REFERENCES users (id) ON DELETE SET NULL,
    turn_with_id  uuid REFERENCES users (id) ON DELETE SET NULL,
    replaces_id   uuid REFERENCES repeats (id) ON DELETE SET NULL,
    replaces_from date,
    error         text,
    created_by    uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    created_at    timestamptz NOT NULL DEFAULT now(),
    updated_at    timestamptz NOT NULL DEFAULT now(),
    deleted_at    timestamptz,
    CHECK ((mode = 'fixed' AND unit = 'week') = (weekdays IS NOT NULL)),
    CHECK ((mode = 'fixed' AND unit IN ('month', 'year')) = (month_day IS NOT NULL)),
    CHECK (end_date IS NULL OR end_date >= start_date)
);

CREATE INDEX repeats_list_idx ON repeats (list_id);
CREATE INDEX repeats_replaces_idx ON repeats (replaces_id);

ALTER TABLE tasks
    ADD COLUMN repeat_id uuid REFERENCES repeats (id) ON DELETE SET NULL,
    ADD COLUMN repeat_date date;

CREATE UNIQUE INDEX tasks_repeat_date_idx ON tasks (repeat_id, repeat_date);

-- Server-only. The worker writes it, so a run does not send the repeat to
-- each device again. The key is deferred, because the upload rule writes this
-- row before the repeat.
CREATE TABLE repeat_state (
    repeat_id  uuid PRIMARY KEY REFERENCES repeats (id) ON DELETE CASCADE DEFERRABLE INITIALLY DEFERRED,
    due_at     timestamptz NOT NULL DEFAULT now(),
    attempts   integer NOT NULL DEFAULT 0,
    made_until date,
    made       integer NOT NULL DEFAULT 0,
    skipped_on date,
    -- The dates of the replaced repeat that were finished or skipped.
    skip_dates date[] NOT NULL DEFAULT '{}'
);

CREATE INDEX repeat_state_due_idx ON repeat_state (due_at);

ALTER PUBLICATION powersync ADD TABLE repeats;
GRANT SELECT ON repeats TO powersync_repl;

-- +goose Down
REVOKE SELECT ON repeats FROM powersync_repl;
ALTER PUBLICATION powersync DROP TABLE repeats;
DROP TABLE repeat_state;
DROP INDEX tasks_repeat_date_idx;
ALTER TABLE tasks DROP COLUMN repeat_date, DROP COLUMN repeat_id;
DROP TABLE repeats;
