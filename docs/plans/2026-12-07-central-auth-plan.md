# Central Auth for Todo Grande Implementation Plan

**Goal:** Todo Grande logs users in through the central auth service at `https://auth.kyosifov.com` with OIDC, and the api keeps no users, passwords, TOTP secrets, invites or refresh tokens of its own.

**Architecture:** The app is the public OIDC client `todo-grande`. It uses the authorization code flow with PKCE: `flutter_appauth` on iOS and macOS, and a full-page redirect on the web. The api and PowerSync check the access tokens against the JWKS of the auth service, through the `authverify` package of the auth module. The api keeps a shadow `users` table, so that the foreign keys of the schema stay. The api fills the row and seeds the Inbox on the first authenticated request of a user.

**Tech Stack:** Go 1.26, `github.com/KaloyanYosifov/auth` (`authverify`, `authverify/authverifytest`, `ratelimit`, `syncdb`, `syncupload`, `pgtest`, `secretbox`, `httpx`), PostgreSQL 17 with goose, PowerSync, Flutter with `flutter_appauth` and `flutter_secure_storage`, Docker Compose, Playwright, Maestro.

---

## Dependencies and open questions

This plan depends on the plan of the auth repo (the old go-shares repo). Do Task 1 only after the auth repo has a version with these parts:

- `authverify` with `authverify.New(authverify.Config{Issuer, JWKSURL, Audience, HTTPClient})`, `(*Verifier).RequireUser(next)`, `authverify.UserID(ctx)` and `authverify.Email(ctx)`.
- `authverify/authverifytest` with `authverifytest.NewIssuer(t)`. `.Config(aud)` returns an `authverify.Config` for the test issuer. `.Token(t, userID, email, aud...)` returns a signed access token.
- `ratelimit.NewIPLimiter` in `github.com/KaloyanYosifov/auth/ratelimit`. It replaces `auth.NewIPLimiter`.
- `syncdb.Migrate`, which creates only `deleted_records` and records its versions in the goose table `sync_db_version`.
- `syncupload.NewUploadHandler` reads the user from `authverify.UserID` (Task 6 of the auth repo plan), so the upload route works behind `authverify.RequireUser`.
- The image `kyosifov/auth-server` with the subcommands `migrate`, `serve` and `admin ...`. This plan uses `admin invite --email <email>` for the README, and `admin create-user --email <email> --password <password> --totp-secret <base32>` for the e2e users. `create-user` works only with a localhost issuer.

Open questions. Check each one against the auth repo plan before the task that uses it:

1. The environment variable names of `auth-server serve` and the format of its clients file. Task 5 names each value. Use the names that the auth repo `README.md` gives.
2. The labels of the fields and buttons on the login and TOTP pages of the auth host. Task 9 uses `Email`, `Password`, `Code`, `Log in` and `Verify`. Change them to the real labels.
3. CORS on `/oauth/token`, `/revoke` and `/end_session` for the web origins of the `todo-grande` client (Task 5 lists them in the clients file). The web build cannot call these paths without it. Check that the auth service sends the CORS headers for the origins in the clients file.

The local and e2e stacks use the `kyosifov/auth-server` image from Docker Hub. To test against a local copy of the auth repo, build the image there and set `AUTH_SERVER_IMAGE` (Task 5).

## Decisions that this plan uses

- Issuer: `https://auth.kyosifov.com`. Local issuer: `http://localhost:17090`. E2e issuer: `http://localhost:27090`.
- OIDC paths (zitadel/oidc v3 defaults): `/.well-known/openid-configuration`, `/keys`, `/authorize`, `/oauth/token`, `/revoke`, `/end_session`.
- Client ID `todo-grande`, public, PKCE with `S256`. The app always asks for the scopes `openid email offline_access`. Without `offline_access`, the auth service gives no refresh token.
- Access token audiences: `tg-api` and `tg-powersync`. These are the values that the api uses today (`api/internal/httpserver/server.go:45-46`) and that PowerSync checks (`deploy/compose/powersync.yaml:21`). The api checks `tg-api`. PowerSync checks `tg-powersync`.
- Redirect URIs, the same as in the home-infrastructure plan:
  - Web: `https://todo.kyosifov.com/auth/callback`. Local: `http://localhost:17088/auth/callback`. E2e: `http://localhost:28088/auth/callback`.
  - iOS and macOS: `todogrande://auth/callback`, with the URL scheme `todogrande`.
- Post-logout redirect URIs: `https://todo.kyosifov.com/`, `http://localhost:17088/`, `http://localhost:28088/` and `todogrande://logout`.
- Every central user can use Todo Grande. The auth service sends no roles.
- The auth service has no endpoint that lists the sessions of a user. Todo Grande has no session list screen, so nothing goes.
- The display name of a new profile is the part of the email before `@`, as it is today for an invite with no display name.
- List sharing does not change. A user joins a list with a code (`POST /api/lists/join`). The join is an authenticated request, so the provisioning step (Task 2) creates the local `users` row before the join runs. No code finds users by email.
- The production deploy (Kubernetes manifests, secrets, NetworkPolicies, the PowerSync `jwks_uri`, the production clients file) is in the home-infrastructure plan. This plan does not change home-infrastructure.

## File structure

| File | Responsibility |
|---|---|
| `api/internal/db/migrate.go` | Runs `syncdb.Migrate`, then the todo-grande migrations. |
| `api/internal/db/migrations/00001_core.sql` | Gets the shadow `users` table at the top. |
| `api/internal/accounts/accounts.go` | `Provision` and `Middleware`: the users row and the seed of a new user. |
| `api/internal/config/config.go` | `AUTH_ISSUER` and `AUTH_JWKS_URL`. No JWT, TOTP or cookie settings. |
| `api/internal/httpserver/server.go` | Wires `authverify` and the provisioning middleware. No auth routes. |
| `api/cmd/tgapi/main.go`, `api/cmd/tgapi/admin.go` | The `admin` command goes. Invites move to `auth-server admin invite --email`. |
| `deploy/compose/*` | The `auth-server` container, its database, its clients file and the new env. |
| `deploy/docker/web-nginx.conf.template`, `deploy/docker/web.Dockerfile` | `authUrl` in `config.json`, and the auth host in the CSP. |
| `app/lib/app/config*.dart` | `authUrl` in `AppConfig`. |
| `app/lib/data/auth/auth_client.dart` | OIDC login, refresh, revoke and logout. |
| `app/lib/data/auth/oidc.dart`, `oidc_io.dart`, `oidc_web.dart` | New. The platform part of the OIDC flow. |
| `app/lib/ui/screens/login_screen.dart`, `app/lib/app/router.dart` | One "Log in" button. No invite route. |
| `e2e/*`, `app/integration_test/*`, `Makefile` | The tests log in through the auth host. |

Tasks 1 to 4 are one change of the api. The api tests pass again at the end of Task 4. Commit after Task 4, not before.

---

### Task 1: Move to the auth module, `syncdb` and the shadow users table

**Files:**
- Modify: `api/go.mod`, `api/go.sum`
- Modify: every file that imports `github.com/KaloyanYosifov/go-shares/...` (list: `api/cmd/tgapi/admin.go`, `api/internal/accounts/accounts.go`, `api/internal/accounts/accounts_test.go`, `api/internal/calendar/push.go`, `api/internal/calendar/push_test.go`, `api/internal/db/migrate.go`, `api/internal/google/connect.go`, `api/internal/google/connect_test.go`, `api/internal/google/tokens.go`, `api/internal/httpserver/server.go`, `api/internal/httpserver/server_test.go`, `api/internal/lists/handlers.go`, `api/internal/lists/handlers_test.go`, `api/internal/testutil/pg.go`, `api/internal/upload/notes.go`, `api/internal/upload/registry.go`, `api/internal/upload/resolve_test.go`, `api/internal/upload/rules.go`, `api/internal/upload/upload_test.go`)
- Modify: `api/internal/db/migrate.go`
- Modify: `api/internal/db/migrations/00001_core.sql:1-5`
- Test: `api/internal/db/migrate_test.go`
- Modify (test inserts): `api/internal/calendar/helpers_test.go:62`, `api/internal/lists/handlers_test.go:51`, `api/internal/google/tokens_test.go:21`, `api/internal/accounts/accounts_test.go:25`, `api/internal/upload/upload_test.go:39`, `api/internal/upload/resolve_test.go:112`
- Type: backend

Todo Grande is not live, so this task changes `00001_core.sql` in place. No database has run it in production.

- [ ] **Step 1: Write the failing test**

In `api/internal/db/migrate_test.go`, add `TestMigrateCreatesShadowUsers`. Start a database with `testutil.StartPostgres(t)`. Assert that `users` has exactly the columns `id`, `email` and `created_at` (query `information_schema.columns`). Assert that `deleted_records` exists. Assert that the goose table `sync_db_version` exists and that `go_shares_db_version` does not exist. Assert that an insert of `(id, email)` into `users` works and that a second insert of the same `id` fails with a unique violation. Change the existing insert at `migrate_test.go:77` to `INSERT INTO users (id, email) VALUES ($1, 'a@example.com')`.

- [ ] **Step 2: Run the test to make sure it fails**

Run: `go -C api test ./internal/db/ -run TestMigrateCreatesShadowUsers`
Expected: FAIL. `users` has the columns `password_hash`, `role` and others, and `go_shares_db_version` exists.

- [ ] **Step 3: Move to the auth module**

In `api/go.mod`, remove `github.com/KaloyanYosifov/go-shares` and add `github.com/KaloyanYosifov/auth` at the version that has `authverify`, `ratelimit` and `syncdb`. Run `go -C api get github.com/KaloyanYosifov/auth@<version>`. In each file of the list above, change the import prefix `github.com/KaloyanYosifov/go-shares/` to `github.com/KaloyanYosifov/auth/`. Do not change other code in this step.

- [ ] **Step 4: Change the migrations**

In `api/internal/db/migrate.go`, call `syncdb.Migrate(ctx, pool)` in place of `sharesdb.Migrate`, and change the comment of `Migrate`: the sync migrations run first, then the todo-grande migrations. Change the error text to `sync migrations: %w`.

At the top of `api/internal/db/migrations/00001_core.sql`, after `-- +goose Up`, add `CREATE EXTENSION IF NOT EXISTS citext;` and the table `users` with `id uuid PRIMARY KEY`, `email citext NOT NULL` and `created_at timestamptz NOT NULL DEFAULT now()`. The `id` has no default, because it is always the `sub` of the central token. Add a comment of one line above the table: the auth service owns the users, and this table holds one row for each user who used Todo Grande. Add `DROP TABLE users;` and `DROP EXTENSION citext;` at the end of the `-- +goose Down` part, if the file has one.

- [ ] **Step 5: Change the test inserts**

In each test insert of the list above, change `INSERT INTO users (id, email, password_hash, role) VALUES (...)` to `INSERT INTO users (id, email) VALUES (...)`, and remove the `password_hash` and `role` values.

- [ ] **Step 6: Run the test to make sure it passes**

Run: `go -C api test ./internal/db/`
Expected: PASS.

`go -C api build ./...` can fail at this point, because `api/internal/httpserver/server.go` still uses the old auth handlers. Task 4 removes them.

---

### Task 2: Provisioning on the first request

**Files:**
- Modify: `api/internal/accounts/accounts.go`
- Test: `api/internal/accounts/accounts_test.go`
- Type: backend

- [ ] **Step 1: Write the failing tests**

In `api/internal/accounts/accounts_test.go`, remove the tests of `OnInviteConfirmed`. Add these tests. Each one uses `testutil.StartPostgres(t)` and a new user UUID.

- `TestProvisionCreatesUserAndSeed`: call `Provision(ctx, pool, userID, "ana@example.com")`. Assert one `users` row with that ID and email. Assert one `lists` row with `owner_id = userID`, `name = 'Inbox'` and `is_inbox = true`. Assert one `list_members` row for that list with `role = 'owner'`. Assert one `user_settings` row with `time_zone = 'UTC'` and `week_start = 1`. Assert one `profiles` row with `display_name = 'ana'`. Assert one `google_status` row with `status = 'not_connected'`.
- `TestProvisionTwiceIsANoOp`: call `Provision` two times with the same arguments. Assert exactly one row in each of the six tables for that user.
- `TestProvisionInParallel`: call `Provision` from 10 goroutines at the same time with the same user. Assert that no call returns an error, and exactly one row in each of the six tables.
- `TestMiddlewareProvisionsOnce`: make `issuer := authverifytest.NewIssuer(t)` and a verifier with `authverify.New(issuer.Config("tg-api"))`. Build the chain `verifier.RequireUser(Middleware(pool)(inner))`, where `inner` records the call. Send a request with `Authorization: Bearer ` and `issuer.Token(t, userID, "ana@example.com", "tg-api")`. Assert status 200, that the inner handler ran, and that the `users` row exists. Then close the pool and send a second request of the same user. Assert status 200 and that the inner handler ran again. The closed pool proves that the second request did not call the database.
- `TestMiddlewareDatabaseError`: close the pool before the request. Assert status 503 with the JSON body `{"error":"unavailable"}`, and that the inner handler did not run.

- [ ] **Step 2: Run the tests to make sure they fail**

Run: `go -C api test ./internal/accounts/`
Expected: FAIL, `undefined: Provision` and `undefined: Middleware`.

- [ ] **Step 3: Write the minimal implementation**

In `api/internal/accounts/accounts.go`:

- Remove `OnInviteConfirmed` and the import of the `users` package.
- Add `Provision(ctx context.Context, pool *pgxpool.Pool, userID, email string) error`. It runs one transaction. First it runs `INSERT INTO users (id, email) VALUES ($1, $2) ON CONFLICT (id) DO NOTHING RETURNING id`. If the insert returns no row, the user exists, and the transaction commits with no more work. If it returns a row, the same transaction runs the seed of today's `OnInviteConfirmed`: the Inbox list, its owner row, the settings, the profile and the Google status. The display name is the part of `email` before `@`. A parallel call for the same user waits on the unique `id` until the first transaction commits, then gets no row and skips the seed. So the seed runs one time.
- Add `Middleware(pool *pgxpool.Pool) func(http.Handler) http.Handler`. It reads `authverify.UserID` and `authverify.Email` from the request context. It keeps a `sync.Map` of the user IDs that it provisioned in this process. If the user ID is in the map, it calls the next handler at once. Else it calls `Provision`. If `Provision` fails, it answers 503 with `{"error":"unavailable"}` and does not call the next handler. If it works, it stores the user ID in the map and calls the next handler.
- Change the package comment: the package creates the local row and the seed of a user on the first request.

- [ ] **Step 4: Run the tests to make sure they pass**

Run: `go -C api test ./internal/accounts/`
Expected: PASS.

---

### Task 3: Auth settings in the config

**Files:**
- Modify: `api/internal/config/config.go`
- Test: `api/internal/config/config_test.go`
- Type: backend

- [ ] **Step 1: Write the failing tests**

In `api/internal/config/config_test.go`, change the base environment of the tests: remove `JWT_ISSUER`, `JWT_PRIVATE_KEY_PEM`, `TOTP_ENC_KEY`, `COOKIE_SECURE` and `DISABLE_TOTP`, and add `AUTH_ISSUER=https://auth.example.com` and `AUTH_JWKS_URL=http://auth-server:8080/keys`. Remove the tests of the removed variables. Add:

- `TestLoadAuthSettings`: assert that `cfg.AuthIssuer` is `https://auth.example.com` and `cfg.AuthJWKSURL` is `http://auth-server:8080/keys`.
- `TestLoadAuthSettingsRequired`: with no `AUTH_ISSUER` and no `AUTH_JWKS_URL`, assert that the error names both variables with `is required`.
- `TestLoadAuthSettingsMustBeURLs`: with `AUTH_ISSUER=auth.example.com`, assert the error `AUTH_ISSUER: must be an absolute URL with a scheme and a host`. Do the same for `AUTH_JWKS_URL`.

- [ ] **Step 2: Run the tests to make sure they fail**

Run: `go -C api test ./internal/config/`
Expected: FAIL, `cfg.AuthIssuer undefined`.

- [ ] **Step 3: Write the minimal implementation**

In `api/internal/config/config.go`:

- Remove the fields `JWTPrivateKey`, `JWTIssuer`, `TOTPEncKey`, `CookieSecure` and `TOTPDisabled`, and their code in `Load`. Remove `parseEd25519PEM` and `isLocalhostURL`, and the imports that only they use.
- Keep `SECRETBOX_KEY`. Change the loop at `config.go:90` to read only `SECRETBOX_KEY`.
- Add the fields `AuthIssuer` and `AuthJWKSURL`, both required. Check both with the same absolute-URL rule as the Google URLs, with the error text `<NAME>: must be an absolute URL with a scheme and a host`. Trim a trailing slash from `AuthIssuer`.

- [ ] **Step 4: Run the tests to make sure they pass**

Run: `go -C api test ./internal/config/`
Expected: PASS.

---

### Task 4: Wire `authverify` and remove the local auth

**Files:**
- Modify: `api/internal/httpserver/server.go:14,40-89`
- Modify: `api/cmd/tgapi/main.go`
- Delete: `api/cmd/tgapi/admin.go`
- Modify: `api/internal/lists/handlers.go:11,22,32,69,85,99`, `api/internal/google/connect.go:83,249,276`, `api/internal/calendar/push.go:407`, `api/internal/upload/notes.go:161`
- Test: `api/internal/httpserver/server_test.go`, `api/internal/lists/handlers_test.go`, `api/internal/google/connect_test.go`, `api/internal/upload/resolve_test.go`, `api/internal/calendar/push_test.go`
- Type: backend

- [ ] **Step 1: Write the failing tests**

In `api/internal/httpserver/server_test.go`, replace the token setup at `server_test.go:67` with `issuer := authverifytest.NewIssuer(t)`. Build the config with `AuthIssuer` and `AuthJWKSURL` from the `Issuer` and `JWKSURL` fields of `issuer.Config("tg-api")`. Add these tests:

- `TestJWKSRouteIsGone`: for `GET /api/.well-known/jwks.json`, assert status 404. The tests do not name the removed login routes, so the Task 10 check for old names stays clean.
- `TestRequestWithCentralTokenProvisions`: send `POST /api/lists/join` with `{"code":"nope"}` and `issuer.Token(t, userID, "bo@example.com", "tg-api", "tg-powersync")`. Assert status 404 with `invite_invalid`, and that the `users` row and the Inbox of `userID` exist after the call.
- `TestWrongAudienceIsRefused`: send the same request with `issuer.Token(t, userID, "bo@example.com", "mt-api")`. Assert status 401, and that no `users` row exists for `userID`.
- `TestSyncUploadUsesCentralUser`: send one valid upload op (copy the shape from `api/internal/upload/upload_test.go`) with a central token. Use a `lists` insert op. Assert status 200 and that the new `lists` row has `owner_id = userID`.

In the other test files of the list, replace each use of `auth.NewTokens`, `auth.NewHandlers`, `auth.Deps`, `auth.Config` and `auth.Audiences` with `authverifytest.NewIssuer(t)`, a verifier from `authverify.New(issuer.Config("tg-api"))`, and `issuer.Token(t, userID, email, "tg-api")`. Wrap the handlers under test with `verifier.RequireUser` in place of `authHandlers.RequireUser`.

- [ ] **Step 2: Run the tests to make sure they fail**

Run: `go -C api test ./...`
Expected: FAIL. The build of `httpserver` fails on `cfg.JWTIssuer`, or `TestJWKSRouteIsGone` gets a status other than 404.

- [ ] **Step 3: Write the minimal implementation**

In `api/internal/httpserver/server.go`:

- Remove `AuthConfig` and the `auth.NewHandlers` block at `server.go:68-80`.
- Make the verifier with `authverify.New(authverify.Config{Issuer: cfg.AuthIssuer, JWKSURL: cfg.AuthJWKSURL, Audience: "tg-api"})`. `httpserver.New` cannot return an error today, so change its signature to return `(*http.Server, error)` and change the caller in `api/cmd/tgapi/main.go`.
- Make `requireUser` as the composition of `verifier.RequireUser` and `accounts.Middleware(pool)`: first the token check, then the provisioning. Pass `requireUser` to every route that today gets `authHandlers.RequireUser`, and use it for the sync upload route.

In `api/internal/lists/handlers.go`, `api/internal/google/connect.go`, `api/internal/calendar/push.go` and `api/internal/upload/notes.go`, replace `auth.UserID(...)` with `authverify.UserID(...)`. In `api/internal/lists/handlers.go`, replace `auth.IPLimiter` with `ratelimit.IPLimiter` and `auth.NewIPLimiter()` with `ratelimit.NewIPLimiter()`, from `github.com/KaloyanYosifov/auth/ratelimit`. After this, no file of the api imports `github.com/KaloyanYosifov/auth/auth`.

In `api/cmd/tgapi/main.go`, remove the `admin` case and change `usage` to `usage: tgapi <serve|migrate>`. Remove the `DISABLE_TOTP` warning at `main.go:70-72`. Delete `api/cmd/tgapi/admin.go`.

- [ ] **Step 4: Run the tests to make sure they pass**

Run: `go -C api vet ./... && go -C api test ./...`
Expected: PASS.

- [ ] **Step 5: Check that no old auth code is left**

Run: `grep -rnE "go-shares|sharesdb|KaloyanYosifov/auth/auth\"|JWT_PRIVATE_KEY_PEM|TOTP_ENC_KEY|OnInviteConfirmed|AuthConfig" api`
Expected: no output.

---

### Task 5: Local and e2e stacks with the auth service

**Files:**
- Modify: `deploy/compose/docker-compose.yml`
- Modify: `deploy/compose/docker-compose.e2e.yml`
- Modify: `deploy/compose/dev.env.example`
- Create: `deploy/compose/auth.env.example`
- Create: `deploy/compose/auth-clients.yaml`
- Modify: `deploy/compose/postgres-init.sql`
- Modify: `deploy/docker/web-nginx.conf.template:20,41`
- Modify: `deploy/docker/web.Dockerfile` (only if it lists the template variables)
- Modify: `Makefile`
- Type: backend

- [ ] **Step 1: Add the auth database**

In `deploy/compose/postgres-init.sql`, add the dev role `auth` with a dev password and the database `auth` with the owner `auth`. Add a comment of one line: the auth service has its own database, as it has in production.

- [ ] **Step 2: Add the clients file**

Create `deploy/compose/auth-clients.yaml` in the format of the auth repo clients file (open question 1). It has one client: ID `todo-grande`, public, PKCE required, audiences `tg-api` and `tg-powersync`, the redirect URIs `todogrande://auth/callback`, `http://localhost:17088/auth/callback` and `http://localhost:28088/auth/callback`, the post-logout redirect URIs `todogrande://logout`, `http://localhost:17088/` and `http://localhost:28088/`, and the CORS origins `http://localhost:17088` and `http://localhost:28088`.

- [ ] **Step 3: Add the auth service containers**

Create `deploy/compose/auth.env.example` with the header of `dev.env.example` (DEV ONLY, public values). It sets these values with the variable names of the auth repo `README.md`: the database URL `postgres://auth:<dev password>@postgres:5432/auth?sslmode=disable`, the issuer `http://localhost:17090`, a new dev Ed25519 signing key (PKCS#8 PEM), a new dev TOTP encryption key (base64 of 32 bytes), the session cookie key, `Secure` cookies off, the clients file path `/config/auth-clients.yaml`, and the trusted proxy CIDRs `172.16.0.0/12,192.168.0.0/16`. Make the keys with `openssl genpkey -algorithm ed25519` and `openssl rand -base64 32`.

In `deploy/compose/docker-compose.yml`:
- Add `auth-migrate`: image `${AUTH_SERVER_IMAGE:-kyosifov/auth-server:latest}`, command `["migrate"]`, `env_file: auth.env`, `restart: "no"`, after `postgres` is healthy.
- Add `auth-server`: the same image, command `["serve"]`, `env_file: auth.env`, the environment `DISABLE_TOTP: ${DISABLE_TOTP:-false}` (move it from `api`), the volume `./auth-clients.yaml:/config/auth-clients.yaml:ro`, the port `127.0.0.1:17090:8080`, after `auth-migrate` completed.
- In `api`, remove the `DISABLE_TOTP` environment and its comment. Add `auth-server` to `depends_on` with `condition: service_started`.
- In `powersync`, set `PS_JWKS_URI: http://auth-server:8080/keys`, and depend on `auth-server` in place of `api`.
- In `web`, add `AUTH_URL: http://localhost:17090`.

In `deploy/compose/docker-compose.e2e.yml`: set `auth-server` ports to `127.0.0.1:27090:8080` with `!override` and its issuer to `http://localhost:27090`. Keep `DISABLE_TOTP: "false"` on `auth-server`, not on `api`. Set `AUTH_ISSUER: http://localhost:27090` on `api` and `AUTH_URL: http://localhost:27090` on `web`.

- [ ] **Step 4: Change the api env**

In `deploy/compose/dev.env.example`, remove `JWT_ISSUER`, `COOKIE_SECURE`, `JWT_PRIVATE_KEY_PEM` and `TOTP_ENC_KEY` with their comments. Add `AUTH_ISSUER=http://localhost:17090` and `AUTH_JWKS_URL=http://auth-server:8080/keys`, with a comment of one line: the issuer is the URL that the browser sees, and the JWKS URL is the Compose network URL.

- [ ] **Step 5: Serve the auth URL to the web app**

In `deploy/docker/web-nginx.conf.template`, add `${AUTH_URL}` to `connect-src` in the CSP at line 20, because the web app calls `/oauth/token` and `/revoke` on the auth host. Change `config.json` at line 41 to `{"apiUrl":"","powersyncUrl":"${POWERSYNC_URL}","authUrl":"${AUTH_URL}"}`. Change the comment at the top of the file to list `${AUTH_URL}`. If `deploy/docker/web.Dockerfile` limits the substituted variables (`NGINX_ENVSUBST_FILTER` or similar), add `AUTH_URL` there. The `location /` block already serves `index.html` for `/auth/callback`, so the callback path needs no new block.

- [ ] **Step 6: Change the Makefile**

In the `Makefile`, add the file target `deploy/compose/auth.env` that copies `auth.env.example`, as `$(DEV_ENV)` does, and add it as a prerequisite of `stack-up`, `stack-down`, `e2e-stack-up` and `e2e-stack-down`. Change `E2E_INVITE` and the `e2e-macos`, `e2e-ios` and `e2e-maestro` targets as Task 9 says.

- [ ] **Step 7: Start the stack and check it**

Run: `make stack-down; make stack-up && curl -s http://localhost:17090/.well-known/openid-configuration | grep -o '"issuer":"[^"]*"' && curl -s -o /dev/null -w '%{http_code}\n' -X POST http://localhost:17080/api/lists/join && curl -s http://localhost:17088/config.json && curl -s -o /dev/null -w '%{http_code}\n' http://localhost:17088/auth/callback`
Expected: `"issuer":"http://localhost:17090"`, then `401`, then a JSON with `"authUrl":"http://localhost:17090"`, then `200`.

---

### Task 6: Auth URL in the app config

**Files:**
- Modify: `app/lib/app/config.dart`
- Test: `app/test/app/config_test.dart`
- Type: frontend

- [ ] **Step 1: Write the failing tests**

In `app/test/app/config_test.dart`, add:
- `fromDefines reads AUTH_URL`: `AppConfig.fromDefines({'API_URL': 'http://a', 'POWERSYNC_URL': 'http://p', 'AUTH_URL': 'http://auth/'})` has `authUrl` `http://auth` (no trailing slash).
- `fromJson reads authUrl`: `AppConfig.fromJson({'apiUrl': '', 'powersyncUrl': 'http://p', 'authUrl': 'https://auth.kyosifov.com'})` has that `authUrl`.
- `auth builds an auth host URL`: with `authUrl` `http://auth`, `config.auth('/oauth/token')` is `Uri.parse('http://auth/oauth/token')`.

- [ ] **Step 2: Run the tests to make sure they fail**

Run: `cd app && flutter test test/app/config_test.dart`
Expected: FAIL, `authUrl` is not defined.

- [ ] **Step 3: Write the minimal implementation**

In `app/lib/app/config.dart`, add the required field `authUrl` to `AppConfig`, read it from the define `AUTH_URL` in `fromDefines` and from `authUrl` in `fromJson`, with the same `_trimSlash`. Add `Uri auth(String path)` next to `api`. Change the doc comment of `fromDefines` to name `--dart-define=AUTH_URL=...`. Add `authUrl` to every `AppConfig(...)` call in `app/test` and `app/integration_test`.

In the `Makefile`, add `--dart-define=AUTH_URL=http://localhost:27090` to `E2E_DEFINES`.

- [ ] **Step 4: Run the tests to make sure they pass**

Run: `cd app && flutter test test/app/config_test.dart`
Expected: PASS.

---

### Task 7: OIDC in the auth client

**Files:**
- Modify: `app/pubspec.yaml`
- Create: `app/lib/data/auth/oidc.dart`, `app/lib/data/auth/oidc_io.dart`, `app/lib/data/auth/oidc_web.dart`
- Modify: `app/lib/data/auth/auth_client.dart`
- Modify: `app/lib/data/auth/session.dart`
- Modify: `app/lib/data/auth/platform_store_web.dart`
- Modify: `app/ios/Runner/Info.plist`, `app/macos/Runner/Info.plist`
- Test: `app/test/data/auth/auth_client_test.dart`, `app/test/data/auth/fakes.dart`
- Type: frontend

`oidc.dart` defines the interface `OidcFlow` with two methods. `authorize()` returns an `OidcResult` with the authorization code, the PKCE verifier and the redirect URI, or `null` when the user cancels. `endSession(String? idToken)` opens the end-session page. `oidc_io.dart` implements it with `flutter_appauth`. `oidc_web.dart` implements it with a full-page redirect. `oidc.dart` exports the right file with a conditional export, as `platform_store.dart` does. The `AuthClient` does the token and revoke calls itself with `package:http`, so the tests can fake them with `MockClient`.

- [ ] **Step 1: Add the package**

In `app/pubspec.yaml`, add `flutter_appauth` to `dependencies`, and move `crypto` from `dev_dependencies` to `dependencies` (the web flow needs SHA-256 for PKCE). Run `cd app && flutter pub get`.

- [ ] **Step 2: Write the failing tests**

In `app/test/data/auth/fakes.dart`, add `FakeOidcFlow`. It returns a set `OidcResult` from `authorize()` and records the calls of `endSession`.

In `app/test/data/auth/auth_client_test.dart`, remove the tests of `login`, `loginTotp`, `acceptInvite` and `confirmInvite`. Add these tests. They use `MockClient` for `/oauth/token` and `/revoke`, and an access token whose payload has `sub` `u1` (a JWT with any signature, because the app does not check it):

- `login exchanges the code`: `FakeOidcFlow` returns code `c1`, verifier `v1` and redirect URI `todogrande://auth/callback`. After `login()`, assert one POST to `http://auth.test/oauth/token` with the form body `grant_type=authorization_code`, `code=c1`, `code_verifier=v1`, `redirect_uri=todogrande://auth/callback` and `client_id=todo-grande`. Assert that `session.userId` is `u1`, `session.refreshToken` is the returned refresh token, `session.idToken` is the returned ID token, and `status.value` is `AuthStatus.loggedIn`.
- `login with no refresh token fails`: the token endpoint answers 200 with no `refresh_token`. Assert that `login()` throws an `AuthException` with the code `no_refresh_token`, and that the status stays `AuthStatus.loggedOut`. This catches a missing `offline_access` scope.
- `login cancelled keeps logged out`: `FakeOidcFlow` returns `null`. Assert no request, and `status.value` stays `AuthStatus.loggedOut`.
- `web login keeps no refresh token in the store`: with `isWeb: true`, assert that the store has no `todo_grande.refreshToken` key after `login()`, and that the next `accessToken()` call after the expiry sends the refresh token that `login()` got (from memory).
- `refresh rotates the token`: assert a POST with `grant_type=refresh_token`, `refresh_token=<old>` and `client_id=todo-grande`, and that the session then holds the new refresh token.
- `invalid_grant clears and reports revoked`: the token endpoint answers 400 with `{"error":"invalid_grant"}`. Assert that `revoked` emits one event, the session is clear and the status is `AuthStatus.loggedOut`.
- `other refresh errors keep the session`: the token endpoint answers 503. Assert that the session stays, no `revoked` event comes and `refresh()` throws.
- `network error keeps the session`: the client throws `http.ClientException`. Assert the same as above.
- `logout revokes and ends the session`: after `logout()`, assert one POST to `http://auth.test/revoke` with the form body `token=<refresh token>`, `token_type_hint=refresh_token` and `client_id=todo-grande`. Assert that `FakeOidcFlow.endSession` got the stored ID token after the revoke, the session is clear and the status is `AuthStatus.loggedOut`.
- `logout works offline`: the revoke call throws `http.ClientException` and `endSession` throws. Assert that the session is clear and the status is `AuthStatus.loggedOut`.

- [ ] **Step 3: Run the tests to make sure they fail**

Run: `cd app && flutter test test/data/auth/`
Expected: FAIL, `OidcFlow` is not defined.

- [ ] **Step 4: Write the minimal implementation**

`app/lib/data/auth/oidc.dart`: the `OidcFlow` interface, `OidcResult` (`code`, `verifier`, `redirectUri`), the constants `clientId = 'todo-grande'`, `scopes = ['openid', 'email', 'offline_access']`, the native redirect URI `todogrande://auth/callback` and the native post-logout URI `todogrande://logout`, and the conditional export of `oidc_io.dart` or `oidc_web.dart` with a factory `platformOidcFlow(AppConfig config)`.

`app/lib/data/auth/oidc_io.dart`: `authorize()` calls `FlutterAppAuth.authorize` with the client ID, the native redirect URI, the scopes and the service configuration from `config.auth('/authorize')` and `config.auth('/oauth/token')`. It returns the code, the PKCE verifier from the response and the redirect URI. It returns `null` when the user cancels (the `FlutterAppAuthUserCancelledException`). `endSession` calls `FlutterAppAuth.endSession` with the ID token, the native post-logout URI and `config.auth('/end_session')`.

`app/lib/data/auth/oidc_web.dart`: `authorize()` makes a random verifier of 64 characters and a random state, keeps both in `window.sessionStorage`, and sets `window.location.href` to `config.auth('/authorize')` with `response_type=code`, `client_id`, `redirect_uri` (the page origin plus `/auth/callback`), `scope`, `state`, `code_challenge` (base64url SHA-256 of the verifier) and `code_challenge_method=S256`. Add `prompt=none` when the caller asks for a silent login. The page leaves, so the future never completes. Add `takeCallback()`: when the path of `Uri.base` is `/auth/callback` with `code` and `state`, and the state matches the stored one, it returns the `OidcResult`. When the path is `/auth/callback` with `error=login_required`, it returns a marker for that. In both cases it changes the URL to `/` with `window.history.replaceState`, so a reload does not use the code again. It always removes the stored state and verifier. `endSession` sets `window.location.href` to `config.auth('/end_session')` with `client_id`, `id_token_hint` when there is one, and `post_logout_redirect_uri` (the page origin plus `/`).

`app/lib/data/auth/session.dart`: add `idToken` to `_keys`, add the getter, and add `idToken` to `save`. Change the doc comment: the web build keeps the refresh token and the ID token in memory only.

`app/lib/data/auth/platform_store_web.dart`: change the doc comments, because there is no refresh cookie. `platformHttpClient()` returns a `BrowserClient()` with no `withCredentials`.

`app/lib/data/auth/auth_client.dart`:
- Remove `LoginStep`, `InviteSetup`, `login(email, password)`, `loginTotp`, `acceptInvite`, `confirmInvite`, the MFA token field, `csrfValue` and the `X-Requested-With` and `X-Client` headers on the token calls. Keep `X-Requested-With` and `X-Client` on the api calls in `send`, because the api CORS rules list them.
- Add the constructor argument `OidcFlow oidc`.
- `login({bool silent = false})` calls `oidc.authorize()`. With a result, it calls `_exchange` with `grant_type=authorization_code`.
- `completeWebCallback(OidcResult result)` calls `_exchange` too. `main.dart` calls it on the web start (Task 8).
- `_exchange(Map<String, String> form)` POSTs the form to `config.auth('/oauth/token')` with `Content-Type: application/x-www-form-urlencoded`. It reads `access_token`, `expires_in`, `refresh_token` and `id_token`. If `refresh_token` is missing, it throws `AuthException('no_refresh_token')` and keeps the state. It takes the user ID from the `sub` of the access token payload (base64url decode of the middle part). It saves `userId`, `refreshToken` and `idToken` (on the web, only `userId`, and it keeps the two tokens in private fields).
- `_refresh()` POSTs `grant_type=refresh_token`, `refresh_token` and `client_id`. On a 400 with `error` `invalid_grant`, it clears the session and emits `revoked`, as it does for `session_revoked` today. On other errors, it keeps the session and rethrows. Remove the `status 401` branch, because the token endpoint does not use 401 for a public client.
- `logout()` POSTs `token`, `token_type_hint=refresh_token` and `client_id` to `config.auth('/revoke')` in a `try`, then calls `oidc.endSession(session.idToken)` in a `try`, then `_clear()`. On the web, `endSession` leaves the page, so `_clear()` runs before `endSession` there.

In `app/ios/Runner/Info.plist` and `app/macos/Runner/Info.plist`, add `CFBundleURLTypes` with the scheme `todogrande`. Do the other platform setup that the `flutter_appauth` README asks for, for iOS and macOS.

Change `app/lib/main.dart` to pass `oidc: platformOidcFlow(config)` to `AuthClient`.

- [ ] **Step 5: Run the tests to make sure they pass**

Run: `cd app && flutter analyze && flutter test test/data/auth/`
Expected: PASS.

---

### Task 8: Login screen, router and web start

**Files:**
- Modify: `app/lib/ui/screens/login_screen.dart`
- Delete: `app/lib/ui/screens/invite_screen.dart`, `app/test/ui/screens/invite_screen_test.dart`
- Modify: `app/lib/app/router.dart:6,21,37-61`
- Modify: `app/lib/main.dart`
- Test: `app/test/ui/screens/login_screen_test.dart`, `app/test/ui/shell_test.dart` (only if it routes to `/invite`)
- Type: frontend

- [ ] **Step 1: Write the failing tests**

In `app/test/ui/screens/login_screen_test.dart`, replace the email, password and code tests with:
- `shows one log in button`: the screen has a button `Log in` and no text field.
- `tap logs in`: with an `AuthClient` on a `FakeOidcFlow` and a `MockClient` token endpoint, a tap on `Log in` calls `onLoggedIn` one time.
- `cancel stays on the screen`: `FakeOidcFlow` returns `null`. After the tap, `onLoggedIn` is not called and the screen shows no error.
- `error shows a message`: the token endpoint answers 503. After the tap, the screen shows `Cannot reach the login server. Try again.`
- `failed status shows the reason`: with `auth.status.value` `AuthStatus.failed`, the screen shows `Your login ended. Log in again.` above the button.

- [ ] **Step 2: Run the tests to make sure they fail**

Run: `cd app && flutter test test/ui/screens/login_screen_test.dart`
Expected: FAIL.

- [ ] **Step 3: Write the minimal implementation**

`app/lib/ui/screens/login_screen.dart`: one `Log in` button that calls `auth.login()`, shows a progress state while it runs, and calls `onLoggedIn` when the status is `loggedIn`. On an `http.ClientException` or an `AuthException`, it shows `Cannot reach the login server. Try again.` When the status is `AuthStatus.failed`, it shows `Your login ended. Log in again.` Use the kit widgets that the screen uses today. Remove the email, password, code and recovery code fields and their state.

`app/lib/app/router.dart`: remove the `invite` route, `Routes.invite` and the import of `invite_screen.dart`. In `redirect`, only `Routes.login` is open.

`app/lib/main.dart`: before `runApp`, on the web, call `takeCallback()` of the web flow. With a code result, `await auth.completeWebCallback(result)` and catch its errors. With `login_required`, set `auth.status.value` to `AuthStatus.failed` when `session.hasUser`, so the local data stays and the login screen shows the reason. With no callback, when `session.hasUser` and the browser is online (`window.navigator.onLine`), call `auth.login(silent: true)`. That leaves the page for a `prompt=none` redirect and comes back to `/auth/callback` with a code or with `login_required`. When the browser is offline, open with the local data, as today. On native builds, keep the current start: `auth.refresh()` when `session.hasUser`.

Delete `app/lib/ui/screens/invite_screen.dart` and `app/test/ui/screens/invite_screen_test.dart`.

- [ ] **Step 4: Run the tests to make sure they pass**

Run: `cd app && flutter analyze && flutter test`
Expected: PASS.

---

### Task 9: End-to-end tests through the auth host

**Files:**
- Modify: `e2e/helpers.ts`
- Create: `e2e/auth.ts`
- Create: `e2e/scripts/token.mjs`
- Delete: `e2e/maestro/new-user.mjs`
- Modify: `e2e/maestro/smoke.yaml`
- Modify: `app/integration_test/helpers.dart`, `app/integration_test/app_test.dart`
- Modify: `Makefile:47-65`
- Type: both

The auth page is HTML, not Flutter, so the steps on it use normal Playwright `fill` and `click`. The labels come from open question 2.

- [ ] **Step 1: Make users on the auth service**

In `e2e/auth.ts`, add:
- `authURL`: `process.env.E2E_AUTH_URL ?? 'http://localhost:27090'`.
- `newUser(name)`: makes the email from the lower-case name, the time in ms and `@example.com`, as the old helper does. Makes a random base32 TOTP secret with `new OTPAuth.Secret().base32`. Runs `docker compose -p todo-grande-e2e exec -T auth-server /auth-server admin create-user --email <email> --password <e2e password> --totp-secret <secret>`, and fails with the command output if the exit code is not 0. Returns `{ email, name, password, secret }`. It opens no browser, so its signature stays the same and the specs do not change.
- `logInOnAuthPage(page, user)`: if the page is on the auth host and shows `Email`, fills `Email` and `Password` and clicks `Log in`. Then fills `Code` with `totp(user.secret)` and clicks `Verify`. If the page shows the rate limit text of the auth host, waits 7 s and clicks again, at most 10 times.

In `e2e/helpers.ts`:
- Remove `post`, the old `newUser` and `tapPastRateLimit`. Re-export `newUser` from `auth.ts`.
- `logIn(page, user)`: opens `/login`. If `Add a task` is visible, returns. Else taps `Log in`, waits for the URL to start with `authURL`, calls `logInOnAuthPage`, and waits until `Add a task` is visible on the app origin.
- `userId(email)` still reads `users` in the todo database. A user has a row only after the first api request, so call it only after `logIn`.
- `serverDown` and `serverUp` do not stop `auth-server`. A test of the offline sync keeps working with tokens from the auth host.

The unit tests of Task 7 cover a revoked session (`invalid_grant`). The web build loses its refresh token on a reload, so an e2e test of a revoke on the web gets `login_required` and does not test the same path.

- [ ] **Step 2: Get a refresh token for the native tests**

Create `e2e/scripts/token.mjs`. It takes a name and calls `newUser`. Then it runs the code flow in a headless Chromium page: it opens `${authURL}/authorize` with `client_id=todo-grande`, `redirect_uri=http://localhost:28088/auth/callback`, `scope=openid email offline_access`, a PKCE challenge and a state. It calls `logInOnAuthPage`, waits for the URL `http://localhost:28088/auth/callback?code=...`, and aborts that navigation, so the app does not load and use the code. It POSTs the code to `${authURL}/oauth/token` and prints `--dart-define=E2E_REFRESH_TOKEN=<token> --dart-define=E2E_EMAIL=<email>` for Flutter, or `-e EMAIL=... -e PASSWORD=... -e SECRET=...` for Maestro with the flag `--maestro`. The refresh token belongs to the client, not to the redirect URI, so the native app can use it.

- [ ] **Step 3: Change the native integration test**

In `app/integration_test/helpers.dart`, remove `inviteToken`, `inviteEmail` as an invite, `_post` and `acceptInvite`. Add `const refreshToken = String.fromEnvironment('E2E_REFRESH_TOKEN')` and `const email = String.fromEnvironment('E2E_EMAIL')`. In `app/integration_test/app_test.dart`, write the refresh token into the `MemoryStore` under `todo_grande.refreshToken`, and a random UUID under `todo_grande.userId`, before `startApp`. With a user ID in the store, the app starts with `auth.refresh()`, and the refresh replaces the user ID with the `sub` of the new access token. Remove the login screen steps. Keep the rest of the test.

- [ ] **Step 4: Change the Makefile and Maestro**

In the `Makefile`, replace `E2E_INVITE` with `E2E_TOKEN = defines=$$(cd e2e && node scripts/token.mjs You) || exit 1`, and use `$$defines` in `e2e-macos` and `e2e-ios` as today. In `e2e-maestro`, use `node scripts/token.mjs Maestro --maestro`. Delete `e2e/maestro/new-user.mjs`.

In `e2e/maestro/smoke.yaml`, wait for `Log in|Add a task`. Log out in the same way as today, then wait for `Log in`. Tap `Log in`. Accept the iOS dialog that asks to use `localhost` for the login (tap `Continue`). On the auth page, tap `Email`, input `${EMAIL}`, tap `Password`, input `${PASSWORD}`, tap `Log in`, wait for `Code`, run `totp.js`, input the code and tap `Verify`. Then wait for `Add a task` and `.*0 pending` as today.

- [ ] **Step 5: Run the e2e suites**

Run: `make e2e-stack-down; make e2e-stack-up && make e2e-web`
Expected: all Playwright tests pass.

Run: `make e2e-macos`
Expected: PASS.

Run: `make e2e-maestro`
Expected: the flow passes on the simulator.

The cross-app single sign-on test (log in to money-tracker, open todo-grande, no login page) is in the money-tracker plan, because this stack does not run money-tracker.

---

### Task 10: Docs

**Files:**
- Modify: `README.md:10` and the command table
- Type: backend

- [ ] **Step 1: Change the README**

In `README.md`, change the `api/` row to `Go api: sync upload, shared lists and Google Calendar sync. Logins come from the central auth service.` Add one row for `deploy/compose/auth-clients.yaml`: `The todo-grande client of the local auth service`. In the `stack-up` row, add that the stack starts the auth service on port 17090 and that `DISABLE_TOTP=true make stack-up` turns off TOTP on the local auth service. Add a short section `Users`: run `docker compose -f deploy/compose/docker-compose.yml exec auth-server /auth-server admin invite --email <email>` and open the printed URL. The production users come from the auth service, see the home-infrastructure docs.

- [ ] **Step 2: Check for old names**

Run: `grep -rnE "tgapi admin|/api/auth/|tg_refresh|TOTP_ENC_KEY|JWT_PRIVATE_KEY_PEM|go-shares|com\.kyosifov\.todogrande:" --exclude-dir=node_modules --exclude-dir=docs . | grep -v "\.lock"`
Expected: one tracked hit, the `TOTP_ENC_KEY` line in `deploy/compose/auth.env.example`. The local auth-server needs that key. Hits in ignored files (`api/go.work`, `deploy/compose/*.env`, build output) do not count.
