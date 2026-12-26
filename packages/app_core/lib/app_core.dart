// SPDX-License-Identifier: AGPL-3.0-or-later

/// Shared models, errors, settings and the action registry. Depends on no
/// other package of this workspace.
library;

export 'src/actions/action_registry.dart';
export 'src/actions/app_action.dart';
export 'src/actions/key_combo.dart';
export 'src/actions/key_rules.dart';
export 'src/actions/keymap.dart';
export 'src/chat/account.dart';
export 'src/chat/attachment.dart';
export 'src/chat/browser_sign_in.dart';
export 'src/chat/chat.dart';
export 'src/chat/chat_link.dart';
export 'src/chat/chat_settings.dart';
export 'src/chat/directory.dart';
export 'src/chat/draft.dart';
export 'src/chat/geo_point.dart';
export 'src/chat/kept_chats.dart';
export 'src/chat/message.dart';
export 'src/chat/message_change.dart';
export 'src/chat/names.dart';
export 'src/chat/own_identity.dart';
export 'src/chat/send_target.dart';
export 'src/chat/timeline.dart';
export 'src/chat/typed_place.dart';
export 'src/chat/values.dart' show sameEntries, sameItems;
export 'src/chat/web_links.dart';
export 'src/ids.g.dart';
export 'src/lanes/lane.dart';
export 'src/notices/news.dart';
export 'src/notices/notice.dart';
export 'src/notices/notice_keeper.dart';
export 'src/profile/device_profile.dart';
export 'src/search/message_search.dart';
export 'src/search/search_index.dart';
export 'src/search/search_query.dart';
export 'src/search/search_text.dart' show SearchText;
export 'src/sharing/shared_merge.dart';
export 'src/sharing/shared_record.dart' hide latestTimes;
export 'src/time/wall_time.dart';
