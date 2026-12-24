// SPDX-License-Identifier: AGPL-3.0-or-later

/// For tests of packages that need an encrypted database. The app never
/// imports this; its keys come from the slots. Free of Flutter, so that plain
/// Dart programs can use it.
library;

import 'dart:typed_data';

import 'package:sodium/sodium_sumo.dart';

export 'package:sodium/sodium_sumo.dart' show SecureKey;

export 'src/database/encrypted_database.dart';
export 'src/search/encrypted_search_index.dart';

/// A random key, or the one with [bytes].
Future<SecureKey> testKey([Uint8List? bytes]) async {
  final sodium = await SodiumSumoInit.init();
  return bytes == null ? sodium.secureRandom(32) : sodium.secureCopy(bytes);
}
