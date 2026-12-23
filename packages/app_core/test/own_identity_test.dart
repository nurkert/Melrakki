// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

void main() {
  IdentityStatus status({
    IdentityState state = IdentityState.confirmed,
    BackupState backup = BackupState.restoring,
    int restoredChats = 1,
    int chatsToRestore = 2,
    bool takesKey = true,
    bool hasSecrets = true,
    bool hasOtherDevices = true,
    ShownKey shownKey = ShownKey.none,
  }) => IdentityStatus(
    state: state,
    backup: backup,
    restoredChats: restoredChats,
    chatsToRestore: chatsToRestore,
    takesKey: takesKey,
    hasSecrets: hasSecrets,
    hasOtherDevices: hasOtherDevices,
    shownKey: shownKey,
  );

  test('every part of a status counts', () {
    expect(status(), status());
    expect(status().hashCode, status().hashCode);
    for (final other in [
      status(state: IdentityState.changed),
      status(backup: BackupState.active),
      status(restoredChats: 2),
      status(chatsToRestore: 3),
      status(takesKey: false),
      status(hasSecrets: false),
      status(hasOtherDevices: false),
      status(shownKey: ShownKey.works),
    ]) {
      expect(other, isNot(status()));
    }
  });

  test('confirmed without the secrets is not complete', () {
    expect(status().isComplete, isTrue);
    expect(status(hasSecrets: false).isComplete, isFalse);
    expect(status(state: IdentityState.unconfirmed).isComplete, isFalse);
    expect(const IdentityStatus().isComplete, isFalse);
  });

  test('a copy keeps everything but the progress', () {
    expect(status().copyWith(restoredChats: 1, chatsToRestore: 2), status());
    expect(
      status().copyWith(
        backup: BackupState.active,
        shownKey: ShownKey.worthless,
      ),
      status(
        backup: BackupState.active,
        restoredChats: 0,
        chatsToRestore: 0,
        shownKey: ShownKey.worthless,
      ),
    );
  });

  test('recovery is lacking only where nothing can fetch the secrets', () {
    expect(status(hasSecrets: false, takesKey: false).lacksRecovery, isTrue);
    expect(status(hasSecrets: false).lacksRecovery, isFalse);
    expect(status(takesKey: false).lacksRecovery, isFalse);
    expect(
      status(
        state: IdentityState.unconfirmed,
        hasSecrets: false,
        takesKey: false,
      ).lacksRecovery,
      isFalse,
    );
  });

  test('nothing is said about a person or device that is not known', () {
    const person = PersonIdentity(
      userId: '@bob:example.org',
      key: null,
      isCompared: false,
    );
    const device = OwnDevice(
      id: 'PHONE',
      name: '',
      lastUse: null,
      isThis: false,
      isConfirmed: false,
      canCompare: false,
    );
    expect(person.key, isNull);
    expect(device.lastUse, isNull);
    expect(const ApprovalRequest().page, isNull);
  });
}
