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

/// The slots of one vault, which can be taken away from everyone who still
/// holds them. Writes run one after the other.
final class RevocableSlotStore implements SlotStore {
  RevocableSlotStore(this._store);

  final SlotStore _store;
  Future<void> _writing = Future.value();
  bool _revoked = false;

  /// Refuses every later write and waits for the one that is running.
  Future<void> revoke() {
    _revoked = true;
    return _writing;
  }

  @override
  Future<Uint8List?> read(Slot slot) => _store.read(slot);

  @override
  Future<void> write(Slot slot, Uint8List content) {
    final write = _writing.then((_) {
      if (_revoked) throw StateError('the vault was erased');
      return _store.write(slot, content);
    });
    _writing = write.then((_) {}, onError: (_) {});
    return write;
  }

  @override
  Future<void> delete(Slot slot) => _store.delete(slot);
}

/// Keeps the passphrase slot in [system], for example the Keychain, and the
/// others in [files]. A copied vault then lacks the passphrase slot and
/// cannot be attacked by guessing.
///
/// A vault from a Mac build without the Keychain has its passphrase slot in
/// [files]. It still opens; the next change of the passphrase moves it.
final class SplitSlotStore implements SlotStore {
  const SplitSlotStore({required this.files, required this.system});

  final SlotStore files;
  final SlotStore system;

  @override
  Future<Uint8List?> read(Slot slot) async {
    if (slot != Slot.passphrase) return files.read(slot);
    final content = await system.read(slot);
    if (content == null) return files.read(slot);
    // Left if a move was interrupted. It would open with the old passphrase.
    await files.delete(slot);
    return content;
  }

  @override
  Future<void> write(Slot slot, Uint8List content) async {
    if (slot != Slot.passphrase) return files.write(slot, content);
    await system.write(slot, content);
    await files.delete(slot);
  }

  @override
  Future<void> delete(Slot slot) async {
    await files.delete(slot);
    if (slot == Slot.passphrase) await system.delete(slot);
  }
}
