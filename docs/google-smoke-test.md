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
| 5 | In the Google account page (Security, Third-party access), remove the access of the app. Then select "Sync now". | Settings shows "Google access was revoked. Tasks do not reach Google." and "Reconnect Google". | |
| 6 | Select "Reconnect Google" and give access again. | Settings shows "Google connected", and the same "Todo Grande" calendar is used. | |

Record the date, the app version and the result (pass or fail with a note) of each step in the table. After the check, remove the test credentials from `deploy/compose/dev.env`.
