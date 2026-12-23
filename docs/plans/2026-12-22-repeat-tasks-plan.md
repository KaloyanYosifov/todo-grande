# Repeat Tasks Implementation Plan

**Goal:** A user enters a chore or a bill once, and it comes back on the right day, for the right person, in the app and in Google Calendar and Apple Calendar.

**Architecture:** The app writes a repeat rule (`repeats`) and its first task. A new server worker makes all later tasks as normal `tasks` rows for the next 4 weeks and puts them in `calendar_outbox`, so the current Google and Apple workers send them. A saved rule never changes: "this and later" starts a new repeat that names the one it replaces, and the server ends the old one in the same step.

**Tech Stack:** Go 1.26, PostgreSQL, goose, PowerSync Sync Streams, Flutter (Dart), drift, Playwright, a fake Google server and Radicale (CalDAV) for the tests.

---

## Scope

Not in this release:

- A change of the rule in Google Calendar or Apple Calendar. A move or a delete there changes one date only.
- Turns between more than two people.
- Deletion of old finished tasks.
- Repeats by the hour or the minute, and rules such as "the second Tuesday of the month".

## Start point

Work on the branch `feature/quick-add-reminders`. Quick add, the default reminders and repeats then go out together, after the manual checks in `docs/google-smoke-test.md` and `docs/apple-smoke-test.md` pass.

The Go tests need Docker. With Colima, put these variables in front of the command: `DOCKER_HOST=unix://$HOME/.colima/default/docker.sock TESTCONTAINERS_DOCKER_SOCKET_OVERRIDE=/var/run/docker.sock`.

The Flutter commands set `TZ=Europe/Sofia`, as `make test-app` does.

## Behavior

All tasks below use these rules.

**The rule**

- A repeat has a mode: `fixed` or `after_done`.
- It has a unit (`day`, `week`, `month`, `year`) and a number `every` from 1 to 365.
- For `fixed` with the unit `week`, `weekdays` is the sum of 1 for Monday, 2 for Tuesday, 4, 8, 16, 32 and 64 for Sunday. It is null in all other cases.
- For `fixed` with the unit `month` or `year`, `month_day` is the day of the month from 1 to 31. It is null in all other cases. A month with fewer days uses its last day.
- `start_date` is the date of the first task. The first task is always occurrence 0, also when its date does not match the rule.
- The later dates of a `fixed` repeat are the dates of the rule after `start_date`. Weeks count from the Monday of the week of `start_date`. Months and years count from the month of `start_date`.
- `end_date` is the last possible date, or null.

**The original date**

- Each task of a repeat has `repeat_id` and `repeat_date`. `repeat_date` is the original date. A move of the task changes `date` and never `repeat_date`.
- The database accepts one task for each `repeat_id` and `repeat_date`.

**The server**

- "Today" is the day in the `time_zone` of the user who made the repeat. If the zone is missing or not valid, it is UTC.
- The window ends 28 days after today, and that day is part of the window.
- The server never makes the first task, and never makes a date before today.
- For `fixed`, `made_until` is the last date that the server made. The server makes only dates after it, so a skipped date never comes back.
- For `fixed`, if the window has no new date and the repeat has no open task with a `repeat_date` from today on, the server makes the next date of the rule, also outside the window.
- For `after_done`, the server makes a task only when the repeat has no open task. The date is the later of the local day of the last `done_at` and `skipped_on`, plus the wait. If a task of the repeat has that `repeat_date` already, the server uses the next free day.
- For `after_done`, an undo can leave two open tasks. The server then removes the one with the later `created_at`, if its `created_at` and `updated_at` are equal. If a person changed it, both stay.
- **Skip:** the app deletes the task. A delete of the event of an open repeat task in Google Calendar or Apple Calendar does the same.
- **Stop:** the app sets `deleted_at` on the repeat. The server then removes all open tasks of that repeat. Finished tasks stay.
- **This and later:** the app writes one new repeat with `replaces_id` (the old repeat) and `replaces_from` (the `repeat_date` of the changed task), and moves the task to it. If the server accepts the new repeat, it ends the old one in the same step: `end_date` becomes the day before `replaces_from`, so earlier open dates stay. If `replaces_from` is today or earlier, or is the first date, or the mode is `after_done`, the old repeat stops. If the server rejects the new repeat, the old one does not change.
- A second change of the same dates from another device is rejected with `repeat_changed`, so that no date exists twice. "Today" for a change is the day of the user who makes it.
- A new repeat makes no date up to `replaces_from`, also if its first task moved to an earlier day. `skip_dates` in `repeat_state` has the later dates of the old repeat that were finished or skipped, so that they do not come back.
- If the user does not change the date in the same save, a task that moved alone before keeps its original date, and the later dates do not follow it.
- A stop also stops the parts of the repeat that came before and after it through "this and later".
- An undo in a stopped repeat makes a plain task, on the server too.
- The server removes open tasks with a `repeat_date` after `end_date`.
- All tasks of a repeat are in its list. A task that moves alone to another list leaves the repeat, and that counts as a skip.
- All writers lock the repeat, then its tasks, then its `repeat_state`.
- **Turns:** `assignee_id` has the occurrences 0, 2, 4 and so on. `turn_with_id` has the occurrences 1, 3, 5 and so on. A skipped or missed date also counts as a turn.

**The app**

- The app hides the open tasks of a stopped repeat, and the dates that a newer repeat took over, at once and also offline.
- An undo of a finished task of a stopped repeat makes it a plain task.
- When Today shows the current day, each `fixed` repeat has at most one row outside "Done". An open task is due if its date is today or earlier. The due task with the latest `repeat_date` shows, and the older due tasks are hidden. A due task with a `repeat_date` before the latest finished one is hidden too.
- The missed count of a row is the number of its hidden due tasks after the latest finished one.
- "Upcoming" shows only the nearest later date of a repeat, and only if the repeat has no due row and no task that was finished today.
- On another day, the screen shows each open task of that day and hides only the tasks of stopped repeats.

## Files

| File | Responsibility |
|---|---|
| `api/internal/google/client.go`, `tokens.go`, `fake/fake.go` | Time limit, rate limit answers, and the search for an event of a task |
| `api/internal/calendar/push.go`, `poll.go`, `apple_poll.go`, `event_map.go` | One event after a lost answer, and a calendar delete as a skip |
| `schema/repeat.schema.json`, `schema/task.schema.json`, `schema/upload.schema.json`, `schema/version.json` | The synced records |
| `schema/testdata/repeat_dates.json` | Date cases that the Go test and the Dart test both read |
| `api/internal/db/migrations/00005_repeats.sql` | The tables `repeats` and `repeat_state`, and the new task columns |
| `api/internal/repeats/dates.go` | The dates of a rule |
| `api/internal/repeats/state.go` | Mark a repeat as due, note a skip, remove a task |
| `api/internal/repeats/maker.go` | The worker |
| `api/internal/upload/rules.go`, `registry.go` | What the app can write |
| `api/internal/lists/store.go` | Turns stop when a member leaves |
| `app/lib/domain/repeat.dart` | The rule in the app: dates and words |
| `app/lib/domain/quick_add.dart` | The "every" phrases |
| `app/lib/data/repos/repeats_repo.dart` | Start, change and stop a repeat |
| `app/lib/data/repos/tasks_repo.dart`, `calendar_repo.dart`, `lists_repo.dart` | Rows of Today, hidden tasks, and list deletes in parts |
| `app/lib/ui/screens/repeat_sheet.dart` | The Repeat screen and the two questions |
| `app/lib/ui/screens/today_screen.dart`, `task_sheet.dart` | Rows, preview and the Repeat row |
| `app/lib/ui/kit/` | The weekday buttons, and an icon and an alert text in a row |

---

### Task 1: Time limit and rate limits of Google requests

The Google client has no time limit, so one request that hangs stops all pushes. Google also sends a rate limit as a 403, and the client reads that as permanent.

**Files:**
- Modify: `api/internal/google/client.go:26-39`, `:137-208`
- Modify: `api/internal/google/tokens.go` (`TokenSource`)
- Modify: `api/internal/google/fake/fake.go` (`apiError`, `api`, `fakeFail`)
- Create: `api/internal/google/export_test.go`
- Test: `api/internal/google/client_test.go`, `api/internal/calendar/push_test.go`
- Type: backend

- [x] **Step 1: Let the fake give a reason**

`POST /_fake/fail/{n}` gets an optional query value `reason`. The error body of a pending failure then has `error.errors` with one object that has this `reason`, as the Calendar API does. With no `reason`, the body stays as it is now.

- [x] **Step 2: Write the failing tests**

In `client_test.go`:

1. `TestRateLimit403IsTemporary`: with `/_fake/fail/1?status=403&reason=rateLimitExceeded`, `ListCalendars` gives an `APIError` with `Temporary()` true. The same for `userRateLimitExceeded`. With `reason=forbidden` and with no reason, `Temporary()` is false.
2. `TestRequestTimeout`: set the request timeout to 50 ms with the helper of `export_test.go`. Start an `httptest` server whose handler waits until the request context ends. `ListCalendars` returns an error in less than 2 seconds.
3. `TestTokenRequestTimeout`: the same for a token endpoint that waits. Use a `TokenStore` with that token URL and a stored refresh token, and call `Token()` on the source.
4. `TestLongRetryAfterDoesNotSleep`: an `httptest` server answers 429 with `Retry-After: 3600`. The call returns a temporary `APIError`, and `Sleep` is never called.

In `push_test.go`, add `TestPushKeepsTheRowOnA403RateLimit`: with a 403 and the reason `rateLimitExceeded`, a push keeps the outbox row with `attempts` 1, and `task_events` has no row with the status `error`.

- [x] **Step 3: Run the tests to verify that they fail**

Run: `go -C api test ./internal/google/ ./internal/calendar/ -run 'TestRateLimit403|TestRequestTimeout|TestTokenRequestTimeout|TestLongRetryAfter|TestPushKeepsTheRowOnA403' -v`
Expected: FAIL. The first run does not compile, because the helper of `export_test.go` has no variable to change yet.

- [x] **Step 4: Implement**

- Add a package variable `requestTimeout` of 20 seconds, the same value as in `api/internal/apple/client.go`. `export_test.go` has one function that sets it and returns a function that restores it.
- In `NewClient`, set `Timeout` of the HTTP client to `requestTimeout`.
- In `TokenStore.TokenSource`, give the OAuth config a context whose `oauth2.HTTPClient` value is a client with the same timeout. The token refresh does not use the context of the request.
- Add `Reason` to `APIError` and read it from the first item of `error.errors`. `Temporary` is also true for a 403 with the reason `rateLimitExceeded` or `userRateLimitExceeded`.
- In `do`, if `Retry-After` is longer than `requestTimeout`, return the 429 error and do not wait. The outbox has its own waits.

- [x] **Step 5: Run the tests to verify that they pass**

Run: `go -C api test ./internal/google/... ./internal/calendar/`
Expected: PASS

---

### Task 2: One Google event after a lost answer

The insert has no id, and the api stores the event id only after the answer. If the answer is lost, the next try makes a second event.

**Files:**
- Modify: `api/internal/google/client.go` (new method `FindTaskEvent`)
- Modify: `api/internal/google/fake/fake.go` (`listEvents`, `insertEvent`, a new control endpoint)
- Modify: `api/internal/calendar/push.go:134-265`
- Test: `api/internal/google/client_test.go`, `api/internal/calendar/push_test.go`
- Type: backend

- [x] **Step 1: Extend the fake**

- `listEvents` accepts `privateExtendedProperty=<key>=<value>` and returns only events whose private extended properties have that value.
- `POST /_fake/lose-insert/{n}`: the next `n` inserts store the event and answer 503.

- [x] **Step 2: Write the failing tests**

1. In `client_test.go`, `TestFindTaskEvent`: insert two events with different task ids. `FindTaskEvent` returns the event of the given task id. It returns `ErrNotFound` for an unknown task id and for a deleted event.
2. In `push_test.go`, `TestPushAfterALostAnswerMakesNoSecondEvent`: connect user A, add a task, call `/_fake/lose-insert/1` and push. Move the outbox row to a due time and push again. Assert that there is one event, that `task_events` has its id and the status `ok`, and that the outbox is empty.
3. In `push_test.go`, `TestFirstPushDoesNotSearch`: count the GET requests on the events path during the first push of a task. The count is 0.

- [x] **Step 3: Run the tests to verify that they fail**

Run: `go -C api test ./internal/google/ ./internal/calendar/ -run 'TestFindTaskEvent|TestPushAfterALostAnswer|TestFirstPushDoesNotSearch' -v`
Expected: FAIL. `FindTaskEvent` does not exist, and the second test finds two events.

- [x] **Step 4: Implement**

- `FindTaskEvent(ctx, calendarID, taskID)` lists the events with the private property `TaskPropKey` and returns the first one that is not cancelled, or `ErrNotFound`.
- `upsert` gets to know if a `task_events` row exists. If there is no row, it inserts one with the status `pending` and no `google_event_id` before the insert in Google. If there is a row with no `google_event_id`, it calls `FindTaskEvent` first. If that finds an event, `upsert` patches it. If it gives `ErrNotFound`, `upsert` inserts. An error of the search goes through the same rules as an error of the insert.

- [x] **Step 5: Run the tests to verify that they pass**

Run: `go -C api test ./internal/google/... ./internal/calendar/`
Expected: PASS, also `TestPushRetryLater`, `TestPushError` and `TestPushRevoked`.

---

### Task 3: A new time zone or a new connection sends only current tasks

Repeats make many finished tasks. A time zone change or a new connection now sends all of them again.

**Files:**
- Modify: `api/internal/upload/rules.go:62-81` (`queueZoneChange`)
- Modify: `api/internal/google/connect.go:250-258`
- Modify: `api/internal/apple/connect.go:210-219`
- Test: `api/internal/upload/upload_test.go`, `api/internal/google/connect_test.go`, `api/internal/calendar/apple_test.go`
- Type: backend

A task is current if its `date` is `CURRENT_DATE - 1` or later. The one day covers the time zones.

- [x] **Step 1: Write the failing tests**

- In `TestTimeZoneChangeQueuesThePush`, use a date that is 7 days after `CURRENT_DATE`. Add a second task with an event that is 7 days before `CURRENT_DATE`. After the zone change, only the first task is in `calendar_outbox`.
- In `TestReconnectFindsEventsAndQueuesTasks`, use a date that is 7 days after today for the task and the event. Add a task from 7 days ago with no event. After the connect, it is not in the outbox. Also add a task from 7 days ago with a `task_events` row, assigned to another user. It is in the outbox, because its event must go away.
- In `apple_test.go`, add `TestAppleConnectQueuesOnlyCurrentTasks` with the same three cases for `apple_outbox` and `apple_task_events`.

- [x] **Step 2: Run the tests to verify that they fail**

Run: `go -C api test ./internal/upload/ ./internal/google/ ./internal/calendar/ -run 'TestTimeZoneChange|TestReconnectFinds|TestAppleConnectQueues' -v`
Expected: FAIL. The outbox also has the old tasks.

- [x] **Step 3: Implement**

- `queueZoneChange` joins `tasks` and takes only current tasks.
- In both connect functions, the part for the tasks of the user takes only current tasks. The part for tasks that have an event leaves out a task only if it has an old date, is not deleted, is in a list of the user, and has no assignee or this user as assignee. Such an event is correct already.

- [x] **Step 4: Run the tests to verify that they pass**

Run: `go -C api test ./internal/upload/ ./internal/google/ ./internal/calendar/ ./internal/apple/`
Expected: PASS. If another test uses a fixed date in the past for one of these three paths, change its date to one relative to today.

---

### Task 4: The data: schema, migration and sync

**Files:**
- Create: `schema/repeat.schema.json`
- Modify: `schema/task.schema.json`, `schema/upload.schema.json:27`, `schema/version.json`
- Create: `api/internal/db/migrations/00005_repeats.sql`
- Modify: `api/internal/schema/validate.go:19-35`
- Modify: `api/internal/upload/registry.go:28-63`
- Modify: `sync/sync-config.yaml`
- Modify: `app/lib/data/db/app_database.dart`
- Generated: `api/internal/schema/types_gen.go`, `api/internal/schema/json/`, `app/lib/data/generated/schema.g.dart`, `app/lib/data/db/app_database.g.dart`
- Test: `api/internal/db/migrate_test.go`, `api/internal/upload/streams_test.go`
- Type: both

- [x] **Step 1: Write the failing tests**

In `migrate_test.go`, add `repeats` to `syncedTables` between `profiles` and `task_events`, and `repeat_state` to `serverTables`. Add `repeat_state` to `serverOnlyTables` in `streams_test.go`. Add `TestOneTaskForEachRepeatDate` in `migrate_test.go`: a second task with the same `repeat_id` and `repeat_date` gives the PostgreSQL error 23505, and two tasks with both columns null are fine.

- [x] **Step 2: Run the tests to verify that they fail**

Run: `go -C api test ./internal/db/ ./internal/upload/ -run 'TestCoreTables|TestOneTask|TestStreamsCover' -v`
Expected: FAIL with "table repeats does not exist".

- [x] **Step 3: Write the schemas**

`repeat.schema.json` has the title `Repeat`. Required: `id`, `list_id`, `mode`, `unit`, `every`, `start_date`, `title`, `created_by`. Properties:

| Property | Type |
|---|---|
| `id`, `list_id`, `created_by` | uuid |
| `mode` | string, enum `fixed`, `after_done` |
| `unit` | string, enum `day`, `week`, `month`, `year` |
| `every` | integer, 1 to 365 |
| `weekdays` | integer or null, 1 to 127 |
| `month_day` | integer or null, 1 to 31 |
| `start_date` | date |
| `end_date` | date or null |
| `title`, `body_md`, `time`, `duration_min`, `reminder_min`, `assignee_id` | the same types and limits as in `task.schema.json` |
| `turn_with_id` | uuid or null |
| `replaces_id` | uuid or null |
| `replaces_from` | date or null |
| `error` | string or null, `readOnly`, "Set by the server." |
| `created_at`, `updated_at` | as in `task.schema.json` |
| `deleted_at` | date-time or null |

In `task.schema.json`, add `repeat_id` (uuid or null) and `repeat_date` (date or null). In `upload.schema.json`, add `repeats` to the enum of `table`. In `version.json`, set both numbers to 2, so that an old app must update before it uploads again.

- [x] **Step 4: Write the migration**

`00005_repeats.sql`, with Up and Down in the style of `00004_apple_calendar.sql`:

- `repeats` with the columns of the schema and the same checks. `list_id` references `lists` with `ON DELETE CASCADE`, `created_by` references `users` with `ON DELETE CASCADE`, and `assignee_id` and `turn_with_id` reference `users` with `ON DELETE SET NULL`.
- `tasks` gets `repeat_id uuid REFERENCES repeats (id) ON DELETE SET NULL` and `repeat_date date`, and a unique index on both.
- `repeat_state` is server-only: `repeat_id uuid PRIMARY KEY REFERENCES repeats (id) ON DELETE CASCADE DEFERRABLE INITIALLY DEFERRED`, `due_at timestamptz NOT NULL DEFAULT now()`, `attempts integer NOT NULL DEFAULT 0`, `made_until date`, `made integer NOT NULL DEFAULT 0`, `skipped_on date`. The key is deferred because the upload rule writes this row before the repeat. Add an index on `due_at`.
- Add `repeats` to the publication `powersync` and grant `SELECT` to `powersync_repl`.

The server columns are in their own table, so that a run of the worker does not send the repeat to each device again.

- [x] **Step 5: Connect the parts**

- `validate.go`: map `repeats` to `repeat.schema.json`.
- `registry.go`: add `repeats` with the columns of `schema.Repeat` without `error`, the mode `ReadWrite` and `listScope()`.
- `sync-config.yaml`: add the stream `my_repeats` in the part "By list membership", with the same query as `my_tasks` on `repeats`.
- `app_database.dart`: add `RepeatsTable`.

- [x] **Step 6: Generate the code**

Run: `make generate && make generate-app`
Expected: both end with no error, and `git status` shows the generated files. If `make generate-app` hangs, run `cd app && dart run build_runner build --delete-conflicting-outputs --force-jit`.

- [x] **Step 7: Run the tests to verify that they pass**

Run: `go -C api test ./internal/db/ ./internal/schema/ ./internal/upload/ && make test-app`
Expected: PASS

---

### Task 5: The dates of a rule in Go

**Files:**
- Create: `schema/testdata/repeat_dates.json`
- Create: `api/internal/repeats/dates.go`
- Test: `api/internal/repeats/dates_test.go`
- Type: backend

- [x] **Step 1: Write the shared cases**

`repeat_dates.json` has two lists. `fixed` has the rule and the first later dates:

| Name | Rule | Later dates |
|---|---|---|
| each day | day, 1, start 2026-12-22 | 2026-12-23, 12-24, 12-25 |
| each third day | day, 3, start 2026-12-22 | 2026-12-25, 12-28, 12-31 |
| each day over a clock change | day, 1, start 2027-03-27 | 2027-03-28, 03-29, 03-30 |
| each Tuesday | week, 1, weekdays 2, start 2026-12-22 | 2026-12-29, 2027-01-05, 01-12 |
| each second Tuesday | week, 2, weekdays 2, start 2026-12-22 | 2027-01-05, 01-19, 02-02 |
| Monday and Thursday | week, 1, weekdays 9, start 2026-12-24 | 2026-12-28, 12-31, 2027-01-04 |
| Monday and Thursday, each second week | week, 2, weekdays 9, start 2026-12-24 | 2027-01-04, 01-07, 01-18 |
| the first date is not in the rule | week, 1, weekdays 32, start 2026-12-22 | 2026-12-26, 2027-01-02, 01-09 |
| Monday to Friday | week, 1, weekdays 31, start 2026-12-25 | 2026-12-28, 12-29, 12-30 |
| the 31st | month, 1, month_day 31, start 2027-01-31 | 2027-02-28, 03-31, 04-30 |
| the 31st from a short month | month, 1, month_day 31, start 2027-02-28 | 2027-03-31, 04-30, 05-31 |
| the 31st in a leap year | month, 1, month_day 31, start 2028-01-31 | 2028-02-29, 03-31, 04-30 |
| each third month | month, 3, month_day 15, start 2026-12-15 | 2027-03-15, 06-15, 09-15 |
| 29 February | year, 1, month_day 29, start 2028-02-29 | 2029-02-28, 2030-02-28, 2031-02-28, 2032-02-29 |
| an end date | week, 1, weekdays 2, start 2026-12-22, end 2027-01-05 | 2026-12-29, 2027-01-05, and no more |

`after` has a date, the wait and the result:

| Date | Wait | Result |
|---|---|---|
| 2026-12-22 | 3 months | 2027-03-22 |
| 2027-01-31 | 1 month | 2027-02-28 |
| 2028-02-29 | 1 year | 2029-02-28 |
| 2026-12-22 | 2 weeks | 2027-01-05 |
| 2026-12-31 | 1 day | 2027-01-01 |

- [x] **Step 2: Write the failing test**

In `dates_test.go`, `TestRepeatDates` reads `../../../schema/testdata/repeat_dates.json` and has one subtest for each case. For each `fixed` case it also checks that the occurrence numbers are 1, 2, 3 and so on. `TestAssigneeOf` checks that the numbers 0, 1, 2, 3 give A, B, A, B with turns, and A each time with no turns.

- [x] **Step 3: Run the test to verify that it fails**

Run: `go -C api test ./internal/repeats/ -v`
Expected: FAIL, because the package has no code.

- [x] **Step 4: Implement**

- A type `Rule` with the fields of the rule, `AssigneeID` and `TurnWithID`. Dates are `time.Time` at midnight UTC, so that a clock change has no effect.
- A method that yields the later dates with their occurrence numbers in order. It stops after `end_date`, and the caller stops it in all other cases.
- A function `After` that adds the wait to a date. Months and years keep the day and use the last day of a shorter month.
- A method `AssigneeOf` for an occurrence number.

Do not use `rrule-go`: it skips a month with no day 31.

- [x] **Step 5: Run the test to verify that it passes**

Run: `go -C api test ./internal/repeats/ -v`
Expected: PASS

---

### Task 6: Upload rules for repeats

**Files:**
- Create: `api/internal/repeats/state.go`
- Modify: `api/internal/upload/rules.go`
- Test: `api/internal/upload/repeats_test.go`
- Type: backend

- [x] **Step 1: Write the failing tests**

In a new file `repeats_test.go` with the `setup`, `op`, `apply`, `applied`, `rejected` and `count` helpers of the package:

1. `TestCreateRepeat`: A creates a weekly repeat in the shared list, and then a task with its `repeat_id` and `repeat_date`. Both are applied, and `repeat_state` has one row that is due.
2. `TestCreateRepeatAgainKeepsTheRow`: the same PUT with another title is accepted, and the title does not change. PowerSync sends an upload again after a lost answer.
3. `TestRepeatRules`, one subtest each: a PUT in a list of another user is rejected with `forbidden`. A wrong `created_by` gives `forbidden`. An assignee or a `turn_with_id` who is not a member gives `invalid_assignee`. A `turn_with_id` with no `assignee_id`, or equal to it, gives `invalid_record`. `week` with `fixed` and no `weekdays` gives `invalid_record`. `month` with `fixed` and no `month_day` gives `invalid_record`. An `end_date` before `start_date` gives `invalid_record`. A value in `error` gives `forbidden_field`. A DELETE gives `not_allowed`.
4. `TestRepeatPatchOnlyStops`: a PATCH of `deleted_at` is applied and makes the state due. A PATCH of `title` gives `forbidden_field`. A PATCH of `deleted_at` to null gives `forbidden_field`.
5. `TestTaskOfAForeignRepeat`: a task with the `repeat_id` of a repeat in a list of another user gives `invalid_repeat`.
6. `TestDoneMakesTheRepeatDue`: set `due_at` one hour ahead. A PATCH of `title` keeps it. A PATCH of `done_at` sets it to now. So does a PATCH of `done_at` to null.
7. `TestDeleteNotesTheSkip`: the DELETE of an open `after_done` task sets `skipped_on` to the later of today and the date of the task, and makes the state due. The DELETE of a finished task does not change `skipped_on`. The DELETE by a user who is not a member changes nothing.

- [x] **Step 2: Run the tests to verify that they fail**

Run: `go -C api test ./internal/upload/ -run 'Repeat|TestDoneMakes|TestDeleteNotes' -v`
Expected: FAIL. With no rules, a repeat has no `repeat_state` row.

- [x] **Step 3: Implement**

In `state.go`:

- `MarkDue(ctx, tx, repeatID)` sets `due_at = now()` and `attempts = 0`.
- `MarkTaskDue(ctx, tx, userID, taskID)` does the same for the repeat of a task, only if the user is a member of the list of the task.
- `NoteSkip(ctx, tx, userID, taskID)` sets `skipped_on` for an open task of an `after_done` repeat and marks the repeat as due, with the same member check. "Today" uses the zone of the user who made the repeat.

In `rules.go`:

- Add `checkRepeat` for the rules of the tests. A PUT of an id that exists returns an `Ignored` result. A new PUT inserts the `repeat_state` row first. If `error` is in the data and is null, remove it from the data, because the registry does not have this column.
- In `checkTask`, a `repeat_id` that is not null must be a repeat in a list of the user.
- In `checkTask`, call `MarkTaskDue` if the data has `done_at`, and `NoteSkip` for a DELETE. Both run before the write, because a DELETE removes the row.

- [x] **Step 4: Run the tests to verify that they pass**

Run: `go -C api test ./internal/upload/ ./internal/repeats/`
Expected: PASS

---

### Task 7: A calendar delete skips the date

**Files:**
- Modify: `api/internal/repeats/state.go`
- Modify: `api/internal/calendar/event_map.go:19-34` (`Task`)
- Modify: `api/internal/calendar/push.go:112-132` (`loadTask`)
- Modify: `api/internal/calendar/poll.go:278-308`
- Modify: `api/internal/calendar/apple_poll.go:332-354`
- Test: `api/internal/calendar/poll_test.go`, `api/internal/calendar/apple_test.go`
- Type: backend

- [x] **Step 1: Write the failing tests**

In `poll_test.go`:

1. `TestPollDeletedRepeatEventSkipsTheDate`: connect A and B. Add a `fixed` repeat in the shared list with one open task, push, and delete the event of A in the fake. After a poll, the task row is gone, `deleted_records` has its id, and after a push B has no event either.
2. `TestPollDeletedAfterDoneEventNotesTheSkip`: the same for `after_done`. `repeat_state` has `skipped_on` and is due.
3. `TestPollDeletedEventOfADoneRepeatTask`: the task is finished. The task row stays and loses its date, as now.

In `apple_test.go`, add `TestApplePollDeletedRepeatEventSkipsTheDate` with the first two cases for Apple.

- [x] **Step 2: Run the tests to verify that they fail**

Run: `go -C api test ./internal/calendar/ -run 'Repeat|AfterDoneEvent' -v`
Expected: FAIL. The task stays and has no date.

- [x] **Step 3: Implement**

- Add `RemoveTask(ctx, tx, taskID)` to `state.go`. It writes the tombstone in `deleted_records` for the table `tasks` with `created_by` as the user, adds a `calendar_outbox` row, and deletes the task. The tombstone makes a late change from an offline phone "ignored", not a sync problem.
- Add `SkipTask(ctx, tx, taskID)`: note the skip with no member check, then `RemoveTask`.
- `Task` and `loadTask` get `RepeatID` and `Done`.
- In both pollers, at the place where the date is cleared: if the task has a repeat and is open, call `SkipTask`, delete the event row of this user as now, and return. The other rules of the two functions stay the same, also "a newer change in the app wins" for Apple.

- [x] **Step 4: Run the tests to verify that they pass**

Run: `go -C api test ./internal/calendar/ ./internal/repeats/`
Expected: PASS

---

### Task 8: The worker that makes the tasks

**Files:**
- Create: `api/internal/repeats/maker.go`
- Test: `api/internal/repeats/maker_test.go`
- Type: backend

- [x] **Step 1: Write the failing tests**

`maker_test.go` starts PostgreSQL with `testutil.StartPostgres`. Users A and B are in Europe/Sofia and share a list. The clock of the maker is 2027-03-01 12:00 UTC, a Monday, unless a test sets it. A helper adds a repeat with its first task and its `repeat_state` row.

1. `TestMakerFillsTheWindow`: a weekly repeat from 2027-03-02 has open tasks on 03-02, 03-09, 03-16, 03-23 and no more, because 03-30 is after 03-29. Each new task has the title, list, time, length, reminder and body of the repeat, `created_by` of the repeat, no `note_id`, and an outbox row.
2. `TestMakerWindowEndCounts`: a daily repeat from 2027-03-01 has 29 tasks, and the last one is on 03-29.
3. `TestMakerTwiceChangesNothing`: a second run at the same time adds no task and no outbox row.
4. `TestMakerMovesTheWindow`: one week later there is one more weekly date.
5. `TestMakerAfterDowntime`: with the clock 60 days later, it makes no date before that day.
6. `TestMakerKeepsASkippedDate`: delete the task of 03-09 with `RemoveTask`. Later runs do not make it again.
7. `TestMakerKeepsAMovedDate`: move the task of 03-09 to 03-10. A later run makes no task for 03-09.
8. `TestMakerMakesTheNextMonthlyDate`: a monthly repeat from 2027-03-01 has only its first task. After that task is done, a run makes 04-01. With no done and the clock on 2027-03-02, a run also makes 04-01.
9. `TestMakerTurns`: a weekly repeat with turns gives A, B, A, B. After a skip of the second date, the third one still belongs to A.
10. `TestMakerEndDate`: no task after `end_date`.
11. `TestMakerAfterDone`: a repeat of 3 months has one open task, and a run makes no task. After `done_at` 2027-03-01 22:30 UTC, which is 2 March in Sofia, a run makes 2027-06-02, with the second person if the repeat has turns.
12. `TestMakerUndo`: clear `done_at`. A run removes the new task, writes its tombstone and queues it. Finish again: one new task appears, and the turn is the same as the first time.
13. `TestMakerUndoKeepsAChangedTask`: change the title and `updated_at` of the new task before the undo. Both tasks stay.
14. `TestMakerAfterDoneSkip`: after `skipped_on` 2027-03-05, a run makes 2027-06-05.
15. `TestMakerAfterDoneEarly`: a repeat of 1 day has a task for 03-02 that is done on 03-01. The next task is on 03-03, not a second one on 03-02.
16. `TestMakerStop`: with `deleted_at`, a run removes each open task, keeps the finished ones, queues the removed ones, and deletes the `repeat_state` row.
17. `TestMakerErrorDoesNotStopOthers`: add a check constraint on `tasks` that refuses the title "Bad". The repeat "Bad" gets the text "The next dates could not be made. The server tries again." in `error`, `attempts` 1 and a later `due_at`. The repeat "Good" gets its tasks. After the constraint is gone and the row is due, `error` is null.
18. `TestMakerDeletedList`: a repeat in a list with `deleted_at` gets no new task.
19. `TestMakerSetsTheNextRun`: after a good run, `due_at` is one hour after the clock.

- [x] **Step 2: Run the tests to verify that they fail**

Run: `go -C api test ./internal/repeats/ -run TestMaker -v`
Expected: FAIL, because `Maker` does not exist.

- [x] **Step 3: Implement**

- `Maker` has `Pool`, `Logger`, `Now`, `Runs` and `Failures`. `Run(ctx, every)` calls `RunOnce` at the start and at each interval until `ctx` ends, and logs an error, as `runEvery` in `api/internal/calendar/outbox.go` does.
- `RunOnce` reads up to 50 repeats with `due_at` not after the later of the clock and `now()`, the oldest first. It handles each one in its own transaction with a lock on the `repeat_state` row that skips locked rows. It counts one run if all queries of `RunOnce` itself worked.
- One repeat follows the part "The server" of "Behavior". New tasks use `ON CONFLICT (repeat_id, repeat_date) DO NOTHING`. `created_at` and `updated_at` come from the defaults, so they are equal.
- For `fixed`, `made_until` starts as `start_date`. The occurrence number comes from the rule. For `after_done`, `made` is the number of the last task, and an undo lowers it by 1.
- After success: `due_at` is the clock plus one hour, `attempts` is 0, and `error` is set to null only if it has a value.
- After an error: roll back the transaction. In a new one, set `error`, add 1 to `attempts`, and set `due_at` with waits of 1 minute, 10 minutes and then 1 hour. Log the real error and count a failure.

- [x] **Step 4: Run the tests to verify that they pass**

Run: `go -C api test ./internal/repeats/ -race`
Expected: PASS

---

### Task 9: Turns stop when a member leaves

**Files:**
- Modify: `api/internal/lists/store.go:171-187`
- Test: `api/internal/lists/handlers_test.go`
- Type: backend

- [x] **Step 1: Write the failing test**

Add `TestLeaveStopsTheTurns`. The shared list has a repeat with turns between the owner and the member, with one open task for each and one finished task of the owner. The member leaves. Assert that `assignee_id` and `turn_with_id` of the repeat are null, that both open tasks have no assignee and an outbox row, and that the finished task keeps its assignee. A second repeat with no turns and the owner as assignee does not change. A third repeat with no turns and the member as assignee has no assignee.

- [x] **Step 2: Run the test to verify that it fails**

Run: `go -C api test ./internal/lists/ -run TestLeaveStopsTheTurns -v`
Expected: FAIL. The repeat still names the member.

- [x] **Step 3: Implement**

In `RemoveMember`, before the outbox insert: find the repeats of the list with turns that name the user. Clear both people on them, and clear the assignee of their open tasks. For the other repeats, clear `assignee_id` if it is the user. The outbox insert that exists covers the tasks.

- [x] **Step 4: Run the tests to verify that they pass**

Run: `go -C api test ./internal/lists/`
Expected: PASS

---

### Task 10: Start the worker and count its runs

**Files:**
- Modify: `api/internal/httpserver/metrics.go:13-30`
- Modify: `api/internal/httpserver/server.go`
- Modify: `api/cmd/tgapi/main.go:82-93`
- Test: `api/internal/httpserver/server_test.go`
- Type: backend

- [x] **Step 1: Write the failing test**

In `server_test.go`, add `TestMetricsShowTheRepeatCounters`: call `MetricsHandler()` with an `httptest` recorder. The output has a line that starts with `todo_repeat_runs_total` and one that starts with `todo_repeat_failures_total`, before any run of the worker.

- [x] **Step 2: Run the test to verify that it fails**

Run: `go -C api test ./internal/httpserver/ -v`
Expected: FAIL, because the two counters do not exist.

- [x] **Step 3: Implement**

Add the counters `RepeatRuns` and `RepeatFailures` with no labels and call `Init` on both. Add the function `RepeatMaker(logger, pool)` next to `Pusher`. In `serve`, start it with an interval of 2 seconds in the same group of workers, so that a new repeat gets its dates within seconds.

- [x] **Step 4: Run all Go tests**

Run: `make test-api`
Expected: PASS

---

### Task 11: The rule in the app

**Files:**
- Create: `app/lib/domain/repeat.dart`
- Test: `app/test/domain/repeat_test.dart`
- Type: frontend

- [x] **Step 1: Write the failing tests**

1. Read `../schema/testdata/repeat_dates.json` and check each case, as the Go test does.
2. The words of a rule:

| Rule | Words |
|---|---|
| day, 1 | every day |
| day, 3 | every 3 days |
| week, 1, Tuesday | every Tuesday |
| week, 1, Monday and Thursday | every Monday and Thursday |
| week, 1, Monday, Wednesday and Friday | every Monday, Wednesday and Friday |
| week, 1, Monday to Friday | every weekday |
| week, 2, Tuesday | every 2 weeks on Tuesday |
| month, 1, day 1 | every month on the 1st |
| month, 3, day 22 | every 3 months on the 22nd |
| year, 1, day 5, start in May | every year on 5 May |
| after done, month, 3 | 3 months after done |
| after done, day, 1 | 1 day after done |

3. A move of the first date changes the rule only where the meaning is clear: "every Saturday" from a Saturday to a Sunday gives "every Sunday". "Every month on the 1st" from the 1st to the 3rd gives the 3rd. "Every Monday and Thursday" and "every 3 days" do not change.
4. The people of the next three dates with turns: from A, the later dates give B, A, B.

- [x] **Step 2: Run the tests to verify that they fail**

Run: `cd app && TZ=Europe/Sofia flutter test test/domain/repeat_test.dart`
Expected: FAIL, because the file does not exist.

- [x] **Step 3: Implement**

`repeat.dart` has the enums `RepeatMode` and `RepeatUnit`, and an immutable `RepeatRule` with value equality: `mode`, `unit`, `every`, `weekdays` as a set of `DateTime` weekdays, `monthDay` and `endDate`. It has functions for the later dates from a start date, for the date after a wait, for the words, for the shifted rule, and for the weekday number in both directions. Use `addDays` of `quick_add.dart` for the day math, because a day can have 23 or 25 hours.

- [x] **Step 4: Run the tests to verify that they pass**

Run: `cd app && TZ=Europe/Sofia flutter test test/domain/repeat_test.dart`
Expected: PASS

---

### Task 12: Quick add reads "every"

**Files:**
- Modify: `app/lib/domain/quick_add.dart`
- Test: `app/test/domain/quick_add_test.dart`
- Type: frontend

Rules for the parser:

- A repeat phrase starts with "every". The parser reads at most one.
- After "every": `day`, `week`, `month`, `year`, or a number and one of these units. `weekday` means Monday to Friday. Or one or more weekdays with "and" or a comma between them.
- "every month" and "every N months" accept "on the 1st" or "on 1" after them. "every year" and "every N years" accept a day of a month after them, with the rule of `_dayOfMonth`.
- "after done" directly after a unit makes the mode `after_done`.
- A number must be from 1 to 365. A phrase with minutes or hours, or with a word that is not in this list, stays in the title.
- A date phrase in the same text is the first date. With no date phrase, the first date is the first day of the rule from the shown day on. For a day, a week, a month or a year with no named day, and for "after done", that is the shown day.
- If the first date is today and the time is past, a rule with named days uses its next date, and all others use tomorrow.
- "week" with no weekday uses the weekday of the first date. "month" and "year" with no day use the day of the first date.
- The reminder of the first task follows the current rule. `repeatReminderMin` for the later tasks is the typed reminder, or 15 with a time, or null with no time.
- With `readDates` false, the words stay in the title and there is no repeat.

- [x] **Step 1: Write the failing tests**

The clock is Sunday 2026-12-06 10:00, unless the row gives another one.

| Text | Title | Date | Time | Repeat |
|---|---|---|---|---|
| `Take out the bins every tue 20:00 #us` | Take out the bins | 2026-12-08 | 20:00 | every Tuesday |
| `Vitamins every day 18:00` | Vitamins | 2026-12-06 | 18:00 | every day |
| `Vitamins every day 8:00` | Vitamins | 2026-12-07 | 08:00 | every day |
| `Standup notes every weekday` | Standup notes | 2026-12-07 | null | every weekday |
| `Gym every mon and thu 19:00` | Gym | 2026-12-07 | 19:00 | every Monday and Thursday |
| `Gym every monday, thursday` | Gym | 2026-12-07 | null | every Monday and Thursday |
| `Brunch every sunday 11:00` | Brunch | 2026-12-06 | 11:00 | every Sunday |
| `Brunch every sunday 9:00` | Brunch | 2026-12-13 | 09:00 | every Sunday |
| `Clean the oven every 2 weeks` | Clean the oven | 2026-12-06 | null | every 2 weeks on Sunday |
| `Clean the oven every 2 weeks friday` | Clean the oven | 2026-12-11 | null | every 2 weeks on Friday |
| `Pay the rent every month on the 1st` | Pay the rent | 2027-01-01 | null | every month on the 1st |
| `Pay the rent every month on the 31st` | Pay the rent | 2026-12-31 | null | every month on the 31st |
| `Pay the rent every month on the 31st`, clock 2027-02-10 | Pay the rent | 2027-02-28 | null | every month on the 31st |
| `Renew the insurance every year on the 5th of may` | Renew the insurance | 2027-05-05 | null | every year on 5 May |
| `Water filter every 3 months after done` | Water filter | 2026-12-06 | null | 3 months after done |
| `Check every door` | Check every door | null | null | null |
| `Stretch every 2 hours` | Stretch every 2 hours | null | null | null |
| `Tax every 0 days` | Tax every 0 days | null | null | null |

Also assert:

- `Tea every day 10:05` has `reminderMin` 0 and `repeatReminderMin` 15. `Tea every day` has null for both. `remind 1h before Tea every day 18:00` has 60 for both.
- With `readDates` false, `Take out the bins every tue 20:00` keeps its full text as the title and has no repeat.
- With the shown day 2026-12-09, `Vitamins every day` starts on 2026-12-09.

- [x] **Step 2: Run the tests to verify that they fail**

Run: `cd app && TZ=Europe/Sofia flutter test test/domain/quick_add_test.dart`
Expected: FAIL in the new tests. The tests that exist pass.

- [x] **Step 3: Implement**

Add `repeat` and `repeatReminderMin` to `QuickAdd`. In the word loop of `parseQuickAdd`, try the repeat phrase before the date phrase, because "every monday" contains a date word. Calculate the first date after the loop, when the time and a possible date phrase are known.

- [x] **Step 4: Run the tests to verify that they pass**

Run: `cd app && TZ=Europe/Sofia flutter test test/domain/`
Expected: PASS

---

### Task 13: Repeats in the local data

**Files:**
- Create: `app/lib/data/repos/repeats_repo.dart`
- Modify: `app/lib/data/repos/tasks_repo.dart`
- Modify: `app/lib/data/repos/calendar_repo.dart:180-260`
- Modify: `app/lib/data/repos/lists_repo.dart` (`delete`)
- Modify: `app/lib/app/app_scope.dart`, `app/lib/main.dart`
- Modify: `app/test/ui/harness.dart`
- Test: `app/test/data/repos/repeats_repo_test.dart`, `tasks_repo_test.dart`, `calendar_repo_test.dart`, `lists_repo_test.dart`
- Type: frontend

- [x] **Step 1: Write the failing tests for writes**

In `repeats_repo_test.dart`, with `openTestDb`:

1. `create` of a `TaskDraft` with a repeat writes one `repeats` row and one `tasks` row in one transaction, with the repeat first. The task has the `repeat_id`, and `repeat_date` equals `date`. The repeat has the title, list, time, length, body and people of the draft, and `repeatReminderMin` as its reminder. The upload queue has 2 rows with the same transaction id.
2. `stop` writes only `deleted_at` on the repeat.
3. `change` on a task with a repeat writes, in one transaction: a new repeat with `replaces_id` and `replaces_from`, and the task with the new fields, the new `repeat_id` and the new `repeat_date`.
4. `change` on a task with no repeat writes the new repeat and the task.
5. `watchRepeat` gives the row, and null for a stopped repeat.

- [x] **Step 2: Write the failing tests for Today**

In `tasks_repo_test.dart`, for the clock 2026-12-06 and a weekly repeat, unless noted:

1. Open tasks on 11-22, 11-29, 12-13 and 12-20: "Overdue" has only 11-29 with a missed count of 1. "Upcoming" has no row of this repeat.
2. Open tasks on 12-06 and 12-13, and 11-29 is finished: "Today" has 12-06 with a count of 0.
3. 12-06 is finished today, and 11-29 and 12-13 are open: only "Done" has a row, and its next date is 2026-12-13.
4. Open tasks on 12-13 and 12-20 only: "Upcoming" has 12-13 only.
5. A stopped repeat with open tasks on 11-29 and 12-13: no row. Its finished task of today still shows.
6. `watchToday(day: 2026-12-13)` shows the task of 12-13.
7. An `after_done` repeat with two open due tasks shows both, because the rule for hidden tasks is only for `fixed`.
8. A moved task: `repeat_date` 11-29 and `date` 12-08. It is in "Upcoming" and is not missed.

In `calendar_repo_test.dart`: `watchRange` has no open task of a stopped repeat, and has each open task of a live one. In `lists_repo_test.dart`: the delete of a list with 230 tasks gives upload transactions of at most 100 rows, and the list row is in the last one.

- [x] **Step 3: Run the tests to verify that they fail**

Run: `cd app && TZ=Europe/Sofia flutter test test/data/repos/`
Expected: FAIL, because `RepeatsRepo` does not exist.

- [x] **Step 4: Implement**

- `TaskDraft` gets `repeat`, `turnWithId` and `repeatReminderMin`.
- `RepeatsRepo` has `watchRepeat`, `stop` and `change`. The function that inserts a repeat is in this file, and `TasksRepo.create` uses it. Both use `db.transaction`.
- `TodayTasks` gets three maps by task id: the repeat row, the missed count and the next open date. `splitToday` gets the repeats and a flag for the current day, and follows "The app" in "Behavior". `watchToday` watches both tables.
- `CalendarRepo.watchRange` leaves out open tasks whose repeat has `deleted_at`, and also watches `repeats`.
- `ListsRepo.delete` deletes the tasks and the notes in transactions of at most 100 rows, and then the list. One upload accepts 200 rows, and a list with daily repeats has more. If the app stops in the middle, the list is still there and a second delete continues.
- `AppServices` gets `repeats`, and `main.dart` builds it. `harness.dart` gets a `FakeRepeatsRepo` that records its calls, `repeatId` and `repeatDate` in `task()`, and a helper for a `RepeatRow`.

- [x] **Step 5: Run the tests to verify that they pass**

Run: `make test-app`
Expected: PASS

---

### Task 14: Parts of the kit

**Files:**
- Modify: `app/lib/ui/kit/props.dart`, `app/lib/ui/kit/tg_kit.dart`
- Create: `app/lib/ui/components/tg_weekdays.dart`, `app/lib/ui/kit/paper/paper_weekdays.dart`
- Modify: `app/lib/ui/components/components.dart`, `app/lib/ui/kit/paper/paper_kit.dart`, `app/lib/ui/kit/paper/paper_item_row.dart`
- Test: `app/test/ui/kit/fake_kit.dart`, `samples.dart`, `delegation_test.dart`, `paper_kit_test.dart`
- Type: frontend

- [x] **Step 1: Write the failing tests**

- Add a sample of `TgWeekdays` in `samples.dart` and the method `weekdays` in `fake_kit.dart`, so that the delegation test and the paper test cover it.
- In `paper_kit_test.dart`: seven buttons show, in the order of `weekStart`. Each has the full day name as its label and tells if it is selected. A tap on a day adds or removes it. A tap on the only selected day does nothing. Each button is at least 44 high.
- In `paper_kit_test.dart`: an item row with `subtitleIcon` shows the icon before the subtitle, and `subtitleAlert` shows after the subtitle in the danger color. The label of the row does not change.

- [x] **Step 2: Run the tests to verify that they fail**

Run: `cd app && TZ=Europe/Sofia flutter test test/ui/kit/`
Expected: FAIL. `TgWeekdaysProps` does not exist.

- [x] **Step 3: Implement**

`TgWeekdaysProps` has `selected` (a set of `DateTime` weekdays), `onChanged` and `weekStart`. The paper version is a row of seven equal buttons with "Mo" to "Su". A selected day has the primary color as its background. Use only the values of `paper_tokens.dart`. `TgItemRowProps` gets `subtitleIcon` and `subtitleAlert`, both optional.

- [x] **Step 4: Run the tests to verify that they pass**

Run: `cd app && TZ=Europe/Sofia flutter test test/ui/kit/`
Expected: PASS

---

### Task 15: Repeats on Today

**Files:**
- Modify: `app/lib/ui/screens/today_screen.dart`
- Test: `app/test/ui/screens/today_screen_test.dart`
- Type: frontend

- [x] **Step 1: Write the failing tests**

1. `Take out the bins every tue 20:00 #us` shows the preview "Take out the bins · every Tuesday at 20:00, first Tue 8 Dec · Us · reminder 15 min before". Enter creates one draft with the repeat.
2. `Vitamins every day` shows "Vitamins · every day, first today".
3. "Not a date" keeps the words in the title, and the draft has no repeat.
4. A row of a repeat has the subtitle "every Saturday · Us" with the repeat icon. With turns and the user as assignee it is "every Saturday · Us · your turn". With turns and another person it is "every Saturday · Us · Partner's turn" with the name from the profile.
5. A missed count of 2 shows "missed 2 times", and a count of 1 shows "missed 1 time", in the alert part.
6. A finished row with a next date shows "next on 26 Dec". With turns it also names the person.
7. A finished row with no next task: for `after_done` it shows "next date comes after the sync". For `fixed` it shows the date of the rule. After `end_date` it shows nothing.

- [x] **Step 2: Run the tests to verify that they fail**

Run: `cd app && TZ=Europe/Sofia flutter test test/ui/screens/today_screen_test.dart`
Expected: FAIL in the new tests.

- [x] **Step 3: Implement**

Use the words of `repeat.dart` and `describeWhen` with a small first letter for "today" and "tomorrow". Read the member names of a list only for a row with turns. `_add` passes the repeat and `repeatReminderMin` to the draft. For a repeat, the row leaves out "no time" and the reminder text, so that the subtitle stays short on a phone.

- [x] **Step 4: Run the tests to verify that they pass**

Run: `cd app && TZ=Europe/Sofia flutter test test/ui/screens/today_screen_test.dart`
Expected: PASS

---

### Task 16: The Repeat screen and the two questions

**Files:**
- Create: `app/lib/ui/screens/repeat_sheet.dart`
- Test: `app/test/ui/screens/repeat_sheet_test.dart`
- Type: frontend

The approved prototype is the visual `repeat-tasks`. The screen opens on top of the task sheet and returns a rule and two people, or null for Back.

- [x] **Step 1: Write the failing tests**

1. For a task on Saturday with no repeat, the screen starts with "Fixed days", "1 week" and Saturday. "Set" returns that rule.
2. The number and the unit are two selects in the row "Every". The weekday buttons show only for weeks.
3. For "month", the rule uses the day of the task date.
4. "After done" shows "Wait" with the same two selects, and the text "If you finish it today, the next date is Mon 22 Mar" for 3 months on 2026-12-22.
5. "Ends" opens the date picker. "No date" there means "Never". A date before the first date shows the error "Choose a date after the first date" and "Set" does nothing.
6. "Take turns" shows only for a list with two or more members. It is off at the start. When it is on, "First" shows the assignee or the user, and "Then" shows only for a list with three or more members.
7. "Next dates" shows three dates with the person of each one if turns are on.
8. `askChangeScope` shows "Which dates do you want to change?" with "Only 19 Dec", "19 Dec and later" and "Cancel", and returns the choice.
9. `askSkipOrStop` shows "Skip this date or stop the repeat?" with "Skip 19 Dec", "Stop the repeat" and "Cancel", and returns the choice.
10. At a width of 390, nothing overflows.

- [x] **Step 2: Run the tests to verify that they fail**

Run: `cd app && TZ=Europe/Sofia flutter test test/ui/screens/repeat_sheet_test.dart`
Expected: FAIL, because the file does not exist.

- [x] **Step 3: Implement**

Use `TgSheet`, `TgTabs`, `TgGroup`, `TgFormRow`, `TgSelect`, `TgSwitch` and `TgWeekdays`. Open it as `showTaskSheet` does: a bottom sheet on a phone and a dialog on a wide screen. The number select has 1 to 30, and also the current value if it is higher. The two questions use `showSheetDialog`, as `confirm` in `task_sheet.dart` does.

- [x] **Step 4: Run the tests to verify that they pass**

Run: `cd app && TZ=Europe/Sofia flutter test test/ui/screens/repeat_sheet_test.dart`
Expected: PASS

---

### Task 17: Repeats in the task sheet

**Files:**
- Modify: `app/lib/ui/screens/task_sheet.dart`
- Test: `app/test/ui/screens/task_sheet_test.dart`
- Type: frontend

- [x] **Step 1: Write the failing tests**

1. A row "Repeat" shows under "Time" if the task has a date and is open. It shows "Never" or the words of the rule. A task with no date and a finished task have no such row.
2. A new task with a repeat creates one draft with the rule.
3. "Save" on a task with no repeat before and a new rule calls `change` and asks nothing.
4. "Save" after a new title on a repeat task asks. "Only 19 Dec" calls `tasks.update`. "19 Dec and later" calls `change` with the same rule and the new title. "Cancel" keeps the sheet open.
5. "Save" after a change of the rule or the turns calls `change` and asks nothing, because one date cannot have its own rule.
6. "Save" with no change closes the sheet and writes nothing.
7. "19 Dec and later" with a move from Saturday to Sunday gives the rule "every Sunday".
8. With turns, "Assignee" shows "You, then Partner". The choice of the partner there swaps the two people. "Nobody" turns the turns off.
9. A repeat task has the button "Skip or stop" and no "Delete". Skip calls `tasks.delete`. Stop calls `repeats.stop`. A finished repeat task has "Delete".
10. A repeat with a text in `error` shows it as an alert.
11. If the date is cleared on a repeat task, "Save" does not ask and changes only this task.

- [x] **Step 2: Run the tests to verify that they fail**

Run: `cd app && TZ=Europe/Sofia flutter test test/ui/screens/task_sheet_test.dart`
Expected: FAIL in the new tests.

- [x] **Step 3: Implement**

Load the repeat with the task in `_load`, and keep the loaded values to find out what changed. For a repeat of the task, the reminder of the later tasks is the reminder of the sheet. A change of the list to one without the second person turns the turns off, as the sheet already clears an assignee who is not a member.

- [x] **Step 4: Run all app tests**

Run: `make test-app`
Expected: PASS

---

### Task 18: End-to-end tests

**Files:**
- Create: `e2e/web/repeats.spec.ts`
- Create: `e2e/cross/repeats.spec.ts`
- Type: both

- [x] **Step 1: Write the web test**

`repeats.spec.ts` in `e2e/web`: quick add `Water the plants every day`. Wait until the database has 29 open tasks for this repeat, with the last one 28 days after today. Today has one row for it. Mark it as done: the row shows "next on" and the date of tomorrow. Undo it. Open the task and choose "Skip or stop", then "Skip": the row of today goes away and the database has 28 open tasks. Open the task of tomorrow and stop the repeat: the database has no open task of it.

- [x] **Step 2: Write the test for two people**

`repeats.spec.ts` in `e2e/cross`, with the connect and share steps of `google-roundtrip.spec.ts` and `shared-list.spec.ts`:

1. A adds `Take out the bins every day #us`. Both fake Google calendars have 29 events with this title.
2. Delete the event of tomorrow in the calendar of A. The task goes away, the event of B goes away, and after 10 more seconds neither comes back.
3. A stops the repeat. Both calendars have no event with this title.
4. A adds `Clean the filter every 2 weeks after done #us`. Both see it. Stop the servers with `serverDown`. Both mark it as done. Start the servers. The database has 2 tasks for this repeat: one finished and one open, 14 days after today.

- [x] **Step 3: Run the tests**

Run: `make e2e-stack-up && make e2e-web`
Expected: PASS for all specs, also the ones that exist.

- [x] **Step 4: Run the integration tests on macOS**

Run: `make e2e-macos`
Expected: PASS

---

### Task 19: Documentation and alerts

**Files:**
- Modify: `README.md` (part "Quick add")
- Modify: `docs/google-smoke-test.md`, `docs/apple-smoke-test.md`
- Modify: `home-infrastructure/k8s/prometheus/alerts.yaml` (in the repository `home-infrastructure`)
- Type: backend

- [x] **Step 1: Update the README**

Add the phrases `every day`, `every weekday`, `every mon and thu`, `every 2 weeks`, `every month on the 1st` and `every 3 months after done` to the table of quick add. Add a part "Repeats" with the modes, the 4-week window, turns, skip and stop, and the limit that an "after done" task finished offline comes back only after the sync.

- [x] **Step 2: Add steps to both smoke tests**

1. Add "Repeat test every day 15:00". The calendar has 28 or 29 events within 2 minutes.
2. Delete the event of tomorrow in the calendar app and select "Sync now". Only that date goes away.
3. Move the event of the day after tomorrow to 16:00 and select "Sync now". Only that date moves in the app.
4. In the app, open the task of the next date, change the title, and choose "and later". All later events have the new title, and no day has two events.
5. Stop the repeat. All events of the open dates go away.

- [x] **Step 3: Add the alerts**

Next to `TodoGrandeGoogleSyncFailing`, with the severity `warning`:

- `TodoGrandeRepeatsStopped`: `increase(todo_repeat_runs_total{namespace="todo-grande"}[30m]) == 0`, for 10 minutes. The description tells the reader to read the logs of `deploy/todo-grande-api`.
- `TodoGrandeRepeatsFailing`: `increase(todo_repeat_failures_total{namespace="todo-grande"}[1h]) > 0`, for 0 minutes.

---

### Task 20: Final checks

**Files:**
- Type: both

- [x] **Step 1: Run all checks**

Run: `make check-generated && make test && make security`
Expected: all pass, and `check-generated` shows no difference.

- [x] **Step 2: Test the update from the released data**

Do not use the dev stack, because its database has the data of the developer. Start a new `postgres:17` container with `deploy/compose/postgres-init.sql` on a free port of 127.0.0.1. Check out the tag `v0.1.0` in a separate worktree outside the repository, and run `go run ./cmd/tgapi migrate` of that version on it. Add a user, a shared list and three tasks with SQL. Then run the `migrate` command of this branch on the same database. The three tasks are still there with no `repeat_id`, and an insert of a repeat with its task works. Remove the container and the worktree.

Expected: no error in the migration, and no change to the old tasks.

- [x] **Step 3: Walk through the app**

Use the e2e stack (`make e2e-stack-up`, web app on port 28088), not the dev stack. Compare each screen of the prototype with the app at the widths 390 and 1440: Today, the task sheet, both tabs of "Repeat", the two questions, and Today offline.

Expected: the texts and the order match. Report each difference.

- [ ] **Step 4: Prepare the release**

The order is: the migration, the sync config of PowerSync, the api, the web app, and then the iPhone and Mac apps. An app with the old version shows "Update required" and keeps its changes until it is updated. Do not deploy and do not push without an instruction from the user.
