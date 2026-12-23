// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// The folder of the vault. It is created with the vault, not before.
Future<Directory> vaultDirectory() async => Directory(
  vaultPath(
    Platform.operatingSystem,
    Platform.environment,
    systemFolder: Platform.isIOS || Platform.isMacOS
        ? p.join((await getLibraryDirectory()).path, 'Application Support')
        : Platform.isAndroid
        ? (await getApplicationSupportDirectory()).path
        : '',
  ),
);

/// Rests only on the permanent ID, never on the name of the product or of the
/// program, so that neither can move the data.
///
/// On Windows it is the folder that does not roam: a vault belongs to one
/// computer, and a server of a company should not get a copy.
@visibleForTesting
String vaultPath(
  String system,
  Map<String, String> environment, {
  String systemFolder = '',
}) {
  final path = system == 'windows' ? p.windows : p.posix;
  String? folder(String name) {
    final value = environment[name];
    return value != null && path.isAbsolute(value) ? value : null;
  }

  final base = switch (system) {
    // Relative paths do not count, says the XDG specification.
    'linux' =>
      folder('XDG_DATA_HOME') ??
          path.join(folder('HOME') ?? '/', '.local', 'share'),
    'windows' => folder('LOCALAPPDATA') ?? systemFolder,
    _ => systemFolder,
  };
  if (!path.isAbsolute(base)) throw StateError('no folder for data');
  return path.join(base, PermanentIds.dataDirectory, 'vault');
}
