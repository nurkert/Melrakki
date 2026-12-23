#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Local throwaway Synapse for the prototype: synapse.sh start | stop
# All accounts and secrets are invented; the port is bound to localhost only.
set -eu
cd "$(dirname "$0")/.."
name=vault-synapse
image=ghcr.io/element-hq/synapse:v1.167.0
port=18801

stop() { docker rm -f -v "$name" >/dev/null 2>&1 || true; }

case "${1:-}" in
stop) stop ;;
start)
  stop
  docker create --name "$name" -p "127.0.0.1:$port:8008" --tmpfs /data:mode=1777 \
    --entrypoint sh "$image" -c '
      python -m synapse.app.homeserver --config-path /vault/homeserver.yaml --generate-keys &&
      exec python -m synapse.app.homeserver --config-path /vault/homeserver.yaml' >/dev/null
  docker cp tool/synapse "$name:/vault" >/dev/null
  docker start "$name" >/dev/null
  i=0
  until curl -fs "http://127.0.0.1:$port/health" >/dev/null; do
    i=$((i + 1))
    [ "$i" -lt 60 ] || { docker logs --tail 30 "$name" >&2; exit 1; }
    sleep 1
  done
  docker image inspect --format '{{index .RepoDigests 0}}' "$image"
  ;;
*) echo "usage: synapse.sh start|stop" >&2; exit 2 ;;
esac
