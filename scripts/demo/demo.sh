#!/usr/bin/env bash
set -euo pipefail

# One-command Autoangel demo: database, Engine and Console, then data, then a check.
#
#   scripts/demo/demo.sh                 # synthetic, then NYC taxi (NAB); leaves the Console up
#   scripts/demo/demo.sh synthetic       # only the synthetic proof
#   scripts/demo/demo.sh nab             # only the real data
#   KEEP=0 scripts/demo/demo.sh          # stop and clean up when done
#
# Needs: podman (or CONTAINER_CLI=docker), elixir/mix, python3, and the Engine release:
#   (cd engine && MIX_ENV=prod mix release autoangel --overwrite)
# The Console runs from source (`mix phx.server`) on port 4011, login admin / demo-password.
# Exit code: 0 when every check passed, 1 otherwise.

root=$(cd "$(dirname "$0")/../.." && pwd)
here="$root/scripts/demo"
datasets=("$@")
[ ${#datasets[@]} -eq 0 ] && datasets=(synthetic nab)
keep=${KEEP:-1}

release="$root/engine/_build/prod/rel/autoangel/bin/autoangel"
[ -x "$release" ] || { echo "Build the Engine first: (cd engine && MIX_ENV=prod mix release autoangel --overwrite)" >&2; exit 2; }

free_port() { python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()'; }

state=$(mktemp -d "${TMPDIR:-/tmp}/aa-demo.XXXXXX")
pids=()
cleanup() {
  for pid in ${pids[@]+"${pids[@]}"}; do kill "$pid" 2>/dev/null || true; done
  "$root/scripts/test_db.sh" down >/dev/null 2>&1 || true
  rm -rf "$state"
}
if [ "$keep" = 0 ]; then trap cleanup EXIT; else trap 'cleanup; exit 130' INT TERM; fi

echo "== database"
eval "$("$root/scripts/test_db.sh" up)"

ingest_port=$(free_port); control_port=$(free_port); console_port=${AUTOANGEL_CONSOLE_PORT:-4011}
ingest_token=ingest-demo; control_token=control-demo

echo "== engine (ports $ingest_port, $control_port)"
AUTOANGEL_INGEST_TOKEN=$ingest_token AUTOANGEL_CONTROL_API_TOKEN=$control_token \
AUTOANGEL_STORAGE_BACKEND=timescaledb AUTOANGEL_STORAGE_CONNECTION="$AUTOANGEL_TEST_DB_URL" \
AUTOANGEL_HTTP_INGEST_PORT=$ingest_port AUTOANGEL_HTTP_CONTROL_PORT=$control_port \
AUTOANGEL_STATE_PATH="$state/state" AUTOANGEL_SEASONALITY_INTERVAL=15 AUTOANGEL_LEARNING_DURATION=864000 \
  "$release" start >"$state/engine.log" 2>&1 &
pids+=($!)
for _ in $(seq 1 60); do
  curl -fsS -H "Authorization: Bearer $control_token" "http://127.0.0.1:$control_port/readyz" >/dev/null 2>&1 && break
  sleep 1
done
curl -fsS -H "Authorization: Bearer $control_token" "http://127.0.0.1:$control_port/readyz" >/dev/null ||
  { echo "Engine did not become ready. Log: $state/engine.log" >&2; tail -20 "$state/engine.log" >&2; exit 2; }

echo "== console (http://127.0.0.1:$console_port)"
(cd "$root/console" &&
  AUTOANGEL_CONSOLE_USER=admin AUTOANGEL_CONSOLE_PASSWORD=demo-password \
  AUTOANGEL_CONSOLE_PORT=$console_port AUTOANGEL_CONSOLE_DATABASE_URL="$AUTOANGEL_TEST_DB_URL" \
  AUTOANGEL_CONSOLE_SECRET_KEY_BASE=$(python3 -c "import secrets; print(secrets.token_hex(48))") \
  AUTOANGEL_CONSOLE_ENGINE_URL="http://127.0.0.1:$control_port" AUTOANGEL_CONSOLE_ENGINE_TOKEN=$control_token \
    exec mix phx.server >"$state/console.log" 2>&1) &
pids+=($!)

export AUTOANGEL_DEMO_INGEST_URL="http://127.0.0.1:$ingest_port" AUTOANGEL_DEMO_INGEST_TOKEN=$ingest_token
export AUTOANGEL_DEMO_SETTLE=${AUTOANGEL_DEMO_SETTLE:-30}

status=0
for dataset in "${datasets[@]}"; do
  echo "== $dataset"
  python3 "$here/demo.py" run "$dataset" || status=1
done

echo
echo "Console: http://127.0.0.1:$console_port  (admin / demo-password)"
echo "Logs: $state/engine.log, $state/console.log"
if [ "$keep" != 0 ]; then
  echo "Running. Press Ctrl+C to stop and remove the database."
  wait
fi
exit $status
