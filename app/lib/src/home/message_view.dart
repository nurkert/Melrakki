// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/emoji.dart';
import '../chats/timeline_rows.dart';
import '../shared/chat_texts.dart';
import '../shared/links.dart';

/// What can be done with the messages of a conversation.
abstract interface class MessageActions {
  void openMenu(Message message, Rect place);

  /// Only the symbols, beside the message.
  void openReactions(Message message, Rect place);
  void openDetails(Message message);
  void openLink(Uri address);
  void reply(Message message);
  void showAnswered(Message message);

  /// Adds the symbol, or takes the own one back.
  void toggleReaction(Message message, String symbol, {Rect? from});

  /// For a message or one of its changes.
  void retry(String id);
  void takeBack(String id);
}

/// One message with everything that belongs to it.
class MessageView extends StatelessWidget {
  const MessageView({
    super.key,
    required this.row,
    required this.isGone,
    required this.startsNew,
    required this.endsBlock,
    required this.now,
    required this.chat,
    required this.ownId,
    required this.sharedNames,
    required this.isMember,
    required this.canReply,
    required this.canReact,
    required this.arriving,
    this.found,
    this.isCurrentHit = false,
    required this.actions,
  });

  final MessageRow row;

  /// Deleted for the eye, while that can still be undone.
  final bool isGone;

  /// The line above the first unread message, and the end before it.
  final bool startsNew;
  final bool endsBlock;
  final DateTime now;
  final Chat? chat;
  final String? ownId;

  /// Names that do not say who somebody is, see [TimelineView.sharedNames].
  final Set<String> sharedNames;

  /// Who is out of the chat can only read.
  final bool isMember;
  final bool canReply;
  final bool canReact;

  /// The reaction that is flying here.
  final String? arriving;

  /// What somebody searches for in this chat now.
  final SearchQuery? found;

  /// The hit that the search is at.
  final bool isCurrentHit;
  final MessageActions actions;

  /// More would hide the conversation behind them.
  static const _mostReactions = 8;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final message = row.message;
    final chat = this.chat;
    final isMine = message.isMine;
    final isFirst = row.isFirst || startsNew;
    final isLast = row.isLast || endsBlock;
    final isText = message.content is TextContent && !isGone;
    final isDeleted = isGone || message.content is RedactedContent;
    final failed = message.delivery == Delivery.failed;
    // What waits is about this device. In a chat that has ended nothing does.
    final changes = {
      if (isMember)
        for (final change in message.pending)
          if (change.delivery == Delivery.sending) change.kind,
    };
    final isSending = isMember && message.delivery == Delivery.sending;
    final isGoing = isGone || changes.contains(ChangeKind.delete);
    final time = texts.clock(context, message.time);
    // In a chat without encryption the header says it once for all, and a text
    // that is deleted or locked already says what is wrong with it.
    final doubt = !isText
        ? null
        : switch (message.protection) {
            Protection.none when chat?.isEncrypted ?? true =>
              texts.messageUnencrypted,
            Protection.unconfirmed when !isMine => texts.messageUnconfirmed,
            _ => null,
          };
    final hidden = isText && (message.edit?.hidesNewer ?? false)
        ? texts.editHidden
        : null;
    // The server could have put it there, so nobody vouches for the sender.
    final origin = isText && message.protection == Protection.restored
        ? texts.messageRestored
        : null;
    final state = failed
        ? texts.sendFailed
        : isGoing
        ? texts.deleteWaits
        : isSending
        ? texts.sending
        : null;
    final text = isGone
        ? texts.contentDeleted
        : texts.words(message, ownId: ownId);
    final answered = isDeleted ? null : message.replyTo;
    final quoted = answered == null
        ? null
        : texts.quoted(answered, ownId: ownId);
    final quotedMessage = answered?.message;
    final edit = isText ? message.edit : null;
    final mark = edit == null
        ? null
        : changes.contains(ChangeKind.edit)
        ? texts.editWaits
        : texts.edited;
    final reactions = isDeleted ? const <Reaction>[] : message.reactions;
    // Below a message of somebody else in a chat with one person, or with
    // their own, it would say nothing new.
    final readers = [
      for (final receipt in message.readBy)
        if (receipt.person.id != message.senderId &&
            (isMine || !(chat?.isDirect ?? false)))
          receipt,
    ];
    final read = texts.readBy(
      texts.personNames(readers.map((r) => r.person), shared: sharedNames),
    );
    final note = AppMessageNote(
      text: [state ?? time, ?doubt, ?hidden, ?origin].join(' · '),
      icon: failed || doubt != null || hidden != null
          ? AppIcons.warning
          : state != null
          ? AppIcons.clock
          : null,
      warns: failed || doubt != null || hidden != null,
      atEnd: isMine,
      actions: [if (failed) ..._again(texts, message.id, texts.takeBack)],
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        (isFirst ? theme.space(12) : 3) - AppBubble.reach,
        20,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (row.startsDay) AppDayLabel(texts.day(message.time, now)),
          if (startsNew) AppNewLabel(texts.newMessages),
          AppBubble(
            text: text,
            isMine: isMine,
            isQuiet: !isText,
            isLast: isLast,
            isPending: isSending || isGoing,
            isFocused: AppTimelineView.isFocused(context),
            isCurrentHit: isCurrentHit,
            quote: quoted == null
                ? null
                : AppQuote(
                    sender: quotedMessage == null
                        ? null
                        : texts.author(quotedMessage),
                    text: quoted,
                    isQuiet: quotedMessage?.content is! TextContent,
                    onAccent: isMine && isText,
                    onPressed: () => actions.showAnswered(message),
                  ),
            mark: mark,
            onMark: edit == null ? null : () => actions.openDetails(message),
            found: [
              if (!isGone && searchTextOf(message.content) != null)
                for (final mark in found?.marksIn(text) ?? const <TextMark>[])
                  TextRange(start: mark.start, end: mark.end),
            ],
            links: [
              if (isText)
                for (final link in linksIn(text))
                  AppBubbleLink(
                    link.start,
                    link.end,
                    () => actions.openLink(link.address),
                  ),
            ],
            tools: [
              if (canReact)
                Builder(
                  builder: (context) => AppIconButton(
                    icon: AppIcon(AppIcons.smile),
                    label: texts.actionReact,
                    onPressed: () {
                      final box = context.findRenderObject()! as RenderBox;
                      actions.openReactions(
                        message,
                        box.localToGlobal(Offset.zero) & box.size,
                      );
                    },
                  ),
                ),
              if (canReply)
                AppIconButton(
                  icon: AppIcon(AppIcons.reply),
                  label: texts.actionReply,
                  onPressed: () => actions.reply(message),
                ),
            ],
            onMenu: isGone ? null : (place) => actions.openMenu(message, place),
            menuHint: texts.messageMenu,
            onReply: canReply ? () => actions.reply(message) : null,
            onDoublePress: canReact
                ? () => actions.toggleReaction(message, heart)
                : null,
            spokenActions: {
              if (canReply) texts.actionReply: () => actions.reply(message),
              if (quoted != null)
                texts.actionShowAnswered: () => actions.showAnswered(message),
              if (edit != null)
                texts.versionsTitle: () => actions.openDetails(message),
            },
            sender:
                chat != null &&
                    texts.namesSender(chat, message) &&
                    !isMine &&
                    isFirst
                ? texts.sender(message)
                : null,
            semanticLabel: [
              texts.messageSpoken(texts.author(message), time, text),
              if (quoted != null)
                quotedMessage == null
                    ? quoted
                    : texts.quoteSpoken(texts.author(quotedMessage), quoted),
              ?mark,
              ?state,
              ?doubt,
              ?hidden,
              ?origin,
            ].join('. '),
            reactions: reactions.isEmpty
                ? null
                : _reactions(texts, message, reactions),
          ),
          for (final change in message.pending)
            if (change.delivery == Delivery.failed && !isGone)
              AppMessageNote(
                text: texts.failedChange(change),
                icon: AppIcons.warning,
                warns: true,
                atEnd: isMine,
                actions: isMember
                    ? _again(texts, change.id, texts.changeDrop)
                    : const [],
              ),
          if (readers.isEmpty || isGone)
            Align(
              alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
              child: isLast ? note : null,
            )
          else
            AppOverlap(
              above: AppReaders.overlap(onReactions: reactions.isNotEmpty),
              child: Row(
                mainAxisAlignment: isMine
                    ? MainAxisAlignment.end
                    : MainAxisAlignment.start,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (isLast) Flexible(child: note),
                  Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: AppReaders(
                      people: [
                        for (final r in readers)
                          (id: r.person.id, name: r.person.shownName),
                      ],
                      label: read,
                      names: read,
                      onPressed: () => actions.openDetails(message),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _again(AppLocalizations texts, String id, String drop) => [
    AppTextLink(label: texts.retry, onPressed: () => actions.retry(id)),
    AppTextLink(label: drop, onPressed: () => actions.takeBack(id)),
  ];

  Widget _reactions(
    AppLocalizations texts,
    Message message,
    List<Reaction> reactions,
  ) {
    final waiting = {
      if (isMember)
        for (final change in message.pending)
          if (change.kind == ChangeKind.reaction &&
              change.delivery == Delivery.sending)
            change.text,
    };
    final more = reactions.length - _mostReactions;
    return AppReactions(
      arriving: arriving,
      onDetails: () => actions.openDetails(message),
      more: more > 0 ? more : 0,
      moreLabel: texts.reactionsMore(more),
      reactions: [
        for (final reaction in reactions.take(_mostReactions))
          AppReaction(
            symbol: reaction.symbol,
            count: reaction.count,
            isMine: reaction.isMine,
            isPending: waiting.contains(reaction.symbol),
            label: switch (texts.reaction(
              reaction,
              ownId: ownId,
              shared: sharedNames,
            )) {
              final label when waiting.contains(reaction.symbol) =>
                texts.reactionWaits(label),
              final label => label,
            },
            people: texts.reactors(reaction, ownId: ownId, shared: sharedNames),
            onPressed: canReact
                ? () => actions.toggleReaction(message, reaction.symbol)
                : null,
          ),
      ],
    );
  }
}
