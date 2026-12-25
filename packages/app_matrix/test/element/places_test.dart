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

/// Without a server for maps Element says so and shows the text of a place. From
/// its first words one can tell a chosen place from somebody's own.
void main() {
  if (!isElementThere) {
    test('Element', () {}, skip: 'ELEMENT is not set');
    return;
  }

  setUpAll(loadLibrary);

  test('Element shows our places, and we show those in its form', () async {
    final alice = await signedIn(await register('alice'));
    await alice.createIdentity();
    final dan = await register('dan');
    final element = await ElementWeb.start();
    await element.signIn(dan);
    final chat = await alice.createChat(['@$dan:localhost']);
    final timeline = await alice.openTimeline(chat);
    await element.openChat(chat);
    await timeline.shows((state) => state.issues.isEmpty);

    // The Brandenburg Gate.
    const gate = GeoPoint(52.516281234567, 13.377701234567);
    for (final (point, uri) in [
      (gate, 'geo:52.51628,13.37770'),
      (gate.area, 'geo:52.52,13.38;u=1000'),
    ]) {
      await timeline.sendNew(NewPlace(point));
      final shown = await element.shows(
        uri,
        (message) => message.text.endsWith('Location $uri'),
      );
      expect(shown.sender, alice.identity!.userId);
      expect(shown.text, contains('Shared a location: '));
      expect(shown.text, isNot(contains('Shared their location')));
    }

    // Its own dialog needs a map, so its form is sent by hand.
    final room = alice.sdkClient!.getRoomById(RoomId(chat))!;
    for (final (asset, words) in [
      ('m.self', 'Shared their location: '),
      ('m.pin', 'Shared a location: '),
    ]) {
      const uri = 'geo:52.51628,13.3777;u=35';
      final body = 'Location "The gate" $uri of $asset';
      final id = await room.sendEvent({
        'msgtype': 'm.location',
        'body': body,
        'geo_uri': uri,
        'org.matrix.msc1767.text': body,
        'org.matrix.msc3488.ts': 1766000000000,
        'org.matrix.msc3488.asset': {'type': asset},
        'org.matrix.msc3488.location': {'uri': uri, 'description': 'The gate'},
      });
      final there = await element.shows(body, (message) => message.id == '$id');
      expect(there.text, contains('$words$body'));
      final here = await timeline.shows(
        (s) => s.messages.any((m) => m.id == '$id'),
      );
      expect(
        here.messages.firstWhere((m) => m.id == '$id').content,
        PlaceContent(
          point: const GeoPoint(52.51628, 13.3777, accuracy: 35),
          description: 'The gate',
          isOwnPlace: asset == 'm.self',
          time: DateTime.fromMillisecondsSinceEpoch(1766000000000, isUtc: true),
        ),
      );
    }
    await element.look('places');
  });
}
