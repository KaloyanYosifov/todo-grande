import { execFileSync } from 'node:child_process';
import { Browser, expect, Locator, Page } from '@playwright/test';
import { authURL, logInOnAuthPage, User } from './auth';

export { newUser } from './auth';
export type { User } from './auth';

export const baseURL = process.env.E2E_BASE_URL ?? 'http://localhost:28088';
export const fakeGoogleURL = process.env.E2E_FAKE_GOOGLE_URL ?? 'http://localhost:28099';
const composeProject = 'todo-grande-e2e';
/** Runs SQL in the e2e database and returns the rows, one line each, columns split by "|". */
export function db(sql: string): string[][] {
  const out = execFileSync(
    'docker',
    ['compose', '-p', composeProject, 'exec', '-T', 'postgres', 'psql', '-U', 'todo', '-d', 'todo', '-tA', '-c', sql],
    { encoding: 'utf8' },
  );
  return out
    .split('\n')
    .filter((l) => l.trim() !== '')
    .map((l) => l.split('|'));
}

/** Calls a /_fake control endpoint of the fake Google server. */
export async function fakeGoogle(method: 'GET' | 'POST' | 'DELETE', path: string, body?: unknown): Promise<unknown> {
  const response = await fetch(`${fakeGoogleURL}/_fake${path}`, {
    method,
    headers: body === undefined ? {} : { 'Content-Type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  if (!response.ok) throw new Error(`fake ${method} ${path}: ${response.status} ${await response.text()}`);
  const text = await response.text();
  return text === '' ? null : JSON.parse(text);
}

export const fakeICloudURL = process.env.E2E_FAKE_ICLOUD_URL ?? 'http://localhost:28232';

/** Calls the CalDAV server that stands in for iCloud, as the Apple Account. */
export async function fakeICloud(method: string, path: string, appleId: string, body?: string): Promise<string> {
  const headers: Record<string, string> = {
    Authorization: `Basic ${Buffer.from(`${appleId}:any`).toString('base64')}`,
    Depth: '1',
  };
  if (method === 'PUT') headers['Content-Type'] = 'text/calendar';
  const response = await fetch(`${fakeICloudURL}${path}`, { method, headers, body });
  if (!response.ok) throw new Error(`iCloud ${method} ${path}: ${response.status} ${await response.text()}`);
  return response.text();
}

/** Turns on the Flutter accessibility tree, which the role and text locators read. */
export async function enableSemantics(page: Page) {
  // A goto that changes only the hash keeps the page, and the tree is on already.
  const host = page.locator('flt-semantics-host flt-semantics');
  const placeholder = page.locator('flt-semantics-placeholder');
  await expect(host.first().or(placeholder)).toBeAttached({ timeout: 30_000 });
  if ((await placeholder.count()) > 0) await placeholder.dispatchEvent('click');
  await expect(host.first()).toBeAttached();
}

/** Flutter web takes text only from key events into the focused field. */
export async function typeInto(page: Page, name: string | RegExp, text: string) {
  const field = page.getByRole('textbox', { name }).first();
  // A fast key sequence can lose a character, so check the value and type again.
  for (let attempt = 1; ; attempt++) {
    await field.click({ force: true });
    await expect(field).toBeFocused();
    await page.keyboard.press('ControlOrMeta+a');
    await page.keyboard.type(text, { delay: 20 });
    if ((await field.inputValue()) === text) return;
    if (attempt === 3) throw new Error(`The field ${name} does not take the text`);
  }
}

/** Clicks a Flutter control at its position. */
export async function tap(locator: Locator) {
  await locator.first().click({ force: true });
}

export function button(page: Page, name: string | RegExp): Locator {
  return page.getByRole('button', { name, exact: typeof name === 'string' });
}

/** Opens the app at [path] and turns on the semantics. */
export async function open(page: Page, path: string) {
  await page.goto(`/#${path}`);
  await enableSemantics(page);
}

/** Logs in through the login page of the auth host. */
export async function logIn(page: Page, user: User) {
  await open(page, '/login');
  const quickAdd = page.getByRole('textbox', { name: 'Add a task' });
  const login = button(page, 'Log in');
  await expect(quickAdd.or(login)).toBeVisible({ timeout: 30_000 });
  if (await quickAdd.isVisible()) return;
  await tap(login);
  await page.waitForURL((url) => url.href.startsWith(authURL), { timeout: 30_000 });
  await logInOnAuthPage(page, user);
  await page.waitForURL((url) => url.href.startsWith(baseURL), { timeout: 30_000 });
  // The callback loads the app again, so the semantics tree is off.
  await enableSemantics(page);
  await expect(quickAdd).toBeVisible({ timeout: 30_000 });
}

/** Adds a task with the quick-add field of Today. */
export async function quickAdd(page: Page, text: string) {
  await typeInto(page, 'Add a task', text);
  const field = page.getByRole('textbox', { name: 'Add a task' });
  // Flutter web can drop an Enter that comes at once after the last key.
  for (let attempt = 1; attempt <= 3 && (await field.inputValue()) !== ''; attempt++) {
    await page.waitForTimeout(200);
    await field.press('Enter');
    await page.waitForTimeout(500);
  }
  await expect(field).toHaveValue('');
}

/** The sync label of the side bar. */
export function syncLabel(page: Page, text: string | RegExp): Locator {
  return page.getByText(text).first();
}

/** Waits for the "Synced" label. */
export async function waitSynced(page: Page) {
  await expect(syncLabel(page, /^Synced .* · 0 pending$/)).toBeVisible({ timeout: 20_000 });
}

/** The user id of an email. */
export function userId(email: string): string {
  return db(`SELECT id FROM users WHERE email = '${email}'`)[0][0];
}

const syncServices = ['api', 'powersync'];

/**
 * Stops the api and PowerSync. Playwright's offline mode does not reach the
 * SharedWorker of the PowerSync web SDK, so the tests stop the servers instead.
 */
export function serverDown() {
  execFileSync('docker', ['compose', '-p', composeProject, 'stop', ...syncServices], { stdio: 'ignore' });
}

const powersyncURL = process.env.E2E_POWERSYNC_URL ?? 'http://localhost:28081';

async function status(url: string, method = 'GET'): Promise<number> {
  try {
    return (await fetch(url, { method })).status;
  } catch {
    return 0;
  }
}

/** Starts the api and PowerSync again and waits until both answer. */
export async function serverUp() {
  execFileSync('docker', ['compose', '-p', composeProject, 'start', ...syncServices], { stdio: 'ignore' });
  // The containers can swap their IP addresses, and nginx keeps the old address of the api.
  execFileSync('docker', ['compose', '-p', composeProject, 'exec', '-T', 'web', 'nginx', '-s', 'reload'], { stdio: 'ignore' });
  // The api answers 401 to a call with no token. The web proxy answers 502 while the api is down.
  await expect.poll(() => status(`${baseURL}/api/lists/join`, 'POST'), { timeout: 60_000 }).toBe(401);
  await expect.poll(() => status(`${powersyncURL}/probes/liveness`), { timeout: 60_000 }).toBe(200);
}

/** Opens the task sheet of a row. A tap during a rebuild of the list after a sync is lost, so it tries again. */
export async function openTask(page: Page, title: string) {
  const sheet = button(page, 'Save task');
  for (let attempt = 1; attempt <= 3; attempt++) {
    await tap(button(page, new RegExp(`^Open ${title} `)));
    try {
      await expect(sheet).toBeVisible({ timeout: 5_000 });
      return;
    } catch (e) {
      if (attempt === 3) throw e;
    }
  }
}

/**
 * Closes the extra browser contexts of a test. Each open app holds a sync
 * stream, and Chromium has 6 connections per host, so open contexts stall
 * the sync of later tests.
 */
export async function closeContexts({ browser }: { browser: Browser }) {
  await Promise.all(browser.contexts().map((c) => c.close()));
}
