// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';
import 'package:vodozemac/vodozemac.dart' as vod;

import 'approval.dart';
import 'comparison.dart';
import 'identity_guard.dart';
import 'identity_setup.dart';
import 'matrix_client.dart';
import 'quiet.dart';
import 'trust_store.dart';

const _master = EventTypes.CrossSigningMasterKey;
const _secrets = {
  _master,
  EventTypes.CrossSigningSelfSigning,
  EventTypes.CrossSigningUserSigning,
  EventTypes.MegolmBackup,
};

/// The identity of the signed-in account. It says "missing" only when nothing
/// at all speaks for one, and it believes an identity only once it is proven.
///
/// On a workplace device it does one thing: it has this device confirmed by
/// comparing it. The secrets of the identity never come here, so there is no
/// recovery key, no backup and nobody to confirm.
final class MatrixIdentity implements OwnIdentity {
  MatrixIdentity(this._trust, {required this._accepts});

  /// A passphrase takes this many rounds at most, as many times what apps use.
  /// The server names the number, and could keep this device busy for ever.
  static const _maxRounds = 2000000;

  /// As long as the SDK on the other side takes an answer to its question.
  static const _patience = Duration(minutes: 15);

  final TrustStore _trust;
  final bool Function(Uri page) _accepts;

  MatrixClient? _client;
  final _subscriptions = <StreamSubscription<void>>[];
  final _comparisons = <MatrixComparison>{};
  final _statuses = StreamController<IdentityStatus>.broadcast();
  final _requests = StreamController<IdentityComparison>.broadcast();
  MatrixIdentitySetup? _setup;
  Timer? _pause;
  Future<void> _turn = Future.value();

  /// Whether the server has answered since this session began or something
  /// changed.
  var _isAsked = false;

  /// Once in a session, or a server that drops signatures would get them again
  /// and again.
  var _hasSignedItself = false;
  Future<void>? _restoring;

  /// What devices asked for that are not known to be the user's: by device and
  /// secret, with the time. If the user says that one is theirs, it is answered.
  final _unanswered = <(String, String), (ToDeviceEvent, DateTime)>{};

  /// Devices that sent a secret which fits the identity, while this one had
  /// none.
  final _givers = <(String, String)>{};

  /// What is stored of the backup's key although the right recovery key did
  /// not open it.
  Object? _brokenBackup;

  @override
  IdentityStatus status = const IdentityStatus();

  @override
  Stream<IdentityStatus> get statuses => _statuses.stream;

  @override
  Stream<IdentityComparison> get requests => _requests.stream;

  /// Follows [client] until [detach].
  void attach(MatrixClient client) {
    _client = client;
    _isAsked = false;
    _hasSignedItself = false;
    client.verificationMethods = {
      KeyVerificationMethod.emoji,
      KeyVerificationMethod.numbers,
    };
    _subscriptions
      ..add(
        client.onSyncStatus.stream
            .where((s) => s.status == SyncStatus.finished && !_isAsked)
            .listen((_) => _lookSoon()),
      )
      ..add(
        client.onSync.stream
            .where(
              (s) => s.deviceLists?.changed?.contains(client.userID) ?? false,
            )
            .listen((_) => _lookAgain()),
      )
      ..add(
        client.onSync.stream
            .where((s) => s.accountData?.any(_isAboutIdentity) ?? false)
            .listen((_) => _lookAgain()),
      )
      ..add(
        client.encryption!.ssss.onSecretStored.stream.listen(
          (_) => _lookAgain(),
        ),
      )
      ..add(client.onKeyVerificationRequest.stream.listen(_onRequest))
      ..add(
        client.onToDeviceEvent.stream
            .where((event) => event.type == EventTypes.RoomKey)
            .listen(
              (event) =>
                  unawaited(_onMessageKey(client, event).onError((_, _) {})),
            ),
      );
    if (!_hasLimits(client)) {
      _subscriptions.add(
        client.onToDeviceEvent.stream
            .where((event) => event.sender == client.userID)
            .listen((event) => _onSecret(client, event)),
      );
    }
    unawaited(_inTurn(() => _look(client)).onError((_, _) {}));
  }

  static bool _hasLimits(MatrixClient client) => client.limits != null;

  /// For what needs the secrets of the identity.
  static void _requireFree(MatrixClient client) {
    if (_hasLimits(client)) {
      throw const AccountException(AccountFailure.wrongState);
    }
  }

  static bool _isAboutIdentity(BasicEvent data) =>
      _secrets.contains(data.type) ||
      data.type == EventTypes.SecretStorageDefaultKey;

  Future<void> detach() async {
    _client = null;
    _pause?.cancel();
    _setup?.cancel();
    _setup = null;
    _unanswered.clear();
    _givers.clear();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    for (final comparison in _comparisons.toList()) {
      unawaited(comparison.cancel());
    }
    _publish(const IdentityStatus());
  }

  Future<void> close() async {
    unawaited(_statuses.close());
    unawaited(_requests.close());
  }

  void _publish(IdentityStatus value) {
    if (status == value || _statuses.isClosed) return;
    status = value;
    _statuses.add(value);
  }

  MatrixClient get _signedIn =>
      _client ?? (throw const AccountException(AccountFailure.wrongState));

  /// One after the other: two looks at once could contradict each other.
  Future<T> _inTurn<T>(Future<T> Function() step) {
    final done = _turn.then((_) => step());
    _turn = done.then<void>((_) {}, onError: (_) {});
    return done;
  }

  /// This device was given to the server anew, without its signature.
  Future<void> signThisAgain() async {
    _hasSignedItself = false;
    _lookAgain();
  }

  void _lookAgain() {
    _isAsked = false;
    _lookSoon();
  }

  /// A moment later, because such news come in groups.
  void _lookSoon() {
    if (_pause?.isActive ?? false) return;
    _pause = Timer(const Duration(milliseconds: 200), () {
      final client = _client;
      if (client == null) return;
      unawaited(_inTurn(() => _look(client)).onError((_, _) {}));
    });
  }

  String? _currentOf(MatrixClient client) =>
      client.userDeviceKeys[client.userID]?.masterKey?.publicKey;

  /// Whether the user's proven identity has signed this device.
  bool _isConfirmed(MatrixClient client) {
    final device =
        client.userDeviceKeys[client.userID]?.deviceKeys[client.deviceID];
    return device != null &&
        device.ed25519Key == client.fingerprintKey &&
        client.isConfirmed(device);
  }

  /// Finds out how things are, first from what is stored here.
  Future<void> _look(MatrixClient client) async {
    // In between nothing fits together. It looks again at the end.
    if (_client != client || (_setup?.isRunning ?? false)) return;
    await client.accountDataLoading;
    await client.userDeviceKeysLoading;
    if (!_isAsked) {
      _publish(await _statusOf(client, null));
      // Before it asks: what changes meanwhile may be missing in the answer,
      // so that it has to look again.
      _isAsked = true;
      final _Answer answer;
      try {
        answer = await _ask(client);
      } catch (_) {
        _isAsked = false;
        rethrow;
      }
      if (_client != client) return;
      await _settle(client, answer);
      if (_hasLimits(client)) {
        _publish(await _statusOf(client, answer));
        return;
      }
      if (client.isOwnProven &&
          !_isConfirmed(client) &&
          !_hasSignedItself &&
          await client.encryption!.crossSigning.isCached()) {
        // The other device sent its secrets, but did not sign this one.
        _hasSignedItself = true;
        await client.encryption!.crossSigning.sign([
          client.userDeviceKeys[client.userID]!.deviceKeys[client.deviceID]!,
        ]);
        await client.updateUserDeviceKeys(additionalUsers: {client.userID!});
      }
      await _listGivers(client);
      _publish(await _statusOf(client, answer));
      if (status.state == IdentityState.confirmed && !status.hasSecrets) {
        // At most every 15 minutes, as the SDK does it after some messages. The
        // user can say on the other device at any time that this one is theirs.
        unawaited(
          client.encryption!.ssss.periodicallyRequestMissingCache().onError(
            (_, _) {},
          ),
        );
      }
      if (_setup == null && status.shownKey == ShownKey.none) {
        // It counts, and nothing is left to say about it.
        await _trust.noteOwn(OwnNote.shown, null);
      }
      if (status.backup == BackupState.restoring) {
        _restoring ??= _restore(
          client,
          answer.backup!.version,
        ).onError((_, _) {}).whenComplete(() => _restoring = null);
      }
    }
  }

  /// What became of an identity that was created here but not completed.
  Future<void> _settle(MatrixClient client, _Answer answer) async {
    final pending = _trust.own(OwnNote.pending);
    if (pending == null) return;
    if (answer.master == pending) {
      // Not "changed": it came from here, even if the answer got lost.
      await _trust.confirm(client.userID!, pending);
    } else if (answer.master != null || answer.isNothing) {
      // It never got there.
      await _trust.noteOwn(OwnNote.pending, null);
    }
  }

  /// What the server says: about the identity, the secrets and the backup. A
  /// single answer that fails makes all of them worthless.
  Future<_Answer> _ask(MatrixClient client) async {
    final user = client.userID!;
    final master = await client.identityOnServer();
    await client.updateUserDeviceKeys(additionalUsers: {user});
    if (_hasLimits(client)) {
      // What else there is belongs to the secrets. It is not even fetched.
      return _Answer(
        master: master,
        backup: null,
        isNothing: master == null && _trust.identityOf(user) == null,
      );
    }
    // Some servers leave account data out of the sync.
    final keyIds = <String>{};
    var hasTraces = false;
    for (final type in [..._secrets, EventTypes.SecretStorageDefaultKey]) {
      final content = await _load(client, type);
      final encrypted = content?['encrypted'];
      if (encrypted is Map<String, Object?>) keyIds.addAll(encrypted.keys);
      if (encrypted is Map && encrypted.isNotEmpty ||
          content?['key'] is String) {
        hasTraces = true;
      }
    }
    for (final id in keyIds) {
      await _load(client, EventTypes.secretStorageKey(id));
    }
    GetRoomKeysVersionCurrentResponse? backup;
    if (await client.backupOnServer() != null) {
      // Again, so that the SDK does not work with an older version it knows.
      backup = await client.encryption!.keyManager.getRoomKeysBackupInfo(false);
    }
    return _Answer(
      master: master,
      backup: backup,
      isNothing:
          master == null &&
          !hasTraces &&
          backup == null &&
          _trust.identityOf(user) == null,
    );
  }

  Future<Map<String, Object?>?> _load(MatrixClient client, String type) async {
    final known = client.accountData[type]?.content;
    final isKnown = known != null && known.isNotEmpty;
    // After an interruption the server can be ahead of the last sync.
    final isOpen =
        _trust.own(OwnNote.pending) != null ||
        _trust.own(OwnNote.shown) != null;
    if (isKnown && !isOpen) return known;
    try {
      final content = await client.getAccountData(client.userID!, type);
      // As the SDK does it for the same reason.
      client.accountData[type] = BasicEvent(type: type, content: content);
      return content;
    } on MatrixException catch (e) {
      if (e.error == MatrixError.M_NOT_FOUND) return isKnown ? known : null;
      rethrow;
    }
  }

  /// [answer] is null as long as the server was not asked.
  Future<IdentityStatus> _statusOf(MatrixClient client, _Answer? answer) async {
    final current = _currentOf(client);
    final takesKey = current != null && client.recoveryKeyIds.isNotEmpty;
    final pending = _trust.own(OwnNote.pending);
    final state = pending != null && answer == null
        ? IdentityState.unknown
        : pending != null && pending == current && !takesKey
        ? IdentityState.incomplete
        : client.changedIdentityOf(client.userID!) != null
        ? IdentityState.changed
        : _isConfirmed(client)
        ? IdentityState.confirmed
        : current == null
        ? switch (answer) {
            // Asking again changes nothing until the answer is there.
            null => switch (status.state) {
              IdentityState.missing || IdentityState.incomplete => status.state,
              _ => IdentityState.unknown,
            },
            _Answer(isNothing: true) => IdentityState.missing,
            _ => IdentityState.incomplete,
          }
        : IdentityState.unconfirmed;
    final hasLimits = _hasLimits(client);
    final backup = hasLimits
        ? BackupState.unknown
        : await _backupOf(client, answer);
    final isRestoring = backup == BackupState.restoring;
    return IdentityStatus(
      state: state,
      backup: backup,
      restoredChats: isRestoring ? status.restoredChats : 0,
      chatsToRestore: isRestoring ? status.chatsToRestore : 0,
      takesKey: takesKey,
      keepsSecrets: !hasLimits,
      hasSecrets: await client.encryption!.crossSigning.isCached(),
      hasOtherDevices:
          client.userDeviceKeys[client.userID]?.deviceKeys.values.any(
            (d) => d.deviceId != client.deviceID && client.isSigned(d),
          ) ??
          false,
      shownKey: _shownKey(
        client,
        answer,
        isNeeded:
            state != IdentityState.confirmed || backup == BackupState.locked,
      ),
    );
  }

  ShownKey _shownKey(
    MatrixClient client,
    _Answer? answer, {
    required bool isNeeded,
  }) {
    final id = _trust.own(OwnNote.shown);
    // The user is still busy with it.
    if (id == null || _setup != null) return ShownKey.none;
    if (client.recoveryKeyIds.contains(id)) {
      return isNeeded ? ShownKey.works : ShownKey.none;
    }
    return answer == null && _trust.own(OwnNote.pending) != null
        ? ShownKey.undecided
        : ShownKey.worthless;
  }

  @override
  Future<void> forgetShownKey() => quietly(() async {
    if (status.shownKey != ShownKey.worthless) return;
    await _trust.noteOwn(OwnNote.shown, null);
    _publish(status.copyWith(shownKey: ShownKey.none));
  });

  Future<BackupState> _backupOf(MatrixClient client, _Answer? answer) async {
    if (answer == null) return status.backup;
    final info = answer.backup;
    if (info == null) {
      return client.hasBackupSecret
          ? BackupState.withheld
          : BackupState.missing;
    }
    if (!client.opensBackup) {
      return client.hasRecovery ? BackupState.foreign : BackupState.locked;
    }
    final secret = await client.encryption!.ssss.getCached(
      EventTypes.MegolmBackup,
    );
    if (secret == null) {
      return _brokenBackup != null && _brokenBackup == _storedBackupKey(client)
          ? BackupState.foreign
          : BackupState.locked;
    }
    if (info.algorithm != BackupAlgorithm.mMegolmBackupV1Curve25519AesSha2 ||
        info.authData['public_key'] != _publicBackupKey(secret)) {
      return BackupState.foreign;
    }
    if (!client.isOwnProven) return BackupState.locked;
    return _trust.own(OwnNote.restored) == info.version
        ? BackupState.active
        : BackupState.restoring;
  }

  static Object? _storedBackupKey(MatrixClient client) =>
      jsonEncode(client.accountData[EventTypes.MegolmBackup]?.content);

  static String? _publicBackupKey(String secret) {
    try {
      return vod.PkDecryption.fromSecretKey(
        vod.Curve25519PublicKey.fromBase64(secret),
      ).publicKey;
    } catch (_) {
      return null;
    }
  }

  /// Fetches the keys of all chats. If it is interrupted, it starts again with
  /// the next connection; keys that are here already do no harm.
  Future<void> _restore(MatrixClient client, String version) async {
    final rooms = [
      for (final room in client.rooms)
        if (client.isEncrypted(room)) room.id,
    ];
    void show(int done, BackupState state) {
      if (_client != client) return;
      _publish(
        status.copyWith(
          backup: state,
          restoredChats: done,
          chatsToRestore: state == BackupState.restoring ? rooms.length : 0,
        ),
      );
    }

    try {
      for (final (i, room) in rooms.indexed) {
        if (_client != client) return;
        show(i, BackupState.restoring);
        try {
          await client.encryption!.keyManager.loadAllKeysFromRoom(room);
        } on MatrixException catch (e) {
          if (e.error != MatrixError.M_NOT_FOUND) rethrow;
        }
      }
      if (_client != client) return;
      await _trust.noteOwn(OwnNote.restored, version);
      show(0, BackupState.active);
    } catch (_) {
      _isAsked = false; // the next sync tries again
      rethrow;
    }
  }

  @override
  Future<void> refresh() => quietly(() => _refresh(_signedIn));

  Future<void> _refresh(MatrixClient client) => _inTurn(() async {
    _isAsked = false;
    await _look(client);
  });

  @override
  Future<IdentitySetup> begin({bool replace = false}) => quietly(() async {
    final client = _signedIn;
    _requireFree(client);
    if (_setup?.isRunning ?? false) {
      throw const AccountException(AccountFailure.wrongState);
    }
    await _refresh(client);
    if (!replace && status.state != IdentityState.missing) {
      throw const AccountException(AccountFailure.identityExists);
    }
    _setup?.cancel();
    final setup = await MatrixIdentitySetup.prepare(
      client,
      IdentityPermit.identity(
        replaces: await client.identityOnServer(),
        mayReplace: replace,
      ),
      accepts: _accepts,
      onCreated: () async {
        // Nothing can be in a backup that does not exist yet.
        await _prove(client, _trust.own(OwnNote.pending)!);
      },
      onOver: () async {
        _setup = null;
        if (_client == client) await _refresh(client).onError((_, _) {});
      },
    );
    // Before anybody sees it: the app can end while it is on the screen.
    await _trust.noteOwn(OwnNote.shown, setup.keyId);
    return _setup = setup;
  });

  /// From now on [key] counts as the user's. If it is a new one, everything
  /// that was compared before has to be compared again, but for [compared]: a
  /// device can be the reason for the new identity.
  Future<void> _prove(
    MatrixClient client,
    String key, {
    DeviceKeys? compared,
  }) async {
    final user = client.userID!;
    if (_trust.own(OwnNote.proven) != key) {
      await _trust.clearFullDevices();
      for (final device in client.userDeviceKeys[user]!.deviceKeys.values) {
        if (device.directVerified &&
            device.deviceId != client.deviceID &&
            device.deviceId != compared?.deviceId) {
          await device.setVerified(false, false);
        }
      }
    }
    // The keys used so far went out without the devices it has signed.
    await client.renewKeysWith(user);
    await _trust.confirm(user, key);
    await _trust.noteOwn(OwnNote.proven, key);
    await _trust.noteOwn(OwnNote.pending, null);
    await _trust.noteOwn(OwnNote.former, null);
  }

  static Future<OpenSSSS> _unlock(MatrixClient client, String given) async {
    final key = given.replaceAll(RegExp(r'[\s-]'), '');
    for (final id in client.recoveryKeyIds) {
      final handle = client.encryption!.ssss.open(id);
      final rounds = handle.keyData.passphrase?.iterations ?? 0;
      for (final open in [
        if (SSSS.looksLikeRecoveryKey(key))
          () => handle.unlock(recoveryKey: key, postUnlock: false),
        if (rounds > 0 && rounds <= _maxRounds)
          () => handle.unlock(passphrase: given, postUnlock: false),
      ]) {
        try {
          await open();
          return handle;
        } catch (_) {} // the next one may fit
      }
    }
    throw const AccountException(AccountFailure.wrongRecoveryKey);
  }

  @override
  Future<void> confirmWithKey(String keyOrPassphrase) => quietly(() async {
    final client = _signedIn;
    _requireFree(client);
    await _refresh(client);
    if (!status.takesKey) {
      throw const AccountException(AccountFailure.wrongState);
    }
    final handle = await _unlock(client, keyOrPassphrase);
    try {
      await _requireSameIdentity(client, handle);
      await handle.maybeCacheAll();
      final crossSigning = client.encryption!.crossSigning;
      await crossSigning.selfSign(openSsss: handle);
      await _prove(client, _currentOf(client)!);
      if (client.opensBackup &&
          !await client.encryption!.keyManager.isCached()) {
        _brokenBackup = _storedBackupKey(client);
      }
      if (status.backup == BackupState.missing) {
        await _createBackup(client, handle, mayReplace: false);
      }
    } finally {
      handle.privateKey = null;
      await _refresh(client).onError((_, _) {});
    }
    // The server left out the signature, or stored other signing keys.
    if (status.state != IdentityState.confirmed) {
      throw const AccountException(AccountFailure.identityMismatch);
    }
  });

  /// The key opens a secret. Only its public half tells whose identity it is.
  Future<void> _requireSameIdentity(
    MatrixClient client,
    OpenSSSS handle,
  ) async {
    String? key;
    try {
      final secret = base64.normalize(await handle.getStored(_master));
      key = vod.PkSigning.fromSecretKey(secret).publicKey.toBase64();
    } catch (_) {} // the server exchanged it
    if (key == null || key != _currentOf(client)) {
      throw const AccountException(AccountFailure.identityMismatch);
    }
  }

  @override
  Future<void> renewBackup(String keyOrPassphrase) => quietly(() async {
    final client = _signedIn;
    _requireFree(client);
    await _refresh(client);
    if (status.state != IdentityState.confirmed ||
        !const {
          BackupState.missing,
          BackupState.withheld,
          BackupState.foreign,
        }.contains(status.backup)) {
      throw const AccountException(AccountFailure.wrongState);
    }
    final handle = await _unlock(client, keyOrPassphrase);
    try {
      await _requireSameIdentity(client, handle);
      await _createBackup(client, handle, mayReplace: true);
    } finally {
      handle.privateKey = null;
      await _refresh(client).onError((_, _) {});
    }
  });

  static Future<void> _createBackup(
    MatrixClient client,
    OpenSSSS handle, {
    required bool mayReplace,
  }) async {
    final permit = IdentityPermit.backup(mayReplace: mayReplace)
      ..isAgreed = true;
    final bootstrap = client.encryption!.bootstrap();
    try {
      await permit
          .run(() async {
            bootstrap
              ..wipeSsss(false)
              ..useExistingSsss(true, keyIdentifier: handle.keyId);
            await bootstrap.newSsssKey!.setPrivateKey(handle.privateKey!);
            await bootstrap.openExistingSsss();
            await bootstrap.wipeCrossSigning(false);
            if (bootstrap.state == BootstrapState.askWipeOnlineKeyBackup) {
              bootstrap.wipeOnlineKeyBackup(true);
            }
            await MatrixIdentitySetup.createBackup(bootstrap);
          })
          .timeout(const Duration(minutes: 2));
    } finally {
      permit.end();
      bootstrap.newSsssKey?.privateKey = null;
    }
  }

  /// The SDK drops a key it has from the backup already. That the sender's own
  /// device gave it as well is what shows whose it is.
  Future<void> _onMessageKey(MatrixClient client, ToDeviceEvent event) async {
    if (!(client.limits?.takes(event) ?? true)) return;
    final senderKey = event.encryptedContent?['sender_key'];
    final device = client.userDeviceKeys[event.sender]?.deviceKeys.values
        .where((device) => device.curve25519Key == senderKey)
        .firstOrNull;
    if (device == null || !client.isConfirmed(device)) return;
    if (event.content
        case {
          'room_id': final String room,
          'session_id': final String id,
          'session_key': final String key,
        }
        when vod.InboundGroupSession(key).sessionId == id) {
      // Whoever was given a key can pass it on as their own.
      final known = await client.encryption!.keyManager.loadInboundGroupSession(
        RoomId(room),
        id,
      );
      if (known?.senderKey != senderKey) return;
      await _trust.confirmSender(room, id, event.sender);
    }
  }

  /// The SDK has handled it already, and [MatrixClient] let no secret out to a
  /// device that is not listed.
  void _onSecret(MatrixClient client, ToDeviceEvent event) {
    final keys = client.userDeviceKeys[client.userID];
    if (_client != client || keys == null) return;
    switch ((event.type, event.content)) {
      case (
            EventTypes.SecretRequest,
            {
              'action': 'request',
              'requesting_device_id': final String id,
              'name': final String name,
            },
          )
          when _secrets.contains(name) &&
              id != client.deviceID &&
              !_trust.isFullDevice(id, keys.deviceKeys[id]?.ed25519Key):
        // Only of devices that exist, and one of each kind.
        if (keys.deviceKeys.containsKey(id)) {
          _unanswered[(id, name)] = (event, DateTime.now());
        }
      case (
        EventTypes.SecretRequest,
        {
          'action': 'request_cancellation',
          'requesting_device_id': final String id,
          'request_id': final String request,
        },
      ):
        _unanswered.removeWhere(
          (key, asked) =>
              key.$1 == id && asked.$1.content['request_id'] == request,
        );
      case (EventTypes.SecretSend, {'secret': final String secret})
          when !status.hasSecrets:
        final senderKey = event.encryptedContent?['sender_key'];
        final device = keys.deviceKeys.values
            .where((device) => device.curve25519Key == senderKey)
            .firstOrNull;
        final signer = keys.selfSigningKey?.publicKey;
        if (device != null &&
            signer != null &&
            _publicSigningKey(secret) == signer) {
          _givers.add((device.deviceId!, device.ed25519Key!));
        }
    }
  }

  static String? _publicSigningKey(String secret) {
    try {
      return vod.PkSigning.fromSecretKey(base64.normalize(secret)).publicKey
          .toBase64();
    } catch (_) {
      return null; // a secret of another kind
    }
  }

  /// Whoever gave this device the secrets of the identity has them, so nobody
  /// is asked whose it is. The key of the backup alone would not show that.
  Future<void> _listGivers(MatrixClient client) async {
    if (_givers.isEmpty ||
        !client.isOwnProven ||
        !await client.encryption!.crossSigning.isCached()) {
      return;
    }
    for (final (id, key) in _givers.toList()) {
      final device = client.userDeviceKeys[client.userID]?.deviceKeys[id];
      if (device != null &&
          device.ed25519Key == key &&
          client.isConfirmed(device) &&
          !_trust.isRefusedDevice(id, key)) {
        await _trust.addFullDevice(id, key);
      }
    }
    _givers.clear();
  }

  @override
  Future<void> setOwner(String id, {required bool isMine}) => quietly(() {
    final client = _signedIn;
    _requireFree(client);
    final device = client.userDeviceKeys[client.userID]?.deviceKeys[id];
    if (device == null || id == client.deviceID) {
      throw const AccountException(AccountFailure.wrongState);
    }
    return _setOwner(client, device, isMine: isMine);
  });

  Future<void> _setOwner(
    MatrixClient client,
    DeviceKeys compared, {
    required bool isMine,
  }) async {
    final id = compared.deviceId!;
    final key = compared.ed25519Key!;
    final device = client.userDeviceKeys[client.userID]?.deviceKeys[id];
    if (_client != client || device?.ed25519Key != key) {
      throw const AccountException(AccountFailure.wrongState);
    }
    if (!isMine) {
      _unanswered.removeWhere((asked, _) => asked.$1 == id);
      return _trust.refuseDevice(id, key);
    }
    // A new identity ends what was compared before.
    if (!_trust.isComparedDevice(id, key) ||
        device!.blocked ||
        !_isConfirmed(client) ||
        !status.hasSecrets) {
      throw const AccountException(AccountFailure.wrongState);
    }
    await _trust.addFullDevice(id, key);
    // It counts from now on. If this fails, the device asks again.
    unawaited(_answer(client, id).onError((_, _) {}));
  }

  /// Hands what [id] has asked for to the SDK once more, which checks it again.
  Future<void> _answer(MatrixClient client, String id) async {
    final now = DateTime.now();
    final requests = [
      for (final MapEntry(:key, value: (event, time)) in _unanswered.entries)
        if (key.$1 == id && now.difference(time) < _patience) event,
    ];
    _unanswered.removeWhere((asked, _) => asked.$1 == id);
    final device = client.userDeviceKeys[client.userID]!.deviceKeys[id]!;
    if (!client.isConfirmed(device)) {
      // Its new signature has not come back yet.
      await client.updateUserDeviceKeys(additionalUsers: {client.userID!});
    }
    for (final request in requests) {
      if (_client != client) return;
      await client.encryption!.ssss.handleToDeviceEvent(request);
    }
  }

  void _onRequest(KeyVerification request) {
    final client = _client;
    final isOwn = request.userId == client?.userID;
    // Strangers could ask for one all day. In a chat with more people it could
    // be meant for somebody else.
    if (client == null ||
        !(isOwn
            ? request.room == null &&
                  (status.isComplete || status.state != IdentityState.confirmed)
            : status.isComplete && _isAlone(client, request))) {
      request.dispose();
      return;
    }
    _requests.add(_follow(client, request));
  }

  static bool _isAlone(MatrixClient client, KeyVerification request) {
    final room = request.room;
    return room != null &&
        room.membership == Membership.join &&
        client.isEncrypted(room) &&
        client.changedIdentityOf(request.userId) == null &&
        _others(client, room).singleOrNull == request.userId;
  }

  static Set<String> _others(MatrixClient client, Room room) => {
    for (final user in room.getParticipants([
      Membership.join,
      Membership.invite,
    ]))
      if (user.id != client.userID) user.id,
  };

  MatrixComparison _follow(MatrixClient client, KeyVerification request) {
    // At the beginning: what comes in later came from the other side.
    final hasSecrets = status.isComplete;
    final comparison = MatrixComparison(
      request,
      isOwnDevice: request.userId == client.userID,
      check: (request) async {
        final isProven = await _isCompared(client, request);
        final device =
            client.userDeviceKeys[client.userID]?.deviceKeys[request.deviceId];
        final asks =
            isProven &&
            request.userId == client.userID &&
            hasSecrets &&
            status.isComplete &&
            !_trust.isFullDevice(device?.deviceId, device?.ed25519Key);
        return (isProven: isProven, asksAbout: asks ? device : null);
      },
      setOwner: (device, {required isMine}) =>
          _setOwner(client, device, isMine: isMine),
      onEnded: _comparisons.remove,
    );
    _comparisons.add(comparison);
    return comparison;
  }

  /// Whether the comparison has proven what it was for. It shows that nobody is
  /// between the two devices, not whose the other one is.
  Future<bool> _isCompared(MatrixClient client, KeyVerification request) async {
    final keys = client.userDeviceKeys[request.userId];
    if (_client != client || keys == null) return false;
    final master = keys.masterKey;
    if (request.userId != client.userID) {
      return master != null &&
          master.directVerified &&
          client.changedIdentityOf(request.userId) == null;
    }
    final device = keys.deviceKeys[request.deviceId];
    if (device == null || !device.directVerified) return false;
    if (!_isConfirmed(client)) {
      // A device that is not confirmed itself cannot prove the identity.
      if (master == null || !master.directVerified) return false;
      await _prove(client, master.publicKey!, compared: device);
    }
    await _trust.noteCompared(device.deviceId!, device.ed25519Key!);
    _lookAgain();
    if (_hasLimits(client)) return true;
    unawaited(_askForSecrets(client, device).onError((_, _) {}));
    return true;
  }

  /// The SDK asks at once, when the other device is not ready to answer, and
  /// then only after ten seconds. It answers once it has this one's signature.
  Future<void> _askForSecrets(MatrixClient client, DeviceKeys device) async {
    for (final seconds in const [1, 2, 4, 8]) {
      await Future<void>.delayed(Duration(seconds: seconds));
      if (_client != client) return;
      final Encryption(:crossSigning, :keyManager, :ssss) = client.encryption!;
      if (await crossSigning.isCached() && await keyManager.isCached()) return;
      await ssss.maybeRequestAll([device]);
    }
  }

  Future<MatrixComparison> _start(
    MatrixClient client,
    KeyVerification request,
  ) async {
    final comparison = _follow(client, request);
    try {
      await request.start().timeout(const Duration(seconds: 30));
      if (request.transactionId == null) {
        throw const AccountException(AccountFailure.unreachable);
      }
    } catch (_) {
      await comparison.cancel();
      rethrow;
    }
    client.encryption!.keyVerificationManager.addRequest(request);
    return comparison;
  }

  @override
  Future<IdentityComparison> compareDevice([String? deviceId]) => quietly(
    () async {
      final client = _signedIn;
      await _refresh(client);
      final device = client.userDeviceKeys[client.userID]?.deviceKeys[deviceId];
      if (status.lacksRecovery ||
          _hasLimits(client) && status.state == IdentityState.confirmed ||
          (deviceId == null
              ? !status.hasOtherDevices
              : device == null || deviceId == client.deviceID)) {
        throw const AccountException(AccountFailure.wrongState);
      }
      return _start(
        client,
        KeyVerification(
          encryption: client.encryption!,
          userId: client.userID!,
          deviceId: device?.deviceId ?? const DeviceId('*'),
        ),
      );
    },
  );

  @override
  PersonIdentity? personIn(String chatId) {
    final client = _client;
    final room = client?.getRoomById(RoomId(chatId));
    if (client == null || room == null || !client.isEncrypted(room)) {
      return null;
    }
    final user = _others(client, room).singleOrNull;
    if (user == null) return null;
    final master = client.changedIdentityOf(user) == null
        ? client.userDeviceKeys[user]?.masterKey
        : null;
    return PersonIdentity(
      userId: user,
      key: master?.publicKey,
      isCompared: client.isOwnProven && (master?.verified ?? false),
    );
  }

  @override
  Future<IdentityComparison> comparePerson(String chatId) => quietly(() async {
    final client = _signedIn;
    _requireFree(client);
    final user = personIn(chatId)?.userId;
    if (user == null || !status.isComplete) {
      throw const AccountException(AccountFailure.wrongState);
    }
    await client.updateUserDeviceKeys(additionalUsers: {user});
    if (client.changedIdentityOf(user) != null) {
      throw const AccountException(AccountFailure.identityChanged);
    }
    if (personIn(chatId)?.key == null) {
      throw const AccountException(AccountFailure.wrongState);
    }
    return _start(
      client,
      KeyVerification(
        encryption: client.encryption!,
        userId: UserId(user),
        room: client.getRoomById(RoomId(chatId)),
      ),
    );
  });

  static bool _isConfirmedOther(MatrixClient client, DeviceKeys? device) =>
      device != null &&
      device.deviceId != client.deviceID &&
      client.isConfirmed(device);

  @override
  Future<List<OwnDevice>> devices() => quietly(() async {
    final client = _signedIn;
    await client.updateUserDeviceKeys(additionalUsers: {client.userID!});
    final keys = client.userDeviceKeys[client.userID]?.deviceKeys ?? const {};
    final listed = {
      for (final device in await client.getDevices() ?? const <Device>[])
        device.deviceId: device,
    };
    // Also those that only one of the two lists names.
    final devices = [
      for (final id in {...listed.keys, ...keys.keys})
        OwnDevice(
          id: id,
          name: cleanName(
            listed[id]?.displayName ?? keys[id]?.deviceDisplayName ?? '',
          ),
          lastUse: switch (listed[id]?.lastSeenTs) {
            final int time => DateTime.fromMillisecondsSinceEpoch(time),
            null => null,
          },
          isThis: id == client.deviceID,
          isConfirmed: id == client.deviceID
              ? _isConfirmed(client)
              : keys[id] != null && client.isConfirmed(keys[id]!),
          canCompare: id != client.deviceID && keys[id] != null,
          isFull:
              _isConfirmedOther(client, keys[id]) &&
              _trust.isFullDevice(id, keys[id]!.ed25519Key),
          asksOwner:
              _isConfirmedOther(client, keys[id]) &&
              _trust.isComparedDevice(id, keys[id]!.ed25519Key) &&
              !_trust.isFullDevice(id, keys[id]!.ed25519Key),
        ),
    ];
    final never = DateTime.fromMillisecondsSinceEpoch(0);
    return devices..sort(
      (a, b) => a.isThis != b.isThis
          ? (a.isThis ? -1 : 1)
          : (b.lastUse ?? never).compareTo(a.lastUse ?? never),
    );
  });

  @override
  Future<void> signOutDevice(String id, {required Approve approve}) => quietly(
    () async {
      final client = _signedIn;
      if (id == client.deviceID) {
        throw const AccountException(AccountFailure.wrongState);
      }
      final key =
          client.userDeviceKeys[client.userID]?.deviceKeys[id]?.ed25519Key;
      final wasFull = _trust.isFullDevice(id, key);
      final identity = _trust.own(OwnNote.proven);
      // At once: the user may have lost it.
      await _trust.removeFullDevice(id);
      _unanswered.removeWhere((asked, _) => asked.$1 == id);
      final page = await client.findAccountPage('org.matrix.device_delete', id);
      if (page != null) {
        // The server takes it from nowhere else, whichever way this session
        // was begun.
        await onAccountPage(page, approve, () async {
          // The page tells the server a moment after the person.
          for (var tries = 0; tries < 4; tries++) {
            if (tries > 0) {
              await Future<void>.delayed(const Duration(seconds: 1));
            }
            final devices = await client.getDevices() ?? const <Device>[];
            if (!devices.any((device) => device.deviceId == id)) {
              return true;
            }
          }
          return false;
        });
      } else if (client.isFromBrowser) {
        throw const AccountException.refused(RefusalReason.notSupported);
      } else {
        try {
          await withApproval(
            client,
            approve,
            accepts: _accepts,
            () => client.uiaRequestBackground(
              (auth) => client.deleteDevices([id], auth: auth),
            ),
          );
        } on AccountException catch (e) {
          // Without the approval the server has done nothing, so what the user
          // said before still holds. After any other end it may be gone.
          if (e.failure == AccountFailure.cancelled &&
              wasFull &&
              _client == client &&
              _trust.own(OwnNote.proven) == identity &&
              !_trust.isRefusedDevice(id, key)) {
            await _trust.addFullDevice(id, key!);
          }
          rethrow;
        }
      }
      await _trust.forgetDevice(id);
      await client.updateUserDeviceKeys(additionalUsers: {client.userID!});
      _lookAgain();
    },
  );

  /// The key others compare, once it is certain that it is the user's.
  String? get publicKey {
    final client = _client;
    return client != null && _isConfirmed(client) ? _currentOf(client) : null;
  }
}

final class _Answer {
  const _Answer({
    required this.master,
    required this.backup,
    required this.isNothing,
  });

  /// The identity that the server names.
  final String? master;
  final GetRoomKeysVersionCurrentResponse? backup;

  /// Whether nothing speaks for an identity, not even what is known here.
  final bool isNothing;
}
