// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_matrix/src/trust_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/storage.dart';

void main() {
  test('keeps the first identity and the listed devices', () async {
    final storage = await Storage.temporary();
    addTearDown(storage.delete);
    Future<T> use<T>(Future<T> Function(TrustStore trust) work) => storage
        .inspect('matrix_trust', (db) async => work(await TrustStore.open(db)));

    await use((trust) async {
      await trust.remember('@bob:example.test', 'first');
      await trust.remember('@bob:example.test', 'second');
      await trust.addFullDevice('PHONE', 'key');
      await trust.addFullDevice('TABLET', 'key');
      await trust.removeFullDevice('TABLET');
    });
    await use((trust) async {
      expect(trust.identityOf('@bob:example.test'), 'first');
      expect(trust.isFullDevice('PHONE', 'key'), isTrue);
      // Another device that calls itself the same.
      expect(trust.isFullDevice('PHONE', 'other key'), isFalse);
      expect(trust.isFullDevice('TABLET', 'key'), isFalse);
      expect(trust.isFullDevice(null, null), isFalse);
      await trust.confirm('@bob:example.test', 'second');
    });
    await use((trust) async {
      expect(trust.identityOf('@bob:example.test'), 'second');
      await trust.clear();
    });
    await use((trust) async {
      expect(trust.identityOf('@bob:example.test'), isNull);
      expect(trust.isFullDevice('PHONE', 'key'), isFalse);
    });
  });
}
