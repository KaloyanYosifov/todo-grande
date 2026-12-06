import { BrowserContext, expect, Page, test } from '@playwright/test';
import { button, closeContexts, db, logIn, newUser, open, serverDown, serverUp, tap, typeInto, userId, waitSynced } from '../helpers';

async function edit(page: Page, text: string) {
  await tap(button(page, 'Edit note'));
  await typeInto(page, 'Text', text);
  await tap(button(page, 'Save note'));
}


test.afterEach(closeContexts);

test('offline edits in two places keep both versions', async ({ browser }) => {
  const userA = await newUser('Ada');
  const userB = await newUser('Ben');
  const ctxA: BrowserContext = await browser.newContext();
  const ctxB: BrowserContext = await browser.newContext();
  const a = await ctxA.newPage();
  const b = await ctxB.newPage();
  await logIn(a, userA);
  await logIn(b, userB);

  // Share a list and put a note in it.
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

  // The app makes new notes in Inbox, so the test puts the note in Us on the server.
  const listId = db(`SELECT id FROM lists WHERE name = 'Us' AND owner_id = '${userId(userA.email)}'`)[0][0];
  const noteId = db(
    `INSERT INTO notes (list_id, title, body_md) VALUES ('${listId}', 'Plans', 'first version') RETURNING id`,
  )[0][0];
  await open(a, `/notes/${noteId}`);
  await open(b, `/notes/${noteId}`);
  await expect(a.getByText('first version')).toBeVisible({ timeout: 20_000 });
  await expect(b.getByText('first version')).toBeVisible({ timeout: 20_000 });

  serverDown();
  await edit(a, 'edit of Ada');
  await edit(b, 'edit of Ben');
  await serverUp();
  await waitSynced(a);
  await waitSynced(b);

  // The conflict alert shows for both members, so take the first page that shows it.
  // The alert text can be its own node or part of a group label.
  const alert = (p: Page) => p.getByText('Edited in 2 places').or(p.getByLabel(/Edited in 2 places/));
  await expect
    .poll(async () => (await alert(a).count()) + (await alert(b).count()), { timeout: 20_000 })
    .toBeGreaterThan(0);
  const page = (await alert(a).count()) > 0 ? a : b;
  await tap(button(page, 'Keep mine'));
  const mine = page === a ? 'edit of Ada' : 'edit of Ben';
  await expect(a.getByText(mine)).toBeVisible({ timeout: 20_000 });
  await expect(b.getByText(mine)).toBeVisible({ timeout: 20_000 });
});
