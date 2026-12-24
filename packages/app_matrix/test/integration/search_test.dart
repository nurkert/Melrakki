// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 3))
library;

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show RoomId;

import '../support/homeserver.dart';
import '../support/storage.dart';

/// Against a real server: sh tool/with_homeserver.sh sh tool/check_app.sh
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }

  setUpAll(loadLibrary);

  test('finds what two people wrote, changed and deleted', () async {
    final storages = <Storage>[];
    final accounts = <MatrixAccount>[];
    addTearDown(() async {
      for (final account in accounts) {
        await account.close();
      }
      for (final storage in storages) {
        storage.delete();
      }
    });
    Future<MatrixAccount> signIn(String user) async {
      storages.add(await Storage.temporary());
      final account = await storages.last.openAccount();
      accounts.add(account);
      await account.signInAs(user);
      await account.reaches(AccountState.online);
      await account.createIdentity();
      return account;
    }

    Future<void> finds(
      MatrixAccount account,
      String text,
      List<String> wanted,
    ) => eventually('"$text"', () async {
      final page = await account.search.find(SearchQuery(text));
      final found = [for (final hit in page.hits) hit.text];
      return found.join('|') == wanted.join('|') ? true : null;
    });

    final alice = await signIn(await register('alice'));
    final bob = await signIn(await register('bob'));
    final chat = await alice.createChat([bob.identity!.userId]);
    await bob.sdkClient!.joinRoom(RoomId(chat));
    await bob.sdkClient!.waitForRoomInSync(RoomId(chat), join: true);
    final atAlice = await alice.openTimeline(chat);
    final atBob = await bob.openTimeline(chat);
    for (final text in ['wrong words', 'secret words', 'kept words']) {
      await atAlice.send(text);
      await atBob.message(text);
    }
    await finds(bob, 'words', ['kept words', 'secret words', 'wrong words']);
    await finds(alice, 'words', ['kept words', 'secret words', 'wrong words']);

    await atAlice.edit(
      (await atAlice.message('wrong words', Delivery.sent)).id,
      'right words',
    );
    await atAlice.delete(
      (await atAlice.message('secret words', Delivery.sent)).id,
    );
    for (final account in [alice, bob]) {
      await finds(account, 'words', ['kept words', 'right words']);
      await finds(account, 'secret', []);
      await finds(account, 'wrong', []);
    }

    await bob.close();
    accounts.remove(bob);
    final again = await storages.last.openAccount();
    accounts.add(again);
    await finds(again, 'words', ['kept words', 'right words']);
    final hit = (await again.search.find(SearchQuery('right'))).hits.single;
    final timeline = await again.openTimeline(hit.chatId);
    expect(await timeline.loadUntil(hit.messageId), isTrue);
  });
}
