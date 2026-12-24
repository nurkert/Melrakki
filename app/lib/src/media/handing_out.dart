// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_matrix/files.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import 'attachment_status.dart';
import 'attachment_texts.dart';
import 'system_files.dart';

/// Ways out of the app for a file. Each begins with a press of the person.
enum WayOut { save, open, share }

/// What became of it, as a sentence. Null if there is nothing to say.
typedef HandedOut = ({String? said, bool isProblem});

/// Loads the file of a message if it is not here yet, and hands it out.
///
/// A program is only ever saved: see [isProgram]. Whoever offers the ways says
/// so before.
Future<HandedOut> handOut(
  WidgetRef ref,
  AppLocalizations texts, {
  required String chatId,
  required Message message,
  required WayOut way,
  Rect? from,
}) async {
  final content = message.content as AttachmentContent;
  // On phones all of this is gone while the sheet of the system is open.
  final system = ref.read(systemFilesProvider);
  final provider = attachmentStatusProvider((
    chatId: chatId,
    messageKey: message.key,
    part: AttachmentPart.full,
  ));
  final file = await ref.read(provider.notifier).load();
  if (file == null) {
    final problem = ref.context.mounted ? ref.read(provider)?.problem : null;
    return (
      said: problem == null ? null : texts.loadProblem(problem),
      isProblem: problem != null,
    );
  }
  final name = exportName(
    content.name,
    file.type,
    fallback: texts.attachmentKind(content.kind),
  );
  final Handout handout;
  try {
    // On phones the sheet is the only way to save.
    if ((way == WayOut.open || way == WayOut.share && system.canSave) &&
        isProgram(name, await file.read(0, fileStartSize))) {
      return (said: null, isProblem: false);
    }
    final export = (name: name, type: file.type, file: file);
    handout = await switch (way) {
      WayOut.save => system.save(export),
      WayOut.open => system.openElsewhere(export),
      WayOut.share => system.share(export, from: from),
    };
  } on AccountException {
    return (said: texts.exportFailed, isProblem: true);
  }
  return switch (handout) {
    Handout.failed => (said: texts.exportFailed, isProblem: true),
    // Only a program that is missing stops it there.
    Handout.stopped when way == WayOut.open => (
      said: texts.exportNoApp,
      isProblem: true,
    ),
    Handout.done when way == WayOut.save => (
      said: texts.exportSaved,
      isProblem: false,
    ),
    _ => (said: null, isProblem: false),
  };
}

/// The place of a control on the screen, for the sheet that grows out of it.
Rect? placeOnScreen(BuildContext context) {
  final box = context.findRenderObject();
  return box is RenderBox && box.hasSize
      ? box.localToGlobal(Offset.zero) & box.size
      : null;
}
