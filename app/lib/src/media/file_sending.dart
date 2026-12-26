// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/drafts.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../lanes/lanes_controller.dart';
import 'chosen_files.dart';
import 'file_drops.dart';
import 'send_dialog.dart';
import 'system_files.dart';

/// The ways files take into a chat: chosen, pasted or dropped, then shown once
/// more before they are sent.
mixin FileSending<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  String get chatId;
  String get chatName;
  Drafts get drafts;
  FocusNode get composerFocus;

  /// What was written below the files is the text of the field again.
  void keepText(String text);

  /// Something of the user is in the chat now.
  void onStored();

  /// Says something above the field for a moment. With [isFragile] typing ends
  /// it, because going back would lose what is typed.
  void say(
    String? text, {
    bool isSearch,
    VoidCallback? undo,
    bool isFragile,
    ({String label, VoidCallback go})? way,
  });

  late final WaitingFiles waitingFiles = ref.read(waitingFilesProvider);
  late final FileDrops drops = ref.read(fileDropsProvider);
  late final SystemFiles system = ref.read(systemFilesProvider);

  /// The preview of what was chosen is on the screen.
  bool isPreviewing = false;
  bool _isChoosing = false;

  /// Not while a sent message is changed: only its words can be. Nor where the
  /// field writes to a thread that takes nothing.
  bool canAttach(TimelineView view) =>
      view.canSend &&
      drafts.targetOf(chatId)?.use != DraftUse.edit &&
      ref.read(lanesProvider(chatId)).block == null;

  /// For the command, which has no button: the start of the field.
  Rect fieldPlace() {
    final box = composerFocus.context?.findRenderObject();
    return box is RenderBox && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : Rect.zero;
  }

  void attach(Rect place) => openSources(place);

  /// Files, and [others] that can be sent below them. If only one thing can be
  /// chosen, that happens at once.
  @protected
  void openSources(Rect place, {List<AppContextMenuEntry> others = const []}) {
    final sources = system.sources;
    if (sources.length == 1 && others.isEmpty) {
      return unawaited(_choose(sources.first));
    }
    final texts = AppLocalizations.of(context);
    unawaited(
      showAppContextMenu(
        context,
        place: place,
        label: texts.attachButton,
        closeLabel: texts.close,
        entries: [
          for (final source in sources)
            AppContextMenuEntry(
              switch (source) {
                FileSource.photos => texts.attachPhotos,
                FileSource.camera => texts.attachCamera,
                FileSource.files => texts.attachFilesEntry,
              },
              switch (source) {
                FileSource.photos => AppIcons.picture,
                FileSource.camera => AppIcons.camera,
                FileSource.files => AppIcons.file,
              },
              () => unawaited(_choose(source)),
            ),
          ...others,
        ],
      ),
    );
  }

  Future<void> _choose(FileSource source) async {
    if (_isChoosing) return;
    _isChoosing = true;
    try {
      // On phones this view is gone until the choice comes back.
      await _take(system.pick(source));
    } on SourceException catch (problem) {
      if (!mounted) return;
      final texts = AppLocalizations.of(context);
      say(
        !problem.isRefused
            ? texts.failureUnexpected
            : source == FileSource.camera
            ? texts.attachNoCamera
            : texts.attachNoPhotos,
        way: problem.isRefused && system.canOpenSettings
            ? (
                label: texts.noticesOpenSettings,
                go: () => unawaited(system.openSettings()),
              )
            : null,
      );
    } finally {
      _isChoosing = false;
    }
  }

  /// They wait where neither a covered app nor another chat loses them.
  Future<bool> _take(Future<PickedFiles> choice) async {
    final waiting = waitingFiles;
    final userId = ref.read(userIdProvider);
    final id = chatId;
    final picked = await choice;
    if (userId == null || picked.isNothing) {
      return false;
    }
    if (picked.files.isEmpty) {
      if (mounted) {
        final texts = AppLocalizations.of(context);
        say(
          [
            if (picked.folders > 0) texts.attachFolders,
            if (picked.unreadable > 0)
              texts.attachUnreadable(picked.unreadable),
          ].join(' '),
        );
      }
      return true;
    }
    waiting.put(userId, id, picked);
    return true;
  }

  void takeDropped(List<String> paths) =>
      unawaited(_take(system.readPaths(paths)));

  Future<bool> pasteFiles() async {
    if (!canAttach(ref.read(timelineProvider(chatId)))) return false;
    return _take(system.paste(AppLocalizations.of(context).attachmentPicture));
  }

  /// Shows what waits here, whoever chose it and when.
  void showWaiting() {
    if (!mounted || isPreviewing) return;
    final waiting = waitingFiles.of(ref.read(userIdProvider), chatId);
    final view = ref.read(timelineProvider(chatId));
    if (waiting == null || !canAttach(view)) return;
    isPreviewing = true;
    unawaited(_preview());
  }

  Future<void> _preview() async {
    // The listener can be called while something is built.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final texts = AppLocalizations.of(context);
    final again = waitingFiles.of(ref.read(userIdProvider), chatId)?.insteadOf;
    await showAppDialog<void>(
      context,
      closeLabel: texts.close,
      builder: (_) => SendDialog(
        chatId: chatId,
        to: chatName,
        caption: again?.caption ?? drafts.of(chatId),
        onCaption: (text) {
          // The draft is about something else then.
          if (again == null) keepText(text);
        },
        onMore: attach,
        onPaste: pasteFiles,
        onSend: (files, draft, to) => _sendFiles(files, draft, to, again),
      ),
    );
    // Not when the app was covered or locked: then this never goes on.
    isPreviewing = false;
    final rest = waitingFiles.value;
    waitingFiles.clear();
    if (rest == null || !mounted) return;
    // One touch beside it is no decision to throw all of it away.
    say(
      texts.sendPutAway(rest.files.length),
      isFragile: false,
      undo: () {
        say(null);
        waitingFiles.change(rest);
      },
    );
  }

  Future<bool> _sendFiles(
    List<NewAttachment> files,
    String draft,
    Destination to,
    RefusedFiles? insteadOf,
  ) async {
    final isStored = await ref
        .read(timelineProvider(chatId).notifier)
        .sendFiles(files, draft, to: to, insteadOf: insteadOf);
    if (!mounted || !isStored) return isStored;
    onStored();
    return true;
  }
}
