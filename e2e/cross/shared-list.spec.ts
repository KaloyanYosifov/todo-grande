import { expect, test } from '@playwright/test';
import { button, logIn, newUser, open, quickAdd, tap, typeInto } from '../helpers';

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
  const code = (await a.getByText(/^[A-Z0-9-]{6,}$/).first().textContent())!.trim();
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
  await tap(button(b, /^Open For Anna /));
  await tap(b.getByRole('button', { name: /Nobody/ }));
  await tap(b.getByRole('menuitem', { name: 'Anna' }).or(b.getByText('Anna', { exact: true })));
  await tap(button(b, 'Save task'));
  await expect(button(a, /^Open For Anna .*Anna/)).toBeVisible({ timeout: 20_000 });

  // A removes B, and the list leaves B's side bar.
  await open(a, '/lists');
  await tap(button(a, 'Remove Boris'));
  await tap(button(a, 'Confirm remove'));
  await expect(button(b, 'Us')).toHaveCount(0, { timeout: 20_000 });
});
