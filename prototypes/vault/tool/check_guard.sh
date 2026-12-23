#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Shows that the app code refuses to start when the hook delivers another
# SQLite than SQLCipher, and what the hook does with an unknown source name.
set -eu
cd "$(dirname "$0")/.."
root=$PWD
copy=build/guard

try() {
  rm -rf "$copy"
  mkdir -p "$copy/bin"
  cp -R lib "$copy/lib"
  cp pubspec.lock "$copy/"
  sed "s/source: sqlcipher/source: $1/" pubspec.yaml > "$copy/pubspec.yaml"
  cat > "$copy/bin/open.dart" <<'DART'
import 'dart:io';
import 'dart:typed_data';
import 'package:vault_prototype/encrypted_database.dart';

Future<void> main() async {
  try {
    await openDatabaseFile('${Directory.current.path}/x.db', key: Uint8List(32));
    print('OPENED');
  } on DatabaseLocked catch (e) {
    print('REFUSED ($e), file size ${File('x.db').existsSync() ? File('x.db').lengthSync() : 'none'}');
  }
}
DART
  (cd "$copy" && dart pub get --enforce-lockfile >/dev/null && dart run bin/open.dart 2>&1) || true
}

for source in sqlcipher sqlite3 system sqlcipher4; do
  echo "== source: $source"
  try "$source" | grep -E 'OPENED|REFUSED|Unknown source|Invalid argument' | head -2
done
cd "$root" && rm -rf "$copy"
