// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:app_core/app_core.dart';
import 'package:app_matrix/pictures.dart';
import 'package:app_player/app_player.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/drafts.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../lanes/lane_texts.dart';
import '../lanes/lanes_controller.dart';
import '../shared/chat_texts.dart';
import 'attachment_texts.dart';
import 'chosen_files.dart';
import 'handing_out.dart';
import 'paste_files.dart';
import 'picture_store.dart';
import 'playing.dart';

/// Shows what was chosen before anything is sent: in which order, with which
/// words, how large, and what it can tell about the person.
///
/// It shows the waiting files of [WaitingFiles] and changes them, so that it
/// comes back as it was after a phone has covered the app.
class SendDialog extends ConsumerStatefulWidget {
  const SendDialog({
    super.key,
    required this.chatId,
    required this.to,
    required this.caption,
    required this.onCaption,
    required this.onMore,
    required this.onPaste,
    required this.onSend,
  });

  final String chatId;

  /// The name of the chat.
  final String to;

  /// The text that stood in the field becomes the caption.
  final String caption;
  final ValueChanged<String> onCaption;

  /// Gets the place of the button on the screen.
  final ValueChanged<Rect> onMore;

  /// See [PasteFiles.onPaste].
  final Future<bool> Function() onPaste;

  /// Whether everything is stored now, and will go out.
  final Future<bool> Function(
    List<NewAttachment> files,
    String caption,
    Destination to,
  )
  onSend;

  @override
  ConsumerState<SendDialog> createState() => _SendDialogState();
}

class _SendDialogState extends ConsumerState<SendDialog> {
  late final WaitingFiles _waiting = ref.read(waitingFilesProvider);
  late final _caption = TextEditingController(text: widget.caption);
  final _thumbs = <Key, OpenedPicture?>{};
  final _requests = <PictureRequest>[];

  /// What the player knows of a video or sound: its first picture, which also
  /// goes along, and how long it is. Null inside if it does not play here.
  final _looks = <Key, Future<MediaLook?>>{};
  final _lengths = <Key, Duration?>{};

  /// The last ones that waited, while the dialog goes.
  late ChosenFiles _files =
      _waiting.value ??
      ChosenFiles(userId: '', chatId: widget.chatId, files: const []);
  int? _limit;

  /// What is still larger than the server takes once it is prepared.
  final _tooLarge = <(Key, PictureSize)>{};

  /// Where it goes that is being prepared, or null.
  Destination? _goesTo;

  /// It is being stored, which nothing takes back.
  bool _isStoring = false;

  /// Keeps the field and its keyboard where it moves on a low screen.
  final _field = GlobalKey();

  /// Which one is being prepared, or null.
  int? _preparing;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _waiting.addListener(_onFiles);
    _open(_files);
    unawaited(_askLimit());
  }

  @override
  void dispose() {
    _waiting.removeListener(_onFiles);
    _caption.dispose();
    for (final request in _requests) {
      request.cancel();
    }
    for (final picture in _thumbs.values) {
      picture?.dispose();
    }
    super.dispose();
  }

  void _onFiles() {
    final next = _waiting.of(ref.read(userIdProvider), widget.chatId);
    if (next == null) return;
    setState(() {
      _files = next;
      _problem = null;
    });
    _open(next);
  }

  /// Said before the upload and not after it. Without an answer only the limit
  /// of the app counts.
  Future<void> _askLimit() async {
    final attachments = ref
        .read(timelineProvider(widget.chatId).notifier)
        .attachments;
    try {
      final limit = await attachments?.uploadLimit();
      if (mounted) setState(() => _limit = limit);
    } on AccountException {
      return;
    }
  }

  /// Each picture small. One that cannot be opened here cannot be cleaned
  /// either, and goes out as a file.
  void _open(ChosenFiles files) {
    for (final file in files.files) {
      _look(file);
      if (file.kind != AttachmentKind.picture ||
          _thumbs.containsKey(file.key)) {
        continue;
      }
      _thumbs[file.key] = null;
      _requests.add(
        ref
            .read(pictureStoreProvider)
            .open(
              (
                chatId: widget.chatId,
                messageKey: '${file.key}',
                part: AttachmentPart.preview,
                longest: 512,
              ),
              file,
              isKept: false,
              isOwn: true,
              onDone: (picture) {
                if (!mounted) return picture?.dispose();
                setState(() {
                  _thumbs[file.key] = picture;
                  if (picture == null) _unreadable.add(file.key);
                });
              },
            ),
      );
    }
  }

  void _look(ChosenFile file) {
    final type = file.type;
    final isPlayed =
        file.kind == AttachmentKind.video || file.kind == AttachmentKind.sound;
    if (!isPlayed || type == null || _looks.containsKey(file.key)) return;
    // One after the other: a system has few players for films.
    final before = _looks.values.lastOrNull;
    unawaited(
      (_looks[file.key] = _looked(file, type, before)).then((look) {
        if (look == null || !mounted) return look?.picture?.dispose();
        setState(() {
          _lengths[file.key] = look.duration;
          if (look.picture case final picture?) {
            _thumbs[file.key] = OpenedPicture(picture);
          }
        });
      }),
    );
  }

  Future<MediaLook?> _looked(
    ChosenFile file,
    String type,
    Future<MediaLook?>? before,
  ) async {
    await before;
    if (!mounted) return null;
    try {
      return await ref.read(playerProvider).look(sourceOf(file, type));
    } catch (_) {
      // It goes out without a preview then.
      return null;
    }
  }

  final _unreadable = <Key>{};

  /// Whether it goes out as it is, with everything that is hidden in it.
  bool _isUnchanged(ChosenFile file) =>
      file.kind != AttachmentKind.picture || _unreadable.contains(file.key);

  /// Why a file cannot go out, or null. A picture is made smaller first.
  String? _reasonAgainst(AppLocalizations texts, ChosenFile file) {
    if (file.size == 0) return texts.sendEmpty;
    final isUnchanged = _isUnchanged(file);
    if (isUnchanged ? file.size <= _most : !_isTooLarge(file)) return null;
    final size = texts.fileSize(_most);
    return !isUnchanged && _smaller(file) != null
        ? texts.sendTooLargeSize(size)
        : _most == ChatAttachments.largest
        ? texts.sendTooLargeHere(size)
        : texts.sendTooLarge(size);
  }

  int get _most =>
      math.min(_limit ?? ChatAttachments.largest, ChatAttachments.largest);

  bool _isTooLarge(ChosenFile file, [PictureSize? size]) =>
      _tooLarge.contains((file.key, size ?? _files.size));

  /// The next smaller size in which [file] may still go out.
  PictureSize? _smaller(ChosenFile file) => PictureSize.values.reversed
      .where((s) => s.index < _files.size.index && !_isTooLarge(file, s))
      .firstOrNull;

  void _setUnreadable(ChosenFile file) {
    if (mounted) setState(() => _unreadable.add(file.key));
  }

  Future<NewAttachment> _prepare(ChosenFile file, String caption) async {
    if (!_isUnchanged(file)) {
      if (file.size > largestPicture) {
        // Not even read: that many bytes are never prepared.
        _setUnreadable(file);
        throw const AccountException.refused(RefusalReason.tooLong);
      }
      try {
        return await preparedPicture(
          await file.readAll(),
          name: file.name,
          caption: caption,
          size: _files.size,
        );
      } on AccountException {
        // Never silently as it is: it is marked, and somebody decides again.
        _setUnreadable(file);
        rethrow;
      }
    }
    // Said here if it is gone, and not somewhere on its way out.
    await file.read(0, 1);
    final look = await _looks[file.key];
    final picture = mounted ? _thumbs[file.key]?.image : null;
    final small = picture == null || look?.picture == null
        ? null
        : await previewOf(picture);
    return NewAttachment(
      kind: file.kind == AttachmentKind.picture
          ? AttachmentKind.file
          : file.kind,
      name: file.name,
      bytes: file.open(),
      caption: caption,
      duration: look?.duration,
      width: small == null ? null : look!.size.width.round(),
      height: small == null ? null : look!.size.height.round(),
      preview: small?.preview,
      blurhash: small?.blurhash,
    );
  }

  /// The dialog was closed. It is still there while it moves away.
  bool get _isGone => !mounted || !(ModalRoute.of(context)?.isActive ?? false);

  Future<void> _send() async {
    final texts = AppLocalizations.of(context);
    if (_preparing != null || _isGone) return;
    // More can be added meanwhile. It stays for another time.
    final files = _files.files;
    if (files.isEmpty) return;
    if (files.any((f) => _reasonAgainst(texts, f) != null)) return;
    final caption = _caption.text;
    final size = _files.size;
    final ready = <NewAttachment>[];
    var isTooLarge = false;
    final to = ref.read(timelineProvider(widget.chatId).notifier).destination;
    setState(() {
      _problem = null;
      _goesTo = to;
    });
    try {
      for (final (i, file) in files.indexed) {
        setState(() => _preparing = i + 1);
        final next = await _prepare(file, i == 0 ? caption.trim() : '');
        if (_isGone) return;
        if (next.isCleaned && (next.size ?? 0) > _most) {
          isTooLarge = true;
          // An animation keeps its size whatever is chosen.
          final moves = _thumbs[file.key]?.isMoving ?? false;
          _tooLarge.addAll([
            for (final s in moves ? PictureSize.values : [size]) (file.key, s),
          ]);
        }
        ready.add(next);
      }
      if (isTooLarge) return;
      setState(() => _isStoring = true);
      final isStored = await widget.onSend(ready, caption, to);
      if (_isGone) return;
      if (!isStored) {
        return setState(() => _problem = texts.failureUnexpected);
      }
      final rest = _files.without(files);
      _waiting.change(rest);
      if (rest.files.isEmpty) return _leave();
      _caption.clear();
    } on AccountException {
      if (mounted) setState(() => _problem = texts.sendUnreadable);
    } catch (_) {
      // It was moved or deleted meanwhile.
      if (mounted) setState(() => _problem = texts.sendFailedHere);
    } finally {
      if (mounted) {
        setState(() {
          _preparing = null;
          _isStoring = false;
          _goesTo = null;
        });
      }
    }
  }

  /// Something else can lie on it, such as the palette.
  void _leave() {
    final route = ModalRoute.of(context)!;
    route.isCurrent
        ? Navigator.pop(context)
        : Navigator.of(context).removeRoute(route);
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final files = _files.files;
    final pictures = files.where((f) => !_isUnchanged(f)).length;
    final isBusy = _preparing != null;
    final isBlocked = files.any((f) => _reasonAgainst(texts, f) != null);
    final alone = files.length == 1 && pictures == 1 ? files.first : null;
    final media = MediaQuery.of(context);
    // Otherwise what stays at the lower edge leaves no room for the files.
    final isLow =
        media.size.height - media.viewInsets.bottom <
        media.textScaler.scale(600);
    final foot = _foot(texts, isBlocked: isBlocked);
    final size = pictures == 0 ? null : _size(texts, isBusy: isBusy);
    return AppDialog(
      title: pictures == files.length
          ? texts.sendTitlePictures(files.length)
          : texts.sendTitle(files.length),
      closeLabel: texts.close,
      isHeld: _isStoring,
      isList: true,
      cover: ValueListenableBuilder(
        valueListenable: ref.read(fileDropsProvider),
        builder: (context, isOver, _) => AppDropTarget(
          isVisible: isOver,
          text: texts.attachDropMore,
          note: texts.attachDropNote,
        ),
      ),
      foot: isLow ? null : foot,
      actions: [
        Builder(
          builder: (button) => AppButton(
            label: texts.sendMore,
            icon: AppIcon(AppIcons.plus),
            onPressed: isBusy || files.length >= ChosenFiles.most
                ? null
                : () => widget.onMore(placeOnScreen(button) ?? Rect.zero),
          ),
        ),
        AppButton(
          label: texts.send,
          kind: AppButtonKind.primary,
          busy: isBusy,
          onPressed: isBlocked || files.isEmpty
              ? null
              : () => unawaited(_send()),
        ),
      ],
      child: CustomScrollView(
        shrinkWrap: true,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(_edge, 8, _edge, 0),
            sliver: SliverToBoxAdapter(
              child: _head(texts, size: alone == null ? size : null),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: _edge),
            sliver: SliverIgnorePointer(
              ignoring: isBusy,
              sliver: alone != null
                  ? SliverToBoxAdapter(
                      child: _ChosenPicture(
                        file: alone,
                        thumb: _thumbs[alone.key],
                        onRemove: () => Navigator.pop(context),
                      ),
                    )
                  : _list(texts),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(_edge, 0, _edge, _edge),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (alone != null) ?size,
                  if (isLow) ...[const SizedBox(height: 14), foot],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  static const _edge = 22.0;

  /// Words begin where the title does.
  static const _inset = EdgeInsets.symmetric(horizontal: 4);

  Widget _small(String text) {
    final theme = AppTheme.of(context);
    return Text(
      text,
      style: theme.text(AppTextSizes.small, color: theme.colors.textMuted),
    );
  }

  Widget _warning(String text, {List<Widget> actions = const []}) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Semantics(
      liveRegion: true,
      child: AppNotice(
        icon: AppIcon(AppIcons.warning),
        tone: AppNoticeTone.warning,
        text: text,
        actions: actions,
      ),
    ),
  );

  /// Where it goes, and what of the choice is not here.
  Widget _head(AppLocalizations texts, {required Widget? size}) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_files.insteadOf == null) _answered(texts),
      Padding(
        padding: _inset + const EdgeInsets.only(bottom: 12),
        child: _to(texts),
      ),
      if (_files.hadMore) _warning(texts.attachMost(ChosenFiles.most)),
      if (_files.unreadable > 0)
        _warning(texts.attachUnreadable(_files.unreadable)),
      if (_files.folders > 0) _warning(texts.attachFolders),
      if (size != null) ...[size, const SizedBox(height: 10)],
    ],
  );

  /// The chat, and the thread where there is one: what waited behind this can
  /// have changed it.
  Widget _to(AppLocalizations texts) {
    final lanes = ref.watch(lanesProvider(widget.chatId));
    return StreamBuilder(
      stream: ref.read(draftsProvider).changes,
      builder: (context, _) => _small(
        texts.goesTo(context, widget.to, lanes, switch (_files.insteadOf) {
          null when _goesTo != null => _goesTo!.target.threadId,
          null => ref.read(draftsProvider).threadOf(widget.chatId),
          final refused => refused.target.threadId,
        }),
      ),
    );
  }

  /// The message that they answer, as above the field.
  Widget _answered(AppLocalizations texts) {
    final drafts = ref.read(draftsProvider);
    final view = ref.watch(timelineProvider(widget.chatId));
    return StreamBuilder(
      stream: drafts.changes,
      builder: (context, _) {
        final target = drafts.targetOf(widget.chatId);
        if (target?.use != DraftUse.reply) return const SizedBox();
        final message = view.find(target!.messageId);
        return Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: AppReplyBar(
            icon: AppIcons.reply,
            title: message == null
                ? texts.actionReply
                : message.isMine
                ? texts.replyTitleOwn
                : texts.replyTitle(texts.sender(message)),
            text: message == null
                ? texts.quoteLoading
                : texts
                      .content(message.content)
                      .replaceAll(RegExp(r'\s+'), ' '),
            closeLabel: texts.replyCancel,
            onClose: () => drafts.clearTarget(widget.chatId),
          ),
        );
      },
    );
  }

  Widget _size(AppLocalizations texts, {required bool isBusy}) {
    final theme = AppTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: _inset + const EdgeInsets.only(bottom: 6),
          child: Text(
            texts.sendSize,
            style: theme.text(AppTextSizes.small, weight: FontWeight.w600),
          ),
        ),
        AppSegmented<PictureSize>(
          options: {
            for (final size in PictureSize.values) size: texts.sizeName(size),
          },
          value: _files.size,
          touch: isTouchPlatform,
          onChanged: isBusy
              ? null
              : (size) => _waiting.change(_files.sized(size)),
        ),
        Padding(
          padding: _inset + const EdgeInsets.only(top: 8),
          child: _small(
            '${switch (_files.size) {
              PictureSize.small => texts.sendSmallText,
              PictureSize.normal => texts.sendNormalText,
              PictureSize.original => texts.sendOriginalText,
            }} ${texts.sendCleaned}',
          ),
        ),
      ],
    );
  }

  Widget _list(AppLocalizations texts) {
    final files = _files.files;
    return SliverReorderableList(
      itemCount: files.length,
      onReorderStart: (_) => AppHaptics.of(context).mark(),
      onReorderItem: (from, to) =>
          _waiting.change(_files.move(files[from], to)),
      proxyDecorator: (child, _, _) {
        final theme = AppTheme.of(context);
        return DecoratedBox(
          decoration: BoxDecoration(
            color: theme.colors.dialog,
            borderRadius: theme.radius(AppRadii.m),
            boxShadow: theme.shadow(theme.colors.floatingShadow),
          ),
          child: child,
        );
      },
      itemBuilder: (context, i) {
        final file = files[i];
        return _ChosenRow(
          key: file.key,
          index: i,
          file: file,
          thumb: _thumbs[file.key],
          length: _lengths[file.key],
          reason: _reasonAgainst(texts, file),
          onRemove: () => files.length == 1
              ? Navigator.pop(context)
              : _waiting.change(_files.remove(file)),
          onEarlier: files.length < 2
              ? null
              : () => _waiting.change(_files.move(file, i - 1)),
        );
      },
    );
  }

  /// What has to be seen before somebody presses the button below it.
  Widget _foot(AppLocalizations texts, {required bool isBlocked}) {
    final files = _files.files;
    final unchanged = files.where(_isUnchanged).toList();
    final blocked = [
      for (final f in files)
        if (_reasonAgainst(texts, f) != null) f,
    ];
    // Only if it helps all of them.
    final smaller = [
      for (final f in blocked) _isUnchanged(f) ? null : _smaller(f),
    ];
    final size = smaller.contains(null) || smaller.isEmpty
        ? null
        : smaller.whereType<PictureSize>().reduce(
            (a, b) => a.index < b.index ? a : b,
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_problem case final problem?) _warning(problem),
        if (isBlocked)
          _warning(
            // One picture alone has no row that says it.
            files.length == 1 && !_isUnchanged(files.single)
                ? _reasonAgainst(texts, files.single)!
                : size != null
                ? texts.sendTooLargeSize(texts.fileSize(_most))
                : texts.sendBlocked,
            actions: [
              if (size != null)
                AppButton(
                  label: texts.sendUseSize(texts.sizeName(size)),
                  onPressed: () => _waiting.change(_files.sized(size)),
                ),
            ],
          ),
        PasteFiles(
          key: _field,
          onPaste: widget.onPaste,
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: _onKey,
            child: AppTextField(
              controller: _caption,
              label: files.length > unchanged.length
                  ? texts.sendCaption
                  : texts.sendCaptionFile,
              maxLines: 4,
              autofocus: !isTouchPlatform,
              capitalization: TextCapitalization.sentences,
              onChanged: widget.onCaption,
            ),
          ),
        ),
        if (unchanged.isNotEmpty)
          Padding(
            padding: _inset + const EdgeInsets.only(top: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppIcon(
                  AppIcons.info,
                  size: AppTextSizes.title,
                  color: AppTheme.of(context).colors.textMuted,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: _small(
                    texts.sendUnchanged(
                      unchanged.length,
                      '\u2068${unchanged.first.name}\u2069',
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (_preparing case final at?)
          Padding(
            padding: _inset + const EdgeInsets.only(top: 10),
            child: Semantics(
              liveRegion: true,
              child: _small(texts.sendPreparing(at, files.length)),
            ),
          ),
      ],
    );
  }

  /// As in the field below the chat: Enter sends, Shift+Enter begins a line.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final isEnter =
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    final composing = _caption.value.composing;
    if (!isEnter ||
        event is! KeyDownEvent ||
        HardwareKeyboard.instance.isShiftPressed ||
        composing.isValid && !composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    unawaited(_send());
    return KeyEventResult.handled;
  }
}

/// One picture alone, as large as there is room and never with bars beside it.
class _ChosenPicture extends StatelessWidget {
  const _ChosenPicture({
    required this.file,
    required this.thumb,
    required this.onRemove,
  });

  final ChosenFile file;
  final OpenedPicture? thumb;
  final VoidCallback onRemove;

  /// Always kept, so that nothing jumps when the picture is there.
  static const _height = 220.0;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final name = file.name.isEmpty ? texts.attachmentNameless : file.name;
    final image = thumb?.image;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: _height,
          child: Center(
            child: AspectRatio(
              // A very long one still leaves room for the button on it.
              aspectRatio: image == null
                  ? 3 / 2
                  : (image.width / image.height).clamp(0.4, 5),
              child: ClipRRect(
                borderRadius: theme.radius(AppRadii.l),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    AppPicture(image: image, isCut: false),
                    PositionedDirectional(
                      top: 6,
                      end: 6,
                      child: AppPictureButton(
                        icon: AppIcons.close,
                        label: texts.sendRemove(name),
                        onPressed: onRemove,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 16),
          child: AppFileName(
            '${texts.fileSize(file.size)} · $name',
            style: theme.text(
              AppTextSizes.small,
              color: theme.colors.textMuted,
            ),
          ),
        ),
      ],
    );
  }
}

/// One of several, in the order they go out. A finger that rests on it or the
/// mouse drags it to another place, and the arrow moves it by one.
class _ChosenRow extends StatelessWidget {
  const _ChosenRow({
    super.key,
    required this.index,
    required this.file,
    required this.thumb,
    required this.length,
    required this.reason,
    required this.onRemove,
    required this.onEarlier,
  });

  final int index;
  final ChosenFile file;
  final OpenedPicture? thumb;

  /// How long a video or sound is, if it is known.
  final Duration? length;

  /// Why it cannot go out.
  final String? reason;
  final VoidCallback onRemove;

  /// Null if there is no order.
  final VoidCallback? onEarlier;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final name = file.name.isEmpty ? texts.attachmentNameless : file.name;
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: MouseRegion(
              cursor: onEarlier == null
                  ? MouseCursor.defer
                  : SystemMouseCursors.grab,
              child: AppFileRow(
                icon: attachmentIcon(file.kind),
                image: thumb?.image,
                name: name,
                text: [
                  if (length case final length?) texts.length(length),
                  texts.fileSize(file.size),
                ].join(' · '),
                warning: reason,
              ),
            ),
          ),
          if (onEarlier != null)
            AppIconButton(
              icon: AppIcon(AppIcons.above),
              label: texts.sendEarlier(name),
              onPressed: index == 0 ? null : onEarlier,
              touch: isTouchPlatform,
            ),
          AppIconButton(
            icon: AppIcon(AppIcons.close),
            label: texts.sendRemove(name),
            onPressed: onRemove,
            touch: isTouchPlatform,
          ),
        ],
      ),
    );
    final isEnabled = onEarlier != null;
    return isTouchPlatform
        ? ReorderableDelayedDragStartListener(
            index: index,
            enabled: isEnabled,
            child: row,
          )
        : ReorderableDragStartListener(
            index: index,
            enabled: isEnabled,
            child: row,
          );
  }
}
