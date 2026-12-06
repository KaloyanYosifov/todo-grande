import { expect, test } from '@playwright/test';
import { button, db, logIn, newUser, open, quickAdd, tap, userId } from '../helpers';

test('week block, month chip and a calendar toggle', async ({ page }) => {
  const user = await newUser('Calendar');
  await logIn(page, user);
  await quickAdd(page, 'Dentist 10:00');
  await expect(button(page, /^Open Dentist /)).toBeVisible();

  // A shown calendar with one event. The server writes these rows, so the test does too.
  const id = userId(user.email);
  db(`INSERT INTO calendars (user_id, google_calendar_id, name, color, shown) VALUES ('${id}', 'work', 'Work', '#1D4F9A', true)`);
  db(
    `INSERT INTO calendar_events (user_id, calendar_id, google_event_id, title, start_at, end_at, all_day)
     SELECT '${id}', id, 'ev1', 'Standup', date_trunc('day', now()) + interval '11 hours',
            date_trunc('day', now()) + interval '11 hours 30 minutes', false
     FROM calendars WHERE user_id = '${id}' AND name = 'Work'`,
  );

  await open(page, '/calendar?view=week');
  await expect(button(page, /^Dentist/)).toBeVisible();
  await expect(button(page, /^Standup/)).toBeVisible({ timeout: 20_000 });

  await tap(button(page, 'Month'));
  await expect(button(page, 'Dentist')).toBeVisible();

  await tap(button(page, 'Week'));
  await tap(page.getByRole('switch', { name: 'Show Work' }).or(page.getByText('Show Work')));
  await expect(button(page, /^Standup/)).toHaveCount(0, { timeout: 20_000 });
});
