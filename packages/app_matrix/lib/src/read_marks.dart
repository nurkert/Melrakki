// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'action_queue.dart';
import 'matrix_client.dart';
import 'message_index.dart';
import 'untrusted.dart';
import 'work_store.dart';

/// Events that are looked at to know what follows a message.
const _nearby = 100;

/// Further up a message of a single lane is named as it is.
const _furthest = 2000;

/// Notes that the user has read all lanes of [room] up to [messageId], or
/// everything. Nothing moves back.
Future<void> readAll(
  MatrixClient client,
  Room room,
  ActionQueue queue, {
  required String? messageId,
  required bool tellOthers,
}) async {
  final index = MessageIndex(client, room, queue)
    ..update(await client.store.getEventList(room, limit: _nearby));
  final target = messageId == null
      ? index.newestSent
      : index.readTarget(messageId);
  if (target == null || !isEventId(target)) return;
  // Of all events: the user can have opened a very old message.
  final stored = await client.store.eventIds(room);
  final position = stored.indexOf(target);
  if (_isRead(stored, position, index.ownPositions)) {
    return _dropMark(room, queue);
  }
  await queue.add(
    room.id,
    ActionKind.read,
    target: target,
    value: tellOthers ? StoredAction.public : null,
    covers: (other) {
      final place = stored.indexOf(other);
      return place < 0 || position >= 0 && place >= position;
    },
  );
}

/// Notes that the user has read only [lanes], each up to one of its messages.
/// Fails before anything is noted if a message stands in another lane.
Future<void> readLanes(
  MatrixClient client,
  Room room,
  ActionQueue queue,
  Map<String?, String> lanes, {
  required bool tellOthers,
}) async {
  if (lanes.isEmpty) return;
  final stored = await client.store.eventIds(room);
  final furthest = lanes.values.map(stored.indexOf).reduce(max);
  final index = MessageIndex(client, room, queue)
    ..update(
      await client.store.getEventList(
        room,
        limit: min(max(_nearby, furthest + _nearby ~/ 2), _furthest),
      ),
    );
  final all = index.ownPositions;
  final single = index.ownPositionsOf;
  final targets = <({String lane, String target})>[];
  for (final MapEntry(key: thread, value: messageId) in lanes.entries) {
    final root = thread == null ? null : index.nowOf(thread);
    // Below a message that is not sent nobody else has written.
    if (root != null && !isEventId(root)) continue;
    final target = index.has(messageId)
        ? index.readTargetIn(root, messageId)
        : await _farTarget(client, room, root, messageId);
    if (target == null) continue;
    final own = {...all, ...?single[root]};
    if (_isRead(stored, stored.indexOf(target), own)) continue;
    targets.add((lane: root ?? StoredAction.mainLane, target: target));
  }
  if (targets.isEmpty) return _dropMark(room, queue);
  for (final (:lane, :target) in targets) {
    await queue.add(
      room.id,
      ActionKind.read,
      target: target,
      lane: lane,
      value: tellOthers ? StoredAction.public : null,
    );
  }
}

/// One that is not stored may come from a thread that was loaded on its own.
Future<String?> _farTarget(
  MatrixClient client,
  Room room,
  String? root,
  String messageId,
) async {
  if (!isEventId(messageId)) return null;
  final event = await client.store.getEventById(EventId(messageId), room);
  if (event == null) return messageId;
  if (event.redacted) return null;
  if (threadOf(event) != root) {
    throw const AccountException(AccountFailure.refused);
  }
  return messageId;
}

/// Whether one of the [own] positions lies at or after [position] among all
/// [stored] events. What is not stored is older than all that is.
bool _isRead(List<String> stored, int position, Set<String> own) {
  final read = stored.indexWhere(own.contains);
  return read >= 0 && (position < 0 || read <= position);
}

/// The chat was opened, so it is not marked as unread any more.
Future<void> _dropMark(Room room, ActionQueue queue) async {
  if (queue.isMarkedUnread(room)) await queue.add(room.id, ActionKind.read);
}
