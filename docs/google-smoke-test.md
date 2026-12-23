# Manual Google Calendar smoke test

The automated tests use the fake Google server. Do this check against the real Google API before each release.

## Setup

1. Use a separate test Google account and its calendar. Do not use a personal account.
2. In the Google Cloud console, keep the OAuth client in "Testing" mode, and add the test account as a test user.
3. Put the test client ID and secret in `deploy/compose/dev.env` (git ignores this file):
   - `GOOGLE_CLIENT_ID` and `GOOGLE_CLIENT_SECRET`: the test client.
   - Remove `GOOGLE_AUTH_URL`, `GOOGLE_TOKEN_URL` and `GOOGLE_API_BASE`, so that the api uses the real Google endpoints.
   - Add `http://localhost:17088/api/google/callback` as an authorized redirect URI of the client.
4. Never put the credentials in a test, a log, a screenshot or a commit.
5. Start the stack with `DISABLE_TOTP=true make stack-up`, run `scripts/seed-dev-users.sh`, and log in as `you@example.com` on the auth host.

## Steps

| # | Step | Expected | Result |
|---|---|---|---|
| 1 | In Settings, select "Connect Google" and give access with the test account. | Settings shows "Google connected". Google Calendar has a new calendar "Todo Grande". | |
| 2 | Add a task with a date and a time, for example "Smoke test tomorrow 15:00". | Within 10 s, the event shows in the "Todo Grande" calendar at that time. | |
| 3 | In Google Calendar, move the event to 16:00. Then select "Sync now" in Settings. | The task shows 16:00 in the app. | |
| 4 | In Google Calendar, delete the event. Then select "Sync now". | The task stays in the app and has no date. | |
| 5 | On a computer, add "Reminder test in 20 minutes". Keep the app on the iPhone closed. | The event has one alert, 15 minutes before. The iPhone shows the alert. Write down how late it is. | |
| 6 | On a computer, add "Quick test in 5 minutes". | The iPhone shows an alert at the time of the task. Write down how late it is, or that it did not come. | |
| 7 | Add "Done test in 30 minutes", wait until the event is in the calendar, and mark the task as done. | The event stays in the calendar and has no alert. | |
| 8 | Add "Repeat test every day 15:00". | Within 2 minutes, the "Todo Grande" calendar has 28 or 29 events "Repeat test", one each day at 15:00. | |
| 9 | In Google Calendar, delete the event of tomorrow. Then select "Sync now". | Only the task of tomorrow goes away in the app. The other dates stay. | |
| 10 | In Google Calendar, move the event of the day after tomorrow to 16:00. Then select "Sync now". | Only that date shows 16:00 in the app. | |
| 11 | In the app, open the task of the next date, change the title, select "Save" and then "<date> and later". | All later events have the new title. No day has two events. | |
| 12 | In the app, open a task of the repeat, select "Skip or stop" and then "Stop the repeat". | All events of the open dates go away. | |
| 13 | Connect both calendars. Add "Newest test tomorrow 15:00" and wait until it is in both. In Apple Calendar, move the event to 16:00. One minute later, move it to 18:00 in Google Calendar. Do both within 3 minutes, and do not select "Sync now". | After 5 minutes, the app and both calendars show 18:00. | |
| 14 | In the Google account page (Security, Third-party access), remove the access of the app. Then select "Sync now". | Settings shows "Google access was revoked. Tasks do not reach Google." and "Reconnect Google". | |
| 15 | Select "Reconnect Google" and give access again. | Settings shows "Google connected", and the same "Todo Grande" calendar is used. | |

Record the date, the app version and the result (pass or fail with a note) of each step in the table. After the check, remove the test credentials from `deploy/compose/dev.env`.
