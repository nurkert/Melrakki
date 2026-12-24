// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:app_core/app_core.dart';
import 'package:app_matrix/pictures.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import 'attachment_texts.dart';
import 'chosen_files.dart';
import 'picture_store.dart';
import 'system_files.dart';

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
    required this.onSend,
  });

  final String chatId;

  /// The name of the chat.
  final String to;

  /// The text that stood in the field becomes the caption.
  final String caption;
  final ValueChanged<String> onCaption;
  final void Function(FileSource source, BuildContext button) onMore;

  /// Whether everything is stored now, and will go out.
  final Future<bool> Function(List<NewAttachment> files, String caption) onSend;

  @override
  ConsumerState<SendDialog> createState() => _SendDialogState();
}

class _SendDialogState extends ConsumerState<SendDialog> {
  late final WaitingFiles _waiting = ref.read(waitingFilesProvider);
  late final _caption = TextEditingController(text: widget.caption);
  final _thumbs = <Key, OpenedPicture?>{};
  final _requests = <PictureRequest>[];

  /// The last ones that waited, while the dialog goes.
  late ChosenFiles _files =
      _waiting.value ??
      ChosenFiles(userId: '', chatId: widget.chatId, files: const []);
  int? _limit;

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

  final _unreadable = <Key>{};

  /// Whether it goes out as it is, with everything that is hidden in it.
  bool _isUnchanged(ChosenFile file) =>
      file.kind != AttachmentKind.picture || _unreadable.contains(file.key);

  /// Why a file cannot go out, or null. A picture is made smaller first.
  String? _reasonAgainst(AppLocalizations texts, ChosenFile file) {
    if (file.size == 0) return texts.sendEmpty;
    if (!_isUnchanged(file)) return null;
    const own = ChatAttachments.largest;
    final limit = math.min(_limit ?? own, own);
    if (file.size <= limit) return null;
    final size = texts.fileSize(limit);
    return limit == own
        ? texts.sendTooLargeHere(size)
        : texts.sendTooLarge(size);
  }

  Future<NewAttachment> _prepare(ChosenFile file, String caption) async {
    if (!_isUnchanged(file)) {
      try {
        return await preparedPicture(
          await file.readAll(),
          name: file.name,
          caption: caption,
          size: _files.size,
        );
      } on AccountException {
        // Never silently as it is: it is marked, and somebody decides again.
        setState(() => _unreadable.add(file.key));
        rethrow;
      }
    }
    return NewAttachment(
      kind: file.kind == AttachmentKind.picture
          ? AttachmentKind.file
          : file.kind,
      name: file.name,
      bytes: file.open(),
      caption: caption,
    );
  }

  Future<void> _send() async {
    final texts = AppLocalizations.of(context);
    if (_preparing != null || _files.files.isEmpty) return;
    if (_files.files.any((f) => _reasonAgainst(texts, f) != null)) return;
    final caption = _caption.text;
    final ready = <NewAttachment>[];
    setState(() => _problem = null);
    try {
      for (final (i, file) in _files.files.indexed) {
        setState(() => _preparing = i + 1);
        ready.add(await _prepare(file, i == 0 ? caption.trim() : ''));
        if (!mounted) return;
      }
      if (await widget.onSend(ready, caption)) {
        if (mounted) Navigator.pop(context);
        return;
      }
      if (mounted) setState(() => _problem = texts.failureUnexpected);
    } on AccountException {
      if (mounted) setState(() => _problem = texts.sendUnreadable);
    } catch (_) {
      // It was moved or deleted meanwhile.
      if (mounted) setState(() => _problem = texts.sendFailedHere);
    } finally {
      if (mounted) setState(() => _preparing = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final files = _files.files;
    final pictures = files.where((f) => !_isUnchanged(f)).length;
    final unchanged = [
      for (final f in files)
        if (_isUnchanged(f)) f,
    ];
    final isBusy = _preparing != null;
    final isBlocked = files.any((f) => _reasonAgainst(texts, f) != null);
    final sources = ref.watch(systemFilesProvider).sources;
    Text small(String text) => Text(
      text,
      style: theme.text(AppTextSizes.small, color: theme.colors.textMuted),
    );
    void change(ChosenFiles next) => _waiting.change(next);
    return AppDialog(
      title: pictures == files.length
          ? texts.sendTitlePictures(files.length)
          : texts.sendTitle(files.length),
      closeLabel: texts.close,
      actions: [
        for (final source in sources)
          Builder(
            builder: (button) => AppButton(
              label: sources.length == 1
                  ? texts.sendMore
                  : switch (source) {
                      FileSource.photos => texts.attachPhotos,
                      FileSource.camera => texts.attachCamera,
                      FileSource.files => texts.attachFilesEntry,
                    },
              icon: AppIcon(sourceIcon(source, isOnly: sources.length == 1)),
              onPressed: isBusy || files.length >= ChosenFiles.most
                  ? null
                  : () => widget.onMore(source, button),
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
            child: small(texts.sendTo(widget.to)),
          ),
          IgnorePointer(
            ignoring: isBusy,
            child: _ChosenList(
              files: files,
              thumbs: _thumbs,
              isUnchanged: _isUnchanged,
              reasonAgainst: (f) => _reasonAgainst(texts, f),
              onRemove: (file) {
                if (files.length == 1) return Navigator.pop(context);
                change(_files.remove(file));
              },
              onMove: (file, by) => change(_files.move(file, by)),
            ),
          ),
          const SizedBox(height: 14),
          Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: _onKey,
            child: AppTextField(
              controller: _caption,
              label: pictures > 0 ? texts.sendCaption : texts.sendCaptionFile,
              maxLines: 4,
              autofocus: !isTouchPlatform,
              capitalization: TextCapitalization.sentences,
              onChanged: widget.onCaption,
            ),
          ),
          if (pictures > 0) ...[
            const SizedBox(height: 18),
            AppSectionLabel(texts.sendSize),
            AppSegmented<PictureSize>(
              options: {
                PictureSize.small: texts.sendSmall,
                PictureSize.normal: texts.sendNormal,
                PictureSize.original: texts.sendOriginal,
              },
              value: _files.size,
              touch: isTouchPlatform,
              onChanged: isBusy ? null : (size) => change(_files.sized(size)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
              child: small(
                '${switch (_files.size) {
                  PictureSize.small => texts.sendSmallText,
                  PictureSize.normal => texts.sendNormalText,
                  PictureSize.original => texts.sendOriginalText,
                }} ${texts.sendCleaned}',
              ),
            ),
          ],
          if (unchanged.isNotEmpty) ...[
            const SizedBox(height: 16),
            AppNotice(
              icon: AppIcon(AppIcons.info),
              title: texts.sendUnchangedTitle,
              text: texts.sendUnchanged(
                unchanged.length,
                '\u2068${unchanged.first.name}\u2069',
              ),
            ),
          ],
          for (final said in [
            if (isBlocked) texts.sendBlocked,
            if (_files.unreadable > 0)
              texts.attachUnreadable(_files.unreadable),
            if (_files.hadMore) texts.attachMost(ChosenFiles.most),
            ?_problem,
          ]) ...[
            const SizedBox(height: 12),
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: said,
            ),
          ],
          if (_preparing case final at?) ...[
            const SizedBox(height: 12),
            Semantics(
              liveRegion: true,
              child: small(texts.sendPreparing(at, files.length)),
            ),
          ],
        ],
      ),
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

AppIconData sourceIcon(FileSource source, {bool isOnly = false}) => isOnly
    ? AppIcons.plus
    : switch (source) {
        FileSource.photos => AppIcons.picture,
        FileSource.camera => AppIcons.camera,
        FileSource.files => AppIcons.file,
      };

/// The chosen files in the order they go out. One alone is shown large.
class _ChosenList extends StatelessWidget {
  const _ChosenList({
    required this.files,
    required this.thumbs,
    required this.isUnchanged,
    required this.reasonAgainst,
    required this.onRemove,
    required this.onMove,
  });

  final List<ChosenFile> files;
  final Map<Key, OpenedPicture?> thumbs;
  final bool Function(ChosenFile file) isUnchanged;
  final String? Function(ChosenFile file) reasonAgainst;
  final ValueChanged<ChosenFile> onRemove;
  final void Function(ChosenFile file, int by) onMove;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final alone = files.length == 1 ? files.first : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (alone != null && !isUnchanged(alone))
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: ClipRRect(
              borderRadius: theme.radius(AppRadii.l),
              child: SizedBox(
                height: 220,
                child: AppPicture(
                  image: thumbs[alone.key]?.image,
                  isCut: false,
                ),
              ),
            ),
          ),
        for (final (i, file) in files.indexed)
          _ChosenRow(
            key: file.key,
            file: file,
            thumb: file == alone && !isUnchanged(file)
                ? null
                : thumbs[file.key],
            text:
                reasonAgainst(file) ??
                [
                  texts.fileSize(file.size),
                  if (isUnchanged(file)) texts.sendUnchangedTitle.toLowerCase(),
                ].join(' · '),
            isRefused: reasonAgainst(file) != null,
            onRemove: () => onRemove(file),
            onEarlier: files.length < 2 ? null : () => onMove(file, -1),
            isFirst: i == 0,
          ),
      ],
    );
  }
}

class _ChosenRow extends StatelessWidget {
  const _ChosenRow({
    super.key,
    required this.file,
    required this.thumb,
    required this.text,
    required this.isRefused,
    required this.onRemove,
    required this.onEarlier,
    required this.isFirst,
  });

  final ChosenFile file;
  final OpenedPicture? thumb;
  final String text;
  final bool isRefused;
  final VoidCallback onRemove;

  /// Null if there is no order.
  final VoidCallback? onEarlier;
  final bool isFirst;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final name = file.name.isEmpty ? texts.attachmentNameless : file.name;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: AppFileRow(
              icon: attachmentIcon(file.kind),
              image: thumb?.image,
              name: name,
              text: text,
              warns: isRefused,
            ),
          ),
          if (onEarlier != null) ...[
            AppIconButton(
              icon: AppIcon(AppIcons.above),
              label: texts.sendEarlier(name),
              onPressed: isFirst ? null : onEarlier,
              touch: isTouchPlatform,
            ),
          ],
          AppIconButton(
            icon: AppIcon(AppIcons.close),
            label: texts.sendRemove(name),
            onPressed: onRemove,
            touch: isTouchPlatform,
          ),
        ],
      ),
    );
  }
}
