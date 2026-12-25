// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';
import 'dart:typed_data';

import '../../../packages/app_matrix/test/support/disk_search.dart';

/// Where this app, or the system for it, could leave something.
List<Directory> writableFolders() {
  final home = Platform.environment['HOME'];
  return [
    Directory.systemTemp,
    if (Platform.isLinux) ...[
      Directory('/tmp'),
      Directory('/dev/shm'),
      Directory('$home/.cache'),
      Directory('$home/.local'),
    ] else ...[
      // The container of the app, as it has no other place.
      Directory('$home/Library/Caches'),
      Directory('$home/Library/Application Support'),
      Directory('$home/Library/Saved Application State'),
      Directory('$home/tmp'),
    ],
  ];
}

/// Where one of [marks] stands in a file that was written after [since],
/// anywhere the app or the system for it could leave something, or in the name
/// of such a file.
Map<String, Set<String>> findWritten(Iterable<Mark> marks, DateTime since) {
  final result = <String, Set<String>>{};
  void look(String place, List<int> bytes) {
    final hay = Haystack(bytes);
    for (final mark in marks) {
      for (final spelling in hay.spellingsOf(mark)) {
        (result[mark.name] ??= {}).add('$place ${spelling.name}');
      }
    }
  }

  void search(Directory folder) {
    final List<FileSystemEntity> entries;
    try {
      entries = folder.listSync(followLinks: false);
    } on FileSystemException {
      return;
    }
    // On Linux the server of the test may lie there as well.
    if (entries.any((e) => e.path.endsWith('/homeserver.yaml'))) return;
    for (final entry in entries) {
      final stat = entry.statSync();
      final isNew = stat.changed.isAfter(since) || stat.modified.isAfter(since);
      if (isNew) look('name of ${entry.path}', entry.path.codeUnits);
      if (entry is Directory) {
        search(entry);
      } else if (isNew && stat.type == FileSystemEntityType.file) {
        try {
          look(entry.path, (entry as File).readAsBytesSync());
        } on FileSystemException {
          // Not ours, or gone.
        }
      }
    }
  }

  final home = Platform.environment['HOME'];
  // On a Mac the home of the app is its container, with everything that it and
  // the system keep there: preferences, caches, addresses, windows.
  Platform.isMacOS
      ? search(Directory('$home'))
      : [...writableFolders(), Directory('$home/.config')].forEach(search);
  return result;
}

/// The files below [folders] that hold one of [pieces].
List<String> filesWith(List<Uint8List> pieces, Iterable<Directory> folders) {
  final found = <String>[];
  void search(Directory folder) {
    final List<FileSystemEntity> entries;
    try {
      entries = folder.listSync(followLinks: false);
    } on FileSystemException {
      return;
    }
    for (final entry in entries) {
      if (entry is Directory) {
        search(entry);
      } else if (entry is File) {
        try {
          final stat = entry.statSync();
          // A pipe counts as a file here, and reading one waits for ever.
          if (stat.type != FileSystemEntityType.file) continue;
          if (stat.size > 50 * 1000 * 1000) continue;
          final bytes = entry.readAsBytesSync();
          if (pieces.any((piece) => _contains(bytes, piece))) {
            found.add(entry.path);
          }
        } on FileSystemException {
          // Not ours, or gone.
        }
      }
    }
  }

  folders.forEach(search);
  return found;
}

bool _contains(Uint8List bytes, Uint8List piece) {
  outer:
  for (var i = 0; i <= bytes.length - piece.length; i++) {
    for (var n = 0; n < piece.length; n++) {
      if (bytes[i + n] != piece[n]) continue outer;
    }
    return true;
  }
  return false;
}
