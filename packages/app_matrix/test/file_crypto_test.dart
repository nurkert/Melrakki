// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';
import 'dart:typed_data';

import 'package:app_matrix/src/file_crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/storage.dart';

/// Takes a moment, and fails if another helper is at the same point.
LoadLibrary _alone(String path) => () async {
  final mark = File(path)..createSync(exclusive: true);
  await Future<void>.delayed(const Duration(milliseconds: 200));
  mark.deleteSync();
  await loadLibrary();
};

void main() {
  test('only one file is encrypted or opened at a time', () async {
    final folder = Directory.systemTemp.createTempSync('matrix-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final crypto = FileCrypto(_alone('${folder.path}/mark'));
    final bytes = Uint8List.fromList(List.generate(1000, (i) => i % 251));
    final files = await Future.wait([
      for (var i = 0; i < 3; i++) crypto.encrypt(Stream.value(bytes), 1000),
    ]);
    final opened = await Future.wait([
      for (final file in files)
        crypto.decrypt(
          Stream.value(file.data),
          1000,
          key: file.k,
          iv: file.iv,
          hash: file.sha256,
        ),
    ]);
    expect(opened, everyElement(bytes));
  });
}
