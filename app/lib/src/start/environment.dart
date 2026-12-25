// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/native_library.dart';
import 'package:app_matrix/pictures.dart';
import 'package:app_player/app_player.dart';
import 'package:app_vault/app_vault.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import '../brand.g.dart';
import '../browser/browser_trips.dart';
import '../media/file_drops.dart';
import '../media/system_files.dart';
import '../notices/system_notices.dart';
import 'data_directory.dart';
import 'system_links.dart';

/// What the app gets from the system it runs on. Tests replace parts of it.
final class AppEnvironment {
  const AppEnvironment({
    this.openVault = _openVault,
    this.loadLibraries = loadEncryptionLibrary,
    this.openAccount = _openAccount,
    this.brightnessFile = _brightnessFile,
    this.openLink = _openLink,
    this.pickPicture = _pickPicture,
    this.openPlayer = AppPlayer.new,
    this.links,
    this.browserGate,
    this.files = const SystemFiles(),
    this.drops,
    this.notices,
    this.uptime = timeSinceBoot,
    this.newStopwatch = Stopwatch.new,
    this.now = DateTime.now,
    this.policy,
    this.offersWorkplace = kDebugMode,
    this.computerLocks,
    this.suspendsInBackground,
  });

  final Future<Vault> Function(BiometricPromptText prompt) openVault;
  final Future<void> Function() loadLibraries;
  final Future<ChatAccount> Function(
    DeviceProfile profile,
    OpenDatabase openDatabase,
    OpenSearchIndex openSearchIndex,
  )
  openAccount;
  final Future<File> Function() brightnessFile;
  final Future<bool> Function(Uri address) openLink;
  final Future<Uint8List?> Function() pickPicture;

  /// Called once for each time the vault is open.
  final AppPlayer Function() openPlayer;

  /// Null listens to the system.
  final SystemLinks? links;
  final SystemFiles files;

  /// Null listens to the system.
  final FileDrops? drops;
  final SystemNotices? notices;

  /// Null is the way of the system.
  final BrowserGate? browserGate;
  final Duration Function() uptime;

  /// Stands still while the computer sleeps, unlike [uptime].
  final Stopwatch Function() newStopwatch;
  final DateTime Function() now;

  /// Null takes the one that belongs to the profile of the vault.
  final LockPolicy? policy;

  /// Whether the first page offers the workplace profile. Not in released
  /// builds: so far it keeps other chats out, but none can be chosen and
  /// nothing old is deleted.
  final bool offersWorkplace;

  /// Null uses what the system reports.
  final Stream<void>? computerLocks;
  final bool? suspendsInBackground;

  static Future<Vault> _openVault(BiometricPromptText prompt) async =>
      platformVault(await vaultDirectory(), prompt);

  static Future<bool> _openLink(Uri address) async {
    try {
      return await launchUrl(address, mode: LaunchMode.externalApplication);
    } on PlatformException {
      return false;
    }
  }

  static Future<Uint8List?> _pickPicture() async {
    final XFile? file;
    try {
      file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        // Otherwise iOS asks for access to all pictures.
        requestFullMetadata: false,
      );
    } on PlatformException {
      return null;
    }
    if (file == null) return null;
    final bytes = await file.readAsBytes();
    // Phones hand over an unencrypted copy, computers the picture itself.
    if (Platform.isIOS || Platform.isAndroid) {
      await File(file.path).delete().then((_) {}, onError: (_) {});
    }
    return bytes;
  }

  /// Beside the vault, not in it.
  static Future<File> _brightnessFile() async =>
      File('${(await vaultDirectory()).parent.path}/brightness');

  static Future<ChatAccount> _openAccount(
    DeviceProfile profile,
    OpenDatabase openDatabase,
    OpenSearchIndex openSearchIndex,
  ) => MatrixAccount.open(
    profile: profile,
    openDatabase: openDatabase,
    openSearchIndex: openSearchIndex,
    preparePicture: redrawnPicture,
    loadLibrary: loadEncryptionLibrary,
  );
}

final environmentProvider = Provider((_) => const AppEnvironment());

/// The name of this session in the user's list of devices. The server sees it,
/// so it says nothing about the computer but its system.
String deviceName([String? system]) {
  final name = switch (system ?? Platform.operatingSystem) {
    'macos' => 'macOS',
    'ios' => 'iOS',
    'linux' => 'Linux',
    'windows' => 'Windows',
    'android' => 'Android',
    final other => other,
  };
  return '${Brand.shortName}, $name';
}
