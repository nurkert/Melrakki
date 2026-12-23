#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Runs one measurement on Linux in a container with a virtual X server and
# software OpenGL: tool/measure_linux.sh lanes|glass
# It shows what is drawn; the times say nothing about a real graphics card.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
base=debian@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979
docker build -q -t graphics-flutter-linux:3.50.2 --build-arg BASE="$base" \
  -f "$here/tool/linux.Dockerfile" "$here/tool"
mkdir -p "$here/build/results-linux"
# The source is copied, so the container leaves nothing in the work tree.
docker run --rm --name "graphics-$1" --cpus 3 --memory 5g \
  -v "$here:/source:ro" -v "$here/build/results-linux:/results" \
  -e RESULT="$1" -e SECONDS_PER_RUN="${SECONDS_PER_RUN:-3}" -e TEST="$1" \
  graphics-flutter-linux:3.50.2 sh -euc '
    mkdir /work && cd /source
    tar --exclude=./build --exclude=./.dart_tool --exclude="*/ephemeral" -cf - . | tar -xf - -C /work
    cd /work
    flutter pub get >/dev/null
    xvfb-run -a -s "-screen 0 1440x900x24" sh -c "
      glxinfo -B | grep -E \"OpenGL (renderer|version)\"
      flutter drive --profile -d linux --driver=test_driver/integration_test.dart \
        --target=integration_test/\${TEST}_test.dart --dart-define=SECONDS=\$SECONDS_PER_RUN" || code=$?
    cp build/results/* /results/ 2>/dev/null || true
    exit ${code:-0}'
