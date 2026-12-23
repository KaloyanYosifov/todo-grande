import { expect, test } from '@playwright/test';
import { button, db, logIn, newUser, openTask, quickAdd, tap, typeInto, userId, waitSynced } from '../helpers';

test('quick add, edit, done and delete a task', async ({ page }) => {
  const user = await newUser('Tasks');
  await logIn(page, user);

  await quickAdd(page, 'Buy milk today 18:00');
  await expect(button(page, /^Open Buy milk /)).toBeVisible();

  await openTask(page, 'Buy milk');
  await typeInto(page, 'Title', 'Buy oat milk');
  await tap(button(page, 'Save task'));
  await expect(button(page, /^Open Buy oat milk /)).toBeVisible();

  await tap(page.getByRole('checkbox', { name: 'Done: Buy oat milk' }));
  await expect(page.getByRole('banner', { name: 'DONE' })).toBeVisible();
  await waitSynced(page);
  expect(
    db(`SELECT done_at IS NOT NULL FROM tasks WHERE title = 'Buy oat milk' AND created_by = '${userId(user.email)}'`),
  ).toEqual([['t']]);

  await openTask(page, 'Buy oat milk');
  await tap(button(page, 'Delete task'));
  await expect(page.getByText('Delete this task?')).toBeVisible();
  await tap(button(page, 'Confirm delete'));
  await expect(button(page, /^Open Buy oat milk /)).toHaveCount(0);
  await waitSynced(page);
  expect(db(`SELECT count(*) FROM tasks WHERE title = 'Buy oat milk' AND created_by = '${userId(user.email)}'`)).toEqual([['0']]);
});
