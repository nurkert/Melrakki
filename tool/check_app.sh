#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Everything that must hold for the app code: generated files, format, analysis, tests, coverage.
# Tests against a real homeserver run only through tool/with_homeserver.sh.
#   sh tool/check_app.sh                      all of it
#   sh tool/check_app.sh changed              what the changes since main can break
#   sh tool/check_app.sh static app_core app  these parts; "static" is everything but the tests
#   sh tool/check_app.sh rest                 the tests of all packages but app_matrix and app,
#                                             which CI runs beside it because they take longest
# TEST_JOBS is how many test files run at once; without it, Flutter and Dart choose.
set -eu
cd "$(dirname "$0")/.."
all="$(ls packages) app"
[ $# -gt 0 ] || set -- static $all
parts=
for part in "$@"; do
  case "$part" in
    changed) parts="$parts $(python3 tool/changed_parts.py)" ;;
    rest) for name in $all; do case "$name" in app_matrix | app) ;; *) parts="$parts $name" ;; esac; done ;;
    static | app) parts="$parts $part" ;;
    *) [ -d "packages/$part" ] || { echo "there is no part \"$part\"" >&2; exit 64; }; parts="$parts $part" ;;
  esac
done
echo "parts:$parts"

(cd app && flutter gen-l10n)
sh tool/fetch_vodozemac.sh
jobs=${TEST_JOBS:+--concurrency=$TEST_JOBS}
tested=
for part in $parts; do
  echo "== $part"
  if [ "$part" = static ]; then
    python3 tool/generate_brand.py --check
    python3 tool/generate_tokens.py --check
    python3 tool/generate_icons.py --check
    python3 tool/generate_headers.py --check
    python3 tool/check_l10n.py
    dart format --output none --set-exit-if-changed app/lib app/test app/integration_test packages
    flutter analyze --no-pub app packages
    continue
  fi
  dir=packages/$part
  [ "$part" != app ] || dir=app
  # Without a server its tests against one are left out, and much stays unseen.
  if [ "$part" = app_matrix ] && [ -z "${HOMESERVER:-}" ]; then
    echo "coverage of app_matrix is not checked: no homeserver"
  else
    tested="$tested $part"
  fi
  find "$dir/test" -name '*_test.dart' 2>/dev/null | grep -q . || continue
  # shellcheck disable=SC2086
  if grep -q 'sdk: flutter' "$dir/pubspec.yaml"; then
    (cd "$dir" && flutter test --no-pub $jobs --coverage --reporter failures-only)
  else
    (cd "$dir" && dart test $jobs --coverage-path=coverage/lcov.info --reporter failures-only)
  fi
done
# shellcheck disable=SC2086
[ -z "$tested" ] || python3 tool/check_coverage.py $tested
