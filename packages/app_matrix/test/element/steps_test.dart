// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/element.dart';
import '../support/homeserver.dart';

/// The steps that later tests need, checked by what the server receives.
void main() {
  if (!isElementThere) {
    test('Element', () {}, skip: 'ELEMENT is not set');
    return;
  }

  test('Element answers in a thread and votes', () async {
    final paul = await RawUser.signUp('paul');
    final dan = await register('dan');
    final element = await ElementWeb.start();
    await element.signIn(dan);
    final room = await paul.createRoom(
      name: 'Steps',
      invite: ['@$dan:localhost'],
    );
    await element.openChat(room);

    /// The content of the event with this ID, as the server has it.
    Future<Map<String, Object?>> contentOf(String id) async =>
        (await paul.call(
              'GET',
              '/rooms/${Uri.encodeComponent(room)}/event/${Uri.encodeComponent(id)}',
            ))['content']!
            as Map<String, Object?>;

    final root = await paul.send(room, 'm.room.message', {
      'msgtype': 'm.text',
      'body': 'the beginning',
    });
    await element.message('the beginning');
    await element.openThread(root);
    final answer = await element.sendInThread('an answer in the thread');
    expect(
      (await element.readThread()).map((message) => message.text),
      containsAllInOrder(['the beginning', 'an answer in the thread']),
    );
    expect(
      (await contentOf(answer))['m.relates_to'],
      allOf(
        containsPair('rel_type', 'm.thread'),
        containsPair('event_id', root),
      ),
    );

    final poll = await paul.send(room, 'org.matrix.msc3381.poll.start', {
      'org.matrix.msc1767.text': 'Tea?',
      'org.matrix.msc3381.poll.start': {
        'kind': 'org.matrix.msc3381.poll.disclosed',
        'max_selections': 1,
        'question': {'org.matrix.msc1767.text': 'Tea?'},
        'answers': [
          {'id': 'y', 'org.matrix.msc1767.text': 'Yes, (please)'},
          {'id': 'n', 'org.matrix.msc1767.text': 'No'},
        ],
      },
    });
    await element.shows('the poll', (message) => message.id == poll);
    await element.vote('Tea?', 'Yes, (please)');
    final shown = await element.shows(
      'the vote',
      (message) => message.id == poll && message.counts.isNotEmpty,
    );
    expect(shown.counts, {'Yes, (please)': 1, 'No': 0});

    // Every message has an ID of its own, also when its text was there before.
    final theirs = await paul.send(room, 'm.room.message', {
      'msgtype': 'm.text',
      'body': 'the same',
    });
    await element.message('the same');
    final first = await element.sendText('the same');
    final second = await element.sendText('the same');
    expect({theirs, first, second}, hasLength(3));
  });

  test('a browser that dies ends the step that waits for it', () async {
    final element = await ElementWeb.start(endsWithTest: false);
    final step = expectLater(
      element
          .openChat('!nowhere:localhost')
          .timeout(const Duration(seconds: 10)),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('the browser ended: SIGKILL'),
        ),
      ),
    );
    await Future<void>.delayed(const Duration(seconds: 1));
    Process.killPid(element.browserId, ProcessSignal.sigkill);
    await step;
    await expectLater(element.end(), throwsA(isA<TestFailure>()));
  });

  test('a driver that hangs does not hold up the end of the test', () async {
    final element = await ElementWeb.start(endsWithTest: false);
    Process.killPid(element.driverId, ProcessSignal.sigstop);
    await expectLater(
      element
          .end(patience: const Duration(seconds: 2))
          .timeout(const Duration(seconds: 20)),
      throwsA(
        isA<TestFailure>().having(
          (failure) => failure.message,
          'message',
          contains('did not end'),
        ),
      ),
    );
  });
}
