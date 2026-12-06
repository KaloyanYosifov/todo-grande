# Todo Grande Core and Calendar Implementation Plan

**Goal:** Build Todo Grande part 1: offline-first tasks and Obsidian-style notes for two people with shared lists, and a two-way Google Calendar sync, on iOS, macOS and the web.

**Architecture:** One Flutter app (iOS, macOS, web) keeps all data in a local PowerSync database and reads it with drift. A Go api (auth, invites and upload from go-shares) checks list membership on each write and runs the Google Calendar sync (outbox push and sync-token poll). PostgreSQL is the source of truth, and a self-hosted PowerSync service streams to each device the rows that its user may see (Sync Streams). The UI uses generic `Tg*` components that ask the active theme kit (`TgKit`) to build them. `PaperKit` (the money-tracker look) is the only kit now, and the app root picks the kit.

**Tech Stack:** Flutter 3.47.9 (Dart ^3.13), `powersync` 2.6.x, `drift` 2.x with `drift_sqlite_async` 0.3.x, go_router, flutter_secure_storage; Go 1.26, go-shares v0.1.0, pgx v5, goose v3, golang.org/x/oauth2; PostgreSQL 17; PowerSync service 1.29.1 (Sync Streams, `edition: 3`); nginx-unprivileged; Docker Compose; Flutter `integration_test`; Playwright.

---

## Context

- The repo is empty. It copies patterns from two sibling repos:
  - From my-player (`home/my-player`): the Flutter layout, the theme tokens in `app/lib/ui/theme/tokens.dart`, the `AppScope` InheritedWidget, conditional imports for platform stores, `integration_test` with an in-memory store and a `GatewayForwarder`, and Playwright with Flutter semantics.
  - From money-tracker (`scayle/money-tracker`): the Go api shape, goose migrations, the JSON Schema generator, the PowerSync Compose setup, the nginx web image with CSP, the sync status label (`app/src/sync/syncState.ts`) and the e2e stack on separate ports.
- go-shares `v0.1.0` must exist first (`docs/plans/2026-12-06-go-shares-v0.1-plan.md` in go-shares). Until then, use `go work` with a local go-shares checkout.
- Deploy is a separate plan: `docs/plans/2026-12-06-todo-grande-plan.md` in home-infrastructure. This plan builds and pushes the images it needs.
- PowerSync facts (checked 2026-12-06):
  - Use the package `powersync` 2.6.x. `powersync_core` and `powersync_sqlcipher` are discontinued.
  - Flutter web support is beta. Run `dart run powersync:setup_web` after each SDK upgrade.
  - Sync Rules are deprecated, so use Sync Streams with `auth.user_id()`.
  - The publication must have the name `powersync`.
  - `uploadData` must return normally for a write that the server will never accept. A thrown error stops the queue.
- Product rules from the design:
  - A list is the unit of sharing. Each user has one personal Inbox list.
  - The task record is the source of truth. A note line `- [ ] title ^t-<id>` links to a task.
  - Note edits carry a version. An edit that starts from an old version becomes a conflict copy, and no edit is lost.
  - A dated task goes to the assignee's Google calendar. With no assignee, it goes to each list member with Google connected.
  - Google edits flow back. The newer change wins.
  - A deleted Google event removes the task's date and keeps the task.
  - The Google API cannot tell a deleted event from an event that someone moved to another calendar, so both remove the date.
  - Google and the app both send reminders.
- Spike result (Task 1, see `docs/powersync-notes.md` after Task 2):
  - macOS and iOS work fully.
  - On web, sync, writes and the local data after a reload with the server unreachable all work.
  - A reload with the browser itself offline cannot open the page, because Flutter 3.47 ships no caching service worker. The user accepted this limit: the web app needs the network to open, then it works offline. Do not add a service worker.
  - The web e2e tests (Task 27) use `context.setOffline(true)` only after the page is open, and never reload while offline.
- On this machine, Docker runs through Colima. The Go tests that use testcontainers need `DOCKER_HOST=unix://$HOME/.colima/default/docker.sock` and `TESTCONTAINERS_DOCKER_SOCKET_OVERRIDE=/var/run/docker.sock`. Set these variables only in the test commands, not in a repo file.
- Hostnames: `todo.kyosifov.com` (web and api) and `todo-sync.kyosifov.com` (PowerSync).
- Commit after each task.

## Repo layout

| Path | Contents |
|---|---|
| `api/` | Go module `github.com/KaloyanYosifov/todo-grande/api` |
| `api/cmd/tgapi/` | `serve`, `migrate`, `admin` subcommands |
| `api/cmd/fakegoogle/` | Fake Google OAuth and Calendar server for tests and the e2e stack |
| `api/internal/config/` | Env config |
| `api/internal/db/` | Pool, goose migrations (after `sharesdb.Migrate`) |
| `api/internal/schema/` | Generated Go types, embedded JSON Schemas, validator |
| `api/internal/httpserver/` | Mux, middleware, metrics |
| `api/internal/accounts/` | Invite hook: Inbox list, settings, profile |
| `api/internal/lists/` | List invite codes, join, leave, remove member |
| `api/internal/upload/` | syncupload registry and rules (membership, notes versions, calendar outbox) |
| `api/internal/notes/` | Parse `[[links]]`, `#tags` and task lines from markdown |
| `api/internal/google/` | OAuth connect, token store, Calendar API client |
| `api/internal/calendar/` | Outbox worker, poller, conflict rules |
| `schema/` | JSON Schemas, `version.json`, `scripts/generate.mjs` |
| `sync/sync-config.yaml` | PowerSync Sync Streams |
| `app/` | Flutter app |
| `deploy/compose/` | Dev stack and e2e stack |
| `deploy/docker/` | `api.Dockerfile`, `powersync.Dockerfile`, `web.Dockerfile`, `web-nginx.conf.template` |
| `e2e/` | Playwright web tests and cross-user scenarios |
| `docs/` | Plans and `google-smoke-test.md` |

## Data model

Synced tables:
- `lists(id, owner_id, name, color, is_inbox, created_at, updated_at, deleted_at)`.
- `list_members(list_id, user_id, role)`: role is `owner` or `member`.
- `profiles(user_id, display_name)`.
- `user_settings(user_id, time_zone, week_start)`.
- `tasks(id, list_id, title, body_md, done_at, date, time, duration_min, reminder_min, assignee_id, created_by, note_id, sort_key, created_at, updated_at, deleted_at)`.
- `notes(id, list_id, title, body_md, version, daily_date, created_at, updated_at, deleted_at)`.
- `note_conflicts(id, note_id, list_id, body_md, author_id, created_at)`.
- `note_links(note_id, list_id, to_title, to_note_id)`.
- `note_tags(note_id, list_id, tag)`.
- `calendars(id, user_id, google_calendar_id, name, color, shown, is_app_calendar)`.
- `calendar_events(id, user_id, calendar_id, google_event_id, title, start_at, end_at, all_day, location)`.
- `task_events(task_id, user_id, google_event_id, etag, status, error, updated_at)`.
- `google_status(user_id, status, last_synced_at, error)`.

Server-only tables, never synced:
- `google_accounts(user_id, refresh_token_sealed, scopes, app_calendar_id, status)`.
- `calendar_cursors(calendar_id, sync_token)`.
- `calendar_outbox(id, task_id, created_at, attempts, next_attempt_at)`.
- `google_oauth_states(state, user_id, code_verifier, expires_at)`.
- `list_invites(code_hash, list_id, created_by, expires_at, used_at)`.

Write rules:
- The client writes `lists`, `tasks` and `notes`, and the `shown` field of `calendars`.
- All other synced tables are server-written, and the upload rejects writes to them.
- Every task and note write needs membership in its list. A move needs membership in both lists.

## Phase 0: Spike

### Task 1: PowerSync and drift spike on web, iOS and macOS

**Files:**
- Create: `spike/README.md`, `spike/app/` (a throwaway Flutter app), `spike/compose.yml`, `spike/sync-config.yaml`, `spike/powersync.yaml`, `spike/init.sql`, `spike/tokenserver/main.go`
- Type: both

This task answers one question: does `powersync` 2.6.x with `drift_sqlite_async` work on Flutter web, the iOS simulator and macOS against a self-hosted service with Sync Streams? Delete `spike/` at the end of Task 2, after you record the result.

- [ ] **Step 1: Backend**

In `spike/compose.yml`, start:
- `postgres:17` with `wal_level=logical` and `init.sql`. The script creates the table `items(id uuid PK, user_id text, title text)`, `PUBLICATION powersync FOR TABLE items`, and the roles `powersync_repl` (REPLICATION) and `powersync_storage`.
- `journeyapps/powersync-service:1.29.1` with a stream `my_items: SELECT * FROM items WHERE user_id = auth.user_id()`, `auto_subscribe: true`, `edition: 3`.
- `tokenserver/main.go`, about 60 lines of Go that serve a JWKS and `GET /token?user=u1`, which returns a JWT with audience `spike`.

- [ ] **Step 2: Flutter app**

In `spike/app`:
1. Add `powersync`, `drift`, `drift_sqlite_async`, `drift_dev`, `build_runner` and `http`.
2. Run `dart run powersync:setup_web`.
3. Define the PowerSync schema for `items` and a drift table with `tableName` `items`. Do not call `createAll`.
4. The connector fetches a token from the token server. `uploadData` writes rows with direct SQL to Postgres through a tiny endpoint on the token server.
5. One screen lists items with a drift `watch()` and has an Add button.

- [ ] **Step 3: Check each platform**

Run: `cd spike/app && flutter run -d chrome`, then `flutter run -d macos`, then `flutter run -d "iPhone 17e"`
Expected, on each platform:
- An insert in Postgres (`psql ... -c "insert into items ..."`) shows in the list within 3 s.
- Add on the device makes a row in Postgres.
- On web, a reload offline still shows the items.

- [ ] **Step 4: Record the result**

In `spike/README.md`, write per platform: works or fails, the versions used, the web files that `setup_web` made, and the CSP needs (for example `wasm-unsafe-eval`, `worker-src 'self' blob:`).

If any platform fails, stop and report to the user before Task 2.

## Phase 1: Repo, schema and api

### Task 2: Repo scaffold

**Files:**
- Create: `README.md`, `Makefile`, `.gitignore`, `.editorconfig`, `.github/workflows/ci.yml`
- Delete: `spike/`; first copy its findings into `docs/powersync-notes.md`
- Type: both

- [ ] **Step 1: Makefile targets**

Write the targets now as calls to the scripts and folders of later tasks:
- `generate` and `check-generated` (Task 3)
- `test-api` (`go -C api test ./...`)
- `test-app` (`cd app && flutter analyze && flutter test`)
- `test` (both)
- `stack-up` and `stack-down` (Task 11)
- `e2e-stack-up` and `e2e-stack-down` (Task 11)
- `e2e-web` (Task 27)
- `e2e-macos` and `e2e-ios` (Task 26)
- `generate-app` (`cd app && dart run build_runner build --delete-conflicting-outputs`)

- [ ] **Step 2: README**

Copy the structure of the money-tracker README: parts of the repo, commands table, requirements (Flutter 3.47.9, Go 1.26, Node 24, Docker, Xcode). Add `GOPRIVATE=github.com/KaloyanYosifov/*`.

- [ ] **Step 3: CI**

Copy my-player `.github/workflows/ci.yml`: actions pinned by SHA, `permissions: contents: read`, `persist-credentials: false`. Use two jobs:
- `app`: `subosito/flutter-action` with 3.47.9, then `make test-app`.
- `api`: `actions/setup-go` with 1.26, `GOPRIVATE` and the `GO_SHARES_TOKEN` git config, then `make check-generated test-api`.

- [ ] **Step 4: Verify**

Run: `make -n test`
Expected: the Make program prints the commands with no "No rule" error.

### Task 3: JSON Schemas and the generator (Go and Dart)

**Files:**
- Create: `schema/*.schema.json` (one per synced table in the data model), `schema/upload.schema.json`, `schema/version.json`, `schema/scripts/generate.mjs`, `schema/package.json`
- Create (generated): `api/internal/schema/types_gen.go`, `api/internal/schema/json/*.json`, `app/lib/data/generated/schema.g.dart`
- Create: `api/internal/schema/validate.go`, `api/internal/schema/validate_test.go`
- Type: both

- [ ] **Step 1: Write the schemas**

One schema for each synced table, with `title` equal to the Go type name (`Task`, `Note`, `List`, ...), `type: object`, every column with its JSON type and format (`uuid`, `date`, `time`, `date-time`), and `required` for non-null columns. Notes also accept the client-only field `base_version` (integer). Copy `upload.schema.json` and `version.json` from money-tracker. Set `schemaVersion` and `minSupportedSchemaVersion` to 1.

- [ ] **Step 2: Write the generator**

Copy money-tracker `schema/scripts/generate.mjs`. Remove the TypeScript output. Keep the Go output (go-jsonschema v0.24.1) and the copy of the schemas to `api/internal/schema/json/`.

Add a Dart output: `app/lib/data/generated/schema.g.dart`. It holds:
1. A PowerSync `Schema` constant with one `Table` for each synced table. Map the column types: string, uuid, date, time and date-time to `Column.text`; integer and boolean to `Column.integer`; number to `Column.real`.
2. One drift `Table` class for each table, with `tableName` set to the table name and `id` as the primary key.
3. Constants `kSchemaVersion` and `kMinSupportedSchemaVersion`.

- [ ] **Step 3: Validator test**

In `validate_test.go`:
- `TestValidatePutTask` accepts a full task and rejects a task with no `title`.
- `TestValidatePatchNote` accepts `{body_md, base_version}`.
- `TestValidateUpload` rejects a body with no `ops`.

- [ ] **Step 4: Validator**

Copy money-tracker `schema/validate.go`. Its table-to-schema map lists the todo-grande tables.

- [ ] **Step 5: Run**

Run: `make generate && go -C api test ./internal/schema && make check-generated`
Expected: `ok` and no diff.

### Task 4: api skeleton with go-shares auth

**Files:**
- Create: `api/go.mod`, `api/cmd/tgapi/main.go`, `api/cmd/tgapi/admin.go`, `api/internal/config/config.go`, `api/internal/config/config_test.go`, `api/internal/db/db.go`, `api/internal/db/migrate.go`, `api/internal/httpserver/server.go`, `api/internal/httpserver/server_test.go`, `api/internal/httpserver/metrics.go`, `api/internal/testutil/pg.go`
- Type: backend

- [ ] **Step 1: Write the failing tests**

- `config_test.go`, `TestLoadRequiresGoogle`: `Load` with no `GOOGLE_CLIENT_ID` returns an error that names it.
- `config_test.go`, `TestLoadDefaults`: `GOOGLE_POLL_INTERVAL` defaults to 3m, the Google endpoints default to the real Google URLs, and `LISTEN_ADDR` defaults to `:8080`.
- `server_test.go`, `TestHealthz`: `GET /healthz` returns 200.
- `server_test.go`, `TestJWKS`: `GET /api/.well-known/jwks.json` returns a key set with one key.
- `server_test.go`, `TestAccessTokenAudiences`: a token from `auth.Tokens` with the todo-grande config has the audiences `tg-api` and `tg-powersync`.

- [ ] **Step 2: Run to see them fail**

Run: `go -C api test ./internal/config ./internal/httpserver`
Expected: FAIL.

- [ ] **Step 3: Implement**

**Config.** Copy money-tracker `config/config.go` and keep `DATABASE_URL`, `PUBLIC_URL`, `JWT_ISSUER`, `JWT_PRIVATE_KEY_PEM`, `TOTP_ENC_KEY`, `COOKIE_SECURE`, `DISABLE_TOTP`, `TRUSTED_PROXY_CIDRS`, `CORS_ORIGINS` and `LISTEN_ADDR`. Add:
- `SECRETBOX_KEY` (base64 of 32 bytes)
- `GOOGLE_CLIENT_ID` and `GOOGLE_CLIENT_SECRET`
- `GOOGLE_AUTH_URL`, `GOOGLE_TOKEN_URL` and `GOOGLE_API_BASE`, with the real Google defaults (the e2e stack points them at fakegoogle)
- `GOOGLE_POLL_INTERVAL`

**Migrations.** `db.Migrate` first calls go-shares `sharesdb.Migrate`, then runs this repo's goose migrations with the goose table `tg_db_version`.

**Server.** It mounts:
- go-shares auth handlers, with `Config{RefreshCookieName: "tg_refresh", CSRFValue: "todo-grande", TOTPIssuer: "Todo Grande", Audiences{API: "tg-api", Sync: "tg-powersync", MFA: "tg-mfa"}}` and `ClientIP` from go-shares `httpx`
- `/healthz`
- `/metrics`, with the Prometheus counters `todo_upload_rejects_total{code}`, `todo_google_sync_failures_total{kind}` and `todo_google_pushes_total`

**main.go.** It has `serve`, `migrate` and `admin` like money-tracker `cmd/mtapi`. `admin invite <email> <display name>` makes an invite with `meta {"display_name": ...}` and prints `PUBLIC_URL + "/#/invite?token=..."`.

**testutil.** `StartPostgres` uses go-shares `pgtest` with `db.Migrate`.

- [ ] **Step 4: Run**

Run: `go -C api test ./...`
Expected: `ok` for each package.

### Task 5: Core migration and publication

**Files:**
- Create: `api/internal/db/migrations/00001_core.sql`, `api/internal/db/migrate_test.go`
- Type: backend

- [ ] **Step 1: Write the failing test**

`TestCoreTablesAndPublication`: after `db.Migrate`, every table in the data model exists, and the publication `powersync` includes exactly the synced tables and no server-only table.

`TestListMembersFKDeferred`: in one transaction, insert a `list_members` row before its `lists` row, then commit with no error.

- [ ] **Step 2: Run to see it fail**

Run: `go -C api test ./internal/db`
Expected: FAIL.

- [ ] **Step 3: Write the migration**

**Tables.** Create all tables of the data model:
- uuid primary keys with `gen_random_uuid()`, and `created_at` and `updated_at` with `now()` defaults.
- `tasks.date` is `date`, `tasks.time` is `time`, and `notes.version` is `int NOT NULL DEFAULT 1`.
- `list_members` has the primary key `(list_id, user_id)`. Its foreign key to `lists` is `DEFERRABLE INITIALLY DEFERRED`.
- The foreign keys of `tasks.list_id` and `notes.list_id` point to `lists`. `tasks.note_id` uses `ON DELETE SET NULL`.

**Indexes.** Add indexes on `list_members(user_id)`, `tasks(list_id)`, `tasks(date)`, `notes(list_id)`, `note_links(to_title)` and `calendar_events(user_id, start_at)`.

**Publication.** Require the `powersync_repl` role in the same way as money-tracker `00003_sync_access.sql`. Create `PUBLICATION powersync` for the synced tables only, and grant SELECT on them to `powersync_repl`.

- [ ] **Step 4: Run**

Run: `go -C api test ./internal/db`
Expected: `ok`.

### Task 6: Invite hook: Inbox list, settings and profile

**Files:**
- Create: `api/internal/accounts/accounts.go`, `api/internal/accounts/accounts_test.go`
- Modify: `api/internal/httpserver/server.go`
- Type: backend

- [ ] **Step 1: Write the failing test**

`TestOnInviteConfirmed` calls `accounts.OnInviteConfirmed` in a transaction with an invite whose meta has `display_name: "Kalo"`. Assert:
- one list with `is_inbox = true`, name `Inbox` and owner the user
- one `list_members` row with role `owner`
- `user_settings` with `time_zone = 'UTC'` and `week_start = 1`
- `profiles.display_name = 'Kalo'`
- one `google_status` row with status `not_connected`

`TestOnInviteConfirmedNoName` uses the part of the email before `@` as the display name.

- [ ] **Step 2: Run to see it fail**

Run: `go -C api test ./internal/accounts`
Expected: FAIL.

- [ ] **Step 3: Implement and wire**

Implement the hook with the signature that go-shares `auth.Deps.OnInviteConfirmed` expects. Set it in `server.go`.

- [ ] **Step 4: Run**

Run: `go -C api test ./internal/accounts ./internal/httpserver`
Expected: `ok`.

### Task 7: List invites, join, leave and remove

**Files:**
- Create: `api/internal/lists/handlers.go`, `api/internal/lists/store.go`, `api/internal/lists/handlers_test.go`
- Modify: `api/internal/db/migrations/00001_core.sql` (no change if `list_invites` already exists), `api/internal/httpserver/server.go`
- Type: backend

The routes are behind `RequireUser`:
- `POST /api/lists/{id}/invites` returns `{code, expires_at}`.
- `POST /api/lists/join` with `{code}` returns `{list_id}`.
- `DELETE /api/lists/{id}/members/{userId}`.

- [ ] **Step 1: Write the failing tests**

- `TestCreateInviteOwnerOnly`: a member who is not the owner gets 403 `forbidden`.
- `TestCreateInviteInboxRefused`: an invite for an Inbox list gets 400 `inbox_not_shareable`.
- `TestJoin`: a second user joins with the code, gets a `list_members` row with role `member`, and a second use of the same code gets 410 `invite_used`.
- `TestJoinExpired`: a code older than 7 days gets 410 `invite_expired`.
- `TestLeave`: a member removes themself and gets 204.
- `TestOwnerRemovesMember`: the owner removes a member and gets 204.
- `TestMemberCannotRemoveOther`: gets 403.
- `TestOwnerCannotLeave`: gets 400 `owner_cannot_leave`.

On every removal, assert that tasks of that list assigned to the removed user now have `assignee_id` NULL.

- [ ] **Step 2: Run to see them fail**

Run: `go -C api test ./internal/lists`
Expected: FAIL.

- [ ] **Step 3: Implement**

Codes are 16 random bytes, base32. The server stores only `sha256(code)`, the same as the go-shares invite tokens. The rate limit uses the go-shares `IPLimiter`. Each removal also adds a `calendar_outbox` row for each task of the list that has a date, so that the push worker (Task 15) removes the events from the removed user's calendar.

- [ ] **Step 4: Run**

Run: `go -C api test ./internal/lists`
Expected: `ok`.

### Task 8: Markdown parser for notes (server)

**Files:**
- Create: `api/internal/notes/parse.go`, `api/internal/notes/parse_test.go`
- Type: backend

- [ ] **Step 1: Write the failing tests**

`TestParse` is a table test over `Parse(body string) Parsed`, where `Parsed{Links []string; Tags []string; TaskIDs []string}`. Cases:
1. `"see [[Trip to Plovdiv]] and [[Gift list]]"` gives links `["Trip to Plovdiv","Gift list"]`.
2. `"#travel #travel and #home-2"` gives tags `["travel","home-2"]`, without duplicates.
3. `"# Heading"` gives no tag.
4. `` "`#code`" `` (inline code) gives no tag.
5. `"- [ ] Buy tickets ^t-8f2c..."` gives task id `"8f2c..."`.
6. `"[[ ]]"` gives no link.
7. A link inside a fenced code block gives no link.

- [ ] **Step 2: Run to see it fail**

Run: `go -C api test ./internal/notes`
Expected: FAIL.

- [ ] **Step 3: Implement**

A line scanner. It skips fenced code blocks and inline code spans. It reads links with `\[\[([^\]\n]+)\]\]` (trimmed, non-empty), tags with `(^|\s)#([\p{L}\p{N}_-]+)`, and task lines with `^\s*- \[( |x)\] .* \^t-([0-9a-f-]{36})\s*$`.

- [ ] **Step 4: Run**

Run: `go -C api test ./internal/notes`
Expected: `ok`.

### Task 9: Upload registry and rules

**Files:**
- Create: `api/internal/upload/registry.go`, `api/internal/upload/rules.go`, `api/internal/upload/notes.go`, `api/internal/upload/outbox.go`, `api/internal/upload/upload_test.go`
- Modify: `api/internal/httpserver/server.go`
- Type: backend

The route is `POST /api/sync/upload`, behind `RequireUser`. It uses go-shares `syncupload.NewUploadHandler`.

- [ ] **Step 1: Write the failing tests**

All tests in `upload_test.go` use two users A and B. A owns Inbox A and a shared list S, B is a member of S, and B owns Inbox B.

1. `TestTaskInOwnList`: A writes a task in Inbox A with PUT, PATCH and DELETE, and each op is Applied.
2. `TestTaskInSharedList`: B writes a task in S and the op is Applied. A reads it from the DB.
3. `TestTaskInForeignList`: B writes a task in Inbox A and gets `forbidden`.
4. `TestTaskMoveNeedsBothLists`: B moves a task from S to Inbox A and gets `forbidden`.
5. `TestAssigneeMustBeMember`: a task in Inbox B with assignee A gets `invalid_assignee`.
6. `TestCreateList`: A creates a new list with PUT. A's `list_members` row exists with role `owner`. B cannot PATCH that list and gets `forbidden`.
7. `TestInboxRules`: a DELETE of an Inbox list gets `inbox_protected`, and a PATCH of `is_inbox` gets `forbidden_field`.
8. `TestListDeleteOwnerOnly`: B deletes S and gets `forbidden`.
9. `TestServerTablesRejected`: writes to `list_members`, `note_conflicts`, `task_events`, `calendar_events`, `google_status` and `profiles` get `unknown_table`.
10. `TestCalendarShownOnly`: A PATCHes `shown` on A's calendar and the op is Applied. A PATCH of `name` gets `forbidden_field`. A PATCH of B's calendar gets `forbidden`.
11. `TestNoteVersionMatch`: a PATCH with `base_version = 1` on a version-1 note is Applied. The note now has version 2, `body_md` is the new text, and `base_version` is not stored. `note_links` and `note_tags` match the new body.
12. `TestNoteVersionConflict`: a PATCH with `base_version = 1` on a version-2 note is Ignored. The note keeps its version-2 text, and one `note_conflicts` row holds the incoming text, the author and the list_id.
13. `TestNotePutNew`: a PUT of a new note gets version 1, and its links and tags are stored.
14. `TestTaskWriteEnqueuesOutbox`: each task PUT, PATCH and DELETE adds one `calendar_outbox` row for that task.

- [ ] **Step 2: Run to see them fail**

Run: `go -C api test ./internal/upload`
Expected: FAIL.

- [ ] **Step 3: Registry**

`registry.go` builds the `syncupload.Registry` with the columns from the generated types and the go-shares `syncupload.ColumnsOf`:
- `lists`: `ReadWrite`, `CustomScope` where `Where` is `<alias>.id IN (SELECT list_id FROM list_members WHERE user_id = <user>)`.
- `tasks` and `notes`: `ReadWrite`, `CustomScope` where `Where` is `<alias>.list_id IN (SELECT list_id FROM list_members WHERE user_id = <user>)`. `Authorize` checks membership in the new `list_id` from `op.Data` when it is present.
- `calendars`: `PatchOnly`, `OwnerScope("user_id")`.

- [ ] **Step 4: Rules**

`rules.go` implements `Rules.Check`:
- **lists:**
  - A PUT of a new id needs `owner_id` equal to the user, and inserts the owner's `list_members` row in the same transaction.
  - A DELETE needs role `owner` and `is_inbox = false`.
  - A PATCH of `is_inbox` or `owner_id` is `forbidden_field`.
- **tasks:** a non-null `assignee_id` must be a member of the task's list, or the op gets `invalid_assignee`. Every op calls `enqueueOutbox(tx, taskID)` from `outbox.go`.
- **notes** (`notes.go`):
  1. Read and remove `base_version` from `op.Data`.
  2. For a PATCH, lock the row (`SELECT version ... FOR UPDATE`). If `base_version` does not equal the version, insert a `note_conflicts` row and return Ignored.
  3. Otherwise set `version` to the version + 1.
  4. If `body_md` changed, run `notes.Parse` and replace the note's `note_links` (resolve `to_note_id` by title in the same list) and `note_tags`.
  5. A PUT of a new id gets version 1.
- **calendars:** a PATCH may change only `shown`.

`MapPgError` returns nil.

- [ ] **Step 5: Wire and run**

In `server.go`, mount the handler with `HandlerConfig{MinSchemaVersion: schema.MinSupportedSchemaVersion, ValidateUpload: <validator>}`. Count rejects in `todo_upload_rejects_total`.

Run: `go -C api test ./internal/upload`
Expected: `ok`.

### Task 10: Sync Streams config

**Files:**
- Create: `sync/sync-config.yaml`, `api/internal/upload/streams_test.go`
- Type: backend

- [ ] **Step 1: Write the streams**

Set `config: edition: 3`. Every stream has `auto_subscribe: true`.

Streams by user (`WHERE user_id = auth.user_id()`): `my_settings` (user_settings), `my_calendars`, `my_calendar_events`, `my_task_events`, `my_google_status`.

Streams by list membership (`WHERE <col> IN (SELECT list_id FROM list_members WHERE user_id = auth.user_id())`):
- `my_lists` (lists, by `id`)
- `my_list_members`, `my_tasks`, `my_notes`, `my_note_conflicts`, `my_note_links`, `my_note_tags` (by `list_id`)
- `my_profiles`: `SELECT * FROM profiles WHERE user_id IN (SELECT user_id FROM list_members WHERE list_id IN (SELECT list_id FROM list_members WHERE user_id = auth.user_id()))`

- [ ] **Step 2: Guard test**

`TestStreamsCoverPublication` reads `sync/sync-config.yaml` and the publication from a migrated test DB. It asserts that each published table appears in exactly one stream and that no server-only table appears.

- [ ] **Step 3: Run**

Run: `go -C api test ./internal/upload -run Streams`
Expected: `ok`.

### Task 11: Docker images and the Compose stacks

**Files:**
- Create: `deploy/docker/api.Dockerfile`, `deploy/docker/powersync.Dockerfile`, `deploy/docker/web.Dockerfile`, `deploy/docker/web-nginx.conf.template`
- Create: `deploy/compose/docker-compose.yml`, `deploy/compose/docker-compose.e2e.yml`, `deploy/compose/postgres-init.sql`, `deploy/compose/powersync.yaml`, `deploy/compose/dev.env.example`
- Create: `scripts/seed-dev-users.sh`
- Type: both

- [ ] **Step 1: Dockerfiles**

- **api.Dockerfile:** copy money-tracker's api Dockerfile, with distroless, uid 65532 and the BuildKit secret `gh_token` for the private go-shares module (the same as the money-tracker plan, Task 7). It builds `tgapi` and `fakegoogle`. The final stage holds only `tgapi`. A second target `fakegoogle` holds only that binary.
- **powersync.Dockerfile:** `FROM journeyapps/powersync-service:1.29.1`, and copy `sync/sync-config.yaml` to `/config/sync-config.yaml`.
- **web.Dockerfile:** copy the my-player gateway build stage (`flutter build web --release --no-web-resources-cdn`), with `dart run powersync:setup_web` before the build. Then use nginx-unprivileged with the template.

- [ ] **Step 2: nginx template**

Copy money-tracker `deploy/docker/web-nginx.conf.template`:
- Proxy `/api/` to `${API_UPSTREAM}`.
- Serve `/config.json` from the env: `{"apiUrl":"","powersyncUrl":"${POWERSYNC_URL}"}`.
- Use a CSP with `default-src 'self'`, `script-src 'self' 'wasm-unsafe-eval'`, `worker-src 'self' blob:`, `connect-src 'self' ${POWERSYNC_URL} ${POWERSYNC_WS_URL}`, `img-src 'self' data:`, `style-src 'self' 'unsafe-inline'` and `frame-ancestors 'none'`.

Add the CSP needs that Task 1 recorded.

- [ ] **Step 3: Compose dev stack**

The project name is `todo-grande`. Services:
- `postgres:17` with `wal_level=logical`. The init script makes `powersync_repl` and `powersync_storage`, and the database `powersync_storage`.
- `migrate`
- `api`: port 18080, `env_file dev.env`
- `fakegoogle`: port 18099
- `powersync`: port 18081, JWKS `http://api:8080/api/.well-known/jwks.json`, audience `tg-powersync`, sync config path
- `web`: port 18088

In `dev.env.example`:
- `GOOGLE_AUTH_URL`, `GOOGLE_TOKEN_URL` and `GOOGLE_API_BASE` point at `http://localhost:18099`, so that the browser redirect works.
- The api reaches fakegoogle at `http://fakegoogle:8099`. The fake server returns the redirect with the public host.

`scripts/seed-dev-users.sh` makes `you@example.com` and `partner@example.com` (password `devpassword`, TOTP off) through `tgapi admin` and the invite API, plus one shared list "Us".

- [ ] **Step 4: e2e stack**

`docker-compose.e2e.yml` with project `todo-grande-e2e`. Use the dev ports + 10000 (api 28080, powersync 28081, fakegoogle 28099, web 28088), `DISABLE_TOTP=false` and `GOOGLE_POLL_INTERVAL=2s`.

- [ ] **Step 5: Verify**

Run: `make stack-up && curl -s localhost:18080/healthz && curl -s localhost:18088/config.json && make stack-down`
Expected: the health body, then the JSON config.

## Phase 2: Google Calendar on the server

### Task 12: Fake Google server

**Files:**
- Create: `api/cmd/fakegoogle/main.go`, `api/internal/google/fake/fake.go`, `api/internal/google/fake/fake_test.go`
- Type: backend

The fake is used by the Go tests (as `httptest.Server`) and by the e2e stack (as a binary).

- [ ] **Step 1: Write the failing tests**

`fake_test.go`:
1. `TestAuthAndToken`: `GET /o/oauth2/v2/auth` with `redirect_uri` and `state` redirects 302 to `redirect_uri?code=...&state=...`. `POST /token` with that code returns an access token and a refresh token. A refresh-token grant returns a new access token. A refresh token marked revoked returns 400 `invalid_grant`.
2. `TestCalendarList`: `GET /calendar/v3/users/me/calendarList` returns the seeded calendars `primary` ("Personal") and `work` ("Work").
3. `TestInsertCalendar`: `POST /calendar/v3/calendars` creates a secondary calendar.
4. `TestEventsCRUDAndSyncToken`: insert, patch and delete events with `extendedProperties.private`. A list with no token returns all events and a `nextSyncToken`. A list with that token returns only the changes, with deleted events as `status: cancelled`. A token that `POST /_fake/expire-tokens` expired returns 410.
5. `TestControlEndpoints`: `POST /_fake/events/{calendarId}/{eventId}` changes an event like a user in Google, with a new etag and `updated`. `DELETE /_fake/events/...` deletes it. `POST /_fake/revoke/{refreshToken}` revokes one token. `POST /_fake/revoke-all` revokes all refresh tokens and drops all access tokens (`TestRevokeAll`). `POST /_fake/fail/{n}` makes the next n API calls return 429.

- [ ] **Step 2: Run to see them fail**

Run: `go -C api test ./internal/google/fake`
Expected: FAIL.

- [ ] **Step 3: Implement**

An in-memory store behind a mutex. Etags are a counter. `updated` comes from an injectable clock. The binary serves `fake.New()` on `:8099` and reads `PUBLIC_BASE` for redirects.

- [ ] **Step 4: Run**

Run: `go -C api test ./internal/google/fake`
Expected: `ok`.

### Task 13: Google client and token store

**Files:**
- Create: `api/internal/google/client.go`, `api/internal/google/tokens.go`, `api/internal/google/client_test.go`, `api/internal/google/tokens_test.go`
- Type: backend

- [ ] **Step 1: Write the failing tests**

All tests run against the fake.

- `tokens_test.go`:
  - `TestSaveAndLoadSealed`: the stored `refresh_token_sealed` does not contain the plain token, and `Load` returns it.
  - `TestRevokedMarksStatus`: a token source that gets `invalid_grant` sets `google_accounts.status` and `google_status.status` to `revoked` and returns `ErrRevoked`.
- `client_test.go`:
  - `TestListCalendars`
  - `TestCreateAppCalendar`: name "Todo Grande".
  - `TestEventRoundTrip`: insert, patch, delete, list with a sync token.
  - `Test410GivesErrSyncTokenGone`
  - `Test429Retry`: one 429 and then success. The client retries once after `Retry-After` or 1 s.

- [ ] **Step 2: Run to see them fail**

Run: `go -C api test ./internal/google`
Expected: FAIL.

- [ ] **Step 3: Implement**

`tokens.go` uses `golang.org/x/oauth2` with the endpoint from config. It seals the refresh token with go-shares `secretbox.Seal(key, token, userID)`. It never logs a token.

`client.go` is a small REST client on `GOOGLE_API_BASE` with:
- `ListCalendars`, `CreateCalendar`
- `ListEvents(ctx, calendarID, syncToken string, timeMin, timeMax time.Time) (events []Event, nextSyncToken string, err error)`, which follows `pageToken`
- `InsertEvent`, `PatchEvent`, `DeleteEvent`

`Event` has `ID, Status, Summary, Start, End (date or dateTime with timeZone), Updated, Etag, Reminders, PrivateProps map[string]string`.

- [ ] **Step 4: Run**

Run: `go -C api test ./internal/google`
Expected: `ok`.

### Task 14: Connect and disconnect

**Files:**
- Create: `api/internal/google/connect.go`, `api/internal/google/connect_test.go`, `api/internal/db/migrations/00002_google_states.sql` (only if `google_oauth_states` is not in 00001)
- Modify: `api/internal/httpserver/server.go`
- Type: backend

Routes:
- `POST /api/google/connect` (RequireUser) returns `{url}`.
- `GET /api/google/callback?code&state` (no auth; the state identifies the user).
- `POST /api/google/disconnect` (RequireUser).
- `POST /api/google/sync-now` (RequireUser, at most 1 per 10 s for each user).

- [ ] **Step 1: Write the failing tests**

1. `TestConnectURL`: the URL has `access_type=offline`, `prompt=consent`, `code_challenge_method=S256` and exactly the scopes `https://www.googleapis.com/auth/calendar.app.created`, `https://www.googleapis.com/auth/calendar.calendarlist.readonly` and `https://www.googleapis.com/auth/calendar.events.readonly`. A `google_oauth_states` row exists with a 10-minute expiry.
2. `TestCallbackSuccess`:
   - The call redirects to `/#/settings?google=connected`.
   - `google_accounts` has a sealed token and `app_calendar_id`.
   - `calendars` has rows for primary, work and the app calendar. Primary and the app calendar are `shown = true`.
   - `google_status` is `ok`, and the state row is gone.
3. `TestCallbackBadState`: an unknown or expired state redirects to `/#/settings?google=error&reason=state` and stores nothing.
4. `TestCallbackDenied`: `error=access_denied` redirects with `reason=denied`.
5. `TestReconnectKeepsCalendar`: a second connect keeps the same app calendar when it still exists.
6. `TestDisconnect`:
   - The api deletes the Google refresh token from `google_accounts`.
   - It keeps the `calendars` rows but sets `shown = false`.
   - It deletes `calendar_events` and `task_events` for the user.
   - `google_status` changes to `not_connected`.
   - The events stay in Google.

- [ ] **Step 2: Run to see them fail**

Run: `go -C api test ./internal/google -run 'Connect|Callback|Disconnect'`
Expected: FAIL.

- [ ] **Step 3: Implement and wire**

The state is 32 random bytes. The PKCE verifier stays only on the server.

- [ ] **Step 4: Run**

Run: `go -C api test ./internal/google`
Expected: `ok`.

### Task 15: Outbox push (tasks to Google)

**Files:**
- Create: `api/internal/calendar/push.go`, `api/internal/calendar/targets.go`, `api/internal/calendar/event_map.go`, `api/internal/calendar/push_test.go`, `api/internal/calendar/event_map_test.go`
- Type: backend

- [ ] **Step 1: Write the failing tests**

`event_map_test.go`, `TestTaskToEvent`:
- A task with date `2026-12-16`, time `16:00`, duration 60 and user time zone `Europe/Sofia` gives a timed event from 16:00 to 17:00 in Europe/Sofia.
- A task with a date and no time gives an all-day event from Dec 16 to Dec 17.
- `duration_min` NULL gives 30 minutes.
- `reminder_min` 30 gives `reminders.useDefault=false` with one popup override at 30 minutes. NULL gives `useDefault=false` and no overrides.
- `PrivateProps["taskId"]` is the task id. The summary is the title.

`push_test.go` runs against the fake and a test DB:
1. `TestTargetsAssignee`: a task with an assignee who has Google connected targets only that user.
2. `TestTargetsAllMembers`: no assignee targets every member with Google `ok`.
3. `TestPushCreates`: a dated task makes one event for each target and one `task_events` row with `status = ok` and the etag.
4. `TestPushUpdates`: a title change patches the event with no second insert.
5. `TestPushRemovesWhenNoDate`: clearing the date deletes the events and the `task_events` rows.
6. `TestPushRemovesWhenDeleted`: a deleted task deletes the events.
7. `TestPushRetargets`: a change of assignee from A to B deletes A's event and creates B's.
8. `TestPushError`: if Google answers 400, then `task_events.status = error` and `error` holds the message, the outbox row is gone, and `todo_google_sync_failures_total{kind="push"}` grows.
9. `TestPushRetryLater`: a 429 or 5xx keeps the outbox row with `attempts + 1` and `next_attempt_at` set by backoff (30 s, 2 min, 10 min, then 1 h).
10. `TestPushRevoked`: a revoked token sets the user's Google status to `revoked` and skips that user.
11. `TestRetryEndpoint`: `POST /api/tasks/{id}/google-retry` by a list member adds an outbox row. A non-member gets 403.

- [ ] **Step 2: Run to see them fail**

Run: `go -C api test ./internal/calendar`
Expected: FAIL.

- [ ] **Step 3: Implement**

`Pusher.RunOnce(ctx)` claims due outbox rows with `FOR UPDATE SKIP LOCKED`, at most 50 per run. For each task, it compares the wanted state (targets times "has a date and is not deleted") with the `task_events` rows. Then it inserts, patches or deletes. `serve` runs `RunOnce` every 2 s in a goroutine that stops on shutdown. Mount the retry route in `server.go`.

- [ ] **Step 4: Run**

Run: `go -C api test ./internal/calendar`
Expected: `ok`.

### Task 16: Poller (Google to tasks, and shown calendars)

**Files:**
- Create: `api/internal/calendar/poll.go`, `api/internal/calendar/poll_test.go`
- Type: backend

- [ ] **Step 1: Write the failing tests**

All tests run against the fake. Change events through the fake control endpoints.

1. `TestPollTaskEventTimeChange`:
   - Google moves a task event from 15:00 to 16:00 with an `updated` later than the task's `updated_at`.
   - After `RunOnce`, the task time is 16:00 and the date did not change.
   - One outbox row exists, so the partner's event follows.
2. `TestPollTitleChange`: the task title follows.
3. `TestPollAppWinsWhenNewer`: the task's `updated_at` is later than the Google `updated`. The poll does not change the task, and it adds an outbox row so that Google gets the app values back.
4. `TestPollOwnEchoIgnored`: after a push, the next poll sees the same etag and changes nothing.
5. `TestPollDeletedEvent`: a cancelled event clears the task's date and time, keeps the task, deletes the user's `task_events` row, and adds an outbox row.
6. `TestPollAllDayToTimed`: a Google change from all-day to timed sets the time and the duration.
7. `TestPollShownCalendars`:
   - The first poll of a shown calendar reads from 30 days back to 365 days ahead into `calendar_events`.
   - A second poll uses the sync token and applies changes and deletes.
   - Setting `shown = false` deletes that calendar's `calendar_events` on the next poll.
8. `TestPoll410Resync`: an expired sync token makes a full read, and duplicate rows do not occur.
9. `TestPollUnknownEventInAppCalendar`: an event without `taskId` in the app calendar is skipped.
10. `TestPollStatus`: success sets `google_status.last_synced_at`. A revoked token sets `revoked` with a clear error text.

- [ ] **Step 2: Run to see them fail**

Run: `go -C api test ./internal/calendar -run Poll`
Expected: FAIL.

- [ ] **Step 3: Implement**

`Poller.RunOnce(ctx)` handles each user with Google status `ok`, one user at a time. The time zone comes from `user_settings`. Server writes to `tasks` set `updated_at` to the Google `updated` value, so the next compare is stable. `serve` runs the poller every `GOOGLE_POLL_INTERVAL`, and `/api/google/sync-now` runs it once for the user.

- [ ] **Step 4: Run**

Run: `go -C api test ./internal/calendar`
Expected: `ok`.

## Phase 3: Flutter app

### Task 17: App scaffold

**Files:**
- Create: `app/` with `flutter create --platforms=ios,macos,web --org com.kyosifov todo_grande`, then `app/pubspec.yaml`, `app/analysis_options.yaml`, `app/lib/main.dart`, `app/lib/app/app_scope.dart`, `app/lib/app/router.dart`, `app/lib/app/config.dart` (+ `_io`/`_web`), `app/assets/` (copy `fonts/DroidSansMono.ttf` with its LICENSE and `textures/{paper,chalk}.png` from my-player)
- Test: `app/test/app/config_test.dart`
- Type: frontend

- [ ] **Step 1: Dependencies**

Add `powersync`, `drift`, `drift_sqlite_async`, `go_router`, `http`, `flutter_secure_storage`, `path_provider` and `web`. Dev dependencies: `drift_dev`, `build_runner`, `flutter_lints`, `integration_test` and `fake_async`. Use the versions from Task 1 and the my-player pins for the shared ones. Copy my-player `analysis_options.yaml`.

- [ ] **Step 2: Platform setup**

Run `dart run powersync:setup_web`. Copy the my-player macOS entitlements (`network.client`, and `network.server` in DebugProfile for the test forwarder). On iOS, set the deployment target 15.0 and `NSAllowsLocalNetworking`.

- [ ] **Step 3: Config test and code**

`config_test.dart`: `AppConfig.fromDefines` uses `API_URL` and `POWERSYNC_URL` from `--dart-define` on native, and the web loader reads `/config.json`. Implement `config.dart` with conditional imports, like my-player `platform_store.dart`.

- [ ] **Step 4: Bootstrap**

`main.dart` follows my-player `startApp(SecureStore, {...})`. It builds the session, the clients and the database, then `runApp(AppScope(..., child: TodoGrandeApp()))`. `router.dart` has the paths:
- `/login`, `/invite`
- `/today`, `/calendar` (with `?view=day|week|month&date=`)
- `/notes`, `/notes/:id`, `/lists`, `/settings`, `/sync-problems`
- `/task/:id` as a sheet over the shell

Use hash URLs on web.

- [ ] **Step 5: Run**

Run: `cd app && flutter analyze && flutter test`
Expected: no issues, and the tests pass.

### Task 18: Theme kit and generic components

**Files:**
- Create: `app/lib/ui/kit/tg_kit.dart`, `app/lib/ui/kit/tg_kit_scope.dart`, `app/lib/ui/kit/props.dart`
- Create: `app/lib/ui/components/` with one file per generic component: `tg_button.dart`, `tg_text_field.dart`, `tg_checkbox.dart`, `tg_switch.dart`, `tg_badge.dart`, `tg_alert.dart`, `tg_empty.dart`, `tg_tabs.dart`, `tg_item_row.dart`, `tg_group.dart`, `tg_form_row.dart`, `tg_sheet.dart`, `tg_summary_board.dart`, `tg_sync_label.dart`, `tg_side_bar.dart`, `tg_nav_bar.dart`, `tg_page.dart`, `tg_event_block.dart`, `tg_event_chip.dart`, `tg_day_cell.dart`
- Create: `app/lib/ui/kit/paper/paper_kit.dart`, `app/lib/ui/kit/paper/paper_tokens.dart`, `app/lib/ui/kit/paper/paper_theme.dart`, and one `paper_<component>.dart` per component
- Test: `app/test/ui/kit/delegation_test.dart`, `app/test/ui/kit/paper_kit_test.dart`, `app/test/ui/kit/fake_kit.dart`
- Type: frontend

**The rule.** Screens use only the generic `Tg*` widgets. A screen never imports `kit/paper/`.

**TgKit.** It is an abstract class with one method per component. Each method takes the component's props class and returns a `Widget`, for example `Widget button(BuildContext context, TgButtonProps p)`.

**Generic components.** Each one is a `StatelessWidget` that holds its props and builds with `TgKit.of(context).<component>(context, props)`.

**Picking the kit.** `TgKitScope` is an InheritedWidget at the app root. `TgKit.of` reads it. To add a theme, write a new class that implements `TgKit`, and switch the kit in `TgKitScope`. The compiler then lists each component that the new kit still lacks.

- [ ] **Step 1: Write the failing tests**

`fake_kit.dart` implements `TgKit` and records each call with its props.

`delegation_test.dart` pumps each generic component under `TgKitScope(kit: FakeKit())` and asserts that the matching kit method ran once with the same props. Write one test for each component.

`paper_kit_test.dart` pumps each component under `PaperKit` in light and dark, at 390 px and 1280 px. It asserts:
- no overflow (`tester.takeException()` is null)
- `TgItemRow` shows the title, the subtitle and the trailing text
- `TgSyncLabel` shows the label text and a dot with the warning color for the `offline` kind
- `TgButton` with `onPressed: null` is disabled
- every interactive component has a semantics label from its props

`TgKitScope` switch test: a `TgButton` under `PaperKit`, then under `FakeKit` after a rebuild with a new kit, uses the new kit.

- [ ] **Step 2: Run to see them fail**

Run: `cd app && flutter test test/ui/kit`
Expected: FAIL.

- [ ] **Step 3: Implement**

`paper_tokens.dart` copies my-player `app/lib/ui/theme/tokens.dart` (`KSpace`, `KTextSize`, `KWeight`, `KRadius`, `KShadow`, `KMotion`, `KLayout`, `KColors` with light and dark). Rename the money tokens to task meanings: `moneyIn` to `success`. Add `info` (#1D4F9A light, #7FA8E8 dark), `calendarWork = info`, `calendarPersonal = success` and `taskAccent = primary`.

`paper_theme.dart` copies my-player `theme.dart` (`lightTheme`, `darkTheme`, `chalkTextStyle`).

Each `paper_<component>.dart` builds the look of the matching part of the approved prototype (`todo-grande-screens` in the visuals board):
- rows: full width, 1 px lines
- the chalkboard summary uses the mono font
- the sidebar is 232 px
- the paper texture is on the desk and the sidebar
- the event blocks have a 3 px left bar in the calendar color

Every widget uses only the tokens.

- [ ] **Step 4: Run**

Run: `cd app && flutter analyze && flutter test test/ui/kit`
Expected: no issues, and the tests pass.

### Task 19: Auth client and login screens

**Files:**
- Create: `app/lib/data/auth/session.dart`, `app/lib/data/auth/platform_store.dart` (+ `_io`, `_web`), `app/lib/data/auth/auth_client.dart`, `app/lib/ui/screens/login_screen.dart`, `app/lib/ui/screens/invite_screen.dart`
- Test: `app/test/data/auth/auth_client_test.dart`, `app/test/ui/screens/login_screen_test.dart`, `app/test/ui/screens/invite_screen_test.dart`
- Type: frontend

- [ ] **Step 1: Write the failing tests**

All tests use `MockClient`.

`auth_client_test.dart`:
1. Login with no TOTP stores the access token in memory.
2. Login that returns `mfa_token` then needs `loginTotp(code)`.
3. On native, `refresh()` sends `X-Client: native` and the stored refresh token in the body, then stores the new refresh token.
4. On web, `refresh()` sends `X-Requested-With: todo-grande`, sends no token in the body, and stores no refresh token.
5. 401 `session_revoked` from refresh clears the session.
6. `accessToken()` refreshes when 30 s or less remain.

`login_screen_test.dart`: email, password, then a TOTP step. A wrong password shows "Wrong email or password." A locked account shows "Too many tries. Wait 15 minutes."

`invite_screen_test.dart`: the user sets a password, sees the otpauth secret, enters the code, and sees 10 recovery codes with a "Saved, continue" button.

- [ ] **Step 2: Run to see them fail**

Run: `cd app && flutter test test/data/auth test/ui/screens/login_screen_test.dart test/ui/screens/invite_screen_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement**

**Session and stores.** Copy my-player `session.dart` and the platform stores, with the key prefix `todo_grande.`. The web store keeps no token at all. It keeps only the last user id, because the refresh token lives in the HttpOnly cookie `tg_refresh`.

**Requests.** The web build sends requests to the same origin with credentials.

**Screens.** Use only `Tg*` components.

- [ ] **Step 4: Run**

Run: the same command as Step 2.
Expected: PASS.

### Task 20: PowerSync database, connector and sync state

**Files:**
- Create: `app/lib/data/sync/database.dart`, `app/lib/data/sync/connector.dart`, `app/lib/data/sync/sync_state.dart`, `app/lib/data/sync/upload_problems.dart`, `app/lib/data/db/app_database.dart`
- Test: `app/test/data/sync/sync_state_test.dart`, `app/test/data/sync/connector_test.dart`
- Type: frontend

- [ ] **Step 1: Write the failing tests**

`sync_state_test.dart` is a table test of `deriveSyncState`, ported from money-tracker `syncState.ts`. Labels, in this order:
1. "Update required" when the server says `upgrade_required`.
2. "Log in again" when auth fails.
3. "Needs attention · N problems" (with "problem" for N = 1) when upload problems exist.
4. "Offline · N pending" when the app is not connected.
5. "Syncing · N pending" while it uploads or downloads.
6. "Synced X ago · N pending" after a sync.
7. "Not synced yet" before the first sync.

`connector_test.dart` uses `MockClient`:
1. `uploadData` sends each CRUD transaction as one `POST /api/sync/upload` with `schema_version`, and calls `complete()` after 200.
2. A 200 with `rejected` entries stores each rejected op in the local-only table `upload_problems` (table, row id, op, data, code, message), then calls `complete()`.
3. A network error or 503 throws, so PowerSync retries.
4. A 426 sets `updateRequired` and throws.
5. `fetchCredentials` returns the api access token and the PowerSync URL.

- [ ] **Step 2: Run to see them fail**

Run: `cd app && flutter test test/data/sync`
Expected: FAIL.

- [ ] **Step 3: Implement**

**Database.** `database.dart` opens `PowerSyncDatabase(schema: <generated schema> + the local-only table upload_problems, path: ...)`. On web it uses the files from `setup_web`. It connects with the connector after login and disconnects with `disconnectAndClear()` at logout.

**Drift.** `app_database.dart` is the drift database on `SqliteAsyncDriftConnection(db)`, with the generated tables and no `createAll`.

**Sync state.** `sync_state.dart` maps the PowerSync `SyncStatus` (`connected`, `uploading`, `downloading`, `lastSyncedAt`, `hasSynced`), the pending count, the problem count and the auth state to the label.

- [ ] **Step 4: Run**

Run: `cd app && flutter test test/data/sync`
Expected: PASS.

### Task 21: Repositories and quick add

**Files:**
- Create: `app/lib/data/repos/tasks_repo.dart`, `lists_repo.dart`, `notes_repo.dart`, `calendar_repo.dart`, `settings_repo.dart`
- Create: `app/lib/domain/quick_add.dart`
- Test: `app/test/domain/quick_add_test.dart`, `app/test/data/repos/tasks_repo_test.dart`, `app/test/data/repos/calendar_repo_test.dart`
- Type: frontend

- [ ] **Step 1: Write the failing tests**

`quick_add_test.dart`: a table test of `parseQuickAdd(text, now, lists)`, with now = Sun 2026-12-06 10:00:

| Input | Expected |
|---|---|
| `"Buy tickets fri 18:00 #us"` | title "Buy tickets", date 2026-12-11, time 18:00, list "Us" |
| `"Call landlord tomorrow"` | date 2026-12-07, no time |
| `"Pay rent 16.12"` | date 2026-12-16 |
| `"Dentist 2026-12-10 08:30 30m"` | the date, time 08:30, duration 30 |
| `"Gift ideas"` | only the title, Inbox |
| `"#unknown thing"` | the tag stays in the title, Inbox |
| `"remind 15m before standup 10:00"` | reminder 15 |

`tasks_repo_test.dart` uses an in-memory PowerSync DB:
1. `watchToday` returns overdue (date before today, not done), today and done-today in that order.
2. `create` writes a row with `created_by`, and a `sort_key` after the last one.
3. `toggleDone` sets and clears `done_at`.

`calendar_repo_test.dart`: `watchRange(start, end)` merges tasks with a date and the `calendar_events` of shown calendars. All-day items are separate from timed items. Each item has `kind` (task or event), color key, start, end and title.

- [ ] **Step 2: Run to see them fail**

Run: `cd app && flutter test test/domain test/data/repos`
Expected: FAIL.

- [ ] **Step 3: Implement**

The repositories use drift queries and `watch()`. Every write goes through drift, so it lands in the PowerSync upload queue.

- [ ] **Step 4: Run**

Run: the same command as Step 2.
Expected: PASS.

### Task 22: Shell, Today screen and task sheet

**Files:**
- Create: `app/lib/ui/shell.dart`, `app/lib/ui/screens/today_screen.dart`, `app/lib/ui/screens/task_sheet.dart`
- Test: `app/test/ui/shell_test.dart`, `app/test/ui/screens/today_screen_test.dart`, `app/test/ui/screens/task_sheet_test.dart`, `app/test/ui/harness.dart`
- Type: frontend

- [ ] **Step 1: Write the failing tests**

`harness.dart` copies the my-player `Harness`, with fake repositories, a fake sync state and `pump(tester, width:)`.

`shell_test.dart`: at 1280 px the shell shows the side bar with Today, Calendar, Notes, the lists, + Task, + Note, Settings and the sync label. At 390 px it shows the bottom nav bar and the sync label under the header.

`today_screen_test.dart`:
- The summary board shows "2 of 5 done", the overdue count and the next event.
- Rows are grouped as Overdue, Today and Done.
- A Google event row shows "read only" and has a "Make task" action that opens the task sheet with the title and the time filled in.
- Typing in the quick-add field and pressing Enter creates the task.
- The empty state shows "Nothing for today".

`task_sheet_test.dart`:
- It edits the title, list, assignee (only members of the list), date, time, duration and reminder.
- The Google line shows "In Google · <name>'s calendar" for status ok.
- For status error it shows "Not in Google: <error>" with Retry, which calls `POST /api/tasks/{id}/google-retry`.
- Save writes through the repository.
- Delete asks "Delete this task?" first.

- [ ] **Step 2: Run to see them fail**

Run: `cd app && flutter test test/ui`
Expected: FAIL.

- [ ] **Step 3: Implement**

Follow the prototype screens "Today (web / macOS)", "Today (iPhone)" and "Task sheet". Use the my-player breakpoint `KLayout.phoneMaxWidth = 840`. Every action has a semantics label for Playwright.

- [ ] **Step 4: Run**

Run: `cd app && flutter test test/ui`
Expected: PASS.

### Task 23: Notes: markdown, links, tags, task lines and conflicts

**Files:**
- Create: `app/lib/domain/markdown.dart`, `app/lib/domain/note_tasks.dart`, `app/lib/ui/screens/notes_screen.dart`, `app/lib/ui/screens/note_screen.dart`, `app/lib/ui/widgets/note_view.dart`, `app/lib/ui/widgets/note_editor.dart`
- Test: `app/test/domain/markdown_test.dart`, `app/test/domain/note_tasks_test.dart`, `app/test/ui/screens/note_screen_test.dart`
- Type: frontend

- [ ] **Step 1: Write the failing tests**

`markdown_test.dart` uses the same cases as the server parser (Task 8) for links, tags and task ids, so that client and server agree.

`note_tasks_test.dart` tests `syncNoteTasks(body, existingTasks, newId)`:
1. A new `- [ ] Buy tickets` line gets ` ^t-<newId>` appended and gives one "create task" action with that title and `note_id`.
2. A line with an id whose text changed gives "update title".
3. A `- [x]` line for a task that is not done gives "mark done", and the reverse gives "mark not done".
4. A removed line gives "unlink" (clear `note_id`). It does not delete the task.
5. A line whose task was deleted becomes plain text with no checkbox.
6. Saving twice gives no second create.

`note_screen_test.dart`:
- The view mode renders the task lines as live checkboxes with date and assignee. A tap toggles the task.
- `[[Gift list]]` is a link that opens that note, or offers "Create note" if it does not exist.
- `#travel` opens a tag filter.
- The backlinks section lists the notes that link here, with a quote.
- When a `note_conflicts` row exists, the alert "Edited in 2 places" shows Compare, Keep mine and Keep theirs:
  - Keep mine writes the conflict text as a new version.
  - Keep theirs deletes the conflict row through the api.
  - Compare shows both texts.
- The editor sends `base_version` with each save.

- [ ] **Step 2: Run to see them fail**

Run: `cd app && flutter test test/domain test/ui/screens/note_screen_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement**

**Conflict endpoint.** Keep theirs and Keep mine need one route: `POST /api/notes/{id}/conflicts/{cid}/resolve` with `{keep: "mine"|"theirs"}`.
- `theirs` deletes the conflict row.
- `mine` writes the conflict text as the next version, with the normal parse, and deletes the row.
- Only list members can call the route.

Add this route to the api in `api/internal/upload/notes.go`, with a Go test `TestResolveConflict` for both choices and for a non-member, who gets 403.

**Daily note.** The Notes screen has a "Today's note" button. It opens or creates the note for `daily_date = today` in Inbox, titled "Daily: <date>".

- [ ] **Step 4: Run**

Run: `cd app && flutter test && go -C ../api test ./internal/upload`
Expected: PASS.

### Task 24: Calendar views (week, month, day)

**Files:**
- Create: `app/lib/ui/calendar/week_view.dart`, `month_view.dart`, `day_view.dart`, `layout.dart`, `app/lib/ui/screens/calendar_screen.dart`
- Test: `app/test/ui/calendar/layout_test.dart`, `app/test/ui/screens/calendar_screen_test.dart`
- Type: frontend

The views do the grid math and place `TgEventBlock`, `TgEventChip` and `TgDayCell`. The kit draws them.

- [ ] **Step 1: Write the failing tests**

`layout_test.dart`:
1. Two overlapping timed items in one day get columns 0 and 1 of 2. Three overlapping items get three columns.
2. An item from 09:00 to 11:30 with 44 px per hour and the start at 08:00 gets top 44 and height 110.
3. A multi-day all-day item from Wed to Sun spans columns 3 to 7 of a Mon-start week.
4. The month grid for December 2026 with the week start on Monday has 5 rows, from Nov 30 to Jan 3.
5. A day cell with 4 items shows 2 chips and "+2 more".

`calendar_screen_test.dart`:
- The Day, Week and Month tabs switch the view.
- ‹ and › move by one unit, and Today returns.
- The calendar toggles in the side bar write `calendars.shown`.
- A tap on a task block opens the task sheet. A tap on an event shows its details with "Make task".
- Drag a task block to another day or time: on release, the task date and time change.
- On a phone width, the screen shows the day view with the week strip.

- [ ] **Step 2: Run to see them fail**

Run: `cd app && flutter test test/ui/calendar test/ui/screens/calendar_screen_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement**

Follow the prototype screens "Calendar: week", "Calendar: month" and "Calendar: day (iPhone)". The hours are 00:00 to 24:00, and the view scrolls to 08:00 at open. A moved task (the poller changed it from Google, and `task_events.updated_at` is newer than the last local edit) shows the dashed border for 24 hours.

- [ ] **Step 4: Run**

Run: the same command as Step 2.
Expected: PASS.

### Task 25: Lists, sharing, settings and sync problems

**Files:**
- Create: `app/lib/ui/screens/lists_screen.dart`, `app/lib/ui/screens/settings_screen.dart`, `app/lib/ui/screens/sync_problems_screen.dart`, `app/lib/data/api/lists_api.dart`, `app/lib/data/api/google_api.dart`
- Test: `app/test/ui/screens/lists_screen_test.dart`, `settings_screen_test.dart`, `sync_problems_screen_test.dart`
- Type: frontend

- [ ] **Step 1: Write the failing tests**

`lists_screen_test.dart`:
- Create, rename and delete a list. Delete asks first. Inbox has no delete.
- "Share" calls the invite API and shows the code with Copy.
- "Join a list" takes a code. The errors `invite_used` and `invite_expired` show "This code was already used." and "This code expired. Ask for a new one."
- Members show with Remove (owner) or Leave (member).

`settings_screen_test.dart`:
- **Not connected:** shows "Connect Google". The button opens the URL from `POST /api/google/connect` (with `url_launcher` on native, the same tab on web).
- **Connected:** shows the account status, "Tasks go to: Todo Grande", the calendar switches, "Sync now" and "Disconnect".
- **Revoked:** shows the danger alert "Google access was revoked. Tasks do not reach Google." with "Reconnect Google".
- **Callback result:** `?google=connected` shows "Google connected". `?google=error&reason=denied` shows "Google access was not given."
- **Time zone:** the setting defaults to the device zone on first start.

`sync_problems_screen_test.dart`: each upload problem shows the table, the title of the row and a message from its code. It has "Edit and retry" (open the item, then remove the problem after save) and "Discard" (remove the problem). The local row change needs no revert: after the server rejects a write, the next write checkpoint of PowerSync puts back the server row.

- [ ] **Step 2: Run to see them fail**

Run: `cd app && flutter test test/ui/screens`
Expected: FAIL.

- [ ] **Step 3: Implement**

On first start after login, set `user_settings.time_zone` from the device time zone (`DateTime.now().timeZoneName` is not an IANA name, so add `flutter_timezone` for the IANA name).

- [ ] **Step 4: Run**

Run: `cd app && flutter analyze && flutter test`
Expected: no issues, and the tests pass.

## Phase 4: End-to-end tests and release

### Task 26: Flutter integration tests on macOS and iOS

**Files:**
- Create: `app/integration_test/app_test.dart`, `app/integration_test/forwarder.dart`, `app/integration_test/helpers.dart`
- Modify: `Makefile` (`e2e-macos`, `e2e-ios`)
- Type: frontend

- [ ] **Step 1: Write the test**

Copy the my-player `integration_test` pattern:
- `startApp(_MemoryStore())`
- a `GatewayForwarder` on 127.0.0.1 for the api and a second forwarder for PowerSync, which the test stops to go offline
- `waitFor` that polls every 250 ms

The scenario runs against the e2e stack:
1. Log in as `you@example.com` with TOTP. The test computes the code from the seeded secret.
2. Add "Buy milk" with quick add. It shows in Today.
3. Stop both forwarders. The label shows "Offline · 0 pending". Add "Call landlord", and the label shows "Offline · 1 pending".
4. Start the forwarders. Within 20 s the label shows "Synced", and a `GET` on the api (through a test-only admin query in `helpers.dart` that uses `psql` in the db container) finds the row.
5. Open the calendar week view and check that the dated task shows as a block.

- [ ] **Step 2: Makefile**

- `e2e-macos: e2e-stack-up` runs `cd app && flutter test integration_test -d macos --dart-define=API_URL=http://localhost:28080 --dart-define=POWERSYNC_URL=http://localhost:28081`.
- `e2e-ios` runs the same with `-d "$(IOS_SIMULATOR)"`, where `IOS_SIMULATOR ?= iPhone 17e`.

- [ ] **Step 3: Run**

Run: `make e2e-macos && make e2e-ios; make e2e-stack-down`
Expected: `All tests passed!` on both.

### Task 27: Playwright web and cross-user scenarios

**Files:**
- Create: `e2e/package.json`, `e2e/playwright.config.ts`, `e2e/helpers.ts`, `e2e/web/tasks.spec.ts`, `e2e/web/notes.spec.ts`, `e2e/web/calendar.spec.ts`, `e2e/cross/offline-sync.spec.ts`, `e2e/cross/shared-list.spec.ts`, `e2e/cross/google-roundtrip.spec.ts`, `e2e/cross/note-conflict.spec.ts`
- Modify: `Makefile` (`e2e-web`)
- Type: both

- [ ] **Step 1: Config and helpers**

Copy my-player `e2e/playwright.config.ts` (baseURL from `E2E_BASE_URL`, default `http://localhost:28088`, workers 1, trace on failure) and `helpers.ts` (`enableSemantics`, `typeInto`, `tap`, `logIn`). Add:
- `totp(secret)`, with the `otpauth` package
- `fakeGoogle`: calls to the `/_fake` control endpoints on port 28099
- `db(sql)`: runs `docker compose -p todo-grande-e2e exec -T postgres psql`

- [ ] **Step 2: Web specs**

- `tasks.spec.ts`: quick add, edit in the task sheet, done, delete with confirm, and the label shows "Synced".
- `notes.spec.ts`:
  - A `- [ ] Buy tickets` line becomes a task in Today.
  - Ticking it in Today ticks the line.
  - `[[Gift list]]` creates and opens the linked note.
  - The backlink shows.
- `calendar.spec.ts`: the week view shows the task block, Month shows the chip, and a calendar toggle hides its events.

- [ ] **Step 3: Cross specs (two browser contexts)**

- `offline-sync.spec.ts`: context A goes offline with `context.setOffline(true)`, adds a task and sees "Offline · 1 pending". It goes online. Then context B (the same user, a second session) sees the task within 20 s.
- `shared-list.spec.ts`:
  - A shares "Us" and B joins with the code.
  - A task that A adds in Us shows for B.
  - A task that B assigns to A shows in A's Today.
  - A removes B, and the list leaves B's side bar.
- `google-roundtrip.spec.ts`:
  - A connects Google through the fake (the redirect flow), and the settings show "Connected".
  - A dated task in Us with no assignee shows in the fake calendars of A and B (B connected first).
  - A fake Google edit moves A's event to 16:00. The task shows 16:00 for both, and B's fake event moves.
  - A fake delete clears the date and keeps the task.
  - `/_fake/revoke-all` makes the settings show "Reconnect Google". The e2e test cannot read a refresh token, because the api seals it.
- `note-conflict.spec.ts`: A and B open the same note. Both go offline, both edit and both go online. One of them sees "Edited in 2 places". Keep mine makes the note show that text for both.

- [ ] **Step 4: Run**

Run: `make e2e-stack-up && make e2e-web; make e2e-stack-down`
Expected: all specs pass.

### Task 28: Release workflow and manual Google smoke test

**Files:**
- Create: `.github/workflows/release.yml`, `docs/google-smoke-test.md`
- Type: both

- [ ] **Step 1: Release workflow**

On a tag `v*`, build and push `kyosifov/todo-grande-api`, `kyosifov/todo-grande-powersync` and `kyosifov/todo-grande-web` with the tag. Copy the structure of money-tracker `.github/workflows/release.yml`. Pass `GO_SHARES_TOKEN` as the build secret `gh_token`. Do not echo it.

- [ ] **Step 2: Smoke test doc**

`docs/google-smoke-test.md` lists the manual check against real Google:
- Use a separate test Google account and calendar.
- The OAuth client is in "Testing" mode with that account as a test user.
- Put the test credentials in `deploy/compose/dev.env` (gitignored). Never put them in a test, a log or a screenshot.
- Steps: connect, push a dated task, move it in Google Calendar, check the app, delete it in Google, check the app, revoke access in the Google account page, check "Reconnect Google".
- Record the result table, the same as the my-player release check.

- [ ] **Step 3: Verify**

Run: `git tag v0.1.0 && git push origin v0.1.0`
Expected: the workflow pushes three images with tag `v0.1.0`. Then do the home-infrastructure plan, Task 9.

## Self-check against the design

| Design point | Task |
|---|---|
| Flutter iOS, macOS and web, offline-first | 1, 17, 20, 26 |
| Two accounts, shared lists, membership checks | 6, 7, 9, 10, 25, 27 |
| Notes in DB, links, backlinks, tags | 8, 9, 23 |
| Task record is the truth for checkbox lines | 23 |
| Note conflicts keep both versions | 9, 23, 27 |
| Two-way Google sync, small scopes, tokens sealed on the server, polling | 12 to 16 |
| Assignee's calendar, else all members | 15 |
| Newer change wins, Google delete removes the date | 16 |
| Google and app reminders | 15 (Google popup); app reminders come with the notifications part |
| Sync state label, Needs attention, Google errors | 20, 22, 25 |
| Theme kit: generic components and a kit per theme | 18 |
| Calendar week, month and day views | 24 |
| e2e on macOS, iOS and web, fake Google | 12, 26, 27 |
| Deploy | home-infrastructure plan |
