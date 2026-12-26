// SPDX-License-Identifier: AGPL-3.0-or-later

/// What a workplace device may keep, for each feature. Whoever adds a table, a
/// kind of account data or a request adds a row here.
///
/// The barriers in `lib/src/workplace.dart` keep other chats, invitations and
/// secrets out, `lib/src/kept_days.dart` takes out what is too old. Still
/// missing is a test that compares every table and column of a vault with this
/// list.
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
