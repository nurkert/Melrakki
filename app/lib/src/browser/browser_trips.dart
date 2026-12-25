// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:flutter/foundation.dart';

/// What the browser shows once somebody is done there, where the app itself
/// answers it. Already in the language of the person.
@immutable
final class ReturnPage {
  const ReturnPage({
    required this.title,
    required this.done,
    required this.wrong,
  });

  final String title;

  /// Says to go back to the app.
  final String done;

  /// For an answer that nobody here waits for.
  final String wrong;
}

/// The way of one system to a page in the browser and back. Never a view inside
/// the app: it could read along, and the address could not be trusted.
abstract interface class BrowserGate {
  /// Whether an answer can still come after the program was started anew.
  bool get answersAfterRestart;

  /// Called once, before anything else. [onAnswer] says whether somebody waits
  /// for it, [onClosed] is for a person who closes the page.
  void connect({
    required bool Function(Uri answer) onAnswer,
    required void Function() onClosed,
  });

  /// Makes ready and returns the address to which a page has to lead back.
  Future<Uri> prepare(ReturnPage texts);

  /// False if there is no browser.
  Future<bool> open(Uri page);

  /// Lets nothing in any more. Can be called at any time.
  Future<void> close();
}

enum TripEnd {
  /// The person has closed the page.
  closed,
  tooLate,

  /// No browser was there.
  notOpened,
}

/// Leads a person to a page in the browser and takes the answer that comes
/// back, one at a time. It knows nothing about accounts, so that chats and mail
/// can sign in the same way.
///
/// It belongs to the app and not to the open vault: on a phone the browser
/// covers the app, which then closes everything, and a computer can be locked
/// meanwhile. The answer waits here, only in memory, until somebody with the
/// matching state takes it, or its time is over.
final class BrowserTrips extends ChangeNotifier {
  BrowserTrips(this._gate, {this.limit = const Duration(minutes: 10)}) {
    _gate.connect(
      onAnswer: _take,
      onClosed: () {
        if (_answer == null) _finish(TripEnd.closed);
      },
    );
  }

  /// Longer answers are not honest.
  static const _longest = 8000;

  final BrowserGate _gate;

  /// How long an answer is waited for, and then kept.
  final Duration limit;

  String? _state;
  Uri? _answer;

  /// One that came before anybody could say what they wait for.
  Uri? _early;
  Timer? _timer;
  TripEnd? _end;

  /// Why the last one ended without an answer.
  TripEnd? get end => _end;

  bool isUnderWay(String state) => _state == state;

  /// Ends the trip before and returns the address for the way back. Whoever
  /// does not go on to [open] has to [cancel]; the time runs from here on.
  Future<Uri> prepare(ReturnPage texts) async {
    await cancel();
    _timer = Timer(limit, () => unawaited(cancel()));
    return _gate.prepare(texts);
  }

  /// Opens [page]. Only an answer that carries [state] counts.
  Future<void> open(Uri page, {required String state}) async {
    _begin(state);
    if (!await _gate.open(page) && isUnderWay(state) && _answer == null) {
      _finish(TripEnd.notOpened);
    }
  }

  /// Once more, for somebody who has lost the page.
  Future<bool> openAgain(Uri page) => _gate.open(page);

  /// Whether the answer for [state] can still come: the trip goes on, or it was
  /// begun by the program before and the system brings the answer to this one.
  bool resume(String state) {
    if (isUnderWay(state)) return true;
    if (!_gate.answersAfterRestart) return false;
    final early = _early;
    _begin(state);
    if (early != null) _take(early);
    return true;
  }

  /// The answer for [state], once.
  Uri? take(String state) {
    if (!isUnderWay(state) || _answer == null) return null;
    final answer = _answer;
    _clear();
    return answer;
  }

  /// At once, whatever the browser does.
  Future<void> cancel() {
    _clear();
    return _gate.close();
  }

  void _begin(String state) {
    _clear();
    _state = state;
    _timer = Timer(limit, () => _finish(TripEnd.tooLate));
  }

  void _clear() {
    _timer?.cancel();
    _state = _answer = _early = _end = null;
  }

  void _finish(TripEnd end) {
    if (_state == null) return;
    _clear();
    _end = end;
    unawaited(_gate.close());
    notifyListeners();
  }

  bool _take(Uri answer) {
    if ('$answer'.length > _longest) return false;
    if (_state == null) {
      if (_gate.answersAfterRestart) _early = answer;
      return false;
    }
    final List<String>? states;
    try {
      states = answer.queryParametersAll['state'];
    } on FormatException {
      return false;
    } on ArgumentError {
      return false;
    }
    // A second answer, or one that somebody else has sent.
    if (_answer != null || states?.length != 1 || states!.single != _state) {
      return false;
    }
    _answer = answer;
    unawaited(_gate.close());
    notifyListeners();
    return true;
  }

  @override
  void dispose() {
    unawaited(cancel());
    super.dispose();
  }
}
