// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:app_core/app_core.dart';
import 'package:app_matrix/pictures.dart' show PictureSize;
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/chat_actions.dart';
import '../chats/drafts.dart';
import '../chats/emoji.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../identity/identity_providers.dart';
import '../media/attachment_dialog.dart';
import '../media/attachment_status.dart';
import '../media/chosen_files.dart';
import '../media/file_drops.dart';
import '../media/handing_out.dart';
import '../media/paste_files.dart';
import '../media/picture_viewer.dart';
import '../media/playing.dart';
import '../media/recording.dart';
import '../media/send_dialog.dart';
import '../media/sound_views.dart';
import '../media/system_files.dart';
import '../media/voice_field.dart';
import '../people/chat_dialog.dart';
import '../people/matrix_link_dialog.dart';
import '../search/chat_finder.dart';
import '../search/find_bar.dart';
import '../shared/action_button.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';
import '../shared/links.dart';
import '../shared/people_texts.dart';
import 'chat_toast.dart';
import 'identity_dialog.dart';
import 'issue_note.dart';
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
    implements MessageActions {
  static const _headerHeight = 74.0;

  late final Drafts _drafts = ref.read(draftsProvider);
  late final _text = TextEditingController(text: _drafts.of(widget.chatId));
  final _composerFocus = FocusNode();
  final _findFocus = FocusNode();
  late final ChatFinder _finder = ref.read(chatFinderProvider.notifier);
  late final StreamSubscription<FinderGoal> _goals;
  final _scroll = AppTimelineController();
  late final WatchedChat _watched = ref.read(watchedChatProvider.notifier);
  late final StreamSubscription<String> _draftChanges;
  late final AppLifecycleListener _lifecycle;

  /// Height of what floats at the bottom.
  double _bottom = 74;

  /// Height of what plays, on a phone.
  double _playing = 0;

  /// Height of the search at the top, which grows with what it says.
  double _bar = 0;
  bool _isSending = false;

  /// The window or app that somebody works in, not one behind it.
  bool _isInFront = true;
  bool _isAtNewest = false;

  late final WaitingFiles _files = ref.read(waitingFilesProvider);
  late final FileDrops _drops = ref.read(fileDropsProvider);
  late final SystemFiles _system = ref.read(systemFilesProvider);
  bool _isChoosing = false;
  final _voice = VoiceFieldController();

  /// The preview of what was chosen is on the screen.
  bool _isPreviewing = false;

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
    _draftChanges = _drafts.changes.listen(_onDraft);
    _files.addListener(_onFiles);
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
          _composerFocus.requestFocus();
        }
      });
    }
  }

  void _keepDraft() => _drafts.keep(widget.chatId, _text.text);

  @override
  void dispose() {
    final watched = _watched;
    // Nothing may change while widgets go.
    scheduleMicrotask(() => watched.leave(widget.chatId));
    unawaited(_draftChanges.cancel());
    _files.removeListener(_onFiles);
    final drops = _drops;
    final taker = _onDrop;
    scheduleMicrotask(() => drops.leave(taker));
    unawaited(_goals.cancel());
    _saying?.cancel();
    _lifecycle.dispose();
    _text.dispose();
    _composerFocus.dispose();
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
    final text = _drafts.of(chatId);
    if (text != _text.text) {
      _text.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
    setState(() {});
  }

  Future<void> _send() async {
    final view = ref.read(timelineProvider(widget.chatId));
    if (_isSending || !view.canSend) return;
    final isEdit = _drafts.targetOf(widget.chatId)?.use == DraftUse.edit;
    _isSending = true;
    final isStored = await _timeline.send(_text.text);
    _isSending = false;
    if (!mounted || !isStored) return;
    // Whoever answers has read it.
    ref.read(heldUnreadProvider.notifier).release(widget.chatId);
    if (isEdit) return;
    setState(() => _firstNew = null);
    _scroll.toNewest();
  }

  /// Follows what the draft is about, and finds the first new message.
  void _onTimeline(TimelineView view) {
    if (!view.isOpen) return;
    final target = _drafts.targetOf(widget.chatId);
    if (target != null) {
      final message = view.find(target.messageId);
      if (message == null) {
        // From before the app was closed. The search looks only once, and its
        // own first step comes by here again.
        if (!_hasBegun && !_isFinding) unawaited(_findTarget(target));
      } else if (target.use == DraftUse.reply &&
              !view.state.canReply(message) ||
          target.use == DraftUse.edit && !view.state.canEdit(message)) {
        if (view.state.rights.canSend) _drafts.loseTarget(widget.chatId);
      } else if (message.id != target.messageId) {
        _drafts.moveTarget(widget.chatId, message.id);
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

  Future<void> _findTarget(DraftTarget target) async {
    setState(() => _isFinding = true);
    final found = await _timeline.search(
      target.messageId,
      pages: _pagesForDraft,
    );
    if (!mounted) return;
    setState(() => _isFinding = false);
    if (found == Search.missing && _drafts.targetOf(widget.chatId) == target) {
      _drafts.loseTarget(widget.chatId);
      _say(AppLocalizations.of(context).jumpMissing);
    }
  }

  /// The oldest message of somebody else that is not read yet.
  String? _firstUnread(TimelineView view) {
    final unread = _chatIn(ref.read(chatsProvider))?.unread ?? 0;
    if (unread == 0) return null;
    final messages = [...view.messages.where((m) => m.content.isNews)];
    final read = messages.indexWhere((m) => m.id == view.state.readUpTo);
    if (read >= 0) {
      return messages.take(read).where((m) => !m.isMine).lastOrNull?.key;
    }
    // How far it was read is not known here, only how much is new.
    return messages.where((m) => !m.isMine).take(unread).lastOrNull?.key;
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
      if (last?.messages != next.messages || last?.gone != next.gone) {
        _finder.refresh();
      }
    });
    final watched = ref.watch(chatFinderProvider);
    final finder = watched?.chatId == widget.chatId ? watched : null;
    ref
      ..listen(accountStateProvider, (_, _) => _checkRead())
      ..listen(heldUnreadProvider, (_, _) => _checkRead())
      ..listen(jumpProvider, (_, _) => _jump())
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
    final handlers = <AppAction, VoidCallback?>{
      AppAction.focusComposer: _composerFocus.requestFocus,
      AppAction.retryFailed: hasFailed
          ? () => unawaited(_timeline.retryFailed())
          : null,
      AppAction.scrollUp: view.isOpen ? _scroll.pageUp : null,
      AppAction.scrollDown: view.isOpen ? _scroll.pageDown : null,
      AppAction.scrollToTop: view.isOpen ? _scroll.toOldest : null,
      AppAction.toNewest: view.isOpen ? _scroll.toNewest : null,
      AppAction.previousMessage: view.isOpen ? _scroll.focusOlder : null,
      AppAction.nextMessage: view.isOpen ? _scroll.focusNewer : null,
      AppAction.copyMessage: on(focused, _hasText, _copyText),
      // Never without a chosen message: nothing brings its text back.
      AppAction.takeBackFailed: on(
        focused,
        (m) => hasFailed && TimelineView.failedOf(m).isNotEmpty,
        (m) => unawaited(_timeline.cancelFailed(m)),
      ),
      AppAction.reply: on(about, view.canReply, reply),
      AppAction.react: on(about, view.canReact, _reactByKey),
      AppAction.editLastMessage: ownLast == null
          ? null
          : () => _edit(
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
      AppAction.attachFiles: _canAttach(view)
          ? () => _attach(_composerPlace())
          : null,
      AppAction.recordVoiceMessage: _canAttach(view) ? _voice.start : null,
      AppAction.playVoiceMessage: _playByKey(view, focused),
      AppAction.openAttachment: on(focused, _hasFile, openAttachment),
      AppAction.saveAttachment: _system.canSave
          ? on(focused, _hasFile, (m) => _handOut(m, WayOut.save))
          : null,
      AppAction.shareAttachment: _system.canShare
          ? on(focused, _hasFile, (m) => _handOut(m, WayOut.share))
          : null,
      AppAction.searchChat: _openFinder,
      AppAction.nextHit: finder?.hasOlder ?? false ? _finder.older : null,
      AppAction.previousHit: finder?.hasNewer ?? false ? _finder.newer : null,
    };
    // The keys mean what lies on top.
    final isCovered = AppStage.isCovered(context);
    final canDrop = _canAttach(view) && (!isCovered || _isPreviewing);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      canDrop ? _drops.take(_onDrop) : _drops.leave(_onDrop);
      _onFiles();
    });
    return AppActions(
      handlers: isCovered
          ? {for (final action in handlers.keys) action: null}
          : handlers,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            bottom: media.viewInsets.bottom,
            child: _content(texts, view, chat, safe, ending, finder),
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
              onHeight: (height) => setState(() => _bottom = height),
              child: _footer(texts, view, ending, isFinding: finder != null),
            ),
          ),
          Positioned.fill(
            child: ValueListenableBuilder(
              valueListenable: _drops,
              builder: (context, isOver, _) => AppDropTarget(
                // Then the preview is the target.
                isVisible: isOver && !_isPreviewing,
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

  /// Where the conversation begins below what floats at the top.
  double _besideTop(FinderView? finder) =>
      finder == null ? _headerHeight : math.max(_headerHeight, _bar + 28);

  Widget _content(
    AppLocalizations texts,
    TimelineView view,
    Chat? chat,
    EdgeInsets safe,
    ChatEnding? ending,
    FinderView? finder,
  ) {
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
    final bottom = _bottom + 24 + safe.bottom;
    final rows = view.rows.rows;
    final ownId = ref.read(accountProvider).identity?.userId;
    if (rows.isEmpty && !view.hasOlder) {
      return Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: Text(
              texts.conversationEmpty,
              style: theme.text(
                AppTextSizes.small,
                color: theme.colors.textMuted,
              ),
            ),
          ),
          Positioned(
            left: 14,
            right: 14,
            bottom: bottom - 12,
            child: Center(child: _toast(texts, view)),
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
        notice: _toast(texts, view),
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
        onLeave: _composerFocus.requestFocus,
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
                : const SizedBox(height: 20),
          ),
        ),
        itemBuilder: (context, i) {
          final row = rows[i];
          final message = row.message;
          return MessageView(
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
          : said.way?.go ?? () => _say(null),
    );
  }

  void _say(
    String? text, {
    bool isSearch = false,
    VoidCallback? undo,
    bool isFragile = true,
    ({String label, VoidCallback go})? way,
  }) {
    _saying?.cancel();
    if (text != null && !isSearch) {
      _saying = Timer(AppDurations.undo, () => _say(null));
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

  static bool _hasFile(Message message) => message.content is AttachmentContent;

  void _copyText(Message message) {
    if (_words(message.content) case final text?) _copy(text);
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
      return _say(AppLocalizations.of(context).linkBroken);
    }
    _open(LinkDialog(address: address));
  }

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

  // Files.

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
        if (result.said != null) _say(result.said);
      }),
    );
  }

  @override
  void keepAttachment(Message message) => _handOut(message, keepingOn(_system));

  @override
  void explainAttachment(Message message) =>
      _open(AttachmentDialog(chatId: widget.chatId, messageKey: message.key));

  /// Back into the preview, where a smaller size can be chosen. The refused
  /// ones go once the others are stored.
  @override
  void sendSmaller(List<Message> messages) => unawaited(_sendSmaller(messages));

  Future<void> _sendSmaller(List<Message> messages) async {
    final userId = ref.read(userIdProvider);
    if (userId == null || _isPreviewing) return;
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
      return _say(AppLocalizations.of(context).problemDevice);
    }
    _files.change(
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

  /// Not while a sent message is changed: only its words can be.
  bool _canAttach(TimelineView view) =>
      view.canSend && _drafts.targetOf(widget.chatId)?.use != DraftUse.edit;

  /// For the command, which has no button: the start of the field.
  Rect _composerPlace() {
    final box = _composerFocus.context?.findRenderObject();
    return box is RenderBox && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : Rect.zero;
  }

  void _attach(Rect place) {
    final sources = _system.sources;
    if (sources.length == 1) return unawaited(_choose(sources.first));
    final texts = AppLocalizations.of(context);
    unawaited(
      showAppContextMenu(
        context,
        place: place,
        label: texts.attachButton,
        closeLabel: texts.close,
        entries: [
          for (final source in sources)
            AppContextMenuEntry(
              switch (source) {
                FileSource.photos => texts.attachPhotos,
                FileSource.camera => texts.attachCamera,
                FileSource.files => texts.attachFilesEntry,
              },
              switch (source) {
                FileSource.photos => AppIcons.picture,
                FileSource.camera => AppIcons.camera,
                FileSource.files => AppIcons.file,
              },
              () => unawaited(_choose(source)),
            ),
        ],
      ),
    );
  }

  Future<void> _choose(FileSource source) async {
    if (_isChoosing) return;
    _isChoosing = true;
    try {
      // On phones this view is gone until the choice comes back.
      await _take(_system.pick(source));
    } on SourceException catch (problem) {
      if (!mounted) return;
      final texts = AppLocalizations.of(context);
      _say(
        !problem.isRefused
            ? texts.failureUnexpected
            : source == FileSource.camera
            ? texts.attachNoCamera
            : texts.attachNoPhotos,
        way: problem.isRefused && _system.canOpenSettings
            ? (
                label: texts.noticesOpenSettings,
                go: () => unawaited(_system.openSettings()),
              )
            : null,
      );
    } finally {
      _isChoosing = false;
    }
  }

  /// They wait where neither a covered app nor another chat loses them.
  Future<bool> _take(Future<PickedFiles> choice) async {
    final files = _files;
    final userId = ref.read(userIdProvider);
    final chatId = widget.chatId;
    final picked = await choice;
    if (userId == null || picked.isNothing) {
      return false;
    }
    if (picked.files.isEmpty) {
      if (mounted) {
        final texts = AppLocalizations.of(context);
        _say(
          [
            if (picked.folders > 0) texts.attachFolders,
            if (picked.unreadable > 0)
              texts.attachUnreadable(picked.unreadable),
          ].join(' '),
        );
      }
      return true;
    }
    files.put(userId, chatId, picked);
    return true;
  }

  void _onDrop(List<String> paths) =>
      unawaited(_take(_system.readPaths(paths)));

  Future<bool> _paste() async {
    if (!_canAttach(ref.read(timelineProvider(widget.chatId)))) return false;
    return _take(_system.paste(AppLocalizations.of(context).attachmentPicture));
  }

  /// Shows what waits here, whoever chose it and when.
  void _onFiles() {
    if (!mounted || _isPreviewing) return;
    final waiting = _files.of(ref.read(userIdProvider), widget.chatId);
    final view = ref.read(timelineProvider(widget.chatId));
    if (waiting == null || !_canAttach(view)) return;
    _isPreviewing = true;
    unawaited(_preview());
  }

  Future<void> _preview() async {
    // The listener can be called while something is built.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final texts = AppLocalizations.of(context);
    final again = _files.of(ref.read(userIdProvider), widget.chatId)?.insteadOf;
    await showAppDialog<void>(
      context,
      closeLabel: texts.close,
      builder: (_) => SendDialog(
        chatId: widget.chatId,
        to: texts.chatName(_lastChat),
        caption: again?.caption ?? _text.text,
        onCaption: (text) {
          // The draft is about something else then.
          if (again != null) return;
          _drafts.keep(widget.chatId, text);
          _onDraft(widget.chatId);
        },
        onMore: _attach,
        onPaste: _paste,
        onSend: (files, draft) => _sendFiles(files, draft, again),
      ),
    );
    // Not when the app was covered or locked: then this never goes on.
    _isPreviewing = false;
    final rest = _files.value;
    _files.clear();
    if (rest == null || !mounted) return;
    // One touch beside it is no decision to throw all of it away.
    _say(
      texts.sendPutAway(rest.files.length),
      isFragile: false,
      undo: () {
        _say(null);
        _files.change(rest);
      },
    );
  }

  Future<bool> _sendFiles(
    List<NewAttachment> files,
    String draft,
    RefusedFiles? insteadOf,
  ) async {
    final isStored = await _timeline.sendFiles(
      files,
      draft,
      insteadOf: insteadOf,
    );
    if (!mounted || !isStored) return isStored;
    ref.read(heldUnreadProvider.notifier).release(widget.chatId);
    setState(() => _firstNew = null);
    _scroll.toNewest();
    return true;
  }

  void _open(Widget dialog) => unawaited(
    showAppDialog<void>(
      context,
      closeLabel: AppLocalizations.of(context).close,
      builder: (_) => dialog,
    ),
  );

  void _onVoiceSent() {
    ref.read(heldUnreadProvider.notifier).release(widget.chatId);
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
    _keepChange(() => _drafts.reply(widget.chatId, message.id));
    _composerFocus.requestFocus();
  }

  /// [action] takes the text of an edit out of the field. If something was
  /// changed in it, that can be brought back for a moment.
  void _keepChange(VoidCallback action) {
    final target = _drafts.targetOf(widget.chatId);
    final message = ref
        .read(timelineProvider(widget.chatId))
        .find(target?.messageId);
    final original = _words(message?.content);
    final comeBack =
        original != null && _drafts.hasChange(widget.chatId, original)
        ? _drafts.remember(widget.chatId)
        : null;
    action();
    if (comeBack == null) return;
    _say(
      AppLocalizations.of(context).editDropped,
      undo: () {
        _say(null);
        comeBack();
        _composerFocus.requestFocus();
      },
    );
  }

  /// What is typed now would be lost by going back.
  void _onTyped() {
    if (_said?.undo != null && _said!.isFragile) _say(null);
  }

  /// What an edit changes. Of an attachment that is what was written about it.
  static String? _words(MessageContent? content) => switch (content) {
    TextContent(:final text) => text,
    AttachmentContent(:final caption) => caption,
    _ => null,
  };

  void _edit(Message message) {
    if (_words(message.content) case final text?) {
      // What was refused is not lost.
      final failed = message.pending
          .where((c) => c.kind == ChangeKind.edit)
          .lastOrNull;
      // The same one again: what was typed goes on.
      if (_drafts.targetOf(widget.chatId) !=
          (use: DraftUse.edit, messageId: message.id)) {
        _keepChange(
          () => _drafts.edit(widget.chatId, message.id, failed?.text ?? text),
        );
      }
      _composerFocus.requestFocus();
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
          if (mounted) _say(texts.reportDone);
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
        ? _say(texts.jumpMissing)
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
      _composerFocus.requestFocus();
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
      _say(texts.searching, isSearch: true);
      final result = await _timeline.search(id);
      if (!mounted) return;
      _say(switch (result) {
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
          if (_hasText(message))
            entry(texts.copyText, AppIcons.copy, _copyText),
          if (_hasFile(message)) ...[
            entry(texts.attachmentOpen, AppIcons.enlarge, openAttachment),
            if (_system.canSave && here.length < 2)
              entry(
                texts.exportSaveAs,
                AppIcons.save,
                (m) => _handOut(m, WayOut.save),
              ),
            if (_system.canShare && here.length < 2)
              entry(
                texts.exportShare,
                AppIcons.share,
                (m) => _handOut(m, WayOut.share),
              ),
          ],
          if (_words(message.content) case final text?)
            for (final link in linksIn(text).take(3))
              AppContextMenuEntry(
                _linkLabel(texts, link.address),
                AppIcons.link,
                () => openLink(link.address),
              ),
          if (view.canEdit(message))
            entry(texts.menuEditMessage, AppIcons.edit, _edit),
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

  /// Somebody who is out of the chat can still read what is here.
  Widget _ended(AppLocalizations texts, ChatEnding? ending) {
    final reason = texts.said(ending?.reason ?? '');
    final name = ending == null ? '' : texts.personName(ending.by);
    return AppNotice(
      icon: AppIcon(AppIcons.info),
      title: switch (ending?.kind) {
        null => texts.endedLeft,
        EndingKind.banned => texts.endedBanned(name),
        _ => texts.endedRemoved(name),
      },
      text: [
        if (reason.isNotEmpty) texts.endedReason(reason),
        texts.endedReadOnly,
      ].join('\n'),
      actions: [
        AppButton(
          label: texts.endedClose,
          onPressed: () {
            final directory = ref.read(accountProvider).directory;
            if (ending != null) {
              unawaited(
                failureIn(() => directory.dismissEnding(widget.chatId)),
              );
            }
            ref.read(openChatProvider.notifier).open(null);
          },
        ),
      ],
    );
  }

  Future<void> _stopIgnoring(String userId) async {
    final account = ref.read(accountProvider);
    final problem = await problemIn(() => account.stopIgnoring(userId));
    if (problem != null && mounted) {
      _say(AppLocalizations.of(context).problem(problem));
    }
  }

  /// Which message the text is about.
  Widget? _target(AppLocalizations texts, TimelineView view) {
    void sendWithout() {
      _drafts.loseTarget(widget.chatId);
      if (_text.text.trim().isNotEmpty) unawaited(_send());
    }

    final target = _drafts.targetOf(widget.chatId);
    if (target == null) return null;
    final message = view.find(target.messageId);
    final isEdit = target.use == DraftUse.edit;
    final isAway = message == null && _hasBegun && !_isFinding;
    return AppReplyBar(
      key: ValueKey(target),
      icon: isEdit ? AppIcons.edit : AppIcons.reply,
      title: isEdit
          ? texts.editTitle
          : message == null
          ? texts.actionReply
          : message.isMine
          ? texts.replyTitleOwn
          : texts.replyTitle(texts.sender(message)),
      text: isAway
          ? texts.targetFailed
          : message == null
          ? texts.quoteLoading
          : texts.content(message.content).replaceAll(RegExp(r'\s+'), ' '),
      closeLabel: isEdit ? texts.editCancel : texts.replyCancel,
      onClose: () => _keepChange(() => _drafts.clearTarget(widget.chatId)),
      onPressed: message == null
          ? null
          : () => _scroll.show(_rowOf(message.key)),
      actions: [
        if (isAway) ...[
          AppTextLink(
            label: texts.tryAgain,
            onPressed: () => unawaited(_findTarget(target)),
          ),
          if (isEdit)
            // The text stays in the field, below what waited behind it.
            AppTextLink(
              label: texts.editAsNew,
              onPressed: () => _drafts.loseTarget(widget.chatId),
            )
          else if (view.canSend)
            AppTextLink(label: texts.replyWithout, onPressed: sendWithout),
        ],
      ],
    );
  }

  Widget _footer(
    AppLocalizations texts,
    TimelineView view,
    ChatEnding? ending, {
    required bool isFinding,
  }) {
    if (view.isOpen ? !view.state.isMember : ending != null) {
      return _ended(texts, ending);
    }
    final changed = view.changedIdentities.firstOrNull;
    final others = [
      for (final issue in view.issues)
        if (issue.problem != RecipientProblem.identityChanged) issue,
    ];
    final own = ref.read(accountProvider).identity?.userId;
    final target = _drafts.targetOf(widget.chatId);
    final isReady = view.find(target?.messageId) != null;
    final isEdit = target?.use == DraftUse.edit;
    final ownLast = view.messages.where(view.canEdit).firstOrNull;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (changed != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              title: changed.userId == own
                  ? texts.identityOwnTitle
                  : texts.identityTitle(
                      texts.person(changed.name, changed.userId),
                    ),
              text: texts.identityNotice,
              actions: [
                AppButton(
                  label: texts.identityReview,
                  onPressed: changed.userId == own
                      ? ref.read(identityPageProvider.notifier).open
                      : () => _open(
                          IdentityDialog(
                            chatId: widget.chatId,
                            userId: changed.userId,
                          ),
                        ),
                ),
              ],
            ),
          )
        else if (others.isNotEmpty)
          IssueNote(chatId: widget.chatId, issues: others),
        if (view.sendFailure case final failure?)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: texts.failure(failure),
            ),
          ),
        if (_lastChat?.contactId case final id?
            when ref.watch(ignoredProvider).contains(id))
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: AppNotice(
              icon: AppIcon(AppIcons.eyeOff),
              text: texts.ignoreNotice,
              actions: [
                AppButton(
                  label: texts.ignoreEnd,
                  onPressed: () => unawaited(_stopIgnoring(id)),
                ),
              ],
            ),
          ),
        if (view.isOpen && !view.state.rights.canSend)
          AppNotice(icon: AppIcon(AppIcons.info), text: texts.readOnly)
        else ...[
          ?_target(texts, view),
          PasteFiles(
            onPaste: _paste,
            child: VoiceField(
              chatId: widget.chatId,
              controller: _voice,
              canRecord: _canAttach(view),
              isEditing: isEdit,
              onBegin: () => _say(null),
              onSay: (text, {way}) => _say(text, way: way),
              onSent: _onVoiceSent,
              onDone: () {
                if (!isTouchPlatform) _composerFocus.requestFocus();
              },
              builder: (context, voice) => AppComposer(
                voice: voice,
                onAttach: _canAttach(view) ? _attach : null,
                attachLabel: texts.attachButton,
                attachShortcut: isTouchPlatform
                    ? const []
                    : shortcutOf(context, AppAction.attachFiles),
                controller: _text,
                focusNode: _composerFocus,
                label: texts.messageField,
                sendLabel: isEdit ? texts.editSave : texts.send,
                isChanging: isEdit,
                onChanged: (text) {
                  _onTyped();
                  if (!isEdit) _timeline.setTyping(isTyping: text.isNotEmpty);
                },
                onArrowUp: ownLast == null ? null : () => _edit(ownLast),
                onEscape: target == null
                    ? (isFinding ? _finder.close : null)
                    : () =>
                          _keepChange(() => _drafts.clearTarget(widget.chatId)),
                // An answer waits until its message is here.
                onSend: view.canSend && (target == null || isReady)
                    ? () => unawaited(_send())
                    : null,
              ),
            ),
          ),
        ],
      ],
    );
  }
}
