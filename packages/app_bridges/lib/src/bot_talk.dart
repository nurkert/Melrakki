// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'bot_command.dart';
import 'bot_profile.dart';
import 'bot_reply.dart';
import 'bot_room.dart';
import 'bot_sign_in.dart';
import 'bridge_text.dart';
import 'connector.dart';
import 'entry.dart';
import 'fail_reason.dart';
import 'reply_reader.dart';
import 'secret_sweep.dart';
import 'sign_in.dart';

/// The accounts that a bot has listed.
final class AccountList {
  const AccountList(this.logins, {required this.isComplete});

  final List<BridgeLogin> logins;

  /// See [ItemsReply.isComplete].
  final bool isComplete;

  BridgeLogin? operator [](LoginId id) {
    for (final login in logins) {
      if (login.id == id) return login;
    }
    return null;
  }
}

/// The talk with one bot. Bots answer without saying to what, so there is one
/// command at a time, and an answer that never came is waited for before the
/// same is asked again.
final class BotTalk {
  /// [bot] is the full Matrix ID. [looksLikeOwnKey] recognises the recovery
  /// keys of the app and of the Matrix account. [prefix] is the one that was
  /// learned earlier.
  BotTalk({
    required this.profile,
    required this.room,
    required String bot,
    required this.looksLikeOwnKey,
    String? prefix,
    DateTime Function()? now,
  }) : _prefix = prefix ?? profile.prefix,
       now = now ?? DateTime.now,
       _server = bot.substring(bot.indexOf(':') + 1) {
    _events = room.events.listen(
      _onEvent,
      onDone: _onEnd,
      // It must not happen. Whatever was lost with it could be missed now.
      onError: (Object _) => close().ignore(),
    );
  }

  final BotProfile profile;
  final BotRoom room;
  final bool Function(String entry) looksLikeOwnKey;
  final DateTime Function() now;
  final String _server;
  late final _reader = ReplyReader(
    profile,
    server: _server,
    clean: _sweep.clean,
  );
  late final StreamSubscription<BotRoomEvent> _events;
  final _hints = StreamController<BridgeLogin?>.broadcast();

  /// How long to wait for the rest after something that nobody understood.
  static const grace = Duration(seconds: 3);

  /// How long a chat may take to send a message.
  static const sendLimit = Duration(seconds: 30);

  /// How long something can still come of a sign-in that was cancelled.
  static const settleTime = Duration(seconds: 2);

  /// How long an answer is expected that did not come in time.
  static const lateLimit = Duration(minutes: 2);

  /// How long a bot can still repeat an entry after a sign-in.
  static const _echoLimit = Duration(minutes: 5);

  /// How long a sign-in can stay open that nobody could end: as long as a code
  /// is valid.
  static const _openLimit = Duration(minutes: 11);

  static const _maxSeen = 2000;

  String _prefix;

  /// The word in front of every command, as far as it is known.
  String get prefix => _prefix;

  BotVersion? _version;
  BotVersion? get version => _version;
  Set<String> _commands = const {};

  /// Something may have changed about the accounts: the new state of one, or
  /// null if the list has to be asked for. A bot can be wrong or late, so this
  /// is no proof.
  Stream<BridgeLogin?> get hints => _hints.stream;

  /// What the chat could not delete, for telling the user.
  Stream<Leftovers> get leftovers => room.leftovers;

  final _seen = <String>{};
  final _late = <String, _Late>{};
  Future<void> _turn = Future.value();
  _Exchange? _exchange;
  BotSignIn? _signIn;
  bool _isClosed = false;

  /// Whether a sign-in of this talk may still be open at the bot.
  bool _mayBeOpen = false;

  /// When that ends at the latest. Timers stand still while a phone sleeps.
  DateTime? _openUntil;

  /// Whether codes in the chat can be those of a sign-in of this talk.
  bool _isOurs = false;

  /// The codes of earlier sign-ins of this talk, which the bot can still renew.
  final _oldCodes = <String>{};

  /// The commands of those sign-ins. Some bots show codes in words of their
  /// own, which stand only there.
  final _begun = <BotAction>{};

  /// The IDs of the lines of this talk, as far as the server has named them,
  /// and whether it has kept one to itself since the chat is guarded.
  final _ownIds = <String>{};
  bool _hasUnnamed = false;
  late final _sweep = SecretSweep(room);
  Timer? _forget;

  /// What the bot said while a message was on its way: only then it is clear
  /// what it can be an answer to.
  List<BotRoomEvent>? _held;
  var _sent = Completer<void>();

  // Commands

  /// Finds out prefix, version and commands. Starts nothing.
  Future<void> learn() async {
    try {
      await _run('help', pick: _readHelp);
    } on BridgeFailure catch (failure) {
      final isPrefixWrong =
          failure.reason == FailReason.unknownCommand ||
          failure.reason == FailReason.noAnswer;
      if (!isPrefixWrong) rethrow;
      // Without a prefix it works in one chat of each user.
      _late['help']?.end();
      await _run('help', pick: _readHelp, withPrefix: false);
    }
    if (!profile.actions.containsKey('version')) return;
    _version = await _run('version', pick: (reply, _) => _own(reply)?.version);
  }

  /// The commands stand in bold at the start of their lines.
  static final _command = RegExp(r'^\*\*([^\s*]+)\*\*', multiLine: true);

  bool? _readHelp(BotReply reply, String body) {
    if (reply is NotUnderstoodReply || profile.prefixIn(body) == null) {
      return null;
    }
    if (profile.signs.welcome?.matches(body) ?? false) return null;
    _commands = {
      for (final match in _command.allMatches(body)) match[1]!.toLowerCase(),
    };
    return true;
  }

  /// The accounts to which the bridge is signed in.
  Future<AccountList> accounts() => _run('accounts', pick: _readAccounts);

  AccountList? _readAccounts(BotReply reply, String _) => switch (reply) {
    ItemsReply(:final items, :final isComplete) => AccountList([
      for (final item in items)
        BridgeLogin(
          id: LoginId(item.id),
          name: item.name,
          state: profile.stateOf(item.state),
        ),
    ], isComplete: isComplete),
    _ => null,
  };

  /// The ways to sign in that the bot offers, the best one first.
  Future<List<SignInMethod>> signInMethods() async {
    final known = {for (final login in profile.logins) login.flow: login};
    final names = profile.actions.containsKey('flows')
        ? await _run(
            'flows',
            pick: (reply, _) => reply is ItemsReply
                ? {for (final item in reply.items) item.id: item.name}
                : null,
          )
        : {for (final flow in known.keys) flow: null};
    int rank(SignInMethod method) => method.isRecommended
        ? 0
        : method.isForExperts
        ? 2
        : 1;
    final methods = [
      for (final MapEntry(key: flow, value: text) in names.entries)
        SignInMethod(
          id: flow,
          kind: known[flow]?.kind ?? SignInKind.other,
          isRecommended: known[flow]?.isRecommended ?? false,
          isForExperts: known[flow]?.isForExperts ?? false,
          text: text,
        ),
    ];
    return [
      for (var i = 0; i < 3; i++) ...methods.where((way) => rank(way) == i),
    ];
  }

  /// Runs an action of the profile in the chat with the bot. Only an answer
  /// that belongs to this very action counts. Where a person is given as an ID
  /// and the answer names one of the same form, it has to be the same; a phone
  /// number needs its "+", or it is taken for an ID.
  ///
  /// [FailReason.noAnswer] says that it may have happened all the same. After
  /// [FailReason.unreachable] nothing was sent.
  Future<BotReply> run(String action, [Map<String, String> values = const {}]) {
    if (profile.actions[action]?.place == CommandPlace.newRoom) {
      return Future.error(const BridgeFailure(FailReason.notSupported));
    }
    return _run(
      action,
      values: values,
      pick: (reply, _) => reply is ItemsReply ? reply : _own(reply),
    );
  }

  /// Ends the session of [login]. Over when the list of accounts says so.
  Future<void> signOut(LoginId login) async {
    BridgeFailure? failure;
    try {
      final needsAccount = profile.actions['logout']?.params.isNotEmpty;
      await run('logout', {if (needsAccount ?? false) 'account': login.value});
    } on BridgeFailure catch (problem) {
      failure = problem;
    }
    final after = await accounts();
    if (after.isComplete && after[login] == null) return;
    throw failure ?? const BridgeFailure(FailReason.bridgeError);
  }

  /// See [BridgeConnector.signIn]. Needs [learn] before: only then an entry is
  /// refused that begins with a command which only this bot has.
  SignIn signIn(SignInMethod method, {LoginId? renew, bool takeOver = false}) {
    if (_isSigningIn) throw const BridgeFailure(FailReason.busy);
    if (_isClosed) throw const BridgeFailure(FailReason.unreachable);
    _forget?.cancel();
    final started = _signIn = BotSignIn(
      SignInDesk._(this),
      method,
      renew: renew,
      takeOver: takeOver,
    );
    // Commands that wait already come first.
    unawaited(_inTurn(started.run).whenComplete(() => _signInOver(started)));
    return started;
  }

  bool get _isSigningIn => !(_signIn?.isOver ?? true);

  void _signInOver(BotSignIn ended) {
    _hint(null);
    if (_signIn != ended || _isClosed) return;
    _signIn = null;
    _forgetLater();
  }

  /// From now on secrets can stand in the chat.
  void _guard() {
    _forget?.cancel();
    _isOurs = true;
    room.guard();
  }

  void _forgetLater() {
    _forget?.cancel();
    var time = _echoLimit;
    if (_mayBeOpen) {
      // Another try that never reached the bot does not make it longer.
      final rest = (_openUntil ??= now().add(_openLimit)).difference(now());
      if (rest > time) time = rest;
    }
    _forget = Timer(time, () {
      _mayBeOpen = false;
      _oldCodes.clear();
      _begun.clear();
      _hasUnnamed = false;
      _sweep.forget();
      if (_isOurs) room.release();
      _isOurs = false;
    });
  }

  /// Ends everything at once. A guard of the chat stays, see [BotRoom.guard].
  Future<void> close() {
    _onEnd();
    return _events.cancel();
  }

  void _onEnd() {
    if (_isClosed) return;
    _isClosed = true;
    _exchange?.fail(const BridgeFailure(FailReason.unreachable));
    _signIn?.onUnreachable();
    for (final late in [..._late.values]) {
      late.end();
    }
    _forget?.cancel();
    _sweep.forget();
    unawaited(_hints.close());
  }

  static DoneReply? _own(BotReply reply) =>
      reply is DoneReply && reply.isOwn ? reply : null;

  Future<T> _inTurn<T>(Future<T> Function() body) {
    final result = _turn.then((_) => body());
    _turn = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  Future<T> _run<T extends Object>(
    String name, {
    required T? Function(BotReply reply, String body) pick,
    Map<String, String> values = const {},
    bool withPrefix = true,
  }) async {
    if (_isSigningIn) throw const BridgeFailure(FailReason.busy);
    return _inTurn(
      () => _ask(name, values: values, pick: pick, withPrefix: withPrefix),
    );
  }

  Future<T> _ask<T extends Object>(
    String name, {
    required T? Function(BotReply reply, String body) pick,
    Map<String, String> values = const {},
    bool withPrefix = true,
    SignInDesk? desk,
    bool Function()? isWanted,
  }) async {
    final action = profile.actions[name];
    if (action == null) throw const BridgeFailure(FailReason.notSupported);
    final line = action.command(values);
    final secrets = [
      for (final MapEntry(key: name, value: param) in action.params.entries)
        if (param.kind == ParamKind.secret) name,
    ];
    for (final name in secrets) {
      if (looksLikeOwnKey(values[name]!)) {
        throw EntryException(EntryProblem.isOwnKey, name);
      }
      if (room.secretTrail == SecretTrail.readableChat) {
        throw const BridgeFailure(FailReason.chatNotSafe);
      }
    }
    // Otherwise the late answer would be taken for the new one.
    await _late[name]?.over;
    if (_isClosed) throw const BridgeFailure(FailReason.unreachable);
    // That can take minutes, and another command can have its turn now.
    if (!(isWanted?.call() ?? true)) {
      throw const BridgeFailure(FailReason.cancelled);
    }
    _drop(_exchange);
    final exchange = _exchange = _Exchange<T>(
      action,
      pick,
      _personId(action, values),
      desk,
    );
    void onId(String id) {
      exchange.event = id;
      if (secrets.isEmpty) return;
      _sweep.add(id);
      if (exchange.isOver) _sweep.flush();
    }

    if (secrets.isNotEmpty) {
      _guard();
      for (final name in secrets) {
        _sweep.remember(Secret(values[name]!));
      }
    }
    try {
      await _send(
        withPrefix ? _withPrefix(line) : line,
        mustVanish: secrets.isNotEmpty,
        isWanted: ({required isQuiet}) => !exchange.isOver,
        onSettled: (sent) {
          if (!sent.isAway) return;
          exchange.isAway = true;
          if (sent.id case final id?) onId(id);
          // Given up while it was on its way.
          if (exchange.isOver) return _missed(exchange);
          exchange.wait(action.timeout, () => _missed(exchange));
        },
        onConfirmed: onId,
      );
      return await exchange.answer;
    } on BridgeFailure catch (failure) {
      exchange.fail(failure);
      rethrow;
    } finally {
      if (_exchange == exchange) _exchange = null;
      if (secrets.isNotEmpty) {
        _sweep.flush();
        // A sign-in that waits still needs what is remembered.
        if (!_isClosed && _signIn == null) _forgetLater();
      }
    }
  }

  /// The person that [values] name, by an ID or in another way.
  static String? _personId(BotAction action, Map<String, String> values) {
    for (final MapEntry(key: name, value: param) in action.params.entries) {
      if (param.kind != ParamKind.person) continue;
      return values[name]!.trim();
    }
    return null;
  }

  /// The answer to [exchange] did not come, but it can still do so.
  void _missed(_Exchange<Object> exchange) {
    final name = exchange.action.name;
    _late[name]?.end();
    late final _Late late;
    late = _Late(exchange, () {
      if (_late[name] == late) _late.remove(name);
    });
    _late[name] = late;
  }

  /// Gives [exchange] up. Its answer can still come and is then left out.
  void _drop(_Exchange<Object>? exchange) {
    if (exchange == null || exchange.isOver) return;
    if (exchange.isAway) _missed(exchange);
    exchange.fail(const BridgeFailure(FailReason.cancelled));
  }

  Secret _withPrefix(Secret line) =>
      line.use((text) => Secret('$_prefix $text'));

  /// Sends, and hands out what came in meanwhile only after [onSettled] has
  /// heard what became of it. [isWanted] hears whether the bot has said nothing
  /// meanwhile: an answer cannot come before its question, so that would be
  /// about something else. [onConfirmed] hears the ID if it comes after that.
  ///
  /// Returns whether the line is away or can be. Throws if it certainly is not
  /// because something went wrong.
  Future<bool> _send(
    Secret line, {
    required bool mustVanish,
    required bool Function({required bool isQuiet}) isWanted,
    required void Function(SentLine sent) onSettled,
    required void Function(String id) onConfirmed,
    bool mayBeReadable = false,
  }) async {
    while (_held != null) {
      await _sent.future;
    }
    _sent = Completer();
    final held = _held = [];
    var isInTime = true;
    // From the yes on, silence of the server does not mean that it is not sent.
    var isAway = false;
    SentLine sent = (id: null, isAway: false);
    try {
      final sending = room.send(
        line,
        mustVanish: mustVanish,
        mayBeReadable: mayBeReadable,
        isWanted: () =>
            isAway = isInTime && isWanted(isQuiet: !held.any(_isNews)),
      );
      try {
        final id = await sending.timeout(sendLimit);
        sent = (id: id, isAway: id != null);
      } on TimeoutException {
        isInTime = false;
        if (!isAway) throw const BridgeFailure(FailReason.unreachable);
        sent = (id: null, isAway: true);
        sending.then((id) {
          if (id == null) return;
          _isOwn(id);
          onConfirmed(id);
        }).ignore();
      } on SendingUnknown {
        sent = (id: null, isAway: true);
      }
      return sent.isAway;
    } finally {
      _held = null;
      if (sent.id case final id?) {
        _isOwn(id);
      } else if (sent.isAway && _isOurs) {
        _hasUnnamed = true;
      }
      onSettled(sent);
      held.forEach(_onEvent);
      _sent.complete();
    }
  }

  void _isOwn(String id) {
    _ownIds.add(id);
    if (_ownIds.length > _maxSeen) _ownIds.remove(_ownIds.first);
  }

  // Events

  /// Whether [event] can change what the bot waits for.
  bool _isNews(BotRoomEvent event) =>
      event is BotSaid &&
      !event.isOutOfOrder &&
      event.message.account == null &&
      !_seen.contains(event.id);

  void _onEvent(BotRoomEvent event) {
    if (_isClosed) return;
    final held = _held;
    if (held != null) {
      held.add(event);
      return;
    }
    switch (event) {
      case BotDeleted(:final id):
        _signIn?.onDeleted(id);
      case BotSaid(:final id):
        // A chat can bring the same message twice, even much later.
        if (!_seen.add(id)) return;
        if (_seen.length > _maxSeen) _seen.remove(_seen.first);
        _onSaid(event);
    }
  }

  void _onSaid(BotSaid said) {
    final BotSaid(:id, :message) = said;
    final body = message.body ?? '';
    _sweep.check(id, message);
    if (said.isOutOfOrder) {
      _onOutOfOrder(said);
      return;
    }
    final signIn = _signIn;
    if (message.replaces != null) {
      // Bots renew their codes this way. Any other new version of an old
      // message answers nothing.
      final reply = _reader.read(message, action: signIn?.action);
      if (reply is ShowReply && signIn != null) {
        signIn.onSaid(said, reply);
      } else {
        _takesOldCode(said, reply);
      }
      return;
    }
    if (!_isSigningIn) _prefix = profile.prefixIn(body) ?? _prefix;
    final exchange = _exchange;
    final answers = message.answers;
    if (answers != null &&
        answers != exchange?.event &&
        answers != signIn?.lastEntry) {
      final isOwn = _ownIds.contains(answers);
      // The server can still owe the name of the line that waits.
      final canBeOurs =
          !isOwn &&
          ((exchange?.isUnnamed ?? false) || (signIn?.isUnnamed ?? false));
      if (!canBeOurs) {
        if (isOwn || _hasUnnamed) _takesOldCode(said, _reader.read(message));
        return;
      }
    }
    if (exchange != null) {
      final reply = _reader.read(message, action: exchange.action);
      if (exchange.take(reply, body)) return;
    }
    for (final late in _late.values) {
      final reply = _reader.read(message, action: late.exchange.action);
      if (late.exchange.isAnsweredBy(reply)) {
        late.end();
        return;
      }
    }
    if (exchange != null) {
      final reply = _reader.read(message, action: exchange.action);
      if (exchange.isFailedBy(reply, isAlone: !_isSigningIn)) {
        // Nobody can tell whose failure it is. The older command comes first:
        // one that failed must not count as something else.
        for (final late in _late.values) {
          if (late.takeFailure()) return;
        }
        exchange.takeFailure(reply);
        return;
      }
    }
    final reply = _reader.read(message, action: signIn?.action);
    if (reply is AccountReply) _hint(reply.login);
    if ((signIn == null || reply is! ShowReply) && _takesOldCode(said, reply)) {
      return;
    }
    if (signIn != null) {
      signIn.onSaid(said, reply);
      return;
    }
    if (reply is DoneReply) _hint(null);
  }

  /// No question to answer, no code to show and no result: whatever it was
  /// about has gone on since.
  void _onOutOfOrder(BotSaid said) {
    final reply = _reader.read(said.message, action: _signIn?.action);
    if (_takesOldCode(said, reply)) return;
    if (reply is DoneReply || reply is AccountReply) _hint(null);
  }

  /// A code of the last sign-in, for which nobody waits any more. Others stay:
  /// another device of the user can be signing in.
  void _onOldCode(BotSaid said) {
    if (!_isOurs) return;
    _oldCodes.add(said.message.replaces ?? said.id);
    _sweep.drop(said.id);
  }

  /// Whether [said], which was read as [reply], is a code that nobody waits
  /// for, by itself or in the words of an earlier sign-in.
  bool _takesOldCode(BotSaid said, BotReply reply) {
    final isCode =
        reply is ShowReply ||
        reply is NotUnderstoodReply &&
            _begun.any(
              (action) =>
                  _reader.read(said.message, action: action) is ShowReply,
            );
    if (isCode) _onOldCode(said);
    return isCode;
  }

  void _hint(BridgeLogin? login) {
    if (!_hints.isClosed) _hints.add(login);
  }
}

/// What became of a line: its ID, once the server has named it, and whether it
/// is away or can be.
typedef SentLine = ({String? id, bool isAway});

/// What a running sign-in may do in the talk.
final class SignInDesk {
  SignInDesk._(this._talk);

  final BotTalk _talk;

  SecretSweep get sweep => _talk._sweep;
  BotProfile get profile => _talk.profile;
  DateTime now() => _talk.now();
  bool looksLikeOwnKey(String entry) => _talk.looksLikeOwnKey(entry);

  /// Whether others than the user and the bot can read the chat.
  bool get isReadable => _talk.room.secretTrail == SecretTrail.readableChat;

  bool get mayBeOpen =>
      _talk._mayBeOpen && !(_talk._openUntil?.isBefore(now()) ?? false);

  /// A sign-in is about to begin at the bot with [action]. Returns what takes
  /// that back if nothing was sent: an earlier one can still be open.
  void Function() begin(BotAction action) {
    final BotTalk(_mayBeOpen: wasOpen, _openUntil: until) = _talk;
    _talk
      .._mayBeOpen = true
      .._openUntil = null
      .._begun.add(action)
      .._guard();
    return () => _talk
      .._mayBeOpen = wasOpen
      .._openUntil = until;
  }

  /// Nothing of this app is open at the bot any more.
  void setClosed() => _talk._mayBeOpen = false;

  void onOldCode(BotSaid said) => _talk._onOldCode(said);
  bool isOldCode(String id) => _talk._oldCodes.contains(id);
  void retireCodes(Set<String> ids) => _talk._oldCodes.addAll(ids);

  bool isCommand(String entry) => _talk.profile.runsAsCommand(
    entry,
    prefix: _talk._prefix,
    also: _talk._commands,
  );

  Future<AccountList> accounts({required bool Function() isWanted}) =>
      _talk._ask(
        'accounts',
        pick: _talk._readAccounts,
        desk: this,
        isWanted: isWanted,
      );

  /// Makes room for something that cannot wait. Commands of others stay.
  void dropCommand() {
    final exchange = _talk._exchange;
    if (exchange?.desk == this) _talk._drop(exchange);
  }

  /// See [BotTalk._send].
  Future<bool> send(
    Secret line, {
    required bool mustVanish,
    required bool mayBeReadable,
    required bool Function({required bool isQuiet}) isWanted,
    required void Function(SentLine sent) onSettled,
    required void Function(String id) onConfirmed,
  }) {
    // Also a sign-in that has gone on for long is then guarded long enough.
    if (mustVanish) _talk._guard();
    return _talk._send(
      _talk._withPrefix(line),
      mustVanish: mustVanish,
      mayBeReadable: mayBeReadable,
      isWanted: isWanted,
      onSettled: onSettled,
      onConfirmed: onConfirmed,
    );
  }

  /// Whether the bot says that it has ended a sign-in. Never throws.
  Future<bool> cancelAtBot({bool Function()? isWanted}) async {
    try {
      final done = await _talk._ask(
        'cancel',
        pick: (reply, _) => BotTalk._own(reply),
        desk: this,
        isWanted: isWanted,
      );
      // Something can still follow, and it must not meet the next sign-in.
      await Future<void>.delayed(BotTalk.settleTime);
      return done.remark == null;
    } on BridgeFailure {
      return false;
    }
  }
}

/// An answer that did not come in time.
final class _Late {
  _Late(this.exchange, this._onOver) {
    _timer = Timer(BotTalk.lateLimit, end);
  }

  final _Exchange<Object> exchange;
  final void Function() _onOver;
  late final Timer _timer;
  final _over = Completer<void>();
  bool _hasFailed = false;

  /// Takes one failure that can be its own. Its answer is still waited for,
  /// since the failure can have been that of another command.
  bool takeFailure() => !_hasFailed && (_hasFailed = true);

  Future<void> get over => _over.future;

  void end() {
    if (_over.isCompleted) return;
    _timer.cancel();
    _onOver();
    _over.complete();
  }
}

/// One command and the wait for its answer.
final class _Exchange<T extends Object> {
  _Exchange(this.action, this._pick, this._person, this.desk) {
    // Its failure can come before anybody waits for it.
    _answer.future.ignore();
  }

  final BotAction action;
  final T? Function(BotReply reply, String body) _pick;

  /// The person it is about, as it was asked for.
  final String? _person;

  /// The sign-in that has asked, if it was one.
  final SignInDesk? desk;
  final _answer = Completer<T>();
  Timer? _timer;
  Timer? _grace;

  /// The ID of the message with the command, once it is known.
  String? event;

  /// Whether the command was sent or can have been.
  bool isAway = false;
  bool get isUnnamed => isAway && event == null;

  Future<T> get answer => _answer.future;
  bool get isOver => _answer.isCompleted;

  void wait(Duration limit, void Function() onMissed) {
    if (isOver) return;
    _timer = Timer(limit, () {
      onMissed();
      fail(const BridgeFailure(FailReason.noAnswer));
    });
  }

  void fail(BridgeFailure failure) {
    if (isOver) return;
    _stop();
    _answer.completeError(failure);
  }

  void _stop() {
    _timer?.cancel();
    _grace?.cancel();
  }

  /// Those of an earlier sign-in, which can come late.
  static const _ofSignIn = {
    FailReason.cancelled,
    FailReason.expired,
    FailReason.busy,
  };

  /// Those that can only be about the command, also during a sign-in.
  static const _ofCommand = {
    FailReason.notAllowed,
    FailReason.deviceNotTrusted,
    FailReason.notReadable,
    FailReason.unknownCommand,
    FailReason.notSignedIn,
  };

  static final _uuid = RegExp('[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}');
  static final _number = RegExp('[0-9]+');

  /// Services have IDs of several forms for one person, and only those of the
  /// same form can be compared.
  static String _form(String id) =>
      id.replaceAll(_uuid, 'u').replaceAll(_number, '0');

  bool _isAboutSomebodyElse(BotReply reply) {
    final person = _person;
    final id = reply is DoneReply ? reply.id : null;
    return person != null &&
        id != null &&
        id != person &&
        _form(id) == _form(person);
  }

  /// Whether [reply] has the form of an answer to this command.
  bool isAnsweredBy(BotReply reply) =>
      reply is ItemsReply ||
      BotTalk._own(reply) != null && !_isAboutSomebodyElse(reply);

  /// Whether [reply] is the answer.
  bool take(BotReply reply, String body) {
    final picked = isOver || _isAboutSomebodyElse(reply)
        ? null
        : _pick(reply, body);
    if (picked == null) return false;
    _stop();
    _answer.complete(picked);
    return true;
  }

  /// Whether [reply] says that the command failed. [isAlone] says that no
  /// sign-in is open to which it could belong.
  bool isFailedBy(BotReply reply, {required bool isAlone}) =>
      !isOver &&
      switch (reply) {
        FailedReply(:final reason) =>
          isAlone ? !_ofSignIn.contains(reason) : _ofCommand.contains(reason),
        UnsupportedReply() || NotUnderstoodReply() => isAlone,
        _ => false,
      };

  void takeFailure(BotReply reply) {
    switch (reply) {
      case FailedReply(:final reason, :final text):
        fail(BridgeFailure(reason, text));
      case UnsupportedReply(:final text):
        fail(BridgeFailure(FailReason.notSupported, text));
      case NotUnderstoodReply(:final text):
        // The answer may still follow; this can be about something else.
        _grace ??= Timer(
          BotTalk.grace,
          () => fail(BridgeFailure(FailReason.notUnderstood, text)),
        );
      default:
        break;
    }
  }
}
