// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/delayed_events.dart';
import 'package:app_matrix/src/matrix_client.dart';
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

  Future<(MatrixAccount, Room, DelayedEventsApi)> open() async {
    final account = await signedIn(await register('alice'));
    await account.createIdentity();
    final chat = await account.createChat([]);
    final client = account.sdkClient! as MatrixClient;
    final api = DelayedEventsApi(client);
    addTearDown(api.close);
    return (account, client.getRoomById(RoomId(chat))!, api);
  }

  /// Schedules them for [times] and returns the IDs in that order.
  Future<List<String>> hand(
    Room room,
    DelayedEventsApi api,
    List<DateTime> times,
  ) async {
    final client = room.client as MatrixClient;
    final ids = <String>[];
    for (final (i, time) in times.indexed) {
      final answer = await api.schedule(
        room,
        await client.sealForLater(room, {
          'msgtype': 'm.text',
          'body': 'later $i',
        }),
        transaction: 'later $i',
        time: time,
      );
      ids.add(answer.delayId!);
    }
    return ids;
  }

  /// What arrived, the oldest first, once nothing waits any more.
  Future<List<String?>> arrived(
    Room room,
    DelayedEventsApi api,
    DateTime last,
  ) async {
    await Future<void>.delayed(
      last.difference(DateTime.now()) + const Duration(seconds: 15),
    );
    expect((await api.list()).events, isEmpty);
    final page = await room.client.getRoomEvents(
      room.id,
      Direction.f,
      limit: 100,
    );
    return [
      for (final event in page.chunk)
        if (event.type == EventTypes.Encrypted) delayIdOf(event),
    ];
  }

  test('one sent early is dropped if the user has sent too much', () async {
    final (_, room, api) = await open();
    final due = DateTime.now().add(const Duration(hours: 1));
    final id = (await hand(room, api, [due])).single;
    // Until the next one would be allowed only in a few seconds.
    for (var i = 0, wait = 0; wait < 3000; i++) {
      try {
        await room.client.sendMessage(room.id, EventTypes.Encrypted, 'x$i', {
          'algorithm': AlgorithmTypes.megolmV1AesSha2,
          'ciphertext': 'invented',
        });
      } on MatrixException catch (e) {
        wait = e.retryAfterMs ?? 0;
      }
    }
    // Asked again after the pause, the server does not know it any more.
    expect(await api.send(id), isFalse);
    expect(await api.find(id), isNull);
    final sent = await arrived(room, api, DateTime.now());
    expect(sent, isNotEmpty);
    expect(sent, isNot(contains(id)));
  });

  test(
    'twelve messages for one minute are lost without our pauses, not with them',
    () async {
      const count = 12;
      // The first whole minute by which all are handed over and the server
      // would send ten at once again.
      final wish = DateTime.fromMillisecondsSinceEpoch(
        (DateTime.now().millisecondsSinceEpoch ~/ 60000 + 3) * 60000,
      );

      Future<void> without() async {
        final (_, room, api) = await open();
        final ids = await hand(room, api, List.filled(count, wish));
        expect(
          (await api.list()).events.map((e) => e.id),
          unorderedEquals(ids),
        );
        expect(DateTime.now().isBefore(wish), isTrue);
        final sent = await arrived(room, api, wish);
        // ignore: avoid_print
        print('without pauses: ${sent.length} of $count arrived');
        expect(sent.length, lessThan(count));
        expect(ids, containsAll(sent));
      }

      Future<void> withPauses() async {
        final (account, room, api) = await open();
        final times = freeTimes(wish, const [], count: count);
        expect(times.last.difference(wish).inMinutes, 2);
        final ids = await hand(room, api, times);
        expect(DateTime.now().isBefore(wish), isTrue);
        final sent = await arrived(room, api, times.last);
        // ignore: avoid_print
        print('with pauses: ${sent.length} of $count arrived');
        expect(sent, ids, reason: 'each once and in order');
        final timeline = await account.openTimeline(room.id);
        await timeline.message('later 11', Delivery.sent);
      }

      // Both at once, because each takes minutes and the server counts for each
      // user alone.
      await Future.wait([without(), withPauses()]);
    },
    timeout: const Timeout(Duration(minutes: 8)),
  );
}
