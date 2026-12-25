#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Builds the clickable draft in a temporary folder and runs all click tests.
# Set CHROME to use another browser binary.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
(cd "$root/docs/design" && python3 build.py "$out")
cp "$root"/docs/design/tests/*.mjs "$out"
cd "$out"
failed=0
# Two at a time: fast enough without starving the timing in the tests.
for pair in "tour keys" "lanes foot" "appearance reactions-mouse" "reactions-touch services-keys" "services services-more" "services-states pictures" "voice bars"; do
  for suite in $pair; do
    (ST=$suite T="${T:-55000}" node cdp.mjs >"$suite.log" 2>&1 && echo ok >"$suite.ok" || true) &
  done
  wait
  for suite in $pair; do
    if [ -f "$suite.ok" ]; then echo "$suite: ok"; else echo "$suite: FAILED"; cat "$suite.log"; failed=1; fi
  done
done
exit $failed
