#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Plays generated files with the real player of this system, without a sound,
# while every file that is opened for writing, every port and every connection
# is written down:
#   sh tool/test_player.sh
# Needs a screen. On Linux it needs strace, and without a screen xvfb-run:
#   dbus-run-session -- xvfb-run -a sh tool/test_player.sh
set -eu
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
app=
stop() {
  if [ -n "$app" ]; then
    kill "$app" 2>/dev/null || true
    wait "$app" 2>/dev/null || true
  fi
  app=
}
trap 'stop; rm -rf "$work"' EXIT
log="$work/log"
calls="$work/calls"

# Otherwise the debugger of Dart has a port of its own.
export FLUTTER_ENGINE_SWITCHES=1 FLUTTER_ENGINE_SWITCH_1=disable-vm-service=true

# The tests as a program of its own, which starts by itself.
if [ "$(uname -s)" = Darwin ]; then
  (cd app && flutter build macos --debug --target integration_test/player_test.dart)
  program=app/build/macos/Build/Products/Debug/app.app/Contents
  # Beside the app, because its sandbox does not let it read this folder.
  tracer="$PWD/$program/Frameworks/trace_writes.dylib"
  clang -dynamiclib -O tool/trace_writes.c -o "$tracer"
  DYLD_INSERT_LIBRARIES="$tracer" "$program/MacOS/app" >"$log" 2>&1 &
else
  (cd app && flutter build linux --debug --target integration_test/player_test.dart)
  # With -D the app is our child and gets the signal that ends it.
  strace -D -f --seccomp-bpf -qq -s 200 -e trace=open,openat,openat2,creat,bind,connect -o "$calls" \
    "$(echo app/build/linux/*/debug/bundle/app)" >"$log" 2>&1 &
fi
app=$!
seconds=0
until grep -q 'All tests passed!\|Some tests failed' "$log"; do
  seconds=$((seconds + 1))
  if [ "$seconds" -gt 300 ] || ! kill -0 "$app" 2>/dev/null; then break; fi
  sleep 1
done
[ -z "${tracer:-}" ] || rm -f "$tracer"
stop
grep -v '^TRACE \|^$' "$log" || true
grep -q 'All tests passed!' "$log" || exit 1
python3 tool/check_writes.py "$log" "$calls"
