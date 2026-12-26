// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/action_labels.dart';
import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../commands/shortcuts.dart';

/// The menu bar of macOS, made from the registry: names, shortcuts and what is
/// possible now. Other systems have none. Belongs below [ActionScope] and the
/// frame of the window.
class AppMenu extends StatefulWidget {
  const AppMenu({
    super.key,
    required this.isUnlocked,
    required this.shortcuts,
    required this.child,
  });

  /// While the app is locked, only the window can be used.
  final bool isUnlocked;

  /// While new keys are recorded, the menu gives its own away.
  final AppShortcuts shortcuts;
  final Widget child;

  @override
  State<AppMenu> createState() => _AppMenuState();
}

/// What stands in the menus, in groups. Only actions that a screen offers:
/// an entry that never works would be a promise nobody keeps.
const _app = [
  [AppAction.openPalette, AppAction.openShortcuts],
  [
    AppAction.openAccount,
    AppAction.openIgnored,
    AppAction.toggleBrightness,
    AppAction.lock,
  ],
];
const _conversation = [
  [
    AppAction.newConversation,
    AppAction.searchList,
    AppAction.nextConversation,
    AppAction.previousConversation,
    AppAction.goBack,
  ],
  [
    AppAction.focusComposer,
    AppAction.attachFiles,
    AppAction.recordVoiceMessage,
    AppAction.shareLocation,
    AppAction.newPoll,
    AppAction.showBars,
    AppAction.scrollUp,
    AppAction.scrollDown,
    AppAction.scrollToTop,
    AppAction.toNewest,
  ],
  [
    AppAction.nextLane,
    AppAction.previousLane,
    AppAction.laneMenu,
    AppAction.finishLane,
  ],
  [AppAction.searchChat, AppAction.nextHit, AppAction.previousHit],
  [
    AppAction.chatDetails,
    AppAction.openPins,
    AppAction.markUnread,
    AppAction.muteChat,
  ],
];
const _message = [
  [AppAction.previousMessage, AppAction.nextMessage, AppAction.showAnswered],
  [
    AppAction.reply,
    AppAction.replyInThread,
    AppAction.react,
    AppAction.editLastMessage,
    AppAction.copyMessage,
    AppAction.pinMessage,
    AppAction.messageDetails,
  ],
  [
    AppAction.openAttachment,
    AppAction.saveAttachment,
    AppAction.shareAttachment,
    AppAction.forward,
    AppAction.zoomIn,
    AppAction.zoomOut,
    AppAction.zoomToFit,
  ],
  [
    AppAction.playVoiceMessage,
    AppAction.playbackSpeed,
    AppAction.showPlaying,
    AppAction.stopPlaying,
  ],
  [AppAction.reportMessage, AppAction.deleteMessage],
  [AppAction.undo, AppAction.retryFailed, AppAction.takeBackFailed],
];

/// Possible in every state of the app. The rest of this menu is the system's.
const _window = [
  [AppAction.closeWindow],
];

class _AppMenuState extends State<AppMenu> {
  ActionRegistry? _registry;
  Set<AppAction> _possible = const {};
  bool _isWaiting = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _registry?.onChanged = null;
    _registry = ActionScope.registryOf(context)..onChanged = _checkLater;
    _checkLater();
  }

  @override
  void didUpdateWidget(AppMenu old) {
    super.didUpdateWidget(old);
    _checkLater();
  }

  @override
  void dispose() {
    _registry?.onChanged = null;
    super.dispose();
  }

  /// Actions come and go while widgets are built.
  void _checkLater() {
    if (_isWaiting || defaultTargetPlatform != TargetPlatform.macOS) return;
    _isWaiting = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _isWaiting = false;
      if (!mounted) return;
      final possible = {
        if (widget.isUnlocked)
          for (final action in [
            _app,
            _conversation,
            _message,
          ].expand((m) => m).expand((group) => group))
            if (_registry!.canRun(action)) action,
        for (final action in _window.expand((group) => group))
          if (_registry!.canRun(action)) action,
      };
      if (!setEquals(possible, _possible)) setState(() => _possible = possible);
    });
  }

  @override
  Widget build(BuildContext context) =>
      defaultTargetPlatform != TargetPlatform.macOS
      ? widget.child
      : ListenableBuilder(
          listenable: widget.shortcuts,
          child: widget.child,
          builder: (context, child) =>
              _menu(context, child!, hasKeys: !widget.shortcuts.isRecording),
        );

  Widget _menu(BuildContext context, Widget child, {required bool hasKeys}) {
    final texts = AppLocalizations.of(context);
    final system = WidgetsLocalizations.of(context);
    final keymap = ActionScope.keymapOf(context);
    List<PlatformMenuItem> groups(List<List<AppAction>> groups) => [
      for (final group in groups)
        PlatformMenuItemGroup(
          members: [
            for (final action in group)
              PlatformMenuItem(
                label: texts.action(action),
                shortcut: hasKeys
                    ? menuShortcut(keymap.comboFor(action))
                    : null,
                onSelected: _possible.contains(action)
                    ? () => _registry!.run(action)
                    : null,
              ),
          ],
        ),
    ];
    PlatformMenuItem edit(
      String label,
      Intent intent,
      LogicalKeyboardKey key, {
      bool shift = false,
    }) => PlatformMenuItem(
      label: label,
      shortcut: hasKeys ? SingleActivator(key, meta: true, shift: shift) : null,
      onSelectedIntent: intent,
    );
    PlatformMenuItemGroup provided(List<PlatformProvidedMenuItemType> types) =>
        PlatformMenuItemGroup(
          members: [
            for (final type in types)
              if (PlatformProvidedMenuItem.hasMenu(type))
                PlatformProvidedMenuItem(type: type),
          ],
        );
    return PlatformMenuBar(
      menus: [
        PlatformMenu(
          label: Brand.name,
          menus: [
            provided([PlatformProvidedMenuItemType.about]),
            ...groups(_app),
            provided([
              PlatformProvidedMenuItemType.hide,
              PlatformProvidedMenuItemType.hideOtherApplications,
              PlatformProvidedMenuItemType.showAllApplications,
            ]),
            provided([PlatformProvidedMenuItemType.quit]),
          ],
        ),
        PlatformMenu(
          label: texts.menuEdit,
          menus: [
            PlatformMenuItemGroup(
              members: [
                edit(
                  texts.menuUndo,
                  const UndoTextIntent(SelectionChangedCause.keyboard),
                  LogicalKeyboardKey.keyZ,
                ),
                edit(
                  texts.menuRedo,
                  const RedoTextIntent(SelectionChangedCause.keyboard),
                  LogicalKeyboardKey.keyZ,
                  shift: true,
                ),
              ],
            ),
            PlatformMenuItemGroup(
              members: [
                edit(
                  system.cutButtonLabel,
                  const CopySelectionTextIntent.cut(
                    SelectionChangedCause.keyboard,
                  ),
                  LogicalKeyboardKey.keyX,
                ),
                edit(
                  system.copyButtonLabel,
                  CopySelectionTextIntent.copy,
                  LogicalKeyboardKey.keyC,
                ),
                edit(
                  system.pasteButtonLabel,
                  const PasteTextIntent(SelectionChangedCause.keyboard),
                  LogicalKeyboardKey.keyV,
                ),
                edit(
                  system.selectAllButtonLabel,
                  const SelectAllTextIntent(SelectionChangedCause.keyboard),
                  LogicalKeyboardKey.keyA,
                ),
              ],
            ),
          ],
        ),
        PlatformMenu(
          label: texts.actionGroupConversation,
          menus: groups(_conversation),
        ),
        PlatformMenu(label: texts.actionGroupMessage, menus: groups(_message)),
        PlatformMenu(
          label: texts.menuWindow,
          menus: [
            provided([
              PlatformProvidedMenuItemType.minimizeWindow,
              PlatformProvidedMenuItemType.zoomWindow,
              PlatformProvidedMenuItemType.toggleFullScreen,
            ]),
            ...groups(_window),
          ],
        ),
      ],
      child: child,
    );
  }
}

const _named = {
  'ArrowUp': LogicalKeyboardKey.arrowUp,
  'ArrowDown': LogicalKeyboardKey.arrowDown,
  'ArrowLeft': LogicalKeyboardKey.arrowLeft,
  'ArrowRight': LogicalKeyboardKey.arrowRight,
  'PageUp': LogicalKeyboardKey.pageUp,
  'PageDown': LogicalKeyboardKey.pageDown,
  'Home': LogicalKeyboardKey.home,
  'End': LogicalKeyboardKey.end,
  'Enter': LogicalKeyboardKey.enter,
};

final _function = RegExp(r'^F(\d+)$');

/// How a menu shows [combo]. The keys themselves are heard by [ActionScope],
/// before the menu. Null for what the menu cannot show, and for the copying of
/// a message, which has the keys of "Copy" while the keyboard is at one.
@visibleForTesting
SingleActivator? menuShortcut(KeyCombo? combo) {
  if (combo == null || combo.toString() == 'primary+C') return null;
  final key = combo.key.length == 1
      ? LogicalKeyboardKey(combo.key.toLowerCase().codeUnitAt(0))
      : switch (_function.firstMatch(combo.key)) {
          final match? => LogicalKeyboardKey(
            LogicalKeyboardKey.f1.keyId + int.parse(match[1]!) - 1,
          ),
          null => _named[combo.key],
        };
  if (key == null) return null;
  bool has(KeyModifier modifier) => combo.modifiers.contains(modifier);
  return SingleActivator(
    key,
    meta: has(KeyModifier.primary),
    control: has(KeyModifier.control),
    alt: has(KeyModifier.alt),
    shift: has(KeyModifier.shift),
  );
}
