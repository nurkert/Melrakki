// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/timeline_controller.dart';
import '../media/attachment_picture.dart' show claimedSize;
import '../media/attachment_status.dart';
import '../media/picture_store.dart';

/// The preview of a link in a message, as its sender made it.
class LinkView extends ConsumerWidget {
  const LinkView({
    super.key,
    required this.chatId,
    required this.preview,
    required this.onAccent,
    required this.onOpen,
  });

  final String chatId;
  final LinkPreview preview;
  final bool onAccent;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final picture = preview.picture;
    const part = AttachmentPart.linkPicture;
    if (picture != null) {
      // Says so when the account allows it since then, or no longer.
      ref.watch(
        attachmentStatusProvider((
          chatId: chatId,
          messageKey: preview.source,
          part: part,
        )),
      );
    }
    // Nobody presses a button for this one, so there is no empty room either.
    final comes =
        picture != null &&
        (ref
                .read(timelineProvider(chatId).notifier)
                .attachments
                ?.loadsByItself ??
            false) &&
        loadsUnasked(picture, part);
    return AppLinkCard(
      site: preview.site,
      title: preview.title,
      description: preview.description,
      onAccent: onAccent,
      onPressed: onOpen,
      pictureSize: comes ? claimedSize(picture) : null,
      picture: comes
          ? _LinkPicture(
              // Another edit has another picture.
              key: ValueKey(preview.source),
              chatId: chatId,
              source: preview.source,
              size: claimedSize(picture),
            )
          : null,
    );
  }
}

/// Loads its picture only while it can be seen. The first frame is all that
/// shows. If nothing comes, its place stays quiet: the link still works.
class _LinkPicture extends ConsumerStatefulWidget {
  const _LinkPicture({
    super.key,
    required this.chatId,
    required this.source,
    required this.size,
  });

  final String chatId;
  final String source;
  final Size? size;

  @override
  ConsumerState<_LinkPicture> createState() => _LinkPictureState();
}

class _LinkPictureState extends ConsumerState<_LinkPicture> {
  static const _part = AttachmentPart.linkPicture;

  late final PictureStore _store = ref.read(pictureStoreProvider);
  late final AttachmentPlace _place = (
    chatId: widget.chatId,
    messageKey: widget.source,
    part: _part,
  );
  ChatAttachments? _attachments;
  ScrollPosition? _list;
  OpenedPicture? _picture;
  PictureRequest? _request;
  AttachmentFile? _file;
  bool _isWanted = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final list = Scrollable.maybeOf(context)?.position;
    if (list != _list) {
      _list?.removeListener(_look);
      _list = list?..addListener(_look);
    }
    _picture ??= _store.find(_name);
    _lookSoon();
  }

  /// The window can be larger now, or something above can have come or gone.
  @override
  void didUpdateWidget(_LinkPicture old) {
    super.didUpdateWidget(old);
    _lookSoon();
  }

  /// Where it is can be told only once it has its place.
  void _lookSoon() {
    if (_picture != null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _look());
  }

  @override
  void dispose() {
    _list?.removeListener(_look);
    _stop();
    _picture?.dispose();
    super.dispose();
  }

  PictureName get _name {
    final size = widget.size;
    final longest = AppLinkCard.isWide(size)
        ? AppLinkCard.width * 1.5
        : AppLinkCard.smallPicture *
              (size == null ? 1 : size.longestSide / size.shortestSide);
    return (
      chatId: widget.chatId,
      messageKey: widget.source,
      part: _part,
      longest: math.min(
        1024,
        PictureStore.stepFor(longest * MediaQuery.devicePixelRatioOf(context)),
      ),
    );
  }

  /// A list also builds what is a little outside of it.
  bool get _isInView {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return false;
    final view = RenderAbstractViewport.maybeOf(box);
    if (view is! RenderBox) return true;
    return MatrixUtils.transformRect(
      box.getTransformTo(view),
      Offset.zero & box.size,
    ).overlaps(Offset.zero & (view as RenderBox).size);
  }

  void _look() {
    if (!mounted || _picture != null) return;
    final isWanted = _isInView;
    if (isWanted == _isWanted) return;
    if (!isWanted) return _stop();
    _isWanted = true;
    _attachments = ref
        .read(timelineProvider(widget.chatId).notifier)
        .attachments;
    unawaited(
      ref.read(attachmentStatusProvider(_place).notifier).loadUnasked(),
    );
    if (_file case final file?) _open(file);
  }

  void _stop() {
    _request?.cancel();
    _request = null;
    // The same message above its own menu is no reason to stop.
    if (_isWanted && _picture == null && _list != null) {
      _attachments?.cancelLoading(widget.source, _part);
    }
    _isWanted = false;
  }

  void _open(AttachmentFile file) {
    _file = file;
    if (!_isWanted || _request != null || _picture != null) return;
    _request = _store.open(
      _name,
      file,
      // The keys of a request end with it, also if it was no picture.
      onDone: (picture) => setState(() => _picture = picture),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_picture == null) {
      if (ref.watch(attachmentStatusProvider(_place))?.file case final file?) {
        _open(file);
      }
    }
    return AppPicture(image: _picture?.image);
  }
}
