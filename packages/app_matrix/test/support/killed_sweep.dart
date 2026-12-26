// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Deletes on a workplace device and kills itself at a given point before one of
// the calls to its databases. Started by kept_killed_test.dart as:
// killed_sweep <package> <folder> <key> <task> <time> <point> <plain or encrypted>
// If it has no such point, it does everything and says how many there were.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_vault/testing.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'fake_server.dart';
import 'stepped_database.dart';
import 'storage.dart';

Future<void> main(List<String> arguments) async {
  final [root, folder, key, task, time, last, kind] = arguments;
  await loadLibrary(root: root);
  final storage = Storage(
    Directory(folder),
    await testKey(base64Decode(key)),
    isPlain: kind == 'plain',
  );
  final server = FakeServer()..isOnline = task == 'end';
  var passed = 0;
  var isCounting = task == 'sweep';
  Future<void> point() async {
    if (!isCounting || passed++ < int.parse(last)) return;
    Process.killPid(pid, ProcessSignal.sigkill);
    await Completer<void>().future;
  }

  Future<Database> open(String name) async =>
      SteppedDatabase(await storage.open(name), point);
  final account = await MatrixAccount.open(
    profile: const WorkplaceProfile(KeptDays.seven),
    openDatabase: open,
    openSearchIndex: (name) => EncryptedSearchIndex.open(
      () => open(name),
      () => throw StateError('the index is there'),
    ),
    httpClient: server,
    now: () => DateTime.fromMillisecondsSinceEpoch(int.parse(time)),
    loadLibrary: () => loadLibrary(root: root),
  );
  isCounting = true;
  if (task.startsWith('!')) {
    await account.keptChats!.remove(task, loseUnsent: true);
  } else if (task == 'end') {
    // The token of the last session is none for this server.
    await account.reaches(AccountState.ended);
  }
  if (task != 'end') {
    // The search index begins anew beside the deletion. It is done with that
    // sometimes before and sometimes after it, so nothing ends before both.
    while (account.search.status.readiness != SearchReadiness.ready) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }
  isCounting = false;
  stdout.writeln(passed);
  await stdout.flush();
  exit(0);
}
