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
# Lets a hung app say where each of its threads stands. Only names, never what
# was read. Threads that all wait mean that the test waits for something.
stacks() {
  echo "The threads of the hung app:"
  if [ "$(uname -s)" = Darwin ]; then
    sample "$app" 1 -mayDie 2>/dev/null | sed '/^Binary Images/,$d' || true
    return
  fi
  kill -USR2 "$app" || true
  waited=0
  until grep -q '^End of the threads' "$log" || [ "$waited" -ge 60 ]; do
    waited=$((waited + 1))
    sleep 1
  done
  # The own code has no names for others, but it is built with line numbers.
  sed -n '/^Thread /,/^End of the threads/p' "$log" | while read -r line; do
    case "$line" in
      */bundle/*'(+0x'*)
        place="${line#*(+}"
        echo "  $line $(addr2line -Cfpe "${line%%(*}" "${place%%)*}" 2>/dev/null || true)"
        ;;
      Thread*) echo "$line" ;;
      *) echo "  $line" ;;
    esac
  done
}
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
  # A computer of many processors, whatever this one has, and what stacks() asks.
  clang -shared -fPIC -O tool/many_processors.c tool/thread_stacks.c -o "$work/preload.so" -ldl
  # With -D the app is our child and gets the signal that ends it. -Y names the
  # threads, and GStreamer names those after its parts.
  strace -D -f -Y --seccomp-bpf -qq -s 200 -E LD_PRELOAD="$work/preload.so" -e trace=open,openat,openat2,creat,bind,connect -o "$calls" \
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
# An app that is gone says itself how it ended.
status=
if ! kill -0 "$app" 2>/dev/null; then
  status=0
  wait "$app" 2>/dev/null || status=$?
  app=
elif ! grep -q 'All tests passed!\|Some tests failed' "$log"; then
  stacks >"$work/stacks" 2>&1
fi
stop
# On the Mac "flutter: " stands before every line.
sed '/^Thread /,/^End of the threads/d' "$log" | grep -Ev '^TRACE |^(flutter: )?CASE |^$' || true
if ! grep -q 'All tests passed!\|Some tests failed' "$log"; then
  if [ -z "$status" ]; then
    echo "The app gave no result within $seconds seconds."
    cat "$work/stacks"
  elif [ "$status" -gt 128 ]; then
    echo "The app is gone: signal $((status - 128)), SIG$(kill -l "$((status - 128))")."
  else
    echo "The app is gone: it ended itself with status $status."
  fi
  echo "Last case: $(grep -E '^(flutter: )?CASE ' "$log" | tail -n 1 || true)"
  # Which thread it was, and which library was opened last. Never what was read.
  if [ -e "$calls" ]; then
    grep -E -- '--- SIG(SEGV|BUS|ILL|FPE|ABRT|TRAP|SYS) ' "$calls" | head -n 3 || true
    grep -E '\.so[.0-9]*"' "$calls" | grep -v '= -1 ' | tail -n 3 || true
  fi
fi
grep -q 'All tests passed!' "$log" || exit 1
python3 tool/check_writes.py "$log" "$calls"
