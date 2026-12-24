// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'linux_notices.dart';

/// Whether the system shows what this app wants to tell.
enum NoticePermission {
  /// Nobody was asked yet.
  open,
  granted,

  /// Only the settings of the system can change it.
  refused,

  /// There is nothing here that could show a notice.
  missing,
}

/// The words of a notice, ready for the system: [plain] without any content,
/// and [kind] as what its settings call them. Only Android asks for these two.
typedef NoticeWords = ({String title, String text, String plain, String kind});

/// The notices of the system. They are named by an ID that says nothing about
/// what they are for.
///
/// Nothing here fails: a notice that cannot be shown is in the list anyway,
/// and an error must never bring its text to a log.
abstract class SystemNotices {
  /// Fits the system the app runs on.
  factory SystemNotices.ofThisSystem() =>
      Platform.isLinux ? LinuxNotices() : ChannelNotices();

  SystemNotices.base();

  /// The ID of a notice that somebody has opened, until it is taken. It
  /// outlasts the lock.
  final opened = ValueNotifier<String?>(null);

  /// The notice that was opened, once.
  String? take() {
    final id = opened.value;
    opened.value = null;
    return id;
  }

  Future<NoticePermission> permission();

  /// Lets the system ask, if it does that.
  Future<NoticePermission> ask();

  /// Opens the place where the system keeps its answer.
  Future<void> openSettings();

  /// Shows a notice, or puts it in the place of the one with the same [id].
  Future<void> show(String id, NoticeWords words, NoticeAlert alert);

  Future<void> withdraw(String id);

  /// Also those of an earlier run, where the system can do that.
  Future<void> withdrawAll();
}

/// Talks to the code in the runners of iOS, macOS, Android and Windows.
final class ChannelNotices extends SystemNotices {
  ChannelNotices() : super.base() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'open') _take(call.arguments);
    });
    // One that has started the app.
    unawaited(_call('take').then(_take));
  }

  static const _channel = MethodChannel('app/notices');

  void _take(Object? id) {
    // Whatever else comes is not from here.
    if (id is String && id.length <= 40) opened.value = id;
  }

  Future<Object?> _call(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<Object?>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  static NoticePermission _read(Object? answer) =>
      NoticePermission.values.asNameMap()[answer] ?? NoticePermission.missing;

  /// One after the other, and each until the system has it: a notice that is
  /// still on its way could not be withdrawn.
  Future<void> _last = Future.value();

  Future<void> _inTurn(String method, [Object? arguments]) =>
      _last = _last.then(
        (_) => _call(
          method,
          arguments,
        ).timeout(const Duration(seconds: 2), onTimeout: () => null),
      );

  @override
  Future<NoticePermission> permission() async =>
      _read(await _call('permission'));

  @override
  Future<NoticePermission> ask() async => _read(await _call('ask'));

  @override
  Future<void> openSettings() => _call('settings');

  @override
  Future<void> show(String id, NoticeWords words, NoticeAlert alert) =>
      _inTurn('show', {
        'id': id,
        'title': words.title,
        'text': words.text,
        'plain': words.plain,
        'kind': words.kind,
        'alert': alert.name,
      });

  @override
  Future<void> withdraw(String id) => _inTurn('withdraw', id);

  @override
  Future<void> withdrawAll() => _inTurn('withdrawAll');
}
