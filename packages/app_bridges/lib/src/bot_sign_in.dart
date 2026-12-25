// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'bot_command.dart';
import 'bot_profile.dart';
import 'bot_reply.dart';
import 'bot_room.dart';
import 'bot_talk.dart';
import 'bridge_text.dart';
import 'connector.dart';
import 'entry.dart';
import 'fail_reason.dart';
import 'sign_in.dart';
import 'web_page.dart';

enum _At {
  /// Nothing has been asked of the bot yet.
  preparing,
  starting,

  /// A question is open, and nothing was said since.
  asking,

  /// An entry is on its way or was sent.
  answered,
  showing,
  waiting,
  over,
}

/// A question of the bot, or one of the profile before the command is sent.
final class _Question {
  _Question(this.field, {this.isOfBot = true, this.skipWord}) : page = null;
  _Question.web(WebPage this.page, {this.isOfBot = true})
    : field = null,
      skipWord = null;

  final SignInField? field;
  final WebPage? page;
  final String? skipWord;
  final bool isOfBot;

  /// Without the hint, which can change when a bot asks again.
  bool isLike(_Question other) => _key == other._key;

  String get _key => jsonEncode([
    field?.label.value,
    for (final option in field?.options ?? const <FieldOption>[]) option.value,
    page?.start.toString(),
  ]);
}

/// A sign-in as a talk with a bot. The bot leads; this turns what it says into
/// steps, sends one entry for one question, and believes only the list of
/// accounts.
final class BotSignIn implements SignIn {
  BotSignIn(this._desk, this._method, {this.renew, this.takeOver = false}) {
    _wait(_prepareLimit, at: _At.preparing);
  }

  final SignInDesk _desk;
  final SignInMethod _method;
  final LoginId? renew;
  final bool takeOver;

  /// An answer from before can be waited for first, and then the list comes.
  static const _prepareLimit = Duration(minutes: 3);
  static const _startLimit = Duration(minutes: 1);
  static const _answerLimit = Duration(minutes: 2);
  static const _askLimit = Duration(minutes: 15);
  static const _showLimit = Duration(minutes: 11);
  static const _waitLimit = Duration(minutes: 5);
  static const _unknownLimit = Duration(minutes: 1);
  static const _wholeLimit = Duration(minutes: 30);

  /// How long to wait for a question that follows a refusal.
  static const _againLimit = Duration(seconds: 2);

  /// An account can take a while until it is connected.
  static const _checks = [
    Duration.zero,
    Duration(seconds: 3),
    Duration(seconds: 5),
    Duration(seconds: 12),
    Duration(seconds: 25),
  ];

  final _changes = StreamController<SignInStep>.broadcast(sync: true);
  final _over = Completer<void>();
  final _cancelled = Completer<CancelResult>();
  late SignInStep _step;
  int _ids = 0;
  _At _at = _At.preparing;
  Timer? _limit;
  Timer? _again;
  Timer? _whole;

  /// The command that has started it at the bot.
  BotAction? action;
  AccountList? _before;
  final Map<String, String> _values = {};

  _Question? _question;
  final _asked = <_Question>[];

  /// Whether the bot has refused the last entry, or said something that may
  /// mean so. Only then it can ask the same again.
  bool _isExplained = false;
  SignInProblem? _problem;
  BridgeText? _note;

  /// What nobody understood, for the end if nothing better follows.
  BridgeText? _unknown;

  /// The first message with the code that is shown; later ones replace it.
  String? _shown;
  final _codes = <String>{};
  final _gone = <String>{};
  bool _isProving = false;

  /// Whether the list shows a new account that is not connected yet.
  bool _isComing = false;

  /// Whether the user has agreed for every entry that goes into the command.
  bool? _mayBeReadable;

  /// Whether the command is away or can be, and when that is clear.
  bool _isAway = false;
  Future<void> _starting = Future.value();

  /// Whether the bot has said that it worked.
  bool _isClaimed = false;

  /// Whether an earlier sign-in of this app may have been left open.
  bool _wasOurs = false;
  bool _endsAtBot = false;

  /// The message with the last entry or the command.
  String? lastEntry;

  /// Whether there is one that the server has not named.
  bool isUnnamed = false;

  // For the screen

  @override
  Stream<SignInStep> get steps => Stream.multi((listener) {
    listener.add(_step);
    if (_at == _At.over) {
      unawaited(listener.close());
      return;
    }
    final changes = _changes.stream.listen(
      listener.add,
      onDone: listener.close,
    );
    listener.onCancel = changes.cancel;
  });

  @override
  Future<void> answer(StepId step, SignInAnswer answer) async {
    final question = _question;
    if (_at != _At.asking || step != _step.id || question == null) {
      throw const EntryException(EntryProblem.questionClosed);
    }
    if (_desk.isReadable && !answer.mayBeReadable) {
      throw const EntryException(EntryProblem.needsConsent);
    }
    final entry = question.page != null
        ? _webEntry(question, answer.values)
        : _fieldEntry(question, answer.values);
    final shown = _step;
    _at = _At.answered;
    _isExplained = false;
    _isClaimed = false;
    _problem = null;
    _note = null;
    _unknown = null;
    if (!question.isOfBot) {
      _mayBeReadable = (_mayBeReadable ?? true) && answer.mayBeReadable;
      _wait(_startLimit, at: _At.starting);
      return _start();
    }
    _asked.add(question);
    _desk.dropCommand();
    _wait(_answerLimit, at: _At.answered);
    try {
      final isAway = await _desk.send(
        entry,
        mustVanish: true,
        mayBeReadable: answer.mayBeReadable,
        isWanted: ({required isQuiet}) => isQuiet && _at == _At.answered,
        onSettled: (sent) {
          if (sent.isAway) {
            // Also if nobody knows whether it has arrived: sent twice, it would
            // answer another question.
            _onAway(sent.id);
            if (sent.id case final id?) _onEntryId(id);
          } else if (_at == _At.answered) {
            // Nothing was sent, so the question is as open as before.
            _asked.removeLast();
            _at = _At.asking;
            _limitTo(_askLimit);
            _emit(shown);
          }
        },
        onConfirmed: (id) {
          _onNamed(id);
          _onEntryId(id);
        },
      );
      if (!isAway) throw const EntryException(EntryProblem.questionClosed);
    } on BridgeFailure catch (failure) {
      if (failure.reason != FailReason.unreachable) {
        _fail(failure.reason, text: failure.text);
      }
      rethrow;
    }
  }

  void _onAway(String? id) {
    lastEntry = id;
    isUnnamed = id == null;
  }

  /// The server has named a line late. Another can have followed since.
  void _onNamed(String id) {
    if (isUnnamed) _onAway(id);
  }

  /// The message [id] holds an entry. If the bot has read it already, or if all
  /// is over, it goes at once.
  void _onEntryId(String id) {
    _desk.sweep.add(id);
    if (_at != _At.answered && _at != _At.starting) _desk.sweep.flush();
  }

  @override
  Future<CancelResult> cancel() {
    if (_at != _At.over) {
      _fail(FailReason.cancelled, isOpenAtBot: true);
    }
    return _cancelled.future;
  }

  // Entries

  Secret _fieldEntry(_Question question, Map<String, Secret> values) {
    final field = question.field!;
    final value = values[field.id]?.use((text) => text) ?? '';
    Never refuse(EntryProblem problem) =>
        throw EntryException(problem, field.id);

    if (value.trim().isEmpty) {
      final skipWord = question.skipWord;
      if (skipWord == null) refuse(EntryProblem.missing);
      return Secret(skipWord);
    }
    if (value.length > 8192 || !isVisibleLine(value)) {
      refuse(EntryProblem.notALine);
    }
    if (field.options.isNotEmpty) {
      if (field.options.every((option) => option.value != value)) {
        refuse(EntryProblem.notAnOption);
      }
    } else {
      if (_desk.looksLikeOwnKey(value)) refuse(EntryProblem.isOwnKey);
    }
    if (question.isOfBot &&
        (value.trim() == question.skipWord || _desk.isCommand(value))) {
      refuse(EntryProblem.isCommand);
    }
    if (!(field.pattern?.matches(value) ?? true)) {
      refuse(EntryProblem.wrongForm);
    }
    if (field.options.isEmpty) _desk.sweep.remember(Secret(value));
    if (!question.isOfBot) _values[field.id] = value;
    return Secret(value);
  }

  Secret _webEntry(_Question question, Map<String, Secret> values) {
    final result = <String, String>{};
    for (final wanted in question.page!.values) {
      final value = values[wanted.id]?.use((text) => text) ?? '';
      if (value.isEmpty) {
        if (wanted.isOptional) continue;
        throw EntryException(EntryProblem.missing, wanted.id);
      }
      if (_desk.looksLikeOwnKey(value)) {
        throw EntryException(EntryProblem.isOwnKey, wanted.id);
      }
      if (!wanted.accepts(value)) {
        throw EntryException(EntryProblem.wrongForm, wanted.id);
      }
      _desk.sweep.remember(Secret(value));
      result[wanted.id] = value;
    }
    for (final id in values.keys) {
      if (question.page!.values.every((wanted) => wanted.id != id)) {
        throw EntryException(EntryProblem.wrongForm, id);
      }
    }
    // The profile takes one value from a page into its command.
    if (!question.isOfBot) _values[_param!] = result.values.first;
    return Secret(jsonEncode(result));
  }

  // The way through

  bool get isOver => _at == _At.over;

  /// Ends when it is over and the bot has had its time to end it as well.
  Future<void> run() async {
    if (_at == _At.over) return;
    _whole = Timer(_wholeLimit, () => unawaited(_onLimit(isWhole: true)));
    unawaited(_prepare());
    await _over.future;
    if (!_endsAtBot) {
      // Some bots name a second reason after the first.
      if (_step is SignInFailed && action != null) {
        await Future<void>.delayed(BotTalk.settleTime);
      }
      return;
    }
    await _starting;
    // It never left, so what is open there is not of this app.
    if (!_isAway) return _finishCancel(isOver: true);
    final isOver = await _desk.cancelAtBot();
    // Only what the bot says itself; it can still come to something later.
    if (isOver) _desk.setClosed();
    _finishCancel(isOver: isOver);
  }

  void _finishCancel({required bool isOver}) => _cancelled.complete(
    isOver ? CancelResult.cancelled : CancelResult.mayRunOutLater,
  );

  Future<void> _prepare() async {
    try {
      final before = await _desk.accounts(isWanted: () => !isOver);
      if (_at == _At.over) return;
      // In a list with a gap, nobody can tell later what is new.
      if (!before.isComplete) return _fail(FailReason.notUnderstood);
      final renew = this.renew;
      if (renew != null && before[renew] == null) {
        return _fail(FailReason.notFound);
      }
      _before = before;
    } on BridgeFailure catch (failure) {
      return _fail(failure.reason, text: failure.text);
    }
    _wasOurs = takeOver || _desk.mayBeOpen;
    if (_wasOurs) await _endOldOne();
    if (_at == _At.over) return;
    await _start();
  }

  Future<void> _endOldOne() async {
    if (await _desk.cancelAtBot(isWanted: () => !isOver)) _desk.setClosed();
  }

  BotAction? get _command {
    for (final login in _desk.profile.logins) {
      if (login.flow == _method.id && login.action != null) return login.action;
    }
    final actions = _desk.profile.actions;
    return (renew == null ? null : actions['relogin']) ?? actions['login'];
  }

  /// The part of the command that the user still has to give.
  String? _param;

  Future<void> _start() async {
    final command = _command;
    if (command == null) return _fail(FailReason.notSupported);
    final values = {..._values};
    for (final MapEntry(key: name, value: param) in command.params.entries) {
      switch (param.kind) {
        case ParamKind.flow:
          values[name] = _method.id;
        case ParamKind.account when renew != null:
          values[name] = renew!.value;
        default:
          if (values.containsKey(name)) continue;
          _param = name;
          return _askFirst(name, param);
      }
    }
    final Secret line;
    try {
      line = command.command(values);
    } on ParamException {
      return _fail(FailReason.wrongInput);
    }
    action = command;
    _at = _At.starting;
    _limitTo(command.timeout > _startLimit ? command.timeout : _startLimit);
    final hasEntry = _values.isNotEmpty;
    void onId(String id) {
      if (hasEntry) _onEntryId(id);
    }

    _isAway = false;
    final takeBack = _desk.begin(command);
    try {
      final sending = _desk.send(
        line,
        mustVanish: hasEntry,
        mayBeReadable: _mayBeReadable ?? false,
        isWanted: ({required isQuiet}) => _at == _At.starting,
        onSettled: (sent) {
          _isAway = sent.isAway;
          if (!sent.isAway) return takeBack();
          _onAway(sent.id);
          if (sent.id case final id?) onId(id);
        },
        onConfirmed: (id) {
          _onNamed(id);
          onId(id);
        },
      );
      _starting = sending.then<void>((_) {}, onError: (Object _) {});
      await sending;
    } on BridgeFailure catch (failure) {
      _fail(failure.reason, text: failure.text);
    }
  }

  void _askFirst(String name, CommandParam param) {
    final page = _desk.profile.web[param.web];
    _ask(
      page != null
          ? _Question.web(page, isOfBot: false)
          : _Question(
              SignInField(
                id: name,
                kind: param.kind == ParamKind.secret
                    ? FieldKind.token
                    : FieldKind.unknown,
                label: BridgeText(name),
                pattern: param.pattern,
              ),
              isOfBot: false,
            ),
    );
  }

  void _ask(_Question question) {
    _again?.cancel();
    _question = question;
    _at = _At.asking;
    _limitTo(_askLimit);
    final id = _nextId();
    final problem = _problem;
    final note = _note;
    _emit(
      question.page != null
          ? WebStep(
              id: id,
              page: question.page!,
              problem: problem,
              instructions: note,
              expiresAt: _in(_askLimit),
            )
          : AskStep(
              id: id,
              fields: [question.field!],
              problem: problem,
              instructions: note,
              expiresAt: _in(_askLimit),
            ),
    );
    _note = null;
  }

  void _wait(Duration limit, {_At at = _At.waiting}) {
    _at = at;
    _limitTo(limit);
    _emit(WaitStep(id: _nextId(), instructions: _note, expiresAt: _in(limit)));
  }

  // What the bot says

  void onDeleted(String id) {
    _gone.add(id);
    if (_at != _At.showing || id != _shown) return;
    // Scanned, or run out; what follows says which.
    _leaveCode();
    _note = null;
    _wait(_answerLimit);
  }

  void onSaid(BotSaid said, BotReply reply) {
    if (_at == _At.preparing || _at == _At.over || action == null) {
      if (reply is ShowReply) _desk.onOldCode(said);
      return;
    }
    // Then it has read the entry.
    final isWaitedFor = _at == _At.answered || _at == _At.starting;
    if (isWaitedFor && reply is! AccountReply) _desk.sweep.flush();
    if (reply is ShowReply) {
      if (_desk.isOldCode(said.message.replaces ?? said.id)) {
        return _desk.onOldCode(said);
      }
      _desk.sweep.add(said.id);
      _codes
        ..add(said.id)
        ..add(said.message.replaces ?? said.id);
    }
    switch (reply) {
      case AskReply():
        _onQuestion(_questionOf(reply));
      case WebReply(:final page):
        _onQuestion(_Question.web(page));
      case ShowReply():
        _onCode(said, reply);
      case RetryReply(:final reason, :final text):
        _onRefusal(SignInProblem(reason, text));
      case FailedReply():
        _onFailure(reply);
      case DoneReply():
        // While it asks, this can only be about an earlier sign-in.
        if (_at != _At.asking) _onClaim();
      case NoteReply(:final text):
        _onNote(text);
      case AccountReply(:final login):
        final isNews =
            login.state == LoginState.connected &&
            _before?[login.id]?.state != LoginState.connected;
        if (isNews && _at != _At.asking) unawaited(_prove());
      case UnsupportedReply(:final text):
        _fail(FailReason.notSupported, text: text, isOpenAtBot: true);
      case NotUnderstoodReply(:final text):
        _onUnknown(text);
      case AsideReply() || ItemsReply():
        break;
    }
  }

  _Question _questionOf(AskReply reply) => _Question(
    SignInField(
      id: 'entry',
      kind: reply.kind,
      label: reply.name,
      hint: reply.hint,
      isOptional: reply.skipWord != null,
      options: reply.options,
    ),
    skipWord: reply.skipWord,
  );

  void _onQuestion(_Question question) {
    switch (_at) {
      case _At.asking:
        // Said twice. Another one without an entry in between: nobody can tell
        // which of them the bot waits for.
        if (question.isLike(_question!)) return;
        _giveUp();
      case _At.answered || _At.waiting
          when !_isExplained && _asked.any(question.isLike):
        // An echo of what was answered already. A bot that really asks again
        // says why.
        return;
      default:
        _leaveCode();
        _isClaimed = false;
        _ask(question);
    }
  }

  void _onCode(BotSaid said, ShowReply reply) {
    final first = said.message.replaces ?? said.id;
    if (_at == _At.asking) return _giveUp();
    if (_gone.contains(first) || _gone.contains(said.id)) {
      return _desk.sweep.flush();
    }
    final old = _step;
    final isShown = _at == _At.showing && old is ShowStep;
    // The first one, coming after one that has replaced it.
    if (isShown && said.id == _shown) return;
    final isSame =
        isShown &&
        old.kind == reply.kind &&
        old.data.use((a) => reply.data.use((b) => a == b));
    if (isSame) return;
    final goesOn = isShown && old.kind == reply.kind;
    _again?.cancel();
    _shown = first;
    _at = _At.showing;
    _limitTo(_showLimit);
    _emit(
      ShowStep(
        id: goesOn ? old.id : _nextId(),
        kind: reply.kind,
        data: reply.data,
        revision: goesOn ? old.revision + 1 : 1,
        instructions: goesOn ? old.instructions : _note,
        expiresAt: _in(_showLimit),
      ),
    );
    _note = null;
  }

  void _leaveCode() {
    if (_shown == null) return;
    _shown = null;
    _desk.sweep.flush();
  }

  void _onNote(BridgeText text) {
    if (_at == _At.asking || _at == _At.showing) return;
    _note = text;
    // It can be all there is, such as "approve this on your phone".
    _wait(_waitLimit);
  }

  void _onRefusal(SignInProblem problem) {
    if (_at == _At.asking) return;
    _isExplained = true;
    _problem = problem;
    final question = _question;
    if (_at != _At.answered || question == null) return;
    // Some bots ask again, some only wait for a better entry.
    _again?.cancel();
    _again = Timer(_againLimit, () {
      if (_at == _At.answered) _ask(question);
    });
  }

  void _onUnknown(BridgeText? text) {
    // It can be a question in words that nobody knows yet.
    if (_at == _At.asking) return _giveUp(text);
    _unknown = text;
    _isExplained = true;
    if (_at == _At.showing) return;
    _note = text;
    _wait(_unknownLimit);
    unawaited(_prove());
  }

  void _onFailure(FailedReply reply) {
    final FailedReply(:reason, :text) = reply;
    switch (reason) {
      case FailReason.busy:
        if (_at != _At.starting) return;
        if (_wasOurs) {
          _wasOurs = false;
          _isAway = false;
          _at = _At.preparing;
          if (_values.isNotEmpty) {
            // An entry goes out once. The user decides about a second time.
            _values.clear();
            _mayBeReadable = null;
            _problem = SignInProblem(reason, text);
          }
          unawaited(
            _endOldOne().then((_) => _at == _At.over ? null : _start()),
          );
          return;
        }
        _fail(reason, text: text);
      case FailReason.cancelled when _at == _At.starting:
        // The end of the one before.
        return;
      case FailReason.unknownCommand when _at == _At.answered:
        _fail(FailReason.lost);
      case FailReason.unknownCommand when _at != _At.starting:
        return;
      default:
        // This can be the late end of the sign-in before, and then the bot
        // still waits.
        final canBeOfAnother =
            _at == _At.asking ||
            reason == FailReason.cancelled ||
            reason == FailReason.expired;
        _fail(reason, text: text, isOpenAtBot: canBeOfAnother);
    }
  }

  void _onClaim() {
    _isClaimed = true;
    if (_at != _At.showing) {
      _note = null;
      _wait(_answerLimit);
    }
    unawaited(_prove());
  }

  // The end

  /// Asks for the list of accounts until it shows the new one.
  Future<void> _prove() async {
    if (_isProving) return;
    _isProving = true;
    bool wasClaimed;
    do {
      wasClaimed = _isClaimed;
      for (final pause in _checks) {
        await Future<void>.delayed(pause);
        if (await _isProven()) break;
        if (!_canCheck) break;
      }
      // Its word came in between, and from then on the account has its time.
    } while (_isClaimed && !wasClaimed && _canCheck);
    if (_isClaimed && _isComing && _canCheck && _at != _At.showing) {
      _wait(_wholeLimit);
    }
    while (_isClaimed && _isComing && _canCheck) {
      await Future<void>.delayed(_checks.last);
      if (await _isProven()) break;
    }
    _isProving = false;
    // It said that it has worked, and yet nothing is new.
    if (_isClaimed && _canCheck && _at != _At.showing) {
      final hadOne = _before!.logins.any(
        (login) => login.state == LoginState.connected,
      );
      _giveUp(null, hadOne ? FailReason.alreadySignedIn : null);
    }
  }

  bool get _canCheck => switch (_at) {
    _At.starting || _At.answered || _At.showing || _At.waiting => true,
    _At.preparing || _At.asking || _At.over => false,
  };

  /// One look at the list; ends the sign-in if the account is there.
  Future<bool> _isProven() async {
    if (!_canCheck) return false;
    try {
      final now = await _desk.accounts(isWanted: () => _canCheck);
      final login = _newIn(now);
      _isComing = login == null && _isComingIn(now);
      if (login == null || !_canCheck) return false;
      _desk.setClosed();
      _end(SignInDone(id: _nextId(), login: login));
      return true;
    } on BridgeFailure {
      return false;
    }
  }

  BridgeLogin? _newIn(AccountList now) {
    BridgeLogin? again;
    for (final login in now.logins) {
      if (login.state != LoginState.connected) continue;
      final before = _before![login.id];
      if (before == null) return login;
      final wasOut = switch (before.state) {
        LoginState.signInAgain || LoginState.signedOut => true,
        // These come back by themselves, so only together with a word of the
        // bot.
        LoginState.interrupted || LoginState.unknown => _isClaimed,
        LoginState.connected ||
        LoginState.connecting ||
        LoginState.importing => false,
      };
      if (wasOut && (again == null || login.id == renew)) again = login;
    }
    return again;
  }

  /// Whether [now] shows a new account that still has to connect.
  bool _isComingIn(AccountList now) => now.logins.any((login) {
    final isOnItsWay =
        login.state == LoginState.connecting ||
        login.state == LoginState.importing;
    final before = _before![login.id]?.state;
    return isOnItsWay &&
        (before == null ||
            before == LoginState.signInAgain ||
            before == LoginState.signedOut);
  });

  Future<void> _onLimit({bool isWhole = false}) async {
    // Its words can have been missed, the list not.
    if (_canCheck && !_isProving) {
      final step = _step;
      final wasClaimed = _isClaimed;
      _isProving = true;
      final isProven = await _isProven();
      _isProving = false;
      if (isProven) return;
      // Something came meanwhile, and that has a limit of its own.
      final isNews =
          !identical(step, _step) ||
          _isClaimed && !wasClaimed ||
          (_again?.isActive ?? false);
      if (isNews && !isWhole && _at != _At.over) {
        if (!_limit!.isActive) _limitTo(_answerLimit);
        if (_isClaimed) unawaited(_prove());
        return;
      }
    }
    if (_at == _At.over) return;
    if (_at == _At.asking || _at == _At.showing) {
      return _fail(FailReason.expired, isOpenAtBot: true);
    }
    _giveUp(_unknown, _unknown == null ? FailReason.noAnswer : null);
  }

  void _giveUp([BridgeText? text, FailReason? reason]) =>
      _fail(reason ?? FailReason.notUnderstood, text: text, isOpenAtBot: true);

  void onUnreachable() => _fail(FailReason.unreachable);

  void _fail(FailReason reason, {BridgeText? text, bool isOpenAtBot = false}) {
    if (_at == _At.over) return;
    _endsAtBot = isOpenAtBot && action != null;
    // What the bot calls failed is over there too.
    if (!isOpenAtBot && reason.isFromBot) _desk.setClosed();
    _end(SignInFailed(id: _nextId(), reason: reason, text: text));
  }

  void _end(SignInStep step) {
    if (_at == _At.over) return;
    _at = _At.over;
    _limit?.cancel();
    _again?.cancel();
    _whole?.cancel();
    _question = null;
    _values.clear();
    if (!_endsAtBot) _finishCancel(isOver: true);
    _desk
      ..retireCodes(_codes)
      ..dropCommand()
      ..sweep.flush();
    _emit(step);
    unawaited(_changes.close());
    _over.complete();
  }

  // Small things

  void _emit(SignInStep step) {
    _step = step;
    if (!_changes.isClosed) _changes.add(step);
  }

  StepId _nextId() => StepId(++_ids);
  DateTime _in(Duration time) => _desk.now().add(time);

  void _limitTo(Duration time) {
    _limit?.cancel();
    _limit = Timer(time, () => unawaited(_onLimit()));
  }
}
