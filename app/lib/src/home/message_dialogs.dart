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
import '../messages/poll_view.dart';
import '../people/contact_dialog.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';

/// Everything that is known about one message: its versions, who reacted and
/// who has read it. It follows what happens while it is open.
class MessageDetailsDialog extends ConsumerWidget {
  const MessageDetailsDialog({
    super.key,
    required this.chatId,
    required this.messageKey,
  });

  final String chatId;
  final String messageKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final view = ref.watch(timelineProvider(chatId));
    final message = view.find(messageKey);
    final now = DateTime.now();
    Widget note(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(8, 2, 8, 4),
      child: Text(
        text,
        style: theme.text(AppTextSizes.small, color: theme.colors.textMuted),
      ),
    );
    Widget avatar(Person person) =>
        AppAvatar(id: person.id, name: person.shownName, size: 32);
    final shared = view.sharedNames;
    String? idOf(Person person) =>
        person.shownName.isEmpty ||
            shared.contains(comparableName(person.shownName))
        ? foreignId(person.id)
        : null;
    return AppDialog(
      title: texts.detailsTitle,
      closeLabel: texts.close,
      child: message == null
          ? Text(texts.quoteMissing, style: theme.text(AppTextSizes.body))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppPersonRow(
                  avatar: avatar(Person(message.senderId, message.senderName)),
                  title: message.isMine
                      ? texts.you
                      : texts.personHeading(
                          Person(message.senderId, message.senderName),
                        ),
                  text: foreignId(message.senderId),
                  isWhole: true,
                  note: texts.moment(context, message.time, now),
                  onPressed: message.isMine
                      ? null
                      : () => unawaited(
                          showAppDialog<void>(
                            context,
                            closeLabel: texts.close,
                            builder: (_) => ContactDialog(
                              person: Person(
                                message.senderId,
                                message.senderName,
                              ),
                            ),
                          ),
                        ),
                ),
                if (saysSomething(message.content) &&
                    message.content is! AttachmentContent)
                  note(switch (message.protection) {
                    Protection.none => texts.protectionNone,
                    Protection.unconfirmed => texts.protectionUnconfirmed,
                    Protection.restored => texts.protectionRestored,
                    Protection.confirmed => texts.protectionConfirmed,
                  }),
                if (message.content case final PollContent poll)
                  ..._aboutResult(texts, ref, message, poll, note),
                if (message.edit case final edit?) ...[
                  AppSectionLabel(texts.versionsTitle),
                  if (edit.hidesNewer) note(texts.versionHiddenText),
                  ..._versions(context, texts, view, message, now),
                ],
                if (message.reactions.isNotEmpty) ...[
                  AppSectionLabel(texts.reactionsTitle),
                  for (final reaction in message.reactions)
                    for (final person in reaction.people)
                      AppPersonRow(
                        avatar: avatar(person),
                        title: person.id == message.senderId && message.isMine
                            ? texts.you
                            : person.id ==
                                  ref.watch(accountProvider).identity?.userId
                            ? texts.you
                            : texts.personHeading(person),
                        text: idOf(person),
                        note: reaction.symbol,
                      ),
                  note(texts.emojiNote),
                ],
                if (message.readBy.isNotEmpty) ...[
                  AppSectionLabel(texts.readTitle),
                  for (final receipt in message.readBy)
                    AppPersonRow(
                      avatar: avatar(receipt.person),
                      title: texts.personHeading(receipt.person),
                      text: idOf(receipt.person),
                      note: texts.moment(context, receipt.time, now),
                    ),
                ],
              ],
            ),
    );
  }

  /// In the order of the card.
  List<Widget> _aboutResult(
    AppLocalizations texts,
    WidgetRef ref,
    Message message,
    PollContent poll,
    Widget Function(String text) note,
  ) {
    final (:own, :doubts, :rules) = remarksOn(
      texts,
      poll,
      isShown: ref.watch(shownResultsProvider).contains(message.key),
    );
    final all = [?own, for (final doubt in doubts) doubt.text, ...rules];
    return [
      if (all.isNotEmpty) AppSectionLabel(texts.pollAboutResult),
      for (final text in all) note(text),
    ];
  }

  List<Widget> _versions(
    BuildContext context,
    AppLocalizations texts,
    TimelineView view,
    Message message,
    DateTime now,
  ) {
    final versions = ProviderScope.containerOf(
      context,
      listen: false,
    ).read(timelineProvider(chatId).notifier).versionsOf(message.id);
    if (versions.length < 2) {
      return [AppPersonRow(title: texts.versionNow, text: texts.versionsNone)];
    }
    // The one on the screen, which is not always the newest.
    final shown = versions.lastIndexWhere((v) => v.content == message.content);
    return [
      for (final (i, version) in versions.indexed.toList().reversed)
        AppPersonRow(
          title: i == shown
              ? texts.versionNow
              : i == 0
              ? texts.versionFirst
              : texts.versionNumber(i + 1),
          text: switch (version.content) {
            // Mostly an answer was corrected and not the question.
            PollContent(:final options) => [
              texts.contentInFull(version.content),
              for (final option in options) texts.said(option.text),
            ].join('\n'),
            final content => texts.contentInFull(content),
          },
          note: texts.moment(context, version.time, now),
        ),
    ];
  }
}

/// The pinned messages of a conversation.
class PinsDialog extends ConsumerStatefulWidget {
  const PinsDialog({super.key, required this.chatId, required this.onShow});

  final String chatId;
  final ValueChanged<String> onShow;

  @override
  ConsumerState<PinsDialog> createState() => _PinsDialogState();
}

class _PinsDialogState extends ConsumerState<PinsDialog> {
  AccountFailure? _failure;

  TimelineController get _timeline =>
      ref.read(timelineProvider(widget.chatId).notifier);

  @override
  void initState() {
    super.initState();
    unawaited(Future(_load));
  }

  Future<void> _load() async {
    if (!mounted) return;
    final failure = await _timeline.loadPins();
    if (mounted) setState(() => _failure = failure);
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final view = ref.watch(timelineProvider(widget.chatId));
    final ownId = ref.watch(accountProvider).identity?.userId;
    final now = DateTime.now();
    final pins = view.state.pins.reversed;
    return AppDialog(
      title: texts.actionOpenPins,
      closeLabel: texts.close,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_failure case final failure?)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: AppNotice(
                icon: AppIcon(AppIcons.warning),
                tone: AppNoticeTone.warning,
                text: texts.failure(failure),
                actions: [
                  AppButton(
                    label: texts.tryAgain,
                    onPressed: () => unawaited(_load()),
                  ),
                ],
              ),
            ),
          for (final Pin(:message, :pending) in pins)
            AppPersonRow(
              avatar: message.message == null
                  ? null
                  : AppAvatar(
                      id: message.message!.senderId,
                      name: message.message!.senderName,
                      size: 32,
                    ),
              title: message.message == null
                  ? texts.quoted(message, ownId: ownId)
                  : texts.author(message.message!),
              text: message.message == null
                  ? null
                  : texts.quoted(message, ownId: ownId),
              note: message.message == null
                  ? null
                  : texts.moment(context, message.message!.time, now),
              onPressed: message.state == ReferenceState.missing
                  ? null
                  : () {
                      Navigator.pop(context);
                      widget.onShow(message.id);
                    },
              actions: [
                if (pending?.delivery == Delivery.failed) ...[
                  AppMessageNote(
                    text: texts.failedChange(pending!),
                    icon: AppIcons.warning,
                    warns: true,
                  ),
                  AppTextLink(
                    label: texts.retry,
                    onPressed: () => unawaited(_timeline.retry(pending.id)),
                  ),
                  AppTextLink(
                    label: texts.changeDrop,
                    onPressed: () => unawaited(_timeline.cancel(pending.id)),
                  ),
                ] else ...[
                  if (pending != null)
                    AppMessageNote(text: texts.pinWaits, icon: AppIcons.clock),
                  if (view.state.rights.canPin)
                    AppTextLink(
                      label: texts.menuUnpin,
                      onPressed: () => unawaited(_timeline.unpin(message.id)),
                    ),
                ],
              ],
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
            child: Text(
              pins.isEmpty ? texts.pinsNone : texts.pinsNote,
              style: theme.text(
                AppTextSizes.small,
                color: theme.colors.textMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Asks for a reason before a message of somebody else is deleted or reported.
/// Says who will read that reason.
///
/// It asks the chat it was opened for, whatever happens behind it.
class ReasonDialog extends ConsumerStatefulWidget {
  const ReasonDialog.delete({
    super.key,
    required this.chatId,
    required this.messageId,
    required this.name,
  }) : isReport = false,
       onDone = null;

  const ReasonDialog.report({
    super.key,
    required this.chatId,
    required this.messageId,
    this.onDone,
  }) : name = '',
       isReport = true;

  final String chatId;
  final String messageId;
  final bool isReport;

  /// Who wrote the message.
  final String name;
  final VoidCallback? onDone;

  @override
  ConsumerState<ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends ConsumerState<ReasonDialog> {
  final _reason = TextEditingController();
  bool _isBusy = false;
  AccountFailure? _failure;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    setState(() {
      _isBusy = true;
      _failure = null;
    });
    final words = _reason.text.trim();
    final reason = words.isEmpty ? null : words;
    final timeline = ref.read(timelineProvider(widget.chatId).notifier);
    final failure = await (widget.isReport
        ? timeline.report(widget.messageId, reason: reason)
        : timeline.deleteNow(widget.messageId, reason: reason));
    if (!mounted) return;
    if (failure == null) {
      Navigator.pop(context);
      return widget.onDone?.call();
    }
    setState(() {
      _isBusy = false;
      _failure = failure;
    });
  }

  @override
  Widget build(BuildContext context) {
    // Keeps the messages open as long as this is.
    ref.listen(timelineProvider(widget.chatId), (_, _) {});
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    return AppDialog(
      title: widget.isReport ? texts.reportTitle : texts.deleteOtherTitle,
      closeLabel: texts.close,
      actions: [
        AppButton(label: texts.cancel, onPressed: () => Navigator.pop(context)),
        AppButton(
          label: widget.isReport ? texts.reportSend : texts.deleteConfirm,
          kind: widget.isReport ? AppButtonKind.primary : AppButtonKind.danger,
          busy: _isBusy,
          onPressed: _isBusy ? null : () => unawaited(_confirm()),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
            child: Text(
              widget.isReport
                  ? texts.reportText
                  : texts.deleteOtherText(widget.name),
              style: theme.text(AppTextSizes.body),
            ),
          ),
          AppTextField(
            controller: _reason,
            label: widget.isReport ? texts.reportReason : texts.deleteReason,
            hint: widget.isReport ? null : texts.deleteReasonHint,
            enabled: !_isBusy,
            maxLines: 3,
            capitalization: TextCapitalization.sentences,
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
