// Invites a new user on the e2e stack, finishes the invite, and prints the
// Maestro arguments: -e EMAIL=... -e PASSWORD=... -e SECRET=...
// Run from the e2e folder: node maestro/new-user.mjs <name>
import { execFileSync } from 'node:child_process';
import * as OTPAuth from 'otpauth';

const base = process.env.E2E_BASE_URL ?? 'http://localhost:28088';
const name = process.argv[2] ?? 'Maestro';
const email = `${name.toLowerCase()}-${Date.now()}@example.com`;
const password = 'maestro-e2e-password-1';

const url = execFileSync(
  'docker',
  ['compose', '-p', 'todo-grande-e2e', 'exec', '-T', 'api', '/tgapi', 'admin', 'invite', email, name],
  { encoding: 'utf8' },
).trim();
const token = decodeURIComponent(url.split('token=')[1]);

async function post(path, body) {
  const r = await fetch(base + path, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', 'X-Client': 'native' },
    body: JSON.stringify(body),
  });
  if (!r.ok) throw new Error(`${path}: ${r.status} ${await r.text()}`);
  return r.json();
}

const setup = await post('/api/auth/invite/accept', { token, password });
const secret = setup.totp_secret ?? setup.secret;
const totp = new OTPAuth.TOTP({ secret: OTPAuth.Secret.fromBase32(secret), algorithm: 'SHA1', digits: 6, period: 30 });
await post('/api/auth/invite/confirm', { token, code: totp.generate() });
console.log(`-e EMAIL=${email} -e PASSWORD=${password} -e SECRET=${secret}`);
