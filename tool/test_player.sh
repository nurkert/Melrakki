#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Plays generated files with the real player of this system, without a sound,
# and checks that no file is written and no port opened:
#   sh tool/test_player.sh
# Needs a screen. On Linux without one, put xvfb-run before it.
set -eu
cd "$(dirname "$0")/../app"
case "$(uname -s)" in Darwin) device=macos ;; *) device=linux ;; esac
log="$(mktemp)"
trap 'rm -f "$log"' EXIT
status=0
# On GitHub, Flutter would choose a report without the words checked below.
flutter test --no-pub integration_test/player_test.dart -d "$device" --reporter expanded >"$log" 2>&1 || status=$?
cat "$log"
[ "$status" -eq 0 ] || exit "$status"
grep -q 'All tests passed' "$log" || { echo "nothing was tested" >&2; exit 1; }
# A title that stands in every file must not reach the output.
if grep -q 'MARKER-' "$log"; then
  echo "the output says what was played" >&2
  exit 1
fi
