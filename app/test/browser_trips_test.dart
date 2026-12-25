// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';

import 'package:app/src/browser/browser_trips.dart';
import 'package:app/src/browser/loopback_gate.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_browser.dart';

const _texts = ReturnPage(
  title: 'Back <to> it',
  done: 'All & done',
  wrong: 'Not here',
);
final _page = Uri.parse('https://login.example.org/?state=one');

void main() {
  group('a trip', () {
    late FakeBrowser gate;
    late BrowserTrips trips;
    late int changes;

    setUp(() {
      gate = FakeBrowser();
      changes = 0;
      trips = BrowserTrips(gate)..addListener(() => changes++);
    });

    test('brings back the answer with its state, once', () async {
      expect(await trips.prepare(_texts), FakeBrowser.returnTo);
      // Nobody has said yet what they wait for.
      expect(gate.answer(state: 'one'), isFalse);
      await trips.open(_page, state: 'one');
      expect(gate.opened, [_page]);
      expect(trips.isUnderWay('one'), isTrue);
      expect(gate.answer(state: 'other'), isFalse);
      expect(changes, 0);
      expect(gate.answer(), isTrue);
      expect(changes, 1);
      expect(gate.answer(values: {'code': 'second'}), isFalse);
      expect(trips.take('other'), isNull);
      expect(trips.take('one')!.queryParameters['code'], 'invented');
      expect(trips.take('one'), isNull);
      expect(trips.isUnderWay('one'), isFalse);
    });

    test('ends the one before', () async {
      await trips.open(_page, state: 'one');
      expect(gate.answer(), isTrue);
      await trips.prepare(_texts);
      expect(trips.take('one'), isNull);
      await trips.open(_page, state: 'two');
      expect(gate.answer(state: 'one'), isFalse);
      expect(gate.answer(state: 'two'), isTrue);
    });

    test('can be cancelled at any point', () async {
      await trips.open(_page, state: 'one');
      await trips.cancel();
      expect(gate.closes, greaterThan(0));
      expect(gate.answer(state: 'one'), isFalse);
      expect(trips.resume('one'), isFalse);
      expect(trips.end, isNull);
      expect(changes, 0);
    });

    test('ends when the page is closed or no browser is there', () async {
      await trips.open(_page, state: 'one');
      gate.closePage();
      expect(trips.end, TripEnd.closed);
      gate.opens = false;
      await trips.open(_page, state: 'two');
      expect(trips.end, TripEnd.notOpened);
      expect(changes, 2);
      // Closed by itself after the answer.
      gate.opens = true;
      await trips.open(_page, state: 'three');
      gate
        ..answer(state: 'three')
        ..closePage();
      expect(trips.take('three'), isNotNull);
    });

    testWidgets('does not wait for ever, nor keep an answer', (tester) async {
      await trips.open(_page, state: 'one');
      await tester.pump(const Duration(minutes: 11));
      expect(trips.end, TripEnd.tooLate);
      expect(gate.answer(state: 'one'), isFalse);
      await trips.open(_page, state: 'two');
      expect(gate.answer(state: 'two'), isTrue);
      await tester.pump(const Duration(minutes: 11));
      expect(trips.take('two'), isNull);
    });

    testWidgets('leaves no way back open', (tester) async {
      await trips.prepare(_texts);
      expect(gate.isListening, isTrue);
      await tester.pump(const Duration(minutes: 11));
      expect(gate.isListening, isFalse);
    });

    test('goes on after a restart only where an answer can come', () async {
      expect(trips.resume('one'), isFalse);
      gate.answersAfterRestart = true;
      // The answer has started the program.
      expect(gate.answer(state: 'one'), isFalse);
      expect(trips.resume('one'), isTrue);
      expect(trips.take('one'), isNotNull);
      gate.answer(state: 'other');
      expect(trips.resume('two'), isTrue);
      expect(trips.take('two'), isNull);
      expect(gate.answer(state: 'two'), isTrue);
    });

    test('takes nothing that is odd', () async {
      await trips.open(_page, state: 'one');
      expect(gate.answer(values: {'code': 'x' * 9000}), isFalse);
      expect(gate.raw('x:/signed-in?state=one&state=one'), isFalse);
      expect(gate.raw('x:/signed-in?state=%FF'), isFalse);
      expect(gate.raw('x:/signed-in'), isFalse);
      expect(trips.isUnderWay('one'), isTrue);
    });
  });

  group('the way over this computer', () {
    late BrowserTrips trips;
    late List<Uri> opened;
    late HttpClient client;

    setUpAll(() {
      // Tests of Flutter otherwise answer every request themselves.
      HttpOverrides.global = null;
      client = HttpClient();
    });

    setUp(() {
      opened = [];
      trips = BrowserTrips(
        LoopbackGate((page) async {
          opened.add(page);
          return true;
        }),
      );
    });
    tearDown(() => trips.cancel());
    tearDownAll(() => client.close(force: true));

    Future<(int, String, HttpHeaders)> visit(
      Uri address, {
      String method = 'GET',
      String? host,
    }) async {
      final request = await client.openUrl(method, address);
      if (host != null) request.headers.set('host', host);
      final response = await request.close();
      return (
        response.statusCode,
        await utf8.decodeStream(response),
        response.headers,
      );
    }

    Uri answer(Uri back, String state) =>
        back.replace(queryParameters: {'code': 'invented', 'state': state});

    test('takes one answer and listens no longer', () async {
      final back = await trips.prepare(_texts);
      expect(back.scheme, 'http');
      expect(back.host, '127.0.0.1');
      expect(back.path, '/signed-in');
      await trips.open(_page, state: 'one');
      expect(opened, [_page]);

      final (status, text, headers) = await visit(answer(back, 'one'));
      expect(status, 200);
      expect(text, contains('All &amp; done'));
      expect(text, contains('Back &lt;to&gt; it'));
      expect(text, isNot(contains('<script')));
      expect(text, isNot(contains('invented')));
      expect(headers.value('cache-control'), 'no-store');
      expect(headers.value('referrer-policy'), 'no-referrer');
      expect(headers.value('content-security-policy'), contains("'none'"));
      expect(headers.value('server'), isNull);
      expect(trips.take('one')!.queryParameters['code'], 'invented');
      await expectLater(
        visit(answer(back, 'one')),
        throwsA(isA<SocketException>()),
      );
    });

    test('lets nothing else in, and goes on waiting', () async {
      final back = await trips.prepare(_texts);
      await trips.open(_page, state: 'one');
      for (final (address, method, host) in [
        (answer(back, 'other'), 'GET', null),
        (back.replace(path: '/'), 'GET', null),
        (back.replace(path: '/favicon.ico'), 'GET', null),
        (answer(back, 'one'), 'POST', null),
        (answer(back, 'one'), 'HEAD', null),
        (answer(back, 'one'), 'GET', 'evil.example:${back.port}'),
        (back.replace(query: 'state=%FF'), 'GET', null),
      ]) {
        final (status, text, _) = await visit(
          address,
          method: method,
          host: host,
        );
        expect(status, 404, reason: '$method $address $host');
        if (method != 'HEAD') expect(text, contains('Not here'));
      }
      expect(trips.isUnderWay('one'), isTrue);
      expect((await visit(answer(back, 'one'))).$1, 200);
    });

    test('does not open after its end', () async {
      final gate = LoopbackGate((_) async => true);
      final refused = expectLater(
        gate.prepare(_texts),
        throwsA(isA<HttpException>()),
      );
      await gate.close();
      await refused;
    });

    test('is closed to the network, and at once after a cancel', () async {
      final back = await trips.prepare(_texts);
      for (final interface in await NetworkInterface.list()) {
        for (final address in interface.addresses) {
          if (address.isLoopback || address.type != InternetAddressType.IPv4) {
            continue;
          }
          await expectLater(
            Socket.connect(
              address,
              back.port,
              timeout: const Duration(seconds: 2),
            ),
            throwsA(isA<SocketException>()),
            reason: 'reachable from outside',
          );
        }
      }
      await trips.cancel();
      await expectLater(
        Socket.connect('127.0.0.1', back.port),
        throwsA(isA<SocketException>()),
      );
    });
  });
}
