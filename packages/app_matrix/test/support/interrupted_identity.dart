// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:flutter_test/flutter_test.dart';

import 'homeserver.dart';
import 'matchers.dart';
import 'meddler.dart';
import 'storage.dart';
import 'test_accounts.dart';

/// Breaks the line at every step of a set-up, and goes on after a restart.
/// [before] is where it begins: 'the first' with nothing there, 'here' on the
/// device that has the identity to be replaced, or 'elsewhere' on another one.
///
/// The SDK waits a minute for news from a dead line. All steps wait together,
/// and each [before] has a file of its own, because files run side by side.
void testInterrupted(String before, TestAccounts all) {
  final what = before == 'the first' ? 'a set-up' : 'a reset, identity $before';
  test('$what, interrupted at any step, can be continued', () async {
    await Future.wait([
      for (final (what, isAfter, isStep) in _steps)
        _interrupt(all, before, what, isAfter, isStep),
    ]);
  });
}

/// At which step the line breaks, and whether the server still got it.
final _steps = <(String, bool, bool Function(Passing))>[
  for (final (name, path) in [
    ('the description of the key', '/account_data/m.secret_storage.key.'),
    ('the public keys', '/keys/device_signing/upload'),
    ('the choice of the key', '/account_data/m.secret_storage.default_key'),
    ('the master key', '/account_data/m.cross_signing.master'),
    ('the signing key', '/account_data/m.cross_signing.self_signing'),
    ('the signature', '/keys/signatures/upload'),
    ('the backup', '/room_keys/version'),
    ('the secret of the backup', '/account_data/m.megolm_backup.v1'),
  ])
    for (final isAfter in [false, true])
      (name, isAfter, (p) => p.method != 'GET' && p.path.contains(path)),
];

Future<void> _interrupt(
  TestAccounts all,
  String before,
  String what,
  bool isAfter,
  bool Function(Passing) isStep,
) async {
  final where = '$before, ${isAfter ? 'after' : 'before'} $what';
  final isReset = before != 'the first';
  final storage = await all.newStorage();
  final line = Meddler();
  final name = await register('alice');
  String? oldKey;
  if (before == 'elsewhere') {
    oldKey = await (await all.signIn(name)).createIdentity();
  }
  final alice = await all.open(storage, line);
  await alice.signInAs(name);
  if (before == 'here') oldKey = await alice.createIdentity();
  final user = alice.sdkClient!.userID!;
  Future<String?> onServer(MatrixAccount account) async =>
      (await account.sdkClient!.queryKeys({user: []}))
          .masterKeys?[user]
          ?.publicKey;
  await alice.ownIdentity.shows(
    (s) => isReset ? s.takesKey : s.state == IdentityState.missing,
  );
  final oldIdentity = await onServer(alice);
  isAfter ? line.cutsAfter = isStep : line.cutsBefore = isStep;
  IdentitySetup? setup;
  String? key;
  await expectLater(
    () async {
      setup = await alice.ownIdentity.begin(replace: isReset);
      key = setup!.recoveryKey;
      await setup!.finish(key!, approve: byPassword);
    }(),
    throwsA(isA<AccountException>()),
    reason: where,
  );
  expect(line.isCut, isTrue, reason: where);
  if (setup != null) {
    // Nothing that can be tried again, and no word about the key that only
    // the server can say.
    expect(setup!.isOver, isTrue, reason: where);
    expect(
      alice.ownIdentity.status.shownKey,
      isNot(ShownKey.worthless),
      reason: where,
    );
  }
  await alice.close();
  all.accounts.remove(alice);

  final again = await all.open(storage);
  await again.reaches(AccountState.online);
  await again.ownIdentity.refresh();
  final identity = again.ownIdentity;
  final isNew = await onServer(again) != oldIdentity;
  final status = identity.status;
  // Never as if somebody else had done it, also not for the chats.
  expect(status.state, isNot(IdentityState.changed), reason: where);
  expect(
    (again.sdkClient! as MatrixClient).changedIdentityOf(user),
    isNull,
    reason: where,
  );
  expect(
    status.state == IdentityState.missing,
    !isReset && !isNew,
    reason: where,
  );
  if (!isNew) {
    expect(
      status.shownKey,
      key == null ? ShownKey.none : ShownKey.worthless,
      reason: where,
    );
  }
  if (status.shownKey == ShownKey.worthless && status.takesKey) {
    await expectLater(
      identity.confirmWithKey(key!),
      failsWith(AccountFailure.wrongRecoveryKey),
      reason: where,
    );
  }
  var valid = isNew ? key : oldKey;
  switch (status.state) {
    case IdentityState.missing:
      valid = await again.createIdentity();
    case IdentityState.incomplete:
      expect(status.takesKey, isFalse, reason: where);
      expect(status.shownKey, ShownKey.worthless, reason: where);
      await expectLater(
        identity.begin(),
        failsWith(AccountFailure.identityExists),
        reason: where,
      );
      valid = await again.createIdentity(replace: true);
    case IdentityState.unconfirmed:
      // What the user wrote down is worth something already.
      if (isNew) expect(status.shownKey, ShownKey.works, reason: where);
      await identity.confirmWithKey(valid!);
    case IdentityState.confirmed:
      // Only the backup can still need the key.
      final isLocked = status.backup == BackupState.locked;
      if (isNew) {
        expect(
          status.shownKey,
          isLocked ? ShownKey.works : ShownKey.none,
          reason: where,
        );
      }
      if (isLocked) await identity.confirmWithKey(valid!);
    case IdentityState.unknown || IdentityState.changed:
      fail('$where: ${status.state}');
  }
  final now = await identity.shows((s) => s.backup != BackupState.restoring);
  if (now.backup != BackupState.active) {
    // Offered with the same key, and nothing goes round in circles.
    expect(now.backup, isNot(BackupState.locked), reason: where);
    await identity.renewBackup(valid!);
  }
  await identity.shows((s) => s.isComplete && s.backup == BackupState.active);
  await identity.forgetShownKey();
  expect(identity.status.shownKey, ShownKey.none, reason: where);
  await again.close();
  all.accounts.remove(again);
}
