// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/chat_actions.dart';
import '../chats/new_chat_controller.dart';
import '../chats/session_providers.dart';
import '../commands/palette.dart';
import '../commands/palette_entries.dart';
import '../commands/recent_commands.dart';
import '../commands/run_action.dart';
import '../commands/shortcuts_dialog.dart';
import '../identity/comparison_dialog.dart';
import '../identity/identity_providers.dart';
import '../identity/identity_screen.dart';
import '../media/playing.dart';
import '../media/sound_views.dart';
import '../notices/notice_center.dart';
import '../notices/system_notices.dart';
import '../people/chat_dialog.dart';
import '../people/contact_dialog.dart';
import '../people/matrix_link_dialog.dart';
import '../people/requests.dart';
import '../search/chat_finder.dart';
import '../shared/action_button.dart';
import '../shared/picture.dart';
import '../sign_in/sign_in_screen.dart';
import '../start/system_links.dart';
import '../start/waiting_picture.dart';
import '../workplace/kept_chats.dart';
import '../workplace/kept_chats_dialog.dart';
import '../workplace/leave_device.dart';
import 'account_dialog.dart';
import 'chat_list.dart';
import 'composer_bars.dart';
import 'conversation_view.dart';
import 'new_chat_dialog.dart';

/// Everything behind the lock: sign-in, or the chats.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(noticeCenterProvider)?.texts = AppLocalizations.of(context);
    // That page has no bar to pause what plays.
    ref.listen(identityPageProvider, (_, isOpen) {
      if (isOpen) ref.read(playingProvider.notifier).pause();
    });
    return switch (ref.watch(accountStateProvider)) {
      AccountState.signedOut => const SignInScreen(),
      AccountState.ended => const SessionEndedScreen(),
      _ => ComparisonRequests(
        key: ValueKey(ref.watch(userIdProvider)),
        child: ref.watch(identityPageProvider)
            ? const IdentityScreen()
            : const _Chats(),
      ),
    };
  }
}

class _Chats extends ConsumerStatefulWidget {
  const _Chats();

  @override
  ConsumerState<_Chats> createState() => _ChatsState();
}

class _ChatsState extends ConsumerState<_Chats> {
  final _searchFocus = FocusNode();
  late final SystemLinks _links = ref.read(systemLinksProvider);
  late final WaitingPicture _picture = ref.read(waitingPictureProvider);
  late final SystemNotices _notices = ref.read(systemNoticesProvider);

  /// Whoever opened something: this screen, a menu or the chat.
  bool _isCovered = false;

  @override
  void initState() {
    super.initState();
    // Whoever locked the app within the seconds to undo it.
    unawaited(
      ref
          .read(deletionsProvider)
          .finishAll(ref.read(accountProvider))
          .then(ref.read(chatToastProvider.notifier).sayNotDeleted),
    );
    _links.addListener(_openWaiting);
    _picture.addListener(_openWaiting);
    _notices.opened.addListener(_openWaiting);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isCovered = AppStage.isCovered(context);
    WidgetsBinding.instance.addPostFrameCallback((_) => _openWaiting());
  }

  /// The chat that a key is about: the one the keyboard is at in the list,
  /// otherwise the open one.
  Chat? _target() {
    final id = ref.watch(focusedChatProvider) ?? ref.watch(openChatProvider);
    return ref.watch(
      chatsProvider.select((c) => c.where((c) => c.id == id).firstOrNull),
    );
  }

  /// What came from outside, once everything else is closed: nobody is taken
  /// away from a question.
  void _openWaiting() {
    if (!mounted || _isCovered) return;
    if (_picture.take() case (:final userId, :final chatId, :final file)
        when userId == ref.read(userIdProvider)) {
      return unawaited(_open(ChatDialog(chatId: chatId, picture: file)));
    }
    if (_notices.take() case final id?) return _openNotice(id);
    final text = _links.take();
    if (text == null) return;
    final link = ref.read(accountProvider).directory.readLink(text);
    if (link != null) {
      unawaited(openMatrixLink(context, ref, link));
    }
  }

  /// Opens what a notice was about. If it is gone by now, there is only the
  /// app.
  void _openNotice(String id) {
    final key = ref.read(noticeCenterProvider)?.open(id);
    final open = ref.read(openChatProvider.notifier);
    switch (key) {
      case null:
        return;
      case InvitationNotice.only || ManyNotice.only:
        // On a phone an open chat hides the list.
        if (AppSplit.isNarrow(context)) open.open(null);
        if (key == InvitationNotice.only &&
            ref.read(entriesProvider).invitations.isNotEmpty) {
          unawaited(_open(const RequestsDialog()));
        }
      case final chatId:
        if (ref.read(chatsProvider).any((chat) => chat.id == chatId)) {
          open.open(chatId);
        }
    }
  }

  @override
  void dispose() {
    _links.removeListener(_openWaiting);
    _picture.removeListener(_openWaiting);
    _notices.opened.removeListener(_openWaiting);
    _searchFocus.dispose();
    super.dispose();
  }

  Future<void> _open(Widget dialog) => showAppDialog<void>(
    context,
    closeLabel: AppLocalizations.of(context).close,
    builder: (_) => dialog,
  );

  void _search(OpenChat open) {
    if (AppSplit.isNarrow(context)) open.open(null);
    // The list takes no focus before it is visible again.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => takeTextField(_searchFocus))
      ..scheduleFrame();
  }

  Future<void> _openPalette() async {
    final registry = ActionScope.registryOf(context);
    final focus = LastFocus();
    final target = await showPalette(context);
    if (target == null || !mounted) return;
    switch (target) {
      case ChatTarget(:final chatId):
        ref.read(openChatProvider.notifier).open(chatId);
        if (isTouchPlatform) return;
        await focus.comesBack();
        registry.run(AppAction.focusComposer);
      case CommandTarget(:final action):
        ref.read(recentUseProvider).addCommand(action);
        final isDone = await focus.run(registry, action);
        if (isDone || !mounted) return;
        ref
            .read(chatToastProvider.notifier)
            .show(const ChatToast(ChatNote.notPossible));
      case MessagesTarget(:final text):
        ref.read(chatSearchProvider.notifier).search(text);
        await focus.comesBack();
        if (mounted) _search(ref.read(openChatProvider.notifier));
      case PeopleTarget(:final text):
        ref.read(newChatInputProvider).search = text;
        await _open(const NewChatDialog());
    }
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final openId = ref.watch(openChatProvider);
    final open = ref.read(openChatProvider.notifier);
    final hasChats = ref.watch(chatsProvider.select((c) => c.isNotEmpty));
    VoidCallback? unlessDialog(VoidCallback action) =>
        _isCovered ? null : action;
    void newChat() => unawaited(_open(const NewChatDialog()));
    final isWorkplace = ref.watch(keptChatsProvider) != null;
    void chooseChats() => unawaited(_open(const KeptChatsDialog()));
    final isFinding = ref.watch(chatFinderProvider.select((f) => f != null));
    final openBars = ref.watch(openBarsProvider);
    final target = _target();
    final actions = ref.read(chatToastProvider.notifier);
    VoidCallback? about(void Function(Chat chat) action) =>
        target == null ? null : unlessDialog(() => action(target));
    final playing = ref.read(playingProvider.notifier);
    final (isPlaying, isVoiceNow) = ref.watch(
      playingProvider.select(
        (v) => (v.now != null, v.now != null && isVoice(v.now!.message)),
      ),
    );
    return AppActions(
      handlers: {
        AppAction.playVoiceMessage: isPlaying
            ? () => unawaited(playing.toggleNow())
            : null,
        AppAction.playbackSpeed: isVoiceNow ? playing.nextSpeed : null,
        AppAction.showPlaying: isPlaying && !_isCovered
            ? () => showPlaying(ref)
            : null,
        AppAction.stopPlaying: isPlaying ? playing.stop : null,
        AppAction.newConversation: unlessDialog(newChat),
        AppAction.openAccount: unlessDialog(
          () => unawaited(_open(const AccountDialog())),
        ),
        AppAction.openPalette: unlessDialog(() => unawaited(_openPalette())),
        AppAction.openShortcuts: unlessDialog(
          () => unawaited(_open(const ShortcutsDialog())),
        ),
        AppAction.openWorkplaceChats: isWorkplace
            ? unlessDialog(chooseChats)
            : null,
        AppAction.eraseDevice: isWorkplace
            ? unlessDialog(() => unawaited(_open(const LeaveDeviceDialog())))
            : null,
        AppAction.openIgnored: unlessDialog(
          () => unawaited(_open(const IgnoredDialog())),
        ),
        AppAction.markUnread: about((c) => unawaited(actions.toggleRead(c))),
        AppAction.muteChat: about((c) => unawaited(actions.toggleMute(c))),
        AppAction.chatDetails: about(
          (c) => unawaited(_open(ChatDialog(chatId: c.id))),
        ),
        AppAction.nextConversation: unlessDialog(() => open.move(1)),
        AppAction.previousConversation: unlessDialog(() => open.move(-1)),
        AppAction.searchList: unlessDialog(() => _search(open)),
      },
      child: AppSplit(
        onBack: () => open.open(null),
        // In the order in which Esc lets go of them.
        onBackInside: openBars != null
            ? () => ref.read(openBarsProvider.notifier).close(openBars)
            : isFinding
            ? ref.read(chatFinderProvider.notifier).close
            : null,
        list: ChatList(searchFocus: _searchFocus),
        detail: openId == null
            ? null
            : AppKeyboardSpace(
                key: ValueKey(openId),
                child: ConversationView(chatId: openId),
              ),
        empty: isWorkplace && !hasChats
            ? AppPage(
                picture: pictureFor(AppScene.empty),
                title: texts.keptNoneTitle,
                text: texts.keptNoneText,
                children: [
                  Center(
                    child: AppButton(
                      label: texts.actionOpenWorkplaceChats,
                      kind: AppButtonKind.primary,
                      onPressed: chooseChats,
                    ),
                  ),
                ],
              )
            : AppPage(
                picture: pictureFor(AppScene.empty),
                title: hasChats ? texts.noChatTitle : texts.firstChatTitle,
                text: hasChats ? texts.noChatText : texts.firstChatText,
                children: [
                  Center(
                    child: AppButton(
                      label: texts.newChatTitle,
                      icon: AppIcon(AppIcons.edit),
                      kind: hasChats
                          ? AppButtonKind.secondary
                          : AppButtonKind.primary,
                      onPressed: newChat,
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (!isTouchPlatform)
                    Center(
                      child: AppKeyCaps(
                        shortcutOf(context, AppAction.newConversation),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}
