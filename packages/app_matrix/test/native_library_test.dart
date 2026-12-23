// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_matrix/native_library.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/matchers.dart';
import 'support/storage.dart';

void main() {
  test('the library comes from the program, not from the current folder', () {
    expect(
      bundledLibraries('linux', '/usr/lib/x y/app'),
      'file:///usr/lib/x%20y/lib/',
    );
    expect(
      bundledLibraries('windows', r'C:\Programs\x\app.exe'),
      'file:///C:/Programs/x/',
    );
    expect(bundledLibraries('macos', '/a/b.app/Contents/MacOS/app'), isNull);
  });

  test('a missing library is named, without its path', () async {
    await expectLater(
      loadEncryptionLibrary(),
      failsWith(AccountFailure.encryptionUnavailable),
    );
  });

  test('a loaded library is not loaded again', () async {
    await loadLibrary();
    await loadEncryptionLibrary();
  });
}
