#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Runs the tests against a copy of package:matrix with patches/ applied, in a
# copy of this prototype. Arguments go to "dart test".
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION=20.0.0
# The file the patch was written for; another one needs a new look at it.
SHA256=2fa302dc822facea851b5236a2cea7da6265a7681415887454083b6259e42952
SDK="${PUB_CACHE:-$HOME/.pub-cache}/hosted/pub.dev/matrix-$VERSION"
WORK="$ROOT/build/patched"

echo "$SHA256  $SDK/lib/src/database/sqflite_box.dart" | shasum -a 256 -c - >/dev/null
rm -rf "$WORK"
mkdir -p "$WORK/build"
cp -R "$ROOT/lib" "$ROOT/test" "$ROOT/pubspec.lock" "$WORK/"
cp -R "$ROOT/build/native" "$WORK/build/native"
cp -R "$SDK" "$WORK/matrix"
patch -s -p1 -d "$WORK/matrix" <"$ROOT/patches/matrix-$VERSION-sqflite_box.patch"
sed "s|^  matrix: .*|  matrix: {path: matrix}|" "$ROOT/pubspec.yaml" >"$WORK/pubspec.yaml"

cd "$WORK"
dart pub get >/dev/null
# Also the SDK's own tests of this class.
cp matrix/test/box_test.dart test/sdk_box_test.dart
TRUST_PATCHED=1 dart test -j 1 "$@"
