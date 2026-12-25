// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 4))
library;

import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../support/element.dart';
import '../support/homeserver.dart';
import '../support/own_app.dart';
import '../support/storage.dart';

/// Against Element Web:
/// sh tool/with_homeserver.sh sh tool/with_element.sh sh tool/check_element.sh
void main() {
  if (!isElementThere) {
    test('Element', () {}, skip: 'ELEMENT is not set');
    return;
  }

  setUpAll(loadLibrary);

  test('an encrypted text goes both ways', () async {
    final alice = await signedIn(await register('alice'));
    await alice.createIdentity();

    // Element makes an identity of its own for a new account.
    final bobName = await register('bob');
    final element = await ElementWeb.start();
    expect(await element.signIn(bobName), isFalse);

    final chat = await alice.createChat(['@$bobName:localhost']);
    final timeline = await alice.openTimeline(chat);
    await element.openChat(chat);
    await timeline.shows((state) => state.issues.isEmpty);

    await timeline.send('from here to Element');
    final there = await element.message('from here to Element');
    expect(there.sender, alice.identity!.userId);

    await element.sendText('from Element to here');
    final here = await timeline.message('from Element to here');
    expect(here.protection, Protection.confirmed);

    // The server has seen neither of them.
    final page = await alice.sdkClient!.getRoomEvents(
      RoomId(chat),
      Direction.b,
    );
    final types = [for (final event in page.chunk) event.type];
    expect(types.where((type) => type == 'm.room.encrypted'), hasLength(2));
    expect(types, isNot(contains('m.room.message')));
  });

  for (final byKey in [true, false]) {
    final way = byKey ? 'the recovery key' : 'pictures';
    test(
      'a session of Element is confirmed by $way and gets our keys',
      () async {
        final name = await register('alice');
        final alice = await signedIn(name);
        final key = await alice.createIdentity();
        final bob = await signedIn(await register('bob'));
        await bob.createIdentity();
        final chat = await bob.createChat([alice.identity!.userId]);
        await alice.sdkClient!.joinRoom(RoomId(chat));
        await alice.sdkClient!.waitForRoomInSync(RoomId(chat), join: true);
        final atAlice = await alice.openTimeline(chat);
        final atBob = await bob.openTimeline(chat);
        await atBob.shows((state) => state.issues.isEmpty);
        await atBob.send('before Element');
        await atAlice.message('before Element');
        await eventually(
          'the backup',
          () async =>
              (await alice.sdkClient!.getRoomKeysVersionCurrent()).count > 0
              ? true
              : null,
        );

        final element = await ElementWeb.start();
        expect(await element.signIn(name), isTrue);
        if (byKey) {
          await element.confirmWithKey(key);
        } else {
          final asked = alice.ownIdentity.requests.first;
          await element.compare();
          final comparison = await asked;
          await comparison.accept();
          final there = element.pictures();
          await comparison.reaches(ComparisonState.comparing);
          final shown = await there;
          for (final picture in comparison.pictures) {
            expect(shown, contains(picture.symbol));
          }
          await comparison.answer(isSame: true);
          await element.answer(isSame: true);
          await comparison.reaches(ComparisonState.confirmed);
          // Element names only itself and the identity, and gets the key of the
          // backup only now.
          expect(comparison.asksOwner, isTrue);
          await comparison.setOwner(isMine: true);
        }

        // The old message from the backup, a new one because we trust the session.
        await element.openChat(chat);
        await element.message('before Element');
        await atBob.send('after the confirmation');
        await element.message('after the confirmation');
        await element.sendText('from the other device of Alice');
        const last = 'from the other device of Alice';
        for (final message in [
          await atAlice.message(last, Delivery.sent),
          await atBob.message(last),
        ]) {
          expect(message.protection, Protection.confirmed);
        }
      },
    );
  }
}
