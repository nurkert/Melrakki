// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:sqflite_common/sqlite_api.dart';

/// The databases as each version of the app left them, in plain SQL and with a
/// few rows. The place in the list is the version. Nothing here is made by the
/// steps, so a merged step that was changed is noticed. Whoever adds a step
/// adds what it leaves; what stands here already is never changed.
const formerWork = <List<String>>[
  [],
  [
    'CREATE TABLE drafts ('
        'id TEXT PRIMARY KEY DEFAULT (lower(hex(randomblob(16)))), '
        'account_id TEXT NOT NULL, chat_id TEXT NOT NULL, '
        'version INTEGER NOT NULL, changed_at INTEGER NOT NULL, '
        'device_id TEXT NOT NULL, is_deleted INTEGER NOT NULL, '
        'text TEXT NOT NULL, reply_to TEXT, edit_of TEXT, '
        'UNIQUE (account_id, chat_id))',
    'CREATE TABLE actions (position INTEGER PRIMARY KEY AUTOINCREMENT, '
        'id TEXT NOT NULL UNIQUE, chat_id TEXT NOT NULL, '
        'kind TEXT NOT NULL, target TEXT NOT NULL, value TEXT, '
        'has_failed INTEGER NOT NULL)',
    'CREATE TABLE asked_chats (chat_id TEXT PRIMARY KEY, name TEXT)',
    'CREATE TABLE ended_chats (chat_id TEXT PRIMARY KEY, '
        'kind TEXT NOT NULL, name TEXT, by_id TEXT NOT NULL, '
        'by_name TEXT NOT NULL, reason TEXT, time INTEGER NOT NULL)',
    'INSERT INTO drafts (account_id, chat_id, version, changed_at, device_id, '
        'is_deleted, text, reply_to, edit_of) VALUES '
        "('@anna:example.test', '!a:example.test', 3, 1000, 'PHONE', 0, "
        "'Half a sentence', 'answered', NULL), "
        "('@anna:example.test', '!b:example.test', 1, 1001, 'PHONE', 0, "
        "'A better one', NULL, 'edited'), "
        "('@anna:example.test', '!c:example.test', 2, 1002, 'PHONE', 1, "
        "'', NULL, NULL)",
    'INSERT INTO actions (id, chat_id, kind, target, value, has_failed) VALUES '
        "('first', '!a:example.test', 'delete', 'event', 'by mistake', 1), "
        "('second', '!b:example.test', 'read', 'last', 'public', 0)",
    "INSERT INTO asked_chats VALUES ('!d:example.test', 'Choir')",
    "INSERT INTO ended_chats VALUES ('!e:example.test', 'removed', 'Garden', "
        "'@bob:example.test', 'Bob', 'closed', 1003)",
  ],
  [
    'CREATE TABLE actions (position INTEGER PRIMARY KEY AUTOINCREMENT, '
        'id TEXT NOT NULL UNIQUE, chat_id TEXT NOT NULL, '
        'kind TEXT NOT NULL, target TEXT NOT NULL, value TEXT, '
        'has_failed INTEGER NOT NULL)',
    'CREATE TABLE asked_chats (chat_id TEXT PRIMARY KEY, name TEXT)',
    'CREATE TABLE ended_chats (chat_id TEXT PRIMARY KEY, '
        'kind TEXT NOT NULL, name TEXT, by_id TEXT NOT NULL, '
        'by_name TEXT NOT NULL, reason TEXT, time INTEGER NOT NULL)',
    'CREATE TABLE shared ('
        'id TEXT PRIMARY KEY DEFAULT (lower(hex(randomblob(16)))), '
        'account_id TEXT NOT NULL, kind TEXT NOT NULL, key TEXT NOT NULL, '
        'value TEXT, version INTEGER NOT NULL, changed_at INTEGER NOT NULL, '
        'device_id TEXT NOT NULL, is_deleted INTEGER NOT NULL, '
        'seen TEXT, unknown TEXT, shared_at INTEGER, shared_by TEXT, '
        'others TEXT, known TEXT, UNIQUE (account_id, kind, key))',
    'CREATE TABLE moved (name TEXT PRIMARY KEY)',
    'INSERT INTO actions (id, chat_id, kind, target, value, has_failed) VALUES '
        "('first', '!a:example.test', 'delete', 'event', 'by mistake', 1), "
        "('second', '!b:example.test', 'read', 'last', 'public', 0)",
    "INSERT INTO asked_chats VALUES ('!d:example.test', 'Choir')",
    "INSERT INTO ended_chats VALUES ('!e:example.test', 'removed', 'Garden', "
        "'@bob:example.test', 'Bob', 'closed', 1003)",
    'INSERT INTO shared (account_id, kind, key, value, version, changed_at, '
        'device_id, is_deleted, seen, unknown, shared_at, shared_by, others, '
        'known) VALUES '
        "('@anna:example.test', 'drafts', '!a:example.test', "
        '\'{"text":"Half a sentence","replyTo":"answered","editOf":null,'
        '"threadId":"root","behind":null,"later":1}\', 3, 1000, \'PHONE\', 0, '
        '\'{"MAC":900}\', \'{"later":2}\', 800, \'MAC\', '
        '\'[{"k":"!a:example.test","t":950,"d":"MAC",'
        '"v":{"text":"Another one"}}]\', \'{"TABLET":700}\'), '
        "('@anna:example.test', 'drafts', '!b:example.test', "
        '\'{"text":"A better one","replyTo":null,"editOf":"edited",'
        '"threadId":null,"behind":{"text":"Behind it"}}\', 1, 1001, '
        "'PHONE', 0, NULL, NULL, NULL, NULL, NULL, NULL), "
        "('@anna:example.test', 'drafts', '!c:example.test', NULL, 2, 1002, "
        "'PHONE', 1, NULL, NULL, NULL, NULL, NULL, NULL)",
    "INSERT INTO moved VALUES ('drafts')",
  ],
  [
    'CREATE TABLE actions (position INTEGER PRIMARY KEY AUTOINCREMENT, '
        'id TEXT NOT NULL UNIQUE, chat_id TEXT NOT NULL, '
        'kind TEXT NOT NULL, target TEXT NOT NULL, value TEXT, '
        'has_failed INTEGER NOT NULL, lane TEXT)',
    'CREATE TABLE asked_chats (chat_id TEXT PRIMARY KEY, name TEXT)',
    'CREATE TABLE ended_chats (chat_id TEXT PRIMARY KEY, '
        'kind TEXT NOT NULL, name TEXT, by_id TEXT NOT NULL, '
        'by_name TEXT NOT NULL, reason TEXT, time INTEGER NOT NULL)',
    'CREATE TABLE shared ('
        'id TEXT PRIMARY KEY DEFAULT (lower(hex(randomblob(16)))), '
        'account_id TEXT NOT NULL, kind TEXT NOT NULL, key TEXT NOT NULL, '
        'value TEXT, version INTEGER NOT NULL, changed_at INTEGER NOT NULL, '
        'device_id TEXT NOT NULL, is_deleted INTEGER NOT NULL, '
        'seen TEXT, unknown TEXT, shared_at INTEGER, shared_by TEXT, '
        'others TEXT, known TEXT, UNIQUE (account_id, kind, key))',
    'CREATE TABLE moved (name TEXT PRIMARY KEY)',
    'INSERT INTO actions (id, chat_id, kind, target, value, has_failed, lane) '
        'VALUES '
        "('first', '!a:example.test', 'delete', 'event', 'by mistake', 1, "
        'NULL), '
        "('second', '!b:example.test', 'read', 'last', 'public', 0, 'root')",
    "INSERT INTO asked_chats VALUES ('!d:example.test', 'Choir')",
    "INSERT INTO ended_chats VALUES ('!e:example.test', 'removed', 'Garden', "
        "'@bob:example.test', 'Bob', 'closed', 1003)",
    'INSERT INTO shared (account_id, kind, key, value, version, changed_at, '
        'device_id, is_deleted, seen, unknown, shared_at, shared_by, others, '
        'known) VALUES '
        "('@anna:example.test', 'drafts', '!a:example.test', "
        '\'{"text":"Half a sentence","replyTo":"answered","editOf":null,'
        '"threadId":"root","behind":null,"later":1}\', 3, 1000, \'PHONE\', 0, '
        '\'{"MAC":900}\', \'{"later":2}\', 800, \'MAC\', '
        '\'[{"k":"!a:example.test","t":950,"d":"MAC",'
        '"v":{"text":"Another one"}}]\', \'{"TABLET":700}\'), '
        "('@anna:example.test', 'drafts', '!b:example.test', "
        '\'{"text":"A better one","replyTo":null,"editOf":"edited",'
        '"threadId":null,"behind":{"text":"Behind it"}}\', 1, 1001, '
        "'PHONE', 0, NULL, NULL, NULL, NULL, NULL, NULL), "
        "('@anna:example.test', 'drafts', '!c:example.test', NULL, 2, 1002, "
        "'PHONE', 1, NULL, NULL, NULL, NULL, NULL, NULL)",
    "INSERT INTO moved VALUES ('drafts')",
  ],
  [
    'CREATE TABLE actions (position INTEGER PRIMARY KEY AUTOINCREMENT, '
        'id TEXT NOT NULL UNIQUE, chat_id TEXT NOT NULL, '
        'kind TEXT NOT NULL, target TEXT NOT NULL, value TEXT, '
        'has_failed INTEGER NOT NULL, lane TEXT)',
    'CREATE TABLE asked_chats (chat_id TEXT PRIMARY KEY, name TEXT)',
    'CREATE TABLE ended_chats (chat_id TEXT PRIMARY KEY, '
        'kind TEXT NOT NULL, name TEXT, by_id TEXT NOT NULL, '
        'by_name TEXT NOT NULL, reason TEXT, time INTEGER NOT NULL)',
    'CREATE TABLE shared ('
        'id TEXT PRIMARY KEY DEFAULT (lower(hex(randomblob(16)))), '
        'account_id TEXT NOT NULL, kind TEXT NOT NULL, key TEXT NOT NULL, '
        'value TEXT, version INTEGER NOT NULL, changed_at INTEGER NOT NULL, '
        'device_id TEXT NOT NULL, is_deleted INTEGER NOT NULL, '
        'seen TEXT, unknown TEXT, shared_at INTEGER, shared_by TEXT, '
        'others TEXT, known TEXT, UNIQUE (account_id, kind, key))',
    'CREATE TABLE moved (name TEXT PRIMARY KEY)',
    'INSERT INTO actions (id, chat_id, kind, target, value, has_failed, lane) '
        'VALUES '
        "('first', '!a:example.test', 'delete', 'event', 'by mistake', 1, "
        'NULL), '
        "('second', '!b:example.test', 'read', 'last', 'public', 0, 'root')",
    "INSERT INTO asked_chats VALUES ('!d:example.test', 'Choir')",
    "INSERT INTO ended_chats VALUES ('!e:example.test', 'removed', 'Garden', "
        "'@bob:example.test', 'Bob', 'closed', 1003)",
    'INSERT INTO shared (account_id, kind, key, value, version, changed_at, '
        'device_id, is_deleted, seen, unknown, shared_at, shared_by, others, '
        'known) VALUES '
        "('@anna:example.test', 'drafts', '!a:example.test', "
        '\'{"text":"Half a sentence","replyTo":"answered","editOf":null,'
        '"threadId":"root","behind":null,"later":1}\', 3, 1000, \'PHONE\', 0, '
        '\'{"MAC":900}\', \'{"later":2}\', 800, \'MAC\', '
        '\'[{"k":"!a:example.test","t":950,"d":"MAC",'
        '"v":{"text":"Another one"}}]\', \'{"TABLET":700}\'), '
        "('@anna:example.test', 'drafts', '!b:example.test', "
        '\'{"text":"A better one","replyTo":null,"editOf":"edited",'
        '"threadId":null,"behind":{"text":"Behind it"}}\', 1, 1001, '
        "'PHONE', 0, NULL, NULL, NULL, NULL, NULL, NULL), "
        "('@anna:example.test', 'drafts', '!c:example.test', NULL, 2, 1002, "
        "'PHONE', 1, NULL, NULL, NULL, NULL, NULL, NULL)",
    "INSERT INTO moved VALUES ('drafts')",
    'CREATE TABLE lanes ('
        'id TEXT PRIMARY KEY DEFAULT (lower(hex(randomblob(16)))), '
        'account_id TEXT NOT NULL, chat_id TEXT NOT NULL, '
        'kind TEXT NOT NULL, lane_key TEXT NOT NULL, '
        'version INTEGER NOT NULL, changed_at INTEGER NOT NULL, '
        'device_id TEXT NOT NULL, is_deleted INTEGER NOT NULL, '
        'finished_after TEXT, UNIQUE (account_id, chat_id, kind, lane_key))',
    'CREATE TABLE lane_columns ('
        'account_id TEXT NOT NULL, chat_id TEXT NOT NULL, '
        'kind TEXT NOT NULL, lane_key TEXT NOT NULL, '
        'place INTEGER NOT NULL, used_at INTEGER NOT NULL, '
        'PRIMARY KEY (account_id, chat_id, kind, lane_key))',
    'INSERT INTO lanes (account_id, chat_id, kind, lane_key, version, '
        'changed_at, device_id, is_deleted, finished_after) VALUES '
        "('@anna:example.test', '!a:example.test', 'thread', "
        "'!a:example.test root', 2, 1004, 'PHONE', 0, 'last')",
    'INSERT INTO lane_columns VALUES '
        "('@anna:example.test', '!a:example.test', 'thread', "
        "'!a:example.test root', 2, 1005)",
  ],
];

const _firstTrust = [
  'CREATE TABLE identities (user_id TEXT PRIMARY KEY, master_key TEXT NOT NULL)',
  'CREATE TABLE full_devices (device_id TEXT, ed25519_key TEXT, '
      'PRIMARY KEY (device_id, ed25519_key))',
  'CREATE TABLE encrypted_rooms (room_id TEXT PRIMARY KEY)',
  'CREATE TABLE confirmed_senders (room_id TEXT, session_id TEXT, '
      'user_id TEXT, PRIMARY KEY (room_id, session_id, user_id))',
  'CREATE TABLE ended_session (user_id TEXT NOT NULL, server TEXT NOT NULL, '
      'since INTEGER NOT NULL)',
  "INSERT INTO identities VALUES ('@bob:example.test', 'key of bob')",
  "INSERT INTO full_devices VALUES ('PHONE', 'key of the phone')",
  "INSERT INTO encrypted_rooms VALUES ('!a:example.test')",
  "INSERT INTO confirmed_senders VALUES ('!a:example.test', 'session', "
      "'@bob:example.test')",
  "INSERT INTO ended_session VALUES ('@anna:example.test', "
      "'https://example.test', 1000)",
];

const _secondTrust = [
  ..._firstTrust,
  'CREATE TABLE own_identity (name TEXT PRIMARY KEY, value TEXT NOT NULL)',
  "INSERT INTO own_identity VALUES ('proven', 'own key')",
];

const _thirdTrust = [
  ..._secondTrust,
  'CREATE TABLE browser_sign_in (content TEXT NOT NULL)',
  'INSERT INTO browser_sign_in VALUES ('
      '\'{"server":"https://example.test","page":"https://example.test/in",'
      '"state":"state","until":4102444800000,"is_renewal":true,'
      '"return_to":"invalid.example:/back","device_id":"PHONE",'
      '"device_name":"Phone"}\')',
];

const _fourthTrust = [
  ..._thirdTrust,
  'CREATE TABLE refused_devices (device_id TEXT, ed25519_key TEXT, '
      'PRIMARY KEY (device_id, ed25519_key))',
  'CREATE TABLE compared_devices (device_id TEXT, ed25519_key TEXT, '
      'PRIMARY KEY (device_id, ed25519_key))',
  "INSERT INTO refused_devices VALUES ('WORK', 'key of the computer')",
  "INSERT INTO compared_devices VALUES ('WORK', 'key of the computer'), "
      "('PHONE', 'key of the phone')",
];

const formerTrust = <List<String>>[
  [],
  _firstTrust,
  _secondTrust,
  _thirdTrust,
  _fourthTrust,
  [
    ..._fourthTrust,
    'CREATE TABLE kept_chats (chat_id TEXT PRIMARY KEY, '
        'is_fetched INTEGER NOT NULL)',
    'CREATE TABLE kept_keys (room_id TEXT, session_id TEXT, '
        'since INTEGER NOT NULL, first INTEGER NOT NULL, '
        'PRIMARY KEY (room_id, session_id))',
    'CREATE TABLE kept_events (room_id TEXT, event_id TEXT, '
        'arrived INTEGER NOT NULL, PRIMARY KEY (room_id, event_id))',
    'CREATE TABLE kept_clock (newest INTEGER NOT NULL, '
        'uptime INTEGER NOT NULL)',
    "INSERT INTO kept_chats VALUES ('!a:example.test', 1), "
        "('!b:example.test', 0)",
    "INSERT INTO kept_keys VALUES ('!a:example.test', 'session', 1000, 7)",
    "INSERT INTO kept_events VALUES ('!a:example.test', 'ahead', 1001)",
    'INSERT INTO kept_clock VALUES (1002, 1003)',
  ],
];

Future<void> writeFormer(
  Database db,
  List<List<String>> databases,
  int version,
) async {
  for (final statement in databases[version]) {
    await db.execute(statement);
  }
  await db.execute('PRAGMA user_version = $version');
}

Future<int> versionOf(Database db) async =>
    (await db.rawQuery('PRAGMA user_version')).single.values.single! as int;

/// The statements that made the tables and indexes, by name.
Future<Map<String, String?>> schemaOf(Database db) async => {
  for (final row in await db.query('sqlite_master'))
    row['name']! as String: row['sql'] as String?,
};

/// All rows by table.
Future<Map<String, List<Map<String, Object?>>>> rowsOf(Database db) async => {
  for (final table in await db.query(
    'sqlite_master',
    where: "type = 'table' AND name NOT LIKE 'sqlite_%'",
    orderBy: 'name',
  ))
    table['name']! as String: [
      for (final row in await db.query(table['name']! as String)) {...row},
    ],
};
