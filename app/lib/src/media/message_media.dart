// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/timeline_rows.dart';
import 'attachment_picture.dart';
import 'attachment_status.dart';
import 'attachment_texts.dart';
import 'sound_views.dart';

/// What stands in the bubble of a message with a file, or of an album. Null for
/// every other message.
///
/// A new kind of message with its own controls, such as a voice message that
/// can be played, gets its widget in the switch here.
AppBubbleMedia? mediaOf(
  MessageRow row, {
  required String chatId,
  required AttachmentPresses presses,
  required Set<String> gone,
  required bool hasText,

  /// In an album, the key of the message that the keyboard is at.
  String? chosen,
  required void Function(Message message) onMenu,
}) {
  final message = row.message;
  final content = message.content;
  if (content is! AttachmentContent) return null;
  if (row.album.isNotEmpty) {
    AppAlbumPlaces places(double width) => AppAlbumPlaces.of([
      for (final m in row.album) claimedSize(m.content as AttachmentContent),
    ], width: width);
    return AppBubbleMedia(
      isFlush: true,
      speaks: true,
      width: (widest) => math.min(widest, AppPictureRoom.longest),
      builder: (context, width) {
        final all = places(width);
        return AppAlbum(
          places: all,
          children: [
            for (final (i, m) in row.album.indexed)
              AttachmentPicture(
                key: ValueKey(m.key),
                chatId: chatId,
                message: m,
                size: all.places[i].size,
                presses: presses,
                tile: (at: i + 1, count: row.album.length),
                isGone: gone.contains(m.id),
                isChosen: chosen == m.key,
                onMenu: gone.contains(m.id) ? null : () => onMenu(m),
              ),
          ],
        );
      },
    );
  }
  // One that nobody described has a place of its own only if there is
  // something to see.
  final isSeen = switch (content.kind) {
    AttachmentKind.picture => true,
    AttachmentKind.video => content.hasPreview,
    _ => false,
  };
  if (!isSeen) {
    if (content.kind == AttachmentKind.voice) {
      return AppBubbleMedia(
        speaks: true,
        width: (widest) => math.min(widest, 320),
        builder: (context, width) =>
            VoiceView(chatId: chatId, message: message, presses: presses),
      );
    }
    if (content.kind == AttachmentKind.sound) {
      return AppBubbleMedia(
        speaks: true,
        width: (widest) => math.min(widest, 300),
        builder: (context, width) =>
            SoundView(chatId: chatId, message: message, presses: presses),
      );
    }
    return AppBubbleMedia(
      width: (widest) => math.min(widest, 300),
      builder: (context, width) =>
          FileRowView(chatId: chatId, message: message, presses: presses),
    );
  }
  Size room(double widest) =>
      AppPictureRoom.of(claimedSize(content), widest: widest, hasText: hasText);
  return AppBubbleMedia(
    isFlush: true,
    width: (widest) => room(widest).width,
    builder: (context, width) => AttachmentPicture(
      chatId: chatId,
      message: message,
      size: Size(width, room(width).height),
      presses: presses,
    ),
  );
}

/// A file that is only handed out: its name, what it is, and how far it is.
class FileRowView extends ConsumerWidget {
  const FileRowView({
    super.key,
    required this.chatId,
    required this.message,
    required this.presses,
    this.play,
    this.track,
    this.problem,
    this.action,
  });

  final String chatId;
  final Message message;
  final AttachmentPresses presses;

  /// See [AppFileRow], for what can be played.
  final AppPlayButton? play;
  final Widget? track;

  /// Why it could not be played, and what works instead.
  final String? problem;
  final AppFileAction? action;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final content = message.content as AttachmentContent;
    final place = (
      chatId: chatId,
      messageKey: message.key,
      part: AttachmentPart.full,
    );
    final status = ref.watch(attachmentStatusProvider(place));
    final isOnWay =
        message.delivery != null && message.delivery != Delivery.sent;
    final failed = message.delivery == Delivery.failed;
    final progress = failed ? null : status?.progress;
    final share = shareOf(progress);
    final problem = isOnWay ? null : status?.problem;
    final facts = texts.fileFacts(
      content,
      size: status?.file?.size,
      // The line below knows it better than the sender.
      hasLength: track == null,
    );
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: () => presses.onOpen(message),
        child: AppFileRow(
          icon: attachmentIcon(content.kind),
          name: texts.fileName(content),
          text: progress == null || share == null
              ? facts
              : isOnWay
              ? texts.attachmentSendingShare((share * 100).floor())
              : texts.attachmentLoadingShare((share * 100).floor()),
          warning: problem != null
              ? texts.loadProblem(problem)
              : this.problem ??
                    (content.cameUnencrypted
                        ? texts.attachmentUnencrypted
                        : null),
          onAccent: message.isMine,
          isRunning: progress != null,
          progress: share,
          play: play,
          track: track,
          action: failed && status?.problem == AttachmentProblem.tooLarge
              ? null
              : failed
              ? AppFileAction(
                  AppIcons.retry,
                  texts.retry,
                  () => presses.onRetry(message),
                )
              : progress != null && !(play?.isLoading ?? false)
              ? AppFileAction(
                  AppIcons.close,
                  isOnWay ? texts.takeBack : texts.attachmentStop,
                  () => isOnWay
                      ? presses.onTakeBack(message)
                      : ref
                            .read(attachmentStatusProvider(place).notifier)
                            .cancel(),
                )
              : action,
        ),
      ),
    );
  }
}
