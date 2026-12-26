// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import 'attachment_status.dart';
import 'attachment_texts.dart';
import 'moving_picture.dart';
import 'picture_store.dart';

/// The pictures that are on the screen, so that one can grow out of its place
/// and go back into it.
final class PicturePlaces extends ChangeNotifier {
  final _shown = <String, List<BuildContext>>{};
  String? _lifted;

  /// The message whose picture is shown large now. Its place stays empty.
  String? get lifted => _lifted;
  set lifted(String? key) {
    if (_lifted == key) return;
    _lifted = key;
    notifyListeners();
  }

  void _add(String key, BuildContext context) =>
      (_shown[key] ??= []).add(context);

  void _remove(String key, BuildContext context) {
    _shown[key]?.remove(context);
    if (_shown[key]?.isEmpty ?? false) _shown.remove(key);
  }

  /// Where the picture of a message is on the screen, or null.
  Rect? of(String key) {
    final context = _shown[key]?.firstOrNull;
    if (context == null || !context.mounted) return null;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }
}

final picturePlacesProvider = Provider((ref) {
  final places = PicturePlaces();
  ref.onDispose(places.dispose);
  return places;
});

/// What a press on a picture or file does.
typedef AttachmentPresses = ({
  void Function(Message message) onOpen,
  void Function(Message message) onRetry,
  void Function(Message message) onTakeBack,

  /// Hands out the file at once, in the way this system has for it.
  void Function(Message message) onKeep,

  /// Says what is behind a warning.
  void Function(Message message) onExplain,
});

/// The size that the sender claims, in pixels.
Size? claimedSize(AttachmentContent content) => switch (content) {
  AttachmentContent(:final width?, :final height?)
      when width > 0 && height > 0 =>
    Size(width.toDouble(), height.toDouble()),
  _ => null,
};

/// Whether this type can have several frames.
bool canMove(AttachmentContent content) =>
    content.type == 'image/gif' || content.type == 'image/webp';

/// The picture of a message in its place, whatever is known about it now: its
/// colours, how far it is, the picture itself, or what is wrong.
class AttachmentPicture extends ConsumerStatefulWidget {
  const AttachmentPicture({
    super.key,
    required this.chatId,
    required this.message,
    required this.size,
    required this.presses,
    this.tile,
    this.isGone = false,
    this.isChosen = false,
    this.onMenu,
  });

  final String chatId;
  final Message message;

  /// Its place, which never depends on the file.
  final Size size;
  final AttachmentPresses presses;

  /// In an album: which of how many it is. It speaks for itself then.
  final ({int at, int count})? tile;

  /// Deleted for the eye.
  final bool isGone;

  /// Whether the keyboard is at it.
  final bool isChosen;

  /// In an album: the menu of this one alone.
  final VoidCallback? onMenu;

  @override
  ConsumerState<AttachmentPicture> createState() => _AttachmentPictureState();
}

class _AttachmentPictureState extends ConsumerState<AttachmentPicture> {
  late final PictureStore _store = ref.read(pictureStoreProvider);
  late final PicturePlaces _places = ref.read(picturePlacesProvider);
  OpenedPicture? _picture;

  /// What is shown, or on its way.
  PictureName? _name;
  PictureRequest? _request;

  /// Its bytes are no picture that can be drawn here.
  bool _isNone = false;

  /// Somebody stopped what loaded by itself.
  bool _isStopped = false;

  /// Whether it could come by itself when it was looked at last.
  bool _couldCome = true;
  bool _isAtRest = false;

  AttachmentContent get _content => widget.message.content as AttachmentContent;
  String get _key => widget.message.key;

  AttachmentPart get _part =>
      _content.hasPreview ? AttachmentPart.preview : AttachmentPart.full;

  AttachmentPlace _place(AttachmentPart part) =>
      (chatId: widget.chatId, messageKey: _key, part: part);

  @override
  void initState() {
    super.initState();
    _places._add(_key, context);
    _startLoading();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // One that is still there does not wait for anything.
    _picture ??= _store.find(_nameOf(_part));
    if (_picture != null) _name ??= _nameOf(_part);
  }

  @override
  void didUpdateWidget(AttachmentPicture old) {
    super.didUpdateWidget(old);
    if (old.message.key == _key) return;
    _places
      .._remove(old.message.key, context)
      .._add(_key, context);
    _request?.cancel();
    _picture?.dispose();
    _picture = _name = _request = null;
    _isNone = _isStopped = _isAtRest = false;
    _startLoading();
  }

  @override
  void dispose() {
    _places._remove(_key, context);
    _request?.cancel();
    _picture?.dispose();
    super.dispose();
  }

  /// Only what may come without a click, and never while the list is built.
  void _startLoading() {
    scheduleMicrotask(() {
      if (!mounted) return;
      for (final part in {_part, if (canMove(_content)) AttachmentPart.full}) {
        unawaited(
          ref
              .read(attachmentStatusProvider(_place(part)).notifier)
              .loadUnasked(),
        );
      }
    });
  }

  PictureName _nameOf(AttachmentPart part) {
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final Size(:width, :height) = widget.size;
    final pixels = claimedSize(_content);
    // What is cut off has to be opened as well.
    final longest = pixels == null
        ? math.max(width, height)
        : math.max(width / pixels.width, height / pixels.height) *
              pixels.longestSide;
    return (
      chatId: widget.chatId,
      messageKey: _key,
      part: part,
      longest: math.min(2048, PictureStore.stepFor(longest * ratio)),
    );
  }

  /// Opens [file] once it is here, or again if its place became much larger.
  void _show(AttachmentFile file, AttachmentPart part) {
    final name = _nameOf(part);
    if (name == _name) return;
    if (_picture != null &&
        _name?.part == part &&
        name.longest <= _name!.longest) {
      return;
    }
    _name = name;
    _request?.cancel();
    _request = _store.open(
      name,
      file,
      onDone: (picture) {
        _request = null;
        setState(() {
          if (picture == null) {
            _isNone = _picture == null;
          } else {
            _picture?.dispose();
            _picture = picture;
          }
        });
      },
    );
  }

  void _load(AttachmentPart part) {
    _isStopped = false;
    unawaited(ref.read(attachmentStatusProvider(_place(part)).notifier).load());
  }

  void _stop(AttachmentPart part) {
    setState(() => _isStopped = true);
    ref.read(attachmentStatusProvider(_place(part)).notifier).cancel();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final message = widget.message;
    final content = _content;
    final presses = widget.presses;
    final isSmall =
        widget.size.width < 160 ||
        widget.size.height < 120 ||
        widget.tile != null;
    final isTile = widget.tile != null;
    final system = ref.read(systemFilesProvider);
    final part = _part;
    final status = ref.watch(attachmentStatusProvider(_place(part)));
    final isOnWay =
        message.delivery != null && message.delivery != Delivery.sent;
    final needsFull = part == AttachmentPart.full || canMove(content);
    final full = needsFull || isOnWay
        ? ref.watch(attachmentStatusProvider(_place(AttachmentPart.full)))
        : null;
    // Not again after the moving one, which came later.
    final hasFull = _name?.part == AttachmentPart.full;
    if (status?.file case final file?
        when !hasFull || part == AttachmentPart.full) {
      _show(file, part);
    }

    // The moving one takes the place of its preview.
    final moving = canMove(content) ? full?.file : null;
    if (moving != null && part == AttachmentPart.preview) {
      if (_picture != null) _show(moving, AttachmentPart.full);
    }
    final picture = _picture;
    final plays =
        moving != null &&
        (picture?.isMoving ?? false) &&
        _name?.part == AttachmentPart.full &&
        !theme.reduceMotion;

    final failed = message.delivery == Delivery.failed;
    final progress = status?.progress ?? (isOnWay ? full?.progress : null);
    final problem = picture == null ? status?.problem : null;
    final loadsByItself =
        ref
            .read(timelineProvider(widget.chatId).notifier)
            .attachments
            ?.loadsByItself ??
        true;
    // The account allows it since then, or the chat is known by now.
    if (loadsByItself && !_couldCome) _startLoading();
    _couldCome = loadsByItself;
    // It comes by itself, a moment later.
    final comes = loadsByItself && !_isStopped && loadsUnasked(content, part);
    final isVideo = content.kind == AttachmentKind.video;
    final canLoad =
        picture == null &&
        problem == null &&
        progress == null &&
        !_isNone &&
        !isOnWay &&
        status != null &&
        status.file == null &&
        !comes;

    final pixels = claimedSize(content);
    final isCut = isTile || AppPictureRoom.isCut(pixels, widget.size);
    final isTall = pixels != null && pixels.height > pixels.width * 2.2;
    Widget draw(ui.Image? image) => AppPicture(
      image: image,
      colours: _colours(content.blurhash),
      isCut:
          isCut ||
          pixels == null ||
          pixels.width >= widget.size.width ||
          pixels.height >= widget.size.height,
      // A long page begins at its top.
      alignment: isTall ? Alignment.topCenter : Alignment.center,
    );

    Widget? middle;
    if (widget.isGone) {
      middle = AppIcon(AppIcons.trash, color: theme.colors.textMuted);
    } else if (failed && full?.problem == AttachmentProblem.tooLarge) {
      // The same again ends the same. What helps stands below.
      middle = isTile
          ? AppPictureTag(icon: AppIcons.warning, text: null)
          : null;
    } else if (failed) {
      middle = AppPictureButton(
        icon: AppIcons.retry,
        label: texts.retry,
        onPressed: () => presses.onRetry(message),
      );
    } else if (isOnWay && progress != null) {
      middle = AppPictureButton(
        icon: AppIcons.close,
        label: texts.takeBack,
        isRunning: true,
        progress: shareOf(progress),
        onPressed: () => presses.onTakeBack(message),
      );
    } else if (progress != null && picture == null) {
      final button = AppPictureButton(
        icon: AppIcons.close,
        label: texts.attachmentStop,
        isRunning: true,
        progress: shareOf(progress),
        onPressed: () => _stop(part),
      );
      // Most are here before anybody could read a ring.
      middle = comes ? AppearsLate(child: button) : button;
    } else if (_isNone || problem != null) {
      final text = _isNone
          ? texts.notShown(system)
          : texts.loadProblem(problem!);
      final again = !_isNone && canTryAgain(problem!);
      final way = again
          ? texts.tryAgain
          : _isNone
          ? texts.keeping(system)
          : null;
      void act() => again
          ? _load(part)
          : _isNone
          ? presses.onKeep(message)
          : presses.onOpen(message);
      middle = isSmall
          ? AppPictureButton(
              icon: AppIcons.warning,
              label: [text, ?way].join(' '),
              onPressed: act,
            )
          : AppPictureProblem(text: text, action: way, onPressed: act);
    } else if (canLoad) {
      final size = part == AttachmentPart.full ? content.size : null;
      final label = size == null
          ? texts.attachmentLoad
          : texts.attachmentLoadSize(texts.fileSize(size));
      middle = AppPictureButton(
        icon: AppIcons.save,
        label: label,
        text: isSmall ? null : label,
        onPressed: () => _load(part),
      );
    } else if (isVideo) {
      middle = AppPictureButton(
        icon: AppIcons.play,
        label: texts.playPlay,
        onPressed: () => presses.onOpen(message),
      );
    }

    Widget result = widget.isGone
        ? ColoredBox(color: theme.colors.fill)
        : plays
        ? MovingPicture(
            store: _store,
            file: moving,
            still: picture!.image,
            pixels: _name!.longest,
            rounds: 3,
            onRest: () => setState(() => _isAtRest = true),
            builder: draw,
          )
        : draw(picture?.image);
    result = Stack(
      fit: StackFit.expand,
      children: [
        result,
        // The words need a calm ground, whatever the colours are.
        if (middle is AppPictureProblem) ColoredBox(color: theme.colors.card),
        if (middle != null)
          Center(
            child: Padding(
              padding: EdgeInsets.all(isSmall ? 2 : 6),
              child: middle,
            ),
          ),
        if (!widget.isGone)
          ..._tags(
            texts,
            content,
            isSmall: isSmall || isTile,
            isLong: !isTile && isCut && picture != null,
            isTall: isTall,
            isResting: (picture?.isMoving ?? false) && (!plays || _isAtRest),
          ),
        if (widget.isChosen)
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: theme.colors.accent, width: 3),
              ),
            ),
          ),
      ],
    );

    // Also one that is not here yet: large, it says what is going on.
    final onOpen = widget.isGone || canLoad
        ? null
        : () => presses.onOpen(message);
    result = MouseRegion(
      cursor: onOpen == null ? MouseCursor.defer : SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: onOpen,
        onSecondaryTap: widget.onMenu,
        child: widget.onMenu == null
            ? result
            : GestureDetector(
                excludeFromSemantics: true,
                supportedDevices: const {
                  PointerDeviceKind.touch,
                  PointerDeviceKind.stylus,
                },
                onLongPress: () {
                  AppHaptics.of(context).mark();
                  widget.onMenu!();
                },
                child: result,
              ),
      ),
    );
    result = ListenableBuilder(
      listenable: _places,
      builder: (context, child) =>
          Opacity(opacity: _places.lifted == _key ? 0 : 1, child: child),
      child: result,
    );
    if (widget.tile case (:final at, :final count)) {
      result = Semantics(
        container: true,
        button: true,
        label: [
          texts.attachmentTile(texts.attachmentKind(content.kind), at, count),
          if (widget.isGone) texts.contentDeleted,
          if (content.cameUnencrypted) texts.attachmentUnencrypted,
          if (failed) texts.sendProblem(full?.problem),
          if (problem != null) texts.loadProblem(problem),
        ].join('. '),
        onTap: onOpen ?? (canLoad ? () => _load(part) : null),
        onLongPress: widget.onMenu,
        child: result,
      );
    }
    return SizedBox.fromSize(size: widget.size, child: result);
  }

  ui.Image? _colours(String? blurhash) {
    if (blurhash == null) return null;
    final made = _store.colours(blurhash);
    if (made == null && !_asked.contains(blurhash)) {
      _asked.add(blurhash);
      unawaited(
        _store.makeColours(blurhash).then((image) {
          if (mounted && image != null) setState(() {});
        }),
      );
    }
    return made;
  }

  final _asked = <String>{};

  List<Widget> _tags(
    AppLocalizations texts,
    AttachmentContent content, {
    required bool isSmall,
    required bool isLong,
    required bool isTall,
    required bool isResting,
  }) => [
    if (content.cameUnencrypted)
      PositionedDirectional(
        top: 8,
        start: 8,
        end: 8,
        child: Align(
          alignment: AlignmentDirectional.topStart,
          // Where there are no words, the large picture has them.
          child: GestureDetector(
            excludeFromSemantics: true,
            onTap: isSmall
                ? null
                : () => widget.presses.onExplain(widget.message),
            child: AppPictureTag(
              icon: AppIcons.warning,
              text: isSmall ? null : texts.attachmentUnencrypted,
            ),
          ),
        ),
      ),
    if (content.kind == AttachmentKind.video)
      PositionedDirectional(
        bottom: 8,
        start: 8,
        child: AppPictureTag(
          icon: AppIcons.video,
          text: switch (content.duration) {
            final time? => texts.length(time),
            _ => null,
          },
        ),
      )
    else if (isResting)
      PositionedDirectional(
        bottom: 8,
        start: 8,
        child: AppPictureTag(
          icon: AppIcons.play,
          text: isSmall ? null : texts.attachmentMoving,
        ),
      )
    else if (isLong)
      PositionedDirectional(
        bottom: 8,
        start: 8,
        child: AppPictureTag(
          text: isTall ? texts.attachmentLong : texts.attachmentWide,
        ),
      ),
  ];
}

/// Shows [child] only after a while.
class AppearsLate extends StatefulWidget {
  const AppearsLate({super.key, required this.child});

  final Widget child;

  @override
  State<AppearsLate> createState() => _AppearsLateState();
}

class _AppearsLateState extends State<AppearsLate> {
  bool _isLate = false;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(AppDurations.late, () => setState(() => _isLate = true));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _isLate ? widget.child : const SizedBox();
}
