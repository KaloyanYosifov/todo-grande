import { expect, Page, test } from '@playwright/test';
import { button, db, logIn, newUser, tap, userId } from '../helpers';

/** Replaces the speech recognition of the browser. window.say sends all words so far. */
async function fakeSpeech(page: Page) {
  await page.addInitScript(() => {
    const w = window as unknown as Record<string, unknown>;
    w.webkitSpeechRecognition = class {
      onstart?: (e: Event) => void;
      onend?: (e: Event) => void;
      onresult?: (e: unknown) => void;
      running = false;
      start() {
        // Like a browser: a start before the end of the last session throws.
        if (this.running) throw new DOMException('already started', 'InvalidStateError');
        this.running = true;
        w.say = (transcript: string) => {
          const result = { length: 1, isFinal: false, item: () => ({ transcript, confidence: 0.9 }) };
          this.onresult?.({ results: { length: 1, item: () => result } });
        };
        setTimeout(() => this.onstart?.(new Event('start')));
      }
      stop() {
        setTimeout(() => {
          this.running = false;
          this.onend?.(new Event('end'));
        }, 200);
      }
      abort() {
        this.stop();
      }
    };
  });
}

const say = (page: Page, words: string) =>
  page.evaluate((t) => (window as unknown as { say: (t: string) => void }).say(t), words);

test('a spoken task', async ({ page }) => {
  await fakeSpeech(page);
  const user = await newUser('Voice');
  await logIn(page, user);

  await tap(button(page, 'Speak a task'));
  await expect(button(page, 'Stop listening')).toBeVisible();
  await expect(page.getByRole('group', { name: /^Listening/ })).toBeVisible();
  await say(page, 'take out the bins');
  await say(page, 'take out the bins tomorrow at 8 p.m.');
  await expect(page.getByRole('group', { name: 'take out the bins · Tomorrow, 20:00 · reminder 15 min before' })).toBeVisible();

  // The silence ends the speech and saves nothing.
  await expect(button(page, 'Speak a task')).toBeVisible({ timeout: 10_000 });
  const id = userId(user.email);
  const tasks = () => db(`SELECT title, time FROM tasks WHERE created_by = '${id}'`);
  expect(tasks()).toEqual([]);

  await tap(button(page, 'Add this task'));
  await expect.poll(tasks, { timeout: 20_000 }).toEqual([['take out the bins', '20:00:00']]);
  await expect(page.getByRole('textbox', { name: 'Add a task' })).toHaveValue('');
});

test('a second recording right after a stop', async ({ page }) => {
  await fakeSpeech(page);
  await logIn(page, await newUser('Voice'));

  await tap(button(page, 'Speak a task'));
  await expect(page.getByRole('group', { name: /^Listening/ })).toBeVisible();
  await say(page, 'call mom');
  await tap(button(page, 'Stop listening'));
  await tap(button(page, 'Speak a task'));
  await page.waitForTimeout(1_500);
  await expect(button(page, 'Stop listening')).toBeVisible();
  await say(page, 'tomorrow at eight thirty');
  await expect(page.getByRole('textbox', { name: 'Add a task' })).toHaveValue('call mom tomorrow at eight thirty');
  await expect(page.getByRole('group', { name: /^call mom · Tomorrow, 08:30/ })).toBeVisible();
});

test('a browser with no speech recognition', async ({ page }) => {
  await page.addInitScript(() => {
    for (const name of ['SpeechRecognition', 'webkitSpeechRecognition']) {
      delete (window as unknown as Record<string, unknown>)[name];
    }
  });
  await logIn(page, await newUser('Voice'));

  await tap(button(page, 'Speak a task'));
  await expect(page.getByRole('group', { name: 'This browser has no speech recognition. Use Chrome, Edge or Safari.' })).toBeVisible();
  await expect(button(page, 'Speak a task')).toBeVisible();
});
