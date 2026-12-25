// SPDX-License-Identifier: AGPL-3.0-or-later
import 'bot_message.dart';
import 'bridge_text.dart';
import 'connector.dart';
import 'fail_reason.dart';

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

/// A line may have been sent or not, and nobody can tell. Whoever gets this
/// must not send the same again.
final class SendingUnknown implements Exception {
  const SendingUnknown();

  @override
  String toString() => 'SendingUnknown';
}

/// What still lies in the chat although it should be gone.
final class Leftovers {
  const Leftovers({this.waiting = 0, this.refused = 0});

  /// Messages whose deletion is still tried.
  final int waiting;

  /// Messages that the server does not let the app delete. Trying again would
  /// not help; the user has to know.
  final int refused;

  bool get isEmpty => waiting == 0 && refused == 0;
}

/// The chat with one confirmed bot. Whoever implements it knows Matrix; what
/// uses it does not. There is one of it for each chat in the whole app.
abstract interface class BotRoom {
  /// What happens from the moment somebody listens, in the order of the chat.
  /// Whatever comes too late for that is marked, see [BotSaid.isOutOfOrder].
  /// Has one listener. Ends when the chat cannot be used any more, and never
  /// carries an error.
  Stream<BotRoomEvent> get events;

  /// How the chat is now. Asked again before every entry.
  SecretTrail get secretTrail;

  /// Sends [line] now or never. It is never kept for later.
  ///
  /// Right before the line leaves, after everything that takes time, these
  /// things happen in this order, with no wait between them:
  ///
  /// 1. It hands out on [events] whatever has arrived until now.
  /// 2. It checks that exactly the user and the bot are in the chat and that
  ///    nobody else is invited. Otherwise it throws a [BridgeFailure] with
  ///    [FailReason.chatNotSafe].
  /// 3. With [mustVanish] the chat has to be encrypted, or it throws the same.
  ///    Only with [mayBeReadable], to which the user has agreed for this very
  ///    line, it can be a readable one.
  /// 4. It asks [isWanted]. If that says no, it sends nothing and returns null.
  ///
  /// In an encrypted chat the key of the line goes only to devices of the user
  /// and of the bot that were checked, and to no one who joins after step 2.
  ///
  /// With [mustVanish] the message is noted for deletion before it leaves, so
  /// that it is deleted even if the app is closed in the next moment.
  ///
  /// There are three ways out, and none may be taken for another:
  ///
  /// - The ID of the message: the server has it.
  /// - Null or a [BridgeFailure]: nothing was sent, and nothing will be.
  /// - [SendingUnknown]: it can have been sent, for example because the
  ///   confirmation was lost. With [mustVanish] the message is then deleted as
  ///   soon as it turns up.
  ///
  /// It may take longer than anybody waits. Then its result still counts.
  Future<String?> send(
    Secret line, {
    required bool mustVanish,
    required bool mayBeReadable,
    required bool Function() isWanted,
  });

  /// From now on the bot can say secrets. Kept across a restart.
  ///
  /// As long as the app runs, whoever called this deletes what has to go. If
  /// the app ends before [release], nobody can tell any more which messages
  /// held a secret. So the next time the chat is opened, all messages of the
  /// bot since this call are deleted, and also those that still come until
  /// half an hour after it. Called again, the half hour starts anew, and the
  /// messages since the first call still count.
  void guard();

  /// Nothing secret can come any more.
  void release();

  /// Notes that a message has to be deleted, at the latest after a restart.
  void noteForDeletion(String id);

  /// Deletes a message now, with every later version of it. Goes on trying
  /// until it is gone or the server refuses for good, see [leftovers].
  void delete(String id);

  /// What could not be deleted yet: first how it is now, then every change.
  Stream<Leftovers> get leftovers;
}
