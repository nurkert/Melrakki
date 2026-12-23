// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../identity/comparison_dialog.dart';
import '../identity/identity_providers.dart';
import '../identity/identity_screen.dart';
import '../shared/action_button.dart';
import '../shared/picture.dart';
import '../sign_in/sign_in_screen.dart';
import 'account_dialog.dart';
import 'chat_list.dart';
import 'conversation_view.dart';
import 'new_chat_dialog.dart';

/// Everything behind the lock: sign-in, or the chats.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      switch (ref.watch(accountStateProvider)) {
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

class _Chats extends ConsumerStatefulWidget {
  const _Chats();

  @override
  ConsumerState<_Chats> createState() => _ChatsState();
}

class _ChatsState extends ConsumerState<_Chats> {
  final _searchFocus = FocusNode();
  bool _hasDialog = false;

  @override
  void dispose() {
    _searchFocus.dispose();
    super.dispose();
  }

  Future<void> _open(Widget dialog) async {
    setState(() => _hasDialog = true);
    await showAppDialog<void>(
      context,
      closeLabel: AppLocalizations.of(context).close,
      builder: (_) => dialog,
    );
    if (mounted) setState(() => _hasDialog = false);
  }

  void _search(OpenChat open) {
    if (AppSplit.isNarrow(context)) open.open(null);
    // The list takes no focus before it is visible again.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => _searchFocus.requestFocus())
      ..scheduleFrame();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final openId = ref.watch(openChatProvider);
    final open = ref.read(openChatProvider.notifier);
    final hasChats = ref.watch(chatsProvider.select((c) => c.isNotEmpty));
    final isNarrow = AppSplit.isNarrow(context);
    VoidCallback? unlessDialog(VoidCallback action) =>
        _hasDialog ? null : action;
    void newChat() => unawaited(_open(const NewChatDialog()));
    return AppActions(
      handlers: {
        AppAction.newConversation: unlessDialog(newChat),
        AppAction.openAccount: unlessDialog(
          () => unawaited(_open(const AccountDialog())),
        ),
        AppAction.nextConversation: unlessDialog(() => open.move(1)),
        AppAction.previousConversation: unlessDialog(() => open.move(-1)),
        AppAction.searchList: unlessDialog(() => _search(open)),
      },
      child: PopScope(
        canPop: !isNarrow || openId == null,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) open.open(null);
        },
        child: AppSplit(
          list: ChatList(searchFocus: _searchFocus),
          detail: openId == null
              ? null
              : ConversationView(key: ValueKey(openId), chatId: openId),
          empty: AppPage(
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
      ),
    );
  }
}
