// SPDX-License-Identifier: AGPL-3.0-or-later
import '../profile/device_profile.dart';

/// A chat that can be chosen. Only its name is known, and nothing of it is
/// stored.
final class ChatName {
  ChatName(
    this.id, {
    this.name,
    List<String> people = const [],
    this.isDirect = false,
  }) : people = List.unmodifiable(people);

  final String id;

  /// Null if it has none and is called after [people].
  final String? name;
  final List<String> people;
  final bool isDirect;
}

/// What the server does not have yet of a chat.
final class UnsentWork {
  const UnsentWork({
    this.messages = 0,
    this.changes = 0,
    this.hasDraft = false,
  });

  /// Also edits, reactions and those that could not be sent.
  final int messages;

  /// Deletions and pinned messages of which the server was not told.
  final int changes;

  /// Whether something is written in the field.
  final bool hasDraft;

  bool get isEmpty => messages == 0 && changes == 0 && !hasDraft;
}

/// The chats that a workplace device may have. The others are neither fetched
/// nor stored there, and stay as they are for all other devices.
abstract interface class KeptChats {
  /// How long messages stay. Chosen with the profile, so it does not change.
  KeptDays get days;

  /// Nothing that was sent before is here.
  DateTime get oldest;

  /// IDs of the chosen chats. One that was just added can still be missing in
  /// [ChatAccount.chats].
  Set<String> get chosen;
  Stream<Set<String>> get changes;

  /// Asks the server for the names of all chats of the account, which can take
  /// a while. Nothing of it is stored.
  Future<List<ChatName>> available();

  /// Completes when the chat is there. Without a connection it fails, and the
  /// chat is not chosen.
  Future<void> add(String chatId);

  Future<UnsentWork> unsentIn(String chatId);

  /// Deletes everything of a chat here. The user stays in it. Fails with
  /// [AccountFailure.unsentMessages] unless [loseUnsent] if there is something
  /// in [unsentIn].
  Future<void> remove(String chatId, {bool loseUnsent = false});
}
