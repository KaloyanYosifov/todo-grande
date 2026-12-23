# Quick Add Phrases and Default Reminders Implementation Plan

**Goal:** Quick add understands phrases such as "call mom in 5 minutes" and shows the result before the user saves, and each new task with a time gets a calendar reminder.

**Architecture:** The parser in `app/lib/domain/quick_add.dart` learns the new phrases and sets the default reminder. The Today screen shows the parsed result under the field, and the task sheet uses the same default. The api keeps the current push to Google and Apple, but a done task counts as a task with no reminder. The database schema and the sync config do not change.

**Tech Stack:** Flutter (Dart), Go 1.26, PostgreSQL, Playwright, a fake Google server and Radicale (CalDAV) for the tests.

---

## Scope

This is release 1 of the reminders design. It uses the alarms of Google Calendar and Apple Calendar.

Not in this release:

- Push notifications, repeated alerts, the morning and evening alerts, and alerts for tasks with no time. Release 2 adds them.
- Voice input and AI suggestions.
- Clock times without minutes, such as "at 7" or "7pm". The preview shows that the app did not read them.
- Tasks that exist now. They keep their reminder or "None".
- A task that gets its time from a move in Google Calendar or Apple Calendar. It gets no default reminder.

## Start point

Start a new branch `feature/quick-add-reminders` from `feature/apple-calendar`, because this work changes the Apple push of that branch.

The Go tests need Docker. With Colima, put these variables in front of the command: `DOCKER_HOST=unix://$HOME/.colima/default/docker.sock TESTCONTAINERS_DOCKER_SOCKET_OVERRIDE=/var/run/docker.sock`.

The Flutter commands below set `TZ=Europe/Sofia`, as `make test-app` does, because some tests need a zone with a clock change.

## Files

| File | Responsibility |
|---|---|
| `app/lib/domain/quick_add.dart` | Reads the text of quick add, and has the default reminder rule |
| `app/lib/ui/screens/today_screen.dart` | Shows the preview line and creates the task |
| `app/lib/ui/screens/task_sheet.dart` | Sets the default reminder when a task gets a time |
| `app/lib/ui/screens/settings_screen.dart`, `app/lib/main.dart` | Update the time zone at each app open |
| `api/internal/google/client.go`, `api/internal/google/fake/fake.go` | Send and accept an empty reminder list |
| `api/internal/calendar/event_map.go`, `api/internal/calendar/push.go` | Give a done task no reminder |
| `e2e/`, `app/integration_test/app_test.dart` | Use texts that do not depend on the time of day, and test a reminder from start to end |
| `README.md`, `docs/google-smoke-test.md`, `docs/apple-smoke-test.md` | List the phrases and the manual checks |

---

### Task 1: Clear the reminders of a Google event

Google keeps each field that a patch leaves out. The client leaves out an empty reminder list, so a removed reminder can stay on the real event. The fake server replaces the whole `reminders` object and hides this fault.

**Files:**
- Modify: `api/internal/google/fake/fake.go:463-491`
- Modify: `api/internal/google/client.go:54-58`
- Modify: `api/internal/calendar/event_map.go:58-83`
- Test: `api/internal/google/client_test.go`
- Test: `api/internal/calendar/event_map_test.go`
- Type: backend

- [ ] **Step 1: Make the fake keep the fields that a patch leaves out**

In `patchLocked`, handle the key `reminders` separately: merge the fields of the patch object into the stored `reminders` object, one field at a time. `useDefault` changes only if the patch has it, and `overrides` is replaced only if the patch has it. If the event has no `reminders`, store the patch object as it is. All other keys keep the current behavior.

- [ ] **Step 2: Write the failing test**

In `api/internal/google/client_test.go`, add `TestPatchClearsReminders`. Insert `timedEvent("Dentist")` in `primary`. It has one popup override. Patch the event with the same fields and with `Reminders` set to a value that has an empty, non-nil `Overrides` slice. Assert that the patched event has `Reminders` with zero overrides and `UseDefault` false.

- [ ] **Step 3: Run the test to verify that it fails**

Run: `go -C api test ./internal/google/ -run TestPatchClearsReminders -v`
Expected: FAIL, because the patched event still has one override.

- [ ] **Step 4: Send the empty list**

In `api/internal/google/client.go`, remove `omitempty` from the JSON tag of `Reminders.Overrides`. In `TaskToEvent`, start with a `Reminders` value that has an empty, non-nil `Overrides` slice, so that the JSON has `[]` and not `null`.

- [ ] **Step 5: Extend the mapping test**

In the subtest `reminders` of `TestTaskToEvent`, for the task with no reminder, also assert that `ev.Reminders.Overrides` is not nil.

- [ ] **Step 6: Run the tests to verify that they pass**

Run: `go -C api test ./internal/google/... ./internal/calendar/ -run 'TestPatchClearsReminders|TestEventRoundTrip|TestEventsCRUD|TestControlEndpoints|TestTaskToEvent' -v`
Expected: PASS

---

### Task 2: A done task has no alarm

**Files:**
- Modify: `api/internal/calendar/push.go:123-141`
- Modify: `api/internal/calendar/event_map.go:19-31`
- Test: `api/internal/calendar/push_test.go`
- Test: `api/internal/calendar/apple_test.go`
- Type: backend

- [ ] **Step 1: Write the failing Google test**

In `push_test.go`, add `TestPushDoneClearsTheReminder`. Connect user A. Add a task in `inboxA` on 2026-12-16 at 15:00 with `addTask`, set `reminder_min = 15` through SQL, and push. Assert that the event has one override of 15 minutes. Set `done_at = now()`, enqueue and push. Assert that there is still one event, that it has the same id, and that it has no overrides. Set `done_at = NULL`, enqueue and push. Assert that the override of 15 minutes is back.

- [ ] **Step 2: Write the failing Apple test**

In `apple_test.go`, add `TestApplePushDoneClearsTheAlarm`. Connect user A to Apple. Insert a task with `reminder_min` 10, as `TestApplePushCreatesAndUpdates` does, and push. Assert that the event text has the line `TRIGGER:-PT10M`. Use `editApple` to add an alarm of the user: a second `VALARM` with `ACTION:DISPLAY`, `DESCRIPTION:Mine`, `TRIGGER:-PT1H` and no `UID`. Poll. Set `done_at = now()` and `updated_at = now()`, enqueue and push. Assert that the event is still there, that `TRIGGER:-PT10M` is gone, and that `TRIGGER:-PT1H` is still there. Set `done_at = NULL` and `updated_at = now()`, enqueue and push. Assert that `TRIGGER:-PT10M` is back.

- [ ] **Step 3: Run the tests to verify that they fail**

Run: `go -C api test ./internal/calendar/ -run 'TestPushDoneClearsTheReminder|TestApplePushDoneClearsTheAlarm' -v`
Expected: FAIL. The two tests still find the reminder after `done_at` is set.

- [ ] **Step 4: Give a done task no reminder**

In the query of `loadTask`, select `reminder_min` only when `done_at` is null, and select null in all other cases. Both pushers use `loadTask`, so no other code changes. Update the doc comment of `Task` in `event_map.go`: `ReminderMin` is nil for a done task.

- [ ] **Step 5: Run the tests to verify that they pass**

Run: `go -C api test ./internal/calendar/ ./internal/google/... ./internal/apple/ ./internal/upload/`
Expected: PASS for all four packages.

---

### Task 3: Quick add reads the new date phrases

**Files:**
- Modify: `app/lib/domain/quick_add.dart:29-175`
- Test: `app/test/domain/quick_add_test.dart`
- Type: frontend

Rules for the parser:

- Matching ignores upper and lower case. The matched words leave the title.
- The parser reads at most one date and one time from a text. Later date words stay in the title, as they do now.
- **"in" with a clock unit:** "in" + number + minutes or hours. The result is `now` plus that duration in real elapsed time, rounded to the nearest minute. It sets the date and the time. The parser reads this phrase only if it has no date and no time yet.
- **"in" with a calendar unit:** "in" + number + days, weeks, months or years. It sets only the date.
- **Numbers:** digits (1 or more, not 0), "a", "an", and "one" to "ten". "in half an hour" is 30 minutes.
- **Units:** `m`, `min`, `mins`, `minute`, `minutes`, `h`, `hr`, `hrs`, `hour`, `hours`, `day(s)`, `week(s)`, `month(s)`, `year(s)`. Digits and a unit can be one word, for example `5m` or `5min`.
- The parser tries an "in" phrase before the duration rule, so that "in 5m" is not a duration. `5m` with no "in" stays a duration.
- **Months and years** keep the day of the month. If the target month is shorter, the result is its last day.
- **"next":** "next" + a weekday is the first such day after today, so on a Sunday "next sunday" is 7 days later. "next week" is 7 days later, and "next month" is one month later.
- **Weekdays:** the full names join the short names. A weekday with no "next" can be today, as it is now.
- **Day of a month:** optional "on", optional "the", a day number with an optional `st`, `nd`, `rd` or `th`, optional "of", and a month as a full name or its first three letters. The phrase needs "on" or an ordinal ending, so that "buy 5 may flowers" stays a title. A date before today is in the next year. A date that does not exist, such as 31 February, stays in the title.
- **"on"** leaves the title only if a date follows it: a weekday, a day of a month, `16.12` or `2026-12-16`.
- **"at"** leaves the title only if a time follows it and the parser reads that time. "at home" stays.

- [ ] **Step 1: Write the failing tests**

In `quick_add_test.dart`, add one table test for each group below. The clock is the `now` of the file, Sunday 2026-12-06 10:00, unless the row gives another one. Each row asserts title, date and time.

Relative phrases:

| Text | Clock | Title | Date | Time |
|---|---|---|---|---|
| `Call mom in 5 minutes` | | Call mom | 2026-12-06 | 10:05 |
| `Call mom in 5m`, `in 5 min`, `in 5min` | | Call mom | 2026-12-06 | 10:05 |
| `In an hour call mom` | | call mom | 2026-12-06 | 11:00 |
| `Tea in half an hour` | | Tea | 2026-12-06 | 10:30 |
| `Tea in 30 minutes` | 2026-12-06 23:45 | Tea | 2026-12-07 | 00:15 |
| `Tea in 5 minutes` | 2026-12-06 10:00:20 | Tea | 2026-12-06 | 10:05 |
| `Tea in 5 minutes` | 2026-12-06 10:00:40 | Tea | 2026-12-06 | 10:06 |
| `Tea in 1 hour` | 2027-03-28 02:30 | Tea | 2027-03-28 | 04:30 |
| `Water plants in two days at 18:30` | | Water plants | 2026-12-08 | 18:30 |
| `Tax in 5 days` | | Tax | 2026-12-11 | null |
| `Tax in 2 weeks` | | Tax | 2026-12-20 | null |
| `Tax in 3 months` | | Tax | 2027-03-06 | null |
| `Tax in a month` | 2027-01-31 10:00 | Tax | 2027-02-28 | null |
| `Put it in 0 days` | | Put it in 0 days | null | null |
| `Put toys in a box` | | Put toys in a box | null | null |

Also assert that `durationMin` is null for `Call mom in 5m`, and that `Read 5m` still gives the title "Read" and a duration of 5.

Named days:

| Text | Title | Date | Time |
|---|---|---|---|
| `Dentist next monday at 13:00` | Dentist | 2026-12-07 | 13:00 |
| `Run next sunday` | Run | 2026-12-13 | null |
| `Run sunday` | Run | 2026-12-06 | null |
| `Buy tickets friday 18:00` | Buy tickets | 2026-12-11 | 18:00 |
| `Buy tickets on friday` | Buy tickets | 2026-12-11 | null |
| `Plan next week` | Plan | 2026-12-13 | null |
| `Plan next month` | Plan | 2027-01-06 | null |
| `Gym tomorrow at 7:00` | Gym | 2026-12-07 | 07:00 |
| `Meet Ana at home tomorrow` | Meet Ana at home | 2026-12-07 | null |
| `Try the next level` | Try the next level | null | null |

Days of a month:

| Text | Title | Date | Time |
|---|---|---|---|
| `Pay rent on the 5th of may` | Pay rent | 2027-05-05 | null |
| `Pay rent 5th may at 13:45` | Pay rent | 2027-05-05 | 13:45 |
| `Pay rent on 11 dec` | Pay rent | 2026-12-11 | null |
| `Party at 13:00 on the 11th of december` | Party | 2026-12-11 | 13:00 |
| `Pay rent on 16.12` | Pay rent | 2026-12-16 | null |
| `Party on the 31st of february` | Party on the 31st of february | null | null |
| `Buy 5 may flowers` | Buy 5 may flowers | null | null |

- [ ] **Step 2: Run the tests to verify that they fail**

Run: `cd app && TZ=Europe/Sofia flutter test test/domain/quick_add_test.dart`
Expected: FAIL in the new tests. The tests that exist pass.

- [ ] **Step 3: Implement the phrases**

In `quick_add.dart`, add a private function that takes the words, an index and `now`. It returns the date, the time (or null) and the number of words of the phrase that starts at the index, or null if no date phrase starts there. Move the current rules for `today`, `tomorrow`, weekdays, ISO dates and `16.12` into this function, and add the rules above. Call it from the loop of `parseQuickAdd` before the time rule and the duration rule. Add a small private helper that adds months to a date and limits the day to the last day of the month.

- [ ] **Step 4: Run the tests to verify that they pass**

Run: `cd app && TZ=Europe/Sofia flutter test test/domain/quick_add_test.dart`
Expected: PASS

---

### Task 4: Times with no date, the default reminder and literal dates

**Files:**
- Modify: `app/lib/domain/quick_add.dart` (`parseQuickAdd`)
- Test: `app/test/domain/quick_add_test.dart`
- Type: frontend

- [ ] **Step 1: Write the failing tests**

Add these tests. The clock is 2026-12-06 10:00.

1. A time with no date: `Call 15:00` gives 2026-12-06. `Call at 9:00` gives 2026-12-07. `Call 10:00` gives 2026-12-06, because that minute is not past. `Call today 9:00` gives 2026-12-06, because the text has a date.
2. The shown day: `parseQuickAdd('Gym 7:00', now, lists, day: DateTime(2026, 12, 9))` gives 2026-12-09. `Gym tomorrow 7:00` with the same `day` gives 2026-12-07. `Gift ideas` with the same `day` still gives a null date.
3. `defaultReminderMin(date, time, now)`: a null time gives null. 2026-12-06 with 10:15 gives 15. 10:14 gives 0. 09:00, which is past, gives 0. 2026-12-07 with 00:05 gives 15.
4. The parser uses the default: `Dentist tomorrow 9:00` has `reminderMin` 15. `Call mom in 5 minutes` has 0. `Pay rent tomorrow` has null. `remind 30m before standup tomorrow 9:00` has 30.
5. Literal dates: with `readDates: false`, `Black friday list 10:00` keeps the full text as the title, and date, time and `reminderMin` are null. `Call mom in 5m #us` gives the title "Call mom in 5m", the list `us` and a null duration.

- [ ] **Step 2: Run the tests to verify that they fail**

Run: `cd app && TZ=Europe/Sofia flutter test test/domain/quick_add_test.dart`
Expected: FAIL. The named parameters `day` and `readDates` and the function `defaultReminderMin` do not exist.

- [ ] **Step 3: Implement the rules**

Add the public function `defaultReminderMin`. It returns null with no date or no time, 15 if the start is 15 minutes or more after `now`, and 0 in all other cases.

Add two named parameters to `parseQuickAdd`:

- `day`, the day that the screen shows, null for today. A time with no date goes to this day. If this day is today and the time is before the current minute, the task goes to tomorrow.
- `readDates`, default true. If it is false, the parser still finds the date and time phrases, but it adds their words to the title and sets no date and no time.

Use `defaultReminderMin` for `reminderMin` when the text has no "remind" phrase. Update the doc comment of `parseQuickAdd`.

- [ ] **Step 4: Run the tests to verify that they pass**

Run: `cd app && TZ=Europe/Sofia flutter test test/domain/quick_add_test.dart`
Expected: PASS

---

### Task 5: The preview under quick add

**Files:**
- Modify: `app/lib/domain/quick_add.dart`
- Modify: `app/lib/ui/screens/today_screen.dart:43-44,99-104,115-161,228-260`
- Test: `app/test/ui/screens/today_screen_test.dart`
- Type: frontend

The preview is one line of text under the field. It joins these parts with ` · `:

1. The title, or "Type a title" if the title is empty.
2. `describeWhen` of the date and the time. The date is the parsed date or, with none, the shown day.
3. The duration as `N min`, if the text has one.
4. The list name, if the list is not Inbox.
5. The reminder, if there is one: "reminder at the time" for 0, and "reminder N min before" for all other values.

If the parser found a date or a time in the text, a text button "Not a date" follows the line. Its semantics label is "Do not use the date" plus a space plus the text of part 2.

- [ ] **Step 1: Write the failing tests**

In `today_screen_test.dart`, add these widget tests. The harness clock is 2026-12-06 10:00.

1. "quick add shows the result before Enter": type `Call mom in 5 minutes`. Assert that the text `Call mom · Today, 10:05 · reminder at the time` shows. Submit. Assert that the created draft has the title "Call mom", the date 2026-12-06, the time 10:05 and `reminderMin` 0, and that the preview is gone.
2. "the preview shows the list, the duration and the reminder": type `Dinner tomorrow 19:00 90m #us`. Assert the text `Dinner · Tomorrow, 19:00 · 90 min · Us · reminder 15 min before`.
3. "Not a date keeps the words in the title": type `Black friday list`. Tap the button with the semantics label `Do not use the date Fri 11 Dec`. Assert the text `Black friday list · Today`, and that the button is gone. Submit. Assert that the draft has the title "Black friday list" and the date 2026-12-06. Then type `Call friday` and assert the text `Call · Fri 11 Dec`, so the choice ended with the submit.
4. "an empty field shows no preview": assert that no button with the text "Not a date" shows at the start.
5. "a time on another day goes to the shown day": pump `/today?date=2026-12-09`, type `Gym 7:00` and submit. Assert the date 2026-12-09 and `reminderMin` 15.
6. "a phone shows the preview": pump with width 390 and height 844, type `Call mom in 5 minutes`, and assert the preview text and no overflow exception.
7. "a row names a reminder at the time": seed a task today at 18:00 with `reminderMin` 0, and assert that its row text has "reminder at the time" and not "reminder 0 min". Add an optional `reminderMin` parameter to the `task` helper in `app/test/ui/harness.dart` for this.

- [ ] **Step 2: Run the tests to verify that they fail**

Run: `cd app && TZ=Europe/Sofia flutter test test/ui/screens/today_screen_test.dart`
Expected: FAIL in the new tests. The tests that exist pass.

- [ ] **Step 3: Implement the preview**

In `quick_add.dart`, add `describeReminder(int minutes)` with the two texts of part 5.

In `_TodayScreenState`:

- Add one private method that calls `parseQuickAdd` with the lists, the list filter, the shown day and the current `readDates` choice. `_add` and the preview both use it, so that the saved task is the task of the preview.
- Keep the choice of "Not a date" in the state. It goes back to its start value when the field becomes empty, also after a submit.
- In `_toolbar`, put the field row and the preview in a column. The preview listens to `_quick` with a `ListenableBuilder`, because `app/integration_test/app_test.dart` sets the text of the controller directly. Use the small muted text style that the Today screen or its kit parts use for secondary text, and a `TgButton` with the variant `text`. Let a long line wrap.
- In `_taskRow`, use `describeReminder` for the reminder part.

- [ ] **Step 4: Run the tests to verify that they pass**

Run: `cd app && TZ=Europe/Sofia flutter test test/ui/screens/today_screen_test.dart test/domain/quick_add_test.dart`
Expected: PASS

---

### Task 6: The default reminder in the task sheet

**Files:**
- Modify: `app/lib/ui/screens/task_sheet.dart:93-105,126-154,182-199,549-562`
- Test: `app/test/ui/screens/task_sheet_test.dart`
- Type: frontend

The sheet sets the default when a task gets its first time. This is a new task, a "Make task" draft with a time, or a saved task that had no time. A saved task with a time keeps its value, also "None".

- [ ] **Step 1: Write the failing tests**

In `task_sheet_test.dart`, add these widget tests. The harness clock is 2026-12-06 10:00.

1. "a first time sets the default reminder": open the task `Buy milk` with a date and no time. Pick the time 12:00 in the picker, as the test "it edits all fields" does, and save. Assert `reminderMin` 15.
2. "None stays None": do the same, but select "None" in the Reminder menu before the save. Then open the picker again, select 13:00 and save. Assert that `reminderMin` is null.
3. "an old task with a time keeps None": open a task at 12:00 with no reminder. Change the time to 13:00 and save. Assert that `reminderMin` is null.
4. "Make task from an event has the default reminder": on Today, seed the event "Standup" at 11:00 as `today_screen_test.dart` does, tap `Make task: Standup` and save. Assert that the created draft has `reminderMin` 15.

- [ ] **Step 2: Run the tests to verify that they fail**

Run: `cd app && TZ=Europe/Sofia flutter test test/ui/screens/task_sheet_test.dart`
Expected: FAIL in tests 1 and 4. Tests 2 and 3 pass before the change and protect the behavior.

- [ ] **Step 3: Implement the default**

Add a private flag to `_TaskSheetState` that is true while the default applies. In `_load`, set it to true if the saved task has no time, if the draft has no reminder, or if the sheet has no task and no draft. For a draft with a time, set `_reminderMin` with `defaultReminderMin` at once. In `_pickWhen`, if the flag is true, set `_reminderMin` from the picked date and time. When the user selects a value in the Reminder menu, set the flag to false.

- [ ] **Step 4: Run the tests to verify that they pass**

Run: `cd app && TZ=Europe/Sofia flutter test test/ui/screens/task_sheet_test.dart`
Expected: PASS

---

### Task 7: The time zone follows the device

The app writes the device zone one time per user and device now. After travel, the server puts the events and their alarms at the wrong hour.

**Files:**
- Modify: `app/lib/ui/screens/settings_screen.dart:18-36`
- Modify: `app/lib/main.dart:131-155`
- Test: `app/test/ui/screens/settings_screen_test.dart:96-109`
- Type: frontend

- [ ] **Step 1: Change the test**

Replace the test "the time zone defaults to the device zone on the first start" with "each app open sets the device zone". Call `applyDeviceTimeZone(h.settings, () async => 'Europe/Sofia')` and assert that `h.settings.zones` is `['Europe/Sofia']`. Call it again and assert that the list does not grow. Call it with `America/New_York` and assert `['Europe/Sofia', 'America/New_York']`. Call it with an empty string and assert that the list does not grow. Set `h.settings.settingsRow` to null, call it with `Europe/Sofia` and assert that the list does not grow.

- [ ] **Step 2: Run the test to verify that it fails**

Run: `cd app && TZ=Europe/Sofia flutter test test/ui/screens/settings_screen_test.dart`
Expected: FAIL to compile, because `applyDeviceTimeZone` needs a store.

- [ ] **Step 3: Implement the change**

In `applyDeviceTimeZone`, remove the store parameter, the marker and the constant `_tzMarker`. The function writes the zone when it is not empty and is different from the zone of the user. Update its doc comment. Remove imports that this change makes unused.

In `main.dart`, move the call into a local function. The current settings subscription calls it at the start of the app and after a login. Add an `AppLifecycleListener` whose `onResume` calls it when the auth status is `loggedIn`, because the app on a phone resumes much more often than it starts. Update the comment above `timeZoneSub`.

- [ ] **Step 4: Run the tests to verify that they pass**

Run: `cd app && flutter analyze && TZ=Europe/Sofia flutter test test/ui/screens/settings_screen_test.dart`
Expected: "No issues found!" and PASS

---

### Task 8: End-to-end tests

A text such as "Concert 15:00" goes to tomorrow when the test runs after 15:00. The tests must not depend on the time of day.

**Files:**
- Modify: `e2e/web/tasks.spec.ts:8`
- Modify: `e2e/web/calendar.spec.ts:7`
- Modify: `e2e/cross/google-roundtrip.spec.ts:4,59` and the end of the test, before the `/revoke-all` part
- Modify: `e2e/cross/apple-roundtrip.spec.ts:58` and the end of the test
- Modify: `e2e/maestro/smoke.yaml:63`
- Modify: `app/integration_test/app_test.dart:77`
- Type: both

- [ ] **Step 1: Put "today" in the texts**

Use `Buy milk today 18:00`, `Dentist today 10:00`, `Concert today 15:00 #us`, `Concert today 15:00`, `Dentist today 15:00` (Maestro) and `Buy milk today 09:00` (integration test).

- [ ] **Step 2: Add the Google reminder check**

In `google-roundtrip.spec.ts`, add the optional field `reminders` with `overrides` (`method`, `minutes`) to `FakeEvent`. After the delete check and before `/revoke-all`, user A opens `/today` and adds `Call mom in 45 minutes`. Poll the app calendar of A until the event "Call mom" is there. Assert that its start is within 2 minutes of the current time plus 45 minutes, and that its overrides are one popup of 15 minutes. Then tick the checkbox `Done: Call mom`. Poll until the overrides are empty, where a missing list counts as empty, and assert that the event is still in the calendar.

- [ ] **Step 3: Add the Apple alarm check**

At the end of `apple-roundtrip.spec.ts`, add `Call mom in 45 minutes`. Poll until the app calendar has one event. Assert that its text contains `SUMMARY:Call mom` and `TRIGGER:-PT15M`. Tick the checkbox `Done: Call mom`. Poll until the event text has no `TRIGGER`, and assert that the event is still there.

- [ ] **Step 4: Run the suite on a new build**

Run: `make e2e-stack-up && make e2e-web`
Expected: 8 passed

- [ ] **Step 5: Run the native integration test**

Run: `make e2e-macos`
Expected: "All tests passed!"

- [ ] **Step 6: Stop the stack**

Run: `make e2e-stack-down`
Expected: the containers and volumes of `todo-grande-e2e` are removed. Do this only if you started the stack in Step 4.

---

### Task 9: Documentation

**Files:**
- Modify: `README.md` (a new section after "Users")
- Modify: `docs/google-smoke-test.md`
- Modify: `docs/apple-smoke-test.md`
- Type: both

- [ ] **Step 1: Add the section "Quick add" to the README**

Add a table with these examples and their results: `Call mom in 5 minutes`, `Water plants in two days at 18:30`, `Dentist next monday at 13:00`, `Pay rent on the 5th of may`, `Gym tomorrow at 7:00 90m`, `Dinner fri 19:00 #us` and `remind 1h before Flight 16.12 08:30`. Then add these rules in four sentences: a time that is already past goes to tomorrow; a task with a time gets a reminder 15 minutes before, or at the time if it starts sooner; "Not a date" keeps the words in the title; a done task has no alarm.

- [ ] **Step 2: Add the manual checks**

Add these rows at the end of the step table in both smoke tests, but before the step that removes the access or the app-specific password. Number the rows again.

| Step | Expected |
|---|---|
| On a computer, add "Reminder test in 20 minutes". Keep the app on the iPhone closed. | The event has one alert, 15 minutes before. The iPhone shows the alert. Write down how late it is. |
| On a computer, add "Quick test in 5 minutes". | The iPhone shows an alert at the time of the task. Write down how late it is, or that it did not come. |
| Add "Done test in 30 minutes", wait until the event is in the calendar, and mark the task as done. | The event stays in the calendar and has no alert. |

---

### Task 10: Final checks

**Files:**
- No new files
- Type: both

- [ ] **Step 1: Run all api tests**

Run: `make test-api`
Expected: `ok` for each package with tests.

- [ ] **Step 2: Run the app checks**

Run: `make test-app`
Expected: "No issues found!" and "All tests passed!"

- [ ] **Step 3: Run the security checks**

Run: `make security`
Expected: gosec reports 0 issues, and govulncheck reports "No vulnerabilities found."

- [ ] **Step 4: Check the time zone on macOS**

Start the local stack and the macOS app. Log in and open Settings. Change the time zone of the Mac in System Settings, and then select the app window again. The row "Time zone" in Settings shows the new zone. Put the time zone of the Mac back.

- [ ] **Step 5: Do the manual checks on real accounts**

Do `docs/apple-smoke-test.md`, and also `docs/google-smoke-test.md` if Google is in use. The owner of the test accounts does this step. Release 2 needs the measured delays, because the calendar alarm is its backup.
