// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'attachment.dart';
import 'geo_point.dart';
import 'names.dart';
import 'values.dart';

part 'attachment_content.dart';
part 'link_preview.dart';
part 'place.dart';
part 'poll.dart';
part 'poll_tally.dart';
part 'sticker.dart';

enum Delivery {
  /// Stored here and on its way. Also while offline and after a restart.
  sending,
  sent,

  /// The server refused it, or sending was stopped. Can be sent again.
  failed,
}

sealed class MessageContent {
  const MessageContent();

  /// Whether somebody wants to hear of it. What is not news stands quietly in
  /// the conversation: it is never unread, never the last message of a chat and
  /// never in a notice.
  bool get isNews => true;
}

/// Something new to send that is neither text nor attachment. Each kind stands
/// beside the [MessageContent] that it becomes, in a part of this library.
sealed class NewContent {
  const NewContent();
}

final class TextContent extends MessageContent {
  const TextContent(this.text, {this.preview});

  final String text;

  /// Null if there is none that could be shown. Not part of the text: search,
  /// quotes and copies do not have it.
  final LinkPreview? preview;

  @override
  bool operator ==(Object other) =>
      other is TextContent && other.text == text && other.preview == preview;

  @override
  int get hashCode => Object.hash(text, preview);
}

final class RedactedContent extends MessageContent {
  const RedactedContent({this.byId, this.byName, this.reason});

  /// Who deleted it, if the server says so.
  final String? byId;
  final String? byName;
  final String? reason;

  @override
  bool operator ==(Object other) =>
      other is RedactedContent &&
      other.byId == byId &&
      other.byName == byName &&
      other.reason == reason;

  @override
  int get hashCode => Object.hash(byId, byName, reason);
}

/// The key for this message is missing or does not fit.
final class UndecryptableContent extends MessageContent {
  const UndecryptableContent();
}

/// Something this version cannot show.
final class UnsupportedContent extends MessageContent {
  const UnsupportedContent();
}

/// What is known about who wrote a message.
enum Protection {
  /// Not encrypted: anyone between could have written or read it.
  none,

  /// Encrypted, but nothing shows that the sender wrote it. It is unreadable
  /// or deleted, or its key came from somebody else or an unconfirmed device.
  unconfirmed,

  /// Encrypted, and its key came from the backup. Whoever runs the server can
  /// add keys there, so it does not show who wrote the message.
  restored,

  /// Encrypted by a device that the sender's known identity has signed.
  confirmed,
}

/// Somebody in a chat, with the name they chose.
final class Person {
  const Person(this.id, this.name);

  final String id;
  final String name;

  /// The name on one line. Empty if there is none that could be shown, or if
  /// it poses as the ID of somebody else.
  String get shownName => cleanPersonName(name, id);

  @override
  bool operator ==(Object other) =>
      other is Person && other.id == id && other.name == name;

  @override
  int get hashCode => Object.hash(id, name);
}

/// The people who reacted to a message with the same symbol.
///
/// Reactions are not encrypted, also not in encrypted chats: the server can
/// read them and could invent some.
final class Reaction {
  Reaction(this.symbol, List<Person> people, {required this.isMine})
    : people = List.unmodifiable(people);

  final String symbol;

  /// In the order they reacted.
  final List<Person> people;

  /// Whether the own account is among [people].
  final bool isMine;

  int get count => people.length;

  @override
  bool operator ==(Object other) =>
      other is Reaction &&
      other.symbol == symbol &&
      other.isMine == isMine &&
      sameItems(other.people, people);

  @override
  int get hashCode => Object.hash(symbol, isMine, people.length);
}

/// Somebody has read up to a message, as their app told the server.
final class ReadReceipt {
  const ReadReceipt(this.person, this.time);

  final Person person;
  final DateTime time;

  @override
  bool operator ==(Object other) =>
      other is ReadReceipt && other.person == person && other.time == time;

  @override
  int get hashCode => Object.hash(person, time);
}

/// That a message is not the first version of itself.
final class MessageEdit {
  const MessageEdit(this.time, {this.hidesNewer = false});

  /// When the newest version was written.
  final DateTime time;

  /// The newest version is not shown: it cannot be read here, or nothing shows
  /// that the sender wrote it.
  final bool hidesNewer;

  @override
  bool operator ==(Object other) =>
      other is MessageEdit &&
      other.time == time &&
      other.hidesNewer == hidesNewer;

  @override
  int get hashCode => Object.hash(time, hidesNewer);
}

/// One wording of an edited message.
final class MessageVersion {
  const MessageVersion(this.content, this.time, this.protection);

  final MessageContent content;
  final DateTime time;
  final Protection protection;
}

enum ChangeKind {
  edit,
  reaction,
  takeBackReaction,
  delete,
  pin,
  unpin,

  /// An own vote in a poll, also one that takes the vote before back.
  vote,
}

/// Something done with a message that the server has not accepted yet. The
/// message already shows it while it is sent, and no longer when it failed.
final class PendingChange {
  const PendingChange({
    required this.id,
    required this.kind,
    required this.delivery,
    this.text,
  });

  /// For `ChatTimeline.retry` and `ChatTimeline.cancel`.
  final String id;
  final ChangeKind kind;

  /// [Delivery.sending] or [Delivery.failed].
  final Delivery delivery;

  /// The new text or the symbol, so that nothing written is lost.
  final String? text;

  @override
  bool operator ==(Object other) =>
      other is PendingChange &&
      other.id == id &&
      other.kind == kind &&
      other.delivery == delivery &&
      other.text == text;

  @override
  int get hashCode => Object.hash(id, kind, delivery, text);
}

enum ReferenceState {
  /// Not here yet. It is fetched, or will be when the server can be reached.
  notLoaded,
  found,

  /// The server does not have it or does not show it.
  missing,
}

/// A message that another one answers, or a pinned one.
///
/// Which message is meant is not encrypted: the server could point to another.
final class MessageReference {
  const MessageReference(this.id, this.state, [this.message]);

  final String id;
  final ReferenceState state;

  /// With [ReferenceState.found]. It names no answered message itself and its
  /// text may be cut. It can also be deleted or unreadable.
  final Message? message;

  @override
  bool operator ==(Object other) =>
      other is MessageReference &&
      other.id == id &&
      other.state == state &&
      other.message == message;

  @override
  int get hashCode => Object.hash(id, state, message);
}

/// Two messages are equal if they look the same. Lists given to it must not
/// change afterwards.
final class Message {
  const Message({
    required this.id,
    required this.senderId,
    required this.senderName,
    this.isNameShared = false,
    required this.time,
    required this.content,
    required this.protection,
    this.delivery,
    String? key,
    this.replyTo,
    this.threadId,
    this.edit,
    this.mentionsMe = false,
    this.reactions = const [],
    this.readBy = const [],
    this.pending = const [],
  }) : key = key ?? id;

  /// Changes once when the server accepts an own message.
  final String id;

  /// Stays the same when [id] changes, for the rows of a list.
  final String key;
  final String senderId;
  final String senderName;

  /// Whether somebody else in the chat has the same name. Then only
  /// [senderId] tells the two apart.
  final bool isNameShared;
  final DateTime time;

  /// Of the newest version.
  final MessageContent content;

  final Protection protection;

  /// Null for messages from others.
  final Delivery? delivery;

  final MessageReference? replyTo;

  /// The first message of the thread this one is in. Null in the main lane.
  /// A quoted or pinned message says it too.
  final String? threadId;

  /// Null if it was never edited.
  final MessageEdit? edit;
  final bool mentionsMe;

  /// A symbol keeps its place as long as somebody uses it.
  final List<Reaction> reactions;

  /// Others who have read up to this message and not further.
  final List<ReadReceipt> readBy;

  final List<PendingChange> pending;

  bool get isMine => delivery != null;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Message &&
          other.id == id &&
          other.key == key &&
          other.senderId == senderId &&
          other.senderName == senderName &&
          other.isNameShared == isNameShared &&
          other.time == time &&
          other.content == content &&
          other.protection == protection &&
          other.delivery == delivery &&
          other.replyTo == replyTo &&
          other.threadId == threadId &&
          other.edit == edit &&
          other.mentionsMe == mentionsMe &&
          sameItems(other.reactions, reactions) &&
          sameItems(other.readBy, readBy) &&
          sameItems(other.pending, pending);

  @override
  int get hashCode => Object.hash(id, content, protection, delivery);
}
