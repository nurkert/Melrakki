// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/files.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../shared/chat_texts.dart';
import 'attachment_status.dart';
import 'attachment_texts.dart';
import 'handing_out.dart';

/// What a file is, and the ways it can leave the app.
class AttachmentDialog extends ConsumerStatefulWidget {
  const AttachmentDialog({
    super.key,
    required this.chatId,
    required this.messageKey,
  });

  final String chatId;
  final String messageKey;

  @override
  ConsumerState<AttachmentDialog> createState() => _AttachmentDialogState();
}

class _AttachmentDialogState extends ConsumerState<AttachmentDialog> {
  WayOut? _running;
  HandedOut? _result;

  /// What the first bytes say, once the file is here.
  Uint8List _start = Uint8List(0);
  AttachmentFile? _read;

  Future<void> _go(
    Message message,
    WayOut way,
    BuildContext button, {
    required bool isDanger,
    required bool isOther,
  }) async {
    final texts = AppLocalizations.of(context);
    setState(() {
      _running = way;
      _result = null;
    });
    final result = await handOut(
      ref,
      texts,
      chatId: widget.chatId,
      message: message,
      way: way,
      // Both stand above the buttons.
      isWarned: isDanger,
      knowsKind: isOther,
      from: placeOnScreen(button),
    );
    if (!mounted) return;
    setState(() {
      _running = null;
      _result = result;
    });
  }

  void _look(AttachmentFile file) {
    if (_read != null) return;
    _read = file;
    unawaited(
      file.read(0, fileStartSize).then((start) {
        if (mounted) setState(() => _start = start);
      }, onError: (_) {}),
    );
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final view = ref.watch(timelineProvider(widget.chatId));
    final message = view.find(widget.messageKey);
    final content = message?.content;
    if (message == null || content is! AttachmentContent) {
      return AppDialog(
        title: texts.attachmentFile,
        closeLabel: texts.close,
        child: Text(texts.quoteMissing, style: theme.text(AppTextSizes.body)),
      );
    }
    final status = ref.watch(
      attachmentStatusProvider((
        chatId: widget.chatId,
        messageKey: message.key,
        part: AttachmentPart.full,
      )),
    );
    if (status?.file case final file?) _look(file);
    final system = ref.watch(systemFilesProvider);
    final isDanger = isProgram(content.name, _start);
    final isOther =
        content.kind == AttachmentKind.picture &&
        (status?.file != null && status!.file!.kind != AttachmentKind.picture);
    final progress = _running == null ? null : status?.progress;
    final share = shareOf(progress);
    final result = _result;
    final ways = [
      // The sheet of a phone is the only way to keep a file there.
      if (system.canShare && (!isDanger || !system.canSave)) WayOut.share,
      if (system.canSave) WayOut.save,
      if (system.canOpen && !isDanger) WayOut.open,
    ];
    return AppDialog(
      title: content.kind == AttachmentKind.file
          ? texts.attachmentFile
          : texts.attachmentKind(content.kind),
      closeLabel: texts.close,
      actions: [
        for (final way in ways)
          Builder(
            builder: (button) => AppButton(
              label: switch (way) {
                WayOut.save => texts.exportSaveAs,
                WayOut.open => texts.exportOpenWith,
                WayOut.share => texts.exportShare,
              },
              busy: _running == way,
              autofocus: way == ways.last,
              kind: way == ways.last && !isDanger
                  ? AppButtonKind.primary
                  : AppButtonKind.secondary,
              onPressed: _running != null && _running != way
                  ? null
                  : () => unawaited(
                      _go(
                        message,
                        way,
                        button,
                        isDanger: isDanger,
                        isOther: isOther,
                      ),
                    ),
            ),
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppFileRow(
            icon: attachmentIcon(content.kind),
            name: texts.fileName(content),
            text: progress == null || share == null
                ? texts.fileFacts(content, size: status?.file?.size)
                : texts.attachmentLoadingShare((share * 100).floor()),
            isRunning: progress != null,
            progress: share,
            action: progress == null
                ? null
                : AppFileAction(
                    AppIcons.close,
                    texts.attachmentStop,
                    () => ref
                        .read(
                          attachmentStatusProvider((
                            chatId: widget.chatId,
                            messageKey: message.key,
                            part: AttachmentPart.full,
                          )).notifier,
                        )
                        .cancel(),
                  ),
          ),
          if (content.cameUnencrypted) ...[
            const SizedBox(height: 14),
            AppNotice(
              icon: AppIcon(AppIcons.unlocked),
              tone: AppNoticeTone.warning,
              title: texts.attachmentUnencrypted,
              text: texts.attachmentUnencryptedText,
            ),
          ],
          const SizedBox(height: 14),
          if (isOther && !isDanger) ...[
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              title: texts.exportOtherTitle,
              text: texts.exportOtherText,
            ),
            const SizedBox(height: 14),
          ],
          if (isDanger)
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              title: texts.exportProgramTitle,
              text: system.canSave
                  ? texts.exportProgramText(
                      texts.author(message),
                      Brand.shortName,
                    )
                  : texts.exportProgramShare(
                      texts.author(message),
                      Brand.shortName,
                    ),
            )
          else
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                texts.exportNote(Brand.shortName),
                style: theme.text(
                  AppTextSizes.small,
                  color: theme.colors.textMuted,
                ),
              ),
            ),
          if (result?.said case final said?) ...[
            const SizedBox(height: 14),
            AppNotice(
              icon: AppIcon(
                result!.isProblem ? AppIcons.warning : AppIcons.check,
              ),
              tone: result.isProblem
                  ? AppNoticeTone.warning
                  : AppNoticeTone.info,
              text: said,
            ),
          ],
        ],
      ),
    );
  }
}
