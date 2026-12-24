// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/services.dart';

/// What the native side tells one player.
abstract interface class NativePlayerListener {
  /// Null if the bytes cannot be had.
  Future<Uint8List?> read(int start, int length);

  void on(String event, Map<Object?, Object?> values);
}

/// The way to the players of the system. Native code asks for bytes through
/// it as well, so they never leave the process.
abstract final class PlayerChannel {
  static const _channel = MethodChannel('app/player');
  static final _listeners = <int, NativePlayerListener>{};
  static var _nextId = 0;
  static Future<bool>? _ready;

  /// Whether the player of this system reads Ogg. Ends what an earlier start
  /// of the Dart side has left, as after a hot restart.
  static Future<bool> prepare() => _ready ??= () async {
    _channel.setMethodCallHandler(_onCall);
    return await _channel.invokeMethod<bool>('reset') ?? false;
  }();

  static int register(NativePlayerListener listener) {
    _listeners[++_nextId] = listener;
    return _nextId;
  }

  static void unregister(int id) => _listeners.remove(id);

  static Future<T?> invoke<T>(
    int id,
    String method, [
    Map<String, Object?> values = const {},
  ]) => _channel.invokeMethod<T>(method, {'id': id, ...values});

  static Future<Object?> _onCall(MethodCall call) async {
    final values = call.arguments as Map<Object?, Object?>;
    // Null for one that was closed meanwhile.
    final listener = _listeners[values['id']];
    if (call.method == 'read') {
      return listener?.read(values['start']! as int, values['length']! as int);
    }
    listener?.on(call.method, values);
    return null;
  }

  /// For tests: forgets what [prepare] has found.
  static void forget() {
    _ready = null;
    _listeners.clear();
  }
}
