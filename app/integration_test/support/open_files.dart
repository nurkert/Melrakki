// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// Looks many times a second at what this process has open: files that it can
/// write to, and ports that listen. A file that lives for less than the time
/// between two looks is missed.
final class OpenFiles {
  OpenFiles() : _before = _look() {
    _timer = Timer.periodic(const Duration(milliseconds: 5), (_) {
      looks++;
      found.addAll(_look().difference(_before));
    });
  }

  final Set<String> _before;
  late final Timer _timer;

  /// Such as `file /tmp/name` and `port 1234`.
  final found = <String>{};
  var looks = 0;

  void stop() => _timer.cancel();

  static Set<String> _look() => Platform.isLinux ? _linux() : _apple();

  static Set<String> _linux() {
    final found = <String>{};
    final sockets = <String>{};
    for (final link in Directory(
      '/proc/self/fd',
    ).listSync(followLinks: false)) {
      try {
        final target = Link(link.path).targetSync();
        if (target.startsWith('socket:[')) {
          sockets.add(target.substring(8, target.length - 1));
        } else if (target.startsWith('/') && !target.startsWith('/dev/')) {
          final name = link.uri.pathSegments.last;
          final info = File('/proc/self/fdinfo/$name').readAsStringSync();
          final flags = RegExp(r'flags:\s*(\d+)').firstMatch(info)!.group(1)!;
          // The lowest two bits: 0 is only for reading.
          if (int.parse(flags, radix: 8) & 3 != 0) found.add('file $target');
        }
      } on FileSystemException {
        // Closed meanwhile.
      }
    }
    for (final table in ['tcp', 'tcp6', 'udp', 'udp6']) {
      final file = File('/proc/self/net/$table');
      if (!file.existsSync()) continue;
      for (final line in file.readAsLinesSync().skip(1)) {
        final parts = line.trim().split(RegExp(r'\s+'));
        final listens = parts[3] == '0A' || table.startsWith('udp');
        if (listens && sockets.contains(parts[9])) {
          found.add('port ${int.parse(parts[1].split(':').last, radix: 16)}');
        }
      }
    }
    return found;
  }

  static final _fcntl = DynamicLibrary.process()
      .lookupFunction<
        Int Function(Int, Int, VarArgs<(Pointer<Uint8>,)>),
        int Function(int, int, Pointer<Uint8>)
      >('fcntl');
  static final _socketName = DynamicLibrary.process()
      .lookupFunction<
        Int Function(Int, Pointer<Uint8>, Pointer<Uint32>),
        int Function(int, Pointer<Uint8>, Pointer<Uint32>)
      >('getsockname');

  static Set<String> _apple() {
    const getFlags = 3, getPath = 50, pathSize = 1024;
    const internet = {2, 30};
    final found = <String>{};
    final buffer = calloc<Uint8>(pathSize);
    final size = calloc<Uint32>();
    for (var file = 0; file < 1024; file++) {
      final flags = _fcntl(file, getFlags, nullptr);
      if (flags < 0) continue;
      if (_fcntl(file, getPath, buffer) == 0) {
        final path = buffer.cast<Utf8>().toDartString();
        if (flags & 3 != 0 && !path.startsWith('/dev/')) {
          found.add('file $path');
        }
        continue;
      }
      size.value = pathSize;
      if (_socketName(file, buffer, size) == 0 &&
          internet.contains(buffer[1])) {
        found.add('port ${buffer[2] << 8 | buffer[3]}');
      }
    }
    calloc
      ..free(buffer)
      ..free(size);
    return found;
  }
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
          if (entry.lengthSync() > 50 * 1000 * 1000) continue;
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
