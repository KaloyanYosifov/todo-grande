import { expect, Page, test } from '@playwright/test';
import { button, closeContexts, db, enableSemantics, fakeGoogle, logIn, newUser, open, quickAdd, tap, typeInto, userId } from '../helpers';

type FakeEvent = {
  id: string;
  summary: string;
  start?: { dateTime?: string; date?: string };
  reminders?: { overrides?: { method: string; minutes: number }[] };
};

async function connectGoogle(page: Page) {
  await open(page, '/settings');
  // The fake signs in at once and sends the browser back to the settings.
  await tap(button(page, 'Connect Google'));
  // The OAuth redirect and then the silent login load the page again, so the
  // semantics tree is off until the last load.
  await page.waitForURL((url) => url.pathname === '/auth/callback', { timeout: 30_000 });
  await page.waitForURL(/google=/, { timeout: 30_000 });
  await expect(async () => {
    await enableSemantics(page);
    await expect(page.getByText('Google connected', { exact: true }).first()).toBeVisible({ timeout: 2_000 });
  }).toPass({ timeout: 30_000 });
  // Disconnect shows when the synced Google status is connected.
  await expect(button(page, 'Disconnect Google')).toBeVisible({ timeout: 30_000 });
}

function appCalendar(email: string): string {
  return db(`SELECT app_calendar_id FROM google_accounts WHERE user_id = '${userId(email)}'`)[0][0];
}

async function events(calendarId: string): Promise<FakeEvent[]> {
  return ((await fakeGoogle('GET', `/events/${encodeURIComponent(calendarId)}`)) as { items: FakeEvent[] }).items;
}


test.afterEach(closeContexts);

test('Google round trip for a shared dated task', async ({ browser }) => {
  const userA = await newUser('Gina');
  const userB = await newUser('Hugo');
  const a = await (await browser.newContext()).newPage();
  const b = await (await browser.newContext()).newPage();
  await logIn(a, userA);
  await logIn(b, userB);

  // B connects first, then A.
  await connectGoogle(b);
  await connectGoogle(a);

  // Share "Us" with B.
  await open(a, '/lists');
  await typeInto(a, 'New list', 'Us');
  await tap(button(a, 'Create list'));
  await tap(button(a, 'Share Us'));
  const code = (await a.getByText(/^[A-Z0-9-]{6,}$/).first().textContent({ timeout: 30_000 }))!.trim();
  await tap(button(a, 'Done'));
  await open(b, '/lists');
  await typeInto(b, 'Invite code', code);
  await tap(button(b, 'Join a list'));
  await expect(button(b, 'Leave Us')).toBeVisible({ timeout: 20_000 });

  // A dated task in Us with no assignee goes to both calendars.
  await open(a, '/today');
  await quickAdd(a, 'Concert today 15:00 #us');
  const calA = appCalendar(userA.email);
  const calB = appCalendar(userB.email);
  await expect.poll(async () => (await events(calA)).map((e) => e.summary), { timeout: 30_000 }).toContain('Concert');
  await expect.poll(async () => (await events(calB)).map((e) => e.summary), { timeout: 30_000 }).toContain('Concert');

  // A Google edit moves A's event to 16:00. Both see 16:00, and B's event moves.
  const eventA = (await events(calA)).find((e) => e.summary === 'Concert')!;
  const day = new Date();
  const at = (h: number) => new Date(day.getFullYear(), day.getMonth(), day.getDate(), h).toISOString();
  await fakeGoogle('POST', `/events/${encodeURIComponent(calA)}/${eventA.id}`, {
    start: { dateTime: at(16) },
    end: { dateTime: at(17) },
  });
  // The time is part of the label of the task row.
  await expect(button(a, /^Open Concert .*16:00/)).toBeVisible({ timeout: 30_000 });
  await open(b, '/today');
  await expect(button(b, /^Open Concert .*16:00/)).toBeVisible({ timeout: 30_000 });
  await expect
    .poll(async () => Date.parse((await events(calB)).find((e) => e.summary === 'Concert')?.start?.dateTime ?? ''), {
      timeout: 30_000,
    })
    .toBe(Date.parse(at(16)));

  // A Google delete clears the date and keeps the task.
  await fakeGoogle('DELETE', `/events/${encodeURIComponent(calA)}/${eventA.id}`);
  await expect
    .poll(() => db(`SELECT coalesce(date::text, 'none') FROM tasks WHERE title = 'Concert' AND created_by = '${userId(userA.email)}'`)[0]?.[0], { timeout: 30_000 })
    .toBe('none');

  // A task with a time gets a popup 15 minutes before. A done task has none.
  await open(a, '/today');
  const added = Date.now();
  await quickAdd(a, 'Call mom in 45 minutes');
  await expect.poll(async () => (await events(calA)).map((e) => e.summary), { timeout: 30_000 }).toContain('Call mom');
  const call = (await events(calA)).find((e) => e.summary === 'Call mom')!;
  expect(Math.abs(Date.parse(call.start?.dateTime ?? '') - (added + 45 * 60_000))).toBeLessThanOrEqual(2 * 60_000);
  expect(call.reminders?.overrides).toEqual([{ method: 'popup', minutes: 15 }]);
  await tap(a.getByRole('checkbox', { name: 'Done: Call mom' }));
  await expect
    .poll(async () => (await events(calA)).find((e) => e.summary === 'Call mom')?.reminders?.overrides ?? [], {
      timeout: 30_000,
    })
    .toEqual([]);
  expect((await events(calA)).map((e) => e.summary)).toContain('Call mom');

  // When Google drops the app access, the settings ask for a new connection.
  await fakeGoogle('POST', '/revoke-all');
  await open(a, '/settings');
  await expect(button(a, 'Reconnect Google')).toBeVisible({ timeout: 60_000 });
});
