// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

/// Knows which lane a message belongs to. One for each kind of lane.
abstract interface class LaneSource {
  LaneId laneOf(Message message);

  /// The message a lane branches off at. Null for one that begins by itself.
  String? rootOf(LaneId lane);

  /// The other way round. Null if no lane of this kind branches off.
  LaneId? laneFrom(String rootId);

  /// How many messages make a lane. Fewer stand in the main lane.
  int get least;

  /// The quiet time after which a lane ends. Null if it never does.
  Duration? get rest;
}

/// The threads of one chat.
final class ThreadSource implements LaneSource {
  const ThreadSource(this.chatId);

  final String chatId;

  @override
  LaneId laneOf(Message message) => switch (message.threadId) {
    final root? when root != message.id => laneFrom(root),
    _ => const LaneId.main(),
  };

  @override
  LaneId laneFrom(String rootId) => LaneId(LaneKind.thread, '$chatId $rootId');

  @override
  String? rootOf(LaneId lane) =>
      lane.kind == LaneKind.thread && lane.key.startsWith('$chatId ')
      ? lane.key.substring(chatId.length + 1)
      : null;

  /// A single answer gets a caption instead: it must not take room from a
  /// whole chat for days.
  @override
  int get least => 2;

  @override
  Duration get rest => const Duration(days: 3);
}
