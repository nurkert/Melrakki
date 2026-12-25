// SPDX-License-Identifier: AGPL-3.0-or-later
import 'bridge_text.dart';
import 'fail_reason.dart';
import 'sign_in.dart';

/// Open on purpose: a service nobody has heard of works without an update.
extension type const ServiceId(String value) {}

/// Random, made by the app, never derived from a bot, an address or a service.
extension type const BridgeId(String value) {}

/// What the bridge calls an account at the service.
extension type const LoginId(String value) {}

/// A bridge that the user has confirmed.
final class ConfirmedBridge {
  const ConfirmedBridge({
    required this.id,
    required this.account,
    required this.bot,
    required this.service,
    required this.confirmedAt,
  });

  final BridgeId id;

  /// The Matrix account through which it was confirmed.
  final String account;

  /// The full Matrix ID. Every message is checked against it.
  final String bot;
  final ServiceId service;
  final DateTime confirmedAt;
}

/// Where an entry of the user lies until it is deleted. A fact about the way
/// to the bridge, shown to the user, not a setting.
enum SecretTrail {
  /// Goes straight to the bridge.
  none,

  /// Lies in an encrypted chat until bot and app have deleted it.
  encryptedChat,

  /// Lies readable on the homeserver until then. Needs consent.
  readableChat,
}

/// What a bridge can do beyond signing in. Strings, so that a bridge can be
/// ahead of the app: unknown ones are ignored.
abstract final class BridgeAbility {
  static const contacts = 'contacts';
  static const search = 'search';
  static const resolveIdentifier = 'resolveIdentifier';
  static const createDm = 'createDm';
  static const createGroup = 'createGroup';
  static const joinByLink = 'joinByLink';
  static const communities = 'communities';
}

/// What this bridge offers this user right now. What is missing here is not
/// shown.
final class BridgeAbilities {
  const BridgeAbilities({
    required this.signInMethods,
    this.actions = const {},
    this.accountNeeded = const {},
  });

  final List<SignInMethod> signInMethods;
  final Set<String> actions;

  /// Actions for which the account has to be named.
  final Set<String> accountNeeded;
}

/// Chooses picture and wording; [other] falls back to the text of the bridge.
enum SignInKind { qr, phone, password, web, token, other }

final class SignInMethod {
  const SignInMethod({
    required this.id,
    required this.kind,
    this.isRecommended = false,
    this.isForExperts = false,
    this.text,
  });

  /// Goes back to the bridge unchanged and means nothing to the app.
  final String id;
  final SignInKind kind;
  final bool isRecommended;
  final bool isForExperts;
  final BridgeText? text;
}

enum LoginState {
  connecting,
  importing,
  connected,
  interrupted,
  signInAgain,
  signedOut,
  unknown,
}

/// An account at a service to which the bridge is signed in.
final class BridgeLogin {
  const BridgeLogin({
    required this.id,
    required this.name,
    required this.state,
  });

  final LoginId id;
  final BridgeText name;
  final LoginState state;
}

final class BridgeStatus {
  const BridgeStatus({
    required this.isReachable,
    required this.logins,
    required this.asOf,
    this.managementChat,
  });

  final bool isReachable;
  final List<BridgeLogin> logins;

  /// Says how old this is where the bridge has to be asked.
  final DateTime asOf;

  /// The chat with the bot, hidden in the list of chats. Null without one.
  final String? managementChat;
}

/// One way of talking to one confirmed bridge. No screen knows which.
abstract interface class BridgeConnector {
  ConfirmedBridge get bridge;
  SecretTrail get secretTrail;

  /// The last value first, then every change.
  Stream<BridgeStatus> get status;
  Future<BridgeAbilities> abilities();

  /// With [renew] an account signs in again and keeps its chats. If a sign-in
  /// from elsewhere is open, this one fails with [FailReason.busy]; with
  /// [takeOver], to which the user has agreed, it ends that one first.
  Future<SignIn> signIn(
    SignInMethod method, {
    LoginId? renew,
    bool takeOver = false,
  });
  Future<void> signOut(LoginId login);

  /// Null where the bridge has no such part.
  PeopleSearch? get people;
  GroupCreation? get groups;
  LinkJoining? get links;
  Communities? get communities;
  Future<void> close();
}

/// Somebody at the service.
final class BridgePerson {
  const BridgePerson({
    required this.id,
    required this.name,
    this.user,
    this.chat,
  });

  /// What the bridge calls this person.
  final String id;
  final BridgeText name;

  /// The Matrix ID that stands for this person, if there is one.
  final String? user;

  /// The chat with this person, if there is one already.
  final String? chat;
}

/// What of it works stands in [BridgeAbilities.actions]. The rest fails with
/// [FailReason.notSupported].
abstract interface class PeopleSearch {
  Future<List<BridgePerson>> contacts(LoginId login);
  Future<List<BridgePerson>> search(LoginId login, String query);

  /// Null if the service does not know [identifier].
  Future<BridgePerson?> resolve(LoginId login, String identifier);

  /// The ID of the chat, which may exist already.
  Future<String> startChat(LoginId login, String person);
}

enum GroupName { none, optional, required }

/// What a service asks of a new group.
final class GroupNeeds {
  const GroupNeeds({
    this.minPeople = 1,
    this.name = GroupName.optional,
    this.maxName,
  });

  /// Without oneself.
  final int minPeople;
  final GroupName name;
  final int? maxName;
}

abstract interface class GroupCreation {
  GroupNeeds get needs;

  /// The ID of the chat. [people] are Matrix IDs of this bridge.
  Future<String> create(LoginId login, List<String> people, {String? name});
}

abstract interface class LinkJoining {
  bool accepts(String link);

  /// Null if the bridge cannot look before joining.
  Future<BridgeText?> preview(LoginId login, String link);
  Future<void> join(LoginId login, String link);
}

final class BridgeCommunity {
  const BridgeCommunity({
    required this.id,
    required this.name,
    required this.isConnected,
  });

  final String id;
  final BridgeText name;
  final bool isConnected;
}

abstract interface class Communities {
  Future<List<BridgeCommunity>> list(LoginId login);
  Future<void> connect(LoginId login, String community);
  Future<void> disconnect(LoginId login, String community);
}

/// Why an action of a bridge came to nothing.
final class BridgeFailure implements Exception {
  const BridgeFailure(this.reason, [this.text]);

  final FailReason reason;
  final BridgeText? text;

  @override
  String toString() => 'BridgeFailure(${reason.name})';
}
