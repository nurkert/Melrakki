// SPDX-License-Identifier: AGPL-3.0-or-later
import 'connector.dart';
import 'fail_reason.dart';
import 'safe_pattern.dart';
import 'sign_in.dart';
import 'web_page.dart';

/// What a reply means.
enum ReplyKind {
  done,
  fail,
  retry,
  ask,
  qr,
  code,
  emoji,
  web,
  items,
  note,
  aside,
  unsupported,
}

/// One kind of sentence of a bot and what it means.
final class ReplyRule {
  const ReplyRule({
    required this.when,
    required this.then,
    this.isImage = false,
    this.each,
    this.reason,
    this.state,
  });

  /// Has to describe the whole message.
  final SafePattern when;
  final ReplyKind then;

  /// Whether it is about a picture instead of a text.
  final bool isImage;

  /// Describes one line of a list, or one of the options of a question.
  final SafePattern? each;
  final FailReason? reason;

  /// The state of listed accounts, where the bot does not name one.
  final String? state;
}

enum ParamKind {
  account,
  flow,
  id,
  phone,
  username,
  person,
  link,
  text,
  secret,
}

/// What names a person at a service.
enum PersonKind { phone, username, link, id }

/// A gap in a command.
final class CommandParam {
  const CommandParam({
    required this.kind,
    this.pattern,
    this.accepts = const {},
    this.web,
  });

  final ParamKind kind;
  final SafePattern? pattern;

  /// For a person: what the service can look for.
  final Set<PersonKind> accepts;

  /// The page of the profile that yields this value before the command is sent.
  final String? web;
}

enum CommandPlace {
  /// The chat with the bot.
  bot,

  /// A new room with the people in it, which becomes the chat of the group.
  newRoom,
}

/// A command and the answers that belong to it alone.
final class BotAction {
  const BotAction({
    required this.name,
    required this.send,
    this.place = CommandPlace.bot,
    this.params = const {},
    this.timeout = const Duration(seconds: 30),
    this.replies = const [],
    this.group,
  });

  final String name;

  /// The command, with `{name}` for each of [params].
  final String send;
  final CommandPlace place;
  final Map<String, CommandParam> params;
  final Duration timeout;
  final List<ReplyRule> replies;

  /// For creating a group: what the service asks of it.
  final GroupNeeds? group;
}

/// A way to sign in that the profile knows more about than the bot tells.
final class BotLogin {
  const BotLogin({
    required this.flow,
    required this.kind,
    this.isRecommended = false,
    this.isForExperts = false,
    this.action,
  });

  /// What the bot calls this way.
  final String flow;
  final SignInKind kind;
  final bool isRecommended;
  final bool isForExperts;

  /// Its own command. Null where the general one fits.
  final BotAction? action;
}

/// By what a bot of this kind can be recognised. Hints, never a proof.
final class BotSigns {
  const BotSigns({
    this.bots = const {},
    this.protocols = const {},
    this.programs = const {},
    this.called = const {},
    this.welcome,
    this.ghosts,
  });

  /// Usual names of the bot on a server, without `@` and server.
  final Set<String> bots;

  /// How the bridge names its service in the rooms it makes.
  final Set<String> protocols;

  /// How the program names itself when asked for its version.
  final Set<String> programs;

  /// How the greeting names the service.
  final Set<String> called;

  /// Describes the whole greeting; its part `service` names the service.
  final SafePattern? welcome;

  /// Describes the names of the users that stand for people of the service.
  final SafePattern? ghosts;
}

enum RiskLevel { low, normal, raised, high }

/// All that is known about one kind of bot. Data from a file, no code.
final class BotProfile {
  const BotProfile({
    required this.id,
    required this.service,
    required this.serviceName,
    required this.signs,
    required this.prefix,
    required this.prefixPattern,
    required this.reserved,
    required this.logins,
    required this.actions,
    required this.replies,
    required this.fields,
    required this.states,
    required this.web,
    required this.risk,
    this.isAdded = false,
  });

  final String id;

  /// Null for a profile that fits several services.
  final ServiceId? service;
  final String? serviceName;
  final BotSigns signs;

  /// The usual word in front of every command.
  final String prefix;

  /// Finds the actual one in the help of the bot, as its part `prefix`.
  final SafePattern? prefixPattern;

  /// First words, in lower case, that the bot takes as a command even while it
  /// waits for an answer.
  final Set<String> reserved;
  final List<BotLogin> logins;
  final Map<String, BotAction> actions;

  /// Tried in this order after those of the action; the first that fits counts.
  final List<ReplyRule> replies;
  final Map<String, FieldKind> fields;
  final Map<String, LoginState> states;
  final Map<String, WebPage> web;
  final RiskLevel risk;

  /// Whether the user added it. It can name any service, also one of the app,
  /// so whoever offers it has to say that it did not come with the app.
  final bool isAdded;

  /// What this bot offers beyond signing in.
  Set<String> get abilities => _abilities.intersection({...actions.keys});

  static const _abilities = {
    BridgeAbility.search,
    BridgeAbility.resolveIdentifier,
    BridgeAbility.createDm,
    BridgeAbility.createGroup,
    BridgeAbility.joinByLink,
    BridgeAbility.communities,
  };

  LoginState stateOf(String? word) => states[word] ?? LoginState.unknown;

  /// The word in front of commands that [help] of the bot names, or null.
  String? prefixIn(String help) {
    final found = prefixPattern?.read(help)?['prefix'];
    return found != null && isPrefix(found) ? found : null;
  }

  /// Whether [localpart] is the name of a user that stands for somebody.
  bool isGhost(String localpart) => signs.ghosts?.matches(localpart) ?? false;
}

final _prefix = RegExp(r'^[!-~]{1,24}$');

bool isPrefix(String text) => _prefix.hasMatch(text);
