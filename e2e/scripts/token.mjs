// Makes a user on the auth service of the e2e stack, logs in with the code
// flow in a headless browser, and prints the arguments for the native tests:
//   Flutter: --dart-define=E2E_REFRESH_TOKEN=... --dart-define=E2E_EMAIL=...
//     --dart-define=E2E_USER_ID=...
//   Maestro (--maestro): -e EMAIL=... -e PASSWORD=... -e SECRET=...
// Run from the e2e folder: node scripts/token.mjs <name> [--maestro]
import { createHash, randomBytes } from 'node:crypto';
import { chromium } from '@playwright/test';
import { authURL, logInOnAuthPage, newUser } from '../auth.ts';

const name = process.argv[2] ?? 'You';
const maestro = process.argv.includes('--maestro');
const redirectURI = 'http://localhost:28088/auth/callback';
const clientID = 'todo-grande';

const user = await newUser(name);

if (maestro) {
  console.log(`-e EMAIL=${user.email} -e PASSWORD=${user.password} -e SECRET=${user.secret}`);
  process.exit(0);
}

const verifier = randomBytes(48).toString('base64url');
const challenge = createHash('sha256').update(verifier).digest('base64url');
const state = randomBytes(16).toString('base64url');
const authorize = new URL(`${authURL}/authorize`);
authorize.search = new URLSearchParams({
  response_type: 'code',
  client_id: clientID,
  redirect_uri: redirectURI,
  scope: 'openid email offline_access',
  state,
  code_challenge: challenge,
  code_challenge_method: 'S256',
}).toString();

const browser = await chromium.launch();
let code;
try {
  const page = await browser.newPage();
  const callback = new Promise((resolve) => {
    page.on('request', (request) => {
      if (request.url().startsWith(redirectURI)) resolve(new URL(request.url()));
    });
  });
  // The app must not start, or it uses the code first. A route does not see
  // the redirect to the callback, so it blocks every request to the app origin.
  await page.route(`${new URL(redirectURI).origin}/**`, (route) => route.abort());
  await page.goto(authorize.toString());
  await logInOnAuthPage(page, user);
  const url = await Promise.race([
    callback,
    new Promise((_, reject) => setTimeout(() => reject(new Error('no callback after the login')), 30_000)),
  ]);
  if (url.searchParams.get('state') !== state) throw new Error(`state mismatch: ${url}`);
  code = url.searchParams.get('code');
  if (!code) throw new Error(`no code: ${url}`);
} finally {
  await browser.close();
}

const response = await fetch(`${authURL}/oauth/token`, {
  method: 'POST',
  headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
  body: new URLSearchParams({
    grant_type: 'authorization_code',
    code,
    code_verifier: verifier,
    redirect_uri: redirectURI,
    client_id: clientID,
  }),
});
const body = await response.json();
if (!response.ok || !body.refresh_token) {
  throw new Error(`/oauth/token: ${response.status} ${JSON.stringify(body)}`);
}
const { sub } = JSON.parse(Buffer.from(body.access_token.split('.')[1], 'base64url').toString());
console.log(`--dart-define=E2E_USER_ID=${sub} --dart-define=E2E_REFRESH_TOKEN=${body.refresh_token} --dart-define=E2E_EMAIL=${user.email}`);
