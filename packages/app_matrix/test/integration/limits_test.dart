// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import '../support/homeserver.dart';
import '../support/own_app.dart';
import '../support/storage.dart';

/// Against a server that slows its users down as Synapse does by default:
/// LIMITS=real sh tool/with_homeserver.sh sh tool/check_limits.sh
void main() {
  if (homeserver == null || Platform.environment['LIMITS'] != 'real') {
    test('Synapse with its limits', () {}, skip: 'LIMITS is not "real"');
    return;
  }

  setUpAll(loadLibrary);

  test(
    'more messages than allowed at once all arrive, once and in order',
    () async {
      final account = await signedIn(await register('alice'));
      await account.createIdentity();
      final chat = await account.createChat([]);
      final timeline = await account.openTimeline(chat);

      final watch = Stopwatch()..start();
      final texts = [for (var i = 0; i < 13; i++) 'message $i'];
      for (final text in texts) {
        await timeline.send(text);
      }
      await until(
        timeline.states,
        () => timeline.state,
        (state) =>
            state.messages.where((m) => m.delivery == Delivery.sent).length ==
            13,
        timeout: const Duration(minutes: 2),
      );
      // Ten at once, then one in five seconds.
      expect(watch.elapsed, greaterThan(const Duration(seconds: 10)));
      final sent = timeline.state.messages.reversed.toList();
      expect([
        for (final message in sent)
          if (message.content case TextContent(:final text)) text,
      ], texts);

      // One sent twice would arrive once the server lets it, which is within
      // five seconds. Only the server knows of all.
      await Future<void>.delayed(const Duration(seconds: 15));
      final page = await account.sdkClient!.getRoomEvents(
        RoomId(chat),
        Direction.f,
        limit: 100,
      );
      expect(
        [
          for (final event in page.chunk)
            if (event.type == EventTypes.Encrypted) event.eventId.value,
        ],
        [for (final message in sent) message.id],
      );
    },
  );

  test('scheduled messages can wait 90 days, and few requests for them pass', () async {
    final user = await RawUser.signUp('alice');
    final chat = await user.createRoom();
    Future<http.Response> schedule(Duration delay) => user.request(
      'PUT',
      '/_matrix/client/v3/rooms/${Uri.encodeComponent(chat)}/send/m.room.message/${delay.inSeconds}'
          '?org.matrix.msc4140.delay=${delay.inMilliseconds}',
      {'msgtype': 'm.text', 'body': 'later'},
    );
    final longest = await schedule(const Duration(days: 90));
    expect(longest.statusCode, 200, reason: longest.body);
    final id = (jsonDecode(longest.body) as Map<String, Object?>)['delay_id'];
    expect(id, isA<String>());
    final tooLong = await schedule(const Duration(days: 91));
    expect(tooLong.statusCode, 400, reason: tooLong.body);

    final codes = [
      for (var i = 0; i < 8; i++)
        (await user.request(
          'POST',
          '/_matrix/client/unstable/org.matrix.msc4140/delayed_events/$id',
          {'action': 'restart'},
        )).statusCode,
    ];
    expect(codes.take(5), everyElement(200));
    expect(codes, contains(429));
  });
}
