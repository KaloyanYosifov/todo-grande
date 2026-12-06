# Todo Grande

Offline-first tasks and notes for two people, with shared lists and a two-way Google Calendar sync. The app runs on iOS, macOS and the web. The data syncs to a self-hosted backend.

## Parts of the repo

| Path | Contents |
|---|---|
| `app/` | Flutter app for iOS, macOS and the web |
| `api/` | Go api: auth, invites and sync upload from go-shares, shared lists, Google Calendar sync |
| `api/cmd/fakegoogle/` | Fake Google OAuth and Calendar server for the tests and the e2e stack |
| `schema/` | JSON Schemas for the synced records, and the code generator for Go and Dart types |
| `sync/` | PowerSync Sync Streams |
| `e2e/` | End-to-end tests: Playwright (web) and cross-user scenarios |
| `deploy/docker/` | Dockerfiles and the nginx config for the web image |
| `deploy/compose/` | Local stack: PostgreSQL, PowerSync, the api, the fake Google server and the web app |
| `docs/` | Plans and notes |

## Commands

| Command | What it does |
|---|---|
| `make generate` | Generates `app/lib/data/generated/schema.g.dart` and `api/internal/schema/types_gen.go` from `schema/` |
| `make check-generated` | Runs `make generate`, then fails if the generated files differ from the committed files |
| `make generate-app` | Runs `build_runner` in `app/` (drift code) |
| `make test-api` | Runs the Go tests (`go -C api test ./...`) |
| `make test-app` | Runs `flutter analyze` and `flutter test` in `app/` |
| `make test` | Runs `test-api` and `test-app` |
| `make stack-up` | Builds and starts the local stack with Docker Compose, and waits until it is healthy |
| `make stack-down` | Stops the local stack and deletes its volumes |
| `make e2e-stack-up` | Starts the e2e stack: a second Compose project (`todo-grande-e2e`) with its own database, on the dev ports plus 10000 (api 28080, PowerSync 28081, fake Google 28099, web 28088) |
| `make e2e-stack-down` | Stops the e2e stack and deletes its volumes |
| `make e2e-web` | Runs the Playwright web and cross-user suites against the e2e stack |
| `make e2e-macos` | Runs the Flutter integration tests on macOS against the e2e stack |
| `make e2e-ios` | Runs the Flutter integration tests on the `IOS_SIMULATOR` simulator (default "iPhone 17e") against the e2e stack |

## Requirements

- Flutter 3.47.9
- Go 1.26 or newer
- Node.js 24 (LTS) and npm
- Docker with Compose, for the local stack and the e2e tests
- Xcode, for iOS and macOS

go-shares is a private module. Set this before you run Go commands:

```sh
export GOPRIVATE=github.com/KaloyanYosifov/*
```

Until go-shares `v0.1.0` has a tag, use a local go-shares checkout through `api/go.work` (git ignores it):

```sh
go -C api work init . <path to go-shares>
```
