// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:dbus/dbus.dart';
import 'package:flutter/services.dart';

import '../brand.g.dart';
import 'system_notices.dart';

/// Notices on a Linux desktop: through its notification service, and in a
/// sandbox through the portal.
final class LinuxNotices extends SystemNotices {
  LinuxNotices({DBusClient Function()? connect, bool? isSandboxed})
    : _connect = connect ?? DBusClient.session,
      _isSandboxed = isSandboxed ?? File('/.flatpak-info').existsSync(),
      super.base();

  final DBusClient Function() _connect;
  final bool _isSandboxed;
  static const _window = MethodChannel('app/window');

  /// Null until the first use, and again after the bus was gone.
  _Service? _service;

  /// One call after the other: a notice that is still on its way could not be
  /// withdrawn.
  Future<void> _last = Future.value();

  Future<T?> _run<T>(Future<T> Function(_Service service) action) {
    final result = _last.then((_) async {
      try {
        final service = _service ??= _open();
        await service.start();
        return await action(service);
      } on Object catch (error) {
        // No bus, or nobody there who shows notices. The errors of the bus
        // could name what was sent.
        final service = _service;
        if (error is! DBusMethodResponseException ||
            !(service?.hasShown ?? false)) {
          _service = null;
          unawaited(service?.close());
        }
        return null;
      }
    });
    return _last = result;
  }

  _Service _open() {
    final bus = _connect();
    return _isSandboxed ? _Portal(bus, _onOpened) : _Desktop(bus, _onOpened);
  }

  void _onOpened(String id, String? token) {
    unawaited(_present(token));
    opened.value = id;
  }

  /// A window may come to the front only with the token of a click.
  static Future<void> _present(String? token) async {
    try {
      await _window.invokeMethod<void>('present', token);
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
  }

  @override
  Future<NoticePermission> permission() async =>
      await _run((_) async => true) ?? false
      ? NoticePermission.granted
      : NoticePermission.missing;

  /// Linux never asks. Who wants no notices says so in the settings of the
  /// desktop, and no app hears of it.
  @override
  Future<NoticePermission> ask() => permission();

  @override
  Future<void> openSettings() async {}

  @override
  Future<void> show(String id, NoticeWords words, NoticeAlert alert) =>
      _run((service) => service.show(id, words, alert));

  @override
  Future<void> withdraw(String id) => _run((service) => service.withdraw(id));

  @override
  Future<void> withdrawAll() async {
    // Nothing was shown, so there is nobody to talk to.
    if (_service == null) return _last;
    await _run((service) => service.withdrawAll());
  }

  Future<void> close() async {
    await _last;
    await _service?.close();
    _service = null;
  }
}

typedef _Opened = void Function(String id, String? token);

abstract class _Service {
  _Service(this.bus, String name, String path, this.interface)
    : object = DBusRemoteObject(bus, name: name, path: DBusObjectPath(path));

  final DBusClient bus;
  final DBusRemoteObject object;
  final String interface;
  final _signals = <StreamSubscription<void>>[];
  Future<void>? _started;

  /// Listens once it is clear that there is somebody to listen to.
  Future<void> start() => _started ??= greet().then((_) => listenToAll());

  /// Fails if the service is not there.
  Future<void> greet();
  void listenToAll();

  /// Calls [action] with the values of a signal, which only the service itself
  /// can send: the bus knows who has its name.
  void listen(
    String name,
    String signature,
    void Function(List<DBusValue> values) action,
  ) => _signals.add(
    DBusRemoteObjectSignalStream(
      object: object,
      interface: interface,
      name: name,
      signature: DBusSignature(signature),
    ).listen((signal) => action(signal.values), onError: (_) {}),
  );

  Future<List<DBusValue>> call(
    String method,
    List<DBusValue> values, {
    String? signature,
  }) async => (await object.callMethod(
    interface,
    method,
    values,
    replySignature: DBusSignature(signature ?? ''),
  )).returnValues;

  /// Whether there is something to withdraw.
  bool get hasShown;
  Future<void> show(String id, NoticeWords words, NoticeAlert alert);
  Future<void> withdraw(String id);
  Future<void> withdrawAll();

  Future<void> close() async {
    await [for (final signal in _signals) signal.cancel()].wait
        .then((_) {}, onError: (_) {});
    await bus.close();
  }
}

/// `org.freedesktop.Notifications`, which every desktop has.
final class _Desktop extends _Service {
  _Desktop(DBusClient bus, this._onOpened)
    : super(bus, _name, '/org/freedesktop/Notifications', _name);

  final _Opened _onOpened;

  @override
  void listenToAll() {
    listen('ActivationToken', 'us', (values) {
      _token = (values[0].asUint32(), values[1].asString());
    });
    listen('ActionInvoked', 'us', (values) {
      final number = values[0].asUint32();
      final id = _idOf(number);
      if (id == null || values[1].asString() != _open) return;
      _onOpened(id, _token?.$1 == number ? _token!.$2 : null);
      _token = null;
    });
    listen('NotificationClosed', 'uu', (values) {
      // Some desktops only end the pop-up then and keep the notice in their
      // list, from where it must still go.
      if (values[1].asUint32() == _expired) return;
      final id = _idOf(values[0].asUint32());
      if (id != null) _shown.remove(id);
    });
  }

  static const _name = 'org.freedesktop.Notifications';

  /// What a click on the notice itself is called.
  static const _open = 'default';

  /// Why the desktop has closed a notice: its time was over.
  static const _expired = 1;

  /// The numbers that the service gave.
  final _shown = <String, int>{};
  (int, String)? _token;

  bool _readsMarkup = false;

  @override
  Future<void> greet() async {
    final answer = await call('GetCapabilities', const [], signature: 'as');
    _readsMarkup = answer.single.asStringArray().contains('body-markup');
  }

  String? _idOf(int number) => [
    for (final MapEntry(:key, :value) in _shown.entries)
      if (value == number) key,
  ].firstOrNull;

  @override
  bool get hasShown => _shown.isNotEmpty;

  @override
  Future<void> show(String id, NoticeWords words, NoticeAlert alert) async {
    final before = _shown[id];
    // It was put away.
    if (alert == NoticeAlert.update && before == null) return;
    final isQuiet = alert != NoticeAlert.loud;
    final answer = await call('Notify', [
      const DBusString(Brand.shortName),
      DBusUint32(before ?? 0),
      const DBusString(PermanentIds.appId),
      DBusString(words.title),
      DBusString(_readsMarkup ? escapeMarkup(words.text) : words.text),
      DBusArray.string(const [_open, '']),
      DBusDict.stringVariant({
        'desktop-entry': const DBusString(PermanentIds.appId),
        'category': const DBusString('im.received'),
        // Low ones make no sound and do not pop up.
        'urgency': DBusByte(isQuiet ? 0 : 1),
        if (isQuiet) 'suppress-sound': const DBusBoolean(true),
      }),
      const DBusInt32(-1),
    ], signature: 'u');
    _shown[id] = answer.single.asUint32();
  }

  @override
  Future<void> withdraw(String id) async {
    final number = _shown.remove(id);
    if (number == null) return;
    try {
      await call('CloseNotification', [DBusUint32(number)]);
    } on DBusMethodResponseException {
      // Some services call it an error if it is closed already.
      return;
    }
  }

  @override
  Future<void> withdrawAll() async {
    for (final id in [..._shown.keys]) {
      await withdraw(id);
    }
  }
}

/// The portal of a sandbox. It knows the app and its notices by name.
final class _Portal extends _Service {
  _Portal(DBusClient bus, this._onOpened)
    : super(
        bus,
        'org.freedesktop.portal.Desktop',
        '/org/freedesktop/portal/desktop',
        'org.freedesktop.portal.Notification',
      );

  final _Opened _onOpened;

  @override
  void listenToAll() {
    listen('ActionInvoked', 'ssav', (values) {
      final id = values[0].asString();
      if (!_shown.contains(id) || values[1].asString() != _open) return;
      final token = [
        for (final value in values[2].asVariantArray())
          if (value is DBusDict && value.signature == DBusSignature('a{sv}'))
            value.asStringVariantDict()['activation-token'],
      ].whereType<DBusString>().firstOrNull;
      _onOpened(id, token?.value);
    });
  }

  static const _open = 'open';
  final _shown = <String>{};

  int _version = 1;

  @override
  Future<void> greet() async {
    final version = await object.getProperty(
      interface,
      'version',
      signature: DBusSignature('u'),
    );
    _version = version.asUint32();
  }

  @override
  bool get hasShown => _shown.isNotEmpty;

  @override
  Future<void> show(String id, NoticeWords words, NoticeAlert alert) async {
    final isQuiet = alert != NoticeAlert.loud;
    await call('AddNotification', [
      DBusString(id),
      DBusDict.stringVariant({
        'title': DBusString(words.title),
        if (words.text.isNotEmpty) ...{
          // Many desktops read markup here too without saying so, and there is
          // no way to escape it that is right for all.
          'body': DBusString(withoutMarkup(words.text)),
          // Goes before the other where the desktop knows it.
          if (_version >= 2)
            'markup-body': DBusString(escapeMarkup(words.text)),
        },
        'priority': DBusString(isQuiet ? 'low' : 'normal'),
        'default-action': const DBusString(_open),
        if (_version >= 2) ...{
          'category': const DBusString('im.received'),
          'display-hint': DBusArray.string([
            'hide-content-on-lock-screen',
            isQuiet ? 'tray' : 'show-as-new',
          ]),
          if (isQuiet) 'sound': const DBusString('silent'),
        },
      }),
    ]);
    _shown.add(id);
  }

  @override
  Future<void> withdraw(String id) async {
    if (_shown.remove(id)) await call('RemoveNotification', [DBusString(id)]);
  }

  @override
  Future<void> withdrawAll() async {
    for (final id in [..._shown]) {
      await withdraw(id);
    }
  }
}

/// Desktops read the text of a notice as a small part of HTML. In [text],
/// which somebody else wrote, nothing means more than itself.
String escapeMarkup(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;');

/// The same without a way to escape: signs that only look alike.
String withoutMarkup(String text) => text
    .replaceAll('&', '\uFF06')
    .replaceAll('<', '\u2039')
    .replaceAll('>', '\u203A');
