// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'search_query.dart';

/// Something that can be found: a message, later also a mail. The index does
/// not know what it is.
final class SearchDocument {
  const SearchDocument({
    required this.place,
    required this.item,
    required this.senderId,
    required this.time,
    required this.text,
  });

  /// The chat or conversation it is in.
  final String place;

  /// Its ID there.
  final String item;
  final String senderId;
  final DateTime time;
  final String text;
}

typedef SearchItem = ({String place, String item});

/// [position] orders the matches by time and is the place to go on from.
typedef SearchMatch = ({int position, String place, String item});

enum SearchIndexFailure {
  /// [SearchIndex.clear] helps.
  damaged,
  closed,

  /// Such as a full disk. The same may work later.
  failed,
}

/// Carries no text of the cause, which could contain words of messages.
final class SearchIndexException implements Exception {
  const SearchIndexException(this.failure);

  final SearchIndexFailure failure;

  @override
  String toString() => 'SearchIndexException(${failure.name})';
}

/// The words of one account, and nothing of any other.
///
/// It is never the source of what is shown: whoever finds something reads it
/// again where it is stored. So it can be thrown away and filled again. Its
/// methods throw only [SearchIndexException].
abstract interface class SearchIndex {
  /// Another one than before means that it is empty and has to be filled from
  /// the beginning.
  String get id;

  /// Adds or replaces [put] and removes [removed], all or nothing. What is the
  /// same already costs little.
  Future<void> apply(List<SearchDocument> put, List<SearchItem> removed);

  /// Removes a few of [place]. True if there are more.
  Future<bool> removeSome(String place);

  /// Deletes [removed], and the names of chats and people that [knows] refuses
  /// if nothing of them is left. Takes both out of the journal of the database
  /// too.
  Future<void> tidy(
    List<SearchItem> removed,
    bool Function(String place) knows,
  );

  /// The newest first, at most [limit], and only those before the position
  /// [before]. Nothing of [withoutSenders].
  Future<List<SearchMatch>> find(
    SearchQuery query, {
    String? place,
    String? senderId,
    Set<String> withoutSenders = const {},
    int? before,
    required int limit,
  });

  /// Deletes everything and gives it a new [id]. Also repairs a damaged one.
  Future<void> clear();

  Future<void> close();
}

/// Opens the index [name] of an account, empty if it was damaged.
typedef OpenSearchIndex = Future<SearchIndex> Function(String name);

/// Lets the interface draw between two pieces of a long work.
final class WorkPauses {
  WorkPauses({this.longest = const Duration(milliseconds: 2)});

  final Duration longest;
  final _watch = Stopwatch()..start();

  /// Whoever has waited for something else calls this before going on.
  void restart() => _watch.reset();

  /// Call it after every small piece.
  FutureOr<void> pause() {
    if (_watch.elapsed < longest) return null;
    return Future<void>.delayed(Duration.zero).then((_) => restart());
  }
}
