// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:http/http.dart' show Request;
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// What the chat list needs first: state without members and one message.
///
/// Only for the first request. Kept for later ones, the limit of one message
/// would tear holes into every timeline. Read receipts are not limited: later
/// syncs deliver only those that changed.
final slimFilter = Filter(
  presence: EventFilter(limit: 0),
  room: RoomFilter(
    state: StateFilter(lazyLoadMembers: true),
    timeline: StateFilter(lazyLoadMembers: true, limit: 1),
  ),
);

/// The SDK's client with two changes to `/sync`, each of them optional.
class TunedClient extends Client {
  TunedClient(
    super.clientName, {
    required super.database,
    this.slimStart = false,
    this.offload = false,
  });

  /// Uses [slimFilter] for the first sync and the normal filter afterwards.
  final bool slimStart;

  /// Reads the answer in a helper isolate. The generated `sync` decodes the
  /// whole body in one go on the isolate that runs the SDK.
  final bool offload;

  @override
  Future<SyncUpdate> sync({
    String? filter,
    String? since,
    bool? fullState,
    PresenceType? setPresence,
    int? timeout,
    bool? useStateAfter,
  }) async {
    if (slimStart && since == null) filter = jsonEncode(slimFilter.toJson());
    if (!offload) {
      return super.sync(
        filter: filter,
        since: since,
        fullState: fullState,
        setPresence: setPresence,
        timeout: timeout,
        useStateAfter: useStateAfter,
      );
    }
    final query = {
      'filter': ?filter,
      'since': ?since,
      'full_state': ?fullState?.toString(),
      'set_presence': ?setPresence?.name,
      'timeout': ?timeout?.toString(),
      'use_state_after': ?useStateAfter?.toString(),
    };
    final path = Uri(path: '_matrix/client/v3/sync', queryParameters: query);
    final request = Request('GET', baseUri!.resolveUri(path))
      ..headers['authorization'] = 'Bearer ${bearerToken!}';
    final response = await httpClient.send(request);
    final body = await response.stream.toBytes();
    if (response.statusCode != 200) unexpectedResponse(response, body);
    return _decode(body);
  }

  // Static, so that the closure sent to the helper isolate captures only bytes.
  // The result is handed over without a copy.
  static Future<SyncUpdate> _decode(List<int> body) => Isolate.run(
    () => SyncUpdate.fromJson(
      jsonDecode(utf8.decode(body)) as Map<String, Object?>,
    ),
  );
}

/// [databasePath] has to be absolute; sqflite resolves others elsewhere.
Future<Client> openClient(String mode, String databasePath) async {
  sqfliteFfiInit();
  await File(databasePath).parent.create(recursive: true);
  final database = await MatrixSdkDatabase.init(
    'reader',
    database: await databaseFactoryFfi.openDatabase(databasePath),
  );
  return TunedClient(
    'reader',
    database: database,
    slimStart: mode.contains('slim'),
    offload: mode.contains('offload'),
  );
}
