// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Free of Flutter, so that a separate Dart process can use it.
import 'dart:io';
import 'dart:typed_data';

import 'package:app_vault/src/keys/slot.dart';
import 'package:app_vault/src/keys/slot_store.dart';
import 'package:app_vault/src/keys/system_key_store.dart';

/// Called before and after every step that changes something.
typedef Step = Future<void> Function();

Future<void> _noStep() async {}

/// Stands for Keychain and Keystore: one file per entry, so it survives a
/// killed process. Says nothing about the real ones.
class FileKeyStore implements SystemKeyStore {
  FileKeyStore(this.directory, {this.step = _noStep});

  final Directory directory;
  final Step step;

  /// Set to false to act as if the person cancelled or changed biometrics.
  bool releases = true;

  File _plain(String name) => File('${directory.path}/$name');
  File _guarded(String name) => File('${directory.path}/$name.guarded');

  List<String> get files => directory.existsSync()
      ? [for (final f in directory.listSync()) f.uri.pathSegments.last]
      : [];

  Future<void> _write(File file, String value) async {
    await step();
    directory.createSync(recursive: true);
    // An entry of a real key store appears whole or not at all.
    File('${directory.path}.partial')
      ..writeAsStringSync(value, flush: true)
      ..renameSync(file.path);
    await step();
  }

  Future<void> _delete(File file) async {
    await step();
    if (file.existsSync()) file.deleteSync();
    await step();
  }

  String? _read(File file) =>
      file.existsSync() ? file.readAsStringSync() : null;

  @override
  Future<Set<String>> names() async => {
    for (final name in files)
      if (!name.endsWith('.guarded')) name,
  };

  @override
  Future<String?> read(String name) async => _read(_plain(name));

  @override
  Future<void> write(String name, String value) => _write(_plain(name), value);

  @override
  Future<void> delete(String name) => _delete(_plain(name));

  @override
  Future<void> deleteAll() async {
    for (final name in await names()) {
      await delete(name);
    }
  }

  @override
  Future<String?> readGuarded(String name) async =>
      releases ? _read(_guarded(name)) : null;

  @override
  Future<void> writeGuarded(String name, String value) =>
      _write(_guarded(name), value);

  @override
  Future<void> deleteGuarded(String name) => _delete(_guarded(name));
}

/// Adds steps around the changes of another store.
class SteppedSlotStore implements SlotStore {
  const SteppedSlotStore(this._store, this._step);

  final SlotStore _store;
  final Step _step;

  @override
  Future<Uint8List?> read(Slot slot) => _store.read(slot);

  @override
  Future<void> write(Slot slot, Uint8List content) async {
    await _step();
    await _store.write(slot, content);
    await _step();
  }

  @override
  Future<void> delete(Slot slot) async {
    await _step();
    await _store.delete(slot);
    await _step();
  }
}

/// Calls back before each access to another store.
class ObservedSlotStore implements SlotStore {
  const ObservedSlotStore(
    this._store, {
    this.onRead,
    this.onWrite,
    this.onDelete,
  });

  final SlotStore _store;
  final void Function(Slot slot)? onRead;
  final Future<void> Function(Slot slot)? onWrite;
  final void Function(Slot slot)? onDelete;

  @override
  Future<Uint8List?> read(Slot slot) {
    onRead?.call(slot);
    return _store.read(slot);
  }

  @override
  Future<void> write(Slot slot, Uint8List content) async {
    await onWrite?.call(slot);
    await _store.write(slot, content);
  }

  @override
  Future<void> delete(Slot slot) {
    onDelete?.call(slot);
    return _store.delete(slot);
  }
}
