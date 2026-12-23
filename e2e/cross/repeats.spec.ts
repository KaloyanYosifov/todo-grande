import { expect, Page, test } from '@playwright/test';
import {
  button,
  closeContexts,
  db,
  enableSemantics,
  fakeGoogle,
  logIn,
  newUser,
  open,
  quickAdd,
  serverDown,
  serverUp,
  tap,
  typeInto,
  userId,
  waitSynced,
} from '../helpers';

type FakeEvent = { id: string; summary: string; start?: { dateTime?: string; date?: string } };

async function connectGoogle(page: Page) {
  await open(page, '/settings');
  await tap(button(page, 'Connect Google'));
  // The OAuth redirect and then the silent login load the page again.
  await page.waitForURL((url) => url.pathname === '/auth/callback', { timeout: 30_000 });
  await page.waitForURL(/google=/, { timeout: 30_000 });
  await expect(async () => {
    await enableSemantics(page);
    await expect(page.getByText('Google connected', { exact: true }).first()).toBeVisible({ timeout: 2_000 });
  }).toPass({ timeout: 30_000 });
  await expect(button(page, 'Disconnect Google')).toBeVisible({ timeout: 30_000 });
}

function appCalendar(email: string): string {
  return db(`SELECT app_calendar_id FROM google_accounts WHERE user_id = '${userId(email)}'`)[0][0];
}

async function events(calendarId: string, title: string): Promise<FakeEvent[]> {
  const all = ((await fakeGoogle('GET', `/events/${encodeURIComponent(calendarId)}`)) as { items: FakeEvent[] }).items;
  return all.filter((e) => e.summary === title);
}

/** The local day [days] after today as YYYY-MM-DD. */
function day(days: number): string {
  const d = new Date();
  d.setDate(d.getDate() + days);
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
}

function repeatOf(title: string, email: string): string {
  return db(`SELECT id FROM repeats WHERE title = '${title}' AND created_by = '${userId(email)}'`)[0]?.[0];
}

test.afterEach(closeContexts);

test('a shared repeat in two Google calendars, a calendar skip, a stop and an offline done', async ({ browser }) => {
  const userA = await newUser('Rita');
  const userB = await newUser('Ravi');
  const a = await (await browser.newContext()).newPage();
  const b = await (await browser.newContext()).newPage();
  await logIn(a, userA);
  await logIn(b, userB);
  await connectGoogle(b);
  await connectGoogle(a);

  // A shares "Us" with B.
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

  // The first task and the next 28 days go to both calendars.
  await open(a, '/today');
  await quickAdd(a, 'Take out the bins every day #us');
  const calA = appCalendar(userA.email);
  const calB = appCalendar(userB.email);
  await expect.poll(async () => (await events(calA, 'Take out the bins')).length, { timeout: 60_000 }).toBe(29);
  await expect.poll(async () => (await events(calB, 'Take out the bins')).length, { timeout: 60_000 }).toBe(29);

  // A delete of the event of tomorrow in A's calendar skips that date for both.
  const bins = repeatOf('Take out the bins', userA.email);
  const tomorrow = (await events(calA, 'Take out the bins')).find((e) => (e.start?.date ?? e.start?.dateTime ?? '').startsWith(day(1)))!;
  expect(tomorrow).toBeTruthy();
  await fakeGoogle('DELETE', `/events/${encodeURIComponent(calA)}/${tomorrow.id}`);
  const tomorrowTasks = () => db(`SELECT count(*) FROM tasks WHERE repeat_id = '${bins}' AND repeat_date = '${day(1)}'`)[0][0];
  await expect.poll(tomorrowTasks, { timeout: 30_000 }).toBe('0');
  await expect.poll(async () => (await events(calB, 'Take out the bins')).length, { timeout: 30_000 }).toBe(28);
  await a.waitForTimeout(10_000);
  expect(tomorrowTasks()).toBe('0');
  expect((await events(calA, 'Take out the bins')).length).toBe(28);
  expect((await events(calB, 'Take out the bins')).length).toBe(28);

  // A stops the repeat. All events of the open dates go away.
  const row = (p: Page, title: string) => p.getByRole('banner', { name: /^Today/ }).getByRole('button', { name: new RegExp(`^Open ${title} `) });
  await tap(row(a, 'Take out the bins'));
  await expect(button(a, 'Save task')).toBeVisible();
  await tap(button(a, 'Skip or stop'));
  await tap(button(a, 'Stop the repeat'));
  await expect.poll(async () => (await events(calA, 'Take out the bins')).length, { timeout: 60_000 }).toBe(0);
  await expect.poll(async () => (await events(calB, 'Take out the bins')).length, { timeout: 60_000 }).toBe(0);

  // Both finish an "after done" task offline. The next one comes 14 days after today.
  await quickAdd(a, 'Clean the filter every 2 weeks after done #us');
  await open(b, '/today');
  await expect(button(b, /^Open Clean the filter /)).toBeVisible({ timeout: 20_000 });
  await expect(button(a, /^Open Clean the filter /)).toBeVisible();
  await waitSynced(a);
  serverDown();
  try {
    await tap(a.getByRole('checkbox', { name: 'Done: Clean the filter' }));
    await tap(b.getByRole('checkbox', { name: 'Done: Clean the filter' }));
    await expect(a.getByRole('checkbox', { name: 'Done: Clean the filter', checked: true })).toBeVisible();
    await expect(b.getByRole('checkbox', { name: 'Done: Clean the filter', checked: true })).toBeVisible();
  } finally {
    await serverUp();
  }
  await waitSynced(a);
  await waitSynced(b);
  const filter = repeatOf('Clean the filter', userA.email);
  await expect
    .poll(
      () =>
        db(
          `SELECT done_at IS NOT NULL, coalesce(repeat_date::text, '') FROM tasks
           WHERE repeat_id = '${filter}' ORDER BY repeat_date`,
        ),
      { timeout: 30_000 },
    )
    .toEqual([
      ['t', day(0)],
      ['f', day(14)],
    ]);
});
