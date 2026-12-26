// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Nothing but the user changes where a text goes, whatever happens around it.
import 'dart:math' as math;

import 'package:app/src/chats/drafts.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/chats/timeline_controller.dart';
import 'package:app/src/lanes/lanes_controller.dart';
import 'package:app/src/media/chosen_files.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app/src/start/local_store.dart';
import 'package:app_core/app_core.dart';
import 'package:app_player/app_player.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_sound.dart';

const _rights = ChatRights(
  canSend: true,
  canReact: true,
  canStartThread: true,
  sendsThreads: true,
);

/// One chat in which much happens, and what the user has chosen in it.
final class _Play {
  _Play(this.seed, this.box, this.account, this.settle, {this.steps = 14});

  final int seed;
  final ProviderContainer box;
  final FakeAccount account;

  /// Lets everything that was told arrive.
  final Future<void> Function() settle;
  final int steps;
  late final random = math.Random(seed);
  late final id = 'r$seed';
  var clock = DateTime.now().subtract(const Duration(hours: 9));
  final roots = <String>[];
  late final FakeTimeline line;

  /// The stable key of the first message. Null is the main lane.
  String? wanted;
  int changes = 0, choices = 0;

  Drafts get texts => box.read(draftsProvider);

  Message next() {
    clock = clock.add(Duration(seconds: random.nextInt(900)));
    final inThread = roots.isNotEmpty && random.nextInt(3) > 0;
    return message(
      'm',
      time: clock,
      threadId: inThread ? roots[random.nextInt(roots.length)] : null,
    );
  }

  FakeTimeline begin() {
    final first = <Message>[];
    for (var i = 0; i < 8; i++) {
      final message = next();
      if (message.threadId == null) roots.add(message.id);
      first.add(message);
    }
    final older = first.take(random.nextInt(4)).toList();
    return line = FakeTimeline(
      first.skip(older.length).toList().reversed.toList(),
      older: older.reversed.toList(),
    )..rights = _rights;
  }

  String? keyOf(String? thread) => thread == null
      ? null
      : line.state.messages
                .where((m) => m.id == thread || m.key == thread)
                .firstOrNull
                ?.key ??
            thread;

  void choose() {
    final tabs = box.read(lanesProvider(id)).tabs;
    String? to;
    if (random.nextBool() && tabs.isNotEmpty) {
      to = tabs[random.nextInt(tabs.length)].threadId;
    } else {
      final any =
          line.state.messages[random.nextInt(line.state.messages.length)];
      // Also of a thread whose first message is not loaded.
      to = any.threadId ?? any.id;
    }
    box.read(lanesProvider(id).notifier).choose(to);
    wanted = keyOf(to);
    choices++;
  }

  Future<void> step() async {
    final controller = box.read(timelineProvider(id).notifier);
    switch (random.nextInt(11)) {
      case 0 || 1 || 2:
        line.receive(next());
      case 3:
        await controller.loadOlder();
      case 4:
        // Another chat asks for this one, at a message.
        final all = line.state.messages;
        box
            .read(jumpProvider.notifier)
            .open(id, messageId: all[random.nextInt(all.length)].id);
      case 5:
        account.tell('a', [next()]);
      case 6:
        line.unreadOf = {
          for (final root in roots)
            if (random.nextBool()) root: 1 + random.nextInt(4),
        };
      case 7:
        line.answer =
            FakeAnswer.values[random.nextInt(FakeAnswer.values.length)];
        await line.send('own', target: controller.sendTarget);
      case 8:
        // A gap: only the newest are left.
        final all = line.state.messages;
        if (all.length > 3 && all.every((m) => !m.isMine)) {
          line.messages = all.take(3).toList();
        }
      case 9:
        texts.keep(id, random.nextBool() ? 'text' : '');
      case 10:
        final all = line.state.messages;
        final gone = all[random.nextInt(all.length)];
        if (!gone.isMine) {
          line.messages = [
            for (final m in all)
              if (m.id == gone.id) FakeTimeline.deletedForTest(m) else m,
          ];
        }
    }
  }

  Future<void> run({void Function(LanesView)? look}) async {
    expect(box.read(timelineProvider(id)).isOpen, isTrue);
    choose();
    for (var i = 0; i < steps; i++) {
      await step();
      await settle();
      final now = box.read(lanesProvider(id));
      final chosen = texts.threadOf(id);
      if (keyOf(chosen) != wanted) changes++;
      // The tab says the same as what every sender asks.
      expect(now.selected?.threadId, chosen, reason: 'seed $seed, $i');
      expect(
        box.read(timelineProvider(id).notifier).sendTarget.threadId,
        chosen,
      );
      look?.call(now);
      if (random.nextInt(6) == 0) choose();
    }
    line.answer = FakeAnswer.accepts;
    await settle();
    await box.read(timelineProvider(id).notifier).send('at last');
    final to = texts.threadOf(id);
    expect(
      line.calls.last,
      to == null ? 'send at last' : endsWith(' in $to'),
      reason: 'seed $seed: ${texts.failureOf(id)}',
    );
    expect(changes, 0, reason: 'seed $seed');
  }
}

void main() {
  // Without a screen, because thousands of frames take minutes and show nothing
  // of what is tested here. The screen has its own test below.
  test('1,000 random sequences of messages, jumps and notices change the lane '
      '0 times', () async {
    sqfliteFfiInit();
    final database = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
    );
    final account = FakeAccount(chats: [chat('a')]);
    final box = ProviderContainer(
      overrides: [
        accountProvider.overrideWithValue(account),
        localStoreProvider.overrideWithValue(await LocalStore.open(database)),
        waitingFilesProvider.overrideWithValue(WaitingFiles()),
        playerProvider.overrideWithValue(AppPlayer()),
      ],
    );
    Future<void> settle() async {
      for (var i = 0; i < 3; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    var choices = 0;
    for (var seed = 0; seed < 1000; seed++) {
      final play = _Play(seed, box, account, settle);
      account.timelines[play.id] = play.begin();
      final watch = box.listen(lanesProvider(play.id), (_, _) {});
      await settle();
      await play.run();
      choices += play.choices;
      watch.close();
    }
    expect(choices, greaterThan(2000));
    box.dispose();
    await database.close();
  });

  testWidgets(
    'nor do they on the screen, where the field always says it',
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    (tester) async {
      final app = await AppTester.create(tester);
      await app.createVault();
      app.sound = FakeSound(tester);
      app.account = FakeAccount(chats: [chat('a', name: 'Somewhere else')]);
      await app.start();
      await app.unlock();
      final box = (app.phase as Unlocked).content;
      Future<void> settle() async {
        for (var i = 0; i < 3; i++) {
          await tester.pump(const Duration(milliseconds: 300));
        }
      }

      for (var seed = 1000; seed < 1025; seed++) {
        final play = _Play(seed, box, app.account, settle, steps: 10);
        app.account.timelines[play.id] = play.begin();
        box.read(openChatProvider.notifier).open(play.id);
        await settle();
        await play.run(
          look: (now) {
            final composer = tester.widget<AppComposer>(
              find.byType(AppComposer),
            );
            final row = tester.widget<AppLaneTabs>(find.byType(AppLaneTabs));
            expect(
              composer.label,
              now.tabs.isEmpty
                  ? 'Message'
                  : now.selected!.threadId == null
                  ? 'Message in the conversation'
                  : startsWith('Reply in the thread'),
              reason: 'seed $seed',
            );
            expect(row.selected, now.selected?.key);
          },
        );
        expect(tester.takeException(), isNull, reason: 'seed $seed');
      }
      box.read(openChatProvider.notifier).open(null);
      await settle();
    },
  );
}
