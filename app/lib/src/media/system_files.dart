// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:file_selector/file_selector.dart';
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
enum Handout { done, stopped, failed }

/// A file on its way out of the app, under the name it gets there.
typedef Export = ({String name, String? type, AttachmentFile file});

/// Files that come from the system or go to it. Tests replace it.
class SystemFiles {
  const SystemFiles();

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

  Future<PickedFiles> pick(FileSource source) async {
    const nothing = (files: <ChosenFile>[], unreadable: 0);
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
    } on PlatformException {
      return nothing;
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
    return (files: files, unreadable: unreadable);
  }

  /// Files that lie on this computer, and stay there.
  Future<PickedFiles> readPaths(List<String> paths) async {
    final files = <ChosenFile>[];
    var unreadable = 0;
    // One more tells that there was more.
    for (final path in paths.take(ChosenFiles.most + 1)) {
      final file = await ChosenFile.at(path);
      file == null ? unreadable++ : files.add(file);
    }
    return (files: files, unreadable: unreadable);
  }

  /// Files or a picture on the clipboard. Text goes first, because a table
  /// that was copied is there as a picture as well.
  Future<PickedFiles> paste(String pictureName) async {
    const nothing = (files: <ChosenFile>[], unreadable: 0);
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
          if (picked.files.isNotEmpty) return picked;
        }
      }
      if (await Clipboard.hasStrings()) return nothing;
      final image = await Pasteboard.image;
      if (image == null || image.isEmpty) return nothing;
      return (
        files: [ChosenFile.ofBytes('$pictureName.png', image)],
        unreadable: 0,
      );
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

  /// Lets somebody choose a place, and writes the file there.
  Future<Handout> save(Export export) async {
    try {
      final place = await getSaveLocation(suggestedName: export.name);
      if (place == null) return Handout.stopped;
      final target = File(place.path);
      await _write(export.file, target);
      await _mark(target);
      return Handout.done;
    } on AccountException {
      return Handout.failed;
    } on IOException {
      return Handout.failed;
    } on PlatformException {
      return Handout.failed;
    }
  }

  /// Copies lie beside the vault, where nobody else on this computer looks.
  static Future<Directory> _copies() async =>
      Directory(p.join((await vaultDirectory()).parent.path, 'copies'));

  static Future<File> _copy(Export export) async {
    final all = await (await _copies()).create(recursive: true);
    final own = await all.createTemp();
    final target = File(p.join(own.path, export.name));
    await _write(export.file, target);
    await _mark(target);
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

  /// Deletes every copy that was made, on lock and on start.
  Future<void> forgetCopies() async {
    final places = [
      await _copies(),
      // The sheet of Android makes one more.
      if (Platform.isAndroid)
        Directory(p.join((await getTemporaryDirectory()).path, 'share_plus')),
    ];
    for (final place in places) {
      try {
        await place.delete(recursive: true);
      } on FileSystemException {
        // There was none, or a program still has it open. The next start
        // tries again.
      }
    }
  }
}
