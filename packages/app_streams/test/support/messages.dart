// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

const chatId = '!chat:example.test';
const mainLane = LaneId.main();
final start = DateTime.utc(2026, 3);

LaneId threadOf(String root) => LaneId(LaneKind.thread, '$chatId $root');

/// A message [hours] after [start].
Message at(
  num hours,
  String id, {
  String? thread,
  String? key,
  Delivery? delivery,
  bool isDeleted = false,
  bool hasReaction = false,
}) => Message(
  id: id,
  key: key,
  senderId: '@a:example.test',
  senderName: 'A',
  time: start.add(Duration(minutes: (hours * 60).round())),
  content: isDeleted ? const RedactedContent() : const TextContent('text'),
  protection: Protection.confirmed,
  delivery: delivery,
  threadId: thread,
  mentionsMe: hasReaction,
);

/// [messages] are given oldest first.
TimelineState chat(
  List<Message> messages, {
  bool hasOlder = false,
  Map<String?, int> unread = const {},
}) => TimelineState(
  messages: messages.reversed.toList(),
  hasOlder: hasOlder,
  issues: const [],
  unreadOf: unread,
);
