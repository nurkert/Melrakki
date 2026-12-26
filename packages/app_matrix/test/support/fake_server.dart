// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:http/http.dart';

import 'storage.dart';

const userId = '@alice:example.test';
const password = 'invented password';
const roomId = '!room:example.test';

typedef Call = ({
  String method,
  String path,
  Uri url,
  Map<String, Object?> body,
  Map<String, String> headers,
});
typedef Answer = FutureOr<(int, Object)?> Function(Call call);

/// Answers like a Matrix server in the cases a real one cannot be brought to.
/// It holds no keys and says nothing about encryption between devices.
final class FakeServer extends BaseClient {
  final calls = <Call>[];

  /// What was uploaded, by its address.
  final files = <String, List<int>>{};

  /// Answers by the start of the path, before the usual ones.
  final overrides = <String, Answer>{};
  final _syncs = StreamController<void>.broadcast();
  final _pending = <Map<String, Object?>>[];

  /// The last news, and the position from which they were asked for.
  (String, Map<String, Object?>)? _told;
  final _members = <Map<String, Object?>>[];
  var isOnline = true;

  /// What it says about the time, if anything.
  DateTime? date;

  /// Whether it takes the bytes of an upload.
  var readsUploads = true;

  /// How long it takes for each piece of them.
  var uploadPause = Duration.zero;
  var stoppedUploads = 0;
  var _uploaded = const <int>[];
  var _logins = 0;
  var _batch = 0;

  /// Null while no token is valid.
  String? validToken;

  /// With this, an invalid token is a soft logout.
  var softLogout = false;

  Iterable<Call> called(String start) =>
      calls.where((c) => c.path.startsWith(start));

  /// Delivers [update] with the next sync.
  void push(Map<String, Object?> update) {
    _pending.add(update);
    _syncs.add(null);
  }

  void pushRoom({
    List<Map<String, Object?>> state = const [],
    List<Map<String, Object?>> timeline = const [],
    List<String>? heroes,
    int? unread,
    int? highlights,

    /// Set when messages before [timeline] were left out.
    String? gapFrom,
  }) {
    _members.addAll(state.where((e) => e['type'] == 'm.room.member'));
    push({
      'rooms': {
        'join': {
          roomId: {
            'summary': {
              'm.joined_member_count': 1,
              'm.invited_member_count': 0,
              'm.heroes': ?heroes,
            },
            if (unread != null || highlights != null)
              'unread_notifications': {
                'notification_count': unread ?? 0,
                'highlight_count': highlights ?? 0,
              },
            'state': {'events': state},
            'timeline': {
              'events': timeline,
              'limited': gapFrom != null,
              'prev_batch': gapFrom ?? 'before',
            },
          },
        },
      },
    });
  }

  /// What is not kept as an event, such as who is writing.
  void pushEphemeral(String type, Map<String, Object?> content) =>
      _pushOther('ephemeral', type, content);

  void pushAccountData(String type, Map<String, Object?> content) =>
      _pushOther('account_data', type, content);

  /// For the account and not for a chat.
  void pushAccountDataOfAll(String type, Map<String, Object?> content) => push({
    'account_data': {
      'events': [
        {'type': type, 'content': content},
      ],
    },
  });

  void _pushOther(String part, String type, Map<String, Object?> content) =>
      push({
        'rooms': {
          'join': {
            roomId: {
              part: {
                'events': [
                  {'type': type, 'content': content},
                ],
              },
            },
          },
        },
      });

  /// An invitation as [inviter]'s server describes it.
  void pushInvite({
    String chat = '!invited:example.test',
    String inviter = '@bob:example.test',
    bool isDirect = false,
    List<Map<String, Object?>> state = const [],
  }) => push({
    'rooms': {
      'invite': {
        chat: {
          'invite_state': {
            'events': [
              ...state,
              {
                'type': 'm.room.member',
                'sender': inviter,
                'state_key': userId,
                'content': {'membership': 'invite', 'is_direct': isDirect},
              },
            ],
          },
        },
      },
    },
  });

  /// Something for a chat that is not [roomId].
  void pushOther(
    String part,
    String chat, [
    Map<String, Object?> update = const {},
  ]) => push({
    'rooms': {
      part: {chat: update},
    },
  });

  /// Has every state that is set come back with the next sync, as a real
  /// server does.
  void echoState() {
    overrides['/rooms/${Uri.encodeComponent(roomId)}/state/'] = (call) {
      if (call.method != 'PUT') {
        return (404, {'errcode': 'M_NOT_FOUND'});
      }
      final type = Uri.decodeComponent(call.path.split('/')[4]);
      final set = event(type, call.body, stateKey: '');
      pushRoom(timeline: [set]);
      return (200, {'event_id': set['event_id']!});
    };
  }

  /// The SDK then deletes the chat and everything it knew about it.
  void pushLeave() => push({
    'rooms': {
      'leave': {roomId: <String, Object?>{}},
    },
  });

  void pushDevicesChanged(String user) => push({
    'device_lists': {
      'changed': [user],
    },
  });

  void endSession({required bool soft}) {
    validToken = null;
    softLogout = soft;
    _syncs.add(null);
  }

  @override
  Future<StreamedResponse> send(BaseRequest request) async {
    if (!isOnline) throw const SocketException('offline');
    final isUpload = request.url.path.endsWith('/media/v3/upload');
    if (isUpload && !readsUploads) {
      stoppedUploads++;
      await (request as Abortable).abortTrigger;
      throw RequestAbortedException(request.url);
    }
    var sent = request.finalize() as Stream<List<int>>;
    if (isUpload && uploadPause > Duration.zero) {
      sent = sent.asyncMap((piece) => Future.delayed(uploadPause, () => piece));
    }
    final bytes = await ByteStream(sent).toBytes();
    final Call call = (
      method: request.method,
      path: request.url.path.replaceFirst(
        RegExp(r'^/_matrix/client/v[13]'),
        '',
      ),
      url: request.url,
      body: bytes.isEmpty || isUpload
          ? {}
          : '${request.headers['content-type']}'.contains('form')
          ? Uri.splitQueryString(utf8.decode(bytes))
          : jsonDecode(utf8.decode(bytes)) as Map<String, Object?>,
      headers: {...request.headers},
    );
    calls.add(call);
    if (isUpload) _uploaded = bytes;
    final override = overrides.entries
        .where((e) => call.path.startsWith(e.key))
        .firstOrNull;
    final aborted = request is Abortable
        ? request.abortTrigger?.then<Never>(
            (_) => throw RequestAbortedException(request.url),
          )
        : null;
    aborted?.ignore();
    final answer = Future(
      () async =>
          await override?.value(call) ??
          (_needsToken(call) && !_hasToken(request)
              ? _unknownToken
              : await _answer(call, request)),
    );
    final (status, body) = await Future.any([answer, ?aborted]);
    return StreamedResponse(
      switch (body) {
        final Stream<List<int>> stream => ByteStream(_until(aborted, stream)),
        final Uint8List bytes => ByteStream.fromBytes(bytes),
        final String text => ByteStream.fromBytes(utf8.encode(text)),
        _ => ByteStream.fromBytes(utf8.encode(jsonEncode(body))),
      },
      status,
      request: request,
      isRedirect: status ~/ 100 == 3,
      headers: {
        if (status ~/ 100 == 3) 'location': body as String,
        if (date case final date?) 'date': HttpDate.format(date),
      },
    );
  }

  static Stream<List<int>> _until(
    Future<Never>? aborted,
    Stream<List<int>> stream,
  ) async* {
    final chunks = StreamIterator(stream);
    try {
      while (await Future.any([chunks.moveNext(), ?aborted])) {
        yield chunks.current;
      }
    } finally {
      unawaited(chunks.cancel());
    }
  }

  bool _needsToken(Call call) =>
      call.path != '/login' &&
      call.path != '/auth_metadata' &&
      !call.path.contains('/versions') &&
      !call.path.startsWith('/.well-known');

  bool _hasToken(BaseRequest request) =>
      validToken != null &&
      request.headers['authorization'] == 'Bearer $validToken';

  (int, Object) get _unknownToken => (
    401,
    {'errcode': 'M_UNKNOWN_TOKEN', if (softLogout) 'soft_logout': true},
  );

  Future<(int, Object)> _answer(Call call, BaseRequest request) async {
    final Call(:method, :path, :body) = call;
    if (path.startsWith('/.well-known')) return (404, 'nothing here');
    if (path == '/_matrix/client/versions') {
      return (
        200,
        {
          'versions': ['v1.11'],
        },
      );
    }
    if (path == '/auth_metadata') {
      return (404, {'errcode': 'M_UNRECOGNIZED'});
    }
    if (path == '/login' && method == 'GET') {
      return (
        200,
        {
          'flows': [
            {'type': 'm.login.password'},
            {'type': 'm.login.sso'},
            {'type': 'invented.other'},
          ],
        },
      );
    }
    if (path == '/login') {
      if (body['password'] != password) {
        return (403, {'errcode': 'M_FORBIDDEN'});
      }
      validToken = 'invented-token-${++_logins}';
      return (
        200,
        {
          'access_token': validToken!,
          'user_id': userId,
          'device_id': body['device_id'] ?? 'FAKEDEVICE',
        },
      );
    }
    if (path == '/logout') {
      validToken = null;
      return (200, <String, Object?>{});
    }
    if (path == '/keys/upload') {
      final keys = body['one_time_keys'] as Map<String, Object?>?;
      return (
        200,
        {
          'one_time_key_counts': {'signed_curve25519': keys?.length ?? 0},
        },
      );
    }
    if (path == '/keys/query') {
      return (200, {'device_keys': <String, Object?>{}});
    }
    if (path == '/sync') return _sync(request);
    if (path.endsWith('/filter')) return (200, {'filter_id': 'filter'});
    if (path == '/_matrix/media/v3/upload') {
      final address = 'mxc://example.test/file${files.length}';
      files[address] = _uploaded;
      return (200, {'content_uri': address});
    }
    if (path.startsWith('/media/download/')) {
      final file = files['mxc://${path.split('/').skip(3).join('/')}'];
      return file == null
          ? (404, {'errcode': 'M_NOT_FOUND'})
          : (200, Uint8List.fromList(file));
    }
    if (path == '/createRoom') return (200, {'room_id': roomId});
    if (path.endsWith('/members')) return (200, {'chunk': _members});
    if (path.contains('/relations/')) {
      return (200, {'chunk': <Object?>[]});
    }
    if (path.contains('/event/') ||
        path.contains('/state/') && method == 'GET') {
      return (404, {'errcode': 'M_NOT_FOUND'});
    }
    // Nobody has an identity, a backup or anything else of their own.
    if (method == 'GET' &&
        (path.contains('/account_data/') || path == '/room_keys/version')) {
      return (404, {'errcode': 'M_NOT_FOUND'});
    }
    if (path.contains('/send/') ||
        path.contains('/state/') ||
        path.contains('/redact/')) {
      return (200, {'event_id': '\$${path.split('/').last}'});
    }
    return (200, <String, Object?>{});
  }

  Future<(int, Object)> _sync(BaseRequest request) async {
    final query = request.url.queryParameters;
    var isAborted = false;
    if (request case Abortable(:final abortTrigger?)) {
      unawaited(abortTrigger.then((_) => isAborted = true));
    }
    final since = query['since'];
    // Who asks from the same position again has not got the answer, or could
    // not keep it. A real server says the same once more.
    if (_told case (final position, final news) when position == since) {
      _pending.insert(0, news);
      _told = null;
    }
    if (_pending.isEmpty && since != null && query['timeout'] != '0') {
      await _syncs.stream.first.timeout(
        const Duration(seconds: 25),
        onTimeout: () {},
      );
      if (!isOnline) throw const SocketException('offline');
      if (!_hasToken(request)) return _unknownToken;
      // Nobody reads this one, so a real server would say the same again.
      if (isAborted) return (200, <String, Object?>{});
    }
    final news = _pending.isEmpty ? null : _pending.removeAt(0);
    if (since != null) _told = news == null ? null : (since, news);
    return (
      200,
      {
        'next_batch': 'batch${_batch++}',
        'device_one_time_keys_count': {'signed_curve25519': 100},
        'device_unused_fallback_key_types': ['signed_curve25519'],
        ...?news,
      },
    );
  }

  void goOffline() {
    isOnline = false;
    _syncs.add(null);
  }

  /// The client closes when an account does; the server lives on. What it still
  /// waits for ends, so that it takes nothing meant for the next one.
  @override
  void close() {
    if (_pending.isEmpty) _syncs.add(null);
  }
}

extension FakeSession on ChatAccount {
  Future<void> signInTo(FakeServer server) async {
    await signIn(
      await findServer('example.test'),
      user: 'alice',
      password: password,
      deviceName: 'Test',
    );
    await reaches(AccountState.online);
  }

  /// A chat of Alice alone, encrypted only if [state] says so.
  Future<void> receiveChat(
    FakeServer server,
    List<Map<String, Object?>> timeline, {
    List<Map<String, Object?>> state = const [],
  }) async {
    server.pushRoom(
      state: [
        event('m.room.create', {}, stateKey: ''),
        member(userId, name: 'Alice'),
        event('m.room.name', {'name': 'Invented'}, stateKey: ''),
        ...state,
      ],
      timeline: timeline,
    );
    await until(chatUpdates, () => chats, (chats) => chats.isNotEmpty);
  }
}

var _events = 0;

Map<String, Object?> event(
  String type,
  Map<String, Object?> content, {
  String sender = userId,
  String? stateKey,
  Map<String, Object?>? unsigned,
}) => {
  'type': type,
  'content': content,
  'sender': sender,
  'event_id': '\$event${_events++}',
  'origin_server_ts': DateTime.now().millisecondsSinceEpoch,
  'state_key': ?stateKey,
  'unsigned': ?unsigned,
};

Map<String, Object?> member(String id, {String? name}) => event(
  'm.room.member',
  {'membership': 'join', 'displayname': ?name},
  sender: id,
  stateKey: id,
);

Map<String, Object?> encryption([String? algorithm = 'm.megolm.v1.aes-sha2']) =>
    event('m.room.encryption', {'algorithm': ?algorithm}, stateKey: '');

Map<String, Object?> text(String body, {String sender = userId}) => event(
  'm.room.message',
  {'msgtype': 'm.text', 'body': body},
  sender: sender,
);

Map<String, Object?> edit(
  Object? target,
  String body, {
  String sender = userId,
}) => event('m.room.message', {
  'msgtype': 'm.text',
  'body': '* $body',
  'm.new_content': {'msgtype': 'm.text', 'body': body},
  'm.relates_to': {'rel_type': 'm.replace', 'event_id': target},
}, sender: sender);

Map<String, Object?> reaction(
  Object? target,
  Object? symbol, {
  String sender = userId,
}) => event('m.reaction', {
  'm.relates_to': {
    'rel_type': 'm.annotation',
    'event_id': target,
    'key': symbol,
  },
}, sender: sender);

Map<String, Object?> reply(
  Object? target,
  String body, {
  String sender = userId,
}) => event('m.room.message', {
  'msgtype': 'm.text',
  'body': body,
  'm.relates_to': {
    'm.in_reply_to': {'event_id': target},
  },
}, sender: sender);

Map<String, Object?> redaction(
  Object? target, {
  String sender = userId,
  Object? reason,
}) => {
  ...event('m.room.redaction', {
    'redacts': target,
    'reason': ?reason,
  }, sender: sender),
  'redacts': target,
};
