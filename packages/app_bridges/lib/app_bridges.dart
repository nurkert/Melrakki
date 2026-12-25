// SPDX-License-Identifier: AGPL-3.0-or-later

/// The interface to a bridge, the profiles of the bots that speak for bridges,
/// and what their messages mean.
library;

export 'src/bot_command.dart';
export 'src/bot_message.dart';
export 'src/bot_profile.dart';
export 'src/bot_reply.dart';
export 'src/bot_room.dart';
export 'src/bot_talk.dart' show AccountList, BotTalk;
export 'src/bridge_text.dart';
export 'src/connector.dart';
export 'src/entry.dart';
export 'src/fail_reason.dart';
export 'src/profile_book.dart';
export 'src/profile_reader.dart' show ProfileException;
export 'src/reply_reader.dart' show ReplyReader;
export 'src/safe_pattern.dart';
export 'src/sign_in.dart';
export 'src/web_page.dart' show WebPage, WebSource, WebValue;
