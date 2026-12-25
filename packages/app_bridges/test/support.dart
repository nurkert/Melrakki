// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';

import 'package:app_bridges/app_bridges.dart';

String fileText(String path) => File(path).readAsStringSync();

/// The profiles that come with the app, by the name of their file.
Map<String, String> bundledProfiles() => {
  for (final file in Directory('profiles').listSync().whereType<File>())
    if (file.path.endsWith('.json') && !file.path.endsWith('schema.json'))
      file.uri.pathSegments.last: file.readAsStringSync(),
};

/// Those and one for the invented service of the simulated bridge.
ProfileBook testBook() => ProfileBook.read(
  bundledProfiles(),
  added: {'example.json': fileText('test/data/example.json')},
);

List<Map<String, Object?>> jsonList(String path) =>
    (jsonDecode(fileText(path)) as List).cast();

/// What a reply is, in one line, without anything that changes nothing.
String describe(BotReply reply) => switch (reply) {
  AskReply(:final name, :final kind, :final options, :final skipWord) => [
    'ask ${kind.name} "${name.value}"',
    if (options.isNotEmpty) options.map((o) => '${o.value}=${o.label.value}'),
    if (skipWord != null) 'skip=$skipWord',
  ].join(' '),
  ShowReply(:final kind, :final data) =>
    'show ${kind.name} ${data.use((value) => value)}',
  WebReply(:final page) => 'web ${page.start}',
  DoneReply(
    :final id,
    :final name,
    :final user,
    :final room,
    :final version,
    :final remark,
  ) =>
    [
      'done',
      if (id != null) 'id=$id',
      if (name != null) 'name=${name.value}',
      if (user != null) 'user=$user',
      if (room != null) 'room=$room',
      if (remark != null) 'remark=${remark.value}',
      if (version != null) '${version.program} ${version.version}',
    ].join(' '),
  FailedReply(:final reason) => 'failed ${reason.name}',
  RetryReply(:final reason) => 'retry ${reason.name}',
  ItemsReply(:final items, :final isComplete) => [
    isComplete ? 'items' : 'items incomplete',
    for (final item in items)
      '[${[item.id, item.name.value, ?item.state, ?item.user, ?item.room].join(' | ')}]',
  ].join(' '),
  NoteReply() => 'note',
  AsideReply() => 'aside',
  UnsupportedReply() => 'unsupported',
  AccountReply(:final login) => 'account ${login.id.value} ${login.state.name}',
  NotUnderstoodReply(:final why) => 'not understood ${why.name}',
};

extension CommandText on BotAction {
  /// The command as a text, for comparing.
  String line([Map<String, String> values = const {}]) =>
      command(values).use((text) => text);
}

/// A sentence of a bot and what it should mean.
final class KnownReply {
  KnownReply(this.where, this.profile, this.action, this.content, this.meaning);

  final String where;
  final BotProfile profile;
  final BotAction? action;
  final Map<String, Object?> content;
  final String meaning;

  String get body => content['body']! as String;
  ReplyReader get reader => ReplyReader(profile, server: 'matrix.test');

  String read() =>
      describe(reader.read(BotMessage.fromContent(content), action: action));
}

/// Those of a file in test/data: single ones without their dialogue.
List<KnownReply> singleReplies(ProfileBook book, String file) => [
  for (final entry in jsonList('test/data/$file.json'))
    if (book[entry['profile']! as String] case final profile?)
      KnownReply(
        file,
        profile,
        entry.containsKey('login')
            ? profile.logins
                  .firstWhere((login) => login.flow == entry['login'])
                  .action
            : profile.actions[entry['action']],
        (entry['content']! as Map).cast(),
        entry['is']! as String,
      ),
];

List<KnownReply> dialogueReplies(ProfileBook book) {
  final result = <KnownReply>[];
  dialogues().forEach((name, turns) {
    final profile = profileOf(book, name);
    BotAction? action;
    for (final turn in turns) {
      final line = turn['line']! as String;
      action = _started(profile, line) ?? action;
      for (final reply
          in (turn['replies']! as List).cast<Map<String, Object?>>()) {
        if (reply['content'] case final Map<String, Object?> content) {
          result.add(
            KnownReply(
              '$name, "$line"',
              profile,
              action,
              content.cast(),
              reply['is']! as String,
            ),
          );
        }
      }
    }
  });
  return result;
}

/// The dialogues that server/dialogues/record.py has with the real programs.
/// It writes "?" where a sentence is new; then a test names what the
/// profile makes of it, and somebody has to decide whether that is right.
Map<String, List<Map<String, Object?>>> dialogues() => {
  for (final file in Directory('test/data/dialogues').listSync())
    file.uri.pathSegments.last.split('.').first: jsonList(file.path),
};

const _commands = {
  'help': 'help',
  'version': 'version',
  'list-logins': 'accounts',
  'ping': 'accounts',
  'logout': 'logout',
  'cancel': 'cancel',
  'search': 'search',
  'resolve-identifier': 'resolveIdentifier',
  'start-chat': 'createDm',
  'create-group': 'createGroup',
  'relogin': 'relogin',
  'login': 'login',
  'join': 'joinByLink',
};

BotProfile profileOf(ProfileBook book, String dialogue) => switch (dialogue) {
  'whatsapp' ||
  'telegram' ||
  'signal' ||
  'linkedin' ||
  'instagram' => book['mautrix-$dialogue']!,
  'meta' => book['mautrix-messenger']!,
  'discord' => book['mautrix-discord-legacy']!,
  _ => book['example']!,
};

/// The action that a line of the script starts, or null.
BotAction? _started(BotProfile profile, String line) {
  if (!line.startsWith('> ') && !line.startsWith('>> ')) return null;
  final words = line.split(' ').skip(1).toList();
  if (words.first == profile.prefix) words.removeAt(0);
  if (words case ['guilds', 'status']) return profile.actions['communities'];
  if (words case ['guilds', 'bridge', _]) {
    return profile.actions['addCommunity'];
  }
  if (profile.id == 'mautrix-discord-legacy') {
    final flow = switch (words) {
      ['login'] => 'qr',
      ['login-token', ...] => 'browser',
      _ => null,
    };
    if (flow != null) {
      return profile.logins.firstWhere((login) => login.flow == flow).action;
    }
  }
  final name = _commands[words.first];
  return profile.actions[name == 'login' && words.last == 'nonsense'
      ? 'flows'
      : name];
}
