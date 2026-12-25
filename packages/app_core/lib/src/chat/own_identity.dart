// SPDX-License-Identifier: AGPL-3.0-or-later

enum IdentityState {
  /// The server has not been asked yet.
  unknown,

  /// The account has none. [OwnIdentity.begin] creates one.
  missing,

  /// The account has parts of one: a set-up was interrupted, or the server
  /// withholds something. No recovery key opens it. Only starting again, with
  /// consent, leads out of it.
  incomplete,

  /// The account has one, and this device has not shown that it belongs to it.
  unconfirmed,

  /// The server names another identity than before.
  changed,

  /// This device is confirmed.
  confirmed,
}

/// The copy of the message keys that the server keeps, encrypted.
enum BackupState {
  unknown,
  missing,

  /// The account has the key of a backup that the server does not show.
  /// Replacing it can lose the only way to older messages.
  withheld,

  /// The recovery key of the identity does not open it. Nothing is written to
  /// it.
  foreign,

  /// Its key has not reached this device yet.
  locked,
  restoring,
  active,
}

/// What became of the recovery key that [OwnIdentity.begin] showed last.
enum ShownKey {
  /// Nothing the user does not know already.
  none,

  /// The set-up was interrupted, and only the server can tell.
  undecided,

  /// The set-up was interrupted after this key was stored. It goes on with
  /// [OwnIdentity.confirmWithKey].
  works,

  /// It opens nothing and never will.
  worthless,
}

final class IdentityStatus {
  const IdentityStatus({
    this.state = IdentityState.unknown,
    this.backup = BackupState.unknown,
    this.restoredChats = 0,
    this.chatsToRestore = 0,
    this.takesKey = false,
    this.keepsSecrets = true,
    this.hasSecrets = false,
    this.hasOtherDevices = false,
    this.shownKey = ShownKey.none,
  });

  final IdentityState state;
  final BackupState backup;

  /// How far [BackupState.restoring] is.
  final int restoredChats;
  final int chatsToRestore;

  /// Whether [OwnIdentity.confirmWithKey] can work.
  final bool takesKey;

  /// Whether this device is one that has the secrets of the identity. A
  /// workplace device never gets them, and misses nothing.
  final bool keepsSecrets;

  /// Whether this device can confirm others. Without the secrets it needs the
  /// recovery key once more, or another device that sends them.
  final bool hasSecrets;

  /// Whether another device is signed by the identity that the server names, so
  /// that [OwnIdentity.compareDevice] finds somebody. The comparison itself
  /// proves whose identity that is.
  final bool hasOtherDevices;

  final ShownKey shownKey;

  /// This device is confirmed and can confirm others.
  bool get isComplete => state == IdentityState.confirmed && hasSecrets;

  /// Whether this device is confirmed and still waits for the secrets.
  bool get lacksSecrets =>
      keepsSecrets &&
      state == IdentityState.confirmed &&
      (!hasSecrets || backup == BackupState.locked);

  /// Whether the account keeps no secrets for a recovery key. This device then
  /// cannot get them, until another app sets that up.
  bool get lacksRecovery =>
      keepsSecrets &&
      state == IdentityState.confirmed &&
      !hasSecrets &&
      !takesKey;

  IdentityStatus copyWith({
    BackupState? backup,
    int restoredChats = 0,
    int chatsToRestore = 0,
    ShownKey? shownKey,
  }) => IdentityStatus(
    state: state,
    backup: backup ?? this.backup,
    restoredChats: restoredChats,
    chatsToRestore: chatsToRestore,
    takesKey: takesKey,
    keepsSecrets: keepsSecrets,
    hasSecrets: hasSecrets,
    hasOtherDevices: hasOtherDevices,
    shownKey: shownKey ?? this.shownKey,
  );

  @override
  bool operator ==(Object other) =>
      other is IdentityStatus &&
      other.state == state &&
      other.backup == backup &&
      other.restoredChats == restoredChats &&
      other.chatsToRestore == chatsToRestore &&
      other.takesKey == takesKey &&
      other.keepsSecrets == keepsSecrets &&
      other.hasSecrets == hasSecrets &&
      other.hasOtherDevices == hasOtherDevices &&
      other.shownKey == shownKey;

  @override
  int get hashCode => Object.hash(
    state,
    backup,
    restoredChats,
    chatsToRestore,
    takesKey,
    keepsSecrets,
    hasSecrets,
    hasOtherDevices,
    shownKey,
  );
}

/// The server wants to know that the user means it.
final class ApprovalRequest {
  const ApprovalRequest({
    this.page,
    this.isLasting = false,
    this.happensThere = false,
    this.isRepeated = false,
  });

  /// A page to approve it on. The server chose it, so its address is shown
  /// before it is opened. Null if the password is asked for.
  final Uri? page;

  /// Whether an approval on [page] still counts for a set-up begun soon after.
  /// Otherwise it belongs to this one alone.
  final bool isLasting;

  /// Whether the change itself is made on [page], and not here afterwards.
  final bool happensThere;

  /// Whether the last answer was not accepted.
  final bool isRepeated;
}

/// Returns the password, or for a page any text once the user is done there.
/// Null if the user does not want to.
typedef Approve = Future<String?> Function(ApprovalRequest request);

/// An identity about to be created. Nothing of the account has changed yet.
abstract interface class IdentitySetup {
  /// Opens the identity on other devices. Not kept anywhere once this [isOver].
  String get recoveryKey;

  /// Whether nothing more can be done with it. After a [finish] that failed,
  /// [IdentityStatus.shownKey] then tells what the recovery key is worth.
  bool get isOver;

  /// Creates it, once the user has typed back what they [written] down. Fails
  /// with `wrongRecoveryKey`, or offline, before anything happens. Then it can
  /// be tried again.
  Future<void> finish(String written, {required Approve approve});

  void cancel();
}

enum ComparisonState {
  /// Somebody asks for it, see [IdentityComparison.accept].
  asked,
  waiting,

  /// Both sides show the same, if nobody is between them.
  comparing,

  /// Compared here, the other side has not answered yet.
  checking,
  confirmed,

  /// Ended without a result, by either side or after ten minutes.
  cancelled,

  /// The keys are not those that both sides saw.
  mismatch,
}

/// One of the 64 pictures of a comparison. The app names it by its [index].
typedef ComparisonPicture = ({int index, String symbol});

/// Two people or two devices compare what they see.
abstract interface class IdentityComparison {
  String get userId;

  /// Whether it is about another device of the user.
  bool get isOwnDevice;

  /// Of the other side, null while no device has answered.
  String? get deviceId;

  /// Chosen by whoever signed it in. Empty if it has none or is not known yet.
  String get deviceName;

  ComparisonState get state;

  /// Ends with the comparison.
  Stream<ComparisonState> get states;

  /// Seven of them while [ComparisonState.comparing], or none if the other side
  /// can only compare [numbers].
  List<ComparisonPicture> get pictures;
  List<int> get numbers;

  /// Whether the user has to say whose device it is. Only after
  /// [ComparisonState.confirmed], and only where the secrets are.
  bool get asksOwner;

  /// Answers it once. Without an answer the device gets nothing but new
  /// messages, as with `isMine: false`. Fails with `wrongState` after a lock;
  /// from then on [OwnIdentity.setOwner] answers.
  Future<void> setOwner({required bool isMine});

  Future<void> accept();

  /// The user says whether both sides show the same.
  Future<void> answer({required bool isSame});

  Future<void> cancel();
}

/// Whom the other person in a chat is known as.
final class PersonIdentity {
  const PersonIdentity({
    required this.userId,
    required this.key,
    required this.isCompared,
  });

  final String userId;

  /// The public key to compare. Null while they have none, or while a new one
  /// is not accepted.
  final String? key;

  /// Whether the user has compared this key once, on any device.
  final bool isCompared;
}

/// A signed-in device of the user.
final class OwnDevice {
  const OwnDevice({
    required this.id,
    required this.name,
    required this.lastUse,
    required this.isThis,
    required this.isConfirmed,
    required this.canCompare,
    this.isFull = false,
    this.asksOwner = false,
  });

  final String id;

  /// Chosen by whoever signed it in. Empty if it has none.
  final String name;
  final DateTime? lastUse;
  final bool isThis;
  final bool isConfirmed;

  /// Whether it has keys to compare.
  final bool canCompare;

  /// Whether this device gives it secrets and older messages. A comparison is
  /// not enough: the user has said that it is theirs, or it has shown that it
  /// has the secrets already.
  final bool isFull;

  /// Whether it was compared here without being [isFull], so that
  /// [OwnIdentity.setOwner] can still make it so.
  final bool asksOwner;
}

/// The Matrix identity of the user, which signs their devices. An existing one
/// is replaced only by [begin] with `replace`.
abstract interface class OwnIdentity {
  IdentityStatus get status;
  Stream<IdentityStatus> get statuses;

  /// Asks the server again.
  Future<void> refresh();

  /// Prepares a new identity. Fails with `identityExists` if the account has
  /// any part of one, unless [replace]. That is what the user agreed to: other
  /// devices and people have to confirm it again, and messages whose keys are
  /// not on this device can never be read again.
  Future<IdentitySetup> begin({bool replace = false});

  /// The user knows by now that the key is [ShownKey.worthless].
  Future<void> forgetShownKey();

  /// Confirms this device with the recovery key or passphrase of the account.
  Future<void> confirmWithKey(String keyOrPassphrase);

  /// Replaces a backup that is missing, withheld or foreign by an own one.
  Future<void> renewBackup(String keyOrPassphrase);

  /// Comparisons that others ask for.
  Stream<IdentityComparison> get requests;

  /// Compares with another device of the user: with [deviceId] or, without it,
  /// with any confirmed one.
  Future<IdentityComparison> compareDevice([String? deviceId]);

  /// The other person in an encrypted chat of two. Null in any other chat.
  PersonIdentity? personIn(String chatId);

  /// Compares with [personIn]. Fails with `identityChanged` until their new
  /// identity is accepted.
  Future<IdentityComparison> comparePerson(String chatId);

  /// This one first, then by last use.
  Future<List<OwnDevice>> devices();

  /// The user says whose device [id] is. With [isMine] it gets the secrets and
  /// older messages whenever it asks; it has to be compared here for that.
  /// Without, it gets none of them from now on, but keeps what it has.
  Future<void> setOwner(String id, {required bool isMine});

  Future<void> signOutDevice(String id, {required Approve approve});
}
