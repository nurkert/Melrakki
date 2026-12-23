// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Keeps [directory] and everything in it out of iCloud, Finder and Time
/// Machine backups. Android does this for the whole app in its manifest;
/// Windows and Linux have no such setting.
void excludeFromBackup(Directory directory) {
  if (!Platform.isMacOS && !Platform.isIOS) return;
  final library = DynamicLibrary.process();
  final createUrl = library
      .lookupFunction<
        Pointer<Void> Function(Pointer<Void>, Pointer<Uint8>, Long, Uint8),
        Pointer<Void> Function(Pointer<Void>, Pointer<Uint8>, int, int)
      >('CFURLCreateFromFileSystemRepresentation');
  final setProperty = library
      .lookupFunction<
        Uint8 Function(
          Pointer<Void>,
          Pointer<Void>,
          Pointer<Void>,
          Pointer<Void>,
        ),
        int Function(Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Void>)
      >('CFURLSetResourcePropertyForKey');
  final release = library
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('CFRelease');
  Pointer<Void> constant(String name) =>
      library.lookup<Pointer<Void>>(name).value;

  final path = directory.absolute.path;
  final done = using((arena) {
    final text = path.toNativeUtf8(allocator: arena);
    final url = createUrl(nullptr, text.cast(), utf8.encode(path).length, 1);
    if (url == nullptr) return false;
    try {
      return setProperty(
            url,
            constant('kCFURLIsExcludedFromBackupKey'),
            constant('kCFBooleanTrue'),
            nullptr,
          ) !=
          0;
    } finally {
      release(url);
    }
  });
  if (!done) throw FileSystemException('not excluded from backups', path);
}
