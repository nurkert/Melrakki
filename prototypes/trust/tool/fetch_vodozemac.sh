#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Downloads the official vodozemac bindings for macOS, pinned by checksum.
set -eu
VERSION=0.10.0
SHA256=f1e439b19108d93c17165efaae0635c7c61751e3865554d2707b1251f3eabf23
DIR="$(cd "$(dirname "$0")/.." && pwd)/build/native"
FILE="$DIR/libvodozemac_bindings_dart.dylib"
mkdir -p "$DIR"
curl -fsSL -o "$FILE.part" \
  "https://github.com/famedly/dart-vodozemac/releases/download/v$VERSION/libvodozemac_bindings_dart-macos.dylib"
echo "$SHA256  $FILE.part" | shasum -a 256 -c - >/dev/null
mv "$FILE.part" "$FILE"
