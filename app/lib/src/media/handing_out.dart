// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_matrix/files.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import 'attachment_dialog.dart';
import 'attachment_status.dart';
import 'attachment_texts.dart';
import 'system_files.dart';

/// Ways out of the app for a file. Each begins with a press of the person.
enum WayOut { save, open, share }

/// What became of it, as a sentence. Null if there is nothing to say.
///
/// With [needsWarning] nothing has happened yet: only [AttachmentDialog] may
/// do it, which says first what the file is.
typedef HandedOut = ({String? said, bool isProblem, bool needsWarning});

HandedOut _told(String? said, {bool isProblem = false}) =>
    (said: said, isProblem: isProblem, needsWarning: false);

/// Loads the file of a message if it is not here yet, and hands it out.
///
/// A program is only ever saved, see [isProgram], and only once somebody
/// [isWarned]. That holds for everything that claims to be a picture as well:
/// its name and its kind are words of the sender. Whoever [knowsKind] was told
/// that it is none.
Future<HandedOut> handOut(
  WidgetRef ref,
  AppLocalizations texts, {
  required String chatId,
  required Message message,
  required WayOut way,
  bool isWarned = false,
  bool knowsKind = false,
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
    return _told(
      problem == null ? null : texts.loadProblem(problem),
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
    final isDanger = isProgram(name, await file.read(0, fileStartSize));
    // On phones the sheet is the only way to save.
    final isSaving = way == WayOut.save || !system.canSave;
    // What claims to be a picture and is something else opens somewhere else
    // than somebody expects.
    final isOther =
        way == WayOut.open &&
        content.kind == AttachmentKind.picture &&
        file.kind != AttachmentKind.picture;
    if (isDanger && !(isWarned && isSaving) || isOther && !knowsKind) {
      return (said: null, isProblem: false, needsWarning: true);
    }
    final export = (name: name, type: file.type, file: file);
    handout = await switch (way) {
      WayOut.save => system.save(
        export,
        mayReplace: (name) async {
          final context = ref.context;
          return context.mounted && await _mayReplace(context, texts, name);
        },
      ),
      WayOut.open => system.openElsewhere(export),
      WayOut.share => system.share(export, from: from),
    };
  } on AccountException {
    return _told(texts.exportFailed, isProblem: true);
  }
  return switch (handout) {
    Handout.failed => _told(texts.exportFailed, isProblem: true),
    Handout.damaged => _told(texts.exportDamaged, isProblem: true),
    // Only a program that is missing stops it there.
    Handout.stopped when way == WayOut.open => _told(
      texts.exportNoApp,
      isProblem: true,
    ),
    Handout.done when way == WayOut.save => _told(texts.exportSaved),
    // Or somebody changes it there, and the lock takes the work with it.
    Handout.done when way == WayOut.open => _told(texts.exportOpened),
    _ => _told(null),
  };
}

/// The way in which a file can be kept on this system.
WayOut keepingOn(SystemFiles system) =>
    system.canSave ? WayOut.save : WayOut.share;

Future<bool> _mayReplace(
  BuildContext context,
  AppLocalizations texts,
  String name,
) async =>
    await showAppDialog<bool>(
      context,
      closeLabel: texts.close,
      builder: (context) => AppDialog(
        title: texts.exportReplaceTitle,
        closeLabel: texts.close,
        actions: [
          AppButton(
            label: texts.cancel,
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
          ),
          AppButton(
            label: texts.exportReplace,
            kind: AppButtonKind.danger,
            onPressed: () => Navigator.pop(context, true),
          ),
        ],
        child: Text(
          texts.exportReplaceText('\u2068$name\u2069'),
          style: AppTheme.of(context).text(AppTextSizes.body),
        ),
      ),
    ) ??
    false;

/// The place of a control on the screen, for the sheet that grows out of it.
Rect? placeOnScreen(BuildContext context) {
  final box = context.findRenderObject();
  return box is RenderBox && box.hasSize
      ? box.localToGlobal(Offset.zero) & box.size
      : null;
}
