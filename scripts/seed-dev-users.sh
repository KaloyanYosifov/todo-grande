#!/usr/bin/env bash
# Creates the dev users you@example.com and partner@example.com (password
# "devpassword") on the local auth service, and the shared list "Us" with both
# users as members. It skips what exists. The users have no TOTP secret, so
# the stack must run with DISABLE_TOTP=true. The login runs the OIDC code flow
# in a headless browser, so the e2e packages must be installed (cd e2e && npm ci
# && npx playwright install chromium):
#   DISABLE_TOTP=true make stack-up && ./scripts/seed-dev-users.sh
set -euo pipefail

password="devpassword"
api_url="http://localhost:17080/api"
auth_url="http://localhost:17090"
root="$(cd "$(dirname "$0")/.." && pwd)"
compose=(docker compose -f "$root/deploy/compose/docker-compose.yml")

psql() {
  "${compose[@]}" exec -T postgres psql -U todo -d todo -tAc "$1"
}

json_field() {
  sed -n "s/.*\"$1\":\"\([^\"]*\)\".*/\1/p"
}

post() {
  local path="$1" body="$2" token="$3"
  curl -fsS -X POST "$api_url$path" \
    -H "Content-Type: application/json" -H "X-Client: native" \
    -H "Authorization: Bearer $token" -d "$body"
}

# create_user <email> creates the user on the auth service if it does not exist.
create_user() {
  local email="$1" out
  if out="$("${compose[@]}" exec -T auth-server /auth-server admin create-user \
    --email "$email" --password "$password" 2>&1)"; then
    echo "Created $email with password $password." >&2
  elif [[ "$out" != *"already exists"* ]]; then
    echo "Error: create-user $email: $out" >&2
    exit 1
  fi
}

# login <email> prints "<user id> <access token>". It logs in on the local
# auth host with the code flow, as e2e/scripts/token.mjs does.
login() {
  (cd "$root/e2e" && E2E_AUTH_URL="$auth_url" node --input-type=module - "$1" "$password") <<'JS'
import { createHash, randomBytes } from 'node:crypto';
import { chromium } from '@playwright/test';
import { authURL, logInOnAuthPage } from './auth.ts';

const [email, password] = process.argv.slice(-2);
const redirectURI = 'http://localhost:17088/auth/callback';
const clientID = 'todo-grande';
const verifier = randomBytes(48).toString('base64url');
const state = randomBytes(16).toString('base64url');
const authorize = new URL(`${authURL}/authorize`);
authorize.search = new URLSearchParams({
  response_type: 'code',
  client_id: clientID,
  redirect_uri: redirectURI,
  scope: 'openid email offline_access',
  state,
  code_challenge: createHash('sha256').update(verifier).digest('base64url'),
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
  // The web app must not start, or it uses the code first.
  await page.route(`${new URL(redirectURI).origin}/**`, (route) => route.abort());
  await page.goto(authorize.toString());
  await logInOnAuthPage(page, { email, name: email, password, secret: '' });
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
if (!response.ok || !body.access_token) {
  throw new Error(`/oauth/token: ${response.status} ${JSON.stringify(body)}`);
}
const claims = JSON.parse(Buffer.from(body.access_token.split('.')[1], 'base64url').toString());
console.log(`${claims.sub} ${body.access_token}`);
JS
}

create_user you@example.com
create_user partner@example.com
read -r you_id you_token <<<"$(login you@example.com)"
read -r partner_id partner_token <<<"$(login partner@example.com)"

# The api creates the users row on the first request, so the list upload and
# the join below also provision the two users.
list_id="$(psql "SELECT id FROM lists WHERE owner_id = '$you_id' AND name = 'Us' AND NOT is_inbox LIMIT 1")"
if [ -z "$list_id" ]; then
  list_id="$(uuidgen | tr '[:upper:]' '[:lower:]')"
  post /sync/upload "{\"schema_version\":1,\"ops\":[{\"op\":\"PUT\",\"table\":\"lists\",\"id\":\"$list_id\",\"data\":{\"owner_id\":\"$you_id\",\"name\":\"Us\",\"is_inbox\":false}}]}" \
    "$you_token" >/dev/null
  echo "Created the list Us." >&2
fi

if [ "$(psql "SELECT 1 FROM list_members WHERE list_id = '$list_id' AND user_id = '$partner_id'")" != "1" ]; then
  code="$(post "/lists/$list_id/invites" "{}" "$you_token" | json_field code)"
  post /lists/join "{\"code\":\"$code\"}" "$partner_token" >/dev/null
  echo "partner@example.com joined the list Us." >&2
fi

echo "Dev users are ready: you@example.com and partner@example.com, password $password."
