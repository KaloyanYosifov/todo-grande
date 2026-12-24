import { expect, test } from '@playwright/test';
import { button, logIn, newUser, open, tap, typeInto, waitSynced } from '../helpers';

test('task lines, links and backlinks', async ({ page }) => {
  const user = await newUser('Notes');
  await logIn(page, user);
  // The Inbox of a new user, where new notes go, arrives with the first sync.
  await waitSynced(page);

  await open(page, '/notes');
  const title = page.getByRole('textbox', { name: 'Note title' });
  await expect(button(page, 'New note')).toBeVisible();
  await tap(button(page, 'New note'));
  await page.waitForURL(/edit=1/, { timeout: 15_000 });
  await expect(title).toBeVisible({ timeout: 15_000 });
  await typeInto(page, 'Note title', 'Trip');
  await typeInto(page, 'Text', '- [ ] Buy tickets\nsee [[Gift list]]');
  await tap(button(page, 'Save note'));
  await expect(page.getByRole('checkbox', { name: 'Done: Buy tickets' })).toBeVisible();

  // The line is a task in Today. Ticking it there ticks the line.
  await open(page, '/today');
  // The note page has a checkbox with the same name.
  await expect(page.getByRole('textbox', { name: 'Add a task' })).toBeVisible();
  const done = page.getByRole('checkbox', { name: 'Done: Buy tickets' });
  await tap(done);
  await expect(done).toBeChecked();
  await open(page, '/notes');
  await tap(button(page, 'Open Trip'));
  await expect(page.getByRole('checkbox', { name: 'Done: Buy tickets' })).toBeChecked();

  // The link makes the note and opens it, and the backlink shows.
  await tap(page.getByText('Gift list', { exact: true }));
  await tap(button(page, 'Create note'));
  // The section title is part of the label of its group.
  await expect(page.getByLabel(/Backlinks/)).toBeVisible({ timeout: 20_000 });
  await expect(button(page, 'Open Trip')).toBeVisible();
});
