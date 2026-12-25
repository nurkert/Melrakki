// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/timeline_controller.dart';
import '../media/attachment_picture.dart' show AppearsLate, claimedSize;
import '../media/attachment_status.dart';
import '../media/attachment_texts.dart';
import '../media/moving_picture.dart';
import '../media/picture_store.dart';
import '../shared/chat_texts.dart';

/// Whether a sticker can move and does now, for its view and its menu. It
/// belongs to the message, by the key that the message keeps.
///
/// While it [isWaiting] others play first.
typedef StickerMotion = ({
  bool isMoving,
  bool isPlaying,
  bool isWaiting,
  int asked,
});

final stickerMotionProvider = NotifierProvider.autoDispose
    .family<StickerMoves, StickerMotion, ({String chatId, String messageKey})>(
      (_) => StickerMoves(),
    );

final class StickerMoves extends Notifier<StickerMotion> {
  @override
  StickerMotion build() =>
      (isMoving: false, isPlaying: false, isWaiting: false, asked: 0);

  void _set({required bool isPlaying, bool isWaiting = false, int more = 0}) =>
      state = (
        isMoving: true,
        isPlaying: isPlaying,
        isWaiting: isWaiting,
        asked: state.asked + more,
      );

  /// Its picture has several frames. It plays by itself once.
  void found() {
    if (!state.isMoving) _set(isPlaying: true);
  }

  void rest() => _set(isPlaying: false);

  void wait({required bool isWaiting}) =>
      _set(isPlaying: state.isPlaying, isWaiting: isWaiting);

  void toggle({required bool isPlaying}) =>
      _set(isPlaying: !isPlaying, more: isPlaying ? 0 : 1);
}

extension StickerPlaying on StickerMotion {
  /// Without motion on this device only what somebody asked for plays.
  bool wants({required bool reduceMotion}) =>
      isPlaying && (asked > 0 || !reduceMotion);

  bool plays({required bool reduceMotion}) =>
      wants(reduceMotion: reduceMotion) && !isWaiting;
}

/// The [sticker] of a [message] as it stands in the conversation, without a
/// bubble.
AppBubbleMedia stickerMedia(
  Message message,
  StickerContent sticker, {
  required String chatId,
}) => AppBubbleMedia(
  isBare: true,
  speaks: true,
  fades: true,
  width: (widest) => widest,
  builder: (context, widest) => StickerView(
    chatId: chatId,
    messageKey: message.key,
    sticker: sticker,
    isOnWay: message.delivery != null && message.delivery != Delivery.sent,
    widest: widest,
  ),
);

/// Loads, opens and plays a sticker, or says why it does not.
class StickerView extends ConsumerStatefulWidget {
  const StickerView({
    super.key,
    required this.chatId,
    required this.messageKey,
    required this.sticker,
    this.isOnWay = false,
    this.widest = AppSticker.longest,
  });

  final String chatId;
  final String messageKey;
  final StickerContent sticker;

  /// An own one that the server does not have yet.
  final bool isOnWay;
  final double widest;

  @override
  ConsumerState<StickerView> createState() => _StickerViewState();
}

class _StickerViewState extends ConsumerState<StickerView> {
  late final PictureStore _store = ref.read(pictureStoreProvider);
  OpenedPicture? _picture;
  PictureName? _name;
  PictureRequest? _request;
  Alignment? _corner;

  /// Its bytes are no picture that can be drawn here.
  bool _isNone = false;

  /// Somebody stopped what loaded by itself.
  bool _isStopped = false;

  /// Whether it could come by itself when it was looked at last.
  bool _couldCome = true;

  /// Its preview is never asked for: a sticker is small anyway, and nobody
  /// encrypts the preview of a server.
  AttachmentPlace get _place => (
    chatId: widget.chatId,
    messageKey: widget.messageKey,
    part: AttachmentPart.full,
  );

  @override
  void initState() {
    super.initState();
    _startLoading();
  }

  @override
  void didUpdateWidget(StickerView old) {
    super.didUpdateWidget(old);
    if (old.messageKey == widget.messageKey) return;
    _request?.cancel();
    _picture?.dispose();
    _picture = _name = _request = _corner = null;
    _isNone = _isStopped = false;
    _startLoading();
  }

  @override
  void dispose() {
    _request?.cancel();
    _picture?.dispose();
    super.dispose();
  }

  /// Only what may come without a click, and never while the list is built.
  void _startLoading() => scheduleMicrotask(() {
    if (!mounted) return;
    unawaited(
      ref.read(attachmentStatusProvider(_place).notifier).loadUnasked(),
    );
  });

  void _load() {
    _isStopped = false;
    unawaited(ref.read(attachmentStatusProvider(_place).notifier).load());
  }

  void _stop() {
    setState(() => _isStopped = true);
    ref.read(attachmentStatusProvider(_place).notifier).cancel();
  }

  void _show(AttachmentFile file) {
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final name = (
      chatId: widget.chatId,
      messageKey: widget.messageKey,
      part: AttachmentPart.full,
      longest: PictureStore.stepFor(AppSticker.longest * ratio),
    );
    if (name == _name) return;
    _name = name;
    _request?.cancel();
    void show(OpenedPicture? picture) {
      if (picture?.isMoving ?? false) {
        ref.read(_motion.notifier).found();
        unawaited(_findCorner(picture!.image.clone()));
      }
      setState(() {
        _isNone = picture == null;
        _picture?.dispose();
        _picture = picture;
      });
    }

    _request = _store.open(
      name,
      file,
      onDone: (picture) {
        _request = null;
        show(picture);
      },
    );
  }

  Future<void> _findCorner(ui.Image image) async {
    final corner = await AppSticker.cornerOf(image, Directionality.of(context));
    image.dispose();
    if (mounted) setState(() => _corner = corner);
  }

  NotifierProvider<StickerMoves, StickerMotion> get _motion =>
      stickerMotionProvider((
        chatId: widget.chatId,
        messageKey: widget.messageKey,
      ));

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final content = widget.sticker.picture;
    final status = ref.watch(attachmentStatusProvider(_place));
    final motion = ref.watch(_motion);
    final file = status?.file;
    if (file != null) _show(file);
    final picture = _picture;
    final loadsByItself =
        ref
            .read(timelineProvider(widget.chatId).notifier)
            .attachments
            ?.loadsByItself ??
        true;
    // The account allows it since then, or the chat is known by now.
    if (loadsByItself && !_couldCome) _startLoading();
    _couldCome = loadsByItself;
    final comes =
        !_isStopped &&
        loadsByItself &&
        loadsUnasked(content, AttachmentPart.full);
    final problem = file == null ? status?.problem : null;
    final progress = status?.progress;
    final note = _note(
      texts,
      problem: problem,
      waits:
          status != null &&
          file == null &&
          progress == null &&
          !widget.isOnWay &&
          !comes,
    );
    if (note != null) {
      return ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: AppStickerNote.width),
        child: note,
      );
    }
    final reduceMotion = AppTheme.of(context).reduceMotion;
    final isMoving = (picture?.isMoving ?? false) && motion.isMoving;
    final plays = motion.plays(reduceMotion: reduceMotion);
    Widget draw(ui.Image? image) => AppSticker(
      size: AppSticker.roomFor(claimedSize(content), widest: widget.widest),
      image: image,
      middle: picture == null && progress != null && !widget.isOnWay
          // Most are here before anybody could read a ring.
          ? AppearsLate(
              child: AppPictureButton(
                icon: AppIcons.close,
                label: texts.attachmentStop,
                isRunning: true,
                progress: shareOf(progress),
                onPressed: _stop,
              ),
            )
          : null,
      isResting: isMoving && !plays,
      corner: _corner,
      label: plays ? texts.stickerStop : texts.stickerPlay,
      onPressed: isMoving
          ? () => ref.read(_motion.notifier).toggle(isPlaying: plays)
          : null,
    );
    if (picture == null || !isMoving || file == null) {
      return draw(picture?.image);
    }
    return MovingPicture(
      // Asked for again, it begins again.
      key: ValueKey(motion.asked),
      store: _store,
      file: file,
      still: picture.image,
      pixels: _name!.longest,
      rounds: reduceMotion ? 1 : 3,
      longest: AppDurations.wait * 2,
      isPlaying: motion.wants(reduceMotion: reduceMotion),
      isAsked: motion.asked > 0,
      onRest: () => ref.read(_motion.notifier).rest(),
      onWait: (isWaiting) =>
          ref.read(_motion.notifier).wait(isWaiting: isWaiting),
      builder: draw,
    );
  }

  Widget? _note(
    AppLocalizations texts, {
    required AttachmentProblem? problem,
    required bool waits,
  }) {
    final title = texts.content(widget.sticker);
    if (_isNone) {
      return AppStickerNote(
        icon: AppIcons.warning,
        title: title,
        text: texts.stickerNotShown,
      );
    }
    if (problem != null) {
      final again = canTryAgain(problem);
      return AppStickerNote(
        icon: AppIcons.warning,
        title: title,
        text: texts.loadProblem(problem),
        action: again ? texts.tryAgain : null,
        onPressed: again ? _load : null,
      );
    }
    if (!waits) return null;
    final size = widget.sticker.picture.size;
    return AppStickerNote(
      icon: AppIcons.picture,
      title: title,
      action: size == null
          ? texts.attachmentLoad
          : texts.attachmentLoadSize(texts.fileSize(size)),
      onPressed: _load,
    );
  }
}
