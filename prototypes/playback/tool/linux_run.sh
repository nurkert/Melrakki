#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Inside the container: builds the test app, measures, and watches every call
# that opens a file or a socket. linux_run.sh RUN..., such as formats rates
set -euo pipefail
export PUB_CACHE=/work/pub-cache
program=/work/host/build/linux/$(uname -m | sed 's/aarch64/arm64/;s/x86_64/x64/')/release/bundle/playback_host
[ -x "$program" ] || (cd /work/host && flutter pub get > /dev/null && flutter build linux --release > /work/build.log 2>&1) || { tail -40 /work/build.log; exit 1; }
export GST_REGISTRY=/work/registry.bin
gst-inspect-1.0 > /dev/null 2>&1 || true
for run in "$@"; do
  if [[ $run == play,* ]]; then
    name=$(echo "$run" | cut -d, -f2)
    touch /work/start
    PLAYBACK_RUN=$run xvfb-run -a strace -f -qq -s 200 -o /work/calls.txt \
      -e trace=openat,open,creat,mkstemp,memfd_create,unlink,unlinkat,rename,socket,bind,listen,connect,accept \
      "$program" 2>&1 | grep RESULT
    python3 /prototype/tool/linux_calls.py /work/calls.txt /media-files/"$name"
  else
    PLAYBACK_RUN=$run xvfb-run -a "$program" 2>&1 | grep -v -i -E 'atk|dbus|egl|mesa|libGL' || true
  fi
done
