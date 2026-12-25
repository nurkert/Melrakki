// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate;
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:http/http.dart' show Request;
import 'package:matrix/matrix.dart';

import 'matrix_client.dart';
import 'quiet.dart';

/// What the server allows for events that it sends later.
final class DelayedSupport {
  const DelayedSupport({
    required this.longest,
    required this.most,
    required this.isListed,
  });

  final Duration longest;

  /// How many can wait at once, whichever app has scheduled them.
  final int most;

  /// Whether the server names all that wait to every device of the user. The
  /// specification has no such list.
  final bool isListed;
}

/// An event that waits on the server, or did.
final class DelayedEvent {
  const DelayedEvent({
    required this.id,
    required this.roomId,
    required this.type,
    required this.time,
    this.isState = false,
    this.content,
    this.end,
  });

  final String id;
  final String roomId;
  final String type;

  /// When it is due, by the clock of the server.
  final DateTime time;

  /// Changes the chat. Calls of other apps wait like this. They count for
  /// [DelayedSupport.most], but are no messages.
  final bool isState;

  /// As it was handed over. Null if it is larger than an event can be.
  final Map<String, Object?>? content;

  /// Null while it waits.
  final DelayedEnd? end;

  bool get isMessage =>
      !isState && (type == EventTypes.Message || type == EventTypes.Encrypted);
}

/// How a delayed event ended. With neither it was cancelled.
typedef DelayedEnd = ({
  /// What it became.
  String? sentAs,

  /// The server could not send it. The reason is null if it is not known.
  ({RefusalReason? reason})? refusal,
});

/// The answer to a request to schedule. A server that gives [sentAs] has sent
/// the event at once instead.
typedef HandedOver = ({String? delayId, String? sentAs});

/// What a waiting message says, with its relation. Only a [Protection.confirmed]
/// one may be scheduled again or changed: anybody who can write into the backup
/// could have made a restored one, and the server one without encryption.
typedef WaitingMessage = ({
  Map<String, Object?> content,
  Protection protection,
});

/// What the server calls the scheduled message that became [event]. Only for
/// events of the user, and the only trace of where they came from.
String? delayIdOf(MatrixEvent event) => delayIdIn(event.unsigned);

/// The same for what the server has written beside an event.
String? delayIdIn(Map<String, Object?>? unsigned) =>
    _idIn(unsigned?['delay_id']) ??
    _idIn(unsigned?['${_Family._prefix}.delay_id']);

/// An ID as the server chooses it, which also has to stand in an address.
String? _idIn(Object? id) =>
    id is String && id.length <= 255 && !const {'', '.', '..'}.contains(id)
    ? id
    : null;

/// How many messages may be due in the same minute. A server with the usual
/// limits sends ten at once, drops the others without a word, and what the user
/// sends by hand counts as well.
const mostInOneMinute = 5;

/// Between two messages of the same minute, so that they keep their order: the
/// clock of the server is only known to the second.
const _apart = Duration(seconds: 2);

/// When [count] messages can be due that belong together, from [wish] on and in
/// their order. [taken] is when others are due. Those that fit into one minute
/// stay together, and more go on in later minutes.
List<DateTime> freeTimes(
  DateTime wish,
  Iterable<DateTime> taken, {
  int count = 1,
}) {
  // What was chosen for a minute can be due shortly before or after it began.
  int minuteOf(DateTime time) =>
      (time.millisecondsSinceEpoch / Duration.millisecondsPerMinute).round();
  final used = <int, int>{};
  final last = <int, DateTime>{};
  void take(DateTime time) {
    final minute = minuteOf(time);
    used[minute] = (used[minute] ?? 0) + 1;
    if (last[minute]?.isBefore(time) ?? true) last[minute] = time;
  }

  /// The times for [size] messages in [minute], or null if they do not fit.
  List<DateTime>? fit(int minute, int size) {
    if ((used[minute] ?? 0) + size > mostInOneMinute) return null;
    var next = minute == minuteOf(wish)
        ? wish
        : DateTime.fromMillisecondsSinceEpoch(
            minute * Duration.millisecondsPerMinute,
            isUtc: wish.isUtc,
          );
    if (last[minute]?.add(_apart) case final after? when after.isAfter(next)) {
      next = after;
    }
    final times = [for (var i = 0; i < size; i++) next.add(_apart * i)];
    return minuteOf(times.last) == minute ? times : null;
  }

  taken.forEach(take);
  final times = <DateTime>[];
  var minute = minuteOf(wish);
  while (times.length < count) {
    final found = fit(minute++, min(count - times.length, mostInOneMinute));
    found?.forEach(take);
    times.addAll(found ?? const []);
  }
  return times;
}

/// The two kinds of addresses. There was a third one, a parameter of the usual
/// way to send. A server that does not know it would send the message at once,
/// so it is not used.
enum _Family {
  stable(
    schedule: 'v3',
    manage: 'v1',
    capability: 'm.delayed_events',
    flag: '$_prefix.stable',
  ),
  unstable(
    schedule: 'unstable/$_prefix',
    manage: 'unstable/$_prefix',
    capability: '$_prefix.delayed_events',
    flag: _prefix,
  );

  const _Family({
    required this.schedule,
    required this.manage,
    required this.capability,
    required this.flag,
  });

  static const _prefix = 'org.matrix.msc4140';

  /// The version of the specification that has the stable ones.
  static const _since = (1, 20);

  final String schedule;
  final String manage;
  final String capability;
  final String flag;

  bool isIn(Map<String, Object?> versions) {
    if (hasFlag(versions, flag)) return true;
    final names = versions['versions'];
    return this == stable && names is List && names.any(_isNewEnough);
  }

  static bool hasFlag(Map<String, Object?> versions, String name) =>
      switch (versions['unstable_features']) {
        final Map<String, Object?> flags => flags[name] == true,
        _ => false,
      };

  static bool _isNewEnough(Object? name) {
    final parts = RegExp(r'^v(\d{1,4})\.(\d{1,4})$').firstMatch('$name');
    if (parts == null) return false;
    final major = int.parse(parts[1]!), minor = int.parse(parts[2]!);
    return major > _since.$1 || major == _since.$1 && minor >= _since.$2;
  }
}

/// Events that the server keeps and sends at their time, also while every
/// device of the user is off.
///
/// One request at a time and at least [gap] between two, because servers count
/// them. A server that asks to wait is asked again, up to [patience]; it has
/// not done anything until then. All methods throw only [AccountException].
final class DelayedEventsApi {
  DelayedEventsApi(
    this._client, {
    this.gap = const Duration(seconds: 1),
    this.patience = const Duration(minutes: 1),
    this._now = DateTime.now,
  });

  static const _timeout = Duration(seconds: 35);

  /// More than a server accepts for one event.
  static const _maxEvent = 65536;
  static const _maxEntries = 200;

  /// Some room for characters that are written in a longer way.
  static const _maxAnswer = 4 * _maxEvent;
  static const _maxList = _maxEntries * _maxEvent;

  final MatrixClient _client;
  final Duration gap;
  final Duration patience;
  final DateTime Function() _now;

  _Family? _family;
  var _hasList = false;
  Future<void> _turn = Future.value();
  final _sinceLast = Stopwatch();
  final _closed = Completer<void>();

  /// How far the clock of this device is behind the one of the server. Up to a
  /// second too little, as servers tell only whole seconds: nothing is sent
  /// before its time.
  Duration get clockError => _clockError;
  var _clockError = Duration.zero;

  /// Null if the server cannot do it, or not in a way that is safe. Also called
  /// again after each start and connection, as a server can change.
  Future<DelayedSupport?> support() => quietly(_readSupport);

  Future<DelayedSupport?> _readSupport() async {
    final versions = await _ask('GET', 'versions');
    final answer = await _ask('GET', 'v3/capabilities');
    final capabilities = answer['capabilities'];
    _family = null;
    _hasList = _Family.hasFlag(versions, _Family.unstable.flag);
    for (final family in _Family.values) {
      if (!family.isIn(versions) || capabilities is! Map) continue;
      if (capabilities[family.capability]
          case {
            'max_delay_ms': final int longest,
            'max_scheduled': final int most,
          }
          when longest > 0 && most > 0) {
        _family = family;
        return DelayedSupport(
          // A hundred years, which can still be added to a day.
          longest: Duration(milliseconds: min(longest, 3155760000000)),
          most: most,
          isListed: _hasList,
        );
      }
    }
    return null;
  }

  Future<_Family> _known() async {
    if (_family == null) await _readSupport();
    return _family ??
        (throw const AccountException.refused(RefusalReason.notSupported));
  }

  /// Hands over [message] of [MatrixClient.sealForLater], due at [time] by the
  /// clock of the server. How long that is gets counted when the request goes
  /// out. Fails with [RefusalReason.invalidInput] if the time has passed by then
  /// or is too far away.
  ///
  /// Without an answer the same [transaction] can be used again for a while:
  /// Synapse forgets it after 30 minutes and when it starts. Later the list has
  /// to be read first, or the message could go out twice.
  Future<HandedOver> schedule(
    Room room,
    SealedMessage message, {
    required String transaction,
    required DateTime time,
  }) => quietly(
    () => _inTurn(() async {
      final family = await _known();
      final path =
          '${family.schedule}/rooms/${Uri.encodeComponent(room.id)}'
          '/delayed_event/${message.type}/${Uri.encodeComponent(transaction)}';
      final Map<String, Object?> answer;
      try {
        answer = await _patiently(() {
          // Last of all, as it can change while this waits.
          _client.requireSealed(room, message);
          final delay = time.difference(_now().add(_clockError));
          if (delay < const Duration(milliseconds: 1)) {
            throw const AccountException.refused(RefusalReason.invalidInput);
          }
          return _ask('PUT', path, {
            'delay_ms': delay.inMilliseconds,
            'content': message.content,
          });
        });
      } on MatrixException catch (e) {
        // Under two names.
        if (e.errcode.endsWith('DELAY_TOO_LARGE')) {
          throw const AccountException.refused(RefusalReason.invalidInput);
        }
        rethrow;
      }
      final sent = answer['event_id'];
      final delayId = _idIn(answer['delay_id']);
      if (sent is! String && delayId == null) {
        throw const AccountException(AccountFailure.unexpected);
      }
      return (delayId: delayId, sentAs: sent is String ? sent : null);
    }),
  );

  /// What waits, the next one first, whichever device has scheduled it. Fails
  /// with [RefusalReason.notSupported] without [DelayedSupport.isListed].
  Future<List<DelayedEvent>> list() => quietly(
    () => _inTurn(() async {
      await _known();
      if (!_hasList) {
        throw const AccountException.refused(RefusalReason.notSupported);
      }
      // The specification has no address for it.
      final path = '${_Family.unstable.manage}/delayed_events';
      final bytes = await _patiently(() => _fetch('GET', path, most: _maxList));
      return _readList(bytes);
    }),
  );

  // Static, so that the closure for the helper isolate captures only bytes.
  static Future<List<DelayedEvent>> _readList(Uint8List bytes) =>
      Isolate.run(() {
        final answer = jsonDecode(utf8.decode(bytes));
        final entries = answer is Map ? answer['delayed_events'] : null;
        if (entries is! List) {
          throw const AccountException(AccountFailure.unexpected);
        }
        final events = <String, DelayedEvent>{};
        for (final entry in entries) {
          if (events.length == _maxEntries) break;
          final event = _readEvent(entry);
          if (event != null) events.putIfAbsent(event.id, () => event);
        }
        return events.values.toList()..sort((a, b) => a.time.compareTo(b.time));
      });

  /// Null if it does not say which event it is and when it is due.
  static DelayedEvent? _readEvent(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final id = _idIn(json['delay_id']);
    final room = _idIn(json['room_id']);
    final type = _idIn(json['type']);
    final delay = json['delay_ms'] ?? json['delay'];
    final since = json['delayed_since_ts'] ?? json['running_since'];
    if (id == null ||
        room == null ||
        type == null ||
        delay is! int ||
        since is! int ||
        delay < 0 ||
        since < 0 ||
        // The last moment that a time can have.
        delay > 8640000000000000 - since) {
      return null;
    }
    final content = json['content'];
    return DelayedEvent(
      id: id,
      roomId: room,
      type: type,
      time: DateTime.fromMillisecondsSinceEpoch(since + delay, isUtc: true),
      isState: json['state_key'] != null,
      content:
          content is Map<String, Object?> &&
              utf8.encode(jsonEncode(content)).length <= _maxEvent
          ? content
          : null,
      end: switch (json['finalised']) {
        final Map<String, Object?> end => _readEnd(end),
        _ => null,
      },
    );
  }

  static DelayedEnd _readEnd(Map<String, Object?> json) {
    final sent = json['event_id'];
    final error = json['error'];
    return (
      sentAs: sent is String ? sent : null,
      refusal: error is Map<String, Object?>
          ? (
              reason: reasonOf(
                MatrixException.fromJson({'errcode': '', ...error}),
              ),
            )
          : null,
    );
  }

  /// Null if the server does not know it, or not any more: Synapse forgets an
  /// event once it was sent, cancelled or could not be sent.
  Future<DelayedEvent?> find(String id) => quietly(
    () => _inTurn(() async {
      final path = await _pathOf(id);
      final Map<String, Object?> answer;
      try {
        answer = await _patiently(() => _ask('GET', path));
      } on MatrixException catch (e) {
        if (e.error == MatrixError.M_NOT_FOUND) return null;
        rethrow;
      }
      final event = _readEvent(answer);
      if (event?.id == id) return event;
      throw const AccountException(AccountFailure.unexpected);
    }),
  );

  /// True if it will not be sent. False if it does not wait any more: it was
  /// sent, could not be sent, or was cancelled before, perhaps by a request
  /// from here that got no answer.
  Future<bool> cancel(String id) => _end(id, 'cancel');

  /// Has the server send it now. False if it does not wait any more. Synapse
  /// also drops it when that fails, for example because the user has sent too
  /// much, so whether it arrived shows only [delayIdOf] in the chat.
  Future<bool> send(String id) => _end(id, 'send');

  Future<bool> _end(String id, String action) => quietly(
    () => _inTurn(() async {
      final path = await _pathOf(id);
      try {
        await _patiently(() => _ask('POST', '$path/$action', const {}));
        return true;
      } on _Conflict {
        return false;
      } on MatrixException catch (e) {
        if (e.error == MatrixError.M_NOT_FOUND) return false;
        rethrow;
      }
    }),
  );

  Future<String> _pathOf(String id) async {
    if (_idIn(id) == null) {
      throw const AccountException.refused(RefusalReason.invalidInput);
    }
    final family = await _known();
    return '${family.manage}/delayed_events/${Uri.encodeComponent(id)}';
  }

  /// What a waiting [event] says, without spoiling it for the time when it is
  /// sent. Null if it is no message, or cannot be read or believed here. It can
  /// still be cancelled.
  Future<WaitingMessage?> read(DelayedEvent event) => quietly(() async {
    final room = _client.getRoomById(RoomId(event.roomId));
    final content = event.content;
    if (room == null || content == null || !event.isMessage) return null;
    return event.type == EventTypes.Message
        ? (content: content, protection: Protection.none)
        : await _client.encryption?.readWaiting(room, content);
  });

  /// Ends what waits here. What the server has stays there.
  void close() {
    if (!_closed.isCompleted) _closed.complete();
  }

  static const _over = AccountException(AccountFailure.wrongState);

  Future<T> _inTurn<T>(Future<T> Function() request) {
    final done = _turn.then((_) => request());
    _turn = done.then<void>((_) {}, onError: (_) {});
    return done;
  }

  Future<T> _patiently<T>(Future<T> Function() request) async {
    var waited = Duration.zero;
    while (true) {
      if (_sinceLast.isRunning) await _pause(gap - _sinceLast.elapsed);
      if (_closed.isCompleted) throw _over;
      try {
        return await request();
      } on _Limit catch (limit) {
        waited += limit.pause;
        if (waited > patience) {
          throw const AccountException(AccountFailure.tooManyAttempts);
        }
        await _pause(limit.pause);
      } finally {
        _sinceLast
          ..reset()
          ..start();
      }
    }
  }

  Future<void> _pause(Duration time) async {
    if (time > Duration.zero) {
      await Future.any([_closed.future, Future<void>.delayed(time)]);
    }
  }

  Future<Map<String, Object?>> _ask(
    String method,
    String path, [
    Map<String, Object?>? body,
  ]) async {
    final answer = jsonDecode(
      utf8.decode(await _fetch(method, path, body: body)),
    );
    if (answer is Map<String, Object?>) return answer;
    throw const AccountException(AccountFailure.unexpected);
  }

  Future<Uint8List> _fetch(
    String method,
    String path, {
    Map<String, Object?>? body,
    int most = _maxAnswer,
  }) => () async {
    final request =
        Request(
            method,
            _client.baseUri!.resolveUri(Uri.parse('_matrix/client/$path')),
          )
          ..headers['authorization'] = 'Bearer ${_client.bearerToken!}'
          ..headers['content-type'] = 'application/json';
    if (body != null) request.bodyBytes = utf8.encode(jsonEncode(body));
    final response = await _client.httpClient.send(request);
    _readClock(response.headers['date']);
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      bytes.add(chunk);
      if (bytes.length > most) {
        throw const AccountException(AccountFailure.unexpected);
      }
    }
    final answer = bytes.takeBytes();
    switch (response.statusCode) {
      case 200:
        return answer;
      case 409:
        throw const _Conflict();
      case 429:
        throw _Limit(_limitIn(answer, response.headers['retry-after']));
      case 404 || 405 when _errorIn(answer)['errcode'] != 'M_NOT_FOUND':
        // Synapse before 1.164 says that it can do it, but only in the way
        // that is not used here.
        _family = null;
        throw const AccountException.refused(RefusalReason.notSupported);
      default:
        _client.unexpectedResponse(response, answer);
    }
  }().timeout(_timeout);

  void _readClock(String? date) {
    if (date == null) return;
    try {
      _clockError = HttpDate.parse(date).difference(_now());
    } on Exception {
      // Not a time. The one from before stays.
    }
  }

  static Duration _limitIn(Uint8List body, String? header) {
    final millis = _errorIn(body)['retry_after_ms'];
    return Duration(
      milliseconds: switch (millis) {
        final int millis => millis,
        // As the specification has it.
        _ => min(int.tryParse(header ?? '') ?? 5, 1000000000) * 1000,
      }.clamp(100, 1000000000000),
    );
  }

  /// Empty if it comes from something that stands before the server.
  static Map<String, Object?> _errorIn(Uint8List body) {
    try {
      final error = jsonDecode(utf8.decode(body));
      return error is Map<String, Object?> ? error : const {};
    } on FormatException {
      return const {};
    }
  }
}

/// The server asks to wait.
final class _Limit implements Exception {
  const _Limit(this.pause);

  final Duration pause;
}

/// It has ended in another way.
final class _Conflict implements Exception {
  const _Conflict();
}
