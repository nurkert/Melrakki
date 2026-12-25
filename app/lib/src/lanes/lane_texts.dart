// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';
import '../shared/chat_texts.dart';
import 'lanes_controller.dart';

/// Lanes in words. A thread has no name of its own, so it is called after a
/// message, see [LanesView.nameOf]. That is what somebody else wrote: it is cut,
/// cleaned like a name, and never stands alone where it could pass for a word
/// of the app.
extension LaneTexts on AppLocalizations {
  static const _short = 24;
  static const _long = 80;

  /// The words of the message without marks around them. Null if there are none.
  String? _words(Message? named, int longest) {
    if (named == null) return null;
    final words = cleanName(content(named.content), longest: longest);
    return words.isEmpty ? null : words;
  }

  /// For a tab: a few words.
  String laneName(LanesView lanes, String? threadId) => threadId == null
      ? laneMain
      : _words(lanes.nameOf(threadId), _short) ?? laneThread;

  /// The first letter of the name, if it begins with one.
  String? laneLetter(LanesView lanes, String threadId) {
    final name = _words(lanes.nameOf(threadId), _short);
    if (name == null) return null;
    final first = String.fromCharCode(name.runes.first);
    return RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(first)
        ? _capital(first)
        : null;
  }

  /// Some letters become two, for which there is no room.
  static String _capital(String letter) {
    final large = letter.toUpperCase();
    return large.runes.length == 1 ? large : letter;
  }

  /// The thread inside a sentence, or alone where it has to say that it is one.
  /// If another one begins with the same words, who began it and when is said
  /// as well.
  String laneTitle(BuildContext context, LanesView lanes, String? threadId) {
    if (threadId == null) return laneMain;
    final named = lanes.nameOf(threadId);
    final words = _words(named, _long);
    if (named != null && lanes.hasTwin(threadId)) {
      return laneTwin(
        words == null ? laneThread : laneNamed('\u2068$words\u2069'),
        sender(named),
        moment(context, named.time, DateTime.now()),
      );
    }
    return words == null ? laneThread : laneNamed('\u2068$words\u2069');
  }

  /// All that a tab says.
  String laneSpoken(BuildContext context, LanesView lanes, LaneTab tab) => [
    laneTitle(context, lanes, tab.threadId),
    if (tab.unread > 0) unread(tab.unread),
  ].join(', ');

  /// What stands in the empty field. Without tabs there is only one place.
  String fieldLabel(LanesView lanes) => switch (lanes.selected) {
    null => messageField,
    LaneTab(threadId: null) => laneMainField,
    LaneTab(:final threadId?) => switch (_words(
      lanes.nameOf(threadId),
      _short,
    )) {
      null => threadField,
      final words => threadFieldNamed('\u2068$words\u2069'),
    },
  };

  String sendLabel(LanesView lanes) => switch (lanes.selected) {
    null => send,
    LaneTab(threadId: null) => laneMainSend,
    LaneTab() => threadSend,
  };

  /// Above a message of a thread.
  String threadLine(LanesView lanes, String threadId) =>
      switch (_words(lanes.nameOf(threadId), _short)) {
        null => threadCaption,
        final words => laneNamed('\u2068$words\u2069'),
      };

  /// Where something goes that is shown once more before it is sent.
  String goesTo(
    BuildContext context,
    String chatName,
    LanesView lanes,
    String? threadId,
  ) => threadId == null && lanes.tabs.isEmpty
      ? sendTo(chatName)
      : sendToThread(chatName, laneTitle(context, lanes, threadId));
}
