import { expect, Page, test } from '@playwright/test';
import { button, closeContexts, db, fakeICloud, logIn, newUser, open, quickAdd, tap, typeInto, userId } from '../helpers';

/** Connects Apple Calendar in the settings. */
async function connectApple(page: Page, appleId: string) {
  await open(page, '/settings');
  await tap(button(page, 'Connect Apple Calendar'));
  await typeInto(page, 'Apple Account email', appleId);
  await typeInto(page, 'App-specific password', 'abcd-efgh-ijkl-mnop');
  await tap(button(page, 'Log in to Apple Calendar'));
  // Disconnect shows when the synced Apple status is connected.
  await expect(button(page, 'Disconnect Apple Calendar')).toBeVisible({ timeout: 30_000 });
}

/** The paths of the events in the app calendar. */
async function events(calendar: string, appleId: string): Promise<string[]> {
  const xml = await fakeICloud(
    'PROPFIND',
    calendar,
    appleId,
    '<d:propfind xmlns:d="DAV:"><d:prop><d:getetag/></d:prop></d:propfind>',
  );
  return [...xml.matchAll(/<href>([^<]+\.ics)<\/href>/g)].map((m) => m[1]);
}

test.afterEach(closeContexts);

test('Apple round trip for a dated task', async ({ browser }) => {
  const user = await newUser('Iva');
  const page = await (await browser.newContext()).newPage();
  await logIn(page, user);

  const appleId = `iva-${Date.now()}`;
  // A calendar that exists before the connection shows read-only.
  await fakeICloud('MKCALENDAR', `/${appleId}/`, appleId).catch(() => {});
  await fakeICloud(
    'MKCALENDAR',
    `/${appleId}/home/`,
    appleId,
    '<c:mkcalendar xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav"><d:set><d:prop><d:displayname>Home</d:displayname></d:prop></d:set></c:mkcalendar>',
  );
  const now = new Date();
  const today = `${now.getFullYear()}${String(now.getMonth() + 1).padStart(2, '0')}${String(now.getDate()).padStart(2, '0')}`;
  await fakeICloud(
    'PUT',
    `/${appleId}/home/yoga.ics`,
    appleId,
    ['BEGIN:VCALENDAR', 'VERSION:2.0', 'PRODID:-//e2e//EN', 'BEGIN:VEVENT', 'UID:yoga', 'DTSTAMP:20261201T000000Z',
      `DTSTART;VALUE=DATE:${today}`, 'SUMMARY:Yoga', 'END:VEVENT', 'END:VCALENDAR', ''].join('\r\n'),
  );

  await connectApple(page, appleId);
  await expect(page.getByRole('switch', { name: 'Show Home from Apple' })).toBeVisible({ timeout: 20_000 });
  await open(page, '/today');
  await expect(button(page, 'Make task: Yoga')).toBeVisible({ timeout: 30_000 });

  // A dated task goes to the calendar that the app made.
  await quickAdd(page, 'Concert today 15:00');
  const href = db(`SELECT app_calendar_href FROM apple_accounts WHERE user_id = '${userId(user.email)}'`)[0][0];
  const calendar = new URL(href).pathname;
  await expect.poll(async () => (await events(calendar, appleId)).length, { timeout: 30_000 }).toBe(1);
  const [event] = await events(calendar, appleId);
  const body = await fakeICloud('GET', event, appleId);
  expect(body).toContain('SUMMARY:Concert');

  // An edit in Apple Calendar moves the task to 16:00. The server gives the
  // time of a change in whole seconds, so an edit in the second of the task is not newer.
  await page.waitForTimeout(1_500);
  await fakeICloud('PUT', event, appleId, body.replace(/T150000/g, 'T160000').replace(/T153000/g, 'T163000'));
  await expect(button(page, /^Open Concert .*16:00/)).toBeVisible({ timeout: 30_000 });

  // A delete in Apple Calendar clears the date and keeps the task.
  await fakeICloud('DELETE', event, appleId);
  await expect
    .poll(() => db(`SELECT coalesce(date::text, 'none') FROM tasks WHERE title = 'Concert' AND created_by = '${userId(user.email)}'`)[0]?.[0], { timeout: 30_000 })
    .toBe('none');

  // A task with a time gets an alarm 15 minutes before. A done task has none.
  await quickAdd(page, 'Call mom in 45 minutes');
  await expect.poll(async () => (await events(calendar, appleId)).length, { timeout: 30_000 }).toBe(1);
  const [call] = await events(calendar, appleId);
  const callBody = await fakeICloud('GET', call, appleId);
  expect(callBody).toContain('SUMMARY:Call mom');
  expect(callBody).toContain('TRIGGER:-PT15M');
  await tap(page.getByRole('checkbox', { name: 'Done: Call mom' }));
  await expect.poll(async () => await fakeICloud('GET', call, appleId), { timeout: 30_000 }).not.toContain('TRIGGER');
  expect(await events(calendar, appleId)).toEqual([call]);
});
