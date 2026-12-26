// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../media/attachment_texts.dart';
import '../place/place_texts.dart';
import 'chat_names.dart';
import 'failure_text.dart';

/// Whether a message is something that its sender said. How sure that is, and
/// whether there is a newer version, is told about those.
bool saysSomething(MessageContent content) => switch (content) {
  TextContent() ||
  AttachmentContent() ||
  PollContent() ||
  PollEndedContent() ||
  StickerContent() ||
  PlaceContent() ||
  LivePlaceContent() => true,
  RedactedContent() || UndecryptableContent() || UnsupportedContent() => false,
};

/// Chats, messages and times in words.
extension ChatTexts on AppLocalizations {
  /// The name alone on its line. Several are kept apart by marks, see
  /// [foreignName].
  String chatName(Chat? chat) {
    final name = chat?.shownName ?? '';
    if (name.isNotEmpty) return name;
    final people = chat?.shownPeople ?? const [];
    return switch (people) {
      [] => chatNameless,
      [final one] => one,
      _ => people.map(foreignName).join(', '),
    };
  }

  /// A chat that is gone, by the name it had.
  String endedName(ChatEnding ending) {
    return groupTitle(ending.name);
  }

  /// The name that somebody gave a group which the user is not in.
  String groupTitle(String? name) {
    final clean = cleanPersonName(name ?? '', null);
    return clean.isEmpty ? chatNameless : clean;
  }

  /// The members below the name of a group, or null if none is known.
  String? members(Chat chat) {
    final people = chat.shownPeople;
    return people.isEmpty ? null : people.map(foreignName).join(', ');
  }

  /// Somebody by name and ID. The name is only what they call themselves.
  String person(String? name, String userId) {
    final clean = cleanPersonName(name ?? '', userId);
    return clean.isEmpty || clean == userId
        ? foreignId(userId)
        : '${foreignName(clean)} (${foreignId(userId)})';
  }

  /// Who wrote a message. The ID stands there where the name does not say it.
  String sender(Message message) {
    final name = cleanPersonName(message.senderName, message.senderId);
    return name.isEmpty || message.isNameShared
        ? person(name, message.senderId)
        : foreignName(name);
  }

  /// Whether a message needs the name of its sender. In a chat with one person
  /// it does not, unless somebody else wrote it, who has left since.
  bool namesSender(Chat chat, Message message) =>
      !chat.isDirect ||
      chat.contactId != null && message.senderId != chat.contactId;

  /// A message on a line anywhere: in the list, a quote, a notice. Where
  /// somebody is belongs only into the conversation, see [contentInFull].
  String content(MessageContent content) => switch (content) {
    TextContent(:final text) => text,
    final AttachmentContent file => attachment(file),
    PollContent(:final question) => contentPoll(_oneLine(question)),
    PollEndedContent(isConfirmed: false) => contentPollEndClaimed,
    PollEndedContent(:final question?) => contentPollEndedOf(
      _oneLine(question),
    ),
    PollEndedContent() => contentPollEnded,
    StickerContent(:final name) =>
      name.isEmpty ? contentSticker : contentStickerNamed(_oneLine(name)),
    PlaceContent(:final isOwnPlace) => isOwnPlace ? contentPlace : placeOther,
    LivePlaceContent() => contentPlaceLive(Brand.shortName),
    RedactedContent() => contentDeleted,
    UndecryptableContent() => contentLocked,
    UnsupportedContent() => contentUnsupported(Brand.shortName),
  };

  /// The same in the conversation, with the coordinates of a place and how exact
  /// they are. What its sender calls it stands after them and can be false.
  String contentInFull(MessageContent content) => switch (content) {
    final PlaceContent place => _placeAt(
      place,
      [
        placeCoordinates(place.point),
        ?placeAccuracy(place.point),
        if (place.description case final name?) _oneLine(name),
      ].join(' · '),
    ),
    _ => this.content(content),
  };

  /// "Location" only for where somebody says they are, "Place" for any other.
  String _placeAt(PlaceContent place, String words) =>
      place.isOwnPlace ? contentPlaceAt(words) : placeOtherAt(words);

  /// The words of the sender that stand somewhere in [contentInFull]. Null if
  /// all of it is from this app.
  static String? wordsIn(MessageContent content) => switch (content) {
    TextContent(:final text) => text,
    AttachmentContent(:final caption) => caption,
    PollContent(:final question) => question,
    StickerContent(:final name) => name,
    PlaceContent(:final description) => description,
    _ => null,
  };

  /// What was found, with a word about what it is if that is no text. The
  /// second value is where [text] begins.
  (String, int) hit(MessageContent? content, String text) {
    // As it is, also with a space at its end: its places count.
    final own = '\u2068$text\u2069';
    final line = switch (content) {
      PollContent() => contentPoll(own),
      StickerContent() => contentStickerNamed(own),
      final PlaceContent place => _placeAt(place, own),
      _ => text,
    };
    return (line, line.lastIndexOf(text));
  }

  /// Somebody by name alone, inside a sentence. With the ID if the name is one
  /// of the [shared] ones, which are given as [comparableName] returns them.
  String personName(Person person, {Set<String> shared = const {}}) {
    final name = person.shownName;
    return name.isEmpty || shared.contains(comparableName(name))
        ? this.person(name, person.id)
        : foreignName(name);
  }

  String personNames(
    Iterable<Person> people, {
    Set<String> shared = const {},
  }) => people.map((p) => personName(p, shared: shared)).join(', ');

  /// The name of somebody whose ID stands beside or below it.
  String personHeading(Person person) =>
      person.shownName.isEmpty ? contactTitle : person.shownName;

  /// The text in the conversation. A deleted message says who deleted it, if
  /// that was not its sender, and why.
  String words(Message message, {required String? ownId}) =>
      _deletion(message, ownId: ownId) ?? contentInFull(message.content);

  String? _deletion(Message message, {required String? ownId}) {
    if (message.content case RedactedContent(
      :final byId,
      :final byName,
      :final reason,
    )) {
      final deleted = byId == null || byId == message.senderId
          ? contentDeleted
          : byId == ownId
          ? deletedByYou
          : deletedBy(personName(Person(byId, byName ?? '')));
      final why = _oneLine(reason ?? '');
      return why.isEmpty ? deleted : deletedReason(deleted, why);
    }
    return null;
  }

  /// What somebody else wrote, inside a sentence.
  static String _oneLine(String text) {
    final line = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return line.isEmpty ? '' : '\u2068$line\u2069';
  }

  String said(String reason) => _oneLine(reason);

  /// A quoted message.
  String quoted(MessageReference reference, {required String? ownId}) =>
      switch (reference.state) {
        ReferenceState.notLoaded => quoteLoading,
        ReferenceState.missing => quoteMissing,
        ReferenceState.found =>
          (_deletion(reference.message!, ownId: ownId) ??
                  content(reference.message!.content))
              .replaceAll(RegExp(r'\s+'), ' '),
      };

  /// A foreign symbol cannot turn the words around it either.
  String _symbol(String symbol) => foreignName(symbol);

  String reaction(
    Reaction reaction, {
    required String? ownId,
    Set<String> shared = const {},
  }) {
    final symbol = _symbol(reaction.symbol);
    final others = personNames(
      reaction.people.where((p) => p.id != ownId),
      shared: shared,
    );
    return !reaction.isMine
        ? reactionTheirs(others, symbol)
        : others.isEmpty
        ? reactionOnlyMine(symbol)
        : reactionMine(others, symbol);
  }

  /// Who chose the same symbol, for a glance.
  String reactors(
    Reaction reaction, {
    required String? ownId,
    Set<String> shared = const {},
  }) => [
    if (reaction.isMine) you,
    ...reaction.people
        .where((p) => p.id != ownId)
        .take(12)
        .map((p) => personName(p, shared: shared)),
    if (reaction.count > 13) '+${reaction.count - 13}',
  ].join(', ');

  String failedChange(PendingChange change) => switch (change.kind) {
    ChangeKind.edit => changeFailedEdit,
    ChangeKind.reaction => changeFailedReaction(_symbol(change.text ?? '')),
    ChangeKind.takeBackReaction => changeFailedTakeBack(
      _symbol(change.text ?? ''),
    ),
    ChangeKind.delete => changeFailedDelete,
    ChangeKind.pin => changeFailedPin,
    ChangeKind.unpin => changeFailedUnpin,
    ChangeKind.vote => changeFailedVote,
  };

  /// Who is writing, or null.
  String? typing(
    List<Person> people, {
    required bool isDirect,
    Set<String> shared = const {},
  }) => switch (people) {
    [] => null,
    [_] when isDirect => typingDirect,
    [final one] => typingOne(personName(one, shared: shared)),
    [final one, final two] => typingTwo(
      personName(one, shared: shared),
      personName(two, shared: shared),
    ),
    _ => typingMany,
  };

  String author(Message message) => message.isMine ? you : sender(message);

  /// The last message for the list, on one line.
  String preview(Chat chat) {
    final message = chat.lastMessage;
    if (message == null) return conversationEmpty;
    if (message.delivery == Delivery.failed) return sendFailed;
    final text = content(message.content).replaceAll(RegExp(r'\s+'), ' ');
    return message.delivery != null
        ? previewOwn(text)
        : namesSender(chat, message)
        ? previewFrom(sender(message), text)
        : text;
  }

  /// Whether a clock here goes to 24: the system can ask for it, and some
  /// languages always do.
  bool countsTo24(BuildContext context) =>
      MediaQuery.alwaysUse24HourFormatOf(context) ||
      !DateFormat.jm(localeName).pattern!.contains('a');

  String clock(BuildContext context, DateTime time) =>
      (countsTo24(context)
              ? DateFormat.Hm(localeName)
              : DateFormat.jm(localeName))
          .format(time.toLocal());

  /// The time today, otherwise the day: short enough for the list.
  String listTime(BuildContext context, DateTime time, DateTime now) =>
      switch (_daysAgo(time, now)) {
        <= 0 => clock(context, time),
        1 => yesterday,
        < 7 => DateFormat.EEEE(localeName).format(time.toLocal()),
        _ => listDate(time, now),
      };

  /// The time, with the day if that was not today.
  String moment(BuildContext context, DateTime time, DateTime now) =>
      _daysAgo(time, now) <= 0
      ? clock(context, time)
      : '${day(time, now)}, ${clock(context, time)}';

  /// The day within a year, before that only the month.
  @visibleForTesting
  String listDate(DateTime time, DateTime now) =>
      (_daysAgo(time, now) < 365
              ? DateFormat.MMMd(localeName)
              : DateFormat.yM(localeName))
          .format(time.toLocal());

  /// The whole date where [listTime] leaves something out. Read aloud.
  String? listTimeSpoken(DateTime time, DateTime now) => _daysAgo(time, now) < 7
      ? null
      : DateFormat.yMMMMd(localeName).format(time.toLocal());

  String day(DateTime time, DateTime now) {
    final local = time.toLocal();
    return switch (_daysAgo(time, now)) {
      0 => today,
      1 => yesterday,
      > 1 && < 7 => DateFormat.EEEE(localeName).format(local),
      _ when local.year == now.toLocal().year => DateFormat.MMMMd(
        localeName,
      ).format(local),
      _ => DateFormat.yMMMMd(localeName).format(local),
    };
  }

  /// Calendar days, also across a change of the clock.
  static int _daysAgo(DateTime time, DateTime now) {
    final (a, b) = (time.toLocal(), now.toLocal());
    return DateTime.utc(
      b.year,
      b.month,
      b.day,
    ).difference(DateTime.utc(a.year, a.month, a.day)).inDays;
  }
}

class ChatAvatar extends StatelessWidget {
  const ChatAvatar({
    super.key,
    required this.chat,
    this.id = '',
    this.size = 40,
  });

  final Chat? chat;

  /// If the chat is not in the list yet.
  final String id;
  final double size;

  @override
  Widget build(BuildContext context) => AppAvatar(
    // The colour somebody has everywhere else too.
    id: chat?.contactId ?? chat?.id ?? id,
    // Without the marks around each name, which are no initials.
    name: AppLocalizations.of(context)
        .chatName(chat)
        .replaceAll(RegExp('[\u2068\u2069]'), ''),
    size: size,
    icon: chat == null || chat!.isDirect ? null : AppIcons.group,
  );
}
