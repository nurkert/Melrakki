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
  goBack(ActionGroup.navigation, 'alt+G', apple: 'primary+alt+G'),
  nextConversation(ActionGroup.navigation, 'alt+ArrowDown'),
  previousConversation(ActionGroup.navigation, 'alt+ArrowUp'),
  searchList(ActionGroup.navigation, 'primary+shift+F'),
  focusComposer(ActionGroup.navigation, 'alt+I', apple: 'primary+alt+I'),

  newConversation(ActionGroup.conversation, 'primary+E'),
  nextLane(
    ActionGroup.conversation,
    'alt+ArrowRight',
    apple: 'primary+alt+ArrowRight',
  ),
  previousLane(
    ActionGroup.conversation,
    'alt+ArrowLeft',
    apple: 'primary+alt+ArrowLeft',
  ),
  highlightLane(ActionGroup.conversation, 'alt+S', apple: 'primary+alt+S'),
  finishLane(ActionGroup.conversation, 'alt+Enter'),
  laneMenu(ActionGroup.conversation, 'alt+L', apple: 'primary+alt+Y'),

  scrollUp(ActionGroup.conversation, 'PageUp'),
  scrollDown(ActionGroup.conversation, 'PageDown'),
  scrollToTop(ActionGroup.conversation, 'primary+Home'),
  toNewest(ActionGroup.conversation, 'primary+End'),
  openPins(
    ActionGroup.conversation,
    'alt+shift+T',
    apple: 'primary+alt+shift+T',
  ),
  markUnread(ActionGroup.conversation, 'alt+U', apple: 'primary+alt+U'),
  muteChat(ActionGroup.conversation, 'alt+N', apple: 'primary+alt+N'),
  chatDetails(ActionGroup.conversation, 'primary+shift+I'),
  showBars(
    ActionGroup.conversation,
    'alt+shift+H',
    apple: 'primary+alt+shift+H',
  ),
  attachFiles(ActionGroup.conversation, 'primary+O'),
  recordVoiceMessage(ActionGroup.conversation, 'primary+shift+R'),
  shareLocation(ActionGroup.conversation, 'primary+shift+O'),
  newPoll(ActionGroup.conversation, 'primary+shift+Y'),
  searchChat(ActionGroup.conversation, 'primary+F'),
  nextHit(ActionGroup.conversation, 'primary+G'),
  previousHit(ActionGroup.conversation, 'primary+shift+G'),

  previousMessage(ActionGroup.message, 'alt+K', apple: 'primary+alt+K'),
  nextMessage(ActionGroup.message, 'alt+J', apple: 'primary+alt+J'),
  copyMessage(ActionGroup.message, 'primary+C'),
  react(ActionGroup.message, 'alt+R', apple: 'primary+alt+R'),
  reply(ActionGroup.message, 'alt+A', apple: 'primary+alt+A'),
  replyInThread(
    ActionGroup.message,
    'alt+shift+A',
    apple: 'primary+alt+shift+A',
  ),
  editLastMessage(ActionGroup.message, 'alt+B', apple: 'primary+alt+B'),
  deleteMessage(ActionGroup.message, 'alt+X', apple: 'primary+alt+X'),
  pinMessage(ActionGroup.message, 'alt+T', apple: 'primary+alt+T'),
  showAnswered(ActionGroup.message, 'alt+O', apple: 'primary+alt+O'),
  messageDetails(ActionGroup.message, 'primary+I'),
  reportMessage(
    ActionGroup.message,
    'alt+shift+R',
    apple: 'primary+alt+shift+R',
  ),
  retryFailed(ActionGroup.message, 'alt+W', apple: 'primary+alt+E'),
  takeBackFailed(
    ActionGroup.message,
    'alt+shift+Z',
    apple: 'primary+alt+shift+Z',
  ),
  undo(ActionGroup.message, 'alt+Z', apple: 'primary+alt+Z'),
  openAttachment(ActionGroup.message, 'alt+V', apple: 'primary+Y'),
  saveAttachment(ActionGroup.message, 'primary+S'),
  shareAttachment(ActionGroup.message, 'primary+shift+S'),
  forward(ActionGroup.message, 'alt+shift+F', apple: 'primary+alt+shift+F'),
  zoomIn(ActionGroup.message, 'primary++'),
  zoomOut(ActionGroup.message, 'primary+-'),
  zoomToFit(ActionGroup.message, 'primary+0'),
  playVoiceMessage(ActionGroup.message, 'alt+P', apple: 'primary+alt+P'),
  playbackSpeed(
    ActionGroup.message,
    'alt+shift+S',
    apple: 'primary+alt+shift+S',
  ),
  showPlaying(ActionGroup.message, 'alt+shift+O', apple: 'primary+alt+shift+O'),
  stopPlaying(ActionGroup.message, 'alt+shift+X', apple: 'primary+alt+shift+X'),
  openLastMail(ActionGroup.message, 'alt+M', apple: 'primary+shift+M'),

  openAccount(ActionGroup.app, 'primary+shift+A'),
  openAppearance(ActionGroup.app, 'primary+,'),
  openIgnored(ActionGroup.app, 'alt+shift+I', apple: 'primary+alt+shift+I'),
  toggleBrightness(ActionGroup.app, 'alt+D', apple: 'primary+alt+L'),
  lock(ActionGroup.app, 'primary+shift+L'),
  openShortcuts(ActionGroup.app, 'primary+/'),
  closeWindow(ActionGroup.app, 'primary+W'),
  minimizeWindow(ActionGroup.app, 'primary+M'),
  toggleFullScreen(ActionGroup.app, 'F11'),

  openWorkplaceChats.keyless(ActionGroup.app),
  eraseDevice.keyless(ActionGroup.app);

  const AppAction(this.group, this._defaultCombo, {String? apple})
    : _appleCombo = apple ?? _defaultCombo;

  /// Found in the palette, and people can give it a combination.
  const AppAction.keyless(this.group)
    : _defaultCombo = null,
      _appleCombo = null;

  /// Not built yet. Such an action keeps its keys, but nobody is shown it:
  /// a command that never works would be a promise nobody keeps.
  static const _planned = {highlightLane, openLastMail, openAppearance};

  /// Whether some screen has this action.
  bool get isOffered => !_planned.contains(this);

  /// About the window, so there is nothing to do on a phone.
  bool get isForWindow =>
      this == closeWindow || this == minimizeWindow || this == toggleFullScreen;

  /// Only on a device that somebody else manages.
  bool get isForWorkplace => this == openWorkplaceChats || this == eraseDevice;

  final ActionGroup group;
  final String? _defaultCombo;

  /// On a Mac, Option with a letter types a character, such as the tilde of a
  /// Spanish n, and Option with an arrow to the side jumps over a word. The
  /// field keeps both, so Command comes in addition.
  final String? _appleCombo;

  /// Null for one that has none at first.
  KeyCombo? defaultCombo({required bool isApple}) =>
      switch (isApple ? _appleCombo : _defaultCombo) {
        null => null,
        final combo => KeyCombo.tryParse(combo)!,
      };
}
