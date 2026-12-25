// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/drafts.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../lanes/lane_tabs.dart';
import '../lanes/lane_texts.dart';
import '../lanes/lanes_controller.dart';
import '../media/paste_files.dart';
import '../media/recording.dart';
import '../media/voice_field.dart';
import '../search/chat_finder.dart';
import '../shared/action_button.dart';
import '../shared/chat_texts.dart';
import 'composer_bars.dart';
import 'issue_note.dart';

/// What the field asks of the conversation around it.
abstract interface class ComposerActions implements LaneActions {
  void send();
  void edit(Message message);

  /// Lets go of what the text is about. A changed text can be brought back.
  void clearTarget();

  /// Loads the message that the text is about.
  void findTarget(DraftTarget target);
  void showMessage(Message message);

  /// Shows what can be sent besides a text.
  void openAttachMenu(Rect place);
  Future<bool> pasteFiles();

  /// Something of the user is in the chat now.
  void onStored();

  /// Somebody types, so whatever would take that away ends.
  void onTyped();
  void say(String? text, {({String label, VoidCallback go})? way});
}

/// The field of a chat with everything that can stand above it, or why there is
/// none. "Around the field" in DESIGN.md has the rules.
class ComposerArea extends ConsumerStatefulWidget {
  const ComposerArea({
    super.key,
    required this.chatId,
    required this.ending,
    required this.maxHeight,
    required this.controller,
    required this.focusNode,
    required this.voice,
    required this.canAttach,
    required this.isTargetLost,
    required this.actions,
    this.tabsKey,
  });

  final String chatId;
  final ChatEnding? ending;

  /// The rest between the header and the keyboard belongs to the messages.
  final double maxHeight;
  final TextEditingController controller;
  final FocusNode focusNode;
  final VoiceFieldController voice;
  final bool canAttach;

  /// The message that the text is about could not be loaded.
  final bool isTargetLost;
  final ComposerActions actions;

  /// Of the tabs, for whoever has to know where they are.
  final GlobalKey<AppLaneTabsState>? tabsKey;

  @override
  ConsumerState<ComposerArea> createState() => _ComposerAreaState();
}

class _ComposerAreaState extends ConsumerState<ComposerArea> {
  late final OpenBars _openBars;

  /// The bars that are there, the oldest first. Null before the first look.
  List<String>? _arrived;
  String? _first;

  /// The one that opened the list, because somebody would look for it.
  String? _missed;

  String get _chatId => widget.chatId;
  Drafts get _drafts => ref.read(draftsProvider);

  @override
  void initState() {
    super.initState();
    _openBars = ref.read(openBarsProvider.notifier);
  }

  @override
  void dispose() {
    final (bars, chatId) = (_openBars, _chatId);
    // Nothing may change while widgets go.
    scheduleMicrotask(() => bars.close(chatId));
    super.dispose();
  }

  /// Every bar there is. A new one is one line here.
  List<ComposerBar> _bars(List<ComposerBar> ofVoice) {
    final view = ref.watch(timelineProvider(_chatId));
    final all = [
      ...ofVoice,
      ?identityBar(ref, _chatId),
      ?failureBar(
        ref,
        _chatId,
        onAgain: _canSend(view) ? widget.actions.send : null,
      ),
      ?_threadBar(),
      if (!view.isOpen || view.state.rights.canSend) ?_targetBar(),
      ?issueBar(ref, _chatId),
      ?ignoredBar(
        ref,
        _chatId,
        onProblem: (text) {
          if (mounted) widget.actions.say(text);
        },
      ),
    ];
    final before = _arrived;
    final arrived = _arrived = [
      ...?before?.where((id) => all.any((bar) => bar.bar.id == id)),
      for (final bar in all)
        if (!(before?.contains(bar.bar.id) ?? false)) bar.bar.id,
    ];
    final ordered = orderBars(all, arrived: arrived);
    final first = ordered.firstOrNull?.bar.id;
    // Nobody looks for what they have just begun, or hears a voice without its
    // controls.
    final missed = ordered
        .skip(1)
        .where(
          (bar) =>
              // What comes together with it, such as an answer that could not be
              // sent, is no surprise.
              before != null &&
                  before.contains(first) &&
                  bar.rank.isOwnStep &&
                  !before.contains(bar.bar.id) ||
              bar.bar.id == keptRecording &&
                  bar.bar.id == _first &&
                  ref.read(recordingProvider).preview != null,
        )
        .firstOrNull;
    _first = first;
    if (missed != null) {
      _missed = missed.bar.id;
      _afterwards(() => _openBars.open(_chatId));
    } else if (ordered.length < 2 && ref.read(openBarsProvider) == _chatId) {
      _afterwards(() => _openBars.close(_chatId));
    }
    return ordered;
  }

  /// Why nothing can be sent to the lane of the field. An edit does not go
  /// there.
  LaneBlock? get _block => _drafts.targetOf(_chatId)?.use == DraftUse.edit
      ? null
      : ref.watch(lanesProvider(_chatId).select((lanes) => lanes.block));

  ComposerBar? _threadBar() {
    final block = _block;
    if (block == null) return null;
    final texts = AppLocalizations.of(context);
    final lanes = ref.read(lanesProvider(_chatId).notifier);
    return noticeBar(
      BarRank.blocked,
      id: 'thread',
      icon: AppIcons.thread,
      title: texts.threadBlocked,
      text: switch (block) {
        LaneBlock.notAllowed => texts.threadBlockedText,
        LaneBlock.isGone => texts.threadGoneText,
      },
      ways: [
        switch (block) {
          LaneBlock.notAllowed => (
            label: texts.threadAsReply,
            go: () => lanes.answerPlainly(_drafts.threadOf(_chatId)!),
          ),
          LaneBlock.isGone => (label: texts.threadLeave, go: lanes.leaveThread),
        },
      ],
    );
  }

  void _afterwards(VoidCallback action) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) action();
      });

  /// Which message the text is about.
  ComposerBar? _targetBar() {
    final target = _drafts.targetOf(_chatId);
    if (target == null) return null;
    final texts = AppLocalizations.of(context);
    final view = ref.watch(timelineProvider(_chatId));
    final message = view.find(target.messageId);
    final isEdit = target.use == DraftUse.edit;
    final isLost = message == null && widget.isTargetLost;
    final title = isEdit
        ? texts.editTitle
        : message == null
        ? texts.actionReply
        : message.isMine
        ? texts.replyTitleOwn
        : texts.replyTitle(texts.sender(message));
    void sendWithout() {
      _drafts.loseTarget(_chatId);
      if (widget.controller.text.trim().isNotEmpty) widget.actions.send();
    }

    final ways = <BarWay>[
      if (isLost) ...[
        (label: texts.tryAgain, go: () => widget.actions.findTarget(target)),
        if (isEdit)
          // The text stays in the field, below what waited behind it.
          (label: texts.editAsNew, go: () => _drafts.loseTarget(_chatId))
        else if (view.canSend)
          (label: texts.replyWithout, go: sendWithout),
      ],
    ];
    return (
      rank: BarRank.target,
      bar: AppComposerBar(
        // The ID of the message changes when the server has it.
        id: 'target ${target.use.name} ${message?.key ?? target.messageId}',
        name: title,
        room: isLost ? 104 : 58,
        build: (context, {required isTight}) => AppReplyBar(
          icon: isEdit ? AppIcons.edit : AppIcons.reply,
          title: title,
          text: isLost
              ? texts.targetFailed
              : message == null
              ? texts.quoteLoading
              : texts.content(message.content).replaceAll(RegExp(r'\s+'), ' '),
          closeLabel: isEdit ? texts.editCancel : texts.replyCancel,
          onClose: widget.actions.clearTarget,
          isTight: isTight,
          onPressed: message != null
              ? () => widget.actions.showMessage(message)
              : isTight && isLost
              ? () => showNotice(
                  context,
                  title: title,
                  text: texts.targetFailed,
                  ways: ways,
                )
              : null,
          actions: [
            for (final way in ways)
              AppTextLink(label: way.label, onPressed: way.go),
          ],
        ),
      ),
    );
  }

  /// An answer waits until its message is here.
  bool _canSend(TimelineView view) {
    final target = _drafts.targetOf(_chatId);
    return view.canSend &&
        _block == null &&
        (target == null || view.find(target.messageId) != null);
  }

  /// Only of what can be seen: a warning in front of an answer keeps it. That
  /// the answer itself was not sent is about nothing else.
  EscapeStep? _step(List<ComposerBar> bars) => nextEscape({
    if (bars.length > 1 && ref.watch(openBarsProvider) == _chatId)
      EscapeStep.bars,
    if (_drafts.targetOf(_chatId) != null &&
        const [
          BarRank.target,
          BarRank.notSent,
        ].contains(bars.firstOrNull?.rank))
      EscapeStep.target,
    if (ref.watch(
      chatFinderProvider.select((finder) => finder?.chatId == _chatId),
    ))
      EscapeStep.find,
  });

  void _escape(EscapeStep step) {
    switch (step) {
      case EscapeStep.bars:
        _openBars.close(_chatId);
        if (!isTouchPlatform) widget.focusNode.requestFocus();
      case EscapeStep.target:
        widget.actions.clearTarget();
      case EscapeStep.find:
        ref.read(chatFinderProvider.notifier).close();
      case EscapeStep.panel || EscapeStep.preview || EscapeStep.lane:
        // Come with their pieces.
        break;
    }
  }

  void _show(bool isOpen) =>
      isOpen ? _openBars.open(_chatId) : _openBars.close(_chatId);

  void _onClosed() {
    _missed = null;
    // It would go on without its controls. Those of one that is not finished
    // are in the field.
    final hasControls =
        _first == keptRecording ||
        ref.read(recordingProvider).live?.chatId == _chatId;
    if (!hasControls) ref.read(recordingProvider.notifier).stopListening();
    _afterwards(_keepFocus);
  }

  /// What had the keyboard may be hidden now, and Esc has to be heard.
  void _keepFocus() {
    if (!isTouchPlatform &&
        // What lies above the chat keeps the keyboard.
        !AppStage.isCovered(context) &&
        FocusManager.instance.primaryFocus is FocusScopeNode) {
      widget.focusNode.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(openBarsProvider, (before, now) {
      if (now == _chatId) _afterwards(_keepFocus);
      if (before == _chatId && now == null) _onClosed();
    });
    final texts = AppLocalizations.of(context);
    final view = ref.watch(timelineProvider(_chatId));
    if (view.isOpen ? !view.state.isMember : widget.ending != null) {
      _afterwards(() => _openBars.close(_chatId));
      return _Ended(chatId: _chatId, ending: widget.ending);
    }
    if (view.isOpen && !view.state.rights.canSend) {
      return _area(
        texts,
        _bars(const []),
        AppNotice(icon: AppIcon(AppIcons.info), text: texts.readOnly),
      );
    }
    final actions = widget.actions;
    final isEdit = _drafts.targetOf(_chatId)?.use == DraftUse.edit;
    final ownLast = view.messages.where(view.canEdit).firstOrNull;
    final lanes = ref.watch(lanesProvider(_chatId));
    final theme = AppTheme.of(context);
    return VoiceField(
      chatId: _chatId,
      controller: widget.voice,
      canRecord: widget.canAttach,
      isEditing: isEdit,
      onBegin: () => actions.say(null),
      onSay: actions.say,
      onSent: actions.onStored,
      onDone: () {
        if (!isTouchPlatform) widget.focusNode.requestFocus();
      },
      builder: (context, voice, ofVoice) {
        final bars = _bars(ofVoice);
        final step = _step(bars);
        return _area(
          texts,
          bars,
          PasteFiles(
            onPaste: actions.pasteFiles,
            child: AppComposer(
              voice: voice,
              onAttach: widget.canAttach ? actions.openAttachMenu : null,
              attachLabel: texts.attachButton,
              attachShortcut: isTouchPlatform
                  ? const []
                  : shortcutOf(context, AppAction.attachFiles),
              controller: widget.controller,
              focusNode: widget.focusNode,
              // An edit stays with its message, whatever is chosen.
              label: isEdit ? texts.editTitle : texts.fieldLabel(lanes),
              sendLabel: isEdit ? texts.editSave : texts.sendLabel(lanes),
              isChanging: isEdit,
              color: isEdit || lanes.selected == null
                  ? null
                  : theme.laneColor(lanes.selected!.column),
              onChanged: (text) {
                actions.onTyped();
                if (!isEdit) {
                  ref
                      .read(timelineProvider(_chatId).notifier)
                      .setTyping(isTyping: text.isNotEmpty);
                }
              },
              onArrowUp: ownLast == null ? null : () => actions.edit(ownLast),
              onEscape: step == null ? null : () => _escape(step),
              onSend: _canSend(view) ? actions.send : null,
            ),
          ),
          tabs: laneTabs(context, lanes, actions, key: widget.tabsKey),
        );
      },
    );
  }

  Widget _area(
    AppLocalizations texts,
    List<ComposerBar> bars,
    Widget composer, {
    AppLaneTabs? tabs,
  }) {
    final waiting = bars.skip(1).map((bar) => bar.bar.name);
    final isOpen = ref.watch(openBarsProvider) == _chatId;
    final step = _step(bars);
    return AppActions(
      handlers: {
        AppAction.showBars: bars.length < 2 || AppStage.isCovered(context)
            ? null
            : () => _show(!isOpen),
      },
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        // The field has its own, which knows about words that are composed.
        onKeyEvent: (_, event) {
          if (step == null ||
              event.logicalKey != LogicalKeyboardKey.escape ||
              event is KeyUpEvent ||
              widget.focusNode.hasFocus) {
            return KeyEventResult.ignored;
          }
          if (event is KeyDownEvent) _escape(step);
          return KeyEventResult.handled;
        },
        child: AppComposerArea(
          composer: composer,
          tabs: tabs,
          maxHeight: widget.maxHeight,
          bars: [for (final bar in bars) bar.bar],
          isOpen: isOpen,
          reveal: _missed,
          onToggle: _show,
          more: texts.barsMore(waiting.length),
          moreLabel: texts.barsMoreLabel(waiting.length, waiting.join('; ')),
          less: texts.barsLess,
          shortcut: isTouchPlatform
              ? const []
              : shortcutOf(context, AppAction.showBars),
        ),
      ),
    );
  }
}

/// Somebody who is out of the chat can still read what is here.
class _Ended extends ConsumerWidget {
  const _Ended({required this.chatId, required this.ending});

  final String chatId;
  final ChatEnding? ending;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final reason = texts.said(ending?.reason ?? '');
    final name = ending == null ? '' : texts.personName(ending!.by);
    return AppNotice(
      icon: AppIcon(AppIcons.info),
      title: switch (ending?.kind) {
        null => texts.endedLeft,
        EndingKind.banned => texts.endedBanned(name),
        _ => texts.endedRemoved(name),
      },
      text: [
        if (reason.isNotEmpty) texts.endedReason(reason),
        texts.endedReadOnly,
      ].join('\n'),
      actions: [
        AppButton(
          label: texts.endedClose,
          onPressed: () {
            final directory = ref.read(accountProvider).directory;
            if (ending != null) {
              unawaited(failureIn(() => directory.dismissEnding(chatId)));
            }
            ref.read(openChatProvider.notifier).open(null);
          },
        ),
      ],
    );
  }
}
