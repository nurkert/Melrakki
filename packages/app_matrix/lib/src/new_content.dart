// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'place_event.dart';
import 'poll_event.dart';

/// The event that carries [content], without what every message says. Each kind
/// adds one branch here, which calls the file of its own.
///
/// Not for a kind with a file. That is stored under the ID of its message first
/// and sent with that ID, as in `TimelineAttachments`.
({String type, Map<String, Object?> content}) eventFor(NewContent content) =>
    switch (content) {
      NewPlace(:final point) => (
        type: EventTypes.Message,
        content: placeContentFor(point),
      ),
      final NewPoll poll => (
        type: PollEventContent.startType,
        content: pollContentFor(poll),
      ),
      NewSticker() => throw ArgumentError('It has a file'),
    };
