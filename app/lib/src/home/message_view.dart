// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/emoji.dart';
import '../chats/timeline_rows.dart';
import '../lanes/lane_tabs.dart' show MessageLane;
import '../media/attachment_status.dart';
import '../media/attachment_texts.dart';
import '../media/heard_voices.dart';
import '../media/message_media.dart';
import '../media/sound_views.dart';
import '../messages/link_previews.dart';
import '../messages/link_view.dart';
import '../messages/place_view.dart';
import '../messages/poll_view.dart';
import '../messages/sticker_view.dart';
import '../shared/chat_texts.dart';

/// What can be done with the messages of a conversation.
abstract interface class MessageActions {
  /// Of an album all of it is meant, unless the menu is for [one] picture.
  void openMenu(Message message, Rect place, {bool one = false});

  /// Its picture in large, or what can be done with its file.
  void openAttachment(Message message);

  /// Hands its file out at once, as this system keeps files.
  void keepAttachment(Message message);

  /// What a warning about its file means.
  void explainAttachment(Message message);

  /// For own pictures that the server refused because of their size.
  void sendSmaller(List<Message> messages);

  /// Only the symbols, beside the message.
  void openReactions(Message message, Rect place);
  void openDetails(Message message);
  void openLink(Uri address);

  /// The way to a map, which first says where it leads.
  void openPlace(PlaceContent place);

  /// Chooses an answer of a poll, or takes it back.
  void chooseAnswer(Message message, String optionId);
  void showVotes(Message message);

  /// To the poll that a message ends.
  void showPoll(String pollId);
  void reply(Message message);

  /// Writes to the thread that begins with this message.
  void replyInThread(Message message);
  void showAnswered(Message message);

  /// Adds the symbol, or takes the own one back.
  void toggleReaction(Message message, String symbol, {Rect? from});

  /// For a message or one of its changes.
  void retry(String id);
  void takeBack(String id);
}

/// Whether another size can help a picture that was too large. An animation
/// keeps its size.
bool canBeSmaller(Message message) => switch (message.content) {
  AttachmentContent(kind: AttachmentKind.picture, :final type) =>
    type != 'image/gif',
  _ => false,
};

/// One message or album with everything that belongs to it.
class MessageView extends ConsumerWidget {
  const MessageView({
    super.key,
    required this.chatId,
    required this.row,
    required this.gone,
    this.chosen,
    required this.startsNew,
    required this.endsBlock,
    required this.now,
    required this.chat,
    required this.ownId,
    required this.sharedNames,
    required this.isMember,
    required this.canReply,
    this.canStartThread = false,
    this.lane,
    required this.canReact,
    this.poll,
    required this.arriving,
    this.found,
    this.isCurrentHit = false,
    required this.actions,
  });

  final String chatId;
  final MessageRow row;

  /// IDs of what is deleted for the eye, while that can still be undone.
  final Set<String> gone;

  /// In an album, the key of the message that the keyboard is at.
  final String? chosen;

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

  /// Whether a thread can branch off here, or goes on from here.
  final bool canStartThread;

  /// The thread it stands in. Null in the main lane.
  final MessageLane? lane;
  final bool canReact;

  /// Only of a poll.
  final PollWays? poll;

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
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final message = row.message;
    final chat = this.chat;
    final isMine = message.isMine;
    final isFirst = row.isFirst || startsNew;
    final isLast = row.isLast || endsBlock;
    final messages = row.messages;
    final isAlbum = row.album.isNotEmpty;
    final isGone = messages.every((m) => gone.contains(m.id));
    final file = switch (message.content) {
      final AttachmentContent content when !isGone => content,
      _ => null,
    };
    final place = switch (message.content) {
      final PlaceContent content when !isGone => content,
      _ => null,
    };
    final sticker = switch (message.content) {
      final StickerContent content when !isGone => content,
      _ => null,
    };
    final poll = switch (message.content) {
      final PollContent content when !isGone => content,
      _ => null,
    };
    // Only what is known to be this poll leads there.
    final endedPoll = switch (message.content) {
      PollEndedContent(:final pollId, isConfirmed: true) when !isGone => pollId,
      _ => null,
    };
    final isResultShown = ref.watch(
      shownResultsProvider.select((shown) => shown.contains(message.key)),
    );
    final isText = file != null || message.content is TextContent && !isGone;
    final isSaid = !isGone && saysSomething(message.content);
    final isPlain = isText || isSaid && message.content.isNews;
    final isDeleted = isGone || message.content is RedactedContent;
    // Of a chat that is not known yet, nobody can say that it is not encrypted.
    final preview = switch (message.content) {
      TextContent(:final preview?)
          when !isGone &&
              ref
                  .watch(linkPreviewsProvider)
                  .isShown(isEncrypted: chat?.isEncrypted ?? true) =>
        preview,
      _ => null,
    };
    final refused = [
      for (final m in messages)
        if (m.delivery == Delivery.failed) m,
    ];
    final failed = refused.isNotEmpty;
    // What waits is about this device. In a chat that has ended nothing does.
    final changes = {
      if (isMember)
        for (final m in messages)
          for (final change in m.pending)
            if (change.delivery == Delivery.sending) change.kind,
    };
    final isSending =
        isMember && messages.any((m) => m.delivery == Delivery.sending);
    final isGoing = isGone || changes.contains(ChangeKind.delete);
    final time = texts.clock(context, message.time);
    // In a chat without encryption the header says it once for all, and a text
    // that is deleted or locked already says what is wrong with it.
    final doubt = !isSaid
        ? null
        : switch (message.protection) {
            Protection.none when chat?.isEncrypted ?? true =>
              texts.messageUnencrypted,
            Protection.unconfirmed when !isMine => texts.messageUnconfirmed,
            _ => null,
          };
    final hidden = isSaid && (message.edit?.hidesNewer ?? false)
        ? texts.editHidden
        : null;
    // The server could have put it there, so nobody vouches for the sender.
    final origin = isSaid && message.protection == Protection.restored
        ? texts.messageRestored
        : null;
    // The sticker itself has no room for these words.
    final open = sticker?.picture.cameUnencrypted ?? false
        ? texts.attachmentUnencrypted
        : null;
    final problems = {
      if (file != null || sticker != null)
        for (final m in refused)
          m: ref
              .watch(
                attachmentStatusProvider((
                  chatId: chatId,
                  messageKey: m.key,
                  part: AttachmentPart.full,
                )),
              )
              ?.problem,
    };
    // The same again would end the same.
    final tooLarge = [
      for (final MapEntry(key: m, value: problem) in problems.entries)
        if (problem == AttachmentProblem.tooLarge) m,
    ];
    final state = failed
        ? problems[refused.first] == null
              ? texts.sendFailed
              : texts.sendProblem(problems[refused.first])
        : isGoing
        ? texts.deleteWaits
        : isSending
        ? _sending(ref, texts)
        : null;
    final text = isGone
        ? texts.contentDeleted
        : file?.caption ?? texts.words(message, ownId: ownId);
    // What was found, where the words of the sender begin at [start].
    List<TextRange> marksFrom(int start) => [
      if (isSaid)
        for (final mark
            in found?.marksIn(ChatTexts.wordsIn(message.content) ?? '') ??
                const <TextMark>[])
          TextRange(start: start + mark.start, end: start + mark.end),
    ];
    // What a screen reader says instead of the pictures.
    final spoken = file == null
        ? text
        : [
            if (isAlbum)
              texts.album(messages)
            else if (file.kind == AttachmentKind.file)
              texts.fileName(file),
            if (file.kind == AttachmentKind.voice)
              [
                texts.attachmentVoice,
                if (file.duration case final time?) texts.spokenLength(time),
                if (ref.watch(
                  heardVoicesProvider.select((h) => h.isUnheard(message)),
                ))
                  texts.playUnheard,
              ].join(', ')
            else if (!isAlbum)
              texts.fileFacts(file),
            if (text.isNotEmpty) text,
            if (messages.any(_cameUnencrypted)) texts.attachmentUnencrypted,
          ].join('. ');
    final answered = isDeleted ? null : message.replyTo;
    final quoted = answered == null
        ? null
        : texts.quoted(answered, ownId: ownId);
    final quotedMessage = answered?.message;
    final edit = isSaid ? message.edit : null;
    final mark = edit == null
        ? null
        : changes.contains(ChangeKind.edit)
        ? texts.editWaits
        : texts.edited;
    final reactions = isDeleted ? const <Reaction>[] : _merged(messages);
    // Below a message of somebody else in a chat with one person, or with
    // their own, it would say nothing new.
    final readers = [
      for (final receipt in messages.expand((m) => m.readBy))
        if (receipt.person.id != message.senderId &&
            (isMine || !(chat?.isDirect ?? false)))
          receipt,
    ];
    final read = texts.readBy(
      texts.personNames(readers.map((r) => r.person), shared: sharedNames),
    );
    final note = AppMessageNote(
      text: [state ?? time, ?doubt, ?hidden, ?origin, ?open].join(' · '),
      icon: failed || doubt != null || hidden != null || open != null
          ? AppIcons.warning
          : state != null
          ? AppIcons.clock
          : null,
      warns: failed || doubt != null || hidden != null || open != null,
      atEnd: isMine,
      actions: [
        if (failed)
          ..._again(
            texts,
            [for (final m in refused) m.id],
            texts.takeBack,
            again: [
              for (final m in refused)
                if (!tooLarge.contains(m)) m.id,
            ],
            smaller: tooLarge.where(canBeSmaller).toList(),
          ),
      ],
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
            // A place or a poll stands above it, and a sticker is a picture.
            text: place == null && poll == null && sticker == null ? text : '',
            isMine: isMine,
            isQuiet: !isPlain,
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
                    isQuiet: switch (quotedMessage?.content) {
                      TextContent() ||
                      PollContent() ||
                      StickerContent() ||
                      PlaceContent() => false,
                      _ => true,
                    },
                    onAccent: isMine && isPlain && sticker == null,
                    onPressed: () => actions.showAnswered(message),
                  ),
            media: isDeleted
                ? null
                : place != null
                ? placeMedia(
                    message,
                    place,
                    now: now,
                    found: marksFrom(0),
                    onOpen: () => actions.openPlace(place),
                  )
                : sticker != null
                ? stickerMedia(message, sticker, chatId: chatId)
                : poll != null
                ? pollMedia(
                    message,
                    poll,
                    chatId: chatId,
                    ways:
                        this.poll ??
                        (canVote: false, lacksRight: false, answer: null),
                    onChoose: (id) => actions.chooseAnswer(message, id),
                    onVotes: () => actions.showVotes(message),
                    onDetails: () => actions.openDetails(message),
                    found: found,
                  )
                : mediaOf(
                    row,
                    chatId: chatId,
                    gone: gone,
                    chosen: chosen,
                    hasText: text.isNotEmpty,
                    presses: (
                      onOpen: actions.openAttachment,
                      onRetry: (m) => actions.retry(m.id),
                      onTakeBack: (m) => actions.takeBack(m.id),
                      onKeep: actions.keepAttachment,
                      onExplain: actions.explainAttachment,
                    ),
                    onMenu: (m) {
                      final place = AppBubble.placeBelow(context);
                      if (place != null) {
                        actions.openMenu(m, place, one: true);
                      }
                    },
                  ),
            card: preview == null
                ? null
                : LinkView(
                    chatId: chatId,
                    preview: preview,
                    onAccent: isMine,
                    onOpen: () => actions.openLink(preview.link),
                  ),
            mark: mark,
            onMark: edit == null ? null : () => actions.openDetails(message),
            found: [
              if (place == null && poll == null && sticker == null)
                if (ChatTexts.wordsIn(message.content) case final words?
                    when text.contains(words))
                  ...marksFrom(text.lastIndexOf(words)),
            ],
            links: [
              if (isText)
                for (final link in linksIn(text))
                  AppBubbleLink(
                    link.start,
                    link.end,
                    () => actions.openLink(link.address),
                  ),
              if (endedPoll != null)
                AppBubbleLink(
                  0,
                  text.length,
                  () => actions.showPoll(endedPoll),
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
              if (canStartThread)
                AppIconButton(
                  icon: AppIcon(AppIcons.thread),
                  label: texts.actionReplyInThread,
                  onPressed: () => actions.replyInThread(message),
                ),
            ],
            onMenu: isGone ? null : (place) => actions.openMenu(message, place),
            menuHint: texts.messageMenu,
            onReply: canReply ? () => actions.reply(message) : null,
            // In a poll two quick presses are two choices.
            onDoublePress: canReact && file == null && poll == null
                ? () => actions.toggleReaction(message, heart)
                : null,
            spokenActions: {
              if (canReply) texts.actionReply: () => actions.reply(message),
              if (canStartThread)
                texts.actionReplyInThread: () => actions.replyInThread(message),
              if (lane case final lane?) texts.laneToFirst: lane.onPressed,
              if (file != null && !isAlbum)
                (file.kind == AttachmentKind.video
                    ? texts.playPlay
                    : texts.attachmentOpen): () =>
                    actions.openAttachment(message),
              if (poll != null && canShowResult(poll, isShown: isResultShown))
                texts.pollShowResult: () =>
                    ref.read(shownResultsProvider.notifier).show(message.key),
              if (endedPoll != null)
                texts.pollShow: () => actions.showPoll(endedPoll),
              if (quoted != null)
                texts.actionShowAnswered: () => actions.showAnswered(message),
              if (preview != null)
                texts.openLinkOf(preview): () => actions.openLink(preview.link),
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
            lane: switch (lane) {
              final lane? when isFirst => AppBubbleLane(
                text: lane.text,
                color: lane.color,
                onPressed: lane.onPressed,
              ),
              _ => null,
            },
            semanticLabel: [
              // With every message, not only above the first: a screen reader
              // can begin at any of them.
              ?lane?.text,
              texts.messageSpoken(texts.author(message), time, spoken),
              if (quoted != null)
                quotedMessage == null
                    ? quoted
                    : texts.quoteSpoken(texts.author(quotedMessage), quoted),
              if (preview != null) texts.linkPreview(preview),
              ?mark,
              ?state,
              ?doubt,
              ?hidden,
              ?origin,
              ?open,
            ].join('. '),
            reactions: reactions.isEmpty
                ? null
                : _reactions(texts, messages, reactions),
          ),
          for (final change in messages.expand((m) => m.pending))
            if (change.delivery == Delivery.failed && !isGone)
              AppMessageNote(
                text: texts.failedChange(change),
                icon: AppIcons.warning,
                warns: true,
                atEnd: isMine,
                actions: isMember
                    ? _again(texts, [change.id], texts.changeDrop)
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

  List<Widget> _again(
    AppLocalizations texts,
    List<String> ids,
    String drop, {
    List<String>? again,
    List<Message> smaller = const [],
  }) => [
    if (again ?? ids case final again when again.isNotEmpty)
      AppTextLink(
        label: texts.retry,
        onPressed: () => again.forEach(actions.retry),
      ),
    if (smaller.isNotEmpty)
      AppTextLink(
        label: texts.sendSmaller,
        onPressed: () => actions.sendSmaller(smaller),
      ),
    AppTextLink(label: drop, onPressed: () => ids.forEach(actions.takeBack)),
  ];

  /// How far the first one is that is on its way. Files take a while.
  String _sending(WidgetRef ref, AppLocalizations texts) {
    for (final m in row.messages) {
      if (m.delivery != Delivery.sending ||
          m.content is! AttachmentContent && m.content is! StickerContent) {
        continue;
      }
      final status = ref.watch(
        attachmentStatusProvider((
          chatId: chatId,
          messageKey: m.key,
          part: AttachmentPart.full,
        )),
      );
      if (shareOf(status?.progress) case final share?) {
        return texts.attachmentSendingShare((share * 100).floor());
      }
    }
    return texts.sending;
  }

  static bool _cameUnencrypted(Message m) => switch (m.content) {
    AttachmentContent(:final cameUnencrypted) => cameUnencrypted,
    _ => false,
  };

  /// What was said to any picture of an album.
  static List<Reaction> _merged(List<Message> messages) {
    if (messages.length == 1) return messages.first.reactions;
    final merged = <String, Reaction>{};
    for (final reaction in messages.expand((m) => m.reactions)) {
      final before = merged[reaction.symbol];
      merged[reaction.symbol] = before == null
          ? reaction
          : Reaction(
              reaction.symbol,
              {
                for (final p in [...before.people, ...reaction.people]) p.id: p,
              }.values.toList(),
              isMine: before.isMine || reaction.isMine,
            );
    }
    return merged.values.toList();
  }

  Widget _reactions(
    AppLocalizations texts,
    List<Message> messages,
    List<Reaction> reactions,
  ) {
    // An own one is taken back where it is, a new one goes to the first.
    Message about(String symbol) => messages.firstWhere(
      (m) => m.reactions.any((r) => r.symbol == symbol && r.isMine),
      orElse: () => messages.first,
    );
    final waiting = {
      if (isMember)
        for (final change in messages.expand((m) => m.pending))
          if (change.kind == ChangeKind.reaction &&
              change.delivery == Delivery.sending)
            change.text,
    };
    final more = reactions.length - _mostReactions;
    return AppReactions(
      arriving: arriving,
      onDetails: () => actions.openDetails(messages.first),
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
                ? () => actions.toggleReaction(
                    about(reaction.symbol),
                    reaction.symbol,
                  )
                : null,
          ),
      ],
    );
  }
}
