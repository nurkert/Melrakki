// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:matrix/encryption.dart';

import 'approval.dart';
import 'identity_guard.dart';
import 'matrix_client.dart';
import 'quiet.dart';

/// Leads the SDK's [Bootstrap] through each of its questions. Its shortcut
/// `initCryptoIdentity` would answer them all with "wipe it".
final class MatrixIdentitySetup implements IdentitySetup {
  MatrixIdentitySetup._(
    this._client,
    this._permit,
    this._accepts,
    Bootstrap this._bootstrap,
    this._onCreated,
    this._onOver,
  ) : keyId = _bootstrap.newSsssKey!.keyId,
      _recoveryKey = _bootstrap.newSsssKey!.recoveryKey;

  static const _timeout = Duration(seconds: 90);

  final MatrixClient _client;
  final IdentityPermit _permit;
  final bool Function(Uri page) _accepts;
  Bootstrap? _bootstrap;
  String? _recoveryKey;

  /// Names the recovery key without telling it.
  final String keyId;

  /// Told once the identity is complete, the backup may still be missing.
  final Future<void> Function() _onCreated;

  /// Told at the end, whatever came of it.
  final Future<void> Function() _onOver;

  /// Between the first change of the account and the end.
  bool isRunning = false;

  @override
  bool isOver = false;

  @override
  String get recoveryKey =>
      _recoveryKey ?? (throw const AccountException(AccountFailure.wrongState));

  /// Creates the recovery key. Its public description goes to the server, but
  /// nothing refers to it yet.
  static Future<MatrixIdentitySetup> prepare(
    MatrixClient client,
    IdentityPermit permit, {
    required bool Function(Uri page) accepts,
    required Future<void> Function() onCreated,
    required Future<void> Function() onOver,
  }) => permit.run(() async {
    final bootstrap = client.encryption!.bootstrap();
    if (bootstrap.state == BootstrapState.askWipeSsss) bootstrap.wipeSsss(true);
    await bootstrap.newSsss().timeout(_timeout);
    _require(bootstrap, const {
      BootstrapState.askWipeCrossSigning,
      BootstrapState.askSetupCrossSigning,
    });
    return MatrixIdentitySetup._(
      client,
      permit,
      accepts,
      bootstrap,
      onCreated,
      onOver,
    );
  });

  static void _require(Bootstrap bootstrap, Set<BootstrapState> expected) {
    if (expected.contains(bootstrap.state)) return;
    throw bootstrap.errorResult?.error ??
        const AccountException(AccountFailure.unexpected);
  }

  static String _plain(String key) => key.replaceAll(RegExp(r'[\s-]'), '');

  @override
  Future<void> finish(String written, {required Approve approve}) =>
      quietly(() async {
        if (isOver || isRunning) {
          throw const AccountException(AccountFailure.wrongState);
        }
        if (_plain(written) != _plain(recoveryKey)) {
          throw const AccountException(AccountFailure.wrongRecoveryKey);
        }
        isRunning = true;
        final String? current;
        try {
          current = await _client.identityOnServer();
        } catch (_) {
          // Offline. Nothing has happened, and the same key can be tried again.
          isRunning = false;
          rethrow;
        }
        try {
          if (current != _permit.replaces) {
            throw const AccountException(AccountFailure.identityExists);
          }
          _permit.isAgreed = true;
          final bootstrap = _bootstrap!;
          await _permit.run(
            () => withApproval(
              _client,
              approve,
              () => _create(bootstrap),
              accepts: _accepts,
            ),
          );
        } finally {
          _end();
          await _onOver();
        }
      });

  Future<void> _create(Bootstrap bootstrap) async {
    void requireReplacing() {
      if (!_permit.mayReplace) {
        throw const AccountException(AccountFailure.identityExists);
      }
    }

    if (bootstrap.state == BootstrapState.askWipeCrossSigning) {
      requireReplacing();
      await bootstrap.wipeCrossSigning(true);
    }
    await bootstrap.askSetupCrossSigning(
      setupMasterKey: true,
      setupSelfSigningKey: true,
      setupUserSigningKey: true,
    );
    _require(bootstrap, const {
      BootstrapState.askWipeOnlineKeyBackup,
      BootstrapState.askSetupOnlineKeyBackup,
    });
    await _onCreated();
    if (bootstrap.state == BootstrapState.askWipeOnlineKeyBackup) {
      requireReplacing();
      bootstrap.wipeOnlineKeyBackup(true);
    }
    await createBackup(bootstrap);
  }

  static Future<void> createBackup(Bootstrap bootstrap) async {
    await bootstrap.askSetupOnlineKeyBackup(true);
    _require(bootstrap, const {BootstrapState.done});
  }

  /// Nothing here holds the recovery key from now on. Dart does not say when
  /// its memory is used again.
  void _end() {
    isOver = true;
    isRunning = false;
    _permit.end();
    _bootstrap?.newSsssKey?.privateKey = null;
    _bootstrap = null;
    _recoveryKey = null;
  }

  @override
  void cancel() {
    // What is running cannot be taken back.
    if (isOver || isRunning) return;
    _end();
    unawaited(_onOver());
  }
}
