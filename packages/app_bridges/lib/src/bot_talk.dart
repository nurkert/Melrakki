// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'bot_command.dart';
import 'bot_profile.dart';
import 'bot_reply.dart';
import 'bot_room.dart';
import 'bot_sign_in.dart';
import 'bridge_text.dart';
import 'connector.dart';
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
       _reader = ReplyReader(
         profile,
         server: bot.substring(bot.indexOf(':') + 1),
       ) {
    _events = room.events.listen(_onEvent, onDone: _onEnd);
  }

  final BotProfile profile;
  final BotRoom room;
  final bool Function(String entry) looksLikeOwnKey;
  final DateTime Function() now;
  final ReplyReader _reader;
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

  final _seen = <String>{};
  final _late = <String, _Late>{};
  Future<void> _turn = Future.value();
  _Exchange? _exchange;
  BotSignIn? _signIn;
  bool _isClosed = false;

  /// Whether a sign-in of this talk may still be open at the bot.
  bool _mayBeOpen = false;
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
  /// that belongs to this very action counts.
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

  /// See [BridgeConnector.signIn].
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
    // The bot can still repeat an entry for a while.
    _forget = Timer(const Duration(minutes: 5), _sweep.forget);
  }

  Future<void> close() async {
    await _events.cancel();
    _onEnd();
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
  }) async {
    final action = profile.actions[name];
    if (action == null) throw const BridgeFailure(FailReason.notSupported);
    final line = action.command(values);
    // Otherwise the late answer would be taken for the new one.
    await _late[name]?.over;
    if (_isClosed) throw const BridgeFailure(FailReason.unreachable);
    final exchange = _exchange = _Exchange<T>(action, pick);
    try {
      await _send(
        withPrefix ? _withPrefix(line) : line,
        mustVanish: action.params.values.any(
          (param) => param.kind == ParamKind.secret,
        ),
        isWanted: ({required isQuiet}) => !exchange.isOver,
        onSettled: (id) {
          if (id == null) return;
          exchange.event = id;
          // Given up while it was on its way.
          if (exchange.isOver) return _missed(action);
          exchange.wait(action.timeout, () => _missed(action));
        },
      );
      return await exchange.answer;
    } on BridgeFailure catch (failure) {
      exchange.fail(failure);
      rethrow;
    } finally {
      if (_exchange == exchange) _exchange = null;
    }
  }

  /// The answer to [action] did not come, but it can still do so.
  void _missed(BotAction action) {
    _late[action.name]?.end();
    late final _Late late;
    late = _Late(action, () {
      if (_late[action.name] == late) _late.remove(action.name);
    });
    _late[action.name] = late;
  }

  Secret _withPrefix(Secret line) =>
      line.use((text) => Secret('$_prefix $text'));

  /// Sends, and hands out what came in meanwhile only after [onSettled] has
  /// heard the ID of the message, or null if nothing was sent. [isWanted] hears
  /// whether the bot has said nothing meanwhile: an answer cannot come before
  /// its question, so that would be about something else.
  Future<String?> _send(
    Secret line, {
    required bool mustVanish,
    required bool Function({required bool isQuiet}) isWanted,
    required void Function(String? id) onSettled,
  }) async {
    while (_held != null) {
      await _sent.future;
    }
    _sent = Completer();
    final held = _held = [];
    var isInTime = true;
    String? sent;
    try {
      final sending = room.send(
        line,
        mustVanish: mustVanish,
        isWanted: () =>
            isInTime && !_isClosed && isWanted(isQuiet: held.isEmpty),
      );
      return sent = await sending.timeout(
        sendLimit,
        onTimeout: () {
          isInTime = false;
          if (mustVanish) {
            sending.then((id) {
              if (id != null) room.delete(id);
            }).ignore();
          }
          throw const BridgeFailure(FailReason.unreachable);
        },
      );
    } finally {
      _held = null;
      onSettled(sent);
      held.forEach(_onEvent);
      _sent.complete();
    }
  }

  // Events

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
    _sweep.check(id, message.body);
    if (!_isSigningIn) _prefix = profile.prefixIn(body) ?? _prefix;

    if (said.isOutOfOrder) {
      _onOutOfOrder(said);
      return;
    }
    final exchange = _exchange;
    final signIn = _signIn;
    final answers = message.answers;
    if (answers != null &&
        answers != exchange?.event &&
        answers != signIn?.lastEntry) {
      return;
    }
    if (exchange != null) {
      final reply = _reader.read(message, action: exchange.action);
      if (exchange.take(reply, body)) return;
    }
    for (final late in _late.values) {
      final reply = _reader.read(message, action: late.action);
      if (reply is ItemsReply || _own(reply) != null) {
        late.end();
        return;
      }
    }
    if (exchange != null) {
      final reply = _reader.read(message, action: exchange.action);
      if (exchange.takeFailure(reply, isAlone: !_isSigningIn)) return;
    }
    final reply = _reader.read(message, action: signIn?.action);
    if (reply is AccountReply) _hint(reply.login);
    if (signIn != null) {
      signIn.onSaid(said, reply);
      return;
    }
    if (reply is DoneReply) _hint(null);
    if (reply is ShowReply) _onOldCode(id);
  }

  /// No question to answer, no code to show and no result: whatever it was
  /// about has gone on since.
  void _onOutOfOrder(BotSaid said) {
    final reply = _reader.read(said.message, action: _signIn?.action);
    if (reply is ShowReply) _onOldCode(said.id);
    if (reply is DoneReply || reply is AccountReply) _hint(null);
  }

  /// A code of the last sign-in, for which nobody waits any more. Others stay:
  /// another device of the user can be signing in.
  void _onOldCode(String id) {
    final isOurs =
        _signIn != null || _mayBeOpen || (_forget?.isActive ?? false);
    if (!isOurs) return;
    room
      ..noteForDeletion(id)
      ..delete(id);
  }

  void _hint(BridgeLogin? login) {
    if (!_hints.isClosed) _hints.add(login);
  }
}

/// What a running sign-in may do in the talk.
final class SignInDesk {
  SignInDesk._(this._talk);

  final BotTalk _talk;

  SecretSweep get sweep => _talk._sweep;
  BotProfile get profile => _talk.profile;
  DateTime now() => _talk.now();
  bool looksLikeOwnKey(String entry) => _talk.looksLikeOwnKey(entry);

  bool get mayBeOpen => _talk._mayBeOpen;
  set mayBeOpen(bool value) => _talk._mayBeOpen = value;

  bool isCommand(String entry) => _talk.profile.runsAsCommand(
    entry,
    prefix: _talk._prefix,
    also: _talk._commands,
  );

  Future<AccountList> accounts() =>
      _talk._ask('accounts', pick: _talk._readAccounts);

  /// Makes room for something that cannot wait. The answer to the open command
  /// can still come and is then left out.
  void dropCommand() {
    final exchange = _talk._exchange;
    if (exchange == null || exchange.isOver) return;
    if (exchange.event != null) _talk._missed(exchange.action);
    exchange.fail(const BridgeFailure(FailReason.cancelled));
  }

  Future<String?> send(
    Secret line, {
    required bool mustVanish,
    required bool Function({required bool isQuiet}) isWanted,
    required void Function(String? id) onSettled,
  }) => _talk._send(
    _talk._withPrefix(line),
    mustVanish: mustVanish,
    isWanted: isWanted,
    onSettled: onSettled,
  );

  /// Whether the bot says that it has ended a sign-in. Never throws.
  Future<bool> cancelAtBot() async {
    try {
      final done = await _talk._ask(
        'cancel',
        pick: (reply, _) => BotTalk._own(reply),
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
  _Late(this.action, this._onOver) {
    _timer = Timer(BotTalk.lateLimit, end);
  }

  final BotAction action;
  final void Function() _onOver;
  late final Timer _timer;
  final _over = Completer<void>();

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
  _Exchange(this.action, this._pick) {
    // Its failure can come before anybody waits for it.
    _answer.future.ignore();
  }

  final BotAction action;
  final T? Function(BotReply reply, String body) _pick;
  final _answer = Completer<T>();
  Timer? _timer;
  Timer? _grace;

  /// The ID of the message with the command, once it is known.
  String? event;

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

  /// Whether [reply] is the answer.
  bool take(BotReply reply, String body) {
    final picked = isOver ? null : _pick(reply, body);
    if (picked == null) return false;
    _stop();
    _answer.complete(picked);
    return true;
  }

  /// Whether [reply] says that the command failed. [isAlone] says that no
  /// sign-in is open to which it could belong.
  bool takeFailure(BotReply reply, {required bool isAlone}) {
    if (isOver) return false;
    switch (reply) {
      case FailedReply(:final reason, :final text):
        final isMine = isAlone
            ? !_ofSignIn.contains(reason)
            : _ofCommand.contains(reason);
        if (isMine) fail(BridgeFailure(reason, text));
        return isMine;
      case UnsupportedReply(:final text) when isAlone:
        fail(BridgeFailure(FailReason.notSupported, text));
        return true;
      case NotUnderstoodReply(:final text) when isAlone:
        // The answer may still follow; this can be about something else.
        _grace ??= Timer(
          BotTalk.grace,
          () => fail(BridgeFailure(FailReason.notUnderstood, text)),
        );
        return true;
      default:
        return false;
    }
  }
}
