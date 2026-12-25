#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Runs the only tests that want a server which slows its users down:
#   LIMITS=real sh tool/with_homeserver.sh sh tool/check_limits.sh
set -eu
[ "${LIMITS:-}" = real ] || { echo "run it with LIMITS=real" >&2; exit 64; }
: "${HOMESERVER:?run it through tool/with_homeserver.sh}"
cd "$(dirname "$0")/.."
sh tool/fetch_vodozemac.sh
cd packages/app_matrix
exec flutter test --no-pub --reporter expanded test/integration/limits_test.dart
