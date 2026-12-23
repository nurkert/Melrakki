#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Downloads the prebuilt vodozemac library for plain Dart and checks its hash.
set -eu
cd "$(dirname "$0")/.."
version=0.10.0
case "$(uname -s)-$(uname -m)" in
  Darwin-*) asset=libvodozemac_bindings_dart-macos.dylib ;;
  Linux-x86_64) asset=libvodozemac_bindings_dart-linux-x64.so ;;
  Linux-aarch64) asset=libvodozemac_bindings_dart-linux-arm64.so ;;
  *) echo "no prebuilt vodozemac for this system" >&2; exit 1 ;;
esac
base="https://github.com/famedly/dart-vodozemac/releases/download/v$version"
target="build/native/libvodozemac_bindings_dart.${asset##*.}"
mkdir -p build/native
curl -fsSL "$base/$asset" -o "$target"
sum=$(curl -fsSL "$base/SHA256SUMS" | awk -v f="$asset" '$2 == f { print $1 }')
echo "$sum  $target" | shasum -a 256 -c -
