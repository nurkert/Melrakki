// SPDX-License-Identifier: AGPL-3.0-or-later

/// What a workplace device may keep: for each feature, and for every table,
/// column, kind of value and file.
///
/// The barriers in `lib/src/workplace.dart` keep other chats, invitations and
/// secrets out, `lib/src/kept_days.dart` takes out what is too old.
/// `kept_tables_test.dart` here and `workplace_test.dart` of the app compare
/// this list with the databases as they are really opened. So whoever adds a
/// table, a column or a kind has to say here why a workplace device may have
/// it, and when it goes. If there is no good answer, it must not be stored
/// there: see [howToList].
///
/// It imports nothing, so that the app can read it.
library;

typedef Kept = ({String feature, String offered, String stored, String goes});

const List<Kept> keptOnWorkplaceDevice = [
  (
    feature: 'Profile and the chosen days',
    offered: 'yes',
    stored: 'profile, in the main database',
    goes: 'with everything',
  ),
  (
    feature: 'Chosen chats',
    offered: 'only there',
    stored: 'kept_chats: IDs; the names to choose from are never stored',
    goes: 'when taken out, or at sign-out',
  ),
  (
    feature: 'Messages and their keys',
    offered: 'of chosen chats',
    stored: 'the tables of the SDK, the search, files',
    goes: 'after the days, or with the chat; keys are shortened',
  ),
  (
    feature: 'Which keys were there',
    offered: 'not shown',
    stored: 'kept_keys: ID, arrival and first index, also of deleted ones',
    goes: 'with the chat',
  ),
  (
    feature: 'Latest known time',
    offered: 'not shown',
    stored: 'one time and how long the computer ran then, for the days',
    goes: 'at sign-out',
  ),
  (
    feature: 'What the app remembers',
    offered: 'yes',
    stored:
        'local, in the main database: open chat, recordings, notices, '
        'heard voice messages, the thread of an empty field, an unfinished poll',
    goes:
        'with the chat; heard ones, the thread and the poll after the days as '
        'well',
  ),
  (
    feature: 'Threads, lanes',
    offered: 'yes',
    stored: 'thread_events, thread_state, lanes, lane_columns: IDs and columns',
    goes: 'with the message or the chat; notes on lanes after the days',
  ),
  (
    feature: 'Reading of single lanes',
    offered: 'yes',
    stored: 'actions: the lane and the last read event, until the server knows',
    goes: 'once told; if refused, when that lane or all is read further',
  ),
  (
    feature: 'Polls',
    offered: 'yes',
    stored: 'as messages; one that is not finished in local, see above',
    goes: 'with the message',
  ),
  (
    feature: 'Stickers of others, packs of a chosen chat',
    offered: 'in that chat',
    stored: 'files, as others',
    goes: 'with the message or the chat',
  ),
  (feature: 'Own stickers', offered: 'no', stored: 'nothing', goes: ''),
  (
    feature: 'Place',
    offered: 'read, and typed coordinates; the system is not asked',
    stored: 'as messages',
    goes: 'with the message',
  ),
  (
    feature: 'Link previews',
    offered: 'none shown, none fetched',
    stored: 'nothing',
    goes: '',
  ),
  (
    feature: 'Rule of the account for previews of media',
    offered: 'respected',
    stored: 'account data m.media_preview_config',
    goes: 'at sign-out',
  ),
  (
    feature: 'Scheduled messages',
    offered: 'for chosen chats; others are dropped before anybody sees them',
    stored: 'scheduled, only own ones of this device',
    goes: 'sent, cancelled, or with the chat after a question',
  ),
  (
    feature: 'Texts of voice messages',
    offered: 'yes',
    stored: 'transcripts',
    goes: 'with the message',
  ),
  (
    feature: 'Language model',
    offered: 'yes',
    stored: 'models',
    goes: 'by hand, or with everything',
  ),
  (
    feature: 'Shared drafts, pins and shortcuts',
    offered: 'no; its own drafts stay there',
    stored: 'shared, never sent',
    goes: 'sent, deleted, or after the days',
  ),
  (
    feature: 'Pinned chats',
    offered: 'only there',
    stored: 'shared',
    goes: 'with the chat, or at sign-out',
  ),
  (
    feature: 'GIF from the keyboard',
    offered: 'yes',
    stored: 'as files',
    goes: 'with the message',
  ),
];

/// The first two are cut down to the chosen chats before they are stored.
const keptAccountData = {
  'm.direct',
  'm.push_rules',
  'm.ignored_user_list',
  // One setting, by the name that Element still uses as well.
  'm.media_preview_config',
  'io.element.msc4278.media_preview_config',
};

/// The same for one chosen chat.
const keptChatAccountData = {
  'm.fully_read',
  'm.tag',
  'm.marked_unread',
  'com.famedly.marked_unread',
  // Whether pictures of others appear there by themselves, by both names.
  'm.media_preview_config',
  'io.element.msc4278.media_preview_config',
};

/// A table: why it may be there, when its rows go, and what each column holds.
typedef KeptTable = ({String why, String goes, Map<String, String> columns});

/// By the name of the database.
const Map<String, Map<String, KeptTable>> keptTables = {
  'app': {
    'profile': (
      why: 'whose device this is',
      goes: 'with everything',
      columns: {'kind': 'see keptKinds', 'days': 'how long messages stay'},
    ),
    'local': (
      why: 'what the app remembers',
      goes: 'with the chat; all of it with the account',
      columns: {
        'name':
            'the name of a value, see keptKinds; some with the ID of a chat',
        'value': 'the value',
      },
    ),
    'shortcuts': (
      why: 'the keys that the user has chosen',
      goes: 'with everything',
      columns: {
        'id': 'of this row',
        'account_id': 'empty here',
        'system': 'the kind of computer',
        'action': 'the command',
        'combo': 'the keys',
        'version': 'how often it was changed',
        'changed_at': 'when',
        'device_id': 'empty here',
        'is_deleted': 'yes or no',
      },
    ),
  },
  'matrix': {
    'box_client': (
      why: 'the session with the server',
      goes: 'at sign-out',
      columns: {
        'k': 'the name of a value, see keptKinds',
        'v': 'the value: address of the server, token, IDs, place in the news, keys of this device',
      },
    ),
    'box_account_data': (
      why: 'rules and lists of the account',
      goes: 'at sign-out',
      columns: {
        'k': 'one of keptAccountData',
        'v': 'the content, lists cut down to the chosen chats',
      },
    ),
    'box_rooms': (
      why: 'the chosen chats',
      goes: 'with the chat',
      columns: {
        'k': 'ID of the chat',
        'v': 'numbers, members it is named after, last event',
      },
    ),
    'box_to_device_queue': (
      why: 'keys that could not be sent yet',
      goes: 'once sent, or at sign-out',
      columns: {
        'k': 'a number',
        'v': 'the encrypted messages and for whose devices they are',
      },
    ),
    'box_preload_room_states': (
      why: 'name, picture, rights and other state of a chosen chat',
      goes: 'with the chat',
      columns: {
        'k': 'IDs of the chat, kind and key of the state',
        'v': 'the event',
      },
    ),
    'box_non_preload_room_states': (
      why: 'other state of a chosen chat',
      goes: 'with the chat',
      columns: {
        'k': 'IDs of the chat, kind and key of the state',
        'v': 'the event',
      },
    ),
    'box_room_members': (
      why: 'who is in a chosen chat',
      goes: 'with the chat',
      columns: {
        'k': 'IDs of the chat and the person',
        'v': 'the event with name and picture',
      },
    ),
    'box_room_account_data': (
      why: 'what the user has noted about a chosen chat',
      goes: 'with the chat',
      columns: {
        'k': 'ID of the chat and one of keptChatAccountData',
        'v': 'the content, without what other apps have added',
      },
    ),
    'box_inbound_group_session': (
      why: 'keys of the messages in chosen chats',
      goes: 'after the days, shortened before, or with the chat',
      columns: {
        'k': 'ID of the session',
        'v': 'the key, from the oldest message that is kept',
      },
    ),
    'box_inbound_group_sessions_upload_queue': (
      why: 'keys that the backup has not got yet',
      goes: 'once there, or with the key',
      columns: {'k': 'ID of the session', 'v': 'ID of the chat'},
    ),
    'box_outbound_group_session': (
      why: 'the key for the own messages in a chosen chat',
      goes: 'with the chat; soon replaced by the next',
      columns: {'k': 'ID of the chat', 'v': 'the key and who has it'},
    ),
    'box_olm_session': (
      why: 'sessions between devices, in which the keys come',
      goes: 'at sign-out',
      columns: {
        'k': 'public key of the other device, also of somebody in no chosen chat',
        'v': 'the session, without a name',
      },
    ),
    'box_user_device_keys': (
      why: 'nothing: only earlier versions of the SDK have used it',
      goes: 'stays empty',
      columns: {
        'k': 'IDs of the person and the device',
        'v': 'public keys and the name of the device',
      },
    ),
    'box_user_device_keys_outdated': (
      why: 'nothing: only earlier versions of the SDK have used it',
      goes: 'stays empty',
      columns: {'k': 'ID of the person', 'v': 'yes or no'},
    ),
    'box_cross_signing_keys': (
      why: 'nothing: only earlier versions of the SDK have used it',
      goes: 'stays empty',
      columns: {
        'k': 'ID of the person and the public key',
        'v': 'public keys with signatures',
      },
    ),
    'box_ssss_cache': (
      why: 'nothing: secrets of the identity never come here',
      goes: 'stays empty',
      columns: {'k': 'the name of a secret', 'v': 'the secret'},
    ),
    'box_presences': (
      why: 'nothing: who is there is not taken',
      goes: 'stays empty',
      columns: {'k': 'ID of the person', 'v': 'the state'},
    ),
    'box_timeline_fragments': (
      why: 'the order of the messages in a chosen chat',
      goes: 'with the chat',
      columns: {
        'k': 'ID of the chat',
        'v': 'IDs of the messages and the place further back',
      },
    ),
    'box_events': (
      why: 'messages in chosen chats',
      goes: 'after the days or with the chat',
      columns: {
        'k': 'IDs of the chat and the message',
        'v': 'the message, opened',
      },
    ),
    'box_seen_device_ids': (
      why: 'against swapped devices',
      goes: 'when nobody shares a chosen chat with them any more',
      columns: {
        'k': 'IDs of the person and the device',
        'v': 'its public keys',
      },
    ),
    'box_seen_device_keys': (
      why: 'against swapped devices',
      goes: 'when nobody shares a chosen chat with them any more',
      columns: {'k': 'a public key', 'v': 'ID of the device'},
    ),
    'box_last_sent_olm_messages': (
      why: 'what to send again to a device that could not read it',
      goes: 'when nobody shares a chosen chat with them any more',
      columns: {
        'k': 'IDs of the person and the device',
        'v': 'the last message',
      },
    ),
    'box_read_receipts': (
      why: 'who has read how far in a chosen chat',
      goes: 'with the chat',
      columns: {
        'k': 'ID of the chat',
        'v': 'IDs of people and messages, times',
      },
    ),
    'box_device_keys_list': (
      why: 'whose devices are known',
      goes: 'when nobody shares a chosen chat with them any more',
      columns: {'k': 'ID of the person', 'v': 'whether that is out of date'},
    ),
    'box_user_profiles': (
      why: 'names that a chosen chat needs',
      goes: 'when nobody shares a chosen chat with them any more',
      columns: {'k': 'ID of the person', 'v': 'name and picture'},
    ),
    'search_changes': (
      why: 'rows that the search has not looked at yet',
      goes: 'in seconds',
      columns: {'seq': 'their order', 'k': 'IDs of the chat and the message'},
    ),
    'search_edits': (
      why: 'which message a change belongs to',
      goes: 'with the message',
      columns: {
        'target': 'IDs of the message',
        'edit': 'IDs of the change',
        'sender': 'who has written it',
        'time': 'when',
      },
    ),
    'search_locked': (
      why: 'messages without a key, for the search',
      goes: 'with the message, or once they open',
      columns: {
        'k': 'IDs of the chat and the message',
        'session': 'ID of the key',
      },
    ),
    'search_state': (
      why: 'how far the search is',
      goes: 'at sign-out',
      columns: {
        'name': 'the name of a value, see keptKinds',
        'value': 'a number',
      },
    ),
    'thread_events': (
      why: 'which message belongs to which thread',
      goes: 'with the message or the chat',
      columns: {
        'k': 'IDs of the chat and the message',
        'root': 'IDs of the first message',
      },
    ),
    'thread_state': (
      why: 'how far old messages were looked through',
      goes: 'at sign-out',
      columns: {'position': 'a number'},
    ),
    'sqlite_sequence': (
      why: 'numbers that are never given twice',
      goes: 'stays: it says how much there was, not what',
      columns: {'name': 'the table', 'seq': 'the last number'},
    ),
  },
  'matrix_trust': {
    'identities': (
      why: 'whose identity was confirmed or seen',
      goes: 'when nobody shares a chosen chat with them any more',
      columns: {'user_id': 'the person', 'master_key': 'the public key'},
    ),
    'full_devices': (
      why: 'devices of the user that share secrets',
      goes: 'at sign-out',
      columns: {'device_id': 'the device', 'ed25519_key': 'its public key'},
    ),
    'encrypted_rooms': (
      why: 'which chats must stay encrypted',
      goes: 'with the chat',
      columns: {'room_id': 'the chat'},
    ),
    'confirmed_senders': (
      why: 'whom a message key is from',
      goes: 'with the chat',
      columns: {
        'room_id': 'the chat',
        'session_id': 'the key',
        'user_id': 'the person',
      },
    ),
    'ended_session': (
      why: 'to finish deleting if the program is killed meanwhile',
      goes:
          'with everything else in that same step; then only the memory of '
          'the program knows who it was',
      columns: {
        'user_id': 'the account',
        'server': 'its server',
        'since': 'when',
      },
    ),
    'own_identity': (
      why: 'what is known about the identity of the user',
      goes: 'at sign-out',
      columns: {
        'name': 'the name of a value, see keptKinds',
        'value': 'public keys and IDs',
      },
    ),
    'browser_sign_in': (
      why: 'a sign-in that waits for the browser',
      goes: 'once done or given up',
      columns: {'content': 'server and random values of this one attempt'},
    ),
    'refused_devices': (
      why: 'devices of the user that get no secrets',
      goes: 'at sign-out',
      columns: {'device_id': 'the device', 'ed25519_key': 'its public key'},
    ),
    'compared_devices': (
      why: 'devices of the user that were compared',
      goes: 'at sign-out',
      columns: {'device_id': 'the device', 'ed25519_key': 'its public key'},
    ),
    'kept_chats': (
      why: 'the choice itself',
      goes: 'when taken out, or at sign-out',
      columns: {'chat_id': 'the chat', 'is_fetched': 'whether it is here'},
    ),
    'kept_keys': (
      why: 'so that a key that is gone does not come back',
      goes: 'with the chat',
      columns: {
        'room_id': 'the chat',
        'session_id': 'the key',
        'since': 'when it came',
        'first': 'the first message it may open',
      },
    ),
    'kept_events': (
      why: 'when something came whose own time cannot be believed',
      goes: 'after the days or with the chat',
      columns: {
        'room_id': 'the chat',
        'event_id': 'the message',
        'arrived': 'when it came',
      },
    ),
    'kept_clock': (
      why: 'so that a clock that was put back keeps nothing longer',
      goes: 'at sign-out',
      columns: {
        'newest': 'the latest known time',
        'uptime': 'how long the computer ran then',
      },
    ),
  },
  'matrix_work': {
    'actions': (
      why: 'what the server was not told yet',
      goes: 'once told, or with the chat',
      columns: {
        'position': 'the order',
        'id': 'against doing it twice',
        'chat_id': 'the chat',
        'kind': 'what to do, see keptKinds',
        'target': 'ID of the message',
        'value': 'what for, such as the reason, or the chosen answers',
        'has_failed': 'whether it is tried again',
        'lane': 'the thread, for reading',
      },
    ),
    'asked_chats': (
      why: 'nothing: from here nobody asks to join',
      goes: 'stays empty',
      columns: {'chat_id': 'the chat', 'name': 'the address'},
    ),
    'ended_chats': (
      why: 'to say that others have ended a chosen chat',
      goes:
          'after the days, counted from now if the server names a later time; '
          'when dismissed, or at sign-out',
      columns: {
        'chat_id': 'the chat',
        'kind': 'how, see keptKinds',
        'name': 'its name',
        'by_id': 'who has done it',
        'by_name': 'their name',
        'reason': 'why',
        'time': 'when',
      },
    ),
    'shared': (
      why: 'drafts and what else the user has made here; never sent from here',
      goes:
          'once sent or deleted, after the days, or with the chat; if others '
          'have ended that, together with ended_chats',
      columns: {
        'id': 'of this row',
        'account_id': 'the account',
        'kind': 'see keptKinds',
        'key': 'the chat',
        'value': 'the text and what it answers',
        'version': 'how often it was changed',
        'changed_at': 'when',
        'device_id': 'where',
        'is_deleted': 'yes or no',
        'seen': 'changes of other devices; none here',
        'unknown': 'what a newer version has added',
        'shared_at': 'when it was sent; never here',
        'shared_by': 'by which device; never here',
        'others': 'drafts of other devices; none here',
        'known': 'the same',
      },
    ),
    'lanes': (
      why: 'which threads the user has finished',
      goes: 'after the days or with the chat',
      columns: {
        'id': 'of this row',
        'account_id': 'the account',
        'chat_id': 'the chat',
        'kind': 'see keptKinds',
        'lane_key': 'IDs of the chat and the first message',
        'version': 'how often it was changed',
        'changed_at': 'when',
        'device_id': 'where',
        'is_deleted': 'yes or no',
        'finished_after': 'ID of the last message then',
      },
    ),
    'lane_columns': (
      why: 'so that a thread keeps its column and colour',
      goes: 'after the days or with the chat',
      columns: {
        'account_id': 'the account',
        'chat_id': 'the chat',
        'kind': 'see keptKinds',
        'lane_key': 'IDs of the chat and the first message',
        'place': 'which column',
        'used_at': 'when it got it',
      },
    ),
    'moved': (
      why: 'so that old drafts are taken over once',
      goes: 'stays: says nothing about anybody',
      columns: {'name': 'see keptKinds'},
    ),
    'sqlite_sequence': (
      why: 'numbers that are never given twice',
      goes: 'stays: it says how much there was, not what',
      columns: {'name': 'the table', 'seq': 'the last number'},
    ),
  },
  'matrix_files': {
    'files': (
      why: 'files of chosen chats that were opened or are to be sent',
      goes: 'after the days or with the chat, or when there is no room',
      columns: {
        'id': 'a number',
        'account_id': 'the account',
        'chat_id': 'the chat',
        'message_id': 'the message',
        'part': 'see keptKinds',
        'size': 'how large',
        'used_at': 'when it was opened last',
        'is_unsent': 'whether it is still to be sent',
        'source': 'its address and key, of own ones',
      },
    ),
    'pieces': (
      why: 'the content of these files',
      goes: 'with the file',
      columns: {
        'file_id': 'the file',
        'position': 'the order',
        'data': 'the bytes',
      },
    ),
    'unfinished': (
      why: 'files that are only half here',
      goes: 'at the next start',
      columns: {'id': 'the file'},
    ),
    'written_chats': (
      why: 'whose files are looked for when a chat goes',
      goes: 'with the chat',
      columns: {'account_id': 'the account', 'chat_id': 'the chat'},
    ),
    'sqlite_sequence': (
      why: 'numbers that are never given twice',
      goes: 'stays: it says how much there was, not what',
      columns: {'name': 'the table', 'seq': 'the last number'},
    ),
  },
  'matrix_search': {
    'meta': (
      why: 'which index this is',
      goes: 'with the index, at sign-out',
      columns: {
        'name': 'the name of a value, see keptKinds',
        'value': 'a random ID and a version',
      },
    ),
    'places': (
      why: 'chats and people, for the search',
      goes: 'after the days or with the chat',
      columns: {'id': 'a number', 'place': 'ID of the chat or the person'},
    ),
    'items': (
      why: 'which message a text belongs to',
      goes: 'with the message',
      columns: {
        'id': 'the time, made a number',
        'place': 'the chat',
        'item': 'ID of the message',
      },
    ),
    'texts': (
      why: 'the search itself, made of the tables below',
      goes: 'with the message',
      columns: {
        'words': 'the text',
        'parts': 'the same in parts',
        'scope': 'chat and person as numbers',
      },
    ),
    'texts_config': (
      why: 'settings of the search',
      goes: 'stays: says nothing about anybody',
      columns: {'k': 'the name', 'v': 'the value'},
    ),
    'texts_content': (
      why: 'the texts of the messages',
      goes: 'with the message',
      columns: {
        'id': 'the message',
        'c0': 'the text',
        'c1': 'the same in parts',
        'c2': 'chat and person as numbers',
      },
    ),
    'texts_data': (
      why: 'the words and where they stand',
      goes: 'with the message',
      columns: {'id': 'a number', 'block': 'the words'},
    ),
    'texts_docsize': (
      why: 'how long the texts are',
      goes: 'with the message',
      columns: {'id': 'the message', 'sz': 'how many words'},
    ),
    'texts_idx': (
      why: 'where a word stands in texts_data',
      goes: 'with the message',
      columns: {
        'segid': 'a number',
        'term': 'the beginning of a word',
        'pgno': 'a number',
      },
    ),
  },
};

/// The names of values, or the kinds of rows, in tables that hold several. By
/// database and table. The app adds the ID of a chat to a name that ends in a
/// colon.
const Map<String, Map<String, String>> keptKinds = {
  'matrix.box_client': {
    'version': 'of the tables',
    'homeserver_url': 'the server',
    'token': 'of the session',
    'token_expires_at': 'its end',
    'refresh_token': 'for the next one',
    'oidc_client_id': 'as what the app signed in',
    'user_id': 'the account',
    'device_id': 'this device',
    'device_name': 'its name',
    'prev_batch': 'where the news go on',
    'olm_account': 'the own keys of this device',
    'sync_filter_id': 'not used: the choice of chats is sent each time',
    'custom_cache_get_versions': 'what the server can do',
    'custom_cache_well_known': 'the address of the server',
    'custom_cache_media_config': 'how large a file may be',
    'custom_cache_auth_metadata': 'where to sign in',
  },
  'matrix.search_state': {
    'index': 'which index belongs to it',
    'reading': 'a version',
    'backlog': 'how far old messages were read',
  },
  'matrix_search.meta': {
    'id': 'random, for which messages it was made',
    'rules': 'a version',
  },
  'matrix_trust.own_identity': {
    'proven': 'the public key that was proven',
    'pending': 'a public key that is being made',
    'former': 'IDs of recovery keys that were in use before',
    'shown': 'ID of the recovery key that was shown last',
    'restored': 'the version of the backup',
    'unlisted': 'whether the server knows this device',
  },
  'matrix_work.actions': {
    'delete': 'a message',
    'takeBackReaction': 'an own one',
    'pin': 'a message',
    'unpin': 'a message',
    'read': 'how far',
    'markUnread': 'the chat',
    'vote': 'a choice in a poll, for the second in which it can change',
  },
  'matrix_work.ended_chats': {
    'removed': 'by somebody',
    'banned': 'by somebody',
    'refused': 'never here: nobody asks to join',
  },
  'matrix_work.shared': {
    'drafts': 'only for chosen chats',
    'pins': 'only of chosen chats',
    'shortcuts': 'not used yet',
  },
  'matrix_work.lanes': _laneKinds,
  'matrix_work.lane_columns': _laneKinds,
  'matrix_work.moved': {'drafts': 'they were taken over'},
  'matrix_files.files': {
    'preview': 'a small picture',
    'full': 'the file',
    'linkPicture': 'never here: previews are cut out of every message',
  },
  'app.profile': {'personal': 'never here', 'workplace': 'always here'},
  'app.local': {
    'account': 'ID of the account all of it belongs to',
    'open_chat': 'the chat that is open',
    'held_unread': 'the chat that stays unread though it is open',
    'recent_chats': 'opened last',
    'recent_commands': 'used last',
    'recent_emoji': 'used last',
    'voice:': 'a recording that is not sent, by its chat',
    'voice_speed': 'a number',
    'voices_heard':
        'IDs and times of voice messages; go after the days and with any chat',
    'voices_since': 'a time',
    'deleting:':
        'IDs of messages whose deletion can still be taken back, by their chat',
    'notices_before:': 'how loud a chat was before it was muted',
    'notice_level': 'how much a notice shows',
    'notice_asked': 'whether the user was asked',
    'notice_ids': 'numbers of shown notices and their chats',
    'issues:': 'which notes on a chat were read',
    'identity_later': 'a note that was put off',
    'link_previews': 'never here: this device shows none and has no switch',
    'link_previews_encrypted': 'the same',
    'thread:':
        'ID of the thread that an empty field writes to, and when it was '
        'chosen, by its chat; goes after the days as well',
    'poll:':
        'a new poll that is not finished, and when it was written, by its chat; '
        'goes after the days as well',
    'pollChange:': 'the same for an own poll that is being changed',
    'draft:': 'of an earlier version, never here',
    'draftFor:': 'the same',
    'draftBehind:': 'the same',
    'draftBehindFor:': 'the same',
  },
};

const _laneKinds = {
  'main': 'not stored',
  'service': 'not used yet',
  'thread': 'a thread',
  'sender': 'not used yet',
  'topic': 'not used yet',
  'order': 'not used yet',
};

/// The files of the app beside each other: what may lie in the folder of the
/// vault and next to it. A database may have `-wal` and `-shm` while it is
/// open. A star stands for any name.
const keptFiles = {
  'vault/<database>': 'the databases above, encrypted',
  'vault/<database>-wal': 'their journals, encrypted; gone after the lock',
  'vault/<database>-shm': 'numbers for the journals; gone after the lock',
  'vault/*.slot': 'the locked keys, one file for each way in',
  'vault/attempts.json': 'how often a passphrase was wrong',
  'vault.lock': 'empty: whether the app is running',
  'vault.unfinished': 'empty: a vault that is being made or erased',
  'brightness': 'light or dark, needed before the vault opens',
  'copies':
      'files opened in another program, not encrypted; until any chat is taken '
      'out, the session ends or the app locks',
};

/// Whether [file] is one that [name] in [keptFiles] stands for.
bool fitsKept(String name, String file) {
  // The vault names its own database, the account names the others.
  final databases = [
    for (final database in keptTables.keys)
      database == 'app' ? r'app\.db' : database,
  ];
  final pattern = RegExp.escape(name)
      .replaceAll(r'\*', '[^/]+')
      .replaceAll('<database>', '(${databases.join('|')})');
  return RegExp('^$pattern\$').hasMatch(file);
}

/// What to do when a test finds something that is not listed.
const howToList =
    'Something is stored that packages/app_matrix/test/support/kept_tables.dart '
    'does not name, or it names something that is not there any more.\n'
    'If a workplace device may keep it, add it there with the reason and when it '
    'goes, make it go then (KeptSweep in lib/src/kept_days.dart, or forgetOthers '
    'in the app), and put a mark into it in test/support/kept_day.dart.\n'
    'If not, stop it in WorkplaceLimits or MatrixStore.\n'
    'Found:';

/// Compares what a database really has, as names of tables with those of their
/// columns, with [keptTables]. Null if both are the same.
String? unlistedIn(String database, Map<String, Iterable<String>> found) {
  final listed = keptTables[database] ?? const {};
  final wrong = [
    for (final MapEntry(key: table, value: columns) in found.entries)
      if (listed[table] case final known?) ...[
        for (final column in columns)
          if (!known.columns.containsKey(column))
            'column $database.$table.$column is not listed',
        for (final column in known.columns.keys)
          if (!columns.contains(column))
            'column $database.$table.$column is listed, but not there',
      ] else
        'table $database.$table is not listed',
    for (final table in listed.keys)
      if (!found.containsKey(table))
        'table $database.$table is listed, but not there',
  ];
  return wrong.isEmpty ? null : '$howToList\n${wrong.join('\n')}';
}

/// The same for the names or kinds of values in one table.
String? unlistedKinds(
  String table,
  Iterable<String> found, {
  bool isAll = true,
}) {
  final listed = keptKinds[table] ?? const {};
  final wrong = [
    for (final kind in found)
      if (!listed.containsKey(kind)) 'kind "$kind" in $table is not listed',
    if (isAll)
      for (final kind in listed.keys)
        if (!found.contains(kind))
          'kind "$kind" in $table is listed, but not there',
  ];
  return wrong.isEmpty ? null : '$howToList\n${wrong.join('\n')}';
}
