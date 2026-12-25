// SPDX-License-Identifier: AGPL-3.0-or-later
import 'bridge_text.dart';
import 'connector.dart';
import 'fail_reason.dart';
import 'sign_in.dart';
import 'web_page.dart';

/// What a message of a bot means.
sealed class BotReply {
  const BotReply();
}

/// It asks for one value.
final class AskReply extends BotReply {
  const AskReply({
    required this.name,
    required this.kind,
    this.hint,
    this.options = const [],
    this.skipWord,
  });

  final BridgeText name;
  final FieldKind kind;
  final BridgeText? hint;
  final List<FieldOption> options;

  /// The entry that leaves the field empty, if it may stay empty.
  final String? skipWord;
}

/// It shows something for another device.
final class ShowReply extends BotReply {
  const ShowReply(this.kind, this.data);

  final ShowKind kind;
  final Secret data;
}

/// It wants values from a page that the profile knows. The page comes from the
/// profile, not from the message.
final class WebReply extends BotReply {
  const WebReply(this.page);

  final WebPage page;
}

/// It says that something has worked. Only a claim: a sign-in is over when the
/// list of accounts says so.
final class DoneReply extends BotReply {
  const DoneReply({
    required this.isOwn,
    this.id,
    this.name,
    this.user,
    this.room,
    this.version,
    this.remark,
  });

  /// Whether the sentence belongs to the action that was asked for. Otherwise
  /// it is a general one, such as a sign-in that succeeds late, and says
  /// nothing about that action.
  final bool isOwn;
  final String? id;
  final BridgeText? name;

  /// The Matrix ID of the person it is about.
  final String? user;

  /// The ID of the chat it is about.
  final String? room;
  final BotVersion? version;

  /// What did not work although the rest did, such as people who could not be
  /// added to a new group.
  final BridgeText? remark;
}

/// The program that answers, and its version.
final class BotVersion {
  const BotVersion(this.program, this.version);

  final String program;
  final String version;
}

/// It says that something has failed and is over.
final class FailedReply extends BotReply {
  const FailedReply(this.reason, this.text);

  final FailReason reason;
  final BridgeText text;
}

/// It refuses the last answer and goes on asking.
final class RetryReply extends BotReply {
  const RetryReply(this.reason, this.text);

  final FailReason reason;
  final BridgeText text;
}

final class BotItem {
  const BotItem({
    required this.id,
    required this.name,
    this.state,
    this.user,
    this.room,
  });

  final String id;
  final BridgeText name;

  /// The word of the bot. For accounts, the profile translates it.
  final String? state;
  final String? user;
  final String? room;
}

/// A list of accounts, ways to sign in, people or communities.
final class ItemsReply extends BotReply {
  const ItemsReply(this.items, {required this.isComplete});

  final List<BotItem> items;

  /// False if a line could not be read. Then the list proves that something is
  /// there, never that something is missing.
  final bool isComplete;
}

/// An instruction or a remark that changes nothing.
final class NoteReply extends BotReply {
  const NoteReply(this.text);

  final BridgeText text;
}

/// It says something about itself that no user has to read, such as where a
/// command needs its prefix.
final class AsideReply extends BotReply {
  const AsideReply(this.text);

  final BridgeText text;
}

/// It wants something that a chat cannot carry, such as a passkey.
final class UnsupportedReply extends BotReply {
  const UnsupportedReply(this.text);

  final BridgeText text;
}

/// An account has changed its state, unasked.
final class AccountReply extends BotReply {
  const AccountReply(this.login, this.text);

  final BridgeLogin login;
  final BridgeText? text;
}

enum NotUnderstood {
  /// No sentence of the profile fits.
  unknown,

  /// Not a text or a picture, too long, or its profile takes too much time.
  unreadable,

  /// It leads to a page that the profile does not list.
  pageRefused,

  /// The sentence fits, but what it holds cannot be right.
  badContent,
}

/// Never a success, whatever the text says.
final class NotUnderstoodReply extends BotReply {
  const NotUnderstoodReply(this.why, [this.text]);

  final NotUnderstood why;
  final BridgeText? text;
}
