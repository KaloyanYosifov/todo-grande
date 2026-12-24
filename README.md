# Todo Grande

Offline-first tasks and notes for two people, with shared lists and a two-way sync with Google Calendar and Apple Calendar. The app runs on iOS, macOS and the web. The data syncs to a self-hosted backend.

## Parts of the repo

| Path | Contents |
|---|---|
| `app/` | Flutter app for iOS, macOS and the web |
| `api/` | Go api: sync upload, shared lists, and Google and Apple Calendar sync. Logins come from the central auth service. |
| `api/cmd/fakegoogle/` | Fake Google OAuth and Calendar server for the tests and the e2e stack |
| `schema/` | JSON Schemas for the synced records, and the code generator for Go and Dart types |
| `sync/` | PowerSync Sync Streams |
| `e2e/` | End-to-end tests: Playwright (web) and cross-user scenarios |
| `deploy/docker/` | Dockerfiles and the nginx config for the web image |
| `deploy/compose/` | Local stack: PostgreSQL, PowerSync, the api, the fake Google server, a CalDAV server in place of iCloud, and the web app |
| `deploy/compose/auth-clients.yaml` | The todo-grande client of the local auth service |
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
| `make stack-up` | Builds and starts the local stack with Docker Compose, and waits until it is healthy. The stack starts the auth service on port 17090. `DISABLE_TOTP=true make stack-up` turns off TOTP on the local auth service |
| `make stack-down` | Stops the local stack and deletes its volumes |
| `make ios-device IOS_TEAM=<id> IOS_DEVICE=<name or id>` | Builds a release of the iOS app for the production backend and installs it on a real device. `IOS_TEAM` is the id of your Apple developer team. `xcrun devicectl list devices` shows the devices. Set `IOS_API_URL`, `IOS_POWERSYNC_URL` and `IOS_AUTH_URL` for a different backend |
| `make e2e-stack-up` | Starts the e2e stack: a second Compose project (`todo-grande-e2e`) with its own database, on its own ports (api 28080, PowerSync 28081, fake Google 28099, fake iCloud 28232, web 28088) |
| `make e2e-stack-down` | Stops the e2e stack and deletes its volumes |
| `make e2e-web` | Runs the Playwright web and cross-user suites against the e2e stack |
| `make e2e-macos` | Runs the Flutter integration tests on macOS against the e2e stack |
| `make e2e-ios` | Runs the Flutter integration tests on the `IOS_SIMULATOR` simulator (default "iPhone 17e") against the e2e stack |

## Users

To add a user to the local stack, run this command and open the URL that it prints:

```sh
docker compose -f deploy/compose/docker-compose.yml exec auth-server /auth-server admin invite --email <email>
```

The production users come from the auth service. See the home-infrastructure docs.

## Quick add

Quick add reads a date, a time, a length, a reminder and a list from the text. The rest of the text is the title. The line under the field shows the result before you save.

| Text | Result |
|---|---|
| `Call mom in 5 minutes` | "Call mom" 5 minutes from now, reminder at the time |
| `Water plants in two days at 18:30` | "Water plants" the day after tomorrow at 18:30, reminder 15 min before |
| `Dentist next monday at 13:00` | "Dentist" next Monday at 13:00, reminder 15 min before |
| `Pay rent on the 5th of may` | "Pay rent" on the next 5 May, with no time and no reminder |
| `Gym tomorrow at 7:00 90m` | "Gym" tomorrow from 7:00 to 8:30, reminder 15 min before |
| `Dinner fri 19:00 #us` | "Dinner" in the list "Us" on Friday at 19:00, reminder 15 min before |
| `remind 1h before Flight 16.12 08:30` | "Flight" on 16 December at 08:30, reminder 60 min before |
| `Vitamins every day 18:00` | "Vitamins" each day at 18:00, from today |
| `Take out the bins every tuesday at eight in the evening` | "Take out the bins" each Tuesday at 20:00 |
| `Standup notes every weekday` | "Standup notes" from Monday to Friday |
| `Gym every mon and thu 19:00` | "Gym" each Monday and Thursday at 19:00 |
| `Clean the oven every 2 weeks` | "Clean the oven" each second week, on the weekday of today |
| `Pay the rent every month on the 1st` | "Pay the rent" on the 1st of each month |
| `Water filter every 3 months after done` | "Water filter" today, then 3 months after each time that you finish it |

A time that is already past goes to tomorrow. A task with a time gets a reminder 15 minutes before, or at the time if it starts in less than 15 minutes. "Not a date" under the field keeps the date and time words in the title. A done task has no alarm in Google Calendar or Apple Calendar.

A date can have digits or words, with or without a year, and with a comma or a period after it: `28 april`, `April 28th, 2027`, `the twenty eighth of April, two thousand and twenty seven`, `wednesday, 28 april`, `28.04.2027`, `28/4/2027` or `2027-04-28`. In `4/5/2027` the day comes first. It can also be `by friday`, `friday next week`, `this weekend`, `the end of the month`, `on the 28th` or `two weeks from now`. After "before" and "until", the date also stays in the title.

A time can be `20:00`, `8 pm`, `at 8`, `at half past eight`, `at eight thirty`, `at noon`, `at midnight` or `tonight at 8`. An hour with no "pm" and no part of the day is on the 24-hour clock, so `at 8` is 08:00.

The microphone next to the field turns English speech into text. The speech stops 3 seconds after the last word, and the task is saved only with "Add" or Enter. The device or the browser does the recognition: Apple devices can send the audio to Apple, and Chrome sends it to Google. Firefox has no speech recognition. Brave needs "On-device speech recognition" in its privacy settings.

## Repeats

A repeat has one of two modes:

- "Fixed days": the task comes on the days of the rule, for example each Tuesday or on the 1st of each month. A month with fewer days uses its last day.
- "After done": the next task comes a set time after you finish the last one, for example 3 months after done.

The app saves the rule and the first task. The api makes the later tasks of a fixed repeat for the next 4 weeks, so that they show in the app and in Google Calendar and Apple Calendar. Today shows one row for each repeat, with the number of missed dates.

In a shared list, a repeat can take turns between two members. The first task is for the assignee, the next one for the second person, and so on. A skipped or a missed date also counts as a turn. If one of the two leaves the list, the turns stop.

"Skip or stop" in the task sheet skips one date or stops the repeat. A delete of a repeat task in Google Calendar or Apple Calendar skips that date too. A stop removes all open tasks of the repeat. The finished tasks stay. A change of a repeat task asks if the change is for that date only or also for the later dates.

The api makes the next task of an "after done" repeat. If you finish the task offline, the next task comes only after the sync.

## Apple Calendar

A user connects Apple Calendar in Settings with an app-specific password. The user makes the password on [account.apple.com](https://account.apple.com), and the Apple Account needs two-factor authentication. The api talks to iCloud over CalDAV and stores the password sealed. It writes only to the "Todo Grande" calendar that it makes.

If a user connects both Google and Apple, each task is in both calendars. A device that shows both accounts then shows each task two times. Hide one of the two "Todo Grande" calendars on that device.

| Setting | Default | What it does |
|---|---|---|
| `APPLE_CALDAV_URL` | `https://caldav.icloud.com` | The CalDAV server |
| `APPLE_POLL_INTERVAL` | `3m` | How often the api reads the Apple calendars |

Before a release, do the checks in `docs/google-smoke-test.md` and `docs/apple-smoke-test.md`.

## Requirements

- Flutter 3.47.9
- Go 1.26 or newer
- Node.js 24 (LTS) and npm
- Docker with Compose, for the local stack and the e2e tests
- Xcode, for iOS and macOS
