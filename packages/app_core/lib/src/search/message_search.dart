// SPDX-License-Identifier: AGPL-3.0-or-later
import '../chat/message.dart';
import 'search_query.dart';

/// What a name has that can say where a place is: a digit of any script, or a
/// web or geo address. Too much is left out rather than too little: every colon
/// or dot between two words that has no space beside it counts as an address.
final _position = RegExp(r'\p{N}|\S:\S|\S\.\p{L}{2}', unicode: true);

/// What can be found of a message, as the conversation shows it. A new kind of
/// content does not compile without an answer here.
String? searchTextOf(MessageContent content) => switch (content) {
  TextContent(:final text) => text,
  AttachmentContent(:final name, :final caption) =>
    caption.isEmpty ? name : '$name\n$caption',
  PollContent(:final question, :final options) => [
    question,
    for (final option in options) option.text,
  ].join('\n'),
  StickerContent(:final name) => name.isEmpty ? null : name,
  // Never the coordinates, also if they are in the name.
  PlaceContent(:final description?) when !description.contains(_position) =>
    description,
  PlaceContent() ||
  PollEndedContent() ||
  LivePlaceContent() ||
  RedactedContent() ||
  UndecryptableContent() ||
  UnsupportedContent() => null,
};

/// A message that was found. Two are equal if they look the same.
///
/// [chatId] and [messageId] name it for good, also for whoever refers to it
/// later.
final class SearchHit {
  const SearchHit({
    required this.chatId,
    required this.messageId,
    required this.senderId,
    required this.senderName,
    this.isMine = false,
    this.isNameShared = false,
    required this.time,
    required this.text,
    this.content,
  });

  final String chatId;
  final String messageId;
  final String senderId;
  final String senderName;
  final bool isMine;

  /// Whether somebody else in the chat has the same name.
  final bool isNameShared;
  final DateTime time;

  /// All of it. See [SearchQuery.marksIn] for what to mark.
  final String text;

  /// What the text is from, so that a poll can be told from a sentence.
  final MessageContent? content;

  @override
  bool operator ==(Object other) =>
      other is SearchHit &&
      other.chatId == chatId &&
      other.messageId == messageId &&
      other.senderId == senderId &&
      other.senderName == senderName &&
      other.isMine == isMine &&
      other.isNameShared == isNameShared &&
      other.time == time &&
      other.text == text &&
      other.content == content;

  @override
  int get hashCode => Object.hash(chatId, messageId, text);
}

/// Where a search goes on.
final class SearchCursor {
  const SearchCursor(this.position);

  final int position;
}

/// Newest first.
final class SearchPage {
  SearchPage(List<SearchHit> hits, {this.next})
    : hits = List.unmodifiable(hits);

  final List<SearchHit> hits;

  /// Null if there are no more. Otherwise there may be, also after a page
  /// without a hit.
  final SearchCursor? next;
}

enum SearchReadiness {
  /// Older messages are still being prepared. The newest can be found.
  preparing,
  ready,

  /// Something new could not be taken in, such as with a full disk. It is tried
  /// again, and until then the newest may be missing.
  behind,

  /// The search does not work now. Messages are not affected.
  unavailable,
}

final class SearchStatus {
  const SearchStatus(this.readiness, {this.waiting = 0});

  final SearchReadiness readiness;

  /// About how many messages are not prepared yet.
  final int waiting;

  @override
  bool operator ==(Object other) =>
      other is SearchStatus &&
      other.readiness == readiness &&
      other.waiting == waiting;

  @override
  int get hashCode => Object.hash(readiness, waiting);
}

/// How far back this device can search a chat.
final class ChatReach {
  const ChatReach({
    this.since,
    required this.isComplete,
    this.hasGap = false,
    this.unreadable = 0,
  });

  /// The time of the oldest message in one piece with now. Null without any.
  final DateTime? since;

  /// Back to the beginning of the chat.
  final bool isComplete;

  /// Older ones are here, with something missing in between.
  final bool hasGap;

  /// Messages without a key.
  final int unreadable;

  @override
  bool operator ==(Object other) =>
      other is ChatReach &&
      other.since == since &&
      other.isComplete == isComplete &&
      other.hasGap == hasGap &&
      other.unreadable == unreadable;

  @override
  int get hashCode => Object.hash(since, isComplete, hasGap, unreadable);
}

typedef ChatHits = ({List<String> messageIds, bool hasMore});

/// Finds messages of one account that are on this device. No server is asked.
///
/// Every hit was read again before it is returned, so none is deleted, says
/// something else by now, or comes from an ignored person or a chat the user
/// is not in. Its methods throw only `AccountException`; while the search is
/// [SearchReadiness.unavailable] they find nothing.
abstract interface class MessageSearch {
  SearchStatus get status;
  Stream<SearchStatus> get statuses;

  Future<SearchPage> find(
    SearchQuery query, {
    String? chatId,
    String? senderId,
    SearchCursor? after,
    int limit = 30,
  });

  /// All hits in one chat, newest first, at most 1,000.
  Future<ChatHits> findIn(String chatId, SearchQuery query);

  Future<ChatReach> reachOf(String chatId);
}
