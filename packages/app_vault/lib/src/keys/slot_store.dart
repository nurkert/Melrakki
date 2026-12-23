// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'slot.dart';

/// Where the content of a slot lies. It is encrypted already.
abstract interface class SlotStore {
  /// The content, or null if there is none.
  Future<Uint8List?> read(Slot slot);

  /// Replaces the content. Whenever this is interrupted, a later [read] gives
  /// either the old or the new content, never a mixture.
  Future<void> write(Slot slot, Uint8List content);

  Future<void> delete(Slot slot);
}

/// One file per slot, so damage to one never reaches another.
final class FileSlotStore implements SlotStore {
  FileSlotStore(this.directory);

  final Directory directory;

  File _file(Slot slot) => File(p.join(directory.path, '${slot.name}.slot'));
  File _temporary(Slot slot) => File('${_file(slot).path}.new');

  @override
  Future<Uint8List?> read(Slot slot) async {
    try {
      return await _file(slot).readAsBytes();
    } on PathNotFoundException {
      return null;
    }
  }

  @override
  Future<void> write(Slot slot, Uint8List content) async {
    final temporary = _temporary(slot);
    await temporary.writeAsBytes(content, flush: true);
    await temporary.rename(_file(slot).path);
  }

  /// Also removes what an interrupted [write] left, which would still open.
  @override
  Future<void> delete(Slot slot) async {
    for (final file in [_temporary(slot), _file(slot)]) {
      try {
        await file.delete();
      } on PathNotFoundException {
        continue;
      }
    }
  }
}

/// Keeps the passphrase slot in [system], for example the Keychain, and the
/// others in [files]. A copied vault then lacks the passphrase slot and
/// cannot be attacked by guessing.
final class SplitSlotStore implements SlotStore {
  const SplitSlotStore({required this.files, required this.system});

  final SlotStore files;
  final SlotStore system;

  SlotStore _of(Slot slot) => slot == Slot.passphrase ? system : files;

  @override
  Future<Uint8List?> read(Slot slot) => _of(slot).read(slot);

  @override
  Future<void> write(Slot slot, Uint8List content) =>
      _of(slot).write(slot, content);

  @override
  Future<void> delete(Slot slot) => _of(slot).delete(slot);
}
