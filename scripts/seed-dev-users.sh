#!/usr/bin/env bash
# Creates the dev users you@example.com and partner@example.com (password
# "devpassword") in the local stack, and the shared list "Us" with both users
# as members. It skips what exists. The stack must run with DISABLE_TOTP=true,
# because the invite confirm step sends no real TOTP code:
#   DISABLE_TOTP=true make stack-up && ./scripts/seed-dev-users.sh
set -euo pipefail

password="devpassword"
api_url="http://localhost:17080/api"
compose=(docker compose -f "$(cd "$(dirname "$0")/.." && pwd)/deploy/compose/docker-compose.yml")

psql() {
  "${compose[@]}" exec -T postgres psql -U todo -d todo -tAc "$1"
}

json_field() {
  sed -n "s/.*\"$1\":\"\([^\"]*\)\".*/\1/p"
}

post() {
  local path="$1" body="$2" token="${3:-}"
  # macOS bash 3.2 treats an empty array as unset under set -u, hence the + form below.
  local auth=()
  if [ -n "$token" ]; then
    auth=(-H "Authorization: Bearer $token")
  fi
  curl -fsS -X POST "$api_url$path" \
    -H "Content-Type: application/json" -H "X-Client: native" ${auth[@]+"${auth[@]}"} -d "$body"
}

# user <email> <display name> prints the access token of the user. It creates
# the user first if the user does not exist.
user() {
  local email="$1" name="$2"
  if [ "$(psql "SELECT 1 FROM users WHERE email = '$email' AND totp_enabled")" != "1" ]; then
    local invite_url token
    invite_url="$("${compose[@]}" exec -T api /tgapi admin invite "$email" "$name")"
    token="${invite_url##*token=}"
    post /auth/invite/accept "{\"token\":\"$token\",\"password\":\"$password\"}" >/dev/null
    if ! post /auth/invite/confirm "{\"token\":\"$token\",\"code\":\"000000\",\"device_name\":\"dev seed\"}" >/dev/null; then
      echo "Error: the invite confirm failed. Start the stack with DISABLE_TOTP=true make stack-up." >&2
      exit 1
    fi
    echo "Created $email with password $password." >&2
  fi
  post /auth/login "{\"email\":\"$email\",\"password\":\"$password\",\"device_name\":\"dev seed\"}" |
    json_field access_token
}

you_token="$(user you@example.com You)"
partner_token="$(user partner@example.com Partner)"
you_id="$(psql "SELECT id FROM users WHERE email = 'you@example.com'")"
partner_id="$(psql "SELECT id FROM users WHERE email = 'partner@example.com'")"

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
