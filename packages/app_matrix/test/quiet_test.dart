// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/src/quiet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/matchers.dart';

void main() {
  test('an exception loses its text', () async {
    await expectLater(
      quietly<void>(() => throw StateError('secret')),
      throwsA(
        isA<AccountException>().having(
          (e) => '$e',
          'text',
          'AccountException(unexpected)',
        ),
      ),
    );
  });

  test('errors nobody waits for stay inside', () async {
    await quietly(() async {
      unawaited(Future<void>.error(StateError('secret')));
    });
    await Future<void>.delayed(Duration.zero);
  });

  test('the SDK keeps no log and prints no database exception', () async {
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    addTearDown(db.close);
    late final Object exception;
    try {
      await db.insert('missing', {'token': 'secret'});
    } on DatabaseException catch (e) {
      exception = e;
    }
    expect('$exception', contains('secret')); // the reason for all this
    await quietly(() async => Logs().e('title', exception));
    // Also outside our zone, where the SDK moves some of its work.
    final output = StringBuffer();
    runZoned(
      () => expect(
        () => Logs().wtf('title', exception),
        failsWith(AccountFailure.unexpected),
      ),
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) => output.write(line),
      ),
    );
    expect('$output', isEmpty);
    expect(Logs().outputEvents, isEmpty);
  });
}
