// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'attachment_event.dart';
import 'file_store.dart';
import 'file_transfers.dart';
import 'link_preview_event.dart';
import 'matrix_client.dart';
import 'media_previews.dart';
import 'media_types.dart';
import 'message_index.dart';
import 'quiet.dart';
import 'sticker_event.dart';

final class _OpenedFile implements AttachmentFile {
  _OpenedFile(this._store, this._file, this.kind, this.type);

  final FileStore _store;
  final StoredFile _file;

  @override
  final AttachmentKind kind;
  @override
  final String? type;

  @override
  int get size => _file.size;

  @override
  Future<Uint8List> read(int start, int length) => quietly(
    () async =>
        await _store.read(_file, start, length) ??
        (throw const AccountException.refused(RefusalReason.notFound)),
  );

  @override
  Future<Uint8List> readAll() => read(0, size);
}

/// Whether the server takes one, if the user may write in [room]. In an
/// encrypted chat it does not see what is sent.
bool canSendStickers(Room room) =>
    room.encrypted || room.canSendEvent(EventTypes.Sticker);

final class TimelineAttachments implements ChatAttachments {
  TimelineAttachments(this._client, this._room, this._index, this._prepare);

  final MatrixClient _client;
  final Room _room;
  final MessageIndex _index;

  /// What a new message says besides its content. Fails if none can be sent.
  final Future<Map<String, Object?>> Function(SendTarget target) _prepare;

  final _watchers =
      <MultiStreamController<AttachmentStatus>, void Function()>{};
  var _isClosed = false;

  FileTransfers get _files => _client.files;

  @override
  bool isWithStrangers = true;

  @override
  bool get loadsByItself => !isWithStrangers && allowsPreviews(_room);

  /// As it was told last.
  bool? _loadedByItself;

  /// Looks once into everything that is stored, and notes the answer: the
  /// message can be out of sight the next time.
  Future<void> lookWhoIsHere() async {
    final me = _client.userID!;
    final created = _room.getState(EventTypes.RoomCreate)?.senderId == me;
    if (created || await _files.store.isWrittenChat(_room.id)) {
      isWithStrangers = false;
    } else if (await _client.store.hasOwnMessage(_room, me)) {
      await _setKnown();
    }
  }

  Future<void> _setKnown() {
    isWithStrangers = false;
    return _files.store.addWrittenChat(_room.id).onError((_, _) {});
  }

  /// The messages have changed, or what the account allows.
  void refresh() {
    if (isWithStrangers &&
        _index.messages.any((m) => m.delivery == Delivery.sent)) {
      unawaited(_setKnown());
    }
    final now = loadsByItself;
    if (now == _loadedByItself) return;
    final isFirst = _loadedByItself == null;
    _loadedByItself = now;
    if (!isFirst) {
      for (final look in [..._watchers.values]) {
        look();
      }
    }
  }

  FileKey _key(String messageId, AttachmentPart part) => (
    chatId: _room.id,
    messageId: _client.nowCalled(
      _index.messageEvent(messageId)?.eventId ?? messageId,
    ),
    part: part,
  );

  AttachmentContent? _content(String messageId, AttachmentPart part) =>
      part == AttachmentPart.linkPicture
      ? _index.previewFrom(messageId)?.preview.picture
      : switch (_index.message(messageId)?.content) {
          final AttachmentContent content => content,
          StickerContent(:final picture) => picture,
          _ => null,
        };

  Future<AttachmentFile?> _find(String messageId, AttachmentPart part) async {
    final content = _content(messageId, part);
    if (content == null) return null;
    final file = await _files.store.find(_key(messageId, part));
    return file == null ? null : _open(file, content, part);
  }

  Future<AttachmentFile?> _open(
    StoredFile file,
    AttachmentContent content,
    AttachmentPart part,
  ) async {
    final start = await _files.store.read(file, 0, headerSize);
    if (start == null) return null;
    // Reading has to work on a full disk as well.
    unawaited(_files.store.markUsed(file).onError((_, _) {}));
    final (:kind, :type) = typeOf(
      start,
      part == AttachmentPart.preview ? AttachmentKind.picture : content.kind,
    );
    return _OpenedFile(_files.store, file, kind, type);
  }

  @override
  Stream<AttachmentStatus> watch(String messageId, AttachmentPart part) =>
      Stream.multi((controller) {
        if (_isClosed) return unawaited(controller.close());
        var isLooking = false;
        var isOld = false;
        Future<void> look() async {
          isOld = true;
          if (isLooking) return;
          isLooking = true;
          while (isOld && !controller.isClosed) {
            isOld = false;
            final key = _key(messageId, part);
            AttachmentFile? file;
            try {
              file = await _find(messageId, part);
            } catch (_) {
              // Closed meanwhile, or the next change brings it.
            }
            if (isOld || controller.isClosed) continue;
            controller.add(
              AttachmentStatus(
                file: file,
                progress: _files.progressOf(key),
                problem: _files.problemOf(key),
              ),
            );
          }
          isLooking = false;
        }

        final changes = _files.changes
            .where((key) => key == _key(messageId, part))
            .listen((_) => look());
        _watchers[controller] = () => unawaited(look());
        controller.onCancel = () {
          _watchers.remove(controller);
          return changes.cancel();
        };
        unawaited(look());
      });

  @override
  Future<void> loadUnasked(String messageId, AttachmentPart part) =>
      quietly(() async {
        final content = _content(messageId, part);
        if (!loadsByItself || content == null || !loadsUnasked(content, part)) {
          return;
        }
        await _load(messageId, part, isAsked: false);
      });

  @override
  Future<AttachmentFile?> load(String messageId, AttachmentPart part) =>
      quietly(() => _load(messageId, part, isAsked: true));

  Future<AttachmentFile?> _load(
    String messageId,
    AttachmentPart part, {
    required bool isAsked,
  }) async {
    if (_isClosed) throw const AccountException(AccountFailure.wrongState);
    final content = _content(messageId, part);
    if (content == null) return null;
    if (await _find(messageId, part) case final file?) return file;
    final file = await _files.load(
      _key(messageId, part),
      _remote(messageId, part),
      isAsked: isAsked,
      // One that nobody asked for can have to wait for others first.
      isAllowed: () => loadsByItself,
    );
    return file == null ? null : _open(file, content, part);
  }

  RemotePart? _remote(String messageId, AttachmentPart part) {
    if (part == AttachmentPart.linkPicture) {
      final picture = _index.previewFrom(messageId)?.picture;
      return picture == null ? null : linkPictureOf(picture);
    }
    // Of the message itself, whatever an edit says.
    final event = _index.messageEvent(messageId);
    return event == null ? null : remotePart(event.content, part);
  }

  @override
  void cancelLoading(String messageId, AttachmentPart part) {
    // Sending is taken back with the message.
    if (_index.message(messageId)?.delivery == Delivery.sending) return;
    _files.cancel(_key(messageId, part));
  }

  @override
  Future<int?> uploadLimit() => quietly(_files.uploadLimit);

  @override
  Future<void> send(
    List<NewAttachment> files, {
    SendTarget target = SendTarget.main,
  }) => quietly(() async {
    if (files.isEmpty) return;
    final first = await _prepare(target);
    final further = target.replyTo == null
        ? first
        : await _prepare(target.withoutAnswer);
    final waiting = <String, Map<String, Object?>>{};
    try {
      for (final file in files) {
        final id = _client.generateUniqueTransactionId();
        waiting[id] = const {};
        waiting[id] = {
          ...await _store(file, id),
          ...waiting.length == 1 ? first : further,
        };
      }
      for (final MapEntry(key: id, value: content)
          in waiting.entries.toList()) {
        await _client.post(_room, content, id: id);
        waiting.remove(id);
      }
    } finally {
      for (final id in waiting.keys) {
        await _files.forget(_room.id, id).onError((_, _) {});
      }
    }
  });

  /// It goes out as the files of [send] do.
  Future<void> sendSticker(NewSticker sticker, SendTarget target) =>
      quietly(() async {
        // Of a received one, everything but the picture would go with it.
        if (!sticker.picture.isCleaned) throw _refused;
        final said = await _prepare(target);
        if (!canSendStickers(_room)) {
          throw const AccountException.refused(RefusalReason.notAllowed);
        }
        final id = _client.generateUniqueTransactionId();
        var isPosted = false;
        try {
          final stored = await _files.store.add(
            (chatId: _room.id, messageId: id, part: AttachmentPart.full),
            sticker.picture.bytes,
            isUnsent: true,
          );
          final start = await _files.store.read(stored, 0, headerSize);
          final (:kind, :type) = typeOf(
            start ?? Uint8List(0),
            AttachmentKind.picture,
          );
          if (kind != AttachmentKind.picture) throw _refused;
          await _client.post(
            _room,
            {
              ...stickerContentFor(
                sticker,
                id: id,
                size: stored.size,
                type: type!,
              ),
              ...said,
            },
            type: EventTypes.Sticker,
            id: id,
          );
          isPosted = true;
        } finally {
          if (!isPosted) {
            await _files.forget(_room.id, id).onError((_, _) {});
          }
        }
      });

  static const _refused = AccountException.refused(RefusalReason.invalidInput);

  /// Returns the content of the message.
  Future<Map<String, Object?>> _store(NewAttachment file, String id) async {
    FileKey key(AttachmentPart part) =>
        (chatId: _room.id, messageId: id, part: part);
    final store = _files.store;
    final stored = await store.add(
      key(AttachmentPart.full),
      file.bytes,
      isUnsent: true,
    );
    if (file.preview case final preview?) {
      await store.add(
        key(AttachmentPart.preview),
        Stream.value(preview.bytes),
        isUnsent: true,
      );
    }
    final start = await store.read(stored, 0, headerSize) ?? Uint8List(0);
    final (:kind, :type) = typeOf(start, file.kind);
    return contentFor(
      file,
      id: id,
      size: stored.size,
      kind: kind,
      type: type ?? typeByName(cleanFileName(file.name)),
    );
  }

  void close() {
    _isClosed = true;
    for (final watcher in _watchers.keys.toList()) {
      unawaited(watcher.close());
    }
    _watchers.clear();
  }
}
