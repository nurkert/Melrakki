#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Runs a command with a throwaway Synapse beside it and removes it afterwards:
#   sh tool/with_homeserver.sh sh tool/check_app.sh
# The command finds its address in HOMESERVER. Synapse comes from Docker or,
# with SYNAPSE_PYTHON, from the environment made by prototypes/server/native/install.sh.
# With LIMITS=real it slows its users down as it does by default; that is only for
# tool/check_limits.sh, because everything else would wait.
set -eu
case "${LIMITS:-}" in '' | real) ;; *) echo "LIMITS is \"real\" or not set" >&2; exit 64 ;; esac
# v1.167.1
IMAGE=ghcr.io/element-hq/synapse@sha256:7349ce7195d8154b9aa1ba683cbae695d94b8eae172819bd3b372b94f2eb0550
PORT="${HOMESERVER_PORT:-28118}"
name="homeserver-$$"
folder="$(mktemp -d)"
server=

# Local only: open registration, and signing in is free, because tests do it often.
config() {
  limit='{per_second: 1000, burst_count: 1000}'
  messages=$limit delayed=$limit
  if [ "${LIMITS:-}" = real ]; then
    # The standard values of the version above.
    messages='{per_second: 0.2, burst_count: 10}' delayed='{per_second: 1, burst_count: 5}'
  fi
  cat <<YAML
server_name: localhost
report_stats: false
signing_key_path: $1/signing.key
media_store_path: $1/media
pid_file: $1/homeserver.pid
trusted_key_servers: []
database: {name: sqlite3, args: {database: $1/homeserver.db}}
listeners:
  - {port: $2, type: http, bind_addresses: ["$3"], resources: [{names: [client]}]}
enable_registration: true
enable_registration_without_verification: true
rc_login: {address: $limit, account: $limit}
rc_registration: $limit
rc_message: $messages
rc_delayed_event_mgmt: $delayed
# Without it there are no scheduled messages.
max_event_delay_duration: 90d
YAML
}
# shellcheck disable=SC2016
start='printf "%s\n" "$CONFIG" > "$DIR/homeserver.yaml"
  "$PYTHON" -m synapse.app.homeserver --generate-keys -c "$DIR/homeserver.yaml"
  exec "$PYTHON" -m synapse.app.homeserver -c "$DIR/homeserver.yaml"'

stop() {
  if [ -z "${SYNAPSE_PYTHON:-}" ]; then
    docker rm -f "$name" >/dev/null 2>&1 || true
  elif [ -n "$server" ]; then
    kill "$server" 2>/dev/null || true
    wait "$server" 2>/dev/null || true
  fi
  rm -rf "$folder"
}
trap stop EXIT
trap 'exit 130' INT TERM

if [ -n "${SYNAPSE_PYTHON:-}" ]; then
  (cd "$folder" && DIR="$folder" PYTHON="$SYNAPSE_PYTHON" \
    CONFIG="$(config "$folder" "$PORT" 127.0.0.1)" exec sh -c "$start") >"$folder/log" 2>&1 &
  server=$!
else
  docker run -d --name "$name" -p "127.0.0.1:$PORT:8008" -e DIR=/tmp -e PYTHON=python \
    -e CONFIG="$(config /tmp 8008 0.0.0.0)" --entrypoint sh "$IMAGE" -c "$start" >/dev/null
fi

tries=0
until curl -fs "http://127.0.0.1:$PORT/_matrix/client/versions" >/dev/null 2>&1; do
  tries=$((tries + 1))
  if [ "$tries" -gt 120 ]; then
    echo "the homeserver did not start" >&2
    if [ -n "$server" ]; then tail -20 "$folder/log" >&2; else docker logs --tail 20 "$name" >&2; fi
    exit 1
  fi
  sleep 0.5
done
status=0
HOMESERVER="http://127.0.0.1:$PORT" "$@" || status=$?
exit "$status"
