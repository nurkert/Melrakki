// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import 'attachment_event.dart';
import 'file_crypto.dart';
import 'file_store.dart';
import 'links.dart';
import 'matrix_client.dart';
import 'quiet.dart';
import 'secure_http.dart';

/// Ends a transfer for a reason the user is told.
final class _Problem implements Exception {
  const _Problem(this.problem);

  final AttachmentProblem problem;
}

final class _Transfer {
  _Transfer(int? total) : progress = AttachmentProgress(0, total);

  final aborted = Completer<void>();
  final _lastNews = Stopwatch()..start();
  AttachmentProgress progress;
  Future<StoredFile?>? result;

  void abort() {
    if (!aborted.isCompleted) aborted.complete();
  }

  /// Whether it is time to show the progress again.
  bool advance(int done) {
    progress = AttachmentProgress(done, progress.total);
    if (done != progress.total && _lastNews.elapsedMilliseconds < 100) {
      return false;
    }
    _lastNews.reset();
    return true;
  }
}

/// Lets only so many work at the same time.
final class _Lanes {
  _Lanes(this._free);

  int _free;
  final _waiting = <Completer<void>>[];

  Future<T> run<T>(Future<T> Function() work) async {
    if (_free == 0) {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future;
    } else {
      _free--;
    }
    try {
      return await work();
    } finally {
      _waiting.isEmpty ? _free++ : _waiting.removeAt(0).complete();
    }
  }
}

/// Brings files from the server and to it, as long as one session lasts.
///
/// Matrix cannot go on with half a file, so what is interrupted begins again.
final class FileTransfers {
  FileTransfers(this.store, this._http, this._crypto);

  /// Largest small picture. Senders make them of a few hundred KB at most.
  static const _largestPreview = 5 * 1000 * 1000;
  static const _patience = Duration(seconds: 60);

  /// The server may work on a file before it answers.
  static const _answerPatience = Duration(minutes: 5);
  static const _maxHops = 3;
  static const _maxError = 64 * 1024;

  /// So often is a file sent to a server that does answer other questions.
  static const _maxFailures = 8;

  final FileStore store;

  /// Not the one of the SDK, which ends every request after a while.
  final SecureHttpClient _http;
  final FileCrypto _crypto;

  late final MatrixClient client;

  void attach(MatrixClient client) {
    this.client = client;
    store.accountOf = () => client.userID ?? '';
  }

  final _running = <FileKey, _Transfer>{};
  final _problems = <FileKey, (AttachmentProblem, DateTime)>{};
  final _changes = StreamController<FileKey>.broadcast();
  final _small = _Lanes(4);

  /// A large file fills the memory several times.
  final _large = _Lanes(1);
  final _stopped = Completer<void>();

  /// What has begun, gone on, ended, or was deleted.
  Stream<FileKey> get changes => _changes.stream;

  AttachmentProgress? progressOf(FileKey key) => _running[key]?.progress;

  AttachmentProblem? problemOf(FileKey key) => _problems[key]?.$1;

  void _changed(FileKey key) {
    if (!_changes.isClosed) _changes.add(key);
  }

  void _setProblem(FileKey key, AttachmentProblem? problem) {
    problem == null
        ? _problems.remove(key)
        : _problems[key] = (problem, DateTime.now());
    _changed(key);
  }

  /// Null if it did not work, see [problemOf]. Unless it [isAsked] for, not
  /// more is loaded than the sender has announced, and what has failed is left
  /// alone for a while.
  Future<StoredFile?> load(
    FileKey key,
    RemotePart? remote, {
    required bool isAsked,
  }) async {
    if (_stopped.isCompleted) return null;
    if (_running[key] case final running?) {
      final file = await running.result;
      if (file != null || !isAsked || running.aborted.isCompleted) return file;
    }
    if (_problems[key] case (final problem, final time) when !isAsked) {
      final canChange = problem == AttachmentProblem.unreachable;
      if (!canChange || DateTime.now().difference(time) < _patience) {
        return null;
      }
    }
    if (_running[key] case final running?) return running.result;
    if (remote == null) {
      _setProblem(key, AttachmentProblem.missing);
      return null;
    }
    final transfer = _running[key] = _Transfer(remote.size);
    _setProblem(key, null);
    return transfer.result = _load(key, remote, transfer, isAsked: isAsked);
  }

  Future<StoredFile?> _load(
    FileKey key,
    RemotePart remote,
    _Transfer transfer, {
    required bool isAsked,
  }) async {
    final largest = key.part == AttachmentPart.preview
        ? _largestPreview
        : ChatAttachments.largest;
    final size = remote.size ?? largest;
    AttachmentProblem? problem;
    try {
      if (await store.find(key) case final file?) return file;
      final lanes = size <= largestUnasked ? _small : _large;
      return await lanes.run(() async {
        if (transfer.aborted.isCompleted) return null;
        final (:bytes, size: announced) = await _download(
          key,
          remote,
          transfer,
          isAsked || key.part == AttachmentPart.preview
              ? largest
              : min(size, largest),
        );
        final secret = remote.secret;
        if (secret == null) return store.add(key, bytes);
        final opened = await _crypto.decrypt(
          bytes,
          announced,
          key: secret.key,
          iv: secret.iv,
          hash: secret.hash,
        );
        if (opened == null) throw const _Problem(AttachmentProblem.damaged);
        // The message can be deleted, or the session over by now.
        if (transfer.aborted.isCompleted) return null;
        return store.add(key, Stream.value(opened));
      });
    } catch (e) {
      if (!transfer.aborted.isCompleted) {
        problem = _problemOf(e, isUpload: false);
      }
      transfer.abort(); // the request may go on
      return null;
    } finally {
      _running.remove(key);
      _setProblem(key, problem);
    }
  }

  static AttachmentProblem _problemOf(Object error, {required bool isUpload}) =>
      switch (error) {
        _Problem(:final problem) => problem,
        MatrixException(error: MatrixError.M_TOO_LARGE) =>
          AttachmentProblem.tooLarge,
        MatrixException(errcode: 'M_LIMIT_EXCEEDED' || 'M_NOT_YET_UPLOADED') =>
          AttachmentProblem.unreachable,
        _ when failureOf(error) == AccountFailure.unreachable =>
          AttachmentProblem.unreachable,
        _ => isUpload ? AttachmentProblem.refused : AttachmentProblem.missing,
      };

  /// At most [limit] bytes, whatever the server announces. The size is only
  /// what it says.
  Future<({Stream<Uint8List> bytes, int size})> _download(
    FileKey key,
    RemotePart remote,
    _Transfer transfer,
    int limit,
  ) async {
    var url = remote.isMadeByServer
        ? await remote.address.getThumbnailUri(
            client,
            width: 800,
            height: 800,
            method: ThumbnailMethod.scale,
            animated: null,
          )
        : await remote.address.getDownloadUri(client);
    for (var hops = 0; ; hops++) {
      final request = http.AbortableRequest(
        'GET',
        url,
        abortTrigger: transfer.aborted.future,
      );
      // Servers may keep their files elsewhere. The token stays at home.
      if (hops == 0) {
        request.headers['authorization'] = 'Bearer ${client.bearerToken!}';
      }
      final response = await _http.send(request).timeout(_patience);
      final target = response.headers['location'];
      if (response.isRedirect && target != null && hops < _maxHops) {
        unawaited(response.stream.listen((_) {}).cancel());
        url = url.resolve(target);
        continue;
      }
      if (response.statusCode != 200) await _fail(response);
      final size = response.contentLength ?? 0;
      if (size > limit) {
        unawaited(response.stream.listen((_) {}).cancel());
        throw const _Problem(AttachmentProblem.tooLarge);
      }
      return (
        bytes: _read(response, limit, (done) {
          if (transfer.advance(done)) _changed(key);
        }),
        size: size,
      );
    }
  }

  static Stream<Uint8List> _read(
    http.StreamedResponse response,
    int limit, [
    void Function(int done)? onProgress,
  ]) async* {
    var size = 0;
    await for (final chunk in response.stream.timeout(_patience)) {
      size += chunk.length;
      if (size > limit) throw const _Problem(AttachmentProblem.tooLarge);
      yield chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
      onProgress?.call(size);
    }
  }

  static Future<Uint8List> _readError(http.StreamedResponse response) async {
    final bytes = BytesBuilder(copy: false);
    await _read(response, _maxError).forEach(bytes.add);
    return bytes.takeBytes();
  }

  Future<Never> _fail(http.StreamedResponse response) async {
    // What stands before a server says it in its own words.
    if (response.statusCode == 413) {
      unawaited(response.stream.listen((_) {}).cancel());
      throw const _Problem(AttachmentProblem.tooLarge);
    }
    client.unexpectedResponse(response, await _readError(response));
  }

  /// Ends loading, without a problem.
  void cancel(FileKey key) => _running[key]?.abort();

  /// The [content] of an own message as others get it. First sends its files,
  /// if the server does not have them, and goes on trying until it has.
  ///
  /// Called when it is the turn of the message, so it keeps its place among
  /// the others of the chat.
  Future<Map<String, Object?>> complete(
    Room room,
    Map<String, Object?> content, {
    required bool isEncrypted,
  }) async {
    final edited = content.tryGetMap<String, Object?>('m.new_content');
    if (edited != null) {
      content = {
        ...content,
        'm.new_content': await complete(room, edited, isEncrypted: isEncrypted),
      };
    }
    final id = content[waitingFiles];
    if (id is! String) return content;
    try {
      return await _withFiles(room, id, content, isEncrypted: isEncrypted);
    } catch (_) {
      // Never answered, so the message stays marked as unsent.
      if (_stopped.isCompleted) return Completer<Never>().future;
      rethrow;
    }
  }

  Future<Map<String, Object?>> _withFiles(
    Room room,
    String id,
    Map<String, Object?> content, {
    required bool isEncrypted,
  }) async {
    final info = content.tryGetMap<String, Object?>('info');
    Future<Object> source(AttachmentPart part) =>
        _sourceOf(room, id, part, content, isEncrypted: isEncrypted);
    return withSources(
      content,
      await source(AttachmentPart.full),
      info?['thumbnail_info'] is Map
          ? await source(AttachmentPart.preview)
          : null,
    );
  }

  /// Ends the message for good. The SDK would try again after anything else.
  static MatrixException get _refused =>
      MatrixException.fromJson({'errcode': 'M_FORBIDDEN'});

  Future<Object> _sourceOf(
    Room room,
    String id,
    AttachmentPart part,
    Map<String, Object?> content, {
    required bool isEncrypted,
  }) async {
    // An edit can follow when the message is sent.
    final sent = await client.sentIdOf(room, id) ?? id;
    final key = (chatId: room.id as String, messageId: sent, part: part);
    final known = await store.sourceOf(key);
    if (known != null) {
      final source = jsonDecode(known) as Object;
      // A plain file must not get into a chat that was encrypted meanwhile.
      if (source is Map == isEncrypted) return source;
    }
    for (var failures = 1; ; failures++) {
      final file = await store.find(key);
      if (file == null || client.isCancelledId(id)) throw _refused;
      final transfer = _running[key] = _Transfer(file.size);
      _setProblem(key, null);
      Object? error;
      try {
        final source = await _upload(
          key,
          file,
          transfer,
          content,
          isEncrypted: isEncrypted,
        );
        await store.setSource(key, jsonEncode(source));
        return source;
      } catch (e) {
        error = e;
      } finally {
        _running.remove(key);
        _changed(key);
      }
      if (_stopped.isCompleted || client.isCancelledId(id)) throw _refused;
      final problem = _problemOf(error, isUpload: true);
      if (problem != AttachmentProblem.unreachable ||
          failures >= _maxFailures) {
        // Shown with the file, whichever part it was.
        _setProblem((
          chatId: key.chatId,
          messageId: key.messageId,
          part: AttachmentPart.full,
        ), problem);
        throw _refused;
      }
      await _waitForServer(limitOf(error) ?? waitAfter(failures), id);
      if (_stopped.isCompleted) throw _refused;
    }
  }

  /// Until the server has answered again and [pause] is over, or nobody waits
  /// any more.
  Future<void> _waitForServer(Duration pause, String id) => Future.any([
    _stopped.future,
    client.cancelled(id),
    Future.wait([
      client.onSyncStatus.stream.firstWhere(
        (s) => s.status == SyncStatus.finished,
      ),
      Future<void>.delayed(pause),
    ]),
  ]);

  Future<Object> _upload(
    FileKey key,
    StoredFile file,
    _Transfer transfer,
    Map<String, Object?> content, {
    required bool isEncrypted,
  }) async {
    final limit = _limit ?? await uploadLimit();
    if (limit != null && file.size > limit) {
      throw const _Problem(AttachmentProblem.tooLarge);
    }
    final encrypted = isEncrypted
        ? await _crypto.encrypt(store.readPieces(file), file.size)
        : null;
    if (transfer.aborted.isCompleted) throw http.RequestAbortedException();
    // The server learns nothing about an encrypted file but its size.
    final name = content['filename'];
    final info = content.tryGetMap<String, Object?>('info');
    final type = switch (key.part) {
      AttachmentPart.full => info,
      AttachmentPart.preview => info?['thumbnail_info'] as Map?,
    }?['mimetype'];
    final request =
        _UploadRequest(
            client.baseUri!.resolveUri(
              Uri(
                path: '_matrix/media/v3/upload',
                queryParameters:
                    isEncrypted ||
                        name is! String ||
                        key.part == AttachmentPart.preview
                    ? null
                    : {'filename': name},
              ),
            ),
            encrypted == null
                ? store.readPieces(file)
                : Stream.value(encrypted.data),
            file.size,
            transfer,
            (done) {
              if (transfer.advance(done)) _changed(key);
            },
          )
          ..headers['authorization'] = 'Bearer ${client.bearerToken!}'
          ..headers['content-type'] = isEncrypted || type is! String
              ? 'application/octet-stream'
              : type;
    final response = await request.watched(_http.send(request));
    if (response.statusCode != 200) await _fail(response);
    final answer = jsonDecode(utf8.decode(await _readError(response)));
    final address = answer is Map ? mediaAddress(answer['content_uri']) : null;
    if (address == null) throw const _Problem(AttachmentProblem.refused);
    return encrypted == null ? '$address' : describe(encrypted, address);
  }

  int? _limit;

  Future<int?> uploadLimit() async {
    try {
      final config = await client.getConfig().timeout(_patience);
      final size = config.mUploadSize;
      return _limit = size == null || size <= 0
          ? null
          : min(size, ChatAttachments.largest);
    } catch (_) {
      return _limit;
    }
  }

  /// Ends everything about a message that was deleted or taken back.
  Future<void> forget(String chatId, String messageId) async {
    for (final part in AttachmentPart.values) {
      final key = (chatId: chatId, messageId: messageId, part: part);
      _running[key]?.abort();
      _problems.remove(key);
    }
    await store.removeMessage(chatId, messageId);
    for (final part in AttachmentPart.values) {
      _changed((chatId: chatId, messageId: messageId, part: part));
    }
  }

  Future<void> forgetChat(String chatId) async {
    for (final MapEntry(:key, :value) in _running.entries) {
      if (key.chatId == chatId) value.abort();
    }
    _problems.removeWhere((key, _) => key.chatId == chatId);
    await store.removeChat(chatId);
  }

  Future<void> markSent(String chatId, String before, String after) =>
      store.markSent(chatId, before, after);

  /// What does not end now ends without an effect. The bytes of a file are held
  /// by nobody else.
  void stop() {
    if (_stopped.isCompleted) return;
    _stopped.complete();
    for (final transfer in _running.values) {
      transfer.abort();
    }
    unawaited(_changes.close());
  }
}

/// Tells how far it has come, and ends if it does not get on.
final class _UploadRequest extends http.BaseRequest with http.Abortable {
  _UploadRequest(Uri url, this._bytes, int size, this._transfer, this._onSent)
    : super('POST', url) {
    contentLength = size;
  }

  static const _pieceSize = 64 * 1024;

  final Stream<Uint8List> _bytes;
  final _Transfer _transfer;
  final void Function(int done) _onSent;
  Timer? _timer;

  @override
  Future<void>? get abortTrigger => _transfer.aborted.future;

  @override
  http.ByteStream finalize() {
    super.finalize();
    return http.ByteStream(_pieces());
  }

  Stream<List<int>> _pieces() async* {
    var done = 0;
    await for (final bytes in _bytes) {
      for (var start = 0; start < bytes.length; start += _pieceSize) {
        _limit(FileTransfers._patience);
        final end = min(start + _pieceSize, bytes.length);
        yield Uint8List.sublistView(bytes, start, end);
        _onSent(done += end - start);
      }
    }
    _limit(FileTransfers._answerPatience);
  }

  void _limit(Duration patience) {
    _timer?.cancel();
    _timer = Timer(patience, _transfer.abort);
  }

  Future<http.StreamedResponse> watched(
    Future<http.StreamedResponse> response,
  ) {
    _timer ??= Timer(FileTransfers._patience, _transfer.abort);
    return response.whenComplete(() => _timer?.cancel());
  }
}
