import { expect, test } from '@playwright/test';
import { button, db, logIn, newUser, open as openPath, openTask, quickAdd, tap, typeInto, userId, waitSynced } from '../helpers';

const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/** The local day [days] after today as YYYY-MM-DD. */
function day(days: number): string {
  const d = new Date();
  d.setDate(d.getDate() + days);
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
}

/** "23 Dec", as the rows show a date. */
function short(date: string): string {
  const [, m, d] = date.split('-').map(Number);
  return `${d} ${months[m - 1]}`;
}

test('a daily repeat: next dates, done, skip and stop', async ({ page }) => {
  const user = await newUser('Repeats');
  await logIn(page, user);

  await quickAdd(page, 'Water the plants every day');
  await waitSynced(page);
  const repeat = () =>
    db(`SELECT id FROM repeats WHERE title = 'Water the plants' AND created_by = '${userId(user.email)}'`)[0]?.[0];
  await expect.poll(repeat, { timeout: 20_000 }).toBeTruthy();
  const id = repeat();
  const open = () =>
    db(
      `SELECT count(*), coalesce(max(repeat_date)::text, '') FROM tasks
       WHERE repeat_id = '${id}' AND done_at IS NULL AND deleted_at IS NULL`,
    )[0];

  // The first task and the dates of the next 28 days.
  await expect.poll(open, { timeout: 30_000 }).toEqual(['29', day(28)]);
  const row = button(page, /^Open Water the plants /);
  await expect(row).toHaveCount(1);

  await tap(page.getByRole('checkbox', { name: 'Done: Water the plants' }));
  await expect(button(page, new RegExp(`^Open Water the plants .*next on ${short(day(1))}`))).toBeVisible({
    timeout: 20_000,
  });
  await expect(row).toHaveCount(1);

  // Undo, then skip the date of today.
  await tap(page.getByRole('checkbox', { name: 'Done: Water the plants' }));
  await expect(page.getByRole('checkbox', { name: 'Done: Water the plants', checked: false })).toBeVisible();
  await waitSynced(page);
  await openTask(page, 'Water the plants');
  await tap(button(page, 'Skip or stop'));
  await tap(button(page, `Skip ${short(day(0))}`));
  await waitSynced(page);
  await expect.poll(open, { timeout: 30_000 }).toEqual(['28', day(28)]);
  expect(db(`SELECT count(*) FROM tasks WHERE repeat_id = '${id}' AND repeat_date = '${day(0)}'`)).toEqual([['0']]);

  // Upcoming now shows the task of tomorrow. Stop the repeat from it.
  await expect(row).toHaveCount(1, { timeout: 20_000 });
  await expect(
    page.getByRole('banner', { name: 'Upcoming' }).getByRole('button', { name: /^Open Water the plants .*Tomorrow$/ }),
  ).toBeVisible();
  await openTask(page, 'Water the plants');
  await tap(button(page, 'Skip or stop'));
  await tap(button(page, 'Stop the repeat'));
  await expect(row).toHaveCount(0, { timeout: 20_000 });
  await waitSynced(page);
  await expect.poll(() => open()[0], { timeout: 30_000 }).toBe('0');
});

test('a change of a later date keeps the dates before it', async ({ page }) => {
  const user = await newUser('Later');
  await logIn(page, user);
  await quickAdd(page, 'Feed the cat every day');
  const open = () =>
    db(
      `SELECT title, count(*), min(repeat_date)::text, max(repeat_date)::text FROM tasks
       WHERE created_by = '${userId(user.email)}' AND done_at IS NULL GROUP BY title ORDER BY min(repeat_date)`,
    );
  await expect.poll(open, { timeout: 30_000 }).toEqual([['Feed the cat', '29', day(0), day(28)]]);

  await openPath(page, `/today?date=${day(3)}`);
  await openTask(page, 'Feed the cat');
  await typeInto(page, 'Title', 'Feed both cats');
  await tap(button(page, 'Save task'));
  await tap(button(page, `${short(day(3))} and later`));
  await waitSynced(page);
  await expect
    .poll(open, { timeout: 30_000 })
    .toEqual([
      ['Feed the cat', '3', day(0), day(2)],
      ['Feed both cats', '26', day(3), day(28)],
    ]);

  await openPath(page, '/today');
  await expect(button(page, /^Open Feed the cat /)).toHaveCount(1, { timeout: 20_000 });
});
