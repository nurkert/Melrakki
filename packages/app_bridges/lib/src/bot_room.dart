// SPDX-License-Identifier: AGPL-3.0-or-later
import 'bot_message.dart';
import 'bridge_text.dart';
import 'connector.dart';

/// Something that happened in the chat with a bot.
sealed class BotRoomEvent {
  const BotRoomEvent(this.id);

  /// The ID of the message.
  final String id;
}

/// The confirmed bot said something. What anybody else says never gets here.
final class BotSaid extends BotRoomEvent {
  const BotSaid(super.id, this.message, {this.isOutOfOrder = false});

  final BotMessage message;

  /// Whether it stands above a message of the bot that was handed out before,
  /// for example because its key came late. It is about something that is over.
  final bool isOutOfOrder;
}

/// The bot deleted the message [id].
final class BotDeleted extends BotRoomEvent {
  const BotDeleted(super.id);
}

/// The chat with one confirmed bot. Whoever implements it knows Matrix; what
/// uses it does not.
abstract interface class BotRoom {
  /// What happens from the moment somebody listens, in the order of the chat.
  /// Whatever comes too late for that is marked, see [BotSaid.isOutOfOrder].
  /// Ends when the chat cannot be used any more.
  Stream<BotRoomEvent> get events;
  SecretTrail get secretTrail;

  /// Sends [line] now or never and returns the ID of the message. It is never
  /// kept for later.
  ///
  /// Right before the line leaves, after everything that takes time, it checks
  /// that exactly the user and the bot are in the chat, and asks [isWanted]. If
  /// that says no, it sends nothing and returns null.
  ///
  /// With [mustVanish] the message is noted for deletion before it leaves, so
  /// that it is deleted even if the app is closed in the next moment.
  ///
  /// Throws a [BridgeFailure] if nothing was sent. If that is unknown, the
  /// message is deleted as soon as it turns up.
  Future<String?> send(
    Secret line, {
    required bool mustVanish,
    required bool Function() isWanted,
  });

  /// Notes that a message has to be deleted, at the latest after a restart.
  void noteForDeletion(String id);

  /// Deletes a message now and goes on trying until it is gone.
  void delete(String id);
}
