// SPDX-License-Identifier: AGPL-3.0-or-later
import 'key_combo.dart';

/// Where an action appears in the palette and the shortcut settings.
enum ActionGroup { navigation, conversation, message, app }

/// Every command a person can run. The single source for shortcuts, menus,
/// tooltips, the palette and the settings.
///
/// The name of a value is stored in people's settings: never rename one.
enum AppAction {
  openPalette(ActionGroup.navigation, 'primary+K'),
  nextConversation(ActionGroup.navigation, 'alt+ArrowDown'),
  previousConversation(ActionGroup.navigation, 'alt+ArrowUp'),
  searchList(ActionGroup.navigation, 'primary+shift+F'),
  focusComposer(ActionGroup.navigation, 'alt+I'),

  newConversation(ActionGroup.conversation, 'primary+E'),
  nextLane(ActionGroup.conversation, 'alt+ArrowRight'),
  previousLane(ActionGroup.conversation, 'alt+ArrowLeft'),
  highlightLane(ActionGroup.conversation, 'alt+S'),
  finishLane(ActionGroup.conversation, 'alt+Enter'),

  previousMessage(ActionGroup.message, 'alt+K'),
  nextMessage(ActionGroup.message, 'alt+J'),
  react(ActionGroup.message, 'alt+R'),
  reply(ActionGroup.message, 'alt+A'),
  editLastMessage(ActionGroup.message, 'alt+B'),
  playVoiceMessage(ActionGroup.message, 'alt+P'),
  openLastMail(ActionGroup.message, 'alt+M'),

  openAppearance(ActionGroup.app, 'primary+,'),
  toggleBrightness(ActionGroup.app, 'alt+D'),
  lock(ActionGroup.app, 'primary+shift+L'),
  openShortcuts(ActionGroup.app, 'primary+/'),
  closeWindow(ActionGroup.app, 'primary+W'),
  minimizeWindow(ActionGroup.app, 'primary+M'),
  toggleFullScreen(ActionGroup.app, 'F11');

  const AppAction(this.group, this._defaultCombo);

  final ActionGroup group;
  final String _defaultCombo;

  KeyCombo get defaultCombo => KeyCombo.tryParse(_defaultCombo)!;
}
