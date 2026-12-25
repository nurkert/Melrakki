// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart' show PermanentIds;
import 'package:flutter/services.dart';

import 'browser_trips.dart';
import 'loopback_gate.dart';

/// Where the runner receives the answers, see `BrowserSession` in the runners
/// for iOS and macOS and `MainActivity` for Android.
const _channel = MethodChannel('app/browser');

final _returnTo = Uri(scheme: PermanentIds.redirectScheme, path: '/signed-in');

/// The way of the system that the app runs on.
BrowserGate browserGateFor(
  String system,
  Future<bool> Function(Uri page) openLink,
) => switch (system) {
  'ios' || 'macos' => SessionGate(),
  'android' => AppLinkGate(openLink),
  _ => LoopbackGate(openLink),
};

/// The system's own window for signing in, for iOS and macOS. It is the browser
/// of the person with what they are signed in to, but the app sees nothing of
/// it, and only the app that opened it gets the answer.
final class SessionGate implements BrowserGate {
  late bool Function(Uri answer) _onAnswer;
  late void Function() _onClosed;

  /// Counts, so that the end of one window is not taken for that of the next.
  var _window = 0;

  @override
  bool get answersAfterRestart => false;

  @override
  void connect({
    required bool Function(Uri answer) onAnswer,
    required void Function() onClosed,
  }) {
    _onAnswer = onAnswer;
    _onClosed = onClosed;
  }

  @override
  Future<Uri> prepare(ReturnPage texts) async => _returnTo;

  @override
  Future<bool> open(Uri page) async {
    final window = ++_window;
    final opened = Completer<bool>();
    unawaited(() async {
      String? answer;
      try {
        final result = _channel.invokeMethod<String>('open', {
          'page': '$page',
          'scheme': _returnTo.scheme,
        });
        // It answers only when the window closes, but fails at once.
        unawaited(
          Future<void>.delayed(const Duration(milliseconds: 500), () {
            if (!opened.isCompleted) opened.complete(true);
          }),
        );
        answer = await result;
      } on PlatformException {
        if (!opened.isCompleted) return opened.complete(false);
      } on MissingPluginException {
        if (!opened.isCompleted) return opened.complete(false);
      }
      if (!opened.isCompleted) opened.complete(true);
      if (window != _window) return;
      final address = answer == null ? null : Uri.tryParse(answer);
      if (address == null || !_onAnswer(address)) _onClosed();
    }());
    return opened.future;
  }

  @override
  Future<void> close() async {
    _window++;
    try {
      await _channel.invokeMethod<void>('close');
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }
}

/// The browser of the person and a link that the system gives to this app, for
/// Android. Another app can claim the same kind of link and take the answer. That
/// is worth nothing without what lies in the vault, except with the older single
/// sign-on, see T29 in the threat model.
final class AppLinkGate implements BrowserGate {
  AppLinkGate(this._openLink);

  final Future<bool> Function(Uri page) _openLink;

  /// Android may end the app while the browser is in front, and starts it again
  /// with the link.
  @override
  bool get answersAfterRestart => true;

  @override
  void connect({
    required bool Function(Uri answer) onAnswer,
    required void Function() onClosed,
  }) {
    void take(Object? link) {
      final answer = link is String ? Uri.tryParse(link) : null;
      if (answer != null && answer.scheme == _returnTo.scheme) onAnswer(answer);
    }

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'open') take(call.arguments);
    });
    unawaited(() async {
      try {
        take(await _channel.invokeMethod<Object?>('take'));
      } on PlatformException {
        return;
      } on MissingPluginException {
        return;
      }
    }());
  }

  @override
  Future<Uri> prepare(ReturnPage texts) async => _returnTo;

  @override
  Future<bool> open(Uri page) => _openLink(page);

  /// The link is always there; without a trip nobody takes it.
  @override
  Future<void> close() async {}
}
