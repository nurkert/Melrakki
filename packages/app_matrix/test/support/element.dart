// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'homeserver.dart';

/// Set by tool/with_element.sh.
final isElementThere = Platform.environment['ELEMENT'] != null;

/// Element Web in a browser of its own, driven by tool/element/drive.mjs.
final class ElementWeb {
  ElementWeb._(this._driver);

  /// Starts it, ends it with the test, and then checks that the browser called
  /// nothing outside this computer. Without [endsWithTest] the test calls [end].
  static Future<ElementWeb> start({bool endsWithTest = true}) async {
    final driver = await Process.start('node', [
      '../../tool/element/drive.mjs',
    ]);
    final element = ElementWeb._(driver);
    addTearDown(
      endsWithTest ? element.end : () => driver.kill(ProcessSignal.sigkill),
    );
    unawaited(
      driver.stderr.transform(utf8.decoder).forEach(element._faults.write),
    );
    element._lines = StreamIterator(
      driver.stdout.transform(utf8.decoder).transform(const LineSplitter()),
    );
    final start = element._next('the start');
    element._last = start.then((_) {}, onError: (_) {});
    element.browserId = (await start)! as int;
    return element;
  }

  final Process _driver;

  /// The process of the browser, and that of the program that drives it.
  late final int browserId;
  int get driverId => _driver.pid;

  final _faults = StringBuffer();
  late final StreamIterator<String> _lines;
  Future<void> _last = Future.value();

  Future<Map<String, Object?>> _read(String step) async {
    if (!await _lines.moveNext()) {
      throw StateError('The driver ended during $step: $_faults');
    }
    return jsonDecode(_lines.current) as Map<String, Object?>;
  }

  Future<Object?> _next(String step) async {
    final answer = await _read(step);
    if (answer['error'] case final String error) {
      throw StateError('$step: $error');
    }
    return answer['value'];
  }

  /// One step after the other, also when nobody waits for the first.
  Future<Object?> _do(String step, [Map<String, Object?> values = const {}]) {
    final result = _last.then((_) {
      _driver.stdin.writeln(jsonEncode({'do': step, ...values}));
      return _next(step);
    });
    _last = result.then((_) {}, onError: (_) {});
    return result;
  }

  /// Returns whether it wants this device confirmed before it shows anything.
  Future<bool> signIn(String user) async {
    final answer = await _do('signIn', {
      'user': user,
      'password': testPassword,
    });
    return (answer! as Map<String, Object?>)['mustConfirm']! as bool;
  }

  Future<void> confirmWithKey(String recoveryKey) =>
      _do('confirmWithKey', {'key': recoveryKey});

  /// Asks another device of the user, see [pictures] and [answer].
  Future<void> compare() => _do('compare');
  Future<String> pictures() async => (await _do('pictures'))! as String;
  Future<void> answer({required bool isSame}) =>
      _do('answer', {'isSame': isSame});

  /// Accepts the invitation if there is one.
  Future<void> openChat(String id) => _do('openChat', {'id': id});

  /// Returns the ID of the message, once the server has it.
  Future<String> sendText(String text) async =>
      (await _do('sendText', {'text': text}))! as String;

  Future<List<ElementMessage>> readTimeline() => _messages('readTimeline');

  Future<List<ElementMessage>> _messages(String step) async => [
    for (final json in (await _do(step))! as List<Object?>)
      ElementMessage._(json! as Map<String, Object?>),
  ];

  Future<void> openThread(String id) => _do('openThread', {'id': id});
  Future<String> sendInThread(String text) async =>
      (await _do('sendInThread', {'text': text}))! as String;

  /// Answers the message [id] of the open thread.
  Future<String> answerInThread(String id, String text) async =>
      (await _do('answerInThread', {'id': id, 'text': text}))! as String;
  Future<List<ElementMessage>> readThread() => _messages('readThread');

  /// Changes the own message [id] of the open thread.
  Future<void> editInThread(String id, String text) =>
      _do('editInThread', {'id': id, 'text': text});
  Future<void> reactInThread(String id, String symbol) =>
      _do('reactInThread', {'id': id, 'symbol': symbol});
  Future<void> deleteInThread(String id) => _do('deleteInThread', {'id': id});

  Future<void> vote(String question, String choice) =>
      _do('vote', {'question': question, 'choice': choice});

  /// Returns the ID of the poll, once the server has it.
  Future<String> startPoll(
    String question,
    List<String> options, {
    bool isHidden = false,
  }) async =>
      (await _do('startPoll', {
            'question': question,
            'options': options,
            'isHidden': isHidden,
          }))!
          as String;

  Future<void> endPoll(String id) => _do('endPoll', {'id': id});

  Future<void> changePoll(String id, String question) =>
      _do('changePoll', {'id': id, 'question': question});

  /// The unread messages of each chat outside of threads, by its name.
  Future<Map<String, int>> unread() async =>
      ((await _do('unread'))! as Map<String, Object?>).cast();

  /// What its overview of threads names: the chats with unread ones.
  Future<List<String>> unreadThreads() async =>
      ((await _do('unreadThreads'))! as List<Object?>).cast();

  /// Reads the chat [name] from the list, without opening it.
  Future<void> markAsRead(String name) => _do('markAsRead', {'name': name});

  /// Titles, dialogs, hints and chats that it shows, and whether [part] can be
  /// read anywhere.
  Future<List<String>> notices(String part) async =>
      ((await _do('notices', {'part': part}))! as List<Object?>).cast();

  /// Puts away one hint after the other, and returns their titles.
  Future<List<String>> putAwayHints() async =>
      ((await _do('putAwayHints'))! as List<Object?>).cast();

  /// What the settings say about encryption.
  Future<String> encryptionPage() async =>
      (await _do('encryptionPage'))! as String;

  /// Makes a new recovery key in the settings, and returns it.
  Future<String> changeRecoveryKey() async =>
      (await _do('changeRecoveryKey'))! as String;

  /// Replaces the identity of the account in the settings.
  Future<void> resetIdentity() =>
      _do('resetIdentity', {'password': testPassword});

  /// Writes down what is on the screen, if ELEMENT_PICTURES names a folder.
  Future<void> look(String name) => _do('look', {'name': name});

  /// How often it asked for addresses that contain [part].
  Future<int> calls(String part) async =>
      (await _do('calls', {'part': part}))! as int;

  Future<void> switchOn({
    List<String> settings = const [],
    List<String> experiments = const [],
  }) => _do('switchOn', {'settings': settings, 'experiments': experiments});

  Future<void> reload() => _do('reload');

  /// Believes the field [name] of an event more than the time from the server.
  Future<void> takeTimesFrom(String name) =>
      _do('takeTimesFrom', {'name': name});

  /// Element believes that the homeserver makes previews of links.
  Future<void> offerPreviews() => _do('offerPreviews');

  /// Waits for a message of the open chat that [fits].
  Future<ElementMessage> shows(
    String what,
    bool Function(ElementMessage message) fits,
  ) => _shows(what, fits, readTimeline);

  /// The same for the open thread.
  Future<ElementMessage> showsInThread(
    String what,
    bool Function(ElementMessage message) fits,
  ) => _shows(what, fits, readThread);

  Future<ElementMessage> _shows(
    String what,
    bool Function(ElementMessage message) fits,
    Future<List<ElementMessage>> Function() read,
  ) async {
    try {
      return await eventually(
        '$what in Element',
        () async => (await read()).where(fits).firstOrNull,
      );
    } on StateError {
      await _do('look', {'name': what});
      rethrow;
    }
  }

  Future<ElementMessage> message(String text) =>
      shows(text, (message) => message.text == text);

  /// Fails instead of waiting for ever: no timeout of a test ends this.
  Future<void> end({Duration patience = const Duration(minutes: 1)}) =>
      _finish().timeout(
        patience,
        onTimeout: () async {
          // The browser ends with it, and tool/with_element.sh tidies up.
          _driver.kill(ProcessSignal.sigkill);
          await _driver.exitCode;
          fail('The driver did not end in $patience: $_faults');
        },
      );

  Future<void> _finish() async {
    await _last;
    await _driver.stdin.close();
    final last = await _read('the end');
    expect(await _driver.exitCode, 0, reason: '$last $_faults');
    final addresses = last['called']! as List<Object?>;
    expect(addresses, isNotEmpty);
    expect(addresses, everyElement(startsWith('127.0.0.1:')));
  }
}

/// What Element shows of an event.
final class ElementMessage {
  ElementMessage._(Map<String, Object?> json)
    : id = json['id']! as String,
      sender = json['sender'] as String?,
      text = json['text']! as String,
      quote = json['quote'] as String?,
      summary = json['summary'] as String?,
      reactions = (json['reactions']! as List<Object?>).join(' '),
      pictures = (json['pictures']! as List<Object?>).cast(),
      choices = (json['choices']! as List<Object?>).cast();

  final String id;
  final String? sender;

  /// Everything that can be read in it, also a preview or a poll.
  final String text;

  /// What it shows of the message that it answers.
  final String? quote;

  /// What stands below the first message of a thread.
  final String? summary;

  /// The symbols below it, with how many people chose them.
  final String reactions;

  /// Only those that were loaded and are visible.
  final List<Map<String, Object?>> pictures;

  /// The choices of a poll in the words of a screen reader.
  final List<String> choices;

  /// The votes of each choice.
  Map<String, int> get counts => {
    for (final choice in choices)
      if (RegExp(r'^Option \d+, (.*?), (?:winning option, )?(\d+) votes?$')
              .firstMatch(choice)
          case final match?)
        match[1]!: int.parse(match[2]!),
  };

  @override
  String toString() => '$sender: $text $pictures $choices';
}
