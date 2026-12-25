// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

/// A file that is played, without a place on the disk. Its bytes stay in
/// memory: only the parts that are needed are asked for, and none is kept.
final class MediaSource {
  const MediaSource({
    required this.length,
    required this.type,
    required this._read,
  });

  MediaSource.memory(Uint8List bytes, {required this.type})
    : length = bytes.length,
      _read = ((start, length) async =>
          Uint8List.sublistView(bytes, start, start + length));

  /// In bytes.
  final int length;

  /// Such as `video/mp4` or `audio/ogg`. It has to say what the file is, not
  /// what a sender calls it.
  final String type;

  final Future<Uint8List> Function(int start, int length) _read;

  /// Exactly [count] bytes, fewer only at the end of the file. Fails with
  /// [SourceFailed] if they cannot be had, whatever the reason.
  Future<Uint8List> read(int start, int count) async {
    if (start < 0 || count < 0 || start > length) throw const SourceFailed();
    final wanted = start + count > length ? length - start : count;
    try {
      final first = await _read(start, wanted);
      if (first.length == wanted) return first;
      // A source may hand out less at a time.
      final all = BytesBuilder(copy: false)..add(first);
      while (all.length < wanted) {
        final next = await _read(start + all.length, wanted - all.length);
        if (next.isEmpty) break;
        all.add(next);
      }
      if (all.length == wanted) return all.takeBytes();
    } catch (_) {
      // Not passed on: the text of an error could say what the file is.
    }
    throw const SourceFailed();
  }
}

final class SourceFailed implements Exception {
  const SourceFailed();
}
