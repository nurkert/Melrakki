// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_vault/testing.dart';
import 'package:http/http.dart' as http;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vodozemac/vodozemac.dart' as vod;

import 'stepped_database.dart';

/// Loads the encryption library, as the app does before it opens an account. [root] is the folder
/// of this package.
Future<void> loadLibrary({String root = '.'}) async {
  if (!vod.isInitialized()) {
    await vod.init(libraryPath: '$root/build/native/');
  }
}

/// The encrypted files of one account.
final class Storage {
  Storage(this.directory, this.key, {this.isPlain = false});

  static Future<Storage> temporary({bool isPlain = false}) async => Storage(
    Directory.systemTemp.createTempSync('matrix-'),
    await testKey(),
    isPlain: isPlain,
  );

  final Directory directory;
  final SecureKey key;

  /// Without encryption, but else as the app has them: the bytes of the files
  /// show what somebody with the key could find in every page and journal.
  final bool isPlain;

  Future<Database> open(String name) async {
    final path = '${directory.path}/$name.db';
    if (!isPlain) return EncryptedDatabase.open(path, key);
    final db = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        singleInstance: false,
        onConfigure: (db) async {
          // kept_disk_test.dart compares these with the ones of the app.
          await db.rawQuery('PRAGMA journal_mode = WAL');
          await db.execute('PRAGMA secure_delete = ON');
          await db.execute('PRAGMA temp_store = MEMORY');
        },
      ),
    );
    return PlainDatabase(db);
  }

  /// The databases of the account that was opened last, by their names.
  final opened = <String, Database>{};

  Database? _index;

  /// The search index in the file [name].
  Future<SearchIndex> openIndex(String name) => EncryptedSearchIndex.open(
    () async => _index = await open(name),
    () async {
      await _index?.close();
      for (final end in ['', '-wal', '-shm']) {
        final file = File('${directory.path}/$name.db$end');
        if (file.existsSync()) file.deleteSync();
      }
      return _index = await open(name);
    },
  );

  /// Without [openSearchIndex] it has the usual one.
  Future<MatrixAccount> openAccount({
    DeviceProfile profile = const PersonalProfile(),
    Set<String>? chosenChats,
    http.Client? httpClient,
    OpenSearchIndex? openSearchIndex,
    PreparePicture? preparePicture,
    DateTime Function() now = DateTime.now,
    Duration Function()? uptime,
    int fileBudget = 1000 * 1000 * 1000,
    Duration filePatience = const Duration(seconds: 60),
    Future<void> Function() load = loadLibrary,
  }) => MatrixAccount.open(
    profile: profile,
    chosenChats: chosenChats,
    openDatabase: (name) async => opened[name] = await open(name),
    openSearchIndex: openSearchIndex ?? openIndex,
    httpClient: httpClient,
    preparePicture: preparePicture,
    allowLoopbackHttp: true,
    now: now,
    uptime: uptime ?? () => Duration.zero,
    fileBudget: fileBudget,
    filePatience: filePatience,
    loadLibrary: load,
  );

  /// Waits until the search of [account] knows every change of the messages.
  Future<void> isIndexed(MatrixAccount account) async {
    for (var i = 0; i < 1000; i++) {
      if (account.search.status.readiness == SearchReadiness.ready) {
        // A connection of its own, which only reads.
        final left = await inspect(
          'matrix',
          (db) => db.query('search_changes'),
        );
        if (left.isEmpty) return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    throw StateError('The index is not ready');
  }

  /// What would be left if the program was killed now.
  ///
  /// The databases write on threads of their own. If one of them did so during
  /// the copy, its parts do not fit together, and it is made again.
  Storage snapshot() {
    List<File> files() =>
        directory.listSync().whereType<File>().toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    String state() => [
      for (final file in files())
        if (file.statSync() case final stat
            when stat.type != FileSystemEntityType.notFound)
          '${file.path} ${stat.size} ${stat.modified.microsecondsSinceEpoch}',
    ].join('\n');

    for (var i = 0; i < 100; i++) {
      final before = state();
      final copy = Directory.systemTemp.createTempSync('matrix-');
      try {
        for (final file in files()) {
          file.copySync('${copy.path}/${file.uri.pathSegments.last}');
        }
        if (before == state()) return Storage(copy, key, isPlain: isPlain);
      } on PathNotFoundException {
        // A journal that is gone again.
      }
      copy.deleteSync(recursive: true);
    }
    throw StateError('The databases are never quiet');
  }

  /// Runs [work] on a file while no account is open.
  Future<T> inspect<T>(
    String name,
    Future<T> Function(Database db) work,
  ) async {
    final db = await open(name);
    try {
      return await work(db);
    } finally {
      await db.close();
    }
  }

  /// All values of all tables.
  Future<String> dump() async {
    final text = StringBuffer();
    for (final name in [
      'matrix',
      'matrix_trust',
      'matrix_work',
      'matrix_search',
      'matrix_files',
    ]) {
      await inspect(name, (db) async {
        final tables = await db.query('sqlite_master', where: "type = 'table'");
        for (final table in tables) {
          final rows = await db.query(table['name']! as String);
          for (final row in rows) {
            final values = [
              for (final value in row.values)
                // One line for each row, whatever the bytes are.
                value is Uint8List
                    ? latin1.decode(value).replaceAll('\n', ' ')
                    : value,
            ];
            text.writeln('${table['name']} ${values.join(' ')}');
          }
        }
      });
    }
    return '$text';
  }

  void delete() => directory.deleteSync(recursive: true);
}

/// Waits until [stream] or the [current] value matches.
Future<T> until<T>(
  Stream<T> stream,
  T Function() current,
  bool Function(T value) matches, {
  Duration timeout = const Duration(seconds: 30),
  String Function(T value)? describe,
}) async {
  // Listens first, so that no change in between is missed.
  final next = stream
      .firstWhere(matches)
      .timeout(
        timeout,
        onTimeout: () => throw TimeoutException(
          'Still ${describe?.call(current()) ?? current()}',
          timeout,
        ),
      );
  if (matches(current())) {
    next.ignore();
    return current();
  }
  return next;
}

extension AccountWaiting on ChatAccount {
  Future<void> reaches(AccountState wanted) =>
      until<AccountState>(states, () => state, (s) => s == wanted);
}

extension IdentityWaiting on OwnIdentity {
  Future<IdentityStatus> shows(bool Function(IdentityStatus status) matches) =>
      until(
        statuses,
        () => status,
        matches,
        describe: (s) => [
          s.state.name,
          'backup ${s.backup.name}',
          'shown key ${s.shownKey.name}',
          if (s.takesKey) 'takes a key',
          if (s.hasSecrets) 'has the secrets',
          if (s.hasOtherDevices) 'has other devices',
        ].join(', '),
      );

  Future<IdentityStatus> reaches(IdentityState wanted) =>
      shows((s) => s.state == wanted);
}

extension ComparisonWaiting on IdentityComparison {
  Future<void> reaches(ComparisonState wanted) =>
      until<ComparisonState>(states, () => state, (s) => s == wanted);
}

extension TimelineWaiting on ChatTimeline {
  Future<TimelineState> shows(bool Function(TimelineState state) matches) =>
      until(
        states,
        () => state,
        matches,
        describe: (s) => [
          for (final m in s.messages)
            '${switch (m.content) {
              TextContent(:final text) => text,
              AttachmentContent(:final name) => name,
              final other => other.runtimeType,
            }} ${m.delivery?.name}',
        ].join(', '),
      );

  /// The message with [text], once its delivery is [delivery].
  Future<Message> message(String text, [Delivery? delivery]) async {
    bool fits(Message m) =>
        m.delivery == delivery &&
        m.content is TextContent &&
        (m.content as TextContent).text == text;
    return (await shows((s) => s.messages.any(fits))).messages.firstWhere(fits);
  }
}
