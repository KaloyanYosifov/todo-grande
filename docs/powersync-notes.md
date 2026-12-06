# PowerSync notes

These are the findings of the Task 1 spike. The spike code was in `spike/` and was deleted in Task 2. Commit `1c25670` has it.

Question: does `powersync` 2.6.x with `drift_sqlite_async` work on Flutter web, the iOS simulator and macOS against a self-hosted PowerSync service with Sync Streams?

## Result

| Platform | psql insert shows in the list | Add makes a Postgres row | Reload offline still shows the items | Result |
|---|---|---|---|---|
| macOS 27.2.1 | yes, 734 ms | yes | not in scope | works |
| iOS simulator "iPhone 17e" (iOS 27.1) | yes, 892 ms | yes | not in scope | works |
| Web (Chromium from Playwright 1.64) | yes, about 100 ms after psql returns | yes | data: yes. Full browser offline: no, see below | sync and local data work. Offline app start fails |

The plan asks for a psql insert to show within 3 s. All platforms were below 1 s.

### Web offline reload

- Reload with the PowerSync service and the token server unreachable (requests to ports 47080 and 47081 aborted): PASS. The psql row and the Add row show from the local database.
- Reload with the browser offline (`context.setOffline(true)`, then `page.reload()`): FAIL with `net::ERR_INTERNET_DISCONNECTED`. The browser cannot load `index.html`, so no app code runs.
- Cause: Flutter 3.47 does not ship an offline service worker. `build/web/flutter_service_worker.js` only unregisters itself. A `Cache-Control: max-age=3600` header on the static files did not help: Chromium in offline mode did not serve the page from the HTTP cache on reload or on a new `goto`.
- Effect: the local PowerSync data survives a reload, but the app cannot start with no network.

### Decision

The user accepted this limit: the web app needs the network to open, then it works offline. Do not add a service worker. The web e2e tests use `context.setOffline(true)` only after the page is open, and never reload while offline.

## Versions

- Flutter 3.47.8 (the plan says 3.47.9, 3.47.8 is installed), Dart 3.13.7
- `powersync` 2.6.3 (it pulls `powersync_flutter_libs` 0.5.0+eol), `sqlite_async` 0.14.8, `sqlite3` 3.5.2
- `drift` 2.35.4, `drift_dev` 2.35.3, `drift_sqlite_async` 0.3.1
- PowerSync service `journeyapps/powersync-service:1.29.1`, config `sync_config` with `config.edition: 3` and one stream with `auto_subscribe: true`
- PostgreSQL 17.12 (`postgres:17`)
- Token server: Go 1.26 (`golang:1.26` image), pgx v5.13.0

## Notes

- The drift table uses `tableName` `items` and an empty `onCreate`, so drift does not create tables. Drift `watch()` updates on sync changes with no `transformTableUpdates`.
- A drift insert into the PowerSync view `items` goes into the upload queue.
- macOS needs `com.apple.security.network.client` in both entitlements files. iOS got `NSAllowsLocalNetworking` for the `http://localhost` backend.

## Web files from `dart run powersync:setup_web`

- `web/powersync_db.worker.js` (from the powersync-v2.6.3 GitHub release)
- `web/sqlite3.wasm`

The app starts one worker, `powersync_db.worker.js`, from the same origin. It does not use a `blob:` worker.

## CSP needs (web)

The app ran with no CSP violations and all sync checks passed with this policy, served on the HTML and built with `flutter build web --no-web-resources-cdn`:

```
default-src 'self';
script-src 'self' 'wasm-unsafe-eval';
worker-src 'self';
connect-src 'self' <PowerSync URL> <api URL>;
style-src 'self' 'unsafe-inline';
img-src 'self';
font-src 'self'
```

- `wasm-unsafe-eval`: `sqlite3.wasm` and CanvasKit. Without it Chromium reports `script-src wasm-eval`.
- `worker-src 'self'`: `powersync_db.worker.js`. `blob:` is not needed.
- `connect-src`: the PowerSync service over HTTP (the Rust sync client uses HTTP streaming, `ws:` was not needed) and the api.
- `style-src 'unsafe-inline'`: the Flutter engine sets inline styles.
- Without `--no-web-resources-cdn`, Flutter loads CanvasKit from `www.gstatic.com`. A build with the CDN also fetched a Roboto font from `fonts.gstatic.com`. Build with `--no-web-resources-cdn` to keep everything on `'self'`.

## Sync Streams config check (Task 11)

`journeyapps/powersync-service:1.29.1` loads `sync/sync-config.yaml` with no error, including the nested `IN` subquery of `my_profiles`. Checked on the e2e stack: the service replicated all published tables and `/probes/liveness` returned 200.
