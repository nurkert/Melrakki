// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app/src/browser/browser_trips.dart';
import 'package:app/src/browser/loopback_gate.dart';
import 'package:app/src/browser/system_gate.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _texts = ReturnPage(title: '', done: '', wrong: '');
const _channel = MethodChannel('app/browser');
final _page = Uri.parse('https://login.example.org/?state=one');

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(_channel, null));

  test('each system has its own way', () {
    BrowserGate gate(String system) =>
        browserGateFor(system, (_) async => true);
    expect(gate('ios'), isA<SessionGate>());
    expect(gate('macos'), isA<SessionGate>());
    expect(gate('android'), isA<AppLinkGate>());
    expect(gate('linux'), isA<LoopbackGate>());
    expect(gate('windows'), isA<LoopbackGate>());
  });

  group('the window of the system', () {
    late List<MethodCall> calls;
    late Completer<String?> window;
    late BrowserTrips trips;

    setUp(() {
      calls = [];
      messenger.setMockMethodCallHandler(_channel, (call) {
        calls.add(call);
        return call.method == 'open'
            ? (window = Completer()).future
            : Future.value();
      });
      trips = BrowserTrips(SessionGate());
    });

    test('brings back the address it ends with', () async {
      final back = await trips.prepare(_texts);
      final opening = trips.open(_page, state: 'one');
      await pumpEventQueue();
      expect(calls.last.arguments, {'page': '$_page', 'scheme': back.scheme});
      window.complete('$back?code=invented&state=one');
      await opening;
      expect(trips.take('one')!.queryParameters['code'], 'invented');
    });

    test('says when somebody closes it', () async {
      final opening = trips.open(_page, state: 'one');
      await pumpEventQueue();
      window.complete(null);
      await opening;
      await pumpEventQueue();
      expect(trips.end, TripEnd.closed);
    });

    test('closes with a cancel, and its end is not that of the next', () async {
      final first = trips.open(_page, state: 'one');
      await pumpEventQueue();
      final old = window;
      await trips.cancel();
      expect(calls.last.method, 'close');
      final second = trips.open(_page, state: 'two');
      await pumpEventQueue();
      old.complete(null);
      await first;
      expect(trips.isUnderWay('two'), isTrue);
      window.complete(null);
      await second;
    });

    test('says when it cannot open', () async {
      messenger.setMockMethodCallHandler(
        _channel,
        (_) async => throw PlatformException(code: 'not opened'),
      );
      await trips.open(_page, state: 'one');
      expect(trips.end, TripEnd.notOpened);
      messenger.setMockMethodCallHandler(_channel, null);
      await trips.open(_page, state: 'one');
      expect(trips.end, TripEnd.notOpened);
    });
  });

  group('the links of Android', () {
    Future<void> link(Object? address) => messenger.handlePlatformMessage(
      _channel.name,
      const StandardMethodCodec().encodeMethodCall(MethodCall('open', address)),
      (_) {},
    );

    test('come back while the app is there', () async {
      final trips = BrowserTrips(AppLinkGate((_) async => true));
      final back = await trips.prepare(_texts);
      await trips.open(_page, state: 'one');
      await link('other:/signed-in?state=one');
      await link(7);
      expect(trips.take('one'), isNull);
      await link('$back?code=invented&state=one');
      expect(trips.take('one'), isNotNull);
    });

    test('can start the app again', () async {
      final back = await AppLinkGate((_) async => true).prepare(_texts);
      messenger.setMockMethodCallHandler(
        _channel,
        (call) async =>
            call.method == 'take' ? '$back?code=invented&state=one' : null,
      );
      final trips = BrowserTrips(AppLinkGate((_) async => true));
      await pumpEventQueue();
      expect(trips.resume('one'), isTrue);
      expect(trips.take('one'), isNotNull);
    });
  });
}
