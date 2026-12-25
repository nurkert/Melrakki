#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Runs a command with a pinned Element Web beside the throwaway homeserver and
# removes it afterwards:
#   sh tool/with_homeserver.sh sh tool/with_element.sh <command>
# Needs Docker, Node and Chrome; set CHROME to use another browser binary. The
# command finds the address in ELEMENT, and in ELEMENT_FILES a folder for the
# profiles of the browser. Nothing of the browser may outlive the command.
set -eu
# v1.12.36 of 24 November 2026. The newest release that is at least 14 days old.
IMAGE=vectorim/element-web@sha256:8812792403c7b9f94c0cd433bd2eb8dd9f1eb8a7908261aece71c1d5e2540561
PORT="${ELEMENT_PORT:-28119}"
: "${HOMESERVER:?run it through tool/with_homeserver.sh}"
name="element-$$"
folder="$(mktemp -d)"

stop() {
  docker rm -f "$name" >/dev/null 2>&1 || true
  # The folder is new, so whoever names it is a browser of this run. It goes on
  # its own, only not at the same moment.
  tries=0
  while pgrep -f "$folder" >/dev/null && [ "$tries" -lt 10 ]; do
    tries=$((tries + 1))
    sleep 0.5
  done
  if pgrep -f "$folder" >/dev/null; then
    echo "a browser outlived the command and is ended now" >&2
    pkill -f "$folder" || true
    sleep 1
    pkill -9 -f "$folder" || true
    status=1
  fi
  rm -rf "$folder"
}
trap 'status=$?; stop; exit "$status"' EXIT
trap 'exit 130' INT TERM

# Nothing here names a server outside this computer.
cat >"$folder/config.json" <<JSON
{
  "default_server_config": {"m.homeserver": {"base_url": "$HOMESERVER", "server_name": "localhost"}},
  "disable_guests": true,
  "disable_3pid_login": true,
  "force_verification": true,
  "integrations_ui_url": null,
  "integrations_rest_url": null,
  "integrations_widgets_urls": null,
  "show_labs_settings": true,
  "default_theme": "light"
}
JSON
docker create --name "$name" -p "127.0.0.1:$PORT:80" "$IMAGE" >/dev/null
docker cp -q "$folder/config.json" "$name:/app/config.json"
docker start "$name" >/dev/null

tries=0
until curl -fs "http://127.0.0.1:$PORT/config.json" 2>/dev/null | grep -qF "$HOMESERVER"; do
  tries=$((tries + 1))
  if [ "$tries" -gt 120 ]; then
    echo "Element Web did not start" >&2
    docker logs --tail 20 "$name" >&2
    exit 1
  fi
  sleep 0.5
done
status=0
ELEMENT="http://127.0.0.1:$PORT" ELEMENT_FILES="$folder" "$@" || status=$?
exit "$status"
