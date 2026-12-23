// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';

import 'package:app_vault/app_vault.dart';
import 'package:dbus/dbus.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

class RecordingTarget implements LockTarget {
  final calls = <String>[];

  @override
  Future<void> suspend() async => calls.add('suspend');

  @override
  Future<void> resume() async => calls.add('resume');

  @override
  Future<void> lock() async => calls.add('lock');
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late RecordingTarget target;
  late AutoLock lock;
  setUp(() {
    target = RecordingTarget();
    lock = AutoLock(target, policy: LockPolicy.personal);
  });
  tearDown(() => lock.lock());

  test('a signal of the computer locks; an error does not', () async {
    final signals = StreamController<void>();
    final events = SystemLockEvents(lock, computerLocks: signals.stream);
    signals.addError('invented');
    await pumpEventQueue();
    expect(target.calls, isEmpty);
    signals.add(null);
    await pumpEventQueue();
    expect(target.calls, ['lock']);
    await events.dispose();
    await signals.close();
  });

  for (final suspends in [true, false]) {
    test('going to the background suspends: $suspends', () async {
      final events = SystemLockEvents(
        lock,
        computerLocks: const Stream.empty(),
        suspendsInBackground: suspends,
      );
      for (final state in [
        AppLifecycleState.resumed,
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        binding.handleAppLifecycleStateChanged(state);
      }
      expect(lock.mayShow, !suspends);
      await pumpEventQueue();
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        binding.handleAppLifecycleStateChanged(state);
      }
      await pumpEventQueue();
      expect(lock.mayShow, isTrue);
      expect(target.calls, suspends ? ['suspend', 'resume'] : isEmpty);
      await events.dispose();
    });
  }

  test('macOS: the app reports', () async {
    binding.defaultBinaryMessenger.setMockStreamHandler(
      SystemLockEvents.channel,
      MockStreamHandler.inline(onListen: (_, sink) => sink.success(null)),
    );
    final events = SystemLockEvents(
      lock,
      computerLocks: SystemLockEvents.signalsOf('macos'),
    );
    await pumpEventQueue();
    expect(target.calls, ['lock']);
    await events.dispose();
  });

  test('macOS: the next opening hears it after the last one ends', () async {
    MockStreamHandlerEventSink? system;
    binding.defaultBinaryMessenger.setMockStreamHandler(
      SystemLockEvents.channel,
      MockStreamHandler.inline(
        onListen: (_, sink) => system = sink,
        onCancel: (_) => system = null,
      ),
    );
    SystemLockEvents listen(AutoLock lock) => SystemLockEvents(
      lock,
      computerLocks: SystemLockEvents.signalsOf('macos'),
    );
    final last = listen(lock);
    final nextTarget = RecordingTarget();
    final next = listen(AutoLock(nextTarget, policy: LockPolicy.personal));
    await pumpEventQueue();
    await last.dispose();
    await pumpEventQueue();
    system!.success(null);
    await pumpEventQueue();
    expect(target.calls, isEmpty);
    expect(nextTarget.calls, ['lock']);
    await next.dispose();
    await pumpEventQueue();
    expect(system, isNull);
  });

  test('without any bus, Linux relies on the time limit', () async {
    final events = SystemLockEvents(
      lock,
      computerLocks: linuxLockSignals(
        system: DBusClient(DBusAddress.unix(path: '/nonexistent/system')),
        session: DBusClient(DBusAddress.unix(path: '/nonexistent/session')),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(target.calls, isEmpty);
    await events.dispose().timeout(const Duration(seconds: 1));
  });

  test('a system that reports nothing causes no failure', () async {
    expect(await SystemLockEvents.signalsOf('windows').isEmpty, isTrue);
    final events = SystemLockEvents(lock);
    await pumpEventQueue();
    await events.dispose();
  });

  test('says how long mouse and keyboard rested, where it can', () {
    final idle = systemIdleTime();
    if (Platform.isMacOS) {
      expect(idle!(), greaterThanOrEqualTo(Duration.zero));
    } else {
      expect(idle, isNull);
    }
  });

  test(
    'linux: sleep, session lock and screen lock arrive over D-Bus',
    () async {
      final folder = Directory.systemTemp.createTempSync('bus-');
      final server = DBusServer();
      final address = await server.listenAddress(DBusAddress.unix(dir: folder));
      // The identity is given, because the package knows it only on Linux.
      DBusClient connect() =>
          DBusClient(address, authClient: DBusAuthClient(uid: '1'));
      final sender = connect();
      var signals = 0;
      final subscription = linuxLockSignals(
        system: connect(),
        session: connect(),
      ).listen((_) => signals++);
      Future<void> emit(String interface, String name, [bool? value]) async {
        await sender.emitSignal(
          path: DBusObjectPath('/invented'),
          interface: interface,
          name: name,
          values: [if (value != null) DBusBoolean(value)],
        );
        await sender.ping();
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }

      await Future<void>.delayed(const Duration(milliseconds: 200));
      var expected = 0;
      for (final (interface, name) in [
        ('org.freedesktop.login1.Manager', 'PrepareForSleep'),
        ('org.freedesktop.ScreenSaver', 'ActiveChanged'),
        ('org.gnome.ScreenSaver', 'ActiveChanged'),
        ('org.cinnamon.ScreenSaver', 'ActiveChanged'),
        ('org.mate.ScreenSaver', 'ActiveChanged'),
        ('org.xfce.ScreenSaver', 'ActiveChanged'),
      ]) {
        await emit(interface, name, false);
        expect(signals, expected, reason: '$interface, false');
        await emit(interface, name, true);
        expect(signals, ++expected, reason: interface);
      }
      await emit('org.freedesktop.login1.Session', 'Lock');
      expect(signals, ++expected);
      await emit('org.freedesktop.login1.Session', 'Unlock');
      expect(signals, expected);
      await subscription.cancel();
      await sender.close();
      await server.close();
      folder.deleteSync(recursive: true);
    },
    skip: Platform.isWindows ? 'no Unix sockets' : null,
  );
}
