#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Downloads the official vodozemac library for tests, pinned by checksum. The
# version is the one of the Dart package. Does nothing if it is already there.
set -eu
VERSION=0.10.0
case "$(uname -s)-$(uname -m)" in
  Darwin-*) from=macos.dylib to=dylib sum=f1e439b19108d93c17165efaae0635c7c61751e3865554d2707b1251f3eabf23 ;;
  Linux-x86_64) from=linux-x64.so to=so sum=64192d1bac134fa0e40cf468a73c4b10dd84f8e218fe5d6b9ed2643e46b60e26 ;;
  Linux-aarch64) from=linux-arm64.so to=so sum=45f48980ea5185005eef556dcf528472be88507cb740b31faab78304773ebc75 ;;
  *) echo "no vodozemac library known for this system" >&2; exit 1 ;;
esac
dir="$(cd "$(dirname "$0")/.." && pwd)/packages/app_matrix/build/native"
file="$dir/libvodozemac_bindings_dart.$to"
check() { echo "$sum  $1" | shasum -a 256 -c - >/dev/null 2>&1; }
check "$file" && exit 0
mkdir -p "$dir"
curl -fsSL --retry 3 -o "$file.part" \
  "https://github.com/famedly/dart-vodozemac/releases/download/v$VERSION/libvodozemac_bindings_dart-$from"
check "$file.part" || { echo "wrong checksum for $from" >&2; exit 1; }
mv "$file.part" "$file"
