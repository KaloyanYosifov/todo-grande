#!/usr/bin/env bash
# Runs integration_test/spike_test.dart on one device and answers its SPIKE_* lines with psql.
# Usage: tool/run_integration.sh <device id>   (the spike Compose stack must be up)
set -euo pipefail
device="$1"
cd "$(dirname "$0")/.."
compose="$(pwd)/../compose.yml"
run="$(date +%s)"
user="it-${device//[^a-zA-Z0-9]/}-$run"

psql() { docker compose -f "$compose" exec -T postgres psql -U spike -d spike -tAc "$1"; }

result=1
while IFS= read -r line; do
  echo "$line"
  case "$line" in
    *SPIKE_READY*)
      psql "insert into items (id, user_id, title) values (gen_random_uuid(), '$user', 'psql-$run')" >/dev/null
      echo "HOST: inserted psql-$run at $(date +%T)";;
    *SPIKE_ADDED*)
      id="${line##*SPIKE_ADDED }"
      row=""
      for _ in $(seq 1 50); do
        row="$(psql "select user_id || '|' || title from items where id = '$id'")"
        [ -n "$row" ] && break
        sleep 0.2
      done
      echo "HOST: postgres row for $id: ${row:-<none>}"
      if [ -n "$row" ]; then
        psql "insert into items (id, user_id, title) values (gen_random_uuid(), '$user', 'confirmed-$id')" >/dev/null
      fi;;
    *"All tests passed"*) result=0;;
  esac
done < <(flutter test integration_test -d "$device" \
  --dart-define=SPIKE_USER="$user" --dart-define=SPIKE_RUN="$run" 2>&1)
exit $result
