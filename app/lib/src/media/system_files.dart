// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_vault/app_vault.dart' show excludeFromBackup;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../start/data_directory.dart';
import 'chosen_files.dart';

/// Where somebody takes files from.
enum FileSource { photos, camera, files }

/// How handing out a file ended.
enum Handout {
  done,
  stopped,
  failed,

  /// The file that was to be replaced is gone, and the new one is not whole.
  damaged,
}

/// The system gave nothing, for a reason that somebody has to hear.
final class SourceException implements Exception {
  const SourceException({required this.isRefused});

  /// Only the settings of the system can change it.
  final bool isRefused;

  /// What the plugins say, or null if somebody only pressed twice.
  static SourceException? of(PlatformException problem) =>
      switch (problem.code) {
        'camera_access_denied' ||
        'camera_access_restricted' ||
        'photo_access_denied' ||
        'photo_access_restricted' => const SourceException(isRefused: true),
        'already_active' || 'multiple_request' => null,
        _ => const SourceException(isRefused: false),
      };
}

/// A file on its way out of the app, under the name it gets there.
typedef Export = ({String name, String? type, AttachmentFile file});

/// Files that come from the system or go to it. Tests replace it.
class SystemFiles {
  const SystemFiles() : _choosePlace = null, _copiesFolder = null;

  /// With a folder for the copies, and a place instead of the window.
  @visibleForTesting
  const SystemFiles.at({
    required Future<Directory> Function() copies,
    Future<String?> Function(String name)? place,
  }) : _copiesFolder = copies,
       _choosePlace = place;

  final Future<String?> Function(String name)? _choosePlace;
  final Future<Directory> Function()? _copiesFolder;

  static bool get _isPhone => Platform.isIOS || Platform.isAndroid;

  /// What can be chosen from. Computers have one window for everything.
  List<FileSource> get sources => _isPhone
      ? const [FileSource.photos, FileSource.camera, FileSource.files]
      : const [FileSource.files];

  /// Whether a place can be chosen to save a file. Phones do that in their
  /// sheet for sharing.
  bool get canSave => !_isPhone;
  bool get canShare => !Platform.isLinux;
  bool get canOpen => !_isPhone;

  /// So much of what a phone hands over fits into memory at once.
  static const _mostInMemory = 200 * 1000 * 1000;

  /// Whether there is a way to the settings for what was refused.
  bool get canOpenSettings => Platform.isIOS;

  Future<void> openSettings() async {
    try {
      await launchUrl(Uri(scheme: 'app-settings'));
    } on PlatformException {
      return;
    }
  }

  /// Whether there is a way to where the microphone was refused.
  bool get canOpenMicrophone => Platform.isIOS || Platform.isMacOS;

  Future<void> openMicrophone() async {
    if (Platform.isIOS) return openSettings();
    try {
      await launchUrl(
        Uri.parse(
          'x-apple.systempreferences:com.apple.preference.security'
          '?Privacy_Microphone',
        ),
      );
    } on PlatformException {
      return;
    }
  }

  /// Fails with a [SourceException].
  Future<PickedFiles> pick(FileSource source) async {
    final List<XFile> picked;
    try {
      picked = switch (source) {
        FileSource.photos => await ImagePicker().pickMultipleMedia(
          // Otherwise iOS asks for access to all pictures.
          requestFullMetadata: false,
          limit: ChosenFiles.most,
        ),
        FileSource.camera => [
          ?await ImagePicker().pickImage(
            source: ImageSource.camera,
            requestFullMetadata: false,
          ),
        ],
        FileSource.files => await openFiles(),
      };
    } on PlatformException catch (problem) {
      final said = SourceException.of(problem);
      if (said != null) throw said;
      return PickedFiles.nothing;
    }
    return _isPhone
        ? _takeOver(picked)
        : readPaths([for (final file in picked) file.path]);
  }

  /// Phones hand over unencrypted copies. They come into memory, and go.
  static Future<PickedFiles> _takeOver(List<XFile> picked) async {
    final files = <ChosenFile>[];
    var unreadable = 0;
    var room = _mostInMemory;
    for (final (i, copy) in picked.indexed) {
      try {
        final size = await copy.length();
        if (i >= ChosenFiles.most || size > room) {
          unreadable++;
        } else {
          room -= size;
          files.add(ChosenFile.ofBytes(copy.name, await copy.readAsBytes()));
        }
      } on IOException {
        unreadable++;
      }
      await File(copy.path).delete().then((_) {}, onError: (_) {});
    }
    return PickedFiles(files, unreadable: unreadable);
  }

  /// Files that lie on this computer, and stay there.
  Future<PickedFiles> readPaths(List<String> paths) async {
    final files = <ChosenFile>[];
    var unreadable = 0;
    var folders = 0;
    // One more tells that there was more.
    for (final path in paths.take(ChosenFiles.most + 1)) {
      final file = await ChosenFile.at(path);
      if (file != null) {
        files.add(file);
      } else {
        await Directory(path).exists() ? folders++ : unreadable++;
      }
    }
    return PickedFiles(files, unreadable: unreadable, folders: folders);
  }

  /// Files or a picture on the clipboard. Text goes first, because a table
  /// that was copied is there as a picture as well.
  Future<PickedFiles> paste(String pictureName) async {
    const nothing = PickedFiles.nothing;
    try {
      if (!Platform.isAndroid) {
        final paths = await Pasteboard.files();
        if (paths.isNotEmpty) {
          final all = [
            for (final path in paths)
              if (Uri.tryParse(path) case final uri? when uri.isScheme('file'))
                uri.toFilePath()
              else
                path,
          ];
          final picked = await readPaths(all);
          if (picked.files.isNotEmpty || picked.folders > 0) return picked;
        }
      }
      if (await Clipboard.hasStrings()) return nothing;
      final image = await Pasteboard.image;
      if (image == null || image.isEmpty) return nothing;
      return PickedFiles([ChosenFile.ofBytes('$pictureName.png', image)]);
    } on PlatformException {
      return nothing;
    } on MissingPluginException {
      return nothing;
    }
  }

  static const _piece = 1 << 20;

  static Future<void> _write(AttachmentFile file, File target) async {
    final out = await target.open(mode: FileMode.write);
    try {
      for (var at = 0; at < file.size; at += _piece) {
        await out.writeFrom(await file.read(at, _piece));
      }
      await out.flush();
    } finally {
      await out.close();
    }
    await _mark(target);
  }

  /// Tells Windows that the file came from somebody else, so that it asks
  /// before it does anything with it. macOS notes that by itself.
  static Future<void> _mark(File target) async {
    if (!Platform.isWindows) return;
    try {
      await File('${target.path}:Zone.Identifier')
          .writeAsString('[ZoneTransfer]\r\nZoneId=3\r\n');
    } on FileSystemException {
      // Some disks cannot note it.
    }
  }

  static Future<void> _remove(File file) async {
    try {
      await file.delete();
    } on FileSystemException {
      // It is gone already, or the disk is.
    }
  }

  /// Writes all of [file] to [path], or leaves there what there was.
  static Future<Handout> _store(AttachmentFile file, String path) async {
    final isThere = await File(path).exists();
    // Through a link, the file it leads to is meant.
    final target = File(
      isThere ? await File(path).resolveSymbolicLinks() : path,
    );
    final part = File(
      '${target.path}.${DateTime.now().microsecondsSinceEpoch}.part',
    );
    try {
      await part.create(exclusive: true);
    } on FileSystemException {
      return _storeInPlace(file, target, isThere: isThere);
    }
    try {
      await _write(file, part);
      await part.rename(target.path);
      return Handout.done;
    } catch (_) {
      await _remove(part);
      rethrow;
    }
  }

  /// Where only this one file may be written, as in the sandbox of macOS.
  static Future<Handout> _storeInPlace(
    AttachmentFile file,
    File target, {
    required bool isThere,
  }) async {
    // Most of what can go wrong does so before anything is lost.
    for (var at = 0; at < file.size; at += _piece) {
      await file.read(at, _piece);
    }
    try {
      await _write(file, target);
      return Handout.done;
    } catch (_) {
      if (isThere) return Handout.damaged;
      await _remove(target);
      rethrow;
    }
  }

  /// Lets somebody choose a place, and writes the file there. Where the window
  /// of the system does not ask before a file is replaced, [mayReplace] does.
  Future<Handout> save(
    Export export, {
    required Future<bool> Function(String name) mayReplace,
  }) async {
    try {
      final path = _choosePlace == null
          ? (await getSaveLocation(suggestedName: export.name))?.path
          : await _choosePlace(export.name);
      if (path == null) return Handout.stopped;
      // GTK replaces without a word unless it is told otherwise, and the
      // package does not tell it.
      if (Platform.isLinux &&
          await File(path).exists() &&
          !await mayReplace(p.basename(path))) {
        return Handout.stopped;
      }
      return await _store(export.file, path);
    } on AccountException {
      return Handout.failed;
    } on IOException {
      return Handout.failed;
    } on PlatformException {
      return Handout.failed;
    }
  }

  /// Copies lie beside the vault, where nobody else on this computer looks.
  Future<Directory> _copies() async =>
      await _copiesFolder?.call() ??
      Directory(p.join((await vaultDirectory()).parent.path, 'copies'));

  Future<File> _copy(Export export) async {
    final all = await (await _copies()).create(recursive: true);
    // Before the first of them: a backup would keep it after the lock.
    excludeFromBackup(all);
    final own = await all.createTemp();
    final target = File(p.join(own.path, export.name));
    await _write(export.file, target);
    return target;
  }

  /// Gives a copy to the program that the system has for it.
  Future<Handout> openElsewhere(Export export) async {
    try {
      final copy = await _copy(export);
      final isOpen = await launchUrl(Uri.file(copy.path));
      return isOpen ? Handout.done : Handout.stopped;
    } on AccountException {
      return Handout.failed;
    } on IOException {
      return Handout.failed;
    } on PlatformException {
      return Handout.stopped;
    }
  }

  /// Gives a copy to the sheet of the system, which grows out of [from].
  Future<Handout> share(Export export, {Rect? from}) async {
    try {
      final copy = await _copy(export);
      final result = await SharePlus.instance.share(
        ShareParams(
          files: [XFile(copy.path, mimeType: export.type)],
          sharePositionOrigin: from,
        ),
      );
      return result.status == ShareResultStatus.dismissed
          ? Handout.stopped
          : Handout.done;
    } on AccountException {
      return Handout.failed;
    } on IOException {
      return Handout.failed;
    } on PlatformException {
      return Handout.failed;
    }
  }

  /// Deletes every copy that was made: on lock, on start, and when the vault is
  /// opened. One that a program still holds does not keep the others.
  Future<void> forgetCopies() async {
    final places = [
      await _copies(),
      // The sheet of Android makes one more.
      if (Platform.isAndroid)
        Directory(p.join((await getTemporaryDirectory()).path, 'share_plus')),
    ];
    for (final place in places) {
      try {
        await for (final copy in place.list(followLinks: false)) {
          try {
            await copy.delete(recursive: true);
          } on FileSystemException {
            // The next time tries again.
          }
        }
        await place.delete();
      } on FileSystemException {
        // There was none, or not all of them could go.
      }
    }
  }
}
