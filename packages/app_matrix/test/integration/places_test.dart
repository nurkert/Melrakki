// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 3))
library;

import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../support/homeserver.dart';
import '../support/own_app.dart';
import '../support/storage.dart';

/// Places between two of our own apps over a real server:
/// sh tool/with_homeserver.sh sh tool/check_app.sh
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }

  setUpAll(loadLibrary);

  test('an exact place and an area arrive, and the server sees none', () async {
    final alice = await signedIn(await register('alice'));
    await alice.createIdentity();
    final bob = await signedIn(await register('bob'));
    await bob.createIdentity();
    final chat = await alice.createChat([bob.identity!.userId]);
    await enter(bob.sdkClient!, RoomId(chat));
    final atAlice = await alice.openTimeline(chat);
    final atBob = await bob.openTimeline(chat);
    await atAlice.shows((state) => state.issues.isEmpty);

    const gate = GeoPoint(52.516281234567, 13.377701234567);
    await atAlice.sendNew(const NewPlace(gate));
    await atAlice.sendNew(NewPlace(gate.area));
    final there = await atBob.shows(
      (s) => s.messages.where((m) => m.content is PlaceContent).length == 2,
    );
    expect(there.messages.take(2).map((m) => m.content), [
      const PlaceContent(point: GeoPoint(52.52, 13.38, accuracy: 1000)),
      const PlaceContent(point: GeoPoint(52.51628, 13.3777)),
    ]);

    final page = await alice.sdkClient!.getRoomEvents(
      RoomId(chat),
      Direction.b,
    );
    expect(page.chunk.where((e) => e.type == 'm.room.encrypted'), hasLength(2));
    expect(
      '${[for (final e in page.chunk) e.toJson()]}',
      isNot(contains('geo:')),
    );
  });
}
