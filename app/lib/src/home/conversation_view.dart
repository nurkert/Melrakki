// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:app_core/app_core.dart';
import 'package:app_matrix/pictures.dart' show PictureSize;
import 'package:app_ui/app_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../chats/chat_actions.dart';
import '../chats/drafts.dart';
import '../chats/emoji.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../lanes/lane_tabs.dart';
import '../lanes/lane_texts.dart';
import '../lanes/lanes_controller.dart';
import '../media/attachment_dialog.dart';
import '../media/attachment_status.dart';
import '../media/chosen_files.dart';
import '../media/file_sending.dart';
import '../media/handing_out.dart';
import '../media/picture_viewer.dart';
import '../media/playing.dart';
import '../media/recording.dart';
import '../media/sound_views.dart';
import '../media/voice_field.dart';
import '../messages/forward_dialog.dart';
import '../messages/poll_view.dart';
import '../messages/sticker_view.dart';
import '../people/chat_dialog.dart';
import '../people/matrix_link_dialog.dart';
import '../place/map_address.dart';
import '../place/place_dialog.dart';
import '../search/chat_finder.dart';
import '../search/find_bar.dart';
import '../shared/action_button.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';
import '../shared/people_texts.dart';
import '../workplace/kept_chats.dart';
import 'chat_toast.dart';
import 'composer_area.dart';
import 'link_dialog.dart';
import 'message_dialogs.dart';
import 'message_view.dart';

/// One open chat.
class ConversationView extends ConsumerStatefulWidget {
  const ConversationView({super.key, required this.chatId});

  final String chatId;

  @override
  ConsumerState<ConversationView> createState() => _ConversationViewState();
}

/// What is said above the field for a moment.
typedef _Said = ({
  String text,
  bool isSearch,
  VoidCallback? undo,

  /// Whether typing ends it, because going back would lose what is typed.
  bool isFragile,

  /// A way on, in place of closing it.
  ({String label, VoidCallback go})? way,
});

class _ConversationViewState extends ConsumerState<ConversationView>
    with FileSending
    implements MessageActions, ComposerActions {
  static const _headerHeight = 74.0;

  @override
  String get chatId => widget.chatId;

  @override
  late final Drafts drafts = ref.read(draftsProvider);
  late final _text = TextEditingController(text: drafts.of(widget.chatId));
  @override
  final composerFocus = FocusNode();
  final _findFocus = FocusNode();
  late final ChatFinder _finder = ref.read(chatFinderProvider.notifier);
  late final StreamSubscription<FinderGoal> _goals;
  final _scroll = AppTimelineController();
  final _tabs = GlobalKey<AppLaneTabsState>();
  late final WatchedChat _watched = ref.read(watchedChatProvider.notifier);
  late final StreamSubscription<String> _draftChanges;
  late final AppLifecycleListener _lifecycle;

  /// Height of what floats at the bottom. It can change with every frame, and
  /// then only the place of the messages follows, not what is in them.
  final _bottom = ValueNotifier(74.0);

  /// Height of what plays, on a phone.
  double _playing = 0;

  /// Height of the search at the top, which grows with what it says.
  double _bar = 0;
  bool _isSending = false;

  /// The window or app that somebody works in, not one behind it.
  bool _isInFront = true;
  bool _isAtNewest = false;

  final _voice = VoiceFieldController();

  /// Up to where the server was told that this chat is read.
  String? _readUpTo;

  /// The row the keyboard is at, and in an album which picture. Without one all
  /// of the album is meant.
  String? _focused;
  int? _tile;

  /// Messages have a stable key here, because their ID changes once.
  String? _newestKey;

  /// The first message that came while nobody was looking.
  String? _firstNew;
  bool _hasBegun = false;
  bool _hasSeenAll = false;

  /// The reaction that flies to its message.
  ({String key, String symbol})? _arriving;
  _Said? _said;
  Timer? _saying;

  /// Kept, because looking through thousands of messages takes a while.
  List<Message>? _namesOf;
  Set<String> _sharedNames = const {};

  /// How the chat was called, once it is not in the list any more.
  Chat? _lastChat;

  @override
  void initState() {
    super.initState();
    _text.addListener(_keepDraft);
    _draftChanges = drafts.changes.listen(_onDraft);
    waitingFiles.addListener(showWaiting);
    _goals = _finder.goals.listen((goal) => unawaited(_showHit(goal)));
    _isInFront = switch (WidgetsBinding.instance.lifecycleState) {
      AppLifecycleState.resumed || null => true,
      _ => false,
    };
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _isInFront = state == AppLifecycleState.resumed;
        _checkRead();
      },
    );
    if (!isTouchPlatform) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // A search can lead here from outside.
        if (mounted && ref.read(chatFinderProvider) == null) {
          composerFocus.requestFocus();
        }
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Counts only until the lanes of this opening are there.
    _lanes.maxColumns = AppSplit.isNarrow(context) ? 3 : 4;
  }

  LanesController get _lanes => ref.read(lanesProvider(widget.chatId).notifier);

  void _keepDraft() {
    drafts.keep(widget.chatId, _text.text);
    if (_text.text.trim().isEmpty) drafts.forgetFailure(widget.chatId);
  }

  @override
  void dispose() {
    final watched = _watched;
    // Nothing may change while widgets go.
    scheduleMicrotask(() => watched.leave(widget.chatId));
    unawaited(_draftChanges.cancel());
    waitingFiles.removeListener(showWaiting);
    final drops = this.drops;
    final taker = takeDropped;
    scheduleMicrotask(() => drops.leave(taker));
    unawaited(_goals.cancel());
    _saying?.cancel();
    _lifecycle.dispose();
    _text.dispose();
    _bottom.dispose();
    composerFocus.dispose();
    _findFocus.dispose();
    super.dispose();
  }

  /// Read is what somebody can see: the newest message, in the app in front.
  void _checkRead() {
    if (!mounted) return;
    final view = ref.read(timelineProvider(widget.chatId));
    // Marked as unread by hand: only coming back reads it.
    final isHeld = ref.read(heldUnreadProvider) == widget.chatId;
    if (isHeld) _readUpTo = null;
    final isLeft = ref.read(openChatProvider) != widget.chatId;
    if (!_isInFront || !_isAtNewest || !view.isOpen || isHeld || isLeft) {
      return _watched.leave(widget.chatId);
    }
    _watched.watch(widget.chatId);
    _hasSeenAll = true;
    final chat = _chatIn(ref.read(chatsProvider));
    final newest = view.messages
        .where((m) => m.delivery == null || m.delivery == Delivery.sent)
        .firstOrNull
        ?.id;
    final isRead = (chat?.unread ?? 0) == 0 && !(chat?.isMarkedUnread ?? false);
    if (newest == null || newest == _readUpTo || isRead) {
      return;
    }
    _readUpTo = newest;
    unawaited(_markRead(newest));
  }

  Future<void> _markRead(String messageId) async {
    final account = ref.read(accountProvider);
    final failure = await failureIn(
      () => account.markRead(
        widget.chatId,
        messageId: messageId,
        // Nobody is told before there is a setting for it.
        tellOthers: false,
      ),
    );
    // Tried again with the next message or connection.
    if (failure != null && _readUpTo == messageId) _readUpTo = null;
  }

  Chat? _chatIn(List<Chat> chats) =>
      chats.where((c) => c.id == widget.chatId).firstOrNull;

  TimelineController get _timeline =>
      ref.read(timelineProvider(widget.chatId).notifier);

  /// The draft was changed by something else than typing: it was sent, or it is
  /// about another message now. It may be another field than the one it was
  /// sent from, after going away and back.
  void _onDraft(String chatId) {
    if (chatId != widget.chatId) return;
    final text = drafts.of(chatId);
    if (text != _text.text) {
      _text.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
    setState(() {});
  }

  @override
  String get chatName => AppLocalizations.of(context).chatName(_lastChat);

  @override
  void keepText(String text) {
    drafts.keep(widget.chatId, text);
    _onDraft(widget.chatId);
  }

  @override
  void send() => unawaited(_send());

  Future<void> _send() async {
    final view = ref.read(timelineProvider(widget.chatId));
    if (_isSending || !view.canSend) return;
    final isEdit = drafts.targetOf(widget.chatId)?.use == DraftUse.edit;
    // Every way here, not only the button.
    if (!isEdit && ref.read(lanesProvider(widget.chatId)).block != null) return;
    _isSending = true;
    final isStored = await _timeline.send(_text.text);
    _isSending = false;
    if (!mounted || !isStored) return;
    isEdit
        ? ref.read(heldUnreadProvider.notifier).release(widget.chatId)
        : onStored();
  }

  /// Follows what the draft is about, and finds the first new message.
  void _onTimeline(TimelineView view) {
    if (!view.isOpen) return;
    final target = drafts.targetOf(widget.chatId);
    if (target != null) {
      final message = view.find(target.messageId);
      if (message == null) {
        // From before the app was closed. The search looks only once, and its
        // own first step comes by here again.
        if (!_hasBegun && !_isFinding) unawaited(_findTarget(target));
      } else if (target.use == DraftUse.reply &&
              !view.state.canReply(message) ||
          target.use == DraftUse.edit && !view.state.canEdit(message)) {
        if (view.state.rights.canSend) drafts.loseTarget(widget.chatId);
      } else if (message.id != target.messageId) {
        drafts.moveTarget(widget.chatId, message.id);
      }
    }
    final newest = view.messages.firstOrNull?.key;
    if (!_hasBegun) {
      _hasBegun = true;
      _firstNew = _firstUnread(view);
      _hasSeenAll = _firstNew == null;
    } else if (newest != _newestKey && _newestKey != null) {
      final arrived = view.messages
          .take(
            math.max(0, view.messages.indexWhere((m) => m.key == _newestKey)),
          )
          .where((m) => !m.isMine)
          .lastOrNull;
      if (arrived != null && _hasSeenAll && !(_isInFront && _isAtNewest)) {
        _firstNew = arrived.key;
        _hasSeenAll = false;
      }
    }
    _newestKey = newest;
  }

  /// Nobody can stop this search, so it ends on its own.
  static const _pagesForDraft = 20;

  /// While it runs, the text waits. Whatever else keeps the message away is
  /// said above the field, with a way on.
  bool _isFinding = false;

  @override
  void findTarget(DraftTarget target) => unawaited(_findTarget(target));

  Future<void> _findTarget(DraftTarget target) async {
    setState(() => _isFinding = true);
    final found = await _timeline.search(
      target.messageId,
      pages: _pagesForDraft,
    );
    if (!mounted) return;
    setState(() => _isFinding = false);
    if (found == Search.missing && drafts.targetOf(widget.chatId) == target) {
      drafts.loseTarget(widget.chatId);
      say(AppLocalizations.of(context).jumpMissing);
    }
  }

  /// The oldest message of somebody else that is not read yet.
  String? _firstUnread(TimelineView view) {
    final unread = _chatIn(ref.read(chatsProvider))?.unread ?? 0;
    if (unread == 0) return null;
    bool isNew(Message m) => !m.isMine && m.content.isNews;
    // It can also have been read up to something that is no news.
    final messages = view.messages;
    final read = messages.indexWhere((m) => m.id == view.state.readUpTo);
    if (read >= 0) return messages.take(read).where(isNew).lastOrNull?.key;
    // How far it was read is not known here, only how much is new.
    return messages.where(isNew).take(unread).lastOrNull?.key;
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final view = ref.watch(timelineProvider(widget.chatId));
    final chat = _lastChat =
        ref.watch(chatsProvider.select(_chatIn)) ?? _lastChat;
    final ending = ref.watch(
      entriesProvider.select(
        (e) => e.endings.where((e) => e.chatId == widget.chatId).firstOrNull,
      ),
    );
    ref.listen(timelineProvider(widget.chatId), (last, next) {
      _onTimeline(next);
      if (last != null) _holdForPolls(last, next);
      if (last?.messages != next.messages || last?.gone != next.gone) {
        _finder.refresh();
      }
      if (next.failure != null && last?.failure == null) {
        say(texts.failure(next.failure!));
      }
    });
    final lanes = ref.watch(lanesProvider(widget.chatId));
    ref.listen(lanesProvider(widget.chatId), (last, next) {
      if (next.lost > (last?.lost ?? 0)) say(texts.threadLost);
      // At the opening nothing has changed yet.
      if (last?.isReady ?? false) _sayLane(last!, next);
    });
    final watched = ref.watch(chatFinderProvider);
    final finder = watched?.chatId == widget.chatId ? watched : null;
    ref
      ..listen(accountStateProvider, (_, _) => _checkRead())
      ..listen(heldUnreadProvider, (_, _) => _checkRead())
      ..listen(jumpProvider, (_, _) => _jump())
      ..listen(shownResultsProvider, (_, _) {
        if (!_isAtNewest) setState(_holdPlace);
      })
      ..listen(chatFinderProvider, (last, next) => _onFinder(last, next));
    if (view.isOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _jump());
    }
    if (_namesOf != view.messages) {
      _namesOf = view.messages;
      _sharedNames = view.sharedNames;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkRead());
    final isNarrow = AppSplit.isNarrow(context);
    final media = MediaQuery.of(context);
    final space = AppWindowSpace.of(context);
    // The title stands beside the controls of the window, not below them.
    final safe = media.padding.copyWith(top: space.top);
    // On its own line the title needs no company from the server's side.
    final isUnencrypted = chat != null && !chat.isEncrypted;
    final hasFailed = view.state.isMember && view.failed.isNotEmpty;
    final row = _focused == null
        ? null
        : view.rows.rows.where((r) => r.message.key == _focused).firstOrNull;
    final focused = switch (_tile) {
      final tile? when row != null && tile < row.album.length =>
        row.album[tile],
      _ => row?.message,
    };
    final isAlbum = row != null && row.album.isNotEmpty && _tile == null;
    // Without a chosen message these are about what somebody else said last.
    final about = focused ?? view.messages.where((m) => !m.isMine).firstOrNull;
    final ownLast = view.messages.where(view.canEdit).firstOrNull;
    final typing = view.isOpen && view.state.isMember
        ? texts.typing(
            view.state.typing,
            isDirect: chat?.isDirect ?? false,
            shared: _sharedNames,
          )
        : null;
    final pins = view.state.pins.length;
    // Another chat has the same name.
    final address = ref.watch(namesakesProvider)[widget.chatId];
    final isInside = _chatIn(ref.read(chatsProvider)) != null;
    VoidCallback? on(
      Message? message,
      bool Function(Message) isPossible,
      void Function(Message) action,
    ) => message == null || !isPossible(message) ? null : () => action(message);
    // Without the field there are no tabs either.
    final canSend = view.state.isMember && view.state.rights.canSend;
    final handlers = <AppAction, VoidCallback?>{
      AppAction.focusComposer: composerFocus.requestFocus,
      AppAction.retryFailed: hasFailed
          ? () => unawaited(_timeline.retryFailed())
          : null,
      AppAction.scrollUp: view.isOpen ? _scroll.pageUp : null,
      AppAction.scrollDown: view.isOpen ? _scroll.pageDown : null,
      AppAction.scrollToTop: view.isOpen ? _scroll.toOldest : null,
      AppAction.toNewest: view.isOpen ? _scroll.toNewest : null,
      AppAction.previousMessage: view.isOpen ? _scroll.focusOlder : null,
      AppAction.nextMessage: view.isOpen ? _scroll.focusNewer : null,
      AppAction.copyMessage: on(
        focused,
        (m) => _hasText(m) || m.content is PlaceContent,
        _copyText,
      ),
      // Never without a chosen message: nothing brings its text back.
      AppAction.takeBackFailed: on(
        focused,
        (m) => hasFailed && TimelineView.failedOf(m).isNotEmpty,
        (m) => unawaited(_timeline.cancelFailed(m)),
      ),
      AppAction.reply: on(about, view.canReply, reply),
      AppAction.replyInThread: on(about, view.canReplyInThread, replyInThread),
      AppAction.nextLane: _laneBeside(1),
      AppAction.previousLane: _laneBeside(-1),
      AppAction.laneMenu: lanes.selected == null || !canSend
          ? null
          : () => openLaneMenu(
              lanes.selected!,
              _tabs.currentState?.placeOf(lanes.selected!.key) ?? fieldPlace(),
            ),
      AppAction.finishLane: lanes.selected?.threadId == null || !canSend
          ? null
          : () => _finishLane(lanes.selected!),
      AppAction.react: on(about, view.canReact, _reactByKey),
      AppAction.editLastMessage: ownLast == null
          ? null
          : () => edit(
              focused != null && view.canEdit(focused) ? focused : ownLast,
            ),
      AppAction.deleteMessage: isAlbum
          ? (row.album.every((m) => m.isMine && view.canDelete(m))
                ? () => row.album.forEach(_delete)
                : null)
          : on(focused, view.canDelete, _delete),
      AppAction.pinMessage: on(focused, view.canPin, _togglePin),
      AppAction.showAnswered: on(
        focused,
        (m) => m.replyTo != null,
        showAnswered,
      ),
      AppAction.messageDetails: on(focused, (_) => true, openDetails),
      AppAction.reportMessage: on(
        focused,
        (m) => view.state.isMember && view.state.canReport(m),
        _report,
      ),
      AppAction.openPins: pins > 0 ? _openPins : null,
      AppAction.attachFiles: canAttach(view)
          ? () => attach(fieldPlace())
          : null,
      AppAction.recordVoiceMessage: canAttach(view) ? _voice.start : null,
      AppAction.shareLocation: canAttach(view) ? _sharePlace : null,
      AppAction.playVoiceMessage: _playByKey(view, focused),
      AppAction.openAttachment: on(focused, _hasFile, openAttachment),
      AppAction.saveAttachment: system.canSave
          ? on(focused, _hasFile, (m) => _handOut(m, WayOut.save))
          : null,
      AppAction.shareAttachment: system.canShare
          ? on(focused, _hasFile, (m) => _handOut(m, WayOut.share))
          : null,
      AppAction.forward: on(focused, _isSticker, _forward),
      AppAction.searchChat: _openFinder,
      AppAction.nextHit: finder?.hasOlder ?? false ? _finder.older : null,
      AppAction.previousHit: finder?.hasNewer ?? false ? _finder.newer : null,
    };
    // The keys mean what lies on top.
    final isCovered = AppStage.isCovered(context);
    final canDrop = canAttach(view) && (!isCovered || isPreviewing);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      canDrop ? drops.take(takeDropped) : drops.leave(takeDropped);
      showWaiting();
    });
    final toast = _toast(texts, view);
    final built = <int, Widget>{};
    return AppActions(
      handlers: isCovered
          ? {for (final action in handlers.keys) action: null}
          : handlers,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            bottom: media.viewInsets.bottom,
            child: ValueListenableBuilder(
              valueListenable: _bottom,
              builder: (_, bottom, _) => _content(
                texts,
                view,
                chat,
                safe,
                ending,
                finder,
                bottom: bottom + 24 + safe.bottom,
                lanes: lanes,
                toast: toast,
                built: built,
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: AppScrollEdge(covered: media.padding.top),
          ),
          // Ends behind the field, so that no letters show below it.
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: AppScrollEdge(
              atTop: false,
              covered: 12 + media.viewInsets.bottom + safe.bottom,
            ),
          ),
          Positioned(
            top: 0,
            left: safe.left,
            right: safe.right,
            child: AppWindowRow(
              padding: EdgeInsetsDirectional.only(
                start: isNarrow ? 10 : 14,
                end: 14,
              ).resolve(Directionality.of(context)),
              child: finder != null
                  ? AppMeasured(
                      onHeight: (height) => setState(() => _bar = height),
                      child: FindBar(
                        focusNode: _findFocus,
                        onClose: _finder.close,
                      ),
                    )
                  : Row(
                      children: [
                        if (isNarrow) ...[
                          const AppGlass(isSolid: true, child: BackCorner()),
                          const SizedBox(width: 8),
                        ],
                        Flexible(
                          child: AppTitlePill(
                            avatar: ChatAvatar(
                              chat: chat,
                              id: widget.chatId,
                              size: space.isTight ? 32 : 42,
                            ),
                            title: chat == null && ending != null
                                ? texts.endedName(ending)
                                : texts.chatName(chat),
                            subtitle: isUnencrypted
                                // The warning never gives way.
                                ? [texts.chatUnencrypted, ?typing].join(' · ')
                                : typing ??
                                      address ??
                                      (chat == null || chat.isDirect
                                          ? null
                                          : texts.members(chat)),
                            warns: isUnencrypted,
                            pressHint: texts.chatOpenDetails,
                            onPressed: isInside
                                ? () => _open(ChatDialog(chatId: widget.chatId))
                                : null,
                          ),
                        ),
                        if (pins > 0) ...[
                          const SizedBox(width: 8),
                          AppCountButton(
                            icon: AppIcons.pin,
                            count: pins,
                            label: texts.pinsCount(pins),
                            shortcut: isTouchPlatform
                                ? const []
                                : shortcutOf(context, AppAction.openPins),
                            onPressed: _openPins,
                          ),
                        ],
                      ],
                    ),
            ),
          ),
          if (isNarrow)
            Positioned(
              top: safe.top + _besideTop(finder),
              left: safe.left + 14,
              right: safe.right + 14,
              child: AppMeasured(
                onHeight: (height) => setState(() => _playing = height),
                child: const PlayingBar(padding: EdgeInsets.only(bottom: 8)),
              ),
            ),
          Positioned(
            left: safe.left + 14,
            right: safe.right + 14,
            bottom: 12 + media.viewInsets.bottom + safe.bottom,
            child: AppMeasured(
              onHeight: (height) => _bottom.value = height,
              child: ComposerArea(
                chatId: widget.chatId,
                ending: ending,
                maxHeight: _roomForField(media, safe, finder),
                controller: _text,
                focusNode: composerFocus,
                voice: _voice,
                canAttach: canAttach(view),
                isTargetLost: _hasBegun && !_isFinding,
                tabsKey: _tabs,
                actions: this,
              ),
            ),
          ),
          Positioned.fill(
            child: ValueListenableBuilder(
              valueListenable: drops,
              builder: (context, isOver, _) => AppDropTarget(
                // Then the preview is the target.
                isVisible: isOver && !isPreviewing,
                text: texts.attachDrop(foreignName(texts.chatName(chat))),
                note: texts.attachDropNote,
                padding: EdgeInsets.fromLTRB(
                  14,
                  safe.top + _headerHeight,
                  14,
                  14 + safe.bottom,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Of the height between what floats at the top and the keyboard, so much
  /// always belongs to the messages.
  static const _shareOfMessages = 0.4;

  double _roomForField(MediaQueryData media, EdgeInsets safe, FinderView? f) {
    final height =
        media.size.height -
        media.viewInsets.bottom -
        safe.top -
        _besideTop(f) -
        _playing;
    return height * (1 - _shareOfMessages) - 12 - safe.bottom;
  }

  /// Where the conversation begins below what floats at the top.
  double _besideTop(FinderView? finder) =>
      finder == null ? _headerHeight : math.max(_headerHeight, _bar + 28);

  /// Called again when only [bottom] has changed. Then the messages in [built]
  /// are the same.
  Widget _content(
    AppLocalizations texts,
    TimelineView view,
    Chat? chat,
    EdgeInsets safe,
    ChatEnding? ending,
    FinderView? finder, {
    required double bottom,
    required LanesView lanes,
    required Widget? toast,
    required Map<int, Widget> built,
  }) {
    final theme = AppTheme.of(context);
    if (!view.isOpen) {
      // The reason stands at the lower edge.
      if (ending != null) return const SizedBox();
      return Center(
        child: view.loadFailure == null
            ? const AppLateSpinner()
            : Padding(
                padding: const EdgeInsets.all(24),
                child: _failure(texts, view.loadFailure!, _timeline.open),
              ),
      );
    }
    final rows = view.rows.rows;
    final ownId = ref.read(accountProvider).identity?.userId;
    if (rows.isEmpty && !view.hasOlder) {
      return Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Text(
                ref.read(keptChatsProvider) == null
                    ? texts.conversationEmpty
                    : texts.olderElsewhere,
                textAlign: TextAlign.center,
                style: theme.text(
                  AppTextSizes.small,
                  color: theme.colors.textMuted,
                ),
              ),
            ),
          ),
          Positioned(
            left: 14,
            right: 14,
            bottom: bottom - 12,
            child: Center(child: toast),
          ),
        ],
      );
    }
    final now = DateTime.now();
    final query = finder?.query;
    final found = query == null || query.isTooShort ? null : query;
    return FocusTraversalGroup(
      child: AppTimelineView(
        controller: _scroll,
        ids: view.rows.keys,
        startAt: _firstNew == null ? null : view.rows.rowOf(_firstNew!),
        notice: toast,
        toNewestLabel: (arrived) =>
            arrived == 0 ? texts.toNewest : texts.arrived(arrived),
        topPadding: safe.top + _besideTop(finder) + _playing,
        bottomPadding: bottom,
        // After a failure only the button tries again.
        onAtNewest: (isAtNewest) {
          _isAtNewest = isAtNewest;
          _checkRead();
        },
        onFocus: (id) => setState(() {
          _focused = id;
          _tile = null;
        }),
        onSideways: (key, by) {
          final playing = ref.read(playingProvider);
          final row = view.rows.rows
              .where((r) => r.message.key == key)
              .firstOrNull;
          if (row != null &&
              isAudible(row.message) &&
              (playing.now?.key == key || playing.places.containsKey(key))) {
            ref.read(playingProvider.notifier).stepBy(row.message, by);
            return true;
          }
          final count = row?.album.length;
          if (count == null || count == 0) return false;
          final at = _tile;
          setState(
            () => _tile = at == null
                ? (by > 0 ? 0 : count - 1)
                : (at + by).clamp(0, count - 1),
          );
          return true;
        },
        onActivate: (key, item) {
          final row = view.rows.rows
              .where((r) => r.message.key == key)
              .firstOrNull;
          final place = AppBubble.placeBelow(item);
          if (row == null || place == null) return;
          final tile = _tile;
          tile != null && tile < row.album.length
              ? openMenu(row.album[tile], place, one: true)
              : openMenu(row.message, place);
        },
        onLeave: composerFocus.requestFocus,
        onNearTop:
            view.hasOlder && !view.isLoadingOlder && view.loadFailure == null
            ? () => scheduleMicrotask(_timeline.loadOlder)
            : null,
        header: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: Center(
            child: view.loadFailure != null
                ? _failure(texts, view.loadFailure!, _timeline.loadOlder)
                : view.isLoadingOlder
                ? Semantics(
                    label: texts.loadingOlder,
                    child: const AppSpinner(),
                  )
                // The device deletes them, and somebody may look for them.
                : !view.hasOlder && ref.read(keptChatsProvider) != null
                ? Text(
                    texts.olderElsewhere,
                    textAlign: TextAlign.center,
                    style: theme.text(
                      AppTextSizes.small,
                      color: theme.colors.textMuted,
                    ),
                  )
                : const SizedBox(height: 20),
          ),
        ),
        itemBuilder: (context, i) {
          if (built[i] case final same?) return same;
          final row = rows[i];
          final message = row.message;
          return built[i] = MessageView(
            chatId: widget.chatId,
            row: row,
            gone: view.gone,
            chosen: _tile == null || row.message.key != _focused
                ? null
                : row.album.elementAtOrNull(_tile!)?.key,
            startsNew: _firstNew != null && row.contains(_firstNew),
            endsBlock:
                i > 0 && _firstNew != null && rows[i - 1].contains(_firstNew),
            now: now,
            chat: chat,
            ownId: ownId,
            sharedNames: _sharedNames,
            isMember: view.state.isMember,
            canReply: view.canReply(message),
            canStartThread:
                message.threadId == null && view.canReplyInThread(message),
            lane: laneOf(
              context,
              lanes,
              message,
              onPressed: (threadId) => unawaited(_show(threadId)),
            ),
            canReact: view.canReact(message),
            found: found,
            isCurrentHit:
                found != null &&
                _focused == null &&
                row.messages.any((m) => m.id == finder!.id),
            arriving: row.contains(_arriving?.key) ? _arriving!.symbol : null,
            actions: this,
          );
        },
      ),
    );
  }

  Widget? _toast(AppLocalizations texts, TimelineView view) {
    // The key belongs to what can be seen: it ends with the toast.
    Widget undoable(String key, String text, VoidCallback undo) => AppActions(
      key: ValueKey(key),
      handlers: {AppAction.undo: undo},
      child: AppToast(
        text: text,
        actionLabel: texts.undo,
        shortcut: isTouchPlatform
            ? const []
            : shortcutOf(context, AppAction.undo),
        onAction: undo,
      ),
    );
    final said = _said;
    if (said?.undo case final undo?) return undoable('said', said!.text, undo);
    final hasVoice = ref.watch(
      recordingProvider.select((v) => v.discarded?.chatId == widget.chatId),
    );
    if (hasVoice) {
      return undoable('voice', texts.voiceDiscarded, _voice.bringBack);
    }
    if (_timeline.undoable case final count when count > 0) {
      return undoable('undo', texts.deleteDone(count), _timeline.undoDeletion);
    }
    if (said == null) {
      // The list, which says it otherwise, is behind this.
      return AppSplit.isNarrow(context) && ref.watch(chatToastProvider) != null
          ? const ChatToastView()
          : null;
    }
    return AppToast(
      key: ValueKey(said),
      text: said.text,
      isBusy: said.isSearch,
      actionLabel: said.isSearch
          ? texts.searchStop
          : said.way?.label ?? texts.close,
      onAction: said.isSearch
          ? _timeline.stopSearch
          : said.way?.go ?? () => say(null),
    );
  }

  @override
  void say(
    String? text, {
    bool isSearch = false,
    VoidCallback? undo,
    bool isFragile = true,
    ({String label, VoidCallback go})? way,
  }) {
    _saying?.cancel();
    if (text != null && !isSearch) {
      _saying = Timer(AppDurations.undo, () => say(null));
    }
    setState(
      () => _said = text == null
          ? null
          : (
              text: text,
              isSearch: isSearch,
              undo: undo,
              isFragile: isFragile,
              way: way,
            ),
    );
  }

  // What can be done with a message.

  static bool _hasText(Message message) =>
      _words(message.content)?.isNotEmpty ?? false;

  static bool _isSticker(Message message) => message.content is StickerContent;

  static bool _hasFile(Message message) => message.content is AttachmentContent;

  /// Of a place these are its numbers, without the words of the sender.
  void _copyText(Message message) {
    final text = switch (message.content) {
      PlaceContent(:final point) => point.coordinates,
      final content => _words(content),
    };
    if (text != null) _copy(text);
  }

  void _copy(String text) =>
      unawaited(Clipboard.setData(ClipboardData(text: text)));

  @override
  void openLink(Uri address) {
    final link = ref.read(accountProvider).directory.readLink('$address');
    if (link != null) {
      return unawaited(openMatrixLink(context, ref, link));
    }
    if (address.isScheme('matrix')) {
      return say(AppLocalizations.of(context).linkBroken);
    }
    _open(LinkDialog(address: address));
  }

  @override
  void openPlace(PlaceContent place) {
    final texts = AppLocalizations.of(context);
    final (:address, :map) = mapOf(place.point);
    _open(
      LinkDialog(
        address: address,
        title: texts.placeOpen,
        text: texts.placeOpenText(Brand.shortName, map ?? texts.placeMapApp),
      ),
    );
  }

  /// What somebody reads stays where it is, from its upper edge on. At the
  /// newest message the view follows by itself.
  void _holdPlace() =>
      _scroll.hold(part: (row) => row.findRenderObject() as RenderBox?);

  /// The result of a poll comes at any time, and with it a line more.
  void _holdForPolls(TimelineView last, TimelineView next) {
    if (_isAtNewest || identical(last.messages, next.messages)) return;
    for (final message in next.messages) {
      if (message.content case final PollContent now
          when _scroll.contextOf(_rowOf(message.key)) != null) {
        final before = last.find(message.key)?.content;
        if (before is PollContent && changesHeight(before, now)) {
          return _holdPlace();
        }
      }
    }
  }

  @override
  void showPoll(String pollId) => unawaited(_show(pollId));

  String _linkLabel(AppLocalizations texts, Uri address) {
    final link = ref.read(accountProvider).directory.readLink('$address');
    return link != null
        ? texts.linkGoal(link)
        : texts.linkMenu(foreignName(address.host));
  }

  /// The message that the keyboard is at, otherwise what plays or was paused,
  /// otherwise the last voice message.
  VoidCallback? _playByKey(TimelineView view, Message? focused) {
    final playing = ref.read(playingProvider.notifier);
    final isPlaying = ref.watch(playingProvider.select((v) => v.now != null));
    if (focused == null && isPlaying) {
      return () => unawaited(playing.toggleNow());
    }
    final message = focused ?? view.messages.where(isVoice).firstOrNull;
    return message == null || !isAudible(message)
        ? null
        : () => unawaited(playing.toggle(widget.chatId, message));
  }

  // Files and places.

  @override
  void openAttachMenu(Rect place) => openSources(
    place,
    others: [
      AppContextMenuEntry(
        AppLocalizations.of(context).placeOther,
        AppIcons.place,
        _sharePlace,
      ),
    ],
  );

  void _sharePlace() => _open(
    PlaceDialog(
      chatId: widget.chatId,
      to: chatName,
      onStored: () {
        if (mounted) onStored();
      },
    ),
  );

  void _forward(Message message) => _open(
    ForwardDialog(
      chatId: widget.chatId,
      messageKey: message.key,
      onSent: (chat) {
        if (!mounted) return;
        if (chat.id == widget.chatId) return onStored();
        final texts = AppLocalizations.of(context);
        say(
          texts.forwardDone(foreignName(texts.chatName(chat))),
          way: (
            label: texts.forwardShow,
            go: () => ref.read(openChatProvider.notifier).open(chat.id),
          ),
        );
      },
    ),
  );

  /// Plays a sticker that can move, or stops it.
  AppContextMenuEntry? _playSticker(Message message) {
    final motion = stickerMotionProvider((
      chatId: widget.chatId,
      messageKey: message.key,
    ));
    // Nobody shows it now.
    if (!_isSticker(message) || !ref.exists(motion)) return null;
    final now = ref.read(motion);
    if (!now.isMoving) return null;
    final plays = now.plays(reduceMotion: AppTheme.of(context).reduceMotion);
    final texts = AppLocalizations.of(context);
    return AppContextMenuEntry(
      plays ? texts.stickerStop : texts.stickerPlay,
      plays ? AppIcons.pause : AppIcons.play,
      () {
        if (ref.exists(motion)) {
          ref.read(motion.notifier).toggle(isPlaying: plays);
        }
      },
    );
  }

  /// One that does not come by itself, for whoever has no mouse.
  AppContextMenuEntry? _loadSticker(Message message) {
    final provider = attachmentStatusProvider((
      chatId: widget.chatId,
      messageKey: message.key,
      part: AttachmentPart.full,
    ));
    if (!_isSticker(message) || !ref.exists(provider)) return null;
    final now = ref.read(provider);
    if (now == null || now.file != null || now.progress != null) return null;
    return AppContextMenuEntry(
      AppLocalizations.of(context).attachmentLoad,
      AppIcons.save,
      () {
        if (ref.exists(provider)) {
          unawaited(ref.read(provider.notifier).load());
        }
      },
    );
  }

  @override
  void openAttachment(Message message) {
    if (isVisual(message)) {
      return unawaited(
        showAppViewer(
          context,
          builder: (_) => PictureViewer(
            chatId: widget.chatId,
            messageKey: message.key,
            onReply: (m) {
              if (mounted) reply(m);
            },
          ),
        ),
      );
    }
    _open(AttachmentDialog(chatId: widget.chatId, messageKey: message.key));
  }

  void _handOut(Message message, WayOut way) {
    // What needs a warning or a word about it has its dialog.
    if (!isVisual(message) && !isAudible(message)) {
      return openAttachment(message);
    }
    final item = _scroll.contextOf(_rowOf(message.key));
    unawaited(
      handOut(
        ref,
        AppLocalizations.of(context),
        chatId: widget.chatId,
        message: message,
        way: way,
        from: item == null ? null : AppBubble.placeBelow(item),
      ).then((result) {
        if (!mounted) return;
        if (result.needsWarning) return explainAttachment(message);
        if (result.said != null) say(result.said);
      }),
    );
  }

  @override
  void keepAttachment(Message message) => _handOut(message, keepingOn(system));

  @override
  void explainAttachment(Message message) =>
      _open(AttachmentDialog(chatId: widget.chatId, messageKey: message.key));

  /// Back into the preview, where a smaller size can be chosen. The refused
  /// ones go once the others are stored.
  @override
  void sendSmaller(List<Message> messages) => unawaited(_sendSmaller(messages));

  Future<void> _sendSmaller(List<Message> messages) async {
    final userId = ref.read(userIdProvider);
    if (userId == null || isPreviewing) return;
    final files = <ChosenFile>[];
    var longest = 0;
    for (final message in messages) {
      final content = message.content as AttachmentContent;
      final provider = attachmentStatusProvider((
        chatId: widget.chatId,
        messageKey: message.key,
        part: AttachmentPart.full,
      ));
      // Kept while it is read.
      final watch = ref.listenManual(provider, (_, _) {});
      try {
        final file = await ref.read(provider.notifier).load();
        if (file == null) continue;
        files.add(ChosenFile.ofBytes(content.name, await file.readAll()));
        longest = math.max(
          longest,
          math.max(content.width ?? 0, content.height ?? 0),
        );
      } on AccountException {
        continue;
      } finally {
        watch.close();
      }
    }
    if (!mounted) return;
    if (files.length < messages.length) {
      return say(AppLocalizations.of(context).problemDevice);
    }
    waitingFiles.change(
      ChosenFiles(
        userId: userId,
        chatId: widget.chatId,
        files: List.unmodifiable(files),
        size: PictureSize.normal.isSmallerThan(longest)
            ? PictureSize.normal
            : PictureSize.small,
        insteadOf: (
          messageIds: [for (final m in messages) m.id],
          caption: _words(messages.first.content) ?? '',
          target: SendTarget(
            replyTo: messages.first.replyTo?.id,
            threadId: messages.first.threadId,
          ),
        ),
      ),
    );
  }

  /// The row in which a message stands: several pictures can share one.
  String _rowOf(String key) =>
      ref.read(timelineProvider(widget.chatId)).rows.rowOf(key);

  void _open(Widget dialog) => unawaited(
    showAppDialog<void>(
      context,
      closeLabel: AppLocalizations.of(context).close,
      builder: (_) => dialog,
    ),
  );

  /// Whoever sends something has read the chat, and looks at what was sent.
  @override
  void onStored() {
    ref.read(heldUnreadProvider.notifier).release(widget.chatId);
    // Going back would bring the text back that was just sent.
    onTyped();
    setState(() => _firstNew = null);
    _scroll.toNewest();
  }

  @override
  void openDetails(Message message) => _open(
    MessageDetailsDialog(chatId: widget.chatId, messageKey: message.key),
  );

  void _openPins() =>
      _open(PinsDialog(chatId: widget.chatId, onShow: (id) => _show(id)));

  @override
  void reply(Message message) {
    var isInLane = true;
    _keepChange(() => isInLane = _lanes.reply(message));
    if (!isInLane) say(AppLocalizations.of(context).threadPlainReply);
    composerFocus.requestFocus();
  }

  // Lanes.

  @override
  void replyInThread(Message message) {
    _choose(message.threadId ?? message.id);
    composerFocus.requestFocus();
  }

  @override
  void chooseLane(LaneTab tab) {
    _choose(tab.threadId);
    // On a phone the keyboard stays as it is.
    if (!isTouchPlatform) composerFocus.requestFocus();
  }

  /// An edit belongs to its message, so it ends. What was changed can be brought
  /// back for a moment, and what waited behind it comes along.
  void _choose(String? threadId) {
    var isInLane = true;
    void choose() => isInLane = _lanes.choose(threadId);
    drafts.targetOf(widget.chatId)?.use == DraftUse.edit
        ? _keepChange(() {
            drafts.clearTarget(widget.chatId);
            choose();
          })
        : choose();
    if (!isInLane) say(AppLocalizations.of(context).threadPlainReply);
  }

  VoidCallback? _laneBeside(int by) {
    final tab = _lanes.besides(by);
    return tab == null ? null : () => chooseLane(tab);
  }

  @override
  void openLaneMenu(LaneTab tab, Rect place) {
    final texts = AppLocalizations.of(context);
    final lanes = ref.read(lanesProvider(widget.chatId));
    unawaited(
      showAppContextMenu(
        context,
        place: place,
        label: tab.threadId == null
            ? texts.laneMain
            : '${texts.actionLaneMenu}: '
                  '${texts.laneTitle(context, lanes, tab.threadId)}',
        closeLabel: texts.close,
        entries: [
          if (tab.lane != lanes.selected?.lane)
            AppContextMenuEntry(
              texts.laneWrite,
              AppIcons.edit,
              () => chooseLane(tab),
            ),
          if (tab.threadId case final threadId?) ...[
            AppContextMenuEntry(
              texts.laneToFirst,
              AppIcons.above,
              () => unawaited(_show(threadId)),
            ),
            AppContextMenuEntry(
              texts.actionFinishLane,
              AppIcons.check,
              () => _finishLane(tab),
            ),
          ] else
            AppContextMenuEntry(
              texts.toNewest,
              AppIcons.below,
              _scroll.toNewest,
            ),
        ],
      ),
    );
  }

  @override
  void openOtherLanes(List<LaneTab> tabs, Rect place) {
    final texts = AppLocalizations.of(context);
    final lanes = ref.read(lanesProvider(widget.chatId));
    unawaited(
      showAppContextMenu(
        context,
        place: place,
        label: texts.laneMore(tabs.length),
        closeLabel: texts.close,
        entries: [
          // What is new comes first, then what began last.
          for (final tab in [
            ...tabs.reversed.where((tab) => tab.unread > 0),
            ...tabs.reversed.where((tab) => tab.unread == 0),
          ])
            AppContextMenuEntry(
              texts.laneSpoken(context, lanes, tab),
              AppIcons.thread,
              () => chooseLane(tab),
            ),
        ],
      ),
    );
  }

  void _finishLane(LaneTab tab) {
    final texts = AppLocalizations.of(context);
    say(switch (_lanes.finish(tab)) {
      LaneEnd.done => texts.laneFinished,
      LaneEnd.later => texts.laneFinishLater,
      LaneEnd.isInUse => texts.laneInUse,
    });
  }

  /// Whoever does not see the tabs hears where the field writes to now.
  void _sayLane(LanesView last, LanesView next) {
    // Tabs that come or go do not change it.
    if (last.choice == next.choice) return;
    final texts = AppLocalizations.of(context);
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        next.selected == null ? texts.laneMainField : texts.fieldLabel(next),
        Directionality.of(context),
      ),
    );
  }

  /// [action] takes the text of an edit out of the field. If something was
  /// changed in it, that can be brought back for a moment.
  void _keepChange(VoidCallback action) {
    final target = drafts.targetOf(widget.chatId);
    final message = ref
        .read(timelineProvider(widget.chatId))
        .find(target?.messageId);
    final original = _words(message?.content);
    final comeBack =
        original != null && drafts.hasChange(widget.chatId, original)
        ? drafts.remember(widget.chatId)
        : null;
    action();
    if (comeBack == null) return;
    say(
      AppLocalizations.of(context).editDropped,
      undo: () {
        say(null);
        comeBack();
        composerFocus.requestFocus();
      },
    );
  }

  @override
  void clearTarget() => _keepChange(() => drafts.clearTarget(widget.chatId));

  @override
  void showMessage(Message message) => _scroll.show(_rowOf(message.key));

  /// What is typed now would be lost by going back.
  @override
  void onTyped() {
    if (_said?.undo != null && _said!.isFragile) say(null);
  }

  /// What an edit changes. Of an attachment that is what was written about it.
  static String? _words(MessageContent? content) => switch (content) {
    TextContent(:final text) => text,
    AttachmentContent(:final caption) => caption,
    _ => null,
  };

  @override
  void edit(Message message) {
    if (_words(message.content) case final text?) {
      // What was refused is not lost.
      final failed = message.pending
          .where((c) => c.kind == ChangeKind.edit)
          .lastOrNull;
      // The same one again: what was typed goes on.
      if (drafts.targetOf(widget.chatId) !=
          (use: DraftUse.edit, messageId: message.id)) {
        _keepChange(
          () => drafts.edit(widget.chatId, message.id, failed?.text ?? text),
        );
      }
      composerFocus.requestFocus();
    }
  }

  void _togglePin(Message message) {
    final view = ref.read(timelineProvider(widget.chatId));
    unawaited(
      view.isPinned(message)
          ? _timeline.unpin(message.id)
          : _timeline.pin(message.id),
    );
  }

  /// An own one goes at once and can be brought back for a moment. For one of
  /// somebody else there is a question first.
  void _delete(Message message) {
    if (message.isMine) return unawaited(_timeline.delete(message));
    final texts = AppLocalizations.of(context);
    _open(
      ReasonDialog.delete(
        chatId: widget.chatId,
        messageId: message.id,
        name: texts.sender(message),
      ),
    );
  }

  void _report(Message message) {
    final texts = AppLocalizations.of(context);
    _open(
      ReasonDialog.report(
        chatId: widget.chatId,
        messageId: message.id,
        onDone: () {
          if (mounted) say(texts.reportDone);
        },
      ),
    );
  }

  @override
  void retry(String id) => unawaited(_timeline.retry(id));

  @override
  void takeBack(String id) => unawaited(_timeline.cancel(id));

  @override
  void showAnswered(Message message) {
    final texts = AppLocalizations.of(context);
    message.replyTo?.state == ReferenceState.missing
        ? say(texts.jumpMissing)
        : unawaited(_show(message.replyTo!.id));
  }

  /// To the message of a link that led here.
  void _jump() {
    if (!mounted || !ref.read(timelineProvider(widget.chatId)).isOpen) return;
    final id = ref.read(jumpProvider.notifier).take(widget.chatId);
    if (id != null) unawaited(_show(id));
  }

  void _openFinder() {
    _finder.open(widget.chatId);
    takeTextField(_findFocus);
  }

  /// The view stays where it is, whoever closed the search.
  void _onFinder(FinderView? last, FinderView? next) {
    final isClosed = last?.chatId == widget.chatId && next == null;
    if (!isClosed || isTouchPlatform) return;
    if (ref.read(openChatProvider) == widget.chatId) {
      composerFocus.requestFocus();
    }
  }

  /// At the last hit the bar grows, and the hit may not lie below it.
  static Future<void> _barSettles() async {
    for (var i = 0; i < 2; i++) {
      WidgetsBinding.instance.scheduleFrame();
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  /// To a hit of the search in this chat. The keyboard stays in its field.
  Future<void> _showHit(FinderGoal goal) async {
    if (ref.read(chatFinderProvider)?.chatId != widget.chatId) return;
    if (goal.byHand) return _show(goal.id, isHit: true);
    Message? find() => ref.read(timelineProvider(widget.chatId)).find(goal.id);
    if (find() == null) {
      // Only what this device has: nobody asked for more yet.
      final result = await _timeline.search(goal.id, pages: 0);
      if (!mounted) return;
      if (result == Search.missing) return _finder.skip(goal.id);
      if (result == Search.tooFar) return _finder.setFar(goal.id);
      if (result != Search.found) return;
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
    }
    final key = find()?.key;
    if (key == null) return;
    await _barSettles();
    if (mounted && ref.read(chatFinderProvider)?.id == goal.id) {
      _scroll.show(key);
    }
  }

  /// Goes to a message, however far away it is.
  Future<void> _show(String id, {bool isHit = false}) async {
    final texts = AppLocalizations.of(context);
    Message? find() => ref.read(timelineProvider(widget.chatId)).find(id);
    if (find() == null) {
      say(texts.searching, isSearch: true);
      final result = await _timeline.search(id);
      if (!mounted) return;
      say(switch (result) {
        Search.missing || Search.tooFar => texts.jumpMissing,
        Search.failed => texts.jumpFailed,
        Search.found || Search.stopped => null,
      });
      if (isHit && result == Search.missing) _finder.skip(id);
      if (result != Search.found) return;
      // The view has to know the new messages first.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
    }
    final key = find()?.key;
    if (isHit) await _barSettles();
    if (mounted && key != null) {
      _scroll.show(_rowOf(key), takesFocus: !isHit && !isTouchPlatform);
    }
  }

  AppReactionChoice? _reactionsTo(Message message) {
    final view = ref.read(timelineProvider(widget.chatId));
    if (!view.canReact(message)) return null;
    final texts = AppLocalizations.of(context);
    return AppReactionChoice(
      symbols: quickReactions,
      chosen: {
        for (final reaction in message.reactions)
          if (reaction.isMine) reaction.symbol,
      },
      label: texts.actionReact,
      moreLabel: texts.reactMore,
      onSymbol: (symbol, from) => toggleReaction(message, symbol, from: from),
      onMore: (place) => unawaited(
        showAppEmojiPicker(
          context,
          place: place,
          groups: loadEmoji(texts),
          recent: ref.read(recentEmojiProvider).all,
          texts: (
            title: texts.emojiTitle,
            search: texts.emojiSearch,
            clear: texts.searchClear,
            recent: texts.emojiRecent,
            nothing: texts.emojiNothing,
            failed: texts.emojiFailed,
            close: texts.close,
          ),
          note: texts.emojiNote,
          onSymbol: (symbol, from) =>
              toggleReaction(message, symbol, from: from),
        ),
      ),
    );
  }

  void _reactByKey(Message message) {
    final item = _scroll.contextOf(_rowOf(message.key));
    final place = item == null ? null : AppBubble.placeBelow(item);
    if (place != null) return openReactions(message, place);
    // It is not on the screen.
    _scroll.show(_rowOf(message.key));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final item = mounted ? _scroll.contextOf(_rowOf(message.key)) : null;
      final place = item == null ? null : AppBubble.placeBelow(item);
      if (place != null) openReactions(message, place);
    });
  }

  @override
  void openReactions(Message message, Rect place) => unawaited(
    showAppMessageMenu(
      context,
      place: place,
      atEnd: message.isMine,
      reactions: _reactionsTo(message),
      closeLabel: AppLocalizations.of(context).close,
    ),
  );

  @override
  void toggleReaction(Message message, String symbol, {Rect? from}) =>
      unawaited(_toggleReaction(message, symbol, from));

  Future<void> _toggleReaction(
    Message message,
    String symbol,
    Rect? from,
  ) async {
    if (!mounted) return;
    // It may have changed since the menu was opened.
    final now = ref.read(timelineProvider(widget.chatId)).find(message.key);
    if (now == null) return;
    if (now.reactions.any((r) => r.symbol == symbol && r.isMine)) {
      await _timeline.takeBackReaction(now.id, symbol);
      return;
    }
    ref.read(recentEmojiProvider).add(symbol);
    if (from == null) {
      await _timeline.react(now.id, symbol);
      return;
    }
    final arriving = (key: now.key, symbol: symbol);
    setState(() => _arriving = arriving);
    final isStored = await _timeline.react(now.id, symbol);
    // Until its place is there.
    Rect? to;
    for (var i = 0; isStored && mounted && to == null && i < 5; i++) {
      await WidgetsBinding.instance.endOfFrame;
      final item = mounted ? _scroll.contextOf(_rowOf(now.key)) : null;
      if (item != null && item.mounted) {
        to = AppReactions.placeBelow(item, symbol);
      }
    }
    if (mounted && to != null) {
      await flyEmoji(context, symbol: symbol, from: from, to: to);
    }
    if (mounted && _arriving == arriving) setState(() => _arriving = null);
  }

  bool _isTooLarge(Message message) =>
      ref
          .read(
            attachmentStatusProvider((
              chatId: widget.chatId,
              messageKey: message.key,
              part: AttachmentPart.full,
            )),
          )
          ?.problem ==
      AttachmentProblem.tooLarge;

  @override
  void openMenu(Message message, Rect place, {bool one = false}) {
    final texts = AppLocalizations.of(context);
    final view = ref.read(timelineProvider(widget.chatId));
    final item = _scroll.contextOf(_rowOf(message.key));
    final bubble = item == null ? null : AppBubble.below(item);
    final album = one
        ? const <Message>[]
        : view.rows.rows
                  .where((r) => r.message.key == message.key)
                  .firstOrNull
                  ?.album ??
              const <Message>[];
    if (bubble == null || view.gone.contains(message.id) && album.isEmpty) {
      return;
    }
    final here = [
      for (final m in album)
        if (!view.gone.contains(m.id)) m,
    ];
    final hasFailed =
        view.state.isMember && message.delivery == Delivery.failed;
    AppContextMenuEntry entry(
      String label,
      AppIconData icon,
      void Function(Message) action, {
      bool isDanger = false,
    }) => AppContextMenuEntry(
      label,
      icon,
      () => action(message),
      isDanger: isDanger,
    );
    unawaited(
      showAppMessageMenu(
        context,
        place: place,
        bubble: bubble,
        atEnd: message.isMine,
        reactions: _reactionsTo(message),
        closeLabel: texts.close,
        entries: [
          if (hasFailed) ...[
            if (_isTooLarge(message)) ...[
              if (canBeSmaller(message))
                entry(
                  texts.sendSmaller,
                  AppIcons.send,
                  (m) => sendSmaller([m]),
                ),
            ] else
              entry(texts.retry, AppIcons.send, (m) => retry(m.id)),
            entry(texts.takeBack, AppIcons.close, (m) => takeBack(m.id)),
          ],
          if (view.canReply(message))
            entry(texts.actionReply, AppIcons.reply, reply),
          if (message.threadId == null && view.canReplyInThread(message))
            entry(texts.actionReplyInThread, AppIcons.thread, replyInThread),
          if (_hasText(message))
            entry(texts.copyText, AppIcons.copy, _copyText),
          if (message.content case final PlaceContent place) ...[
            AppContextMenuEntry(
              texts.placeOpen,
              AppIcons.open,
              () => openPlace(place),
            ),
            entry(texts.placeCopy, AppIcons.copy, _copyText),
          ],
          ?_loadSticker(message),
          ?_playSticker(message),
          if (_isSticker(message))
            entry(texts.forward, AppIcons.forward, _forward),
          if (message.content case final PollContent poll
              when canShowResult(
                poll,
                isShown: ref.read(shownResultsProvider).contains(message.key),
              ))
            entry(
              texts.pollShowResult,
              AppIcons.eye,
              (m) => ref.read(shownResultsProvider.notifier).show(m.key),
            ),
          if (message.content case PollEndedContent(
            :final pollId,
            isConfirmed: true,
          ))
            AppContextMenuEntry(
              texts.pollShow,
              AppIcons.rules,
              () => showPoll(pollId),
            ),
          if (_hasFile(message)) ...[
            entry(texts.attachmentOpen, AppIcons.enlarge, openAttachment),
            if (system.canSave && here.length < 2)
              entry(
                texts.exportSaveAs,
                AppIcons.save,
                (m) => _handOut(m, WayOut.save),
              ),
            if (system.canShare && here.length < 2)
              entry(
                texts.exportShare,
                AppIcons.share,
                (m) => _handOut(m, WayOut.share),
              ),
          ],
          if (_words(message.content) case final text?)
            // All of them: a keyboard has no other way to them.
            for (final address in {
              for (final link in linksIn(text)) link.address,
            })
              AppContextMenuEntry(
                _linkLabel(texts, address),
                AppIcons.link,
                () => openLink(address),
              ),
          if (view.canEdit(message))
            entry(texts.menuEditMessage, AppIcons.edit, edit),
          if (view.canPin(message))
            entry(
              view.isPinned(message) ? texts.menuUnpin : texts.menuPin,
              AppIcons.pin,
              _togglePin,
            ),
          entry(texts.menuDetails, AppIcons.info, openDetails),
          // Of an album each picture has its own.
          if (here.length < 2 &&
              view.state.isMember &&
              view.state.canReport(message))
            entry(texts.menuReport, AppIcons.flag, _report),
          if (here.length > 1) ...[
            if (here.every((m) => m.isMine && view.canDelete(m)))
              AppContextMenuEntry(
                texts.menuDeleteAll(here.length),
                AppIcons.trash,
                () => here.forEach(_delete),
                isDanger: true,
              ),
          ] else if (view.canDelete(message) && !hasFailed)
            entry(
              message.isMine ? texts.menuDelete : texts.menuDeleteOther,
              AppIcons.trash,
              _delete,
              isDanger: true,
            ),
        ],
      ),
    );
  }

  Widget _failure(
    AppLocalizations texts,
    AccountFailure failure,
    Future<void> Function() again,
  ) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 420),
    child: AppNotice(
      icon: AppIcon(AppIcons.warning),
      tone: AppNoticeTone.warning,
      text: texts.failure(failure),
      actions: [
        AppButton(label: texts.tryAgain, onPressed: () => unawaited(again())),
      ],
    ),
  );
}
