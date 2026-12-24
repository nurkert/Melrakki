#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Runs a command with a throwaway Matrix server beside it on which people sign in
# in the browser: the Matrix Authentication Service in front of a Synapse.
#   sh tool/with_homeserver.sh sh tool/with_sign_in_server.sh sh tool/check_app.sh
# The command finds the address in SIGN_IN_SERVER, that of the service in
# SIGN_IN_SERVICE, and the name of its container in SIGN_IN_CONTAINER. The
# invented accounts are in ACCOUNTS below. Needs Docker.
set -eu
# v1.167.1, as in with_homeserver.sh
SYNAPSE=ghcr.io/element-hq/synapse@sha256:7349ce7195d8154b9aa1ba683cbae695d94b8eae172819bd3b372b94f2eb0550
# 1.31.0
SERVICE=ghcr.io/element-hq/matrix-authentication-service@sha256:6010a05083a0a05458acbd534a55d040e73a3ea181a2c2f0b1c1abc7a2c37469
# 17.11-alpine3.24, as in server/compose.yaml
POSTGRES=postgres@sha256:e5d2edd28b1f8d40a0a6c0c9cdc545b19b56a0d5d88f94bc11a97d970d4700d0
ACCOUNTS="anna berta carla dora emma frida greta hanna"
PASSWORD=invented-password-of-a-test
PORT="${SIGN_IN_PORT:-28128}"
SERVICE_PORT="${SIGN_IN_SERVICE_PORT:-28129}"
name="sign-in-$$"
folder="$(mktemp -d)"

stop() {
  docker rm -f -v "$name-synapse" "$name-service" "$name-postgres" >/dev/null 2>&1 || true
  docker network rm "$name" >/dev/null 2>&1 || true
  rm -rf "$folder"
}
trap stop EXIT
trap 'exit 130' INT TERM

fail() {
  echo "$1" >&2
  for part in postgres service synapse; do docker logs --tail 20 "$name-$part" >&2 || true; done
  exit 1
}

# Its keys are made for this run. Tokens live as short as it allows, so that
# tests see them renewed.
docker run --rm "$SERVICE" config generate 2>/dev/null |
  awk '/^[a-z]/ {on = /^secrets:/} on' >"$folder/config.yaml"
cat >>"$folder/config.yaml" <<YAML
http:
  public_base: http://127.0.0.1:$SERVICE_PORT/
  listeners:
    - name: web
      resources: [{name: discovery}, {name: human}, {name: oauth}, {name: compat}, {name: graphql}, {name: assets}]
      binds: [{address: "0.0.0.0:8080"}]
database: {uri: "postgresql://postgres:only-in-this-network@$name-postgres/postgres"}
matrix: {kind: synapse, homeserver: localhost, secret: only-in-this-network, endpoint: "http://$name-synapse:8008"}
email: {from: "nobody@example.test", reply_to: "nobody@example.test", transport: blackhole}
passwords: {enabled: true, schemes: [{version: 1, algorithm: argon2id}], minimum_complexity: 0}
rate_limiting:
  login: {per_ip: {burst: 1000, per_second: 1000}, per_account: {burst: 1000, per_second: 1000}}
experimental: {access_token_ttl: 60}
YAML
limit='{per_second: 1000, burst_count: 1000}'
cat >"$folder/homeserver.yaml" <<YAML
server_name: localhost
report_stats: false
signing_key_path: /tmp/signing.key
media_store_path: /tmp/media
pid_file: /tmp/homeserver.pid
trusted_key_servers: []
database: {name: sqlite3, args: {database: /tmp/homeserver.db}}
listeners:
  - {port: 8008, type: http, bind_addresses: ["0.0.0.0"], resources: [{names: [client]}]}
matrix_authentication_service: {enabled: true, endpoint: "http://$name-service:8080", secret: only-in-this-network}
rc_message: $limit
YAML
chmod -R a+rX "$folder"

docker network create "$name" >/dev/null
docker run -d --name "$name-postgres" --network "$name" --tmpfs /var/lib/postgresql/data \
  -e POSTGRES_PASSWORD=only-in-this-network "$POSTGRES" >/dev/null
tries=0
# Over the network: while it is set up it answers only inside its container.
until docker exec "$name-postgres" pg_isready -q -h "$name-postgres"; do
  tries=$((tries + 1))
  [ "$tries" -le 120 ] || fail "the database did not start"
  sleep 0.5
done

docker create --name "$name-service" --network "$name" -p "127.0.0.1:$SERVICE_PORT:8080" \
  -e MAS_CONFIG=/config.yaml "$SERVICE" server >/dev/null
docker cp -q "$folder/config.yaml" "$name-service:/config.yaml"
docker create --name "$name-synapse" --network "$name" -p "127.0.0.1:$PORT:8008" --entrypoint sh "$SYNAPSE" -c \
  'python -m synapse.app.homeserver --generate-keys -c /homeserver.yaml
   exec python -m synapse.app.homeserver -c /homeserver.yaml' >/dev/null
docker cp -q "$folder/homeserver.yaml" "$name-synapse:/homeserver.yaml"
docker start "$name-service" "$name-synapse" >/dev/null

tries=0
until curl -fs "http://127.0.0.1:$PORT/_matrix/client/v1/auth_metadata" >/dev/null 2>&1; do
  tries=$((tries + 1))
  [ "$tries" -le 120 ] || fail "the server did not start"
  sleep 0.5
done
for account in $ACCOUNTS; do
  docker exec -e MAS_CONFIG=/config.yaml "$name-service" mas-cli manage register-user --yes \
    --ignore-password-complexity --password "$PASSWORD" "$account" >"$folder/log" 2>&1 ||
    { cat "$folder/log" >&2; fail "the account $account could not be created"; }
done
status=0
SIGN_IN_SERVER="http://127.0.0.1:$PORT" SIGN_IN_SERVICE="http://127.0.0.1:$SERVICE_PORT" \
  SIGN_IN_CONTAINER="$name-service" "$@" || status=$?
exit "$status"
