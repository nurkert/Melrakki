// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';
import 'dart:typed_data';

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
