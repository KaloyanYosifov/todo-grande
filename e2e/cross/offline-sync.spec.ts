import { expect, test } from '@playwright/test';
import { closeContexts, logIn, newUser, quickAdd, serverDown, serverUp, syncLabel, waitSynced } from '../helpers';


test.afterEach(closeContexts);

test('a task added offline reaches a second session', async ({ browser }) => {
  const user = await newUser('Offline');
  const a = await browser.newContext();
  const pageA = await a.newPage();
  await logIn(pageA, user);
  await waitSynced(pageA);

  // Offline only after the page is open. A reload offline cannot open the app.
  serverDown();
  await expect(syncLabel(pageA, /^Offline · 0 pending$/)).toBeVisible({ timeout: 30_000 });
  await quickAdd(pageA, 'Offline task');
  await expect(syncLabel(pageA, 'Offline · 1 pending')).toBeVisible();
  await serverUp();
  await waitSynced(pageA);

  const b = await browser.newContext();
  const pageB = await b.newPage();
  await logIn(pageB, user);
  await expect(pageB.getByRole('button', { name: /^Open Offline task / })).toBeVisible({ timeout: 20_000 });
  await a.close();
  await b.close();
});
