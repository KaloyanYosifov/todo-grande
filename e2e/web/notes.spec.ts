import { expect, test } from '@playwright/test';
import { button, logIn, newUser, open, tap, typeInto } from '../helpers';

test('task lines, links and backlinks', async ({ page }) => {
  const user = await newUser('Notes');
  await logIn(page, user);

  await open(page, '/notes');
  const title = page.getByRole('textbox', { name: 'Note title' });
  await expect(button(page, 'New note')).toBeVisible();
  await button(page, 'New note').click();
  await expect(title).toBeVisible({ timeout: 15_000 });
  await typeInto(page, 'Note title', 'Trip');
  await typeInto(page, 'Text', '- [ ] Buy tickets\nsee [[Gift list]]');
  await tap(button(page, 'Save note'));
  await expect(page.getByRole('checkbox', { name: 'Done: Buy tickets' })).toBeVisible();

  // The line is a task in Today. Ticking it there ticks the line.
  await open(page, '/today');
  await tap(page.getByRole('checkbox', { name: 'Done: Buy tickets' }));
  await open(page, '/notes');
  await tap(button(page, 'Open Trip'));
  await expect(page.getByRole('checkbox', { name: 'Done: Buy tickets' })).toBeChecked();

  // The link makes the note and opens it, and the backlink shows.
  await tap(page.getByText('Gift list', { exact: true }));
  await tap(button(page, 'Create note'));
  await expect(page.getByText('BACKLINKS')).toBeVisible({ timeout: 20_000 });
  await expect(button(page, 'Open Trip')).toBeVisible();
});
