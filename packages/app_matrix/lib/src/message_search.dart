// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:isolate';

import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'action_queue.dart';
import 'matrix_client.dart';
import 'quiet.dart';
import 'search_feed.dart';
import 'search_notes.dart';
import 'stored_messages.dart';

typedef _Session = ({
  MatrixClient client,
  ActionQueue queue,
  SearchIndex index,
  SearchFeed feed,
});

/// The search in the messages of a Matrix account.
final class MatrixSearch implements MessageSearch {
  /// Without [_open] there is no search, but everything else works.
  MatrixSearch(Database messages, this._open) : _notes = SearchNotes(messages);

  static const _name = 'matrix_search';
  static const _unavailable = SearchStatus(SearchReadiness.unavailable);

  /// Hits that are counted in one chat.
  static const _most = 1000;

  final SearchNotes _notes;
  final OpenSearchIndex? _open;
  SearchIndex? _index;
  _Session? _session;

  /// The last step that began or ended something.
  Future<void> _turn = Future.value();
  var _isClosed = false;
  final _statuses = StreamController<SearchStatus>.broadcast();

  @override
  SearchStatus status = _unavailable;

  @override
  Stream<SearchStatus> get statuses => _statuses.stream;

  void _setStatus(SearchStatus value) {
    if (_isClosed || status == value) return;
    status = value;
    _statuses.add(value);
  }

  Future<void> _inTurn(Future<void> Function() step) =>
      _turn = _turn.then((_) => step()).onError((_, _) {});

  /// Begins with the messages of a session. Nothing waits for it, and no
  /// failure of the search reaches the account.
  void attach(MatrixClient client, ActionQueue queue) {
    final open = _open;
    if (open == null) return;
    _setStatus(const SearchStatus(SearchReadiness.preparing));
    unawaited(
      _inTurn(() async {
        final SearchIndex index;
        try {
          index = _index ??= await open(_name);
        } catch (_) {
          return _setStatus(_unavailable);
        }
        final feed = SearchFeed(client, index, _notes, _setStatus);
        client.store.onWritten = feed.wake;
        _session = (client: client, queue: queue, index: index, feed: feed);
        feed.start();
      }),
    );
  }

  /// Ends the work on a session. Its messages are closed afterwards.
  Future<void> detach() => _inTurn(() async {
    final session = _session;
    _session = null;
    session?.client.store.onWritten = null;
    await session?.feed.stop();
    _setStatus(_unavailable);
  });

  /// Deletes every word. If that fails, the next session does it: the notes
  /// that belong to the index are gone by then.
  Future<void> clear() => _inTurn(() async {
    final open = _open;
    if (open == null) return;
    await (_index ??= await open(_name)).clear();
  });

  /// Takes out what is not stored any more, and the names of places that
  /// [knows] refuses. For a workplace device, where that must not wait until
  /// the index gets to it: fails if something could stay.
  Future<void> dropGone(bool Function(String place) knows) {
    final done = _turn.then((_) => _dropGone(knows));
    _turn = done.onError((_, _) {});
    return done;
  }

  Future<void> _dropGone(bool Function(String place) knows) async {
    final open = _open;
    if (open == null) return;
    final session = _session;
    // What it is doing now can still be about what is gone.
    await session?.feed.stop();
    final index = _index ??= await open(_name);
    try {
      if (await _notes.isFor(index.id)) {
        final gone = await _notes.gone();
        for (var i = 0; i < gone.length; i += 500) {
          await index.apply(const [], [
            for (final key in gone.skip(i).take(500))
              if (partsOfKey(key) case final parts?)
                (place: parts.chatId, item: parts.eventId),
          ]);
        }
        await index.tidy(knows);
        await _notes.forgetGone();
      } else {
        await index.clear();
      }
    } on Object {
      // Everything goes instead, and is filled in again.
      await index.clear();
    }
    if (session == null || _session != session) return;
    final (:client, :queue, index: _, feed: _) = session;
    final feed = SearchFeed(client, index, _notes, _setStatus);
    client.store.onWritten = feed.wake;
    _session = (client: client, queue: queue, index: index, feed: feed);
    feed.start();
  }

  Future<void> close() async {
    await detach();
    await _inTurn(() async => _index?.close());
    _isClosed = true;
    unawaited(_statuses.close());
  }

  /// Runs [work], or gives [nothing] while the search does not work.
  Future<T> _with<T>(T nothing, Future<T> Function(_Session session) work) =>
      quietly(() async {
        final session = _session;
        if (session == null) return nothing;
        try {
          return await work(session);
        } on SearchIndexException catch (e) {
          if (e.failure == SearchIndexFailure.damaged) session.feed.repair();
          if (e.failure != SearchIndexFailure.failed) return nothing;
          throw const AccountException(AccountFailure.unexpected);
        } catch (_) {
          // The account closes what this reads.
          if (_session != session) return nothing;
          rethrow;
        }
      });

  @override
  Future<SearchPage> find(
    SearchQuery query, {
    String? chatId,
    String? senderId,
    SearchCursor? after,
    int limit = 30,
  }) => _with(SearchPage(const []), (session) async {
    if (query.isEmpty || limit <= 0) return SearchPage(const []);
    final hits = <SearchHit>[];
    var before = after?.position;
    // Not endlessly, if very much of the index is wrong by now.
    for (var round = 0; round < 5 && hits.length < limit; round++) {
      final wanted = limit - hits.length;
      final matches = await session.index.find(
        query,
        place: chatId,
        senderId: senderId,
        withoutSenders: {...session.client.ignored},
        before: before,
        limit: wanted,
      );
      hits.addAll(await _read(session, query, matches));
      if (matches.length < wanted) return SearchPage(hits);
      before = matches.last.position;
    }
    return SearchPage(hits, next: SearchCursor(before!));
  });

  @override
  Future<ChatHits> findIn(String chatId, SearchQuery query) =>
      _with((messageIds: const [], hasMore: false), (session) async {
        final matches = query.isEmpty
            ? const <SearchMatch>[]
            : await session.index.find(
                query,
                place: chatId,
                withoutSenders: {...session.client.ignored},
                limit: _most + 1,
              );
        final ids = <String>[];
        const step = 100;
        for (var i = 0; i < matches.length && i < _most; i += step) {
          final some = matches.take(_most).skip(i).take(step).toList();
          ids.addAll([
            for (final hit in await _read(session, query, some)) hit.messageId,
          ]);
        }
        return (
          messageIds: List<String>.unmodifiable(ids),
          hasMore: matches.length > _most,
        );
      });

  /// Which of [texts] match. Anybody can write very long ones, so those are
  /// looked at in a helper isolate.
  static Future<Set<String>> _matching(
    SearchQuery query,
    Map<String, String> texts,
    WorkPauses pauses,
  ) async {
    final result = <String>{};
    final long = <String, String>{};
    for (final MapEntry(:key, value: text) in texts.entries) {
      if (text.length > SearchText.long) {
        long[key] = text;
        continue;
      }
      if (query.matches(text)) result.add(key);
      await pauses.pause();
    }
    if (long.isEmpty) return result;
    result.addAll(await _matchingAside(query, long));
    pauses.restart();
    return result;
  }

  /// On its own, because the closure takes everything around it along.
  static Future<List<String>> _matchingAside(
    SearchQuery query,
    Map<String, String> texts,
  ) => Isolate.run(
    () => [
      for (final MapEntry(:key, value: text) in texts.entries)
        if (query.matches(text)) key,
    ],
  );

  /// The messages of [matches] as they are now. The index can be a moment
  /// behind.
  Future<List<SearchHit>> _read(
    _Session session,
    SearchQuery query,
    List<SearchMatch> matches,
  ) async {
    final (:client, :queue, index: _, :feed) = session;
    final keys = [
      for (final (position: _, :place, :item) in matches)
        if (client.getRoomById(RoomId(place))?.membership == Membership.join)
          rowKey(place, item),
    ];
    if (keys.isEmpty) return const [];
    final stored = StoredMessages(client, _notes);
    final rows = await _notes.rows(keys);
    final pauses = WorkPauses();
    final parsed = <String, Event>{};
    for (final MapEntry(:key, :value) in rows.entries) {
      if (stored.parse(key, value) case final event?) parsed[key] = event;
      await pauses.pause();
    }
    final events = await stored.open(parsed, pauses);
    final (:edits, :unclear) = await stored.editsOf(events, pauses);
    final messages = await stored.show(
      {
        for (final MapEntry(:key, :value) in events.entries)
          if (!unclear.contains(key)) key: value,
      },
      edits,
      pauses,
      queue: queue,
      withNames: true,
    );
    final texts = {
      for (final MapEntry(:key, value: message) in messages.entries)
        key: ?searchTextOf(message.content),
    };
    final matching = await _matching(query, texts, pauses);
    final hits = <SearchHit>[];
    final wrong = <String>[];
    for (final key in keys) {
      final message = messages[key];
      final text = texts[key];
      if (text == null || !matching.contains(key)) {
        final sender = events[key]?.senderId;
        if (!client.ignored.contains(sender)) wrong.add(key);
        continue;
      }
      hits.add(
        SearchHit(
          chatId: events[key]!.room.id,
          messageId: message!.id,
          senderId: message.senderId,
          senderName: message.senderName,
          isMine: message.isMine,
          isNameShared: message.isNameShared,
          time: message.time,
          text: text,
          content: message.content,
        ),
      );
    }
    if (wrong.isNotEmpty) {
      await _notes.repeat(wrong);
      feed.wake();
    }
    return hits;
  }

  @override
  Future<ChatReach> reachOf(String chatId) =>
      _with(const ChatReach(isComplete: false), (session) async {
        final room = session.client.getRoomById(RoomId(chatId));
        if (room == null) return const ChatReach(isComplete: false);
        final ids = await session.client.store.eventIds(room);
        Event? oldest;
        if (ids.isNotEmpty) {
          final key = rowKey(chatId, ids.last);
          final row = (await _notes.rows([key]))[key];
          if (row != null) {
            oldest = StoredMessages(session.client, _notes).parse(key, row);
          }
        }
        return ChatReach(
          since: oldest?.originServerTs,
          isComplete:
              room.prev_batch == null || oldest?.type == EventTypes.RoomCreate,
          hasGap: await _notes.countIn(chatId) > ids.length,
          unreadable: await _notes.countLocked(chatId),
        );
      });
}
