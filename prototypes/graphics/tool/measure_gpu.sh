#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Time on the graphics card per frame and glass level, which Flutter's own frame
# timings do not contain: tool/measure_gpu.sh
# Records with Xcode's "Metal System Trace". Needs no administrator rights.
# The window must stay visible: a covered one does not draw, its trace holds no
# work, and the script fails. The numbers land in build/results/glass-gpu.txt.
set -eu
cd "$(dirname "$0")/.."
flutter build macos --profile -t lib/main.dart >/dev/null
app=build/macos/Build/Products/Profile/graphics_prototype.app/Contents/MacOS/graphics_prototype
out=build/gpu
caffeinate -d -w $$ &
rm -rf "$out" && mkdir -p "$out"
for round in 1 2 3; do
  for level in ${LEVELS:-none solid frosted refraction}; do
    GLASS=$level "$app" >"$out/$level.log" 2>&1 &
    pid=$!
    sleep 3
    trace="$out/$level-$round.trace"
    xcrun xctrace record --quiet --template 'Metal System Trace' --attach "$pid" \
      --time-limit 4s --output "$trace" >/dev/null 2>&1 || echo "xctrace failed"
    kill "$pid"
    wait "$pid" 2>/dev/null || true
    xcrun xctrace export --input "$trace" --output "$out/$level-$round.xml" \
      --xpath '/trace-toc/run/data/table[@schema="metal-gpu-intervals"]'
    rm -rf "$trace"
  done
done
mkdir -p build/results
code=0
python3 tool/gpu_time.py "$out"/*.xml >build/results/glass-gpu.txt || code=$?
cat build/results/glass-gpu.txt
exit "$code"
