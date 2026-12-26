// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';

import 'fake_timeline.dart';

/// A file in memory.
base class FakeFile implements AttachmentFile {
  FakeFile(this.bytes, {this.kind = AttachmentKind.file, this.type});

  final Uint8List bytes;
  @override
  final AttachmentKind kind;
  @override
  final String? type;
  @override
  int get size => bytes.length;

  @override
  Future<Uint8List> read(int start, int length) async => Uint8List.sublistView(
    bytes,
    start.clamp(0, size),
    (start + length).clamp(0, size),
  );

  @override
  Future<Uint8List> readAll() async => bytes;
}

typedef _Place = (String key, AttachmentPart part);

/// The files of an invented chat. What [add] gives it lies on the server and
/// comes when it is asked for, as [ChatAttachments] says.
final class FakeAttachments with FakeCalls implements ChatAttachments {
  FakeAttachments(this._timeline);

  final FakeTimeline _timeline;
  final _server = <_Place, AttachmentFile>{};
  final _states = <_Place, AttachmentStatus>{};
  final _changes = StreamController<_Place>.broadcast(sync: true);

  /// What was given to [send].
  final sent = <NewAttachment>[];

  @override
  bool isWithStrangers = false;

  /// What the account says about pictures of others here.
  bool allowsPreviews = true;

  /// Another device has changed that. Everybody who looks is told again.
  void allow({required bool previews}) {
    allowsPreviews = previews;
    for (final place in _server.keys) {
      final AttachmentStatus(:file, :progress, :problem) = _state(place);
      _set(
        place,
        AttachmentStatus(file: file, progress: progress, problem: problem),
      );
    }
  }

  @override
  bool get loadsByItself => !isWithStrangers && allowsPreviews;

  int? limit;

  /// Loading stops here instead of ending: at how much of how much.
  AttachmentProgress? stuckAt;

  /// Why loading fails, until it is taken away.
  AttachmentProblem? problem;

  _Place _place(String id, AttachmentPart part) =>
      (_message(id)?.key ?? id, part);

  Message? _message(String id) => _timeline.state.messages
      .where((m) => m.id == id || m.key == id)
      .firstOrNull;

  /// Of the preview that came with the message or edit [source].
  AttachmentContent? _linkPicture(String source) => _timeline.state.messages
      .map((m) => m.content)
      .whereType<TextContent>()
      .map((content) => content.preview)
      .where((preview) => preview?.source == source)
      .firstOrNull
      ?.picture;

  /// Puts the picture of [preview] on the server.
  void addLinkPicture(LinkPreview preview, AttachmentFile file) =>
      _server[(preview.source, AttachmentPart.linkPicture)] = file;

  /// Puts a file of [message] on the server, or on this device.
  void add(
    Message message,
    AttachmentPart part,
    AttachmentFile file, {
    bool isHere = false,
  }) {
    _server[(message.key, part)] = file;
    if (isHere) set(message, part, AttachmentStatus(file: file));
  }

  void set(Message message, AttachmentPart part, AttachmentStatus status) =>
      _set((message.key, part), status);

  void _set(_Place place, AttachmentStatus status) {
    _states[place] = status;
    _changes.add(place);
  }

  AttachmentStatus _state(_Place place) =>
      _states[place] ?? const AttachmentStatus();

  @override
  Stream<AttachmentStatus> watch(String messageId, AttachmentPart part) =>
      Stream.multi((controller) {
        final place = _place(messageId, part);
        controller.add(_state(place));
        final changes = _changes.stream
            .where((p) => p == place)
            .listen((_) => controller.add(_state(place)));
        controller.onCancel = changes.cancel;
      });

  @override
  Future<void> loadUnasked(String messageId, AttachmentPart part) async {
    final content = part == AttachmentPart.linkPicture
        ? _linkPicture(messageId)
        : switch (_message(messageId)?.content) {
            final AttachmentContent content => content,
            StickerContent(:final picture) => picture,
            _ => null,
          };
    if (!loadsByItself || content == null || !loadsUnasked(content, part)) {
      return;
    }
    await load(messageId, part);
  }

  @override
  Future<AttachmentFile?> load(String messageId, AttachmentPart part) async {
    final place = _place(messageId, part);
    if (_state(place).file case final file?) return file;
    await call('load ${part.name}');
    final file = _server[place];
    if (stuckAt case final progress?) {
      _set(place, AttachmentStatus(progress: progress));
      return null;
    }
    if (problem != null || file == null) {
      _set(
        place,
        AttachmentStatus(problem: problem ?? AttachmentProblem.missing),
      );
      return null;
    }
    _set(place, AttachmentStatus(file: file));
    return file;
  }

  @override
  void cancelLoading(String messageId, AttachmentPart part) {
    calls.add('cancel ${part.name}');
    _set(_place(messageId, part), const AttachmentStatus());
  }

  @override
  Future<int?> uploadLimit() async => limit;

  @override
  Future<void> send(
    List<NewAttachment> files, {
    SendTarget target = SendTarget.main,
  }) async {
    final SendTarget(:replyTo, :threadId) = target;
    require(_timeline.state.rights.canSend);
    require(threadId == null || _timeline.state.rights.sendsThreads);
    await call('send ${files.length}${FakeTimeline.toldOf(target)}');
    sent.addAll(files);
    for (final (i, file) in files.indexed) {
      final bytes = BytesBuilder();
      await file.bytes.forEach(bytes.add);
      final own = message(
        '',
        sender: anna,
        delivery: Delivery.sending,
        replyTo: i == 0 && replyTo != null
            ? _timeline.reference(replyTo)
            : null,
        threadId: threadId,
        content: AttachmentContent(
          kind: file.kind,
          name: file.name,
          caption: file.caption,
          size: bytes.length,
          width: file.width,
          height: file.height,
          blurhash: file.blurhash,
          duration: file.duration,
          waveform: file.waveform,
          hasPreview: file.preview != null,
        ),
      );
      add(
        own,
        AttachmentPart.full,
        FakeFile(
          bytes.takeBytes(),
          kind: file.kind,
          type: file.kind == AttachmentKind.voice ? 'audio/ogg' : null,
        ),
        isHere: true,
      );
      if (file.preview case final preview?) {
        add(
          own,
          AttachmentPart.preview,
          FakeFile(preview.bytes, kind: AttachmentKind.picture),
          isHere: true,
        );
      }
      _timeline.receive(own);
    }
    // Answers what is on its way.
    _timeline.answer = _timeline.answer;
  }
}
