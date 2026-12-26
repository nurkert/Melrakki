// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';

/// The symbol of an action, the same as on its button or in its menu. A new
/// action does not compile without one.
AppIconData iconOf(AppAction action) => switch (action) {
  AppAction.openPalette ||
  AppAction.searchList ||
  AppAction.searchChat => AppIcons.search,
  AppAction.goBack => AppIcons.back,
  AppAction.nextConversation ||
  AppAction.nextMessage ||
  AppAction.scrollDown ||
  AppAction.toNewest ||
  AppAction.previousHit => AppIcons.below,
  AppAction.previousConversation ||
  AppAction.previousMessage ||
  AppAction.scrollUp ||
  AppAction.scrollToTop ||
  AppAction.showBars ||
  AppAction.nextHit => AppIcons.above,
  AppAction.newConversation || AppAction.editLastMessage => AppIcons.edit,
  AppAction.nextLane ||
  AppAction.previousLane ||
  AppAction.laneMenu ||
  AppAction.replyInThread ||
  AppAction.highlightLane => AppIcons.thread,
  AppAction.finishLane => AppIcons.check,
  AppAction.openPins || AppAction.pinMessage => AppIcons.pin,
  AppAction.markUnread => AppIcons.unread,
  AppAction.muteChat => AppIcons.bellOff,
  AppAction.chatDetails || AppAction.messageDetails => AppIcons.info,
  AppAction.attachFiles => AppIcons.clip,
  AppAction.openAttachment => AppIcons.open,
  AppAction.saveAttachment => AppIcons.save,
  AppAction.shareAttachment => AppIcons.share,
  AppAction.forward => AppIcons.forward,
  AppAction.zoomIn => AppIcons.plus,
  AppAction.zoomOut => AppIcons.minus,
  AppAction.zoomToFit => AppIcons.picture,
  AppAction.copyMessage => AppIcons.copy,
  AppAction.react => AppIcons.smile,
  AppAction.reply || AppAction.showAnswered => AppIcons.reply,
  AppAction.deleteMessage || AppAction.eraseDevice => AppIcons.trash,
  AppAction.reportMessage => AppIcons.flag,
  AppAction.retryFailed || AppAction.undo => AppIcons.retry,
  AppAction.takeBackFailed || AppAction.closeWindow => AppIcons.close,
  AppAction.recordVoiceMessage => AppIcons.mic,
  AppAction.shareLocation => AppIcons.place,
  AppAction.newPoll => AppIcons.poll,
  AppAction.playVoiceMessage => AppIcons.play,
  AppAction.playbackSpeed => AppIcons.clock,
  AppAction.showPlaying => AppIcons.sound,
  AppAction.stopPlaying => AppIcons.soundOff,
  AppAction.openLastMail => AppIcons.mail,
  AppAction.openAccount => AppIcons.person,
  AppAction.openAppearance => AppIcons.sun,
  AppAction.openIgnored => AppIcons.eyeOff,
  AppAction.toggleBrightness => AppIcons.moon,
  AppAction.lock => AppIcons.lock,
  AppAction.openWorkplaceChats => AppIcons.check,
  AppAction.focusComposer || AppAction.openShortcuts => AppIcons.keys,
  AppAction.minimizeWindow => AppIcons.minimize,
  AppAction.toggleFullScreen => AppIcons.maximize,
};
