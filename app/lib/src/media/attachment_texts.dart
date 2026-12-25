// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_matrix/pictures.dart' show PictureSize;
import 'package:app_ui/app_ui.dart';
import 'package:intl/intl.dart';

import '../../l10n/generated/app_localizations.dart';
import 'system_files.dart';

/// Pictures and files in words.
extension AttachmentTexts on AppLocalizations {
  String attachmentKind(AttachmentKind kind) => switch (kind) {
    AttachmentKind.picture => attachmentPicture,
    AttachmentKind.video => attachmentVideo,
    AttachmentKind.sound => attachmentSound,
    AttachmentKind.voice => attachmentVoice,
    AttachmentKind.file => attachmentFile,
  };

  String fileName(AttachmentContent content) =>
      content.name.isEmpty ? attachmentNameless : content.name;

  /// What it is, for a line about the message: a file by its name, everything
  /// else by its kind. Nobody remembers the name of a picture.
  String attachment(AttachmentContent content) => [
    content.kind == AttachmentKind.file
        ? fileName(content)
        : attachmentKind(content.kind),
    if (content.caption.isNotEmpty) content.caption,
  ].join(' · ');

  /// A size as computers count it on this system: in steps of a thousand.
  String fileSize(int count) {
    if (count < 1000) return bytes(count);
    var size = count / 1000;
    var unit = 'KB';
    for (final next in const ['MB', 'GB']) {
      if (size < 999.5) break;
      size /= 1000;
      unit = next;
    }
    final digits = size < 9.95 && unit != 'KB' ? 1 : 0;
    final number = NumberFormat.decimalPatternDigits(
      locale: localeName,
      decimalDigits: digits,
    );
    return '${number.format(size)}\u00a0$unit';
  }

  /// Hours only if there are any, as on every player.
  String length(Duration length) {
    String two(int number) => '$number'.padLeft(2, '0');
    final minutes = length.inMinutes;
    final seconds = two(length.inSeconds % 60);
    return minutes < 60
        ? '$minutes:$seconds'
        : '${length.inHours}:${two(minutes % 60)}:$seconds';
  }

  /// Below the name of a file: what kind it is, how long and how large. Without
  /// [hasLength] something else says how long it is.
  String fileFacts(
    AttachmentContent content, {
    int? size,
    bool hasLength = true,
  }) {
    final dot = content.name.lastIndexOf('.');
    final ending = dot < 0 ? '' : content.name.substring(dot + 1);
    return [
      if (content.kind != AttachmentKind.file)
        attachmentKind(content.kind)
      else if (ending.isNotEmpty && ending.length <= 5)
        ending.toUpperCase()
      else
        attachmentFile,
      if (content.duration case final time? when hasLength) length(time),
      if (size ?? content.size case final size?) fileSize(size),
    ].join(' · ');
  }

  /// Why a file is not here.
  String loadProblem(AttachmentProblem problem) => switch (problem) {
    AttachmentProblem.unreachable => problemUnreachable,
    AttachmentProblem.missing => problemMissing,
    AttachmentProblem.tooLarge => problemTooLarge,
    AttachmentProblem.damaged => problemDamaged,
    AttachmentProblem.refused => problemRefused,
    AttachmentProblem.deviceFailed => problemDevice,
  };

  String sizeName(PictureSize size) => switch (size) {
    PictureSize.small => sendSmall,
    PictureSize.normal => sendNormal,
    PictureSize.original => sendOriginal,
  };

  /// A picture that cannot be drawn here, and how it can be kept.
  String notShown(SystemFiles system) =>
      system.canSave ? problemNotShown : problemNotShownShare;

  String keeping(SystemFiles system) =>
      system.canSave ? exportSaveAs : exportShare;

  /// Why a file did not go out.
  String sendProblem(AttachmentProblem? problem) => switch (problem) {
    AttachmentProblem.unreachable => sendProblemUnreachable,
    AttachmentProblem.tooLarge => sendProblemTooLarge,
    AttachmentProblem.refused => sendProblemRefused,
    AttachmentProblem.deviceFailed => sendProblemDevice,
    AttachmentProblem.missing ||
    AttachmentProblem.damaged ||
    null => sendFailed,
  };

  /// Several that were sent together.
  String album(List<Message> messages) =>
      messages.any(
        (m) => switch (m.content) {
          AttachmentContent(:final kind) => kind == AttachmentKind.video,
          _ => false,
        },
      )
      ? attachmentVisuals(messages.length)
      : attachmentPictures(messages.length);
}

/// Whether a second try can end differently.
bool canTryAgain(AttachmentProblem problem) => switch (problem) {
  AttachmentProblem.tooLarge || AttachmentProblem.damaged => false,
  _ => true,
};

AppIconData attachmentIcon(AttachmentKind kind) => switch (kind) {
  AttachmentKind.picture => AppIcons.picture,
  AttachmentKind.video => AppIcons.video,
  AttachmentKind.sound => AppIcons.music,
  AttachmentKind.voice => AppIcons.mic,
  AttachmentKind.file => AppIcons.file,
};

/// From 0 to 1, or null if nobody knows how much there is.
double? shareOf(AttachmentProgress? progress) {
  final total = progress?.total;
  return progress == null || total == null || total <= 0
      ? null
      : (progress.done / total).clamp(0, 1).toDouble();
}
