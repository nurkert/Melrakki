#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Everything that must hold for the app code: generated files, format, analysis, tests, coverage.
# Tests against a real homeserver run only through tool/with_homeserver.sh.
set -eu
cd "$(dirname "$0")/.."
python3 tool/generate_brand.py --check
python3 tool/generate_tokens.py --check
python3 tool/generate_icons.py --check
python3 tool/generate_headers.py --check
python3 tool/check_l10n.py
(cd app && flutter gen-l10n)
dart format --output none --set-exit-if-changed app/lib app/test app/integration_test packages
flutter analyze --no-pub app packages
sh tool/fetch_vodozemac.sh

for dir in packages/* app; do
  find "$dir/test" -name '*_test.dart' 2>/dev/null | grep -q . || continue
  echo "== $dir"
  if grep -q 'sdk: flutter' "$dir/pubspec.yaml"; then
    (cd "$dir" && flutter test --no-pub --coverage --reporter failures-only)
  else
    (cd "$dir" && dart test --coverage-path=coverage/lcov.info --reporter failures-only)
  fi
done
python3 tool/check_coverage.py
