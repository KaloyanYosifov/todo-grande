import { execFileSync } from 'node:child_process';
import type { Page } from '@playwright/test';
import * as OTPAuth from 'otpauth';

export const authURL = process.env.E2E_AUTH_URL ?? 'http://localhost:27090';
const composeProject = 'todo-grande-e2e';
const userPassword = 'e2e-auth-password-1';
const rateLimitText = 'Too many requests. Wait a minute and try again.';

export type User = { email: string; name: string; password: string; secret: string };

/** Makes an active user with a TOTP secret on the auth service of the e2e stack. */
export async function newUser(name: string): Promise<User> {
  const email = `${name.toLowerCase()}-${Date.now()}@example.com`;
  const secret = new OTPAuth.Secret().base32;
  try {
    execFileSync(
      'docker',
      [
        'compose', '-p', composeProject, 'exec', '-T', 'auth-server', '/auth-server', 'admin', 'create-user',
        '--email', email, '--password', userPassword, '--totp-secret', secret,
      ],
      { encoding: 'utf8', stdio: 'pipe' },
    );
  } catch (e) {
    const err = e as { stdout?: string; stderr?: string; message: string };
    throw new Error(`create-user ${email}: ${err.stderr || err.stdout || err.message}`);
  }
  return { email, name, password: userPassword, secret };
}

const lastStep = new Map<string, number>();

/**
 * The TOTP code of [secret]. The auth service takes each 30 s step only once,
 * so a second login of the same user waits for the next step.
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

/**
 * Runs [submit], and runs it again while the auth host shows its IP rate
 * limit. The limit page has no form, so it goes back to the form first.
 */
async function submitPastRateLimit(page: Page, submit: () => Promise<void>) {
  const limited = page.getByText(rateLimitText);
  await submit();
  for (let attempt = 1; attempt <= 10; attempt++) {
    await page.waitForLoadState();
    if (!(await limited.isVisible())) return;
    await page.waitForTimeout(7_000);
    await page.goBack();
    await submit();
  }
}

/** Logs in on the HTML login and TOTP pages of the auth host. */
export async function logInOnAuthPage(page: Page, user: User) {
  const email = page.getByLabel('Email');
  const code = page.getByLabel('Code');
  await page.waitForLoadState();
  if (page.url().startsWith(authURL) && (await email.isVisible())) {
    await submitPastRateLimit(page, async () => {
      await email.fill(user.email);
      await page.getByLabel('Password').fill(user.password);
      await page.getByRole('button', { name: 'Log in' }).click();
    });
  }
  await page.waitForLoadState();
  if (page.url().startsWith(authURL) && (await code.isVisible())) {
    await submitPastRateLimit(page, async () => {
      await code.fill(await totp(user.secret));
      await page.getByRole('button', { name: 'Continue' }).click();
    });
  }
}
