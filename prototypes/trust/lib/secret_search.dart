// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:sqflite_common/sqlite_api.dart';

/// A secret in every spelling it could be stored in.
class Needle {
  Needle(this.name, this.bytes, {List<String> spellings = const []})
    : _raw = latin1.decode(bytes),
      spellings = {
        base64.encode(bytes),
        base64.encode(bytes).replaceAll('=', ''),
        base64Url.encode(bytes).replaceAll('=', ''),
        bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
        ...spellings,
      };

  final String name;
  final Uint8List bytes;
  final Set<String> spellings;
  final String _raw;

  bool isIn(String haystack) =>
      haystack.contains(_raw) || spellings.any(haystack.contains);
}

/// Every value of every table of the opened [database].
Future<String> dumpDatabase(Database database) async {
  final tables = await database.query('sqlite_master', where: "type = 'table'");
  final dump = StringBuffer();
  for (final table in tables) {
    for (final row in await database.query('"${table['name']}"')) {
      for (final value in row.values) {
        dump.writeln(value is Uint8List ? latin1.decode(value) : value);
      }
    }
  }
  return dump.toString();
}

/// The raw bytes of all files in [directory], including journals.
String dumpFiles(Directory directory) => directory
    .listSync(recursive: true)
    .whereType<File>()
    .map((file) => latin1.decode(file.readAsBytesSync()))
    .join('\n');

/// Names of the [needles] found in [haystack].
Set<String> findNeedles(List<Needle> needles, String haystack) => {
  for (final needle in needles)
    if (needle.isIn(haystack)) needle.name,
};
