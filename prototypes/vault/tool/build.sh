#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Compiles the programs that the tests start as separate processes.
set -eu
cd "$(dirname "$0")/.."
[ -d build/native ] || sh tool/fetch_vodozemac.sh
dart pub get --enforce-lockfile >/dev/null
for program in prototype slot_writer passphrase_timing; do
  dart build cli --target "bin/$program.dart" --output "build/$program"
done
