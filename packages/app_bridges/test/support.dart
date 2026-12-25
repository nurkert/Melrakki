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
  UnsupportedReply() => 'unsupported',
  AccountReply(:final login) => 'account ${login.id.value} ${login.state.name}',
  NotUnderstoodReply(:final why) => 'not understood ${why.name}',
};

extension CommandText on BotAction {
  /// The command as a text, for comparing.
  String line([Map<String, String> values = const {}]) =>
      command(values).use((text) => text);
}
