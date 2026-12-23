#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Runs one measurement on this Mac in profile mode: tool/measure.sh lanes|glass
# The window must stay visible. macOS slows a covered window or a sleeping display
# to a few frames per second; missedVsyncs in the result then shows it.
set -eu
cd "$(dirname "$0")/.."
RESULT="${RESULT:-$1}" caffeinate -d flutter drive --profile -d macos \
  --driver=test_driver/integration_test.dart \
  --target="integration_test/$1_test.dart" \
  --dart-define=SECONDS="${SECONDS_PER_RUN:-10}"
