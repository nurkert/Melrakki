// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/src/identity_guard.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

/// The smallest form of what shares state between devices, for prototype 12.
/// Everything cryptographic is done by the SDK.
const typePrefix = 'org.example.app';
const sharedKeyType = '$typePrefix.shared_key';
const _keyName = '$typePrefix.shared';
String sharedType(SharedKind kind) => '$typePrefix.shared.${kind.name}';

/// A second key of the secret storage. It is a secret itself, stored for the
/// recovery key, and full devices give it to each other.
final class SharingKey {
  const SharingKey._(this.id, this.bytes);

  final String id;
  final Uint8List bytes;

  /// The recovery key, opened without the other things the SDK does with it.
  static Future<OpenSSSS> unlock(Client client, String recoveryKey) async {
    final ssss = client.encryption!.ssss;
    final handle = ssss.open(ssss.defaultKeyId);
    await handle.unlock(recoveryKey: recoveryKey, postUnlock: false);
    return handle;
  }

  static Future<SharingKey> create(Client client, OpenSSSS recovery) async {
    // Nobody agreed to a new identity here, so of the secret storage only the
    // description of a key can be written.
    final permit = IdentityPermit.identity(replaces: null, mayReplace: false);
    final OpenSSSS made;
    try {
      made = await permit.run(
        () => client.encryption!.ssss.createKey(null, _keyName),
      );
    } finally {
      permit.end();
    }
    final key = SharingKey._(made.keyId, made.privateKey!);
    await key.storeFor(client, recovery);
    return key;
  }

  /// Also for a recovery key that is newer than this key.
  Future<void> storeFor(Client client, OpenSSSS recovery) async {
    await client.encryption!.ssss.store(
      sharedKeyType,
      base64.encode(bytes),
      recovery.keyId,
      recovery.privateKey!,
    );
    await _keep(client, recovery.keyId, base64.encode(bytes));
  }

  /// Null if the entry is not for this recovery key.
  static Future<SharingKey?> read(Client client, OpenSSSS recovery) async {
    final ssss = client.encryption!.ssss;
    if (!(ssss.keyIdsFromType(sharedKeyType)?.contains(recovery.keyId) ??
        false)) {
      return null;
    }
    final secret = await ssss.getStored(
      sharedKeyType,
      recovery.keyId,
      recovery.privateKey!,
    );
    final key = await find(client, secret);
    if (key != null) await _keep(client, recovery.keyId, secret);
    return key;
  }

  /// The SDK keeps only three secrets by itself.
  static Future<void> _keep(Client client, String recoveryId, String secret) {
    final entry = client.accountData[sharedKeyType]!.content['encrypted'];
    final stored = (entry! as Map<String, Object?>)[recoveryId]! as Map;
    return client.database.storeSSSSCache(
      sharedKeyType,
      recoveryId,
      stored['ciphertext'] as String,
      secret,
    );
  }

  /// What this device was given or has read before.
  static Future<SharingKey?> kept(Client client) async {
    final secret = await client.encryption!.ssss.getCached(sharedKeyType);
    return secret == null ? null : find(client, secret);
  }

  /// Asks those of [devices] that are full ones: whoever answers could name a
  /// key that the server knows, and the server could describe it as ours. An
  /// unchanged SDK asks them all.
  static Future<void> request(Client client, List<DeviceKeys> devices) async {
    final full = [
      for (final device in devices)
        if (client is! MatrixClient ||
            client.trust.isFullDevice(device.deviceId, device.ed25519Key) &&
                client.isConfirmed(device))
          device,
    ];
    // The SDK takes an empty list for "all of them".
    if (full.isEmpty) return;
    final ssss = client.encryption!.ssss;
    ssss.setValidator(
      sharedKeyType,
      (secret) async => await find(client, secret) != null,
    );
    await ssss.request(sharedKeyType, full);
  }

  /// The key [secret] with its ID, if one of the descriptions fits.
  static Future<SharingKey?> find(Client client, String secret) async {
    const prefix = 'm.secret_storage.key.';
    final ssss = client.encryption!.ssss;
    final Uint8List bytes;
    try {
      bytes = base64.decode(secret);
    } on FormatException {
      return null;
    }
    for (final MapEntry(key: type, value: data)
        in client.accountData.entries.toList()) {
      if (!type.startsWith(prefix) || data.content['name'] != _keyName) {
        continue;
      }
      final id = type.substring(prefix.length);
      if (ssss.isKeyValid(id) && await ssss.checkKey(bytes, ssss.getKey(id)!)) {
        return SharingKey._(id, bytes);
      }
    }
    return null;
  }

  Future<Map<String, Object?>> seal(
    String type,
    SharedState state, {
    bool isLean = false,
  }) async {
    final sealed = await SSSS.encryptAes(
      isLean ? fill(state) : packState(state),
      bytes,
      type,
    );
    return {
      'encrypted': {
        id: {
          'iv': sealed.iv,
          'ciphertext': sealed.ciphertext,
          'mac': sealed.mac,
        },
      },
    };
  }

  /// An empty state if there is none yet.
  Future<SharedState> open(String type, Map<String, Object?> content) async {
    if (content.isEmpty) return const SharedState();
    if (content['encrypted'] case final Map<String, Object?> sealed) {
      if (sealed[id] case {
        'iv': final String iv,
        'ciphertext': final String ciphertext,
        'mac': final String mac,
      }) {
        return unpackState(
          await SSSS.decryptAes(
            EncryptedContent(iv: iv, ciphertext: ciphertext, mac: mac),
            bytes,
            type,
          ),
        );
      }
    }
    throw const FormatException('Not for this key');
  }
}

/// As JSON, filled up to the next 4 KiB, so that the size does not follow each
/// word.
String fill(SharedState state) {
  final json = state.toJson();
  const step = 4096;
  final length = utf8.encode(jsonEncode({...json, 'pad': ''})).length;
  final pad = ' ' * ((step - length % step) % step);
  return jsonEncode({...json, 'pad': pad});
}

/// As Base64: the SDK gives everything but ASCII back broken.
String packState(SharedState state) => base64.encode(utf8.encode(fill(state)));

/// What [packState] or [fill] made. For the second, the text of the SDK has one
/// character for each byte. Once the SDK is repaired it has not, which is why
/// both are read.
SharedState unpackState(String opened) {
  final String json;
  if (!opened.startsWith('{')) {
    json = utf8.decode(base64.decode(opened));
  } else {
    json = _repaired(opened);
  }
  return SharedState.fromJson(jsonDecode(json));
}

String _repaired(String text) {
  try {
    return utf8.decode(latin1.encode(text));
  } on ArgumentError {
    return text; // characters that are no bytes
  } on FormatException {
    return text; // bytes that are no UTF-8
  }
}

/// One kind on one device: merges what comes, and writes what the server lacks.
/// The rows are only in memory.
final class SharingDevice {
  SharingDevice(
    this.client,
    this.key, {
    this.kind = SharedKind.drafts,
    this.now = DateTime.now,
    this.shortest = const Duration(seconds: 1),
    this.longest = const Duration(seconds: 5),
    this.readsFirst = true,
    this.isLean = false,
  }) {
    _news = client.onSync.stream
        .expand((sync) => sync.accountData ?? const <BasicEvent>[])
        .where((data) => data.type == type)
        .listen((data) => _work(() => _take(data.content)));
  }

  final Client client;
  final SharingKey key;
  final SharedKind kind;
  final DateTime Function() now;

  /// How long it waits, at random between the two, before it writes again what
  /// another device has written over.
  final Duration shortest;
  final Duration longest;

  /// Whether it asks the server before it writes. Without it the last sync
  /// counts, and what it writes over comes back as after every collision.
  final bool readsFirst;

  /// Whether it leaves out the Base64 inside the encryption.
  final bool isLean;

  final rows = <String, LocalRecord>{};
  var writes = 0;

  /// What the test does between reading and writing.
  Future<void> Function()? beforeWrite;

  late final StreamSubscription<void> _news;
  final _random = Random();
  Timer? _again;
  Future<void> _turn = Future.value();
  var _open = 0;
  Object? fault;

  String get type => sharedType(kind);
  bool get isAtRest => _open == 0 && _again == null;

  Map<String, String> get texts => {
    for (final MapEntry(:key, :value) in rows.entries)
      if (value.record.value case {'text': final String text}) key: text,
  };

  /// Null deletes it.
  void change(String key, String? text) {
    final value = text == null ? null : {'text': text};
    final device = client.deviceID!;
    final row = rows[key];
    if (row == null && value == null) return;
    rows[key] = row == null
        ? LocalRecord.first(key, value!, device: device, now: now())
        : row.changed(value, device: device, now: now());
  }

  /// Reads, merges and writes, one after the other.
  Future<void> exchange() => _turn = _turn.then((_) => _work(_exchange));

  Future<void> _exchange() async {
    _stopWaiting();
    final remote = readsFirst
        ? await readServer()
        : await key.open(type, client.accountData[type]?.content ?? const {});
    final toWrite = _merge(remote);
    if (toWrite == null) return;
    await beforeWrite?.call();
    await client.setAccountData(
      client.userID!,
      type,
      await key.seal(type, toWrite, isLean: isLean),
    );
    writes++;
    for (final record in toWrite.records.values) {
      if (rows[record.key] case final row?) {
        rows[record.key] = row.arrived(record);
      }
    }
  }

  Future<SharedState> readServer() async {
    var content = const <String, Object?>{};
    try {
      content = await client.getAccountData(client.userID!, type);
    } on MatrixException catch (e) {
      if (e.error != MatrixError.M_NOT_FOUND) rethrow;
    }
    return key.open(type, content);
  }

  Future<void> _take(Map<String, Object?> content) async {
    if (_merge(await key.open(type, content)) == null) {
      _stopWaiting();
    } else {
      final span = longest - shortest;
      _again ??= Timer(shortest + span * _random.nextDouble(), () {
        _again = null;
        unawaited(exchange());
      });
    }
  }

  void _stopWaiting() {
    _again?.cancel();
    _again = null;
  }

  /// Without a pause, so that no change gets lost in between.
  SharedState? _merge(SharedState remote) {
    final (rows: merged, :toWrite) = mergeShared(
      rows.values,
      remote,
      device: client.deviceID!,
      now: now(),
      keeps: (value) => (value['text'] as String?)?.isNotEmpty ?? false,
    );
    for (final row in merged) {
      rows[row.record.key] = row;
    }
    return toWrite;
  }

  Future<void> _work(Future<void> Function() step) async {
    _open++;
    try {
      await step();
    } catch (e) {
      fault = e;
    } finally {
      _open--;
    }
  }

  Future<void> close() async {
    _stopWaiting();
    await _news.cancel();
  }
}

/// The secret [bytes] in every spelling it could be stored in.
Set<String> spellings(List<int> bytes) => {
  latin1.decode(bytes),
  base64.encode(bytes),
  base64.encode(bytes).replaceAll('=', ''),
  base64Url.encode(bytes).replaceAll('=', ''),
  bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
};
