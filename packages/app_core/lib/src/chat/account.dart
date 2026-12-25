// SPDX-License-Identifier: AGPL-3.0-or-later
import '../lanes/lane.dart';
import '../notices/news.dart';
import '../search/message_search.dart';
import 'browser_sign_in.dart';
import 'chat.dart';
import 'chat_settings.dart';
import 'directory.dart';
import 'draft.dart';
import 'kept_chats.dart';
import 'own_identity.dart';
import 'timeline.dart';

enum SignInMethod { password, browser }

/// A server that answered, and the ways to sign in that it offers.
final class ServerInfo {
  ServerInfo(this.address, Set<SignInMethod> methods, {this.usesOAuth = false})
    : methods = Set.unmodifiable(methods);

  final Uri address;
  final Set<SignInMethod> methods;

  /// Whether [SignInMethod.browser] is the way with a proof of who asked, and
  /// not the older one. A sign-in never falls back from it.
  final bool usesOAuth;
}

/// Who is signed in, and where.
final class AccountIdentity {
  const AccountIdentity({required this.userId, required this.server});

  final String userId;
  final Uri server;
}

enum AccountState {
  signedOut,

  /// Signed in, not in step with the server yet.
  connecting,
  online,
  offline,

  /// The server wants the user to sign in again, with the password or in the
  /// browser. Nothing is lost.
  passwordNeeded,

  /// The server ended the session. Keys are gone and the messages hidden;
  /// they are deleted by [ChatAccount.deleteEndedData] or after seven days. On
  /// a workplace device they are gone already.
  ended,
}

enum AccountFailure {
  invalidServer,

  /// Plain HTTP or a certificate that does not hold.
  insecureConnection,
  unreachable,
  wrongCredentials,
  tooManyAttempts,

  /// The encryption library is missing. Nothing is sent without it.
  encryptionUnavailable,

  /// Stored data could not be opened. It was left as it is.
  startFailed,

  /// The clock of a workplace device has gone ahead by so much that it is taken
  /// for wrong, and the server could not be asked. Nothing was deleted.
  clockDoubtful,

  /// Signing out now would lose messages that nobody else can open again.
  keysNotBackedUp,

  /// Something in the chat was not sent, see [KeptChats.remove].
  unsentMessages,

  /// Somebody in the chat has a new identity that is not confirmed yet.
  identityChanged,

  /// Not possible in the current [AccountState].
  wrongState,

  /// Not the recovery key or passphrase of this account.
  wrongRecoveryKey,

  /// The key is right, but the server names an identity it does not belong to.
  identityMismatch,

  /// The account has an identity by now, perhaps from another device.
  identityExists,

  /// The user did not approve it.
  cancelled,

  /// The answer of the browser came too late, or belongs to nothing here.
  signInExpired,
  refused,
  unexpected,
}

/// More about [AccountFailure.refused], where it is known.
enum RefusalReason {
  /// No such person, chat or address, or nobody who knows it answered.
  notFound,

  /// The user may not do this. Joining: not without an invitation, or banned.
  notAllowed,

  /// Something entered cannot be an ID, an address or a name.
  invalidInput,
  tooLong,

  /// The time that was chosen for it is over.
  timePassed,
  addressTaken,

  /// The server left out the encryption of a new chat. It exists, and nothing
  /// is sent there.
  notEncrypted,

  /// The server or this version cannot do it.
  notSupported,
}

/// Carries no text of the cause, which could contain messages or tokens.
final class AccountException implements Exception {
  const AccountException(this.failure, [this.reason]);

  const AccountException.refused(RefusalReason this.reason)
    : failure = AccountFailure.refused;

  final AccountFailure failure;
  final RefusalReason? reason;

  @override
  String toString() =>
      'AccountException(${[failure.name, ?reason?.name].join(', ')})';
}

/// One account for chats. Its methods throw only [AccountException].
abstract interface class ChatAccount {
  AccountState get state;
  Stream<AccountState> get states;

  /// Null while signed out.
  AccountIdentity? get identity;

  /// The public key of the own identity, which others compare. Null without
  /// one, or while this device is not confirmed.
  String? get identityKey;

  OwnIdentity get ownIdentity;

  /// Which chats this device may have. Null on a device of the user's own,
  /// which has all of them.
  KeptChats? get keptChats;

  /// Newest activity first.
  List<Chat> get chats;
  Stream<List<Chat>> get chatUpdates;

  /// What comes from the server, for notices.
  Stream<AccountNews> get news;

  /// Finds the server for a name such as `example.org` or an address.
  Future<ServerInfo> findServer(String name);

  Future<void> signIn(
    ServerInfo server, {
    required String user,
    required String password,
    required String deviceName,
  });

  /// How the session can be continued in [AccountState.passwordNeeded].
  Future<ServerInfo> ownServer();

  /// Continues the session in [AccountState.passwordNeeded].
  Future<void> continueSession(String password);

  /// Begins a sign-in on a page of [server], which leads back to [returnTo].
  /// While somebody is signed in it continues their session, and [server] has
  /// to be the own one. It takes the place of an earlier one.
  Future<BrowserSignIn> beginInBrowser(
    ServerInfo server, {
    required Uri returnTo,
    required AppIntroduction app,
  });

  /// The one that waits for its answer, also after a restart.
  BrowserSignIn? get browserSignIn;

  /// Signs in with the address that the page led back to. It works once,
  /// whatever comes of it.
  Future<void> finishInBrowser(Uri answer);

  Future<void> cancelInBrowser();

  /// Whether the server has a page for devices, password and identity, however
  /// this session was begun.
  bool get hasAccountPage;

  /// The address of that page, as the server names it now.
  Future<Uri> accountPage();

  /// Ends the session on the server, then deletes everything of this account
  /// here. Fails with [AccountFailure.keysNotBackedUp] unless [loseKeys].
  Future<void> signOut({bool loseKeys = false});

  /// Deletes what is left in [AccountState.ended].
  Future<void> deleteEndedData();

  /// Creates an encrypted chat and returns its ID. With one person and no
  /// [name] it is a direct chat. With a slow connection the ID can come before
  /// the chat is in [chats].
  Future<String> createChat(List<String> userIds, {String? name});

  Future<ChatTimeline> openTimeline(String chatId);

  /// Finds messages that are on this device.
  MessageSearch get search;

  /// Finds people and chats, and holds the invitations.
  ChatDirectory get directory;

  Future<ChatSettings> openSettings(String chatId);

  /// Leaves a chat for good and deletes it here and from the server's list.
  /// Its open timelines and settings close. Others keep what was written.
  Future<void> leave(String chatId);

  /// About which messages of a chat the user is told, on all devices. The
  /// server knows it. Needs a connection.
  Future<void> setNotices(String chatId, ChatNotices notices);

  /// IDs of the people of whom nothing is shown.
  Set<String> get ignoredPeople;
  Stream<Set<String>> get ignoredUpdates;

  /// Hides the messages and invitations of a person on all devices. They are
  /// not told, but the server knows it. The chats with them stay. Needs a
  /// connection.
  Future<void> ignore(String userId);

  /// Shows a person again, also what they wrote in the meantime.
  Future<void> stopIgnoring(String userId);

  /// Marks a chat as read up to [messageId], or all of it. Nothing moves back.
  /// Kept while offline and sent later.
  ///
  /// The own devices always learn it, and so does the server. The others in
  /// the chat are told only with [tellOthers].
  ///
  /// [lanes] takes the place of [messageId] when only some lanes were on
  /// screen: the newest message that was seen of each, by [Message.threadId].
  /// The others stay unread, for the server too. One that knows no lanes is told
  /// nothing until all of them are read together. Fails if a message stands in
  /// another lane than it is named for, and then nothing is read.
  Future<void> markRead(
    String chatId, {
    String? messageId,
    Map<String?, String>? lanes,
    required bool tellOthers,
  });

  /// Marks a chat as unread for the own devices. [markRead] ends it.
  Future<void> markUnread(String chatId);

  /// What was written into a chat and not sent. It never leaves this device.
  /// Null in [AccountState.ended], where nobody writes any more.
  Draft? draftOf(String chatId);

  /// All drafts by their chats. Still there in [AccountState.ended], so that
  /// nobody loses a text.
  Map<String, Draft> get drafts;

  /// Holds at once and completes once it is stored, a moment later. Null or an
  /// empty draft deletes it. Can be called for every letter. What [isUrgent] is
  /// stored without the pause.
  Future<void> saveDraft(String chatId, Draft? draft, {bool isUrgent = false});

  /// The chats whose draft was changed by something else than [saveDraft], such
  /// as leaving the chat. If others remove the user, the draft stays.
  Stream<String> get draftChanges;

  /// Takes over the [drafts] that an earlier version of the app kept elsewhere.
  /// Once this has completed, they are stored and can be deleted there. It
  /// works only once: later calls change nothing, because what is here is newer
  /// then.
  Future<void> moveDrafts(Map<String, Draft> drafts);

  /// What this device remembers of the lanes of a chat: their columns and which
  /// the user has finished. Leaving the chat deletes it.
  Future<List<LaneNote>> laneNotes(String chatId);
  Future<void> saveLaneNote(String chatId, LaneNote note);

  /// Accepts the new [identity] of a person, as named by [RecipientIssue]. The
  /// own one needs a proof, see [ownIdentity].
  Future<void> confirmIdentity(String userId, String identity);

  /// Closes the databases. Unsent messages are sent after the next start. A
  /// sign-in that is still running ends without a session.
  Future<void> close();
}
