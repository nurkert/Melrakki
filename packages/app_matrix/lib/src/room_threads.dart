// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:matrix/matrix.dart';

/// The marks of a chat that is carried on to another service.
const _bridged = {'m.bridge', 'uk.half-shot.bridge'};

/// Where such a chat says what the other side can do. Its number for threads is
/// above 0 where they arrive.
const _features = 'com.beeper.room_features';

/// Whether a new message may go into a thread of [room], whose state is loaded.
///
/// Where the other side has no threads it would arrive as an answer to a message
/// that nobody chose. The chat says so itself, and whoever may change its state
/// can lie: then a thread is not offered, or arrives as an answer.
bool takesThreads(Room room) {
  Iterable<Map<String, Object?>> contents(String type) => [
    for (final event in room.states[type]?.values ?? const <Never>[])
      if (event.content.isNotEmpty) event.content,
  ];
  if (_bridged.every((type) => contents(type).isEmpty)) return true;
  return contents(_features).any(
    (content) => switch (content['thread']) {
      final int level => level > 0,
      _ => false,
    },
  );
}
