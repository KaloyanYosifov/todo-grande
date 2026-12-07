import { execFileSync } from 'node:child_process';
import { Browser, expect, Locator, Page } from '@playwright/test';
import * as OTPAuth from 'otpauth';

export const baseURL = process.env.E2E_BASE_URL ?? 'http://localhost:28088';
export const fakeGoogleURL = process.env.E2E_FAKE_GOOGLE_URL ?? 'http://localhost:28099';
const composeProject = 'todo-grande-e2e';
const userPassword = 'e2e password 1234';

export type User = { email: string; name: string; password: string; secret: string };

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

const lastStep = new Map<string, number>();

/**
 * The TOTP code of [secret]. The server takes each 30 s step only once, so a second
 * login of the same user waits for the next step.
 */
export async function totp(secret: string): Promise<string> {
  const t = new OTPAuth.TOTP({ secret: OTPAuth.Secret.fromBase32(secret), algorithm: 'SHA1', digits: 6, period: 30 });
  let step = Math.floor(Date.now() / 30_000);
  if (lastStep.get(secret) === step) {
    await new Promise((r) => setTimeout(r, 30_000 - (Date.now() % 30_000) + 500));
    step = Math.floor(Date.now() / 30_000);
  }
  lastStep.set(secret, step);
  return t.generate();
}

async function post(path: string, body: unknown): Promise<Record<string, unknown>> {
  // The api allows 10 auth calls per minute and IP, and all e2e calls come
  // from one IP. A slot frees every 6 s.
  let response = await fetch(`${baseURL}${path}`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', 'X-Client': 'native' },
    body: JSON.stringify(body),
  });
  for (let attempt = 1; response.status === 429 && attempt <= 10; attempt++) {
    await new Promise((r) => setTimeout(r, 7_000));
    response = await fetch(`${baseURL}${path}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'X-Client': 'native' },
      body: JSON.stringify(body),
    });
  }
  if (!response.ok) throw new Error(`${path}: ${response.status} ${await response.text()}`);
  return (await response.json()) as Record<string, unknown>;
}

/** Invites a new user with the admin command and finishes the invite through the api. */
export async function newUser(name: string): Promise<User> {
  const email = `${name.toLowerCase()}-${Date.now()}@example.com`;
  const url = execFileSync(
    'docker',
    ['compose', '-p', composeProject, 'exec', '-T', 'api', '/tgapi', 'admin', 'invite', email, name],
    { encoding: 'utf8' },
  ).trim();
  const token = decodeURIComponent(url.split('token=')[1]);
  const setup = await post('/api/auth/invite/accept', { token, password: userPassword });
  const secret = setup.secret as string;
  await post('/api/auth/invite/confirm', { token, code: await totp(secret) });
  return { email, name, password: userPassword, secret };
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

/** Taps [locator], and taps again while the login screen shows the IP rate limit. */
async function tapPastRateLimit(page: Page, locator: Locator) {
  const limited = page.getByText('Too many tries. Wait a minute.');
  await tap(locator);
  for (let attempt = 1; attempt <= 10; attempt++) {
    await page.waitForTimeout(1_000);
    if (!(await limited.isVisible())) return;
    await page.waitForTimeout(7_000);
    await tap(locator);
  }
}

/** Logs in through the login screen with the TOTP step. */
export async function logIn(page: Page, user: User) {
  await open(page, '/login');
  const quickAdd = page.getByRole('textbox', { name: 'Add a task' });
  const login = button(page, 'Log in');
  await expect(quickAdd.or(login)).toBeVisible({ timeout: 30_000 });
  if (await quickAdd.isVisible()) return;
  await typeInto(page, 'Email', user.email);
  await typeInto(page, 'Password', user.password);
  await tapPastRateLimit(page, login);
  await expect(page.getByRole('textbox', { name: 'Code' })).toBeVisible({ timeout: 15_000 });
  await typeInto(page, 'Code', await totp(user.secret));
  await tapPastRateLimit(page, button(page, 'Verify'));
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
