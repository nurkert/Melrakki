// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../media/recording.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';
import 'kept_chats.dart';

/// Chooses the chats that a workplace device may have. A press adds a chat at
/// once; taking one out asks first, because its messages here are deleted.
class KeptChatsDialog extends ConsumerStatefulWidget {
  const KeptChatsDialog({super.key});

  @override
  ConsumerState<KeptChatsDialog> createState() => _KeptChatsDialogState();
}

class _KeptChatsDialogState extends ConsumerState<KeptChatsDialog> {
  final _search = TextEditingController();

  /// Null until the server has answered.
  List<ChatName>? _names;
  AccountException? _notRead;
  final _adding = <String>{};

  /// Why a chat could not be added, by its ID.
  final _problems = <String, AccountException>{};
  ({ChatName chat, UnsentWork unsent})? _removing;
  AccountException? _notRemoved;
  bool _isRemoving = false;

  KeptChats get _kept => ref.read(keptChatsProvider)!;

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
    unawaited(_read());
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _read() async {
    List<ChatName>? names;
    final problem = await problemIn(() async {
      names = await _kept.available();
    });
    if (!mounted) return;
    setState(() {
      _names = names;
      _notRead = problem;
    });
  }

  Future<void> _add(ChatName chat) async {
    if (!_adding.add(chat.id)) return;
    setState(() => _problems.remove(chat.id));
    final problem = await problemIn(() => _kept.add(chat.id));
    if (!mounted) return;
    setState(() {
      _adding.remove(chat.id);
      if (problem != null) _problems[chat.id] = problem;
    });
  }

  Future<void> _ask(ChatName chat) async {
    var unsent = const UnsentWork();
    final problem = await problemIn(() async {
      unsent = await _kept.unsentIn(chat.id);
    });
    if (!mounted) return;
    setState(() {
      _notRemoved = problem;
      _removing = (chat: chat, unsent: unsent);
    });
  }

  Future<void> _remove() async {
    final (:chat, unsent: _) = _removing!;
    setState(() => _isRemoving = true);
    // The page has named what is lost.
    final problem = await problemIn(
      () => _kept.remove(chat.id, loseUnsent: true),
    );
    if (!mounted) return;
    setState(() {
      _isRemoving = false;
      _notRemoved = problem;
      if (problem == null) _removing = null;
    });
  }

  /// With those that are here, so that they can be taken out without a server.
  List<ChatName> _all(AppLocalizations texts) {
    final known = {for (final chat in _names ?? const <ChatName>[]) chat.id};
    final all = [
      ...?_names,
      for (final chat in ref.watch(chatsProvider))
        if (!known.contains(chat.id))
          ChatName(
            chat.id,
            name: chat.name,
            people: chat.people,
            isDirect: chat.isDirect,
          ),
    ];
    final listed = {for (final chat in all) chat.id};
    all.addAll([
      // Chosen, but never fetched.
      for (final id in ref.watch(chosenChatsProvider))
        if (!listed.contains(id)) ChatName(id),
    ]);
    final names = {
      for (final chat in all)
        chat.id: SearchText.fold(texts.nameToChoose(chat)),
    };
    final wanted = SearchText.fold(_search.text).trim();
    return all.where((chat) => names[chat.id]!.contains(wanted)).toList()
      ..sort((a, b) {
        final order = names[a.id]!.compareTo(names[b.id]!);
        return order != 0 ? order : a.id.compareTo(b.id);
      });
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return AppDialog.pages(
      isHigh: true,
      closeLabel: texts.close,
      backLabel: texts.back,
      onBack: _isRemoving ? null : () => setState(() => _removing = null),
      pages: [
        _list(texts),
        if (_removing case (:final chat, :final unsent))
          _question(texts, chat, unsent),
      ],
    );
  }

  AppDialogPage _list(AppLocalizations texts) {
    final theme = AppTheme.of(context);
    final chosen = ref.watch(chosenChatsProvider);
    final all = _all(texts);
    // Two of the same name are told apart by their ID, as in the list.
    final names = <String, int>{};
    for (final chat in all) {
      names.update(texts.nameToChoose(chat), (n) => n + 1, ifAbsent: () => 1);
    }
    Widget note(String text) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Text(
        text,
        style: theme.text(AppTextSizes.small, color: theme.colors.textMuted),
      ),
    );
    return AppDialogPage(
      key: const ValueKey('chats'),
      title: texts.chooseChatsTitle,
      head: Padding(
        padding: const EdgeInsets.fromLTRB(26, 8, 26, 4),
        child: AppSearchField(
          controller: _search,
          label: texts.chooseChatsSearch,
          clearLabel: texts.searchClear,
          touch: isTouchPlatform,
          autofocus: !isTouchPlatform,
        ),
      ),
      isList: true,
      // Only the rows that can be seen are built: there can be a thousand.
      child: CustomScrollView(
        shrinkWrap: true,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(22, 14, 22, 0),
            sliver: SliverList.list(
              children: [
                note('${texts.chooseChatsText} ${texts.chooseChatsSeen}'),
                const SizedBox(height: 14),
                if (_notRead case final problem?) ...[
                  AppNotice(
                    icon: AppIcon(AppIcons.warning),
                    tone: AppNoticeTone.warning,
                    text: texts.problem(problem),
                    actions: [
                      AppButton(
                        label: texts.tryAgain,
                        onPressed: () {
                          setState(() => _notRead = null);
                          unawaited(_read());
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                ],
              ],
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 22),
            sliver: SliverList.builder(
              itemCount: all.length,
              itemBuilder: (context, i) => _row(
                texts,
                all[i],
                isChosen:
                    chosen.contains(all[i].id) && !_adding.contains(all[i].id),
                isShared: names[texts.nameToChoose(all[i])]! > 1,
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 22),
            sliver: SliverList.list(
              children: [
                if (_names == null && _notRead == null)
                  Padding(
                    padding: const EdgeInsets.all(18),
                    child: Center(
                      child: Semantics(
                        label: texts.chooseChatsLoading,
                        child: const AppSpinner(),
                      ),
                    ),
                  )
                else if (all.isEmpty && _notRead == null)
                  note(
                    _search.text.trim().isEmpty
                        ? texts.chooseChatsEmpty
                        : texts.chooseChatsNone,
                  ),
                const SizedBox(height: 14),
                note(texts.chooseChatsLocked),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(
    AppLocalizations texts,
    ChatName chat, {
    required bool isChosen,
    required bool isShared,
  }) {
    final name = texts.nameToChoose(chat);
    final isAdding = _adding.contains(chat.id);
    final row = AppPersonRow(
      avatar: ChatAvatar(chat: chat.asInList, size: 36),
      title: name,
      text: isShared ? foreignId(chat.id) : null,
      note: isAdding ? texts.chooseChatsAdding : null,
      isChosen: isChosen,
      onPressed: isAdding
          ? null
          : () => unawaited(isChosen ? _ask(chat) : _add(chat)),
    );
    final problem = _problems[chat.id];
    final theme = AppTheme.of(context);
    // The same tree with and without it, so that the keyboard stays there.
    return Column(
      key: ValueKey(chat.id),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row,
        // Not in the row, which cuts long texts.
        if (problem != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 2, 8, 10),
            child: Semantics(
              liveRegion: true,
              child: Text(
                texts.problem(problem),
                style: theme.text(
                  AppTextSizes.small,
                  color: theme.colors.warning,
                ),
              ),
            ),
          ),
      ],
    );
  }

  AppDialogPage _question(
    AppLocalizations texts,
    ChatName chat,
    UnsentWork unsent,
  ) {
    final theme = AppTheme.of(context);
    final hasRecording = ref.watch(
      recordingProvider.select(
        (r) => r.kept.containsKey(chat.id) || r.live?.chatId == chat.id,
      ),
    );
    final files = ref
        .read(waitingFilesProvider)
        .of(ref.read(userIdProvider), chat.id)
        ?.files
        .length;
    final lost = [
      if (unsent.messages > 0) texts.removeChatMessages(unsent.messages),
      if (unsent.changes > 0) texts.removeChatChanges(unsent.changes),
      if (unsent.hasDraft) texts.removeChatDraft,
      if (files != null) texts.removeChatFiles(files),
      if (hasRecording) texts.removeChatRecording,
    ];
    return AppDialogPage(
      key: const ValueKey('remove'),
      title: texts.removeChatTitle,
      actions: [
        AppButton(
          label: texts.cancel,
          autofocus: true,
          onPressed: _isRemoving
              ? null
              : () => setState(() => _removing = null),
        ),
        AppButton(
          label: lost.isEmpty ? texts.removeChat : texts.removeChatAnyway,
          kind: AppButtonKind.danger,
          busy: _isRemoving,
          onPressed: () => unawaited(_remove()),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              texts.removeChatText(foreignName(texts.nameToChoose(chat))),
              style: theme.text(AppTextSizes.body),
            ),
          ),
          if (lost.isNotEmpty) ...[
            const SizedBox(height: 14),
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              title: texts.removeChatLost,
              text: lost.join('\n'),
            ),
          ],
          if (_notRemoved case final problem?) ...[
            const SizedBox(height: 14),
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: texts.problem(problem),
            ),
          ],
        ],
      ),
    );
  }
}

extension on AppLocalizations {
  /// What the list would call it.
  String nameToChoose(ChatName chat) => chatName(chat.asInList);
}

extension on ChatName {
  Chat get asInList => Chat(
    id: id,
    name: name,
    people: people,
    isDirect: isDirect,
    isEncrypted: false,
    unread: 0,
    lastMessage: null,
  );
}
