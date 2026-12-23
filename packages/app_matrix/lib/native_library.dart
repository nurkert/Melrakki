// SPDX-License-Identifier: AGPL-3.0-or-later

/// Apart from the account, because this needs Flutter and the account does not.
library;

import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:flutter_vodozemac/flutter_vodozemac.dart' as plugin;
import 'package:meta/meta.dart';
import 'package:vodozemac/vodozemac.dart' as vod;

/// Loads the library that encrypts messages. The app calls this once before it
/// opens an account; calling it again does nothing.
Future<void> loadEncryptionLibrary() async {
  if (vod.isInitialized()) return;
  try {
    await plugin.init(
      libraryPath: bundledLibraries(
        Platform.operatingSystem,
        Platform.resolvedExecutable,
      ),
    );
  } catch (_) {
    throw const AccountException(AccountFailure.encryptionUnavailable);
  }
}

/// The folder with the library of this build, or null where the plugin finds it.
///
/// On Linux and Windows the plugin looks into the current folder first. A file
/// of the right name in a folder with downloads would be loaded from there.
@visibleForTesting
String? bundledLibraries(String system, String program) => switch (system) {
  'linux' => '${Uri.file(program, windows: false).resolve('lib/')}',
  'windows' => '${Uri.file(program, windows: true).resolve('.')}',
  _ => null,
};
