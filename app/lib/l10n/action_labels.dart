// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import 'generated/app_localizations.dart';

/// Names of actions. A new action does not compile without a name.
extension ActionLabels on AppLocalizations {
  String action(AppAction action) => switch (action) {
    AppAction.openPalette => actionOpenPalette,
    AppAction.goBack => back,
    AppAction.nextConversation => actionNextConversation,
    AppAction.previousConversation => actionPreviousConversation,
    AppAction.searchList => actionSearchList,
    AppAction.focusComposer => actionFocusComposer,
    AppAction.newConversation => actionNewConversation,
    AppAction.nextLane => actionNextLane,
    AppAction.previousLane => actionPreviousLane,
    AppAction.highlightLane => actionHighlightLane,
    AppAction.finishLane => actionFinishLane,
    AppAction.scrollUp => actionScrollUp,
    AppAction.scrollDown => actionScrollDown,
    AppAction.scrollToTop => actionScrollToTop,
    AppAction.toNewest => toNewest,
    AppAction.openPins => actionOpenPins,
    AppAction.markUnread => actionMarkUnread,
    AppAction.muteChat => actionMuteChat,
    AppAction.chatDetails => actionChatDetails,
    AppAction.showBars => actionShowBars,
    AppAction.attachFiles => actionAttachFiles,
    AppAction.searchChat => actionSearchChat,
    AppAction.nextHit => actionNextHit,
    AppAction.previousHit => actionPreviousHit,
    AppAction.previousMessage => actionPreviousMessage,
    AppAction.nextMessage => actionNextMessage,
    AppAction.copyMessage => actionCopyMessage,
    AppAction.react => actionReact,
    AppAction.reply => actionReply,
    AppAction.replyInThread => actionReplyInThread,
    AppAction.laneMenu => actionLaneMenu,
    AppAction.editLastMessage => actionEditLastMessage,
    AppAction.deleteMessage => actionDeleteMessage,
    AppAction.pinMessage => actionPinMessage,
    AppAction.showAnswered => actionShowAnswered,
    AppAction.messageDetails => actionMessageDetails,
    AppAction.reportMessage => actionReportMessage,
    AppAction.retryFailed => actionRetryFailed,
    AppAction.takeBackFailed => actionTakeBackFailed,
    AppAction.undo => actionUndo,
    AppAction.openAttachment => actionOpenAttachment,
    AppAction.saveAttachment => actionSaveAttachment,
    AppAction.shareAttachment => actionShareAttachment,
    AppAction.forward => actionForward,
    AppAction.zoomIn => actionZoomIn,
    AppAction.zoomOut => actionZoomOut,
    AppAction.zoomToFit => actionZoomToFit,
    AppAction.recordVoiceMessage => actionRecordVoiceMessage,
    AppAction.shareLocation => actionShareLocation,
    AppAction.newPoll => actionNewPoll,
    AppAction.playVoiceMessage => actionPlayVoiceMessage,
    AppAction.playbackSpeed => actionPlaybackSpeed,
    AppAction.showPlaying => actionShowPlaying,
    AppAction.stopPlaying => actionStopPlaying,
    AppAction.openLastMail => actionOpenLastMail,
    AppAction.openAccount => actionOpenAccount,
    AppAction.openAppearance => actionOpenAppearance,
    AppAction.openIgnored => actionOpenIgnored,
    AppAction.toggleBrightness => actionToggleBrightness,
    AppAction.lock => actionLock,
    AppAction.openWorkplaceChats => actionOpenWorkplaceChats,
    AppAction.eraseDevice => actionEraseDevice,
    AppAction.openShortcuts => actionOpenShortcuts,
    AppAction.closeWindow => actionCloseWindow,
    AppAction.minimizeWindow => actionMinimizeWindow,
    AppAction.toggleFullScreen => actionToggleFullScreen,
  };

  /// The names of [held] on a keyboard of this system.
  List<String> modifiers(Set<KeyModifier> held, {required bool onApple}) => [
    // Apple's order in menus.
    for (final modifier
        in onApple
            ? const [
                KeyModifier.control,
                KeyModifier.alt,
                KeyModifier.shift,
                KeyModifier.primary,
              ]
            : KeyModifier.values)
      if (held.contains(modifier))
        switch (modifier) {
          KeyModifier.primary => onApple ? '⌘' : keyControl,
          KeyModifier.control => onApple ? '⌃' : keyControl,
          KeyModifier.alt => onApple ? '⌥' : keyAlt,
          KeyModifier.shift => onApple ? '⇧' : keyShift,
        },
  ];

  /// The keys of [combo] as they stand on a keyboard of this system.
  List<String> keys(KeyCombo? combo, {required bool onApple}) => [
    if (combo != null) ...[
      ...modifiers(combo.modifiers, onApple: onApple),
      switch (combo.key) {
        'ArrowUp' => '↑',
        'ArrowDown' => '↓',
        'ArrowLeft' => '←',
        'ArrowRight' => '→',
        'PageUp' => onApple ? '⇞' : keyPageUp,
        'PageDown' => onApple ? '⇟' : keyPageDown,
        'Home' => onApple ? '↖' : keyHome,
        'End' => onApple ? '↘' : keyEnd,
        final key => key,
      },
    ],
  ];

  String actionGroup(ActionGroup group) => switch (group) {
    ActionGroup.navigation => actionGroupNavigation,
    ActionGroup.conversation => actionGroupConversation,
    ActionGroup.message => actionGroupMessage,
    ActionGroup.app => actionGroupApp,
  };
}
