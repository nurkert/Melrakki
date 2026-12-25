// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/chats/timeline_controller.dart';
import 'package:app/src/chats/timeline_rows.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

void main() {
  final other = message('hello');
  NewAttachment file() => NewAttachment(
    kind: AttachmentKind.file,
    name: 'plan.pdf',
    bytes: Stream.value(Uint8List(5)),
  );

  test('the invented chat sends to a thread only where it may', () async {
    final timeline = FakeTimeline([other]);
    final target = SendTarget(replyTo: other.id, threadId: 'root');
    await expectLater(
      timeline.send('x', target: target),
      throwsA(isA<AccountException>()),
    );
    await expectLater(
      timeline.attachments.send([file()], target: target),
      throwsA(isA<AccountException>()),
    );
    expect(timeline.state.messages, hasLength(1));

    timeline.rights = const ChatRights(canSend: true, sendsThreads: true);
    await timeline.send('x', target: target);
    await timeline.attachments.send([file(), file()], target: target);
    expect(timeline.calls, ['send x > ${other.id} in root']);
    expect(timeline.attachments.calls, ['send 2 > ${other.id} in root']);
    final own = timeline.state.messages.take(3);
    expect([for (final m in own) m.threadId], everyElement('root'));
    expect([for (final m in own) m.replyTo?.id], [null, other.id, other.id]);
  });

  test('the invented chat tells what it knows of its threads', () async {
    final timeline = FakeTimeline([other]);
    final account = FakeAccount(chats: [chat('a')])..timelines['a'] = timeline;
    final seen = <TimelineState>[];
    final updates = timeline.states.listen(seen.add);
    addTearDown(updates.cancel);
    final history = ThreadHistory(
      rootId: 'root',
      root: null,
      messages: const [],
      hasOlder: false,
    );
    for (var i = 0; i < 2; i++) {
      // The second time nothing has changed.
      timeline
        ..unreadOf = {'root': 2}
        ..threads = {'root': history};
    }
    await account.markRead('a', lanes: {'root': other.id}, tellOthers: false);
    await pumpEventQueue();
    expect(seen, hasLength(3));
    expect(seen.last.unreadOf, {'root': 2});
    expect(seen.last.threads, {'root': history});
    expect(seen.last.readUpToOf, {'root': other.id});
    expect(seen.last.readUpTo, isNull);
  });

  test('messages of two lanes never share a block', () {
    final time = DateTime(2026, 3, 3, 12);
    List<MessageRow> rows(String? threadId) => timelineRows([
      message('b', time: time, threadId: threadId),
      message('a', time: time),
    ]);
    expect(rows(null).first.isFirst, isFalse);
    expect(rows('root').first.isFirst, isTrue);
    expect(rows('root').last.isLast, isTrue);
  });

  testWidgets('files go where the draft or the refused ones were', (
    tester,
  ) async {
    final timeline = FakeTimeline([other])
      ..rights = const ChatRights(canSend: true, sendsThreads: true);
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = FakeAccount(chats: [chat('a')])..timelines['a'] = timeline;
    await app.start();
    await app.unlock();
    final content = (app.phase as Unlocked).content;
    final watch = content.listen(timelineProvider('a'), (_, _) {});
    addTearDown(watch.close);
    await app.settle();
    final controller = content.read(timelineProvider('a').notifier);
    final drafts = content.read(draftsProvider);
    final calls = timeline.attachments.calls;

    expect(await controller.sendFiles([file()], ''), isTrue);
    expect(calls.last, 'send 1');
    drafts.reply('a', other.id, threadId: null);
    expect(await controller.sendFiles([file()], ''), isTrue);
    expect(calls.last, 'send 1 > ${other.id}');
    expect(drafts.targetOf('a'), isNull);

    drafts.setThread('a', 'root');
    expect(await controller.sendFiles([file()], ''), isTrue);
    expect(calls.last, 'send 1 in root');
    drafts.keep('a', 'a text');
    expect(await controller.send('a text'), isTrue);
    expect(timeline.calls.last, 'send a text in root');
    drafts
      ..setThread('a', null)
      ..reply('a', other.id, threadId: null);
    const refused = (
      messageIds: <String>[],
      caption: '',
      target: SendTarget(threadId: 'root'),
    );
    expect(
      await controller.sendFiles([file()], '', insteadOf: refused),
      isTrue,
    );
    expect(calls.last, 'send 1 in root');
    expect(drafts.targetOf('a')?.messageId, other.id, reason: 'it stays');
  });
}
