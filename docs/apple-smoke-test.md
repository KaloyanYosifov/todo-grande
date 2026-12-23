# Manual Apple Calendar smoke test

The automated tests use Radicale, a CalDAV server, in place of iCloud. iCloud has its own behaviour, so do this check against the real iCloud before each release.

## Setup

1. Use a separate test Apple Account with two-factor authentication. Do not use a personal account.
2. On [account.apple.com](https://account.apple.com), select "Sign-In and Security", then "App-Specific Passwords", and make a password.
3. Remove `APPLE_CALDAV_URL` from `deploy/compose/dev.env` (git ignores this file), so that the api uses iCloud.
4. Never put the password in a file, a test, a log, a screenshot or a commit.
5. In Apple Calendar, make a weekly event in a calendar of the test account. Move one instance to another time.
6. Start the stack with `DISABLE_TOTP=true make stack-up`, run `scripts/seed-dev-users.sh`, and log in as `you@example.com` on the auth host.

## Steps

| # | Step | Expected | Result |
|---|---|---|---|
| 1 | In Settings, select "Connect Apple Calendar". Type the email and a wrong app-specific password. | Settings shows "Apple refused the login." | |
| 2 | Type the correct app-specific password. | Settings shows "Connected". Apple Calendar has a new calendar "Todo Grande". | |
| 3 | Open the calendar in the app. | Each instance of the weekly event shows at its correct time, with the moved instance at its new time. No reminders list shows as a calendar. | |
| 4 | Add a task with a date, a time and a reminder, for example "Smoke test tomorrow 15:00". | Within 10 s, the event is in iCloud at that time with one alert. | |
| 5 | In Apple Calendar, add a note to the event and move it to 16:00. Then select "Sync now" in Settings. | The task shows 16:00 in the app. | |
| 6 | In the app, change the title of the task. | The event has the new title, and the note is still there. | |
| 7 | In Apple Calendar, delete the event. Then select "Sync now". | The task stays in the app and has no date. | |
| 8 | Add a second task with a date. In Apple Calendar, delete the "Todo Grande" calendar. Then select "Sync now". | Settings asks for a new connection. The task keeps its date. | |
| 9 | Connect again. | Apple Calendar has a new "Todo Grande" calendar with the task. | |
| 10 | On a computer, add "Reminder test in 20 minutes". Keep the app on the iPhone closed. | The event has one alert, 15 minutes before. The iPhone shows the alert. Write down how late it is. | |
| 11 | On a computer, add "Quick test in 5 minutes". | The iPhone shows an alert at the time of the task. Write down how late it is, or that it did not come. | |
| 12 | Add "Done test in 30 minutes", wait until the event is in the calendar, and mark the task as done. | The event stays in the calendar and has no alert. | |
| 13 | Add "Repeat test every day 15:00". | Within 2 minutes, the "Todo Grande" calendar has 28 or 29 events "Repeat test", one each day at 15:00. | |
| 14 | In Apple Calendar, delete the event of tomorrow. Then select "Sync now". | Only the task of tomorrow goes away in the app. The other dates stay. | |
| 15 | In Apple Calendar, move the event of the day after tomorrow to 16:00. Then select "Sync now". | Only that date shows 16:00 in the app. | |
| 16 | In the app, open the task of the next date, change the title, select "Save" and then "<date> and later". | All later events have the new title. No day has two events. | |
| 17 | In the app, open a task of the repeat, select "Skip or stop" and then "Stop the repeat". | All events of the open dates go away. | |
| 18 | Connect both calendars. Add "Newest test tomorrow 15:00" and wait until it is in both. In Google Calendar, move the event to 16:00. One minute later, move it to 18:00 in Apple Calendar. Do both within 3 minutes, and do not select "Sync now". | After 5 minutes, the app and both calendars show 18:00. | |
| 19 | On account.apple.com, delete the app-specific password. Then select "Sync now". | Settings shows "Apple refused the app-specific password." | |

Record the date, the app version and the result (pass or fail with a note) of each step in the table.
