// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../shared/action_button.dart';
import '../shared/chat_texts.dart';
import 'attachment_picture.dart';
import 'attachment_status.dart';
import 'attachment_texts.dart';
import 'handing_out.dart';
import 'moving_picture.dart';
import 'picture_store.dart';

/// Whether a message has something that can be shown large.
bool isVisual(Message message) => switch (message.content) {
  AttachmentContent(kind: AttachmentKind.picture) => true,
  AttachmentContent(kind: AttachmentKind.video, :final hasPreview) =>
    hasPreview,
  _ => false,
};

/// The pictures of a chat in large, one after the other. It lies on the layer
/// of the dialogs, so everything of it is gone with the lock.
class PictureViewer extends ConsumerStatefulWidget {
  const PictureViewer({
    super.key,
    required this.chatId,
    required this.messageKey,
    this.onReply,
  });

  final String chatId;
  final String messageKey;

  /// Closes it, and answers the message.
  final void Function(Message message)? onReply;

  @override
  ConsumerState<PictureViewer> createState() => _PictureViewerState();
}

class _PictureViewerState extends ConsumerState<PictureViewer> {
  late final PicturePlaces _places = ref.read(picturePlacesProvider);
  final _controller = AppViewerController();
  late String _key = widget.messageKey;

  /// Kept for the way back, if the message goes meanwhile.
  Message? _last;
  bool _isPlaying = true;
  WayOut? _running;
  String? _said;
  Timer? _saying;

  @override
  void initState() {
    super.initState();
    _lift(_key);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _saying?.cancel();
    final places = _places;
    scheduleMicrotask(() => places.lifted = null);
    super.dispose();
  }

  void _lift(String key) {
    final places = _places;
    // The conversation may not change while this is built.
    scheduleMicrotask(() {
      if (mounted) places.lifted = key;
    });
  }

  /// Whoever looks at a picture in large has asked for it.
  void _load() {
    if (!mounted) return;
    final view = ref.read(timelineProvider(widget.chatId));
    final message = view.find(_key);
    if (message == null || !isVisual(message)) return;
    final content = message.content as AttachmentContent;
    unawaited(
      _watch(
        content.kind == AttachmentKind.video
            ? AttachmentPart.preview
            : AttachmentPart.full,
      ).load(),
    );
    // The next older ones are there before somebody gets to them.
    final older = view.messages.indexOf(message);
    final isLast = !view.messages.skip(older + 1).any(isVisual);
    if (isLast) unawaited(_loadOlder());
  }

  Future<void> _loadOlder() async {
    final timeline = ref.read(timelineProvider(widget.chatId).notifier);
    await timeline.loadOlder();
  }

  AttachmentWatch _watch(AttachmentPart part) => ref.read(
    attachmentStatusProvider((
      chatId: widget.chatId,
      messageKey: _key,
      part: part,
    )).notifier,
  );

  void _onMove(String key) {
    setState(() {
      _key = key;
      _isPlaying = true;
    });
    _lift(key);
    _load();
  }

  void _say(String? text) {
    _saying?.cancel();
    if (text != null) {
      _saying = Timer(AppDurations.undo, () => _say(null));
    }
    setState(() => _said = text);
  }

  Future<void> _handOut(Message message, WayOut way) async {
    if (_running != null) return;
    setState(() => _running = way);
    final size = MediaQuery.sizeOf(context);
    final result = await handOut(
      ref,
      AppLocalizations.of(context),
      chatId: widget.chatId,
      message: message,
      way: way,
      // The sheet of an iPad points to the place it came from.
      from: Rect.fromLTWH(size.width / 2, size.height - 60, 1, 1),
    );
    if (!mounted) return;
    setState(() => _running = null);
    if (result.said case final said?) _say(said);
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final view = ref.watch(timelineProvider(widget.chatId));
    // The oldest first, as one reads.
    final all = [
      for (final m in view.messages.reversed)
        if (isVisual(m) && !view.gone.contains(m.id)) m,
    ];
    final at = all.indexWhere((m) => m.key == _key);
    if (at >= 0) _last = all[at];
    final message = _last;
    if (message == null) return const SizedBox();
    if (at < 0) {
      // It was deleted while somebody looked at it.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
          Navigator.pop(context);
        }
      });
    }
    final content = message.content as AttachmentContent;
    final isVideo = content.kind == AttachmentKind.video;
    final part = isVideo ? AttachmentPart.preview : AttachmentPart.full;
    final status = ref.watch(
      attachmentStatusProvider((
        chatId: widget.chatId,
        messageKey: message.key,
        part: part,
      )),
    );
    final older = at > 0 ? all[at - 1] : null;
    final newer = at >= 0 && at < all.length - 1 ? all[at + 1] : null;
    final system = ref.watch(systemFilesProvider);
    void run(WayOut way) => unawaited(_handOut(message, way));
    final canReply = widget.onReply != null && view.canReply(message);
    void reply() {
      Navigator.pop(context);
      widget.onReply!(message);
    }

    final isMoving =
        canMove(content) && !AppTheme.of(context).reduceMotion && !isVideo;
    void togglePlay() => setState(() => _isPlaying = !_isPlaying);
    List<String> keys(AppAction action) =>
        isTouchPlatform ? const [] : shortcutOf(context, action);
    AppViewerPicture picture(Message m, {bool isCurrent = false}) =>
        AppViewerPicture(
          id: m.key,
          pixels: claimedSize(m.content as AttachmentContent),
          builder: (context) => _LargePicture(
            key: ValueKey(m.key),
            chatId: widget.chatId,
            message: m,
            isCurrent: isCurrent,
            isPlaying: _isPlaying,
          ),
        );

    return AppActions(
      handlers: {
        AppAction.previousMessage: older == null
            ? null
            : () => _controller.move(-1),
        AppAction.nextMessage: newer == null ? null : () => _controller.move(1),
        AppAction.reply: canReply ? reply : null,
        AppAction.openAttachment: system.canOpen
            ? () => run(WayOut.open)
            : null,
        AppAction.saveAttachment: system.canSave
            ? () => run(WayOut.save)
            : null,
        AppAction.shareAttachment: system.canShare
            ? () => run(WayOut.share)
            : null,
        AppAction.zoomIn: _controller.zoomIn,
        AppAction.zoomOut: _controller.zoomOut,
        AppAction.zoomToFit: _controller.zoomToFit,
      },
      child: AppViewer(
        controller: _controller,
        current: picture(message, isCurrent: true),
        older: older == null ? null : picture(older),
        newer: newer == null ? null : picture(newer),
        onMove: (by) {
          final next = by < 0 ? older : newer;
          if (next != null) _onMove(next.key);
        },
        placeOf: _places.of,
        title: texts.author(message),
        subtitle: [
          texts.moment(context, message.time, DateTime.now()),
          if (content.cameUnencrypted) texts.attachmentUnencrypted,
        ].join(' · '),
        caption: content.caption,
        status: _status(texts, message, content, status, part),
        notice: switch (_said) {
          final said? => AppToast(
            text: said,
            actionLabel: texts.close,
            onAction: () => _say(null),
          ),
          _ => null,
        },
        closeLabel: texts.close,
        olderLabel: texts.viewerPrevious,
        newerLabel: texts.viewerNext,
        onSpace: isMoving ? togglePlay : null,
        actions: [
          if (isMoving)
            AppViewerAction(
              _isPlaying ? AppIcons.pause : AppIcons.play,
              _isPlaying ? texts.viewerPause : texts.viewerPlay,
              togglePlay,
            ),
          if (canReply)
            AppViewerAction(
              AppIcons.reply,
              texts.actionReply,
              reply,
              shortcut: keys(AppAction.reply),
            ),
          if (system.canOpen)
            AppViewerAction(
              AppIcons.open,
              texts.exportOpenWith,
              _running == null ? () => run(WayOut.open) : null,
              shortcut: keys(AppAction.openAttachment),
            ),
          if (system.canShare)
            AppViewerAction(
              AppIcons.share,
              texts.exportShare,
              _running == null ? () => run(WayOut.share) : null,
              shortcut: keys(AppAction.shareAttachment),
            ),
          if (system.canSave)
            AppViewerAction(
              AppIcons.save,
              texts.exportSave,
              _running == null ? () => run(WayOut.save) : null,
              shortcut: keys(AppAction.saveAttachment),
            ),
        ],
      ),
    );
  }

  Widget? _status(
    AppLocalizations texts,
    Message message,
    AttachmentContent content,
    AttachmentStatus? status,
    AttachmentPart part,
  ) {
    if (content.kind == AttachmentKind.video) {
      final system = ref.read(systemFilesProvider);
      return _Card(
        child: AppPictureProblem(
          icon: AppIcons.video,
          text: texts.viewerVideo,
          action: system.canOpen ? texts.exportOpenWith : texts.exportShare,
          onPressed: () => unawaited(
            _handOut(message, system.canOpen ? WayOut.open : WayOut.share),
          ),
        ),
      );
    }
    if (status?.problem case final problem? when status?.progress == null) {
      return _Card(
        child: AppPictureProblem(
          text: texts.loadProblem(problem),
          action: canTryAgain(problem) ? texts.tryAgain : null,
          onPressed: _load,
        ),
      );
    }
    final isOnWay =
        message.delivery != null && message.delivery != Delivery.sent;
    if (status?.progress case final progress?
        when status?.file == null && !isOnWay) {
      return AppPictureButton(
        icon: AppIcons.close,
        label: texts.attachmentStop,
        isRunning: true,
        progress: shareOf(progress),
        onPressed: () => _watch(part).cancel(),
      );
    }
    if (status != null && status.file == null && !isOnWay) {
      // Somebody stopped it.
      return AppPictureButton(
        icon: AppIcons.save,
        label: texts.attachmentLoad,
        text: texts.attachmentLoad,
        onPressed: _load,
      );
    }
    final file = status?.file;
    return file != null && file.kind != AttachmentKind.picture
        ? _Card(child: AppPictureProblem(text: texts.problemNotShown))
        : null;
  }
}

/// A calm ground for words above a picture.
class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colors.dialog,
        borderRadius: theme.radius(AppRadii.xl),
        boxShadow: theme.shadow(theme.colors.floatingShadow),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: SizedBox(width: 260, child: child),
      ),
    );
  }
}

/// First what the chat had, then the whole picture as sharp as it is.
class _LargePicture extends ConsumerStatefulWidget {
  const _LargePicture({
    super.key,
    required this.chatId,
    required this.message,
    required this.isCurrent,
    required this.isPlaying,
  });

  final String chatId;
  final Message message;
  final bool isCurrent;
  final bool isPlaying;

  @override
  ConsumerState<_LargePicture> createState() => _LargePictureState();
}

class _LargePictureState extends ConsumerState<_LargePicture> {
  /// Four bytes each. Enough for every screen, also twice as large.
  static const _maxPixels = 16 * 1000 * 1000;

  /// Graphics chips cannot hold more on one side.
  static const _longest = 8192;

  late final PictureStore _store = ref.read(pictureStoreProvider);
  OpenedPicture? _small, _large;
  PictureRequest? _asked;
  bool _wantsSmall = true;

  AttachmentContent get _content => widget.message.content as AttachmentContent;

  AttachmentPlace _place(AttachmentPart part) =>
      (chatId: widget.chatId, messageKey: widget.message.key, part: part);

  @override
  void initState() {
    super.initState();
    _small = _store.findAny(widget.chatId, widget.message.key);
    scheduleMicrotask(() {
      if (!mounted || !_content.hasPreview) return;
      unawaited(
        ref
            .read(
              attachmentStatusProvider(_place(AttachmentPart.preview)).notifier,
            )
            .loadUnasked(),
      );
    });
  }

  @override
  void didUpdateWidget(_LargePicture old) {
    super.didUpdateWidget(old);
    if (!widget.isCurrent && old.isCurrent) {
      // Only one large picture at a time is in memory.
      _asked?.cancel();
      _asked = null;
      _large?.dispose();
      _large = null;
    }
  }

  @override
  void dispose() {
    _asked?.cancel();
    _small?.dispose();
    _large?.dispose();
    super.dispose();
  }

  void _open(AttachmentFile file, AttachmentPart part, int longest) {
    final isLarge = part == AttachmentPart.full;
    if (!isLarge) _wantsSmall = false;
    final request = _store.open(
      (
        chatId: widget.chatId,
        messageKey: widget.message.key,
        part: part,
        longest: longest,
      ),
      file,
      maxPixels: _maxPixels,
      isKept: !isLarge,
      onDone: (picture) {
        if (!mounted) return picture?.dispose();
        setState(() {
          if (isLarge) {
            _large?.dispose();
            _large = picture;
          } else {
            _small ??= picture;
          }
        });
      },
    );
    if (isLarge) _asked = request;
  }

  @override
  Widget build(BuildContext context) {
    final content = _content;
    if (content.hasPreview) {
      final preview = ref
          .watch(attachmentStatusProvider(_place(AttachmentPart.preview)))
          ?.file;
      if (preview != null && _small == null && _wantsSmall) {
        _open(preview, AttachmentPart.preview, 1024);
      }
    }
    final isVideo = content.kind == AttachmentKind.video;
    final full = isVideo || !widget.isCurrent
        ? null
        : ref
              .watch(attachmentStatusProvider(_place(AttachmentPart.full)))
              ?.file;
    if (full != null && _asked == null && full.kind == content.kind) {
      final pixels = claimedSize(content);
      final longest = pixels == null
          ? 4096
          : math.min(pixels.longestSide.ceil(), _longest);
      _open(full, AttachmentPart.full, math.max(1, longest));
    }
    final large = _large;
    Widget draw(ui.Image? image) => AppPicture(
      image: image,
      colours: content.blurhash == null
          ? null
          : _store.colours(content.blurhash!),
      isCut: false,
      hasGround: false,
    );
    final still = Stack(
      fit: StackFit.expand,
      children: [
        // It stays below, so that nothing shines through while the sharp one
        // fades in.
        draw(_small?.image),
        if (large != null)
          AppPicture(image: large.image, isCut: false, hasGround: false),
      ],
    );
    final plays =
        large != null &&
        large.isMoving &&
        full != null &&
        !AppTheme.of(context).reduceMotion;
    return plays
        ? MovingPicture(
            store: _store,
            file: full,
            still: large.image,
            isPlaying: widget.isPlaying,
            builder: draw,
          )
        : still;
  }
}
