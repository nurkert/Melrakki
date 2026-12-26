// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_streams/app_streams.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/drafts.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../media/recording.dart';
import '../shared/chat_texts.dart' show saysSomething;

/// One tab above the field: a lane that a text can go to.
@immutable
final class LaneTab {
  const LaneTab({
    required this.lane,
    required this.threadId,
    required this.column,
    required this.unread,
    String? key,
  }) : key = key ?? threadId ?? '';

  final LaneId lane;

  /// Stays the same when the first message of the thread gets its final ID.
  final String key;

  /// The first message of the thread. Null for the main lane.
  final String? threadId;

  /// Its colour follows from this. Null if it shares its place with others.
  final int? column;
  final int unread;

  @override
  bool operator ==(Object other) =>
      other is LaneTab &&
      other.lane == lane &&
      other.threadId == threadId &&
      other.column == column &&
      other.unread == unread &&
      other.key == key;

  @override
  int get hashCode => Object.hash(lane, threadId, column, unread, key);
}

/// Why nothing can be sent to the thread of the field. It never goes to the main
/// lane instead: somebody decides.
enum LaneBlock {
  /// The chat takes nothing into threads any more.
  notAllowed,

  /// The first message was taken back before anybody got it, so there is no such
  /// thread.
  isGone,
}

/// The lanes of the open chat, and which of them the field writes to.
@immutable
final class LanesView {
  const LanesView._({
    this.tabs = const [],
    this.selected,
    this.block,
    this.isReady = false,
    this.isFirst = true,
    this.lost = 0,
    this.choice = 0,
    this._names = const {},
    this._twins = const {},
  });

  static const none = LanesView._();

  /// The main lane first. Empty in a chat without lanes, unless somebody has
  /// just begun to write into a thread: then there is always a way back.
  final List<LaneTab> tabs;

  /// One of [tabs], or null without them. Before the lanes are [isReady] it is
  /// already here if the field writes to a thread.
  final LaneTab? selected;

  /// Null where something can be sent to the chosen lane.
  final LaneBlock? block;

  /// Whether the lanes are known.
  final bool isReady;

  /// What is there from the beginning does not move in.
  final bool isFirst;

  /// Counts up when an empty field leaves a thread that [LaneBlock.isGone].
  final int lost;

  /// Counts up when the field writes to another lane, but not when its thread
  /// only gets the final ID.
  final int choice;

  final Map<String, Message> _names;

  /// The threads that are called the same as another one.
  final Set<String> _twins;

  bool hasTwin(String threadId) => _twins.contains(threadId);

  /// The message that a thread is called after: its first one, or the oldest
  /// that is here. Null if none of them says anything.
  Message? nameOf(String threadId) => _names[threadId];

  LaneTab? tabOf(String? threadId) =>
      tabs.where((tab) => tab.threadId == threadId).firstOrNull;
}

/// How the user's wish to finish a lane ended.
enum LaneEnd {
  done,

  /// Once everything in it is read and sent.
  later,

  /// The field has something for it.
  isInUse,
}

/// The lanes of one chat, as long as somebody looks at it.
///
/// Where the field writes to is only in the draft, see [Drafts.threadOf]. This
/// changes it only when the user says so, and when a thread stops to exist.
final lanesProvider = NotifierProvider.autoDispose
    .family<LanesController, LanesView, String>(LanesController.new);

final class LanesController extends Notifier<LanesView> {
  LanesController(this.chatId);

  final String chatId;
  late final _source = ThreadSource(chatId);
  late Drafts _drafts;

  /// With the main lane. How many there is room for is decided when the chat is
  /// opened: a lane keeps its column while somebody looks at it.
  int maxColumns = 4;

  /// Null until they are read.
  List<LaneNote>? _notes;
  Lanes? _lanes;
  LanesState? _state;

  /// The first message of the chosen thread while the server does not have it.
  String? _unsentRoot;

  /// The thread whose first message was taken back while the field was in use.
  String? _goneRoot;

  /// The thread that was last shown as chosen, to count [LanesView.choice].
  String? _shownThread;
  bool _isUpdating = false;

  /// What the names were last read from, and for which chosen thread.
  (List<Message>, String?)? _namesOf;

  @override
  LanesView build() {
    _drafts = ref.read(draftsProvider);
    final changes = _drafts.changes
        .where((id) => id == chatId)
        .listen((_) => _update());
    ref
      ..onDispose(changes.cancel)
      ..listen(timelineProvider(chatId), (_, _) => _update())
      ..listen(ignoredProvider, (_, _) {
        _namesOf = null;
        _update();
      });
    unawaited(_readNotes());
    return _waiting();
  }

  /// What the field says until the lanes are known: whatever is sent before goes
  /// there already.
  LanesView _waiting() {
    final threadId = _shownThread = _drafts.threadOf(chatId);
    return threadId == null
        ? LanesView.none
        : LanesView._(
            selected: LaneTab(
              lane: _source.laneFrom(threadId),
              threadId: threadId,
              column: null,
              unread: 0,
            ),
          );
  }

  Future<void> _readNotes() async {
    final account = ref.read(accountProvider);
    List<LaneNote> notes;
    try {
      notes = await account.laneNotes(chatId);
    } on AccountException {
      // Then the lanes take the columns that are free.
      notes = const [];
    }
    if (!ref.mounted) return;
    _notes = notes;
    _update();
  }

  /// Whether the field holds something besides the choice of the lane.
  bool get _isInUse {
    final recording = ref.read(recordingProvider);
    return _drafts.hasNew(chatId) ||
        recording.kept.containsKey(chatId) ||
        recording.live?.chatId == chatId ||
        recording.onWay.contains(chatId) ||
        ref.read(waitingFilesProvider).of(ref.read(userIdProvider), chatId) !=
            null;
  }

  void _update() {
    final notes = _notes;
    if (_isUpdating || !ref.mounted) return;
    final view = ref.read(timelineProvider(chatId));
    if (notes == null || !view.isOpen) {
      if (!state.isReady && _shownThread != _drafts.threadOf(chatId)) {
        state = _waiting();
      }
      return;
    }
    _isUpdating = true;
    try {
      final isLost = _followRoot(view);
      final lanes = _lanes ??= Lanes(
        source: _source,
        maxColumns: maxColumns,
        openedAt: DateTime.now(),
        notes: notes,
      );
      if (_state == null) _begin(lanes, view);
      final threadId = _drafts.threadOf(chatId);
      final state = _state = lanes.next(
        view.state,
        const LaneFilter.all(),
        held: {if (threadId != null) _source.laneFrom(threadId)},
      );
      final account = ref.read(accountProvider);
      for (final note in state.changedNotes) {
        // The next opening finds a free column without it.
        account.saveLaneNote(chatId, note).ignore();
      }
      _show(view, lanes, state, threadId, isLost: isLost);
    } finally {
      _isUpdating = false;
    }
  }

  /// Somebody who comes back to a chat with an empty field writes to the main
  /// lane, unless the thread is still going on. After a lock or a restart the
  /// field is as it was left.
  void _begin(Lanes lanes, TimelineView view) {
    final wasLeft = _drafts.takeRestored(chatId);
    final threadId = _drafts.threadOf(chatId);
    if (threadId == null) return;
    // Its name is in there.
    if (view.find(threadId) == null) {
      unawaited(
        Future(() {
          if (!ref.mounted) return;
          unawaited(
            ref.read(timelineProvider(chatId).notifier).loadStored(threadId),
          );
        }),
      );
    }
    if (wasLeft || _isInUse) return;
    final state = lanes.next(view.state, const LaneFilter.all());
    final lane = _source.laneFrom(threadId);
    if (state.open.any((open) => open.lane == lane)) return;
    _drafts.setThread(chatId, null, keepsAnswer: false);
  }

  /// The thread is called after its first message, whose ID changes once. True
  /// if that one was taken back and the field, which is empty, left the thread.
  /// Something that was begun stays where it is, see [LaneBlock.isGone].
  bool _followRoot(TimelineView view) {
    final threadId = _drafts.threadOf(chatId);
    if (threadId == null) {
      _unsentRoot = null;
      return false;
    }
    final root = view.find(threadId);
    if (root == null) {
      if (_unsentRoot == threadId) _goneRoot = threadId;
      _unsentRoot = null;
      if (_goneRoot != threadId || _isInUse) return false;
      _drafts.setThread(chatId, null, keepsAnswer: false);
      return true;
    }
    if (root.id != threadId) {
      _drafts.moveThread(chatId, root.id);
      if (_shownThread == threadId) _shownThread = root.id;
    }
    final isSent = (root.delivery ?? Delivery.sent) == Delivery.sent;
    _unsentRoot = isSent ? null : root.id;
    return false;
  }

  void _show(
    TimelineView view,
    Lanes lanes,
    LanesState now,
    String? threadId, {
    required bool isLost,
  }) {
    final open = [
      for (final lane in now.open)
        LaneTab(
          lane: lane.lane,
          threadId: lane.rootId,
          column: lane.isShared ? null : lane.column,
          unread: lane.unread,
          key: lane.root?.key,
        ),
    ];
    final chosen = threadId == null
        ? const LaneId.main()
        : lanes.current(_source.laneFrom(threadId));
    if (threadId != null && open.every((tab) => tab.lane != chosen)) {
      // A thread that is no lane yet.
      final unread = view.state.unreadOf[threadId] ?? 0;
      if (open.isEmpty) {
        final all = view.state.unreadOf.values.fold(0, (a, b) => a + b);
        open.add(
          LaneTab(
            lane: const LaneId.main(),
            threadId: null,
            column: 0,
            unread: all,
          ),
        );
      }
      open[0] = LaneTab(
        lane: open[0].lane,
        threadId: null,
        column: 0,
        unread: open[0].unread - unread,
      );
      final taken = {for (final tab in open) tab.column};
      open.add(
        LaneTab(
          lane: chosen,
          threadId: threadId,
          // The one it will get as a lane.
          column: [
            for (var i = 1; i < maxColumns; i++)
              if (!taken.contains(i)) i,
          ].firstOrNull,
          unread: unread,
          key: view.find(threadId)?.key,
        ),
      );
    }
    final names = _namesIn(view.messages);
    final selected = open.where((tab) => tab.lane == chosen).firstOrNull;
    final block = threadId == null
        ? null
        : threadId == _goneRoot
        ? LaneBlock.isGone
        : view.state.rights.canSend && !view.state.rights.sendsThreads
        ? LaneBlock.notAllowed
        : null;
    final isOther = _shownThread != threadId;
    _shownThread = threadId;
    if (state.isReady &&
        !isOther &&
        listEquals(open, state.tabs) &&
        selected == state.selected &&
        block == state.block &&
        identical(names, state._names) &&
        !isLost &&
        !state.isFirst) {
      return;
    }
    state = LanesView._(
      tabs: List.unmodifiable(open),
      selected: selected,
      block: block,
      isReady: true,
      isFirst: !state.isReady,
      lost: state.lost + (isLost ? 1 : 0),
      choice: state.choice + (isOther ? 1 : 0),
      names: names,
      twins: identical(names, state._names) ? state._twins : _twinsIn(names),
    );
  }

  static Set<String> _twinsIn(Map<String, Message> names) {
    final alike = <Object, List<String>>{};
    for (final MapEntry(:key, value: Message(:content)) in names.entries) {
      final words = switch (content) {
        TextContent(:final text) => text.trim(),
        // Its votes change all the time.
        PollContent(:final question) => question,
        _ => content,
      };
      (alike[words] ??= []).add(key);
    }
    return {
      for (final threads in alike.values)
        if (threads.length > 1) ...threads,
    };
  }

  /// Letters, digits or signs, so that something is left of it as a name.
  static final _visible = RegExp(r'[\p{L}\p{N}\p{P}\p{S}]', unicode: true);

  static bool _canName(Message message) => switch (message.content) {
    TextContent(:final text) => _visible.hasMatch(text),
    final content => saysSomething(content),
  };

  Map<String, Message> _namesIn(List<Message> messages) {
    final chosen = _drafts.threadOf(chatId);
    if (_namesOf case (final last, final thread)
        when identical(messages, last) && chosen == thread) {
      return state._names;
    }
    _namesOf = (messages, chosen);
    // Of whom nothing is shown, no thread is called after either.
    final ignored = ref.read(ignoredProvider);
    bool canName(Message message) =>
        !ignored.contains(message.senderId) && _canName(message);
    final oldest = <String, Message>{};
    final silent = <String>{};

    /// The IDs from before the server had them.
    final former = <String>{};
    for (final message in messages) {
      if (message.key != message.id) former.add(message.key);
      if (!canName(message)) silent.add(message.id);
      final threadId = message.threadId;
      if (threadId != null && canName(message)) {
        oldest[threadId] = message;
      }
    }
    if (oldest.isEmpty && chosen == null && state._names.isEmpty) {
      return state._names;
    }
    final names = {
      ...oldest,
      // A first message that is not loaded any more keeps its name. One that
      // was deleted gives it up.
      for (final MapEntry(:key, :value) in state._names.entries)
        if (!silent.contains(value.id) &&
            !ignored.contains(value.senderId) &&
            !former.contains(key) &&
            (value.id == key || !oldest.containsKey(key)))
          key: value,
    };
    for (final message in messages) {
      final id = message.id;
      if (!names.containsKey(id) && id != chosen) continue;
      if (canName(message)) {
        names[id] = message;
      } else if (oldest[id] case final other?) {
        names[id] = other;
      } else {
        names.remove(id);
      }
    }
    return mapEquals(names, state._names) ? state._names : names;
  }

  /// The field writes to this thread from now on, or to the main lane. Its text
  /// comes along, and what it answers only if that stands there too.
  ///
  /// False where nothing can be sent into threads: then the text answers the
  /// last message of the thread instead, in the main lane.
  bool choose(String? threadId) {
    final view = ref.read(timelineProvider(chatId));
    if (threadId != null && !view.state.rights.sendsThreads) {
      answerPlainly(threadId);
      return false;
    }
    final target = _drafts.targetOf(chatId);
    final answered = target?.use == DraftUse.reply
        ? view.find(target!.messageId)
        : null;
    _drafts.setThread(
      chatId,
      threadId,
      keepsAnswer:
          answered != null &&
          (answered.threadId == threadId || answered.id == threadId),
    );
    return true;
  }

  /// Out of a thread that is no more, with everything that was begun.
  void leaveThread() => _drafts.setThread(chatId, null, keepsAnswer: false);

  /// Answers in the main lane what was said last in a thread.
  void answerPlainly(String threadId) {
    final view = ref.read(timelineProvider(chatId));
    final target = _drafts.targetOf(chatId);
    final last =
        (target?.use == DraftUse.reply ? view.find(target!.messageId) : null) ??
        view.messages
            .where(
              (m) =>
                  (m.threadId == threadId || m.id == threadId) &&
                  view.canReply(m),
            )
            .firstOrNull;
    last == null
        ? _drafts.setThread(chatId, null, keepsAnswer: false)
        : _drafts.reply(chatId, last.id, threadId: null);
  }

  /// Answers [message] in its own lane. False where nothing can be sent into
  /// threads and it stands in one: the answer goes to the main lane then.
  bool reply(Message message) {
    final rights = ref.read(timelineProvider(chatId)).state.rights;
    final isPlain = message.threadId != null && !rights.sendsThreads;
    _drafts.reply(
      chatId,
      message.id,
      threadId: isPlain ? null : message.threadId,
    );
    return !isPlain;
  }

  /// The tab [by] places further, without going round. Null if there is none.
  LaneTab? besides(int by) {
    final tabs = state.tabs;
    final at = tabs.indexWhere((tab) => tab.lane == state.selected?.lane);
    return at < 0 ? null : (at + by < 0 ? null : tabs.elementAtOrNull(at + by));
  }

  /// Only here: nobody else sees it, and a new message opens the lane again.
  LaneEnd finish(LaneTab tab) {
    final isChosen = _drafts.threadOf(chatId) == tab.threadId;
    if (isChosen && _isInUse) return LaneEnd.isInUse;
    _lanes?.finish(tab.lane);
    isChosen ? _drafts.setThread(chatId, null, keepsAnswer: false) : _update();
    return state.tabs.any((other) => other.lane == tab.lane)
        ? LaneEnd.later
        : LaneEnd.done;
  }
}
