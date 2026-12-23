#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Starts or removes the throwaway Synapse of this prototype. Usage: server.sh up|down
set -eu
NAME=trust-synapse
VOLUME=trust-synapse-data
PORT="${TRUST_PORT:-28008}"
# v1.167.0, 2026-12-08
IMAGE=ghcr.io/element-hq/synapse@sha256:f71842bcef5d2b5e233944500f60ac1e11220425dccb125f8e1212ec25e3138a

down() {
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  docker volume rm "$VOLUME" >/dev/null 2>&1 || true
}

case "${1:-}" in
  up)
    down
    docker run --rm -v "$VOLUME:/data" -e SYNAPSE_SERVER_NAME=trust.test \
      -e SYNAPSE_REPORT_STATS=no "$IMAGE" generate >/dev/null 2>&1
    # Local test server only: open registration and no rate limits.
    # The generated file ends in a comment without a line break, hence "echo".
    docker run --rm -i -v "$VOLUME:/data" --entrypoint sh "$IMAGE" -c \
      '{ echo; cat; } >> /data/homeserver.yaml' <<'YAML'
enable_registration: true
enable_registration_without_verification: true
rc_login:
  address: {per_second: 1000, burst_count: 1000}
  account: {per_second: 1000, burst_count: 1000}
rc_message: {per_second: 1000, burst_count: 1000}
rc_registration: {per_second: 1000, burst_count: 1000}
YAML
    docker run -d --name "$NAME" -p "127.0.0.1:$PORT:8008" -v "$VOLUME:/data" "$IMAGE" >/dev/null
    for _ in $(seq 60); do
      curl -fs "http://127.0.0.1:$PORT/health" >/dev/null && exit 0
      sleep 1
    done
    docker logs --tail 50 "$NAME"
    exit 1
    ;;
  down) down ;;
  *) echo "usage: $0 up|down" >&2; exit 2 ;;
esac
