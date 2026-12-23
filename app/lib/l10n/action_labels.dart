// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import 'generated/app_localizations.dart';

/// Names of actions. A new action does not compile without a name.
extension ActionLabels on AppLocalizations {
  String action(AppAction action) => switch (action) {
    AppAction.openPalette => actionOpenPalette,
    AppAction.nextConversation => actionNextConversation,
    AppAction.previousConversation => actionPreviousConversation,
    AppAction.searchList => actionSearchList,
    AppAction.focusComposer => actionFocusComposer,
    AppAction.newConversation => actionNewConversation,
    AppAction.nextLane => actionNextLane,
    AppAction.previousLane => actionPreviousLane,
    AppAction.highlightLane => actionHighlightLane,
    AppAction.finishLane => actionFinishLane,
    AppAction.previousMessage => actionPreviousMessage,
    AppAction.nextMessage => actionNextMessage,
    AppAction.react => actionReact,
    AppAction.reply => actionReply,
    AppAction.editLastMessage => actionEditLastMessage,
    AppAction.playVoiceMessage => actionPlayVoiceMessage,
    AppAction.openLastMail => actionOpenLastMail,
    AppAction.openAppearance => actionOpenAppearance,
    AppAction.toggleBrightness => actionToggleBrightness,
    AppAction.lock => actionLock,
    AppAction.openShortcuts => actionOpenShortcuts,
    AppAction.closeWindow => actionCloseWindow,
    AppAction.minimizeWindow => actionMinimizeWindow,
    AppAction.toggleFullScreen => actionToggleFullScreen,
  };

  String actionGroup(ActionGroup group) => switch (group) {
    ActionGroup.navigation => actionGroupNavigation,
    ActionGroup.conversation => actionGroupConversation,
    ActionGroup.message => actionGroupMessage,
    ActionGroup.app => actionGroupApp,
  };
}
