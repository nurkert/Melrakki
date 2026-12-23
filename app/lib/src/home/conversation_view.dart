// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/drafts.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../chats/timeline_rows.dart';
import '../identity/identity_providers.dart';
import '../identity/person_dialog.dart';
import '../shared/action_button.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';
import '../shared/links.dart';
import 'identity_dialog.dart';
import 'issue_note.dart';
import 'link_dialog.dart';

/// One open chat.
class ConversationView extends ConsumerStatefulWidget {
  const ConversationView({super.key, required this.chatId});

  final String chatId;

  @override
  ConsumerState<ConversationView> createState() => _ConversationViewState();
}

class _ConversationViewState extends ConsumerState<ConversationView> {
  static const _headerHeight = 74.0;

  late final Drafts _drafts = ref.read(draftsProvider);
  late final _text = TextEditingController(text: _drafts.of(widget.chatId));
  final _composerFocus = FocusNode();
  final _scroll = AppTimelineController();
  late final WatchedChat _watched = ref.read(watchedChatProvider.notifier);
  late final StreamSubscription<SentDraft> _sent;
  late final AppLifecycleListener _lifecycle;

  /// Height of what floats at the bottom.
  double _bottom = 74;
  bool _isSending = false;

  /// The window or app that somebody works in, not one behind it.
  bool _isInFront = true;
  bool _isAtNewest = false;

  /// Up to where the server was told that this chat is read.
  String? _readUpTo;

  /// The message the keyboard is at.
  String? _focused;

  // Kept while nothing changes, because the view compares lists by identity.
  List<Message>? _messages;
  List<MessageRow> _rows = const [];
  List<String> _ids = const [];

  @override
  void initState() {
    super.initState();
    _text.addListener(_keepDraft);
    _sent = _drafts.sent.listen(_onSent);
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
        if (mounted) _composerFocus.requestFocus();
      });
    }
  }

  void _keepDraft() => _drafts.keep(widget.chatId, _text.text);

  @override
  void dispose() {
    final watched = _watched;
    // Nothing may change while widgets go.
    scheduleMicrotask(() => watched.leave(widget.chatId));
    unawaited(_sent.cancel());
    _lifecycle.dispose();
    _text.dispose();
    _composerFocus.dispose();
    super.dispose();
  }

  /// Read is what somebody can see: the newest message, in the app in front.
  void _checkRead() {
    if (!mounted) return;
    final view = ref.read(timelineProvider(widget.chatId));
    if (!_isInFront || !_isAtNewest || !view.isOpen) {
      return _watched.leave(widget.chatId);
    }
    _watched.watch(widget.chatId);
    final chat = _chatIn(ref.read(chatsProvider));
    final newest = view.messages
        .where((m) => m.delivery == null || m.delivery == Delivery.sent)
        .firstOrNull
        ?.id;
    if (newest == null || newest == _readUpTo || (chat?.unread ?? 0) == 0) {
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

  /// The field is emptied only once the message is stored. It may be another
  /// field than the one it was sent from, after going away and back.
  void _onSent(SentDraft sent) {
    if (sent.chatId != widget.chatId) return;
    final rest = withoutSent(_text.text, sent.text);
    if (rest == _text.text) return;
    _text.value = TextEditingValue(
      text: rest,
      selection: TextSelection.collapsed(offset: rest.length),
    );
  }

  Future<void> _send() async {
    final view = ref.read(timelineProvider(widget.chatId));
    if (_isSending || !view.canSend) return;
    _isSending = true;
    final isStored = await _timeline.send(_text.text);
    _isSending = false;
    if (mounted && isStored) _scroll.toNewest();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final view = ref.watch(timelineProvider(widget.chatId));
    final chat = ref.watch(chatsProvider.select(_chatIn));
    ref.listen(accountStateProvider, (_, _) => _checkRead());
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkRead());
    if (!identical(_messages, view.messages)) {
      _messages = view.messages;
      _rows = timelineRows(view.messages);
      _ids = [for (final m in view.messages) m.id];
    }
    final isNarrow = AppSplit.isNarrow(context);
    final media = MediaQuery.of(context);
    final space = AppWindowSpace.of(context);
    // The title stands beside the controls of the window, not below them.
    final safe = media.padding.copyWith(top: space.top);
    // On its own line the title needs no company from the server's side.
    final isUnencrypted = chat != null && !chat.isEncrypted;
    final person = ref
        .read(accountProvider)
        .ownIdentity
        .personIn(widget.chatId);
    final hasFailed = view.failed.isNotEmpty;
    final focused = view.messages
        .where((m) => m.id == _focused)
        .firstOrNull
        ?.content;
    return AppActions(
      handlers: {
        AppAction.focusComposer: _composerFocus.requestFocus,
        AppAction.retryFailed: hasFailed
            ? () => unawaited(_timeline.retryFailed())
            : null,
        AppAction.scrollUp: view.isOpen ? _scroll.pageUp : null,
        AppAction.scrollDown: view.isOpen ? _scroll.pageDown : null,
        AppAction.toNewest: view.isOpen ? _scroll.toNewest : null,
        AppAction.previousMessage: view.isOpen ? _scroll.focusOlder : null,
        AppAction.nextMessage: view.isOpen ? _scroll.focusNewer : null,
        AppAction.copyMessage: focused is TextContent
            ? () => _copy(focused.text)
            : null,
        AppAction.takeBackFailed: hasFailed
            ? () => unawaited(_timeline.cancelLastFailed())
            : null,
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            bottom: media.viewInsets.bottom,
            child: _content(texts, view, chat, safe),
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
              covered:
                  12 +
                  (media.viewInsets.bottom > 0
                      ? media.viewInsets.bottom
                      : safe.bottom),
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
              child: Row(
                children: [
                  if (isNarrow) ...[
                    AppGlass(
                      child: BackCorner(
                        onPressed: () =>
                            ref.read(openChatProvider.notifier).open(null),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: AppTitlePill(
                      avatar: ChatAvatar(
                        chat: chat,
                        id: widget.chatId,
                        size: space.isTight ? 32 : 42,
                      ),
                      title: texts.chatName(chat),
                      subtitle: isUnencrypted
                          ? texts.chatUnencrypted
                          : chat == null || chat.isDirect
                          ? null
                          : texts.members(chat),
                      warns: isUnencrypted,
                      onPressed: person == null
                          ? null
                          : () =>
                                _openPerson(view, person, texts.chatName(chat)),
                      pressHint: texts.personOpen,
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            left: safe.left + 14,
            right: safe.right + 14,
            bottom:
                12 +
                (media.viewInsets.bottom > 0
                    ? media.viewInsets.bottom
                    : safe.bottom),
            child: _Measured(
              onHeight: (height) => setState(() => _bottom = height),
              child: _footer(texts, view),
            ),
          ),
        ],
      ),
    );
  }

  Widget _content(
    AppLocalizations texts,
    TimelineView view,
    Chat? chat,
    EdgeInsets safe,
  ) {
    final theme = AppTheme.of(context);
    if (!view.isOpen) {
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
    if (_rows.isEmpty && !view.hasOlder) {
      return Center(
        child: Text(
          texts.conversationEmpty,
          style: theme.text(AppTextSizes.small, color: theme.colors.textMuted),
        ),
      );
    }
    final now = DateTime.now();
    final isDirect = chat?.isDirect ?? true;
    return FocusTraversalGroup(
      child: AppTimelineView(
        controller: _scroll,
        ids: _ids,
        toNewestLabel: (arrived) =>
            arrived == 0 ? texts.toNewest : texts.arrived(arrived),
        topPadding: safe.top + _headerHeight,
        bottomPadding: bottom,
        // After a failure only the button tries again.
        onAtNewest: (isAtNewest) {
          _isAtNewest = isAtNewest;
          _checkRead();
        },
        onFocus: (id) => setState(() => _focused = id),
        onActivate: (id, place) {
          final message = view.messages.where((m) => m.id == id).firstOrNull;
          if (message != null) _openMenu(message, place);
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
        itemBuilder: (context, i) => _MessageView(
          row: _rows[i],
          now: now,
          showsSender: !isDirect,
          warnsPlain: chat?.isEncrypted ?? true,
          onRetry: _timeline.retry,
          onTakeBack: _timeline.cancel,
          onLink: _openLink,
          onMenu: _openMenu,
        ),
      ),
    );
  }

  void _copy(String text) =>
      unawaited(Clipboard.setData(ClipboardData(text: text)));

  void _openLink(Uri address) => unawaited(
    showAppDialog<void>(
      context,
      closeLabel: AppLocalizations.of(context).close,
      builder: (_) => LinkDialog(address: address),
    ),
  );

  void _openMenu(Message message, Offset place) {
    final texts = AppLocalizations.of(context);
    final entries = [
      if (message.content case TextContent(:final text)) ...[
        AppMenuEntry(texts.copyText, () => _copy(text)),
        for (final link in linksIn(text).take(3))
          AppMenuEntry(
            texts.linkMenu(foreignName(link.address.host)),
            () => _openLink(link.address),
          ),
      ],
      if (message.delivery == Delivery.failed) ...[
        AppMenuEntry(texts.retry, () => _timeline.retry(message.id)),
        AppMenuEntry(texts.takeBack, () => _timeline.cancel(message.id)),
      ],
    ];
    if (entries.isEmpty) return;
    unawaited(
      showAppMenu(
        context,
        position: place,
        entries: entries,
        closeLabel: texts.close,
      ),
    );
  }

  void _openIdentity(String userId) => unawaited(
    showAppDialog<void>(
      context,
      closeLabel: AppLocalizations.of(context).close,
      builder: (_) => IdentityDialog(chatId: widget.chatId, userId: userId),
    ),
  );

  /// A new identity has to be accepted before it can be compared.
  void _openPerson(TimelineView view, PersonIdentity person, String name) {
    if (view.changedIdentities.any((i) => i.userId == person.userId)) {
      return _openIdentity(person.userId);
    }
    unawaited(
      showAppDialog<void>(
        context,
        closeLabel: AppLocalizations.of(context).close,
        builder: (_) =>
            PersonDialog(chatId: widget.chatId, name: foreignName(name)),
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

  Widget _footer(AppLocalizations texts, TimelineView view) {
    final changed = view.changedIdentities.firstOrNull;
    final others = [
      for (final issue in view.issues)
        if (issue.problem != RecipientProblem.identityChanged) issue,
    ];
    final own = ref.read(accountProvider).identity?.userId;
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
                      : () => _openIdentity(changed.userId),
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
        AppComposer(
          controller: _text,
          focusNode: _composerFocus,
          label: texts.messageField,
          sendLabel: texts.send,
          onSend: view.canSend ? () => unawaited(_send()) : null,
        ),
      ],
    );
  }
}

class _MessageView extends StatelessWidget {
  const _MessageView({
    required this.row,
    required this.now,
    required this.showsSender,
    required this.warnsPlain,
    required this.onRetry,
    required this.onTakeBack,
    required this.onLink,
    required this.onMenu,
  });

  final MessageRow row;
  final DateTime now;
  final bool showsSender;

  /// In a chat without encryption the header says it once for all.
  final bool warnsPlain;
  final ValueChanged<String> onRetry;
  final ValueChanged<String> onTakeBack;
  final ValueChanged<Uri> onLink;
  final void Function(Message message, Offset place) onMenu;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final message = row.message;
    final isMine = message.delivery != null;
    final isText = message.content is TextContent;
    final failed = message.delivery == Delivery.failed;
    final pending = message.delivery == Delivery.sending;
    final time = texts.clock(context, message.time);
    // A text that is deleted or locked already says what is wrong with it.
    final doubt = !isText
        ? null
        : switch (message.protection) {
            Protection.none when warnsPlain => texts.messageUnencrypted,
            Protection.unconfirmed when !isMine => texts.messageUnconfirmed,
            _ => null,
          };
    // The server could have put it there, so nobody vouches for the sender.
    final origin = isText && message.protection == Protection.restored
        ? texts.messageRestored
        : null;
    final state = failed
        ? texts.sendFailed
        : pending
        ? texts.sending
        : null;
    final text = texts.content(message.content);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        row.isFirst ? theme.space(12) : 3,
        20,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (row.startsDay) AppDayLabel(texts.day(message.time, now)),
          AppBubble(
            text: text,
            isMine: isMine,
            isQuiet: !isText,
            isLast: row.isLast,
            isPending: pending,
            isFocused: AppTimelineView.isFocused(context),
            links: [
              if (isText)
                for (final link in linksIn(text))
                  AppBubbleLink(
                    link.start,
                    link.end,
                    () => onLink(link.address),
                  ),
            ],
            onMenu: isText || failed ? (place) => onMenu(message, place) : null,
            menuHint: texts.messageMenu,
            sender: showsSender && !isMine && row.isFirst
                ? texts.sender(message)
                : null,
            semanticLabel: [
              texts.messageSpoken(
                isMine ? texts.you : texts.sender(message),
                time,
                text,
              ),
              ?state,
              ?doubt,
              ?origin,
            ].join('. '),
            footer: row.isLast
                ? AppMessageNote(
                    text: [state ?? time, ?doubt, ?origin].join(' · '),
                    icon: failed || doubt != null
                        ? AppIcons.warning
                        : pending
                        ? AppIcons.clock
                        : null,
                    warns: failed || doubt != null,
                    atEnd: isMine,
                    actions: [
                      if (failed) ...[
                        AppTextLink(
                          label: texts.retry,
                          onPressed: () => onRetry(message.id),
                        ),
                        AppTextLink(
                          label: texts.takeBack,
                          onPressed: () => onTakeBack(message.id),
                        ),
                      ],
                    ],
                  )
                : null,
          ),
        ],
      ),
    );
  }
}

/// Reports the height of [child] when it changes.
class _Measured extends StatefulWidget {
  const _Measured({required this.onHeight, required this.child});

  final ValueChanged<double> onHeight;
  final Widget child;

  @override
  State<_Measured> createState() => _MeasuredState();
}

class _MeasuredState extends State<_Measured> {
  double _height = 0;

  void _measure() {
    if (!mounted) return;
    final height = context.size?.height ?? 0;
    if (height == _height) return;
    _height = height;
    widget.onHeight(height);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<SizeChangedLayoutNotification>(
        onNotification: (_) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
          return true;
        },
        child: SizeChangedLayoutNotifier(child: widget.child),
      );
}
