-- Local spike only. The passwords are dev values.
CREATE TABLE items (
  id uuid PRIMARY KEY,
  user_id text NOT NULL,
  title text NOT NULL
);

CREATE PUBLICATION powersync FOR TABLE items;

CREATE ROLE powersync_repl WITH LOGIN REPLICATION PASSWORD 'spike';
GRANT SELECT ON items TO powersync_repl;

CREATE ROLE powersync_storage WITH LOGIN PASSWORD 'spike';
CREATE DATABASE powersync_storage OWNER powersync_storage;
