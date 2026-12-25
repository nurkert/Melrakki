// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/pictures.dart' show preparedSticker;
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../media/attachment_status.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';
import 'sticker_view.dart';

/// Forwards the sticker of a message to a chat, as a new one of the user: first
/// the question where to, then a look at it and at that chat. Nothing is kept
/// of who sent it before, and nothing is sent before the last press.
class ForwardDialog extends ConsumerStatefulWidget {
  const ForwardDialog({
    super.key,
    required this.chatId,
    required this.messageKey,
    this.onSent,
  });

  /// Where the sticker is now.
  final String chatId;
  final String messageKey;

  /// It is stored, and will go out.
  final ValueChanged<Chat>? onSent;

  @override
  ConsumerState<ForwardDialog> createState() => _ForwardDialogState();
}

class _ForwardDialogState extends ConsumerState<ForwardDialog> {
  final _search = TextEditingController();
  Chat? _to;

  /// Drawn again, in memory only. Its bytes can be read once.
  NewSticker? _ready;
  bool _isBusy = false;
  String? _problem;

  AttachmentPlace get _place => (
    chatId: widget.chatId,
    messageKey: widget.messageKey,
    part: AttachmentPart.full,
  );

  StickerContent? get _sticker {
    final view = ref.read(timelineProvider(widget.chatId));
    final message = view.find(widget.messageKey);
    return switch (message?.content) {
      final StickerContent sticker when !view.gone.contains(message!.id) =>
        sticker,
      _ => null,
    };
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _choose(Chat chat) => setState(() {
    _to = chat;
    _problem = null;
  });

  Future<void> _send(Chat to) async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    final texts = AppLocalizations.of(context);
    final problem = await _trySend(to, texts);
    if (problem == null) widget.onSent?.call(to);
    if (!mounted) return;
    if (problem == null) {
      // The dialog can have been taken away meanwhile.
      if (ModalRoute.of(context)?.isActive ?? false) Navigator.pop(context);
      return;
    }
    setState(() {
      _isBusy = false;
      _problem = problem;
    });
  }

  /// As it is now. Null once the user is not in it any more.
  static Chat? _in(List<Chat> chats, Chat chosen) =>
      chats.where((c) => c.id == chosen.id).firstOrNull;

  /// Why it cannot go to [to] now.
  String? _reasonAgainst(Chat to, AppLocalizations texts) {
    final view = ref.read(timelineProvider(to.id));
    if (_in(ref.read(chatsProvider), to) == null) {
      return texts.forwardNotAllowed;
    }
    if (_sticker == null) return texts.forwardGone;
    if (!view.isOpen) {
      final failure = view.loadFailure;
      return failure == null ? null : texts.failure(failure);
    }
    if (view.changedIdentities.isNotEmpty) {
      return texts.failure(AccountFailure.identityChanged);
    }
    return view.state.rights.canSendStickers ? null : texts.forwardNotAllowed;
  }

  /// Returns what went wrong.
  Future<String?> _trySend(Chat to, AppLocalizations texts) async {
    final controller = ref.read(timelineProvider(to.id).notifier);
    if (_ready == null) {
      final sticker = _sticker;
      if (sticker == null) return texts.forwardGone;
      final file = await ref
          .read(attachmentStatusProvider(_place).notifier)
          .load();
      if (file == null) return texts.forwardNotReady;
      try {
        _ready = await preparedSticker(file, name: sticker.name);
      } on AccountException catch (e) {
        if (e.reason == RefusalReason.notFound) return texts.forwardNotReady;
        return e.failure == AccountFailure.refused
            ? texts.forwardNotPossible
            : texts.failure(e.failure);
      }
      if (!mounted) return texts.forwardGone;
    }
    // Loading and drawing it takes a while, and somebody was choosing before.
    if (_reasonAgainst(to, texts) case final reason?) return reason;
    final now = _in(ref.read(chatsProvider), to)!;
    if (to.isEncrypted && !now.isEncrypted) {
      // The next press knows it.
      _to = now;
      return texts.forwardChanged;
    }
    final ready = _ready!;
    _ready = null;
    final failure = await controller.sendApart(ready);
    return failure == null ? null : texts.failure(failure);
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    // Keeps the sticker here as long as this is open.
    ref
      ..watch(timelineProvider(widget.chatId))
      ..listen(attachmentStatusProvider(_place), (_, _) {});
    final to = _to;
    return PopScope(
      canPop: !_isBusy,
      child: AppDialog.pages(
        closeLabel: texts.close,
        backLabel: texts.back,
        onBack: _isBusy ? null : () => setState(() => _to = null),
        pages: [_chatsPage(texts), if (to != null) _lookPage(texts, to)],
      ),
    );
  }

  bool get _isTyped => _search.text.trim().isNotEmpty;

  /// The chats that match what is typed, those that are called so before those
  /// with somebody in them who is. Otherwise the newest activity first.
  List<Chat> _found(List<Chat> chats) {
    final words = SearchText.fold(_search.text)
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty);
    bool fits(List<String?> names) =>
        words.every(SearchText.fold(names.nonNulls.join(' ')).contains);
    final called = <Chat>[];
    final others = <Chat>[];
    for (final chat in chats) {
      if (fits([chat.name])) {
        called.add(chat);
      } else if (fits([chat.name, ...chat.people])) {
        others.add(chat);
      }
    }
    return [...called, ...others];
  }

  AppDialogPage _chatsPage(AppLocalizations texts) {
    final theme = AppTheme.of(context);
    final found = _found(ref.watch(chatsProvider));
    final namesakes = ref.watch(namesakesProvider);
    return AppDialogPage(
      key: const ValueKey('chats'),
      title: texts.forwardTitle,
      isList: true,
      head: Padding(
        padding: const EdgeInsets.fromLTRB(26, 8, 26, 4),
        child: AppSearchField(
          controller: _search,
          label: texts.forwardSearch,
          clearLabel: texts.searchClear,
          touch: isTouchPlatform,
          autofocus: !isTouchPlatform,
          onChanged: (_) => setState(() {}),
          // It leads on to the question and never sends.
          onSubmitted: (_) {
            // As typed now, which may not be drawn yet.
            final found = _found(ref.read(chatsProvider));
            if (_isTyped && found.isNotEmpty) _choose(found.first);
          },
        ),
      ),
      child: found.isEmpty
          ? Padding(
              padding: const EdgeInsets.fromLTRB(26, 14, 26, 26),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  texts.forwardNothing,
                  style: theme.text(
                    AppTextSizes.small,
                    color: theme.colors.textMuted,
                  ),
                ),
              ),
            )
          : ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
              itemCount: found.length,
              itemBuilder: (context, i) {
                final chat = found[i];
                final about = [
                  ?namesakes[chat.id],
                  if (!chat.isEncrypted) texts.chatUnencrypted,
                ];
                return AppPersonRow(
                  key: ValueKey(chat.id),
                  avatar: ChatAvatar(chat: chat, size: 32),
                  title: texts.chatName(chat),
                  text: about.isEmpty ? null : about.join(' · '),
                  isWhole: true,
                  isNext: _isTyped && i == 0,
                  onPressed: () => _choose(chat),
                );
              },
            ),
    );
  }

  AppDialogPage _lookPage(AppLocalizations texts, Chat chosen) {
    final theme = AppTheme.of(context);
    final quiet = theme.text(AppTextSizes.small, color: theme.colors.textMuted);
    // As it is now, not as it was when it was chosen.
    final chat = _in(ref.watch(chatsProvider), chosen);
    final view = ref.watch(timelineProvider(chosen.id));
    final sticker = _sticker;
    final address = ref.watch(namesakesProvider)[chosen.id];
    final reason = _reasonAgainst(chosen, texts);
    final canSend = reason == null && view.isOpen;
    final problem = _problem ?? reason;
    return AppDialogPage(
      key: const ValueKey('look'),
      title: texts.forwardTitle,
      actions: [
        AppButton(
          label: texts.send,
          kind: AppButtonKind.primary,
          busy: _isBusy,
          onPressed: canSend ? () => unawaited(_send(chosen)) : null,
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ChatAvatar(chat: chat ?? chosen, size: 32),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      texts.sendTo(foreignName(texts.chatName(chat ?? chosen))),
                      style: theme.text(
                        AppTextSizes.body,
                        weight: FontWeight.w600,
                      ),
                    ),
                    if (address != null) Text(address, style: quiet),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (sticker != null)
            Center(
              child: Semantics(
                container: true,
                label: texts.content(sticker),
                explicitChildNodes: true,
                child: StickerView(
                  chatId: widget.chatId,
                  messageKey: widget.messageKey,
                  sticker: sticker,
                ),
              ),
            ),
          const SizedBox(height: 16),
          if (chat != null && !chat.isEncrypted) ...[
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: texts.forwardUnencrypted,
            ),
            const SizedBox(height: 12),
          ],
          Text(
            sticker == null || sticker.name.isEmpty
                ? texts.forwardNote
                : texts.forwardNoteNamed(foreignName(sticker.name)),
            style: quiet,
          ),
          if (problem != null) ...[
            const SizedBox(height: 14),
            Semantics(
              liveRegion: true,
              child: AppNotice(
                icon: AppIcon(AppIcons.warning),
                tone: AppNoticeTone.warning,
                text: problem,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
