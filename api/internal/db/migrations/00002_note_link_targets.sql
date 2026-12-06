-- +goose Up

-- note_link_target returns the note that a [[title]] link in the list points at.
CREATE FUNCTION note_link_target(p_list uuid, p_title text) RETURNS uuid
LANGUAGE sql STABLE AS $$
    SELECT id FROM notes
    WHERE list_id = p_list AND title = p_title AND deleted_at IS NULL
    ORDER BY created_at LIMIT 1
$$;

-- relink_notes keeps note_links.to_note_id current when a note gets a new
-- title or list, or when it is created or deleted.
-- +goose StatementBegin
CREATE FUNCTION relink_notes() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP <> 'INSERT' THEN
        UPDATE note_links l SET to_note_id = note_link_target(l.list_id, l.to_title)
        WHERE l.list_id = OLD.list_id AND l.to_title = OLD.title
          AND l.to_note_id IS DISTINCT FROM note_link_target(l.list_id, l.to_title);
    END IF;
    IF TG_OP <> 'DELETE' THEN
        UPDATE note_links l SET to_note_id = note_link_target(l.list_id, l.to_title)
        WHERE l.list_id = NEW.list_id AND l.to_title = NEW.title
          AND l.to_note_id IS DISTINCT FROM note_link_target(l.list_id, l.to_title);
    END IF;
    RETURN NULL;
END
$$;
-- +goose StatementEnd

CREATE TRIGGER notes_relink
    AFTER INSERT OR DELETE OR UPDATE OF title, list_id, deleted_at ON notes
    FOR EACH ROW EXECUTE FUNCTION relink_notes();

CREATE INDEX note_links_list_title_idx ON note_links (list_id, to_title);

-- +goose Down
DROP INDEX note_links_list_title_idx;
DROP TRIGGER notes_relink ON notes;
DROP FUNCTION relink_notes();
DROP FUNCTION note_link_target(uuid, text);
