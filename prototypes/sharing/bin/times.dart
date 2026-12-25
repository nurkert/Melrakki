// SPDX-License-Identifier: AGPL-3.0-or-later
// How long one shared state takes. See README.md.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:matrix/encryption.dart';
import 'package:vodozemac/vodozemac.dart' as vod;

const _type = 'org.example.app.shared.drafts';
const _text =
    'Schöne Grüße aus Köln, ich schreibe dir später noch ausführlicher. ';

Future<void> main(List<String> arguments) async {
  final library = arguments.single;
  await vod.init(libraryPath: library);
  final key = Uint8List.fromList(List.generate(32, (i) => i * 7 % 256));
  for (final size in [16, 64, 256]) {
    final state = _state(size * 1024);
    final sealed = await _seal(state, key);
    final parts = <String, List<double>>{};
    void note(String name, Stopwatch watch) =>
        (parts[name] ??= []).add(watch.elapsedMicroseconds / 1000);

    for (var i = -10; i < 50; i++) {
      if (i == 0) parts.clear();
      // Written: merged with what lies there, packed and encrypted.
      var watch = Stopwatch()..start();
      final json = jsonEncode(state.toJson());
      final packed = base64.encode(utf8.encode(json));
      note('pack', watch);
      watch = Stopwatch()..start();
      final again = await SSSS.encryptAes(packed, key, _type);
      note('encrypt', watch);
      // As Client.setAccountData does it.
      watch = Stopwatch()..start();
      utf8.encode(jsonEncode(_content(again)));
      note('request', watch);

      watch = Stopwatch()..start();
      final opened = await SSSS.decryptAes(sealed, key, _type);
      note('decrypt', watch);
      watch = Stopwatch()..start();
      final read = SharedState.fromJson(
        jsonDecode(utf8.decode(base64.decode(opened))),
      );
      note('unpack', watch);

      final rows = [
        for (final record in state.records.values)
          LocalRecord(record, shared: record.stamp),
      ];
      watch = Stopwatch()..start();
      mergeShared(rows, read, device: 'HERE', now: DateTime.now());
      note('merge', watch);

      watch = Stopwatch()..start();
      await _seal(state, key);
      note('all of writing', watch);
      watch = Stopwatch()..start();
      await _open(sealed, key);
      note('all of reading', watch);

      // Away from the interface: what is left here is handing over.
      note(
        'interface while an isolate writes',
        await _blocked(() => _away(library, () => _seal(state, key))),
      );
      note(
        'interface while an isolate reads',
        await _blocked(() => _away(library, () => _open(sealed, key))),
      );
    }
    stdout.writeln(
      '$size KiB, ${state.records.length} records, '
      '${jsonEncode(_content(sealed)).length} bytes sent',
    );
    for (final MapEntry(key: name, value: times) in parts.entries) {
      times.sort();
      stdout.writeln(
        '  ${name.padRight(36)} median ${times[times.length ~/ 2].toStringAsFixed(2)} ms, '
        'worst ${times.last.toStringAsFixed(2)} ms',
      );
    }
  }
}

/// Static, so that a closure for an isolate captures only what it needs.
Future<T> _away<T>(String library, Future<T> Function() work) =>
    Isolate.run(() async {
      await vod.init(libraryPath: library);
      return work();
    });

/// The longest time in which nothing else could run here.
Future<Stopwatch> _blocked(Future<void> Function() work) async {
  var worst = Stopwatch();
  var isOver = false;
  final done = work().whenComplete(() => isOver = true);
  while (!isOver) {
    final watch = Stopwatch()..start();
    await Future<void>.delayed(Duration.zero);
    watch.stop();
    if (watch.elapsed > worst.elapsed) worst = watch;
  }
  await done;
  return worst;
}

SharedState _state(int bytes) {
  final records = <String, SharedRecord>{};
  var length = 0;
  for (var i = 0; length < bytes; i++) {
    final id = '!${'$i'.padLeft(18, 'x')}:example.org';
    final record = SharedRecord(
      id,
      Stamp(1798000000000 + i, 'QXBWZKTR'),
      {'text': (_text * 5).substring(0, 300)},
      seen: const {'JKLMOPQR': 1797000000000},
    );
    records[id] = record;
    length += utf8.encode(jsonEncode(record.toJson())).length + 1;
  }
  return SharedState(records: records);
}

Future<EncryptedContent> _seal(SharedState state, Uint8List key) =>
    SSSS.encryptAes(
      base64.encode(utf8.encode(jsonEncode(state.toJson()))),
      key,
      _type,
    );

Future<SharedState> _open(EncryptedContent sealed, Uint8List key) async =>
    SharedState.fromJson(
      jsonDecode(
        utf8.decode(base64.decode(await SSSS.decryptAes(sealed, key, _type))),
      ),
    );

Map<String, Object?> _content(EncryptedContent sealed) => {
  'encrypted': {
    'keykeykeykeykeykeykeykeykeykeyke': {
      'iv': sealed.iv,
      'ciphertext': sealed.ciphertext,
      'mac': sealed.mac,
    },
  },
};
