// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';

const homeserver = 'http://127.0.0.1:18801';
const executable = 'build/prototype/bundle/bin/prototype';

/// Starts bin/prototype.dart as compiled program with [job] on stdin.
///
/// On macOS the process runs in a sandbox that lets it write only the
/// database files named in [databases] and their journals. Any other file it
/// tried to write, also a temporary one, would fail and be found in the log.
Future<Process> startPrototype(
  String command,
  Map<String, Object?> job, {
  required List<String> databases,
}) async {
  final directory = Directory(
    job['directory'] as String,
  ).resolveSymbolicLinksSync();
  final allowed = [
    for (final name in databases)
      for (final suffix in ['', '-wal', '-shm', '-journal'])
        '(literal "$directory/$name.db$suffix")',
  ].join(' ');
  final profile =
      '(version 1)(allow default)(deny file-write*)'
      '(allow file-write* $allowed)';
  final process = await Process.start('/usr/bin/sandbox-exec', [
    '-p',
    profile,
    File(executable).absolute.path,
    command,
  ]);
  process.stdin.writeln(
    jsonEncode({
      ...job,
      'directory': directory,
      'homeserver': homeserver,
      'native': '${Directory.current.path}/build/native/',
    }),
  );
  await process.stdin.flush();
  return process;
}

/// What sandboxed runs since [start] tried to write outside their databases,
/// from the system log. Device files are not storage and are left out.
Future<List<String>> deniedWrites(DateTime start) async {
  // The log is written with a small delay.
  await Future<void>.delayed(const Duration(seconds: 3));
  final result = await Process.run('/usr/bin/log', [
    'show',
    ...[
      '--style',
      'compact',
      '--start',
      '@${start.millisecondsSinceEpoch ~/ 1000}',
    ],
    '--predicate',
    'eventMessage CONTAINS "file-write" AND '
        '(eventMessage CONTAINS "Sandbox: prototype(" OR '
        'eventMessage CONTAINS "Sandbox: touch(")',
  ]);
  if (result.exitCode != 0) throw StateError('${result.stderr}');
  return [
    for (final line in LineSplitter.split('${result.stdout}'))
      if (line.contains('deny') && !line.contains(' /dev/'))
        line.substring(line.indexOf('Sandbox: ')),
  ];
}

/// Runs [command] to its end and returns the JSON object it printed.
Future<Map<String, dynamic>> runPrototype(
  String command,
  Map<String, Object?> job, {
  required List<String> databases,
}) async {
  final process = await startPrototype(command, job, databases: databases);
  final output = process.stdout.transform(utf8.decoder).join();
  final errors = process.stderr.transform(utf8.decoder).join();
  final code = await process.exitCode.timeout(
    const Duration(minutes: 3),
    onTimeout: () {
      process.kill(ProcessSignal.sigkill);
      return -1;
    },
  );
  if (code != 0) {
    throw StateError(
      '$command ended with $code\n${await output}\n${await errors}',
    );
  }
  return jsonDecode((await output).trim().split('\n').last)
      as Map<String, dynamic>;
}

/// Registers an invented user with Synapse's own tool and shared secret.
Future<void> registerUser(String name, String password) async {
  final result = await Process.run('docker', [
    'exec',
    'vault-synapse',
    'register_new_matrix_user',
    ...['-c', '/vault/homeserver.yaml', '--no-admin'],
    ...['-u', name, '-p', password],
    'http://localhost:8008',
  ]);
  if (result.exitCode != 0) {
    throw StateError('${result.stdout}${result.stderr}');
  }
}
