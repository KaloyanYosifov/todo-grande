import { expect, test } from '@playwright/test';
import { button, closeContexts, logIn, newUser, open, openTask, quickAdd, tap, typeInto } from '../helpers';


test.afterEach(closeContexts);

test('share a list, add and assign tasks, and remove the member', async ({ browser }) => {
  const userA = await newUser('Anna');
  const userB = await newUser('Boris');
  const a = await (await browser.newContext()).newPage();
  const b = await (await browser.newContext()).newPage();
  await logIn(a, userA);
  await logIn(b, userB);

  // A makes "Us" and shares it. B joins with the code.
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

  // A task that A adds in Us shows for B.
  await open(a, '/today');
  await quickAdd(a, 'Shared task #us');
  await open(b, '/today');
  await expect(button(b, /^Open Shared task /)).toBeVisible({ timeout: 20_000 });

  // B assigns a task to A, and it shows in A's Today.
  await quickAdd(b, 'For Anna #us');
  await openTask(b, 'For Anna');
  // An open menu keeps its items, so open it again until the members have loaded.
  const anna = b.getByRole('menuitem', { name: 'Anna' });
  await expect(async () => {
    if ((await b.getByRole('menuitem').count()) > 0) await b.keyboard.press('Escape');
    await tap(b.getByRole('button', { name: /Nobody/ }));
    await expect(anna).toBeVisible({ timeout: 2_000 });
  }).toPass({ timeout: 20_000 });
  await tap(anna);
  await tap(button(b, 'Save task'));
  await expect(button(a, /^Open For Anna .*Anna/)).toBeVisible({ timeout: 20_000 });

  // A removes B, and the list leaves B's side bar.
  await open(a, '/lists');
  await tap(button(a, `Remove ${userB.email.split('@')[0]}`));
  await tap(button(a, 'Confirm remove'));
  await expect(button(b, 'Us')).toHaveCount(0, { timeout: 20_000 });
});
