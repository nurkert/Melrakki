// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/encryption.dart';
import 'package:matrix/encryption/utils/ssss_cache.dart';
import 'package:matrix/matrix.dart';

/// Account data that holds the user's secrets, encrypted with the recovery key.
/// A workplace device does not need it, so its sync filter leaves it out.
const secretAccountData = [
  EventTypes.CrossSigningMasterKey,
  EventTypes.CrossSigningSelfSigning,
  EventTypes.CrossSigningUserSigning,
  EventTypes.MegolmBackup,
  'm.secret_storage.*',
];

/// The SDK's default filter without [secretAccountData].
Filter workplaceSyncFilter() => Filter(
  accountData: EventFilter(notTypes: secretAccountData),
  room: RoomFilter(state: StateFilter(lazyLoadMembers: true)),
);

/// An own device that may hold all secrets. The ID alone is not enough: a client
/// chooses it at sign-in. The Ed25519 key is the one that was verified.
typedef FullDevice = ({String deviceId, String ed25519Key});

/// A client that gives secrets and old room keys only to own devices listed in
/// [fullDevices]. Unknown devices are refused.
class GuardedClient extends Client {
  GuardedClient(
    super.clientName, {
    required super.database,
    required this.fullDevices,
    super.verificationMethods,
    super.shareKeysWith,
    super.syncFilter,
  });

  final Set<FullDevice> fullDevices;

  bool _isFullDevice(DeviceKeys device) => fullDevices.any(
    (d) => d.deviceId == device.deviceId && d.ed25519Key == device.ed25519Key,
  );

  /// What was refused, as (device ID, event type).
  final refused = <(String, String)>[];

  @override
  Future<void> sendToDeviceEncrypted(
    List<DeviceKeys> deviceKeys,
    String eventType,
    Map<String, dynamic> message, {
    String? messageId,
    bool onlyVerified = false,
  }) async {
    if (eventType == EventTypes.SecretSend ||
        eventType == EventTypes.ForwardedRoomKey) {
      final denied = deviceKeys
          .where((d) => d.userId == userID && !_isFullDevice(d))
          .toSet();
      refused.addAll(denied.map((d) => (d.deviceId!, eventType)));
      deviceKeys = deviceKeys.where((d) => !denied.contains(d)).toList();
      if (deviceKeys.isEmpty) return;
    }
    await super.sendToDeviceEncrypted(
      deviceKeys,
      eventType,
      message,
      messageId: messageId,
      onlyVerified: onlyVerified,
    );
  }
}

/// A client that never asks its owner's other devices for secrets.
///
/// The SDK has no switch for this: it asks after every verification and then
/// at most every 15 minutes. All of these paths end in [sendToDeviceEncrypted].
/// It neither asks for old room keys, accepts them, nor passes on its own.
class WorkplaceClient extends GuardedClient {
  WorkplaceClient(
    super.clientName, {
    required WorkplaceDatabase super.database,
    super.verificationMethods,
    super.shareKeysWith,
    super.syncFilter,
  }) : super(fullDevices: const {});

  /// Names of the secrets the SDK tried to request.
  final suppressedRequests = <String>[];

  /// Session IDs of the room keys the app or the SDK tried to request.
  final suppressedKeyRequests = <String>[];

  @override
  Future<void> sendToDeviceEncrypted(
    List<DeviceKeys> deviceKeys,
    String eventType,
    Map<String, dynamic> message, {
    String? messageId,
    bool onlyVerified = false,
  }) async {
    if (eventType == EventTypes.SecretRequest) {
      suppressedRequests.add(message['name'] as String);
      // Without the pending entry the SDK ignores any answer.
      encryption?.ssss.pendingShareRequests.remove(message['request_id']);
      return;
    }
    await super.sendToDeviceEncrypted(
      deviceKeys,
      eventType,
      message,
      messageId: messageId,
      onlyVerified: onlyVerified,
    );
  }

  /// Requests for room keys are sent unencrypted, to all devices at once.
  @override
  Future<void> sendToDevicesOfUserIds(
    Set<String> users,
    String eventType,
    Map<String, dynamic> message, {
    String? messageId,
  }) async {
    if (eventType == EventTypes.RoomKeyRequest &&
        message['action'] == 'request') {
      suppressedKeyRequests.add((message['body'] as Map)['session_id']);
      return;
    }
    await super.sendToDevicesOfUserIds(
      users,
      eventType,
      message,
      messageId: messageId,
    );
  }

  /// The SDK accepts an `m.forwarded_room_key` only for a pending request, and
  /// reads this getter right before it handles each to-device event. Without
  /// pending requests it ignores the key, whoever sends it.
  @override
  Encryption? get encryption {
    final encryption = super.encryption;
    encryption?.keyManager.outgoingShareRequests.clear();
    return encryption;
  }
}

/// A database that cannot store secrets, whatever path they arrive on.
class WorkplaceDatabase extends MatrixSdkDatabase {
  WorkplaceDatabase(super.name, {super.database}) : super.buildWithoutOpen();

  @override
  Future<void> storeSSSSCache(
    String type,
    String keyId,
    String ciphertext,
    String content,
  ) async {}

  @override
  Future<SSSSCache?> getSSSSCache(String type) async => null;
}
