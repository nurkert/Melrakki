// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../l10n/action_labels.dart';
import '../../l10n/generated/app_localizations.dart';
import '../chats/timeline_controller.dart';
import '../shared/action_button.dart';
import '../shared/failure_text.dart';
import '../workplace/kept_chats.dart';
import 'chat_finder.dart';

/// Searches the open chat, in the place of its title.
class FindBar extends ConsumerStatefulWidget {
  const FindBar({super.key, required this.focusNode, required this.onClose});

  final FocusNode focusNode;
  final VoidCallback onClose;

  @override
  ConsumerState<FindBar> createState() => _FindBarState();
}

class _FindBarState extends ConsumerState<FindBar> {
  late final _text = TextEditingController(
    text: ref.read(chatFinderProvider)?.text,
  );

  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_onFocus);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_onFocus);
    _text.dispose();
    super.dispose();
  }

  /// Coming back, the next thing that is typed takes the place of the old one.
  void _onFocus() {
    if (!widget.focusNode.hasFocus) return;
    _text.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _text.text.length,
    );
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final finder = ref.read(chatFinderProvider.notifier);
    final view = ref.watch(chatFinderProvider);
    if (view == null) return const SizedBox();
    final count = view.hasMore
        ? '${NumberFormat.decimalPattern(texts.localeName).format(view.ids.length)}+'
        : '${view.ids.length}';
    final isTyped = !view.query.isTooShort;
    final (note, noteAction) = _reach(texts, view);
    AppFindStep step(AppAction action, VoidCallback? onPressed) => (
      label: texts.action(action),
      shortcut: isTouchPlatform ? const [] : shortcutOf(context, action),
      onPressed: onPressed,
    );
    return AppFindBar(
      controller: _text,
      focusNode: widget.focusNode,
      label: texts.findField,
      count: !isTyped || view.hasFailed
          ? ''
          : view.ids.isEmpty
          ? (view.isWaiting ? '' : texts.findNone)
          : texts.findCount('${view.at + 1}', count),
      countLabel: isTyped && view.ids.isNotEmpty
          ? texts.findCountSpoken('${view.at + 1}', count)
          : null,
      isBusy: view.isWaiting && view.ids.isEmpty,
      above: step(AppAction.nextHit, view.hasOlder ? finder.older : null),
      below: step(AppAction.previousHit, view.hasNewer ? finder.newer : null),
      closeLabel: texts.findClose,
      note: note,
      noteAction: noteAction,
      onChanged: finder.search,
      onClose: widget.onClose,
    );
  }

  /// How far this device could look, once there is no older hit, and the way
  /// to more.
  (String?, Widget?) _reach(AppLocalizations texts, FinderView view) {
    final finder = ref.read(chatFinderProvider.notifier);
    final (:hasOlder, :failure, :oldest) = ref.watch(
      timelineProvider(view.chatId).select(
        (t) => (
          hasOlder: t.hasOlder,
          failure: t.loadFailure,
          oldest: t.messages.lastOrNull?.time,
        ),
      ),
    );
    if (view.query.isTooShort) return (null, null);
    if (view.hasFailed) return (texts.searchUnavailable, null);
    String day(DateTime time) =>
        DateFormat.yMMMMd(texts.localeName).format(time.toLocal());
    // The button goes away with its press, so the field gets the keyboard.
    AppButton button(String label, VoidCallback action) => AppButton(
      label: label,
      onPressed: () {
        action();
        if (!isTouchPlatform) widget.focusNode.requestFocus();
      },
    );
    if (view.isLoading) {
      return (
        texts.findLoading(day(oldest ?? DateTime.now())),
        button(texts.searchStop, finder.stopLoading),
      );
    }
    if (view.isFar) {
      return (texts.findFar, button(texts.findGo, finder.goThere));
    }
    final reach = view.reach;
    if (view.isWaiting || view.hasOlder || view.hasMore || reach == null) {
      return (null, null);
    }
    final note = [
      if (view.readiness == SearchReadiness.preparing)
        texts.searchPreparing
      else if (view.readiness == SearchReadiness.behind)
        texts.searchBehind
      else if (reach.isComplete)
        ref.read(keptChatsProvider) == null
            ? texts.findAll
            : texts.olderElsewhere
      else if (reach.since case final since?)
        texts.findSince(day(since)),
      if (reach.hasGap) texts.findGap,
      if (reach.unreadable > 0) texts.findUnreadable(reach.unreadable),
      if (failure != null) texts.failure(failure),
    ].join(' ');
    return (
      note.isEmpty ? null : note,
      !reach.isComplete && hasOlder
          ? button(texts.findOlder, () => unawaited(finder.loadOlder()))
          : null,
    );
  }
}
