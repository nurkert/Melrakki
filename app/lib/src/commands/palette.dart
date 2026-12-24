// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/action_labels.dart';
import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../shared/chat_names.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';
import 'action_icons.dart';
import 'palette_entries.dart';
import 'recent_commands.dart';

/// Not in the palette: itself, and the step that closes it.
const _hidden = {AppAction.openPalette, AppAction.goBack};

/// Finds chats, people and everything that can be done now. No server is
/// asked. Returns what was chosen, once it is closed.
Future<PaletteTarget?> showPalette(BuildContext context) {
  // Behind a dialog nothing can be done, so this is asked before it opens.
  final possible = [
    for (final action in ActionScope.registryOf(context).possible)
      if (!_hidden.contains(action)) action,
  ];
  return showAppDialog<PaletteTarget>(
    context,
    closeLabel: AppLocalizations.of(context).close,
    builder: (_) => _Palette(possible: possible),
  );
}

/// Longer texts are shown with their beginning and their end.
const _longest = 60;

/// What somebody typed or pasted, short enough for one row.
String _short(String text) {
  final all = text.replaceAll(RegExp(r'\s+'), ' ').characters;
  if (all.length <= _longest) return all.string;
  return '${all.take(_longest * 2 ~/ 3)}…${all.takeLast(_longest ~/ 3 - 1)}';
}

class _Palette extends ConsumerWidget {
  const _Palette({required this.possible});

  final List<AppAction> possible;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final chats = ref.watch(chatsProvider);
    final namesakes = ref.watch(namesakesProvider);
    final recent = ref.watch(recentUseProvider);
    final openChatId = ref.watch(openChatProvider);
    final byId = {for (final chat in chats) chat.id: chat};
    final asChats = [
      for (final chat in chats)
        (
          id: chat.id,
          name: texts.chatName(chat),
          members: chat.isDirect ? const <String>[] : chat.shownPeople,
        ),
    ];
    final commands = [
      for (final action in possible)
        (
          action: action,
          name: texts.action(action),
          group: texts.actionGroup(action.group),
        ),
    ];
    final quiet = AppTheme.of(context).colors.textMuted;
    Widget symbol(AppIconData icon) => AppIcon(icon, color: quiet);
    // A narrow row leaves its whole width to the name.
    final isSheet = AppDialog.isSheet(context);
    // The keys that are bound now.
    final keymap = ActionScope.keymapOf(context);

    AppPaletteEntry<PaletteTarget> entry(PaletteTarget target) {
      switch (target) {
        case ChatTarget(:final chatId, :final through):
          final chat = byId[chatId]!;
          final name = texts.chatName(chat);
          final address = namesakes[chatId];
          final note = through == null
              ? null
              : texts.paletteThrough(foreignName(through));
          return AppPaletteEntry(
            value: target,
            title: name,
            text: isSheet && note != null
                ? [?address, note].join('\n')
                : address,
            note: isSheet ? null : note,
            leading: ChatAvatar(chat: chat, size: 30),
            label: [texts.paletteChat(name), ?address, ?note].join(', '),
          );
        case CommandTarget(:final action):
          final name = texts.action(action);
          final keys = texts.keys(
            keymap.comboFor(action),
            onApple: isApplePlatform,
          );
          return AppPaletteEntry(
            value: target,
            title: name,
            note: isSheet ? null : texts.actionGroup(action.group),
            shortcut: keys,
            leading: symbol(iconOf(action)),
            label: [
              texts.paletteCommand(name),
              if (keys.isNotEmpty) keys.join(' '),
            ].join(', '),
          );
        case MessagesTarget(:final text):
          final title = texts.paletteMessages(_short(text));
          return AppPaletteEntry(
            value: target,
            isWayOn: true,
            title: title,
            leading: symbol(AppIcons.search),
            label: title,
          );
        case PeopleTarget(:final text):
          final title = texts.palettePeople(_short(text));
          return AppPaletteEntry(
            value: target,
            isWayOn: true,
            title: title,
            leading: symbol(AppIcons.edit),
            label: title,
          );
      }
    }

    return AppActions(
      // The same keys close it again.
      handlers: {AppAction.openPalette: () => Navigator.pop(context)},
      child: AppPalette<PaletteTarget>(
        texts: (
          title: texts.actionOpenPalette,
          field: texts.paletteField,
          close: texts.close,
          nothing: texts.paletteNothing,
          place: texts.palettePlace,
        ),
        entriesFor: (text) => [
          for (final target in paletteEntries(
            text,
            chats: asChats,
            commands: commands,
            recentChats: recent.chats,
            recentCommands: recent.commands,
            openChatId: openChatId,
          ))
            entry(target),
        ],
      ),
    );
  }
}
