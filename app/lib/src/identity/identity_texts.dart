// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import '../../l10n/generated/app_localizations.dart';
import '../shared/failure_text.dart';

/// Whether new messages are not backed up, and the user can change that.
bool lacksBackup(IdentityStatus status) => switch (status.backup) {
  BackupState.missing || BackupState.foreign || BackupState.withheld => true,
  _ => false,
};

extension IdentityTexts on AppLocalizations {
  String backup(IdentityStatus status) => switch (status.backup) {
    BackupState.unknown => backupUnknown,
    BackupState.missing => backupMissing,
    BackupState.foreign => backupForeign,
    BackupState.withheld => backupWithheld,
    BackupState.locked => backupLocked,
    BackupState.restoring => backupRestoring(
      status.restoredChats,
      status.chatsToRestore,
    ),
    BackupState.active => backupActive,
  };

  /// Two devices can have the same name, and anyone can choose one.
  String device(String name, String? id) => [
    cleanName(name).isEmpty ? deviceUnnamed : foreignName(name),
    if (id != null) foreignId(id),
  ].join('\n');

  /// The pictures with their names, which the standard numbers.
  List<(String, String)> pictures(List<ComparisonPicture> pictures) {
    final names = comparePictureNames.split(',');
    return [
      for (final picture in pictures) (picture.symbol, names[picture.index]),
    ];
  }
}
