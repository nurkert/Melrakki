// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The notices of Linux against a real bus with an invented service, over a
// socket as on a desktop.
@TestOn('mac-os || linux')
library;

import 'dart:async';
import 'dart:io';

import 'package:app/src/notices/linux_notices.dart';
import 'package:app/src/notices/system_notices.dart';
import 'package:app_core/app_core.dart';
import 'package:dbus/dbus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _evil = '<b>Hi</b> & <a href="https://evil.example">bank</a>';

/// `org.freedesktop.Notifications` or the portal, as an object on the bus.
final class _Service extends DBusObject {
  _Service(super.path, this.answer, {this.version = 2});

  DBusMethodResponse Function(DBusMethodCall call) answer;
  int version;
  final calls = <DBusMethodCall>[];

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    calls.add(call);
    return answer(call);
  }

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async =>
      DBusGetPropertyResponse(DBusUint32(version));

  List<String> get names => [for (final call in calls) call.name];
  DBusMethodCall get last => calls.last;
}

void main() {
  late Directory folder;
  late DBusServer server;
  late DBusAddress address;
  late DBusClient desktop;

  /// The test server does not check who somebody is, but macOS cannot say it.
  DBusClient connection() =>
      DBusClient(address, authClient: DBusAuthClient(uid: '0'));
  LinuxNotices? notices;
  final presented = <Object?>[];

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    folder = Directory.systemTemp.createTempSync('bus');
    server = DBusServer();
    address = await server.listenAddress(DBusAddress.unix(dir: folder));
    desktop = connection();
    presented.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('app/window'), (
          call,
        ) async {
          if (call.method == 'present') presented.add(call.arguments);
          return null;
        });
  });
  tearDown(() async {
    await notices?.close();
    notices = null;
    await desktop.close();
    await server.close();
    folder.deleteSync(recursive: true);
  });

  LinuxNotices connect({required bool isSandboxed}) => notices = LinuxNotices(
    connect: () => connection(),
    isSandboxed: isSandboxed,
  );

  Future<void> until(bool Function() condition) async {
    for (var i = 0; !condition(); i++) {
      if (i > 200) fail('waited too long');
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  const words = (title: 'Ben <i>', text: _evil, plain: '', kind: '');

  group('a desktop', () {
    const name = 'org.freedesktop.Notifications';
    const path = '/org/freedesktop/Notifications';
    late _Service service;
    var abilities = ['actions', 'body', 'body-markup'];
    Future<LinuxNotices> start() async {
      var next = 7;
      service = _Service(
        DBusObjectPath(path),
        (call) => DBusMethodSuccessResponse(switch (call.name) {
          'GetCapabilities' => [DBusArray.string(abilities)],
          'Notify' => [
            switch (call.values[1].asUint32()) {
              0 => DBusUint32(next++),
              final same => DBusUint32(same),
            },
          ],
          _ => [],
        }),
      );
      await desktop.requestName(name);
      await desktop.registerObject(service);
      return connect(isSandboxed: false);
    }

    Future<void> signal(String signal, List<DBusValue> values) =>
        desktop.emitSignal(
          path: DBusObjectPath(path),
          interface: name,
          name: signal,
          values: values,
        );

    test('gets no markup from outside', () async {
      final notices = await start();
      expect(await notices.permission(), NoticePermission.granted);
      expect(await notices.ask(), NoticePermission.granted);
      await notices.openSettings();
      await notices.show('a', words, NoticeAlert.loud);
      final values = service.last.values;
      expect(service.last.name, 'Notify');
      expect(service.last.signature, DBusSignature('susssasa{sv}i'));
      expect(values[2].asString(), PermanentIds.appId);
      expect(values[3].asString(), 'Ben <i>', reason: 'a title has none');
      expect(
        values[4].asString(),
        '&lt;b&gt;Hi&lt;/b&gt; &amp; '
        '&lt;a href="https://evil.example"&gt;bank&lt;/a&gt;',
      );
      final hints = values[6].asStringVariantDict();
      expect(hints['desktop-entry'], const DBusString(PermanentIds.appId));
      expect(hints['urgency'], const DBusByte(1));
      expect(hints, isNot(contains('suppress-sound')));
    });

    test('that reads no markup gets the text as it is', () async {
      abilities = ['body'];
      addTearDown(() => abilities = ['body', 'body-markup']);
      final notices = await start();
      await notices.show('a', words, NoticeAlert.quiet);
      expect(service.last.values[4].asString(), _evil);
      final hints = service.last.values[6].asStringVariantDict();
      expect(hints['urgency'], const DBusByte(0));
      expect(hints['suppress-sound'], const DBusBoolean(true));
    });

    test('replaces and withdraws by the number it gave', () async {
      final notices = await start();
      await notices.withdrawAll();
      expect(service.calls, isEmpty, reason: 'nobody was asked for anything');
      // Not awaited one by one: they keep their order.
      unawaited(notices.show('a', words, NoticeAlert.loud));
      unawaited(notices.show('b', words, NoticeAlert.loud));
      unawaited(notices.show('a', words, NoticeAlert.update));
      unawaited(notices.withdraw('a'));
      await notices.withdraw('a');
      expect(service.names, [
        'GetCapabilities',
        'Notify',
        'Notify',
        'Notify',
        'CloseNotification',
      ]);
      expect(service.calls[3].values[1], const DBusUint32(7));
      expect(service.last.values, [const DBusUint32(7)]);
      await notices.withdrawAll();
      expect(service.last.values, [const DBusUint32(8)]);
    });

    test('hands over a click with the right to come to the front', () async {
      final notices = await start();
      await notices.show('a', words, NoticeAlert.loud);
      await signal('ActionInvoked', [
        const DBusUint32(99),
        const DBusString('default'),
      ]);
      await signal('ActivationToken', [
        const DBusUint32(7),
        const DBusString('token'),
      ]);
      await signal('ActionInvoked', [
        const DBusUint32(7),
        const DBusString('default'),
      ]);
      await until(() => notices.opened.value != null);
      expect(notices.take(), 'a');
      expect(presented, ['token']);
    });

    test('believes only the service', () async {
      final notices = await start();
      await notices.show('a', words, NoticeAlert.loud);
      final other = connection();
      addTearDown(other.close);
      await other.emitSignal(
        path: DBusObjectPath(path),
        interface: name,
        name: 'ActionInvoked',
        values: [const DBusUint32(7), const DBusString('default')],
      );
      await notices.permission();
      await pumpEventQueue();
      expect(notices.opened.value, isNull);
    });

    test('does not bring back what was put away', () async {
      final notices = await start();
      await notices.show('a', words, NoticeAlert.loud);
      await signal('NotificationClosed', [
        const DBusUint32(7),
        const DBusUint32(2),
      ]);
      await pumpEventQueue();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final calls = service.calls.length;
      await notices.show('a', words, NoticeAlert.update);
      expect(service.calls, hasLength(calls));
      await notices.show('a', words, NoticeAlert.loud);
      expect(service.last.values[1], const DBusUint32(0));
    });

    test('keeps what only stopped popping up, until it is withdrawn', () async {
      final notices = await start();
      Future<void> expire(int number) async {
        await signal('NotificationClosed', [
          DBusUint32(number),
          const DBusUint32(1),
        ]);
        // Signals and answers come in the order in which they were sent.
        await desktop.ping();
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }

      await notices.show('a', words, NoticeAlert.loud);
      await expire(7);
      await notices.show('a', words, NoticeAlert.update);
      expect(service.last.values[1], const DBusUint32(7), reason: 'replaced');
      await expire(7);
      await signal('ActionInvoked', [
        const DBusUint32(7),
        const DBusString('default'),
      ]);
      await until(() => notices.opened.value != null);
      expect(notices.take(), 'a');
      await notices.withdrawAll();
      expect(service.last.name, 'CloseNotification');
      expect(service.last.values, [const DBusUint32(7)]);
    });

    test('that fails once can still withdraw', () async {
      final notices = await start();
      await notices.show('a', words, NoticeAlert.loud);
      final answer = service.answer;
      service.answer = (_) => DBusMethodErrorResponse.failed('too many');
      await notices.show('b', words, NoticeAlert.loud);
      service.answer = answer;
      await notices.withdraw('a');
      expect(service.last.name, 'CloseNotification');
      await notices.show('b', words, NoticeAlert.loud);
      service.answer = (_) => DBusMethodErrorResponse.failed('gone already');
      await notices.withdrawAll();
      service.answer = answer;
      await notices.show('c', words, NoticeAlert.loud);
      expect(service.last.name, 'Notify');
    });
  });

  group('a sandbox', () {
    const name = 'org.freedesktop.portal.Desktop';
    const interface = 'org.freedesktop.portal.Notification';
    const path = '/org/freedesktop/portal/desktop';
    late _Service service;
    Future<LinuxNotices> start({int version = 2}) async {
      service = _Service(
        DBusObjectPath(path),
        (_) => DBusMethodSuccessResponse(),
        version: version,
      );
      await desktop.requestName(name);
      await desktop.registerObject(service);
      return connect(isSandboxed: true);
    }

    test('gets markup that means only itself', () async {
      final notices = await start();
      expect(await notices.permission(), NoticePermission.granted);
      await notices.show('a', words, NoticeAlert.loud);
      expect(service.last.name, 'AddNotification');
      expect(service.last.interface, interface);
      expect(service.last.values[0], const DBusString('a'));
      final notice = service.last.values[1].asStringVariantDict();
      // For desktops that know only the first version of the portal.
      expect(notice['body']!.asString(), isNot(matches(RegExp('[<>&]'))));
      expect(notice['markup-body']!.asString(), escapeMarkup(_evil));
      expect(notice['display-hint']!.asStringArray(), [
        'hide-content-on-lock-screen',
        'show-as-new',
      ]);
      expect(notice, isNot(contains('sound')));
      await notices.show('a', (
        title: 'T',
        text: '',
        plain: '',
        kind: '',
      ), NoticeAlert.update);
      final quiet = service.last.values[1].asStringVariantDict();
      expect(quiet['sound'], const DBusString('silent'));
      expect(quiet['priority'], const DBusString('low'));
      expect(quiet['display-hint']!.asStringArray(), contains('tray'));
      expect(quiet, isNot(contains('markup-body')));
    });

    test('of an older system gets no sign that could be markup', () async {
      final notices = await start(version: 1);
      await notices.show('a', words, NoticeAlert.loud);
      final notice = service.last.values[1].asStringVariantDict();
      expect(notice['body']!.asString(), isNot(matches(RegExp('[<>&]'))));
      expect(notice.keys, {'title', 'body', 'priority', 'default-action'});
    });

    test('withdraws, and hands over a click', () async {
      final notices = await start();
      await notices.show('a', words, NoticeAlert.loud);
      await notices.show('b', words, NoticeAlert.loud);
      await notices.withdraw('a');
      expect(service.last.name, 'RemoveNotification');
      Future<void> click(String id, List<DBusValue> more) => desktop.emitSignal(
        path: DBusObjectPath(path),
        interface: interface,
        name: 'ActionInvoked',
        values: [
          DBusString(id),
          const DBusString('open'),
          DBusArray.variant(more),
        ],
      );
      await click('a', const []);
      await click('b', [
        DBusDict.stringVariant({'activation-token': const DBusString('t')}),
      ]);
      await until(() => notices.opened.value != null);
      expect(notices.take(), 'b');
      expect(presented, ['t']);
      await notices.withdrawAll();
      expect(service.last.values, [const DBusString('b')]);
    });
  });

  test('without anybody who shows notices nothing fails', () async {
    final notices = connect(isSandboxed: false);
    expect(await notices.permission(), NoticePermission.missing);
    await notices.show('a', words, NoticeAlert.loud);
    await notices.withdraw('a');
    await notices.withdrawAll();
    // Nor without a bus.
    final lonely = LinuxNotices(
      connect: () => DBusClient(DBusAddress.unix(path: '${folder.path}/none')),
      isSandboxed: true,
    );
    addTearDown(lonely.close);
    expect(await lonely.permission(), NoticePermission.missing);
    await lonely.show('a', words, NoticeAlert.loud);
  });
}
