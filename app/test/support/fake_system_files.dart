// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ui';

import 'package:app/src/media/chosen_files.dart';
import 'package:app/src/media/system_files.dart';
import 'package:flutter/foundation.dart';

/// What the system does with files, without a system.
final class FakeSystemFiles extends SystemFiles {
  static bool get _isPhone => defaultTargetPlatform == TargetPlatform.iOS;

  /// The next choice, and what lies on the clipboard.
  PickedFiles chosen = PickedFiles.nothing;
  PickedFiles copied = PickedFiles.nothing;

  /// Why nothing can be chosen.
  SourceException? problem;

  /// Whether a file with the name is there already, so that somebody is asked.
  bool isTaken = false;

  /// Files on this computer, by their path.
  final onDisk = <String, ChosenFile>{};
  Handout handout = Handout.done;

  /// What was done, with the name of the file.
  final calls = <String>[];

  @override
  List<FileSource> get sources =>
      _isPhone ? FileSource.values : const [FileSource.files];

  @override
  bool get canSave => !_isPhone;

  @override
  bool get canOpen => !_isPhone;

  @override
  bool get canShare => true;

  @override
  Future<PickedFiles> pick(FileSource source) async {
    calls.add('pick ${source.name}');
    if (problem case final problem?) throw problem;
    return chosen;
  }

  @override
  Future<PickedFiles> readPaths(List<String> paths) async => PickedFiles([
    for (final path in paths) ?onDisk[path],
  ], folders: paths.where((p) => !onDisk.containsKey(p)).length);

  @override
  Future<PickedFiles> paste(String pictureName) async => copied;

  @override
  Future<Handout> save(
    Export export, {
    required Future<bool> Function(String name) mayReplace,
  }) async => isTaken && !await mayReplace(export.name)
      ? Handout.stopped
      : _note('save', export);

  @override
  bool get canOpenSettings => _isPhone;

  @override
  Future<void> openSettings() async => calls.add('settings');

  @override
  bool get canOpenMicrophone => true;

  @override
  Future<void> openMicrophone() async => calls.add('microphone settings');

  @override
  Future<Handout> openElsewhere(Export export) async => _note('open', export);

  @override
  Future<Handout> share(Export export, {Rect? from}) async =>
      _note('share', export);

  Handout _note(String what, Export export) {
    calls.add('$what ${export.name}');
    return handout;
  }

  @override
  Future<void> forgetCopies() async => calls.add('forget');
}
