// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'auto_lock.dart';

/// Tells an [AutoLock] what the system reports.
///
/// macOS and Linux report that the computer locks or sleeps; iOS and Android
/// that the app goes to the background. Windows reports nothing yet.
final class SystemLockEvents {
  SystemLockEvents(
    this._lock, {
    Stream<void>? computerLocks,
    bool? suspendsInBackground,
  }) {
    _computer = (computerLocks ?? signalsOf(Platform.operatingSystem)).listen(
      (_) => unawaited(_lock.lock()),
      // Without the signal the time limit still holds.
      onError: (_) {},
    );
    if (suspendsInBackground ?? (Platform.isIOS || Platform.isAndroid)) {
      _app = AppLifecycleListener(
        onHide: () => unawaited(_lock.background()),
        onShow: () => unawaited(_lock.foreground()),
      );
    }
  }

  /// Sent by `SystemLock` in the macOS app.
  static const channel = EventChannel('app/system_lock');

  final AutoLock _lock;
  late final StreamSubscription<void> _computer;
  AppLifecycleListener? _app;

  Future<void> dispose() async {
    _app?.dispose();
    await _computer.cancel();
  }

  /// One stream for all objects. The channel has one receiver only, and with
  /// a stream each, ending the old one would silence the next.
  static final Stream<void> _macos = channel.receiveBroadcastStream();

  /// The locking and sleeping of the computer. Also for the time in which no
  /// vault is open yet: a signal while a passphrase is checked counts too.
  static Stream<void> signalsOf(String system) => switch (system) {
    'macos' => _macos,
    'linux' => linuxLockSignals(),
    _ => const Stream.empty(),
  };
}

/// Under these names desktops report that the screen locks: KDE, GNOME,
/// Cinnamon, MATE and Xfce.
const _linuxScreenSavers = [
  'org.freedesktop.ScreenSaver',
  'org.gnome.ScreenSaver',
  'org.cinnamon.ScreenSaver',
  'org.mate.ScreenSaver',
  'org.xfce.ScreenSaver',
];

/// Sleep and session lock from logind, the screen lock from the desktop.
Stream<void> linuxLockSignals({DBusClient? system, DBusClient? session}) {
  final buses = [
    system ?? DBusClient.system(),
    session ?? DBusClient.session(),
  ];
  Stream<void> signal(DBusClient bus, String interface, String name) =>
      DBusSignalStream(bus, interface: interface, name: name).where(
        // Both are also sent with false, when the computer wakes or unlocks.
        (signal) => switch (signal.values) {
          [DBusBoolean(:final value)] => value,
          _ => true,
        },
      );

  final subscriptions = <StreamSubscription<void>>[];
  late final StreamController<void> all;
  all = StreamController(
    onListen: () => subscriptions.addAll([
      for (final stream in [
        signal(buses[0], 'org.freedesktop.login1.Manager', 'PrepareForSleep'),
        signal(buses[0], 'org.freedesktop.login1.Session', 'Lock'),
        for (final interface in _linuxScreenSavers)
          signal(buses[1], interface, 'ActiveChanged'),
      ])
        stream.listen(all.add, onError: all.addError),
    ]),
    onCancel: () async {
      unawaited(all.close());
      await Future.wait([for (final bus in buses) bus.close()]);
    },
  );
  return all.stream;
}

/// Since when mouse and keyboard rest, for [AutoLock.systemIdle]. Null where
/// no such function is known to us: everywhere but on macOS.
Duration? Function()? systemIdleTime() {
  if (!Platform.isMacOS) return null;
  final seconds =
      DynamicLibrary.open(
        '/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics',
      ).lookupFunction<
        Double Function(Int32, Uint32),
        double Function(int, int)
      >('CGEventSourceSecondsSinceLastEventType');
  const hardware = 1; // kCGEventSourceStateHIDSystemState
  const anyInput = 0xFFFFFFFF; // kCGAnyInputEventType
  return () {
    final idle = seconds(hardware, anyInput);
    return idle.isFinite && idle >= 0
        ? Duration(milliseconds: (idle * 1000).round())
        : null;
  };
}
