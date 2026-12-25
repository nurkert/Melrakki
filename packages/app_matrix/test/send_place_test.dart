// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_server.dart';
import 'support/matchers.dart';
import 'support/storage.dart';

const bob = '@bob:example.test';
const questionId = r'$question';

/// The Brandenburg Gate, more exactly than anybody has to know.
const gate = GeoPoint(52.516281234567, 13.377701234567, accuracy: 34.2);

Map<String, Object?> _contentOf(String uri) => {
  'msgtype': 'm.location',
  'body': 'Location $uri',
  'geo_uri': uri,
  'org.matrix.msc1767.text': 'Location $uri',
  'org.matrix.msc3488.location': {'uri': uri},
  'org.matrix.msc3488.asset': {'type': 'm.pin'},
};

void main() {
  late FakeServer server;
  late Storage storage;
  MatrixAccount? account;

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    storage = await Storage.temporary();
  });
  tearDown(() async {
    await account?.close();
    account = null;
    storage.delete();
  });

  Future<ChatTimeline> open() async {
    account = await storage.openAccount(httpClient: server);
    return account!.openTimeline(roomId);
  }

  Future<ChatTimeline> chat([
    List<Map<String, Object?>> state = const [],
  ]) async {
    account = await storage.openAccount(httpClient: server);
    await account!.signInTo(server);
    await account!.receiveChat(
      server,
      [
        {...text('Where do we meet?', sender: bob), 'event_id': questionId},
      ],
      state: [
        member(bob, name: 'Bob'),
        ...state,
      ],
    );
    return account!.openTimeline(roomId);
  }

  List<Map<String, Object?>> sent() => [
    for (final call in server.calls)
      if (call.path.contains('/send/')) call.body,
  ];

  test('a place goes out rounded, and as nothing but a place', () async {
    final timeline = await chat();
    await timeline.sendNew(const NewPlace(gate));
    await timeline.sendNew(NewPlace(gate.area));
    await timeline.shows(
      (s) =>
          s.messages.length == 3 &&
          s.messages.take(2).every((m) => m.delivery == Delivery.sent),
    );
    // Exactly these fields: none says that somebody is there, or when.
    expect(sent().map((body) => {...body}..remove('m.mentions')), [
      _contentOf('geo:52.51628,13.37770;u=35'),
      _contentOf('geo:52.52,13.38;u=1000'),
    ]);
    // What was dropped is nowhere in it.
    final all = jsonEncode(sent());
    expect(all, isNot(contains('52.516281')));
    expect(all, isNot(contains('34.2')));
    // The own device shows what the others get, and no more.
    expect(timeline.state.messages.take(2).map((m) => m.content), [
      const PlaceContent(point: GeoPoint(52.52, 13.38, accuracy: 1000)),
      const PlaceContent(point: GeoPoint(52.51628, 13.3777, accuracy: 35)),
    ]);
  });

  test('a place answers, and waits for the server over a restart', () async {
    var timeline = await chat();
    server.goOffline();
    await timeline.sendNew(
      NewPlace(gate.area),
      target: const SendTarget(replyTo: questionId),
    );
    await account!.close();
    account = null;

    timeline = await open();
    final waiting = timeline.state.messages.first;
    expect(waiting.content, PlaceContent(point: gate.area));
    expect(waiting.replyTo!.id, questionId);
    server.isOnline = true;
    await timeline.shows((s) => s.messages.first.delivery == Delivery.sent);
    // Nor does the waiting one know more than an area.
    expect(jsonEncode(sent()), isNot(anyOf(contains('.51'), contains('.37'))));
    expect(sent().single['m.relates_to'], {
      'm.in_reply_to': {'event_id': questionId},
    });
    expect(sent().single['m.mentions'], {
      'user_ids': [bob],
    });
  });

  test('a place is not sent where nobody may write', () async {
    final timeline = await chat([
      event('m.room.power_levels', {
        'events_default': 50,
        'users': {bob: 100, userId: 0},
      }, stateKey: ''),
    ]);
    await timeline.shows((s) => !s.rights.canSend);
    await expectLater(
      timeline.sendNew(const NewPlace(gate)),
      failsWith(AccountFailure.refused),
    );
    expect(sent(), isEmpty);
  });

  test('reading places asks the server for nothing', () async {
    final timeline = await chat();
    server.calls.clear();
    await account!.receiveChat(server, [
      event('m.room.message', {
        ..._contentOf('geo:52.51628,13.37770'),
        // A picture of a map that some apps add.
        'info': {
          'thumbnail_url': 'mxc://example.test/map',
          'thumbnail_info': {'mimetype': 'image/png', 'w': 300, 'h': 200},
        },
      }, sender: bob),
      event('m.room.message', {
        ..._contentOf('geo:52.51628,13.37770'),
        'org.matrix.msc3488.location': {
          'uri': 'geo:52.51628,13.37770',
          'description': 'see https://maps.example.test/x',
        },
      }, sender: bob),
    ]);
    final state = await timeline.shows((s) => s.messages.length == 3);
    expect(
      state.messages.take(2).map((m) => m.content),
      everyElement(isA<PlaceContent>()),
    );
    expect(
      [
        for (final call in server.calls)
          if (!call.path.endsWith('/sync')) '${call.method} ${call.path}',
      ].where((call) => RegExp('media|preview|map|thumb').hasMatch(call)),
      isEmpty,
    );
  });
}
