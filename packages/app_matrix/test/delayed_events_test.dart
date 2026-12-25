// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/attachment_event.dart' show waitingFiles;
import 'package:app_matrix/src/delayed_events.dart';
import 'package:app_matrix/src/fresh_tokens.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:app_matrix/src/quiet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:matrix/matrix.dart';
import 'package:vodozemac/vodozemac.dart' show PkSigning;

import 'support/fake_device.dart';
import 'support/fake_server.dart';
import 'support/matchers.dart';
import 'support/storage.dart';

const bob = '@bob:example.test';
const _unstable = '/_matrix/client/unstable/org.matrix.msc4140';
const _marker = 'a word only for this test';

/// Adds headers to the answers of [server].
final class _WithHeaders extends http.BaseClient {
  _WithHeaders(this.server);

  final FakeServer server;
  final headers = <String, String>{};

  /// The clock of the server, if it tells its time.
  DateTime? Function()? time;

  /// Where requests to schedule go instead.
  http.Client? other;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final answer =
        await (request.url.path.contains('/delayed_event/')
                ? other ?? server
                : server)
            .send(request);
    return http.StreamedResponse(
      answer.stream,
      answer.statusCode,
      request: request,
      isRedirect: answer.isRedirect,
      headers: {
        ...answer.headers,
        if (time?.call() case final time?) 'date': HttpDate.format(time),
        ...headers,
      },
    );
  }

  @override
  void close() => server.close();
}

/// With another letter in its middle.
String _changed(String text) {
  final middle = text.length ~/ 2;
  final other = text[middle] == 'A' ? 'B' : 'A';
  return text.replaceRange(middle, middle + 1, other);
}

void main() {
  late FakeServer server;
  late _WithHeaders line;
  late Storage storage;
  late MatrixAccount account;
  late MatrixClient client;
  late Room room;

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    line = _WithHeaders(server);
    storage = await Storage.temporary();
  });
  tearDown(() async {
    await account.close();
    storage.delete();
  });

  /// What the server says about itself. By default like Synapse.
  void offer({
    List<String> versions = const ['v1.17'],
    Map<String, Object?> flags = const {'org.matrix.msc4140': true},
    Map<String, Object?> capabilities = const {
      'org.matrix.msc4140.delayed_events': {
        'max_delay_ms': 7776000000,
        'max_scheduled': 100,
      },
    },
  }) {
    server.overrides['/_matrix/client/versions'] = (_) =>
        (200, {'versions': versions, 'unstable_features': flags});
    server.overrides['/capabilities'] = (_) =>
        (200, {'capabilities': capabilities});
  }

  /// Signed in, with one chat.
  Future<DelayedEventsApi> open({
    List<Map<String, Object?>> state = const [],
    Duration gap = Duration.zero,
    Duration patience = const Duration(minutes: 1),
    Duration timeout = const Duration(seconds: 35),
    DateTime Function() now = DateTime.now,
    Duration Function()? elapsed,
  }) async {
    account = await storage.openAccount(httpClient: line);
    await account.signInTo(server);
    await account.receiveChat(server, [text('first')], state: state);
    client = account.sdkClient! as MatrixClient;
    room = client.rooms.single;
    if (!server.overrides.containsKey('/_matrix/client/versions')) offer();
    final api = DelayedEventsApi(
      client,
      gap: gap,
      patience: patience,
      timeout: timeout,
      now: now,
      elapsed: elapsed,
    );
    addTearDown(api.close);
    return api;
  }

  Map<String, Object?> body([String text = _marker]) => {
    'msgtype': 'm.text',
    'body': text,
  };

  DateTime inOneHour() => DateTime.now().add(const Duration(hours: 1));

  Future<HandedOver> schedule(
    DelayedEventsApi api, {
    SealedMessage? message,
    DateTime? time,
    String transaction = 'once',
  }) async => api.schedule(
    room,
    message ?? await client.sealForLater(room, body()),
    transaction: transaction,
    time: time ?? inOneHour(),
  );

  Iterable<Call> scheduled() =>
      server.calls.where((c) => c.path.contains('/delayed_event/'));

  /// Everything that puts an event into a chat at once.
  Iterable<Call> sentAtOnce() =>
      server.calls.where((c) => c.path.contains('/send/'));

  void answerScheduling((int, Object) Function(Call call) answer) {
    server.overrides['$_unstable/rooms/'] = answer;
  }

  /// Has every request wait for its token until the result completes.
  Completer<void> slowToken() {
    final fresh = Completer<void>();
    ((client.httpClient as FixedTimeoutHttpClient).inner as FreshTokens).token =
        () async {
          await fresh.future;
          return client.bearerToken!;
        };
    return fresh;
  }

  Future<void> encryptNow() async {
    server.pushRoom(timeline: [encryption()]);
    await until(
      account.chatUpdates,
      () => account.chats,
      (chats) => chats.single.isEncrypted,
    );
  }

  Duration delayOf(Call call) =>
      Duration(milliseconds: call.body['delay_ms']! as int);

  void keepScheduled() =>
      answerScheduling((_) => (200, {'delay_id': 'delay one'}));

  group('what the server can do', () {
    const limits = {'max_delay_ms': 60000, 'max_scheduled': 3};
    const unstable = {'org.matrix.msc4140.delayed_events': limits};
    const stable = {'m.delayed_events': limits};
    const flag = {'org.matrix.msc4140': true};

    for (final (name, versions, flags, capabilities, isListed)
        in <
          (String, String, Map<String, Object?>, Map<String, Object?>, bool?)
        >[
          ('nothing', 'v1.17', {}, {}, null),
          ('limits without the flag', 'v1.17', {}, unstable, null),
          ('the flag without limits', 'v1.17', flag, {}, null),
          (
            'a flag that is off',
            'v1.17',
            {'org.matrix.msc4140': false},
            unstable,
            null,
          ),
          (
            'a flag that is a text',
            'v1.17',
            {'org.matrix.msc4140': 'true'},
            unstable,
            null,
          ),
          (
            'no time',
            'v1.17',
            flag,
            {
              'org.matrix.msc4140.delayed_events': {
                ...limits,
                'max_delay_ms': 0,
              },
            },
            null,
          ),
          (
            'no messages',
            'v1.17',
            flag,
            {
              'org.matrix.msc4140.delayed_events': {
                ...limits,
                'max_scheduled': 0,
              },
            },
            null,
          ),
          (
            'odd limits',
            'v1.17',
            flag,
            {
              'org.matrix.msc4140.delayed_events': {
                ...limits,
                'max_scheduled': '3',
              },
            },
            null,
          ),
          ('the unstable way', 'v1.17', flag, unstable, true),
          ('the specified way', 'v1.20', {}, stable, false),
          ('a later version', 'v1.21', {}, stable, false),
          ('an earlier version', 'v1.19', {}, stable, null),
          ('an odd version', 'v1.20.1x', {}, stable, null),
          (
            'the specified way by its flag',
            'v1.17',
            {'org.matrix.msc4140.stable': true},
            stable,
            false,
          ),
          ('both', 'v1.20', flag, {...stable, ...unstable}, true),
        ]) {
      test(name, () async {
        final api = await open();
        offer(
          versions: ['r0.6.1', versions],
          flags: flags,
          capabilities: capabilities,
        );
        final support = await api.support();
        if (isListed == null) {
          expect(support, isNull);
          await expectLater(
            schedule(api),
            failsBecause(RefusalReason.notSupported),
          );
          expect(scheduled(), isEmpty);
        } else {
          expect(support!.longest, const Duration(minutes: 1));
          expect(support.most, 3);
          expect(support.isListed, isListed);
        }
      });
    }
  });

  test('no more can wait than the list can hold', () async {
    offer(
      capabilities: {
        'org.matrix.msc4140.delayed_events': {
          'max_delay_ms': 60000,
          'max_scheduled': 1000,
        },
      },
    );
    expect((await (await open()).support())!.most, 200);
  });

  test('asks at the addresses of the specification', () async {
    offer(
      versions: ['v1.20'],
      flags: {},
      capabilities: {
        'm.delayed_events': {'max_delay_ms': 86400000, 'max_scheduled': 9},
      },
    );
    final api = await open();
    server.overrides['/rooms/'] = (_) => (200, {'delay_id': 'a/b'});
    server.overrides['/delayed_events/'] = (_) => (200, <String, Object?>{});
    expect((await schedule(api)).delayId, 'a/b');
    final id = (await schedule(api)).delayId!;
    expect(await api.cancel(id), isTrue);
    expect(await api.send(id), isTrue);
    await expectLater(api.find(id), failsWith(AccountFailure.unexpected));
    await expectLater(api.list(), failsBecause(RefusalReason.notSupported));
    final paths = [
      for (final call in server.calls)
        if (call.url.path.contains('delayed_event'))
          '${call.method} ${call.url.path}',
    ];
    final chat = Uri.encodeComponent(roomId);
    expect(paths.toSet(), {
      'PUT /_matrix/client/v3/rooms/$chat/delayed_event/m.room.message/once',
      'POST /_matrix/client/v1/delayed_events/a%2Fb/cancel',
      'POST /_matrix/client/v1/delayed_events/a%2Fb/send',
      'GET /_matrix/client/v1/delayed_events/a%2Fb',
    });
  });

  group('gets no message sent by a server that', () {
    for (final (name, answer, failure) in [
      (
        'does not know the address',
        (404, {'errcode': 'M_UNRECOGNIZED'} as Object),
        failsBecause(RefusalReason.notSupported),
      ),
      (
        'does not know the method',
        (405, {'errcode': 'M_UNRECOGNIZED'} as Object),
        failsBecause(RefusalReason.notSupported),
      ),
      (
        'stands behind something else',
        (404, '<html>' as Object),
        failsBecause(RefusalReason.notSupported),
      ),
      (
        'says yes to everything',
        (200, <String, Object?>{} as Object),
        failsWith(AccountFailure.unexpected),
      ),
      (
        'gives an odd ID',
        (200, {'delay_id': 7} as Object),
        failsWith(AccountFailure.unexpected),
      ),
      (
        'has switched it off',
        (403, {'errcode': 'M_FORBIDDEN'} as Object),
        failsBecause(RefusalReason.notAllowed),
      ),
      (
        'finds the time too far away',
        (400, {'errcode': 'M_DELAY_TOO_LARGE'} as Object),
        failsBecause(RefusalReason.invalidInput),
      ),
      (
        'has a fault',
        (502, 'no' as Object),
        failsWith(AccountFailure.unreachable),
      ),
    ]) {
      test(name, () async {
        final api = await open(state: [encryption()]);
        answerScheduling((_) => answer);
        await expectLater(schedule(api), failure);
        expect(scheduled(), hasLength(1));
        expect(sentAtOnce(), isEmpty);
        expect(jsonEncode(scheduled().single.body), isNot(contains(_marker)));
      });
    }

    test('ignores the time, which is told', () async {
      final api = await open();
      answerScheduling((_) => (200, {'event_id': r'$sent'}));
      expect(await schedule(api), (delayId: null, sentAs: r'$sent', off: null));
    });
  });

  group('leaves this device', () {
    test('encrypted where the chat is, with what it answers', () async {
      final api = await open(state: [encryption()]);
      keepScheduled();
      final relation = {
        'rel_type': 'm.thread',
        'event_id': r'$root',
        'm.in_reply_to': {'event_id': r'$answered'},
      };
      final content = {...body(), 'm.relates_to': relation};
      final sealed = await client.sealForLater(room, content);
      expect(await schedule(api, message: sealed), (
        delayId: 'delay one',
        sentAs: null,
        off: null,
      ));
      final call = scheduled().single;
      expect(call.path, contains('/delayed_event/m.room.encrypted/'));
      expect(call.body.keys, unorderedEquals(['delay_ms', 'content']));
      final sent = call.body['content']! as Map<String, Object?>;
      expect(sent['m.relates_to'], relation);
      expect(sent['ciphertext'], isA<String>());
      expect(
        server.calls.map((c) => '${c.url} ${c.body}'),
        everyElement(isNot(contains(_marker))),
      );
      // It was not changed on the way.
      expect(content['m.relates_to'], relation);
    });

    test('readable only in a chat without encryption', () async {
      final api = await open();
      keepScheduled();
      await schedule(api);
      expect(scheduled().single.path, contains('/m.room.message/'));
      expect('${scheduled().single.body}', contains(_marker));
    });

    test('never readable once the chat was encrypted', () async {
      final api = await open();
      keepScheduled();
      final plain = await client.sealForLater(room, body());
      await encryptNow();
      await expectLater(
        schedule(api, message: plain),
        failsWith(AccountFailure.refused),
      );
      // Not either if the SDK believes the server that it is not any more.
      server
        ..pushLeave()
        ..pushRoom(
          state: [
            event('m.room.create', {}, stateKey: ''),
            member(userId),
          ],
          timeline: [text('no longer encrypted')],
        );
      await account.chatUpdates.firstWhere(
        (_) => client.rooms.isNotEmpty && !client.rooms.single.encrypted,
      );
      room = client.rooms.single;
      await expectLater(
        client.sealForLater(room, body()),
        failsWith(AccountFailure.refused),
      );
      for (final content in [
        {...body(), 'algorithm': 'm.megolm.v1.aes-sha2', 'ciphertext': 'x'},
        body(),
        {'algorithm': 'm.megolm.v1.aes-sha2'},
      ]) {
        await expectLater(
          schedule(api, message: (type: 'm.room.encrypted', content: content)),
          failsWith(AccountFailure.refused),
        );
      }
      expect(scheduled(), isEmpty);
    });

    test('not if it is longer than what can go out at once', () async {
      final api = await open(state: [encryption()]);
      keepScheduled();
      await schedule(
        api,
        message: await client.sealForLater(room, body('x' * 44000)),
      );
      expect(scheduled(), hasLength(1));
      for (final text in ['x' * 45000, '\u20ac' * 15000]) {
        await expectLater(
          client.sealForLater(room, body(text)),
          failsBecause(RefusalReason.tooLong),
        );
      }
      final kept = (
        type: EventTypes.Encrypted,
        content: {
          'algorithm': AlgorithmTypes.megolmV1AesSha2,
          'ciphertext': 'x' * 60000,
        },
      );
      await expectLater(
        schedule(api, message: kept),
        failsBecause(RefusalReason.tooLong),
      );
      expect(scheduled(), hasLength(1));
    });

    test('with the ID that the server gave to what it answers', () async {
      await open(state: [encryption()]);
      Future<(Object?, Object?)> answered(String id) async {
        final sealed = await quietly(
          () => client.sealForLater(room, {
            ...body(),
            'm.relates_to': {
              'rel_type': 'm.thread',
              'event_id': r'$root',
              'm.in_reply_to': {'event_id': id},
            },
          }),
        );
        final relation = sealed.content['m.relates_to']! as Map;
        return (relation['m.in_reply_to'], relation['is_falling_back']);
      }

      await client.post(room, body('one'), id: 'sent');
      while (await client.sentIdOf(room, 'sent') == null) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect('${await answered('sent')}', r'({event_id: $sent}, null)');
      server.overrides['/rooms/'] = (_) => (502, 'no');
      await client.post(room, body('two'), id: 'unsent');
      await expectLater(answered('unsent'), failsWith(AccountFailure.refused));
      // As every message of a thread that answers nothing.
      expect('${await answered('taken back')}', r'({event_id: $root}, true)');
    });

    test('with its file, in a chat without encryption', () async {
      final api = await open();
      keepScheduled();
      await client.files.store.add(
        (chatId: roomId, messageId: 'local', part: AttachmentPart.full),
        Stream.value(utf8.encode('invented')),
        isUnsent: true,
      );
      final sealed = await client.sealForLater(room, {
        'msgtype': 'm.file',
        'body': 'x.txt',
        'filename': 'x.txt',
        'info': {'mimetype': 'text/plain', 'size': 8},
        waitingFiles: 'local',
      });
      await schedule(api, message: sealed);
      final sent = scheduled().single.body['content']! as Map<String, Object?>;
      expect(utf8.decode(server.files[sent['url']]!), 'invented');
      expect(sent, isNot(contains(waitingFiles)));
    });

    test('not as an edit or a reaction', () async {
      await open(state: [encryption()]);
      for (final type in ['m.replace', 'm.annotation']) {
        await expectLater(
          client.sealForLater(room, {
            ...body(),
            'm.relates_to': {'rel_type': type, 'event_id': r'$other'},
          }),
          failsWith(AccountFailure.refused),
        );
      }
    });

    test('not after a changed identity, also while it waits', () async {
      final master = PkSigning();
      server.overrides['/keys/query'] = (_) => (
        200,
        {
          'device_keys': <String, Object?>{},
          'master_keys': {
            bob: crossSigningKey(bob, master, ['master']),
          },
        },
      );
      final api = await open(state: [encryption(), member(bob)]);
      while (client.userDeviceKeys[bob]?.masterKey == null ||
          client.trust.identityOf(bob) == null) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      answerScheduling(
        (_) => (429, {'errcode': 'M_LIMIT_EXCEEDED', 'retry_after_ms': 300}),
      );
      final waiting = schedule(api);
      while (scheduled().isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await client.trust.confirm(bob, 'the one before');
      await expectLater(waiting, failsWith(AccountFailure.identityChanged));
      expect(scheduled(), hasLength(1));
      await expectLater(
        client.sealForLater(room, body()),
        failsWith(AccountFailure.identityChanged),
      );
    });
  });

  group('a token that takes long', () {
    // Known from the request before, so only the one to schedule waits.
    setUp(() => line.time = DateTime.now);

    test('lets nothing out that may not go any more', () async {
      final api = await open();
      keepScheduled();
      await api.support();
      final fresh = slowToken();
      final failed = expectLater(
        schedule(api),
        failsWith(AccountFailure.refused),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      // The sync waits for the same token.
      await client.trust.rememberEncryptedRoom(room.id);
      fresh.complete();
      await failed;
      expect(scheduled(), isEmpty);
    });

    test('does not make a message late', () async {
      final api = await open();
      keepScheduled();
      await api.support();
      final due = inOneHour();
      final fresh = slowToken();
      final waiting = schedule(api, time: due);
      await Future<void>.delayed(const Duration(seconds: 2));
      fresh.complete();
      await waiting;
      expect(
        delayOf(scheduled().single),
        // The server tells its time up to a second too early.
        lessThanOrEqualTo(const Duration(minutes: 59, seconds: 59)),
      );
    });

    for (final (name, timeout, failure) in [
      ('the user has locked', null, AccountFailure.wrongState),
      (
        'it was reported as failed',
        const Duration(milliseconds: 300),
        AccountFailure.unreachable,
      ),
    ]) {
      test('sends nothing after $name', () async {
        final api = await open(timeout: timeout ?? const Duration(seconds: 35));
        keepScheduled();
        await api.support();
        final fresh = slowToken();
        final failed = expectLater(schedule(api), failsWith(failure));
        final later = expectLater(api.cancel('one'), failsWith(failure));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        if (timeout == null) api.close();
        await failed;
        await later;
        fresh.complete();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(scheduled(), isEmpty);
        expect(server.calls.where((c) => c.path.endsWith('/cancel')), isEmpty);
      });
    }
  });

  test('an open request ends with the lock, and may have arrived', () async {
    final api = await open();
    final never = Completer<(int, Object)>();
    server.overrides['$_unstable/rooms/'] = (_) => never.future;
    final failed = expectLater(
      schedule(api),
      failsWith(AccountFailure.unreachable),
    );
    while (scheduled().isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    api.close();
    await failed;
  });

  test('over a real line the body leaves last, or not at all', () async {
    final real = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => real.close(force: true));
    final heard = <String>[];
    real.listen((request) async {
      try {
        final text = await utf8.decodeStream(request);
        expect(request.contentLength, text.length);
        heard.add(text);
        request.response.write('{"delay_id": "one"}');
        await request.response.close();
      } on Exception {
        heard.add('broken off');
      }
    });
    final api = await open();
    await api.support();
    // flutter_test answers all requests itself, except in here.
    final direct = HttpOverrides.runWithHttpOverrides(
      () => IOClient(HttpClient()),
      _RealNetwork(),
    );
    addTearDown(direct.close);
    line.other = _To(direct, real.port);
    expect((await schedule(api)).delayId, 'one');
    expect(heard, hasLength(1));
    expect(
      (jsonDecode(heard.single) as Map<String, Object?>)['content'],
      body(),
    );
    // The chat is encrypted once the address was looked up.
    final plain = await client.sealForLater(room, body());
    line.other = _To(
      direct,
      real.port,
      onSend: () => unawaited(client.trust.rememberEncryptedRoom(room.id)),
    );
    await expectLater(
      schedule(api, message: plain),
      failsWith(AccountFailure.refused),
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(heard.skip(1), everyElement('broken off'));
    expect(client.isEncrypted(room), isTrue);
  });

  group('a server that asks to wait', () {
    test('is asked again with the same request', () async {
      final api = await open(state: [encryption()]);
      var tries = 0;
      answerScheduling(
        (_) => ++tries < 3
            ? (429, {'errcode': 'M_LIMIT_EXCEEDED', 'retry_after_ms': 200})
            : (200, {'delay_id': 'delay one'}),
      );
      final watch = Stopwatch()..start();
      final due = inOneHour();
      expect((await schedule(api, time: due)).delayId, 'delay one');
      expect(watch.elapsedMilliseconds, greaterThanOrEqualTo(400));
      expect(scheduled().map((c) => c.path).toSet(), hasLength(1));
      expect({
        for (final call in scheduled()) '${call.body['content']}',
      }, hasLength(1));
      // The time stays, so what is left of it gets less.
      final delays = [
        for (final call in scheduled()) call.body['delay_ms']! as int,
      ];
      expect(delays.first - delays.last, greaterThanOrEqualTo(400));
    });

    test('says it in a header', () async {
      final api = await open();
      line.headers['retry-after'] = '1';
      answerScheduling(
        (_) => scheduled().length < 2
            ? (429, 'slow down')
            : (200, {'delay_id': 'delay one'}),
      );
      final watch = Stopwatch()..start();
      await schedule(api);
      expect(watch.elapsedMilliseconds, inInclusiveRange(1000, 4000));
    });

    test('about itself is asked again as well', () async {
      final api = await open();
      keepScheduled();
      server.overrides['$_unstable/delayed_events'] = (_) =>
          (200, {'delayed_events': <Object?>[]});
      final asked = <String>[];
      for (final path in ['/_matrix/client/versions', '/capabilities']) {
        final right = server.overrides[path]!;
        var tries = 0;
        server.overrides[path] = (call) {
          asked.add(path.split('/').last);
          return (++tries).isOdd
              ? (429, {'errcode': 'M_LIMIT_EXCEEDED', 'retry_after_ms': 100})
              : right(call);
        };
      }
      const once = ['versions', 'versions', 'capabilities', 'capabilities'];
      // The first one that asks, whichever it is.
      expect((await api.list()).isComplete, isTrue);
      expect(asked, once);
      asked.clear();
      await Future.wait([api.support(), api.support()]);
      expect(asked, [...once, ...once], reason: 'one after the other');
    });

    test('gets nothing more after the lock', () async {
      final api = await open(state: [encryption()]);
      answerScheduling(
        (_) => (429, {'errcode': 'M_LIMIT_EXCEEDED', 'retry_after_ms': 300}),
      );
      final waiting = schedule(api);
      final failed = expectLater(waiting, failsWith(AccountFailure.wrongState));
      while (scheduled().isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      final sealed = (
        type: EventTypes.Encrypted,
        content: scheduled().single.body['content']! as Map<String, Object?>,
      );
      await account.close();
      await failed;
      await expectLater(
        schedule(api, message: sealed),
        failsWith(AccountFailure.wrongState),
      );
      expect(scheduled(), hasLength(1));
    });

    test('for too long is not asked again', () async {
      final api = await open();
      // Synapse, when as many wait as it allows.
      answerScheduling(
        (_) =>
            (429, {'errcode': 'M_LIMIT_EXCEEDED', 'retry_after_ms': 86400000}),
      );
      await expectLater(
        schedule(api),
        failsWith(AccountFailure.tooManyAttempts),
      );
      expect(scheduled(), hasLength(1));
    });
  });

  test('one request goes out at a time, with a pause between', () async {
    const gap = Duration(milliseconds: 300);
    final api = await open(gap: gap);
    final watch = Stopwatch()..start();
    final begun = <int>[], ended = <int>[];
    server.overrides['$_unstable/delayed_events'] = (call) async {
      begun.add(watch.elapsedMilliseconds);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      ended.add(watch.elapsedMilliseconds);
      return call.path.endsWith('/delayed_events')
          ? (200, {'delayed_events': <Object?>[]})
          : call.method == 'GET'
          ? (404, {'errcode': 'M_NOT_FOUND'})
          : (200, <String, Object?>{});
    };
    await Future.wait([
      api.list(),
      api.cancel('one'),
      api.send('two'),
      api.find('three'),
    ]);
    expect(
      [
        for (final call in server.calls)
          if (call.path.startsWith(_unstable)) call.path.split('/').last,
      ],
      ['delayed_events', 'cancel', 'send', 'three'],
    );
    for (var i = 1; i < begun.length; i++) {
      expect(begun[i] - ended[i - 1], greaterThanOrEqualTo(295));
    }
  });

  group('the time', () {
    final ten = DateTime.utc(2027, 3, 1, 10);
    // How long the test runs, how long the device slept, how far its clock is
    // off, and how far the one of the server was set.
    late Duration passed, slept, wrong, moved;
    DateTime device() => ten.add(passed + slept + wrong);
    setUp(() {
      passed = slept = wrong = moved = Duration.zero;
      line.time = () => ten.add(passed + slept + moved);
    });

    Future<DelayedEventsApi> openWithClocks() async {
      final api = await open(now: device, elapsed: () => passed);
      keepScheduled();
      return api;
    }

    const hour = Duration(hours: 1), minute = Duration(minutes: 1);
    final noon = ten.add(hour * 2);

    test('is counted by the clock of the server', () async {
      wrong = -const Duration(minutes: 12);
      final api = await openWithClocks();
      expect(api.clockError, isNull);
      await schedule(api, time: noon);
      expect(api.clockError, -wrong);
      expect(delayOf(scheduled().single), hour * 2);
      // Not a time: the one from before counts.
      line.headers['date'] = 'yesterday';
      await api.support();
      expect(api.clockError, -wrong);
    });

    for (final (name, before, after) in [
      ('put right after it was slow', -hour, Duration.zero),
      ('put right after it was fast', hour, Duration.zero),
      ('set wrong', Duration.zero, hour),
    ]) {
      test('is right after the clock here was $name', () async {
        wrong = before;
        final api = await openWithClocks();
        await api.support();
        expect(api.clockError, -before);
        passed = const Duration(seconds: 10);
        wrong = after;
        expect(api.clockError, isNull);
        await schedule(api, time: noon);
        expect(delayOf(scheduled().single), hour * 2 - passed);
        expect(api.clockError, -after);
      });
    }

    test('is right after the device slept', () async {
      final api = await openWithClocks();
      await api.support();
      slept = hour;
      await schedule(api, time: noon);
      expect(delayOf(scheduled().single), hour);
    });

    test('is right when the device sleeps while a request waits', () async {
      final api = await openWithClocks();
      await api.support();
      final sealed = await client.sealForLater(room, body());
      final fresh = slowToken();
      final waiting = schedule(api, message: sealed, time: noon);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      slept = hour;
      fresh.complete();
      expect((await waiting).off, Duration.zero);
      expect(delayOf(scheduled().single), hour);
    });

    test('is asked again only after a minute', () async {
      final api = await openWithClocks();
      await api.support();
      int asked() => server.called('/capabilities').length;
      final before = asked();
      passed = minute;
      await schedule(api, time: noon);
      expect(asked(), before);
      // The server's clock was set as well.
      moved = hour;
      passed = minute * 3;
      await schedule(api, time: noon);
      expect(asked(), before + 1);
      expect(delayOf(scheduled().last), hour - passed);
    });

    test('is compared with the one in the answer', () async {
      final api = await openWithClocks();
      Future<Duration?> offAfter(Duration change) async {
        moved = Duration.zero;
        await api.support();
        answerScheduling((_) {
          moved = change;
          return (200, {'delay_id': 'delay one'});
        });
        return (await schedule(api, time: noon)).off;
      }

      const second = Duration(seconds: 1);
      expect(await offAfter(second * 2), Duration.zero);
      expect(await offAfter(-second * 2), Duration.zero);
      expect(await offAfter(hour), hour);
      expect(await offAfter(-hour), -hour);
      // An answer that takes long is not late.
      moved = Duration.zero;
      await api.support();
      answerScheduling((_) {
        passed += second * 20;
        return (200, {'delay_id': 'delay one'});
      });
      expect((await schedule(api, time: noon)).off, Duration.zero);
    });

    test('is the one here if the server tells none', () async {
      line.time = null;
      wrong = hour;
      final api = await openWithClocks();
      expect((await schedule(api, time: noon)).off, isNull);
      expect(delayOf(scheduled().single), hour);
      expect(api.clockError, isNull);
    });

    test('that has passed is told apart, also after no answer', () async {
      final api = await openWithClocks();
      final sealed = await client.sealForLater(room, body());
      answerScheduling((_) => (502, 'no'));
      Future<HandedOver> again() => schedule(api, message: sealed, time: noon);
      await expectLater(again(), failsWith(AccountFailure.unreachable));
      passed = hour * 3;
      await expectLater(again(), failsBecause(RefusalReason.timePassed));
      expect(scheduled(), hasLength(1));
    });

    test('has to lie ahead', () async {
      final api = await openWithClocks();
      await expectLater(
        schedule(api, time: ten.subtract(minute)),
        failsBecause(RefusalReason.timePassed),
      );
      expect(scheduled(), isEmpty);
    });
  });

  group('the list', () {
    Map<String, Object?> entry(
      Object? id, {
      Object? type = 'm.room.message',
      Object? content = const {'body': 'x'},
      Object? delay = 1000,
      Object? since = 5000,
      Object? room = roomId,
      Map<String, Object?> more = const {},
    }) => {
      'delay_id': id,
      'room_id': room,
      'type': type,
      'delay_ms': delay,
      'delayed_since_ts': since,
      'content': content,
      ...more,
    };

    Future<WaitingList> listOf(Object? entries) async {
      final api = await open();
      server.overrides['$_unstable/delayed_events'] = (_) =>
          (200, {'delayed_events': entries});
      return api.list();
    }

    test('has the next one first and knows what is no message', () async {
      final (:events, :isComplete) = await listOf([
        entry('late', delay: 9000),
        entry('early'),
        entry('call', type: 'm.call.member', more: {'state_key': ''}),
        entry('odd', more: {'state_key': ''}),
        {
          'delay_id': 'before',
          'room_id': roomId,
          'type': 'm.room.encrypted',
          'delay': 10,
          'running_since': 20,
          'content': <String, Object?>{},
        },
      ]);
      expect(isComplete, isTrue);
      expect(events.map((e) => e.id), [
        'before',
        'early',
        'call',
        'odd',
        'late',
      ]);
      expect(events.map((e) => e.isMessage), [true, true, false, false, true]);
      expect(events.first.time.millisecondsSinceEpoch, 30);
      expect(events.first.end, isNull);
    });

    test('leaves out what cannot be, and shortens', () async {
      final (:events, :isComplete) = await listOf([
        entry(null),
        entry(''),
        entry('..'),
        entry('x' * 256),
        entry('no chat', room: 3),
        entry('no type', type: null),
        entry('before', delay: -1),
        entry('text', delay: '1000'),
        entry('part', delay: 0.5),
        entry('never', delay: 8640000000000000),
        'nothing',
        entry('twice'),
        entry('twice', delay: 1),
        entry('large', content: {'body': 'x' * 70000}),
        entry('no content', content: 'x'),
      ]);
      expect(events, hasLength(3));
      expect(isComplete, isFalse);
      expect(events.take(3).map((e) => e.id), ['twice', 'large', 'no content']);
      expect(events.take(3).map((e) => e.content), [
        {'body': 'x'},
        null,
        null,
      ]);
    });

    test('says when it is cut, and keeps the next ones', () async {
      final api = await open();
      for (final (count, isWhole) in [
        (200, true),
        (201, false),
        (300, false),
      ]) {
        server.overrides['$_unstable/delayed_events'] = (_) => (
          200,
          {
            'delayed_events': [
              for (var i = count; i > 0; i--) entry('id $i', delay: i),
            ],
          },
        );
        final list = await api.list();
        expect(list.isComplete, isWhole);
        expect(list.events, hasLength(200));
        expect(list.events.first.id, 'id 1');
        expect(list.events.last.id, 'id 200');
      }
    });

    test('is refused as a whole if it is none', () async {
      await expectLater(listOf('none'), failsWith(AccountFailure.unexpected));
    });
  });

  test('an answer without an end is given up', () async {
    final api = await open();
    server.overrides['$_unstable/delayed_events'] = (_) =>
        (200, Stream.periodic(Duration.zero, (_) => List.filled(100000, 32)));
    await expectLater(api.find('one'), failsWith(AccountFailure.unexpected));
  });

  test('tells how one has ended, where the server remembers it', () async {
    final api = await open();
    Map<String, Object?>? end;
    server.overrides['$_unstable/delayed_events/'] = (call) => (
      200,
      {
        'delay_id': 'one',
        'room_id': roomId,
        'type': 'm.room.message',
        'delay_ms': 1,
        'delayed_since_ts': 1,
        'content': <String, Object?>{},
        'finalised': ?end,
      },
    );
    expect((await api.find('one'))!.end, isNull);
    end = {'finalised_ts': 2, 'event_id': r'$sent'};
    expect((await api.find('one'))!.end, (sentAs: r'$sent', refusal: null));
    end = {'finalised_ts': 2};
    expect((await api.find('one'))!.end, (sentAs: null, refusal: null));
    end = {
      'error': {'errcode': 'M_FORBIDDEN'},
    };
    expect((await api.find('one'))!.end, (
      sentAs: null,
      refusal: (reason: RefusalReason.notAllowed),
    ));
    end = {
      'error': {'odd': 1},
    };
    expect((await api.find('one'))!.end!.refusal, (reason: null));
    // Something else than what was asked for.
    await expectLater(api.find('two'), failsWith(AccountFailure.unexpected));
  });

  test('says when one does not wait any more', () async {
    final api = await open();
    var answer = (404, {'errcode': 'M_NOT_FOUND'} as Object);
    server.overrides['$_unstable/delayed_events/'] = (_) => answer;
    expect(await api.cancel('one'), isFalse);
    expect(await api.send('one'), isFalse);
    expect(await api.find('one'), isNull);
    answer = (409, {'errcode': 'M_UNKNOWN'});
    expect(await api.cancel('one'), isFalse);
    answer = (403, {'errcode': 'M_FORBIDDEN'});
    await expectLater(api.send('one'), failsBecause(RefusalReason.notAllowed));
    final asked = server.calls.length;
    await expectLater(
      api.cancel('..'),
      failsBecause(RefusalReason.invalidInput),
    );
    expect(server.calls, hasLength(asked));
    api.close();
    await expectLater(api.cancel('one'), failsWith(AccountFailure.wrongState));
  });

  group('what waits', () {
    DelayedEvent waiting(
      Map<String, Object?>? content, {
      String type = 'm.room.encrypted',
      String chat = roomId,
    }) => DelayedEvent(
      id: 'one',
      roomId: chat,
      type: type,
      time: DateTime.now(),
      content: content,
    );

    test('can be read any number of times, and once it was sent', () async {
      final api = await open(state: [encryption()]);
      final sealed = await client.sealForLater(room, {
        ...body(),
        'm.relates_to': {
          'm.in_reply_to': {'event_id': r'$answered'},
        },
      });
      for (var i = 0; i < 10; i++) {
        final read = (await api.read(waiting(sealed.content)))!;
        expect(read.protection, Protection.confirmed);
        expect(read.content['body'], _marker);
        expect(read.content['m.relates_to'], isNotNull);
      }
      final timeline = await account.openTimeline(roomId);
      server.pushRoom(timeline: [event(sealed.type, sealed.content)]);
      final message = await timeline.message(_marker, Delivery.sent);
      expect(message.protection, Protection.confirmed);
      // The server shows it as waiting all the same.
      expect(await api.read(waiting(sealed.content)), isNull);
    });

    test('is not believed from others, elsewhere or damaged', () async {
      final api = await open(state: [encryption()]);
      final sealed = await client.sealForLater(room, body());
      final keys = client.encryption!.keyManager;
      final session = keys.getOutboundGroupSession(room.id)!;
      final own = sealed.content;
      final ciphertext = own['ciphertext']! as String;
      final stranger = FakeDevice(userId, 'STRANGER');
      final foreign = stranger.shareSession(server);
      while (await keys.loadInboundGroupSession(room.id, foreign.id) == null) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      Map<String, Object?> hidden(SharedSession session, String type) =>
          session.hide(type, body(), sender: userId)['content']!
              as Map<String, Object?>;
      for (final (name, event) in [
        ('without content', waiting(null)),
        (
          'in a chat that is not here',
          waiting(own, chat: '!other:example.test'),
        ),
        ('of another kind', waiting(own, type: 'm.reaction')),
        ('damaged', waiting({...own, 'ciphertext': _changed(ciphertext)})),
        ('cut', waiting({...own, 'ciphertext': ciphertext.substring(0, 40)})),
        ('another way', waiting({...own, 'algorithm': 'invented'})),
        ('no key', waiting({...own, 'session_id': 'unknown'})),
        ('odd', waiting({...own, 'session_id': 1})),
        ('unconfirmed', waiting(hidden(foreign, 'm.room.message'))),
      ]) {
        expect(await api.read(event), isNull, reason: name);
      }
      // The function of the SDK gives the key up for damage like this.
      expect(
        keys.getOutboundGroupSession(room.id)?.outboundGroupSession?.sessionId,
        session.outboundGroupSession!.sessionId,
      );
      expect(await api.read(waiting(own)), isNotNull);
    });

    test('says when its key came from the backup', () async {
      final api = await open(state: [encryption()]);
      final session = FakeDevice(userId, 'PHONE').newSession();
      await client.encryption!.keyManager.setInboundGroupSession(
        room.id,
        session.id,
        'invented',
        {
          'algorithm': AlgorithmTypes.megolmV1AesSha2,
          'session_key': session.exported,
        },
        forwarded: true,
      );
      Map<String, Object?> hide(String type) =>
          session.hide(type, body(), sender: userId)['content']!
              as Map<String, Object?>;
      final read = (await api.read(waiting(hide('m.room.message'))))!;
      expect(read.protection, Protection.restored);
      expect(await api.read(waiting(hide('m.room.redaction'))), isNull);
    });

    test('is not protected in a chat without encryption', () async {
      final api = await open();
      final read = await api.read(waiting(body(), type: 'm.room.message'));
      expect(read!.protection, Protection.none);
      expect(read.content, body());
    });
  });

  test('only own messages say that they were scheduled', () async {
    await open();
    Map<String, Object?> marked(
      String body,
      Object? id, {
      String name = 'org.matrix.msc4140.delay_id',
      String sender = userId,
    }) => {
      ...text(body, sender: sender),
      'unsigned': {name: id, 'odd': 1},
    };
    final events = [
      marked('unstable', 'one'),
      marked('stable', 'two', name: 'delay_id'),
      marked('foreign', 'three', sender: bob),
      marked('long', 'x' * 256),
      marked('number', 4),
    ];
    server.overrides['/rooms/'] = (_) => (200, {'start': 'x', 'chunk': events});
    final page = await client.getRoomEvents(room.id, Direction.b);
    expect(page.chunk.map(delayIdOf), ['one', 'two', null, null, null]);
    expect(
      page.chunk.map((e) => e.unsigned!.keys),
      everyElement(isNot(contains('odd'))),
    );
    server.overrides.remove('/rooms/');

    server.pushRoom(timeline: events);
    final timeline = await account.openTimeline(roomId);
    await timeline.message('number', Delivery.sent);
    final stored = await client.store.getEventList(room);
    expect(
      {for (final event in stored) event.body: delayIdOf(event)},
      {
        'first': null,
        'unstable': 'one',
        'stable': 'two',
        'foreign': null,
        'long': null,
        'number': null,
      },
    );
  });
}

final class _RealNetwork extends HttpOverrides {}

/// The same requests to a server on [port].
final class _To extends http.BaseClient {
  _To(this.inner, this.port, {this.onSend});

  final http.Client inner;
  final int port;

  /// While the line is opened.
  final void Function()? onSend;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final answer = inner.send(_Moved(request, port));
    onSend?.call();
    return answer;
  }
}

final class _Moved extends http.BaseRequest with http.Abortable {
  _Moved(this.request, int port)
    : super(
        request.method,
        request.url.replace(scheme: 'http', host: '127.0.0.1', port: port),
      ) {
    headers.addAll(request.headers);
    contentLength = request.contentLength;
  }

  final http.BaseRequest request;

  @override
  Future<void>? get abortTrigger => (request as http.Abortable).abortTrigger;

  @override
  http.ByteStream finalize() {
    super.finalize();
    return request.finalize();
  }
}
