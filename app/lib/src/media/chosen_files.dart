// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/files.dart';
import 'package:app_matrix/pictures.dart';
import 'package:flutter/foundation.dart';

/// A file that somebody chose to send. Nothing has left the device yet, and
/// nothing of it was copied to a disk.
final class ChosenFile implements AttachmentFile {
  ChosenFile._(this.name, Uint8List start, this.size, this._bytes, this._file)
    : kind = kindOfFile(start);

  /// One that is already in memory.
  factory ChosenFile.ofBytes(String name, Uint8List bytes) => ChosenFile._(
    cleanFileName(name),
    Uint8List.sublistView(bytes, 0, bytes.length.clamp(0, fileStartSize)),
    bytes.length,
    bytes,
    null,
  );

  /// Looks at the beginning of a file that stays where it is. Null if it cannot
  /// be read, or is a folder.
  static Future<ChosenFile?> at(String path) async {
    try {
      final file = File(path);
      if ((await file.stat()).type != FileSystemEntityType.file) return null;
      final open = await file.open();
      try {
        return ChosenFile._(
          cleanFileName(file.uri.pathSegments.last),
          await open.read(fileStartSize),
          await open.length(),
          null,
          file,
        );
      } finally {
        await open.close();
      }
    } on FileSystemException {
      return null;
    }
  }

  final String name;
  final Uint8List? _bytes;
  final File? _file;

  /// The key of its row in the preview.
  final key = UniqueKey();

  /// By its first bytes, whatever its name says.
  @override
  final AttachmentKind kind;

  @override
  String? get type => null;

  @override
  final int size;

  @override
  Future<Uint8List> readAll() async => _bytes ?? await _file!.readAsBytes();

  @override
  Future<Uint8List> read(int start, int length) async {
    final end = (start + length).clamp(start, size);
    if (_bytes case final bytes?) {
      return Uint8List.sublistView(bytes, start.clamp(0, size), end);
    }
    final open = await _file!.open();
    try {
      await open.setPosition(start);
      return await open.read(length);
    } finally {
      await open.close();
    }
  }

  Stream<List<int>> open() => switch (_bytes) {
    final bytes? => Stream.value(bytes),
    null => _file!.openRead(),
  };
}

/// What somebody chose for one chat, until it is sent or put away.
@immutable
final class ChosenFiles {
  const ChosenFiles({
    required this.userId,
    required this.chatId,
    required this.files,
    this.size = PictureSize.normal,
    this.unreadable = 0,
    this.hadMore = false,
  });

  /// More at once would be a flood for whoever gets them.
  static const most = 30;

  final String userId;
  final String chatId;
  final List<ChosenFile> files;

  /// How much of the pictures is sent.
  final PictureSize size;

  /// How many could not be read.
  final int unreadable;
  final bool hadMore;

  ChosenFiles _with({
    List<ChosenFile>? files,
    PictureSize? size,
    int? unreadable,
    bool? hadMore,
  }) => ChosenFiles(
    userId: userId,
    chatId: chatId,
    files: files ?? this.files,
    size: size ?? this.size,
    unreadable: unreadable ?? this.unreadable,
    hadMore: hadMore ?? this.hadMore,
  );

  ChosenFiles add(PickedFiles picked) {
    final all = [...files, ...picked.files];
    return _with(
      files: List.unmodifiable(all.take(most)),
      unreadable: picked.unreadable,
      hadMore: all.length > most,
    );
  }

  ChosenFiles remove(ChosenFile file) => _with(
    files: List.unmodifiable(files.where((f) => f != file)),
    unreadable: 0,
    hadMore: false,
  );

  ChosenFiles move(ChosenFile file, int by) {
    final next = [...files];
    final at = next.indexOf(file);
    if (at < 0) return this;
    next
      ..removeAt(at)
      ..insert((at + by).clamp(0, next.length), file);
    return _with(files: List.unmodifiable(next));
  }

  ChosenFiles sized(PictureSize size) => _with(size: size);
}

/// What came back from the system.
typedef PickedFiles = ({List<ChosenFile> files, int unreadable});

/// The chosen files that are not sent yet. They outlive the screen, because on
/// phones the app is covered while somebody chooses. Only in memory, and only
/// while the vault is open.
final class WaitingFiles extends ValueNotifier<ChosenFiles?> {
  WaitingFiles() : super(null);

  bool _isLocked = true;

  void unlock() => _isLocked = false;

  void lock() {
    _isLocked = true;
    value = null;
  }

  /// Adds to what waits for the same chat, or takes its place.
  void put(String userId, String chatId, PickedFiles picked) {
    if (_isLocked || picked.files.isEmpty && picked.unreadable == 0) return;
    final waiting = of(userId, chatId);
    value =
        (waiting ??
                ChosenFiles(userId: userId, chatId: chatId, files: const []))
            .add(picked);
  }

  void change(ChosenFiles next) {
    if (!_isLocked) value = next.files.isEmpty ? null : next;
  }

  ChosenFiles? of(String? userId, String chatId) => switch (value) {
    final waiting? when waiting.userId == userId && waiting.chatId == chatId =>
      waiting,
    _ => null,
  };

  void clear() => value = null;
}
