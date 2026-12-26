// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:app_matrix/src/link_preview_event.dart';
import 'package:matrix/matrix.dart';

/// Uploads [bytes] and returns the parts of a preview that name them, as the
/// bridges write them: in the clear, or locked under both spellings.
Future<Map<String, Object?>> uploadedPicture(
  Client client,
  Uint8List bytes, {
  required bool isEncrypted,
}) async {
  final said = {
    'og:image:type': 'image/png',
    'og:image:width': 900,
    'og:image:height': 600,
    'matrix:image:size': bytes.length,
  };
  if (!isEncrypted) {
    return {...said, 'og:image': '${await client.uploadContent(bytes)}'};
  }
  final file = await MatrixFile(bytes: bytes, name: 'p').encrypt();
  final uri = await client.uploadContent(file.data);
  final locked = {
    'url': '$uri',
    'v': 'v2',
    'key': {
      'alg': 'A256CTR',
      'ext': true,
      'k': file.k,
      'key_ops': ['encrypt', 'decrypt'],
      'kty': 'oct',
    },
    'iv': file.iv,
    'hashes': {'sha256': file.sha256},
  };
  return {
    ...said,
    'beeper:image:encryption': locked,
    'matrix:image:encryption': locked,
  };
}

/// A text with a preview, under both names.
Map<String, Object?> textWithPreview(
  String text, {
  required String link,
  Map<String, Object?> picture = const {},
}) => {
  'msgtype': 'm.text',
  'body': text,
  for (final name in previewNames)
    name: [
      {
        'matched_url': link,
        'og:title': 'An invented page',
        'og:description': 'All year',
        ...picture,
      },
    ],
};
