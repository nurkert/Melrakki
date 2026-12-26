// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart' show TextCapitalization;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../lanes/lane_texts.dart';
import '../lanes/lanes_controller.dart';
import '../shared/failure_text.dart';
import 'poll_drafts.dart';
import 'poll_texts.dart';

/// The form of a poll: a new one, or an own one that is changed.
///
/// What is typed is kept at once, see [PollDrafts]. Closing the form loses
/// nothing; it returns a [PollDraft] only if somebody discarded that.
class PollDialog extends ConsumerStatefulWidget {
  const PollDialog({
    super.key,
    required this.chatId,
    required this.to,
    this.changes,
    this.onStored,
  });

  /// The poll goes there, whichever chat is open below by then.
  final String chatId;

  /// The name of the chat.
  final String to;

  /// The key of the poll that is changed.
  final String? changes;

  /// A new poll is stored, and will go out.
  final VoidCallback? onStored;

  @override
  ConsumerState<PollDialog> createState() => _PollDialogState();
}

/// One field of the form.
final class _Field {
  _Field([String text = '']) : text = TextEditingController(text: text);

  /// Of the field with what is said below it.
  final key = GlobalKey();
  final TextEditingController text;
  final focus = FocusNode();

  String get value => NewPoll.cleanPollText(text.text);

  void dispose() {
    text.dispose();
    focus.dispose();
  }
}

class _PollDialogState extends ConsumerState<PollDialog> {
  late final PollDrafts _drafts = ref.read(pollDraftsProvider);

  /// The poll as it is now, where one is changed.
  late final PollDraft? _original;
  late final _Field _question;
  late final List<_Field> _answers;
  late int? _most;

  /// The limit of a poll from elsewhere, where it is neither one nor all.
  int? _limit;
  late PollResults _results;

  /// Somebody pressed Start, so whatever is missing is said now.
  bool _wasTried = false;
  bool _isStoring = false;
  AccountFailure? _failure;

  /// How often a thread had ended when the form was opened.
  late final int _lost;

  @override
  void initState() {
    super.initState();
    _lost = ref.read(lanesProvider(widget.chatId)).lost;
    final content = _message?.content;
    _original = content is PollContent ? PollDraft.of(content) : null;
    final draft =
        _drafts.of(widget.chatId, changes: widget.changes) ??
        _original ??
        const PollDraft();
    _question = _field(draft.question);
    _answers = [for (final text in draft.answers) _field(text)];
    while (_answers.length < NewPoll.fewestOptions) {
      _answers.add(_field());
    }
    _most = draft.most;
    _limit = switch (draft.most) {
      final most? when most > 1 => most,
      _ => null,
    };
    _results = draft.results;
  }

  _Field _field([String text = '']) =>
      // Leaving a field says what is wrong in it.
      _Field(text)..focus.addListener(_onFocus);

  void _onFocus() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    for (final field in [_question, ..._answers]) {
      field.dispose();
    }
    super.dispose();
  }

  TimelineController get _timeline =>
      ref.read(timelineProvider(widget.chatId).notifier);

  Message? get _message => widget.changes == null
      ? null
      : ref.read(timelineProvider(widget.chatId)).find(widget.changes);

  PollDraft get _draft => PollDraft(
    question: _question.text.text,
    answers: [for (final answer in _answers) answer.text.text],
    most: _most,
    results: _results,
  );

  /// Whether there is something that could be lost.
  bool get _hasWork =>
      _original == null ? !_draft.isEmpty : _draft != _original;

  void _keep() => _drafts.keep(
    widget.chatId,
    _hasWork ? _draft : null,
    changes: widget.changes,
  );

  void _change([VoidCallback? change]) {
    setState(() {
      change?.call();
      _failure = null;
    });
    _keep();
  }

  void _addAnswer() {
    if (_answers.length >= NewPoll.mostOptions) return;
    final answer = _field();
    _change(() => _answers.add(answer));
    _afterwards(answer.focus.requestFocus);
  }

  void _removeAnswer(_Field answer) {
    final at = _answers.indexOf(answer);
    _change(() => _answers.remove(answer));
    _answers[at == 0 ? 0 : at - 1].focus.requestFocus();
    // Its widgets are still there until the next frame.
    _afterwards(answer.dispose);
  }

  void _afterwards(VoidCallback action) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) action();
      });

  /// Enter leads through the fields and makes the next one. It never sends.
  void _onSubmitted(_Field field) {
    final next = _answers.indexOf(field) + 1;
    if (next < _answers.length) return _answers[next].focus.requestFocus();
    field.value.isEmpty || _answers.length >= NewPoll.mostOptions
        ? field.focus.nextFocus()
        : _addAnswer();
  }

  String? _problemOf(AppLocalizations texts, _Field field) {
    final value = field.value;
    final isQuestion = field == _question;
    final longest = isQuestion
        ? NewPoll.longestQuestion
        : NewPoll.longestOption;
    if (NewPoll.isTooLong(value, longest)) {
      return texts.pollTooLong(value.runes.length - longest);
    }
    if (isQuestion) {
      return _wasTried && value.isEmpty ? texts.pollNeedsQuestion : null;
    }
    if (value.isEmpty) {
      final filled = _answers.where((a) => a.value.isNotEmpty).length;
      final firstEmpty = _answers.firstWhere((a) => a.value.isEmpty);
      return _wasTried && filled < NewPoll.fewestOptions && field == firstEmpty
          ? texts.pollNeedsAnswers
          : null;
    }
    // Not while somebody types on: "Tea" is on the way to "Teacake".
    final isTwice = _answers
        .takeWhile((a) => a != field)
        .any((a) => a.value == value);
    return isTwice && (_wasTried || !field.focus.hasFocus)
        ? texts.pollTwice
        : null;
  }

  Future<void> _send() async {
    if (_isStoring) return;
    final poll = _draft.poll;
    if (poll.problem != null) {
      setState(() => _wasTried = true);
      final texts = AppLocalizations.of(context);
      final wrong = [
        _question,
        ..._answers,
      ].where((field) => _problemOf(texts, field) != null).firstOrNull;
      wrong?.focus.requestFocus();
      unawaited(_reveal(wrong));
      return;
    }
    setState(() {
      _isStoring = true;
      _failure = null;
    });
    final changed = _message;
    final failure = await (widget.changes == null
        ? _timeline.sendNew(poll)
        : changed == null
        ? Future.value(AccountFailure.refused)
        : _timeline.changePoll(changed.id, poll));
    if (failure == null) {
      _drafts.keep(widget.chatId, null, changes: widget.changes);
      if (widget.changes == null) widget.onStored?.call();
    }
    if (!mounted) return;
    if (failure == null) return _close();
    setState(() {
      _isStoring = false;
      _failure = failure;
    });
  }

  /// The field comes into view by itself, but not what is said below it. That
  /// begins with the frame after the one that gives it the keyboard, and would
  /// take the place of what is asked for before.
  Future<void> _reveal(_Field? wrong) async {
    for (var frames = 0; frames < 2; frames++) {
      await WidgetsBinding.instance.endOfFrame;
    }
    final place = wrong?.key.currentContext;
    if (place == null || !place.mounted) return;
    await Scrollable.ensureVisible(
      place,
      alignment: 0.5,
      duration: AppTheme.of(place).duration(AppDurations.base),
    );
  }

  void _discard() {
    final draft = _draft;
    _drafts.keep(widget.chatId, null, changes: widget.changes);
    _close(draft);
  }

  /// The dialog can have been taken away meanwhile.
  void _close([PollDraft? discarded]) {
    if (ModalRoute.of(context)?.isActive ?? false) {
      Navigator.pop(context, discarded);
    }
  }

  /// Why the poll cannot be sent now, whatever is in the form.
  String? _barrier(AppLocalizations texts, TimelineView view, LanesView lanes) {
    if (view.changedIdentities.isNotEmpty) {
      return texts.failure(AccountFailure.identityChanged);
    }
    if (widget.changes != null) {
      final message = view.find(widget.changes);
      final barrier = message == null
          ? null
          : _timeline.polls?.changeBarrier(message.id);
      return message == null || !view.canChangePoll(message)
          ? texts.pollBarrierOf(barrier ?? PollBarrier.ended)
          : barrier == null || message.delivery == Delivery.failed
          ? null
          : texts.pollBarrierOf(barrier);
    }
    if (!view.canSend) return view.isOpen ? texts.readOnly : null;
    if (!view.state.rights.canStartPoll) return texts.pollNoStart;
    return switch (lanes.block) {
      LaneBlock.notAllowed => texts.threadBlockedText,
      LaneBlock.isGone => texts.threadGoneText,
      null => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    // Keeps the messages open as long as this is.
    final view = ref.watch(timelineProvider(widget.chatId));
    final lanes = ref.watch(lanesProvider(widget.chatId));
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final quiet = theme.text(AppTextSizes.small, color: theme.colors.textMuted);
    final isNew = widget.changes == null;
    final barrier = _barrier(texts, view, lanes);
    final several = _limit == null || _limit! >= _answers.length
        ? texts.pollChooseSeveral
        : texts.pollChooseUpTo(_limit!);
    return AppDialog(
      title: isNew ? texts.actionNewPoll : texts.pollChange,
      closeLabel: texts.close,
      isHeld: _isStoring,
      actions: [
        if (_hasWork)
          AppButton(
            label: texts.pollDiscard,
            onPressed: _isStoring ? null : _discard,
          ),
        AppButton(
          label: isNew ? texts.pollStart : texts.editSave,
          kind: AppButtonKind.primary,
          busy: _isStoring,
          onPressed: barrier != null || !view.isOpen
              ? null
              : () => unawaited(_send()),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (isNew)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
              child: Text(
                texts.goesTo(
                  context,
                  widget.to,
                  lanes,
                  lanes.selected?.threadId,
                ),
                style: quiet,
              ),
            ),
          if (barrier ?? (isNew && lanes.lost > _lost ? texts.threadLost : null)
              case final text?) ...[
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: text,
            ),
            const SizedBox(height: 16),
          ],
          AppTextField(
            key: _question.key,
            label: texts.pollQuestion,
            controller: _question.text,
            focusNode: _question.focus,
            autofocus: true,
            enabled: !_isStoring,
            isProse: true,
            capitalization: TextCapitalization.sentences,
            error: _problemOf(texts, _question),
            onChanged: (_) => _change(),
            onSubmitted: (_) => _answers.first.focus.requestFocus(),
          ),
          for (final (i, answer) in _answers.indexed)
            Padding(
              key: answer.key,
              padding: EdgeInsets.only(top: i == 0 ? 18 : 12),
              child: AppTextField(
                label: texts.pollAnswer(i + 1),
                controller: answer.text,
                focusNode: answer.focus,
                enabled: !_isStoring,
                isProse: true,
                capitalization: TextCapitalization.sentences,
                error: _problemOf(texts, answer),
                beside: _answers.length <= NewPoll.fewestOptions
                    ? null
                    : AppIconButton(
                        icon: AppIcon(AppIcons.close),
                        label: texts.pollRemoveAnswer(i + 1),
                        touch: isTouchPlatform,
                        onPressed: _isStoring
                            ? null
                            : () => _removeAnswer(answer),
                      ),
                onChanged: (_) => _change(),
                onSubmitted: (_) => _onSubmitted(answer),
              ),
            ),
          const SizedBox(height: 10),
          if (_answers.length < NewPoll.mostOptions)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: AppButton(
                icon: AppIcon(AppIcons.plus),
                label: texts.pollAddAnswer,
                onPressed: _isStoring ? null : _addAnswer,
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Text(texts.pollFull(NewPoll.mostOptions), style: quiet),
            ),
          _Heading(texts.pollHowMany),
          AppChoices<bool>(
            label: texts.pollHowMany,
            value: _most != 1,
            onChanged: _isStoring
                ? null
                : (isSeveral) => _change(() => _most = isSeveral ? _limit : 1),
            choices: [
              (value: false, title: texts.pollChooseOne, text: null),
              (value: true, title: several, text: texts.pollChooseSeveralHint),
            ],
          ),
          _Heading(texts.pollWhenShown),
          AppChoices<PollResults>(
            label: texts.pollWhenShown,
            value: _results,
            onChanged: _isStoring
                ? null
                : (results) => _change(() => _results = results),
            choices: [
              (
                value: PollResults.visible,
                title: texts.pollShownNow,
                text: texts.pollShownNowHint,
              ),
              (
                value: PollResults.hidden,
                title: texts.pollShownAtEnd,
                text: texts.pollShownAtEndHint,
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
            child: Text(
              isNew ? texts.pollNamesNote : texts.pollChangeNote,
              style: quiet,
            ),
          ),
          if (_failure case final failure?) ...[
            const SizedBox(height: 14),
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: texts.failure(failure),
            ),
          ],
        ],
      ),
    );
  }
}

/// Above choices, which carry it for screen readers.
class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(18, 20, 18, 4),
    child: ExcludeSemantics(
      child: Text(
        text,
        style: AppTheme.of(context)
            .text(AppTextSizes.small, weight: FontWeight.w600),
      ),
    ),
  );
}
