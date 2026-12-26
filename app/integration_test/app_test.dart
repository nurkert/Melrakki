// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The app on a real system against a real Matrix server, with an invented
// account. tool/test_real_app.sh runs it three times: the second process finds
// what the first one left, and the third is a workplace device.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show ImageByteFormat, PictureRecorder;

import 'package:app/src/app.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/chat_list.dart';
import 'package:app/src/home/conversation_view.dart';
import 'package:app/src/media/send_dialog.dart';
import 'package:app/src/polls/poll_dialog.dart';
import 'package:app/src/shared/action_button.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app/src/start/environment.dart';
import 'package:app/src/workplace/kept_chats_dialog.dart';
import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/native_library.dart';
import 'package:app_matrix/pictures.dart';
import 'package:app_matrix/testing.dart';
import 'package:app_player/app_player.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart';
import 'package:app_vault/testing.dart' show testKey;
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';

import '../../packages/app_matrix/test/support/disk_search.dart';
import '../../packages/app_matrix/test/support/kept_tables.dart';
import 'support/files_with.dart';
import 'support/generated_voice.dart';

const homeserver = String.fromEnvironment('HOMESERVER');
const run = String.fromEnvironment('RUN');

/// In every message, so that it can be searched for everywhere.
const marker = 'zebrafinch';
const passphrase = 'invented words for a test';
const password = 'invented-password-of-a-test';

/// The name of a field that tells tool/check_accessibility.swift to stop.
const readUntil = 'The test is over';

final folder = Directory('${Directory.systemTemp.path}/app-test-$run');
final vaultFolder = Directory('${folder.path}/vault');
final note = File('${folder.path}/recovery');

void main() {
  // Every frame is drawn, as for people who use the app. See the same line in
  // player_test.dart for what can happen otherwise.
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  final isSecondRun = note.existsSync();
  setUpAll(() async {
    expect(homeserver, isNotEmpty, reason: 'use tool/test_real_app.sh');
    folder.createSync(recursive: true);
  });

  _testApp('first run', skip: isSecondRun, (tester) async {
    final names = [
      for (final n in ['anna', 'ben']) await _register(n),
    ];
    final app = _App(tester);
    await app.start();

    // First start.
    expect(app.phase, isA<FirstStart>());
    await app.press('Get started');
    await tester.enterText(find.byType(EditableText).first, passphrase);
    await tester.enterText(find.byType(EditableText).last, passphrase);
    await app.press('Continue');
    final key = tester.widget<AppKeySheet>(find.byType(AppKeySheet)).text;
    await app.press('I have written it down');
    expect(vaultFolder.existsSync(), isFalse);
    await tester.enterText(find.byType(EditableText), key);
    await app.press('Finish');

    // Sign-in.
    await app.waitFor(find.text('Server or Matrix ID'));
    await tester.enterText(find.byType(EditableText), homeserver);
    await app.press('Continue');
    await app.waitFor(find.text('User name'));
    await tester.enterText(find.byType(EditableText).first, names.first);
    await tester.enterText(find.byType(EditableText).last, 'wrong');
    await app.press('Sign in');
    await app.waitFor(find.textContaining('is not right'));
    await tester.enterText(find.byType(EditableText).last, password);
    await app.press('Sign in');

    // The identity of the new account, with a key of its own.
    await app.press('Set up');
    await app.waitFor(find.byType(AppKeySheet));
    final accountKey = tester
        .widget<AppKeySheet>(find.byType(AppKeySheet))
        .text;
    expect(accountKey, isNot(key));
    await app.press('I have written it down');
    await tester.enterText(find.byType(EditableText), accountKey);
    await app.press('Set up');
    final ready = find.text('This device is confirmed');
    await app.waitForValue(
      () => [ready, find.byType(AppDialog)].any((f) => f.evaluate().isNotEmpty)
          ? true
          : null,
    );
    // Whether the server asks for the password again is up to its version.
    if (find.byType(AppDialog).evaluate().isNotEmpty) {
      await tester.enterText(find.byType(EditableText).last, password);
      await app.press('Continue');
    }
    await app.waitFor(ready);
    await app.waitFor(find.textContaining('Encrypted on your server'));
    await app.press('Done');
    final keys = [
      key,
      for (final between in ['-', ' ', '']) accountKey.split('-').join(between),
    ];

    // The window may have any width, so only what is always there is used.
    await app.waitFor(find.text('New chats appear here.'));

    // Somebody else with the same app, but without a screen.
    final ben = await _sideDoor(names.last);

    // A new chat and a message in each direction.
    await app.shortcut(LogicalKeyboardKey.keyE);
    await tester.enterText(
      find
          .descendant(
            of: find.byType(AppDialog),
            matching: find.byType(EditableText),
          )
          .first,
      names.last,
    );
    // Found by the exact name, although no list shows them.
    final found = find.descendant(
      of: find.byType(AppDialog),
      matching: find.textContaining('@${names.last}:'),
    );
    await app.waitFor(found);
    await tester.tap(found);
    await tester.pump();
    await app.waitFor(find.byType(AppComposer));
    while (!await ben.join()) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // The sender has to learn that the other side can read. Another notice, above
    // the chats, asks about notifications where the system wants to be asked.
    await app.waitFor(
      find.descendant(
        of: find.byType(ConversationView),
        matching: find.byType(AppNotice),
      ),
      isGone: true,
    );
    await app.send('$marker one');
    await app.waitFor(find.text('Waiting to be sent'), isGone: true);
    expect(find.text('Not sent'), findsNothing);
    await app.waitForValue(
      () => ben.texts.contains('$marker one') ? true : null,
    );
    await ben.send('$marker two');
    await app.waitFor(find.text('$marker two'));

    // An answer, a reaction and a change, as the other side gets them.
    await app.act(LogicalKeyboardKey.keyA);
    await app.waitFor(find.byType(AppReplyBar));
    await app.send('$marker answer');
    await app.waitForValue(
      () => ben.answeredBy('$marker answer') == '$marker two' ? true : null,
    );
    await app.act(LogicalKeyboardKey.keyR);
    await app.tap(find.text('👍').hitTestable());
    await app.waitForValue(
      () => ben.reactionsTo('$marker two').contains('👍') ? true : null,
    );
    await app.act(LogicalKeyboardKey.keyB);
    await app.waitFor(find.byType(AppReplyBar));
    await app.send('$marker changed');
    await app.waitForValue(
      () => ben.versionsOf('$marker changed').firstOrNull == '$marker answer'
          ? true
          : null,
    );
    await app.waitFor(find.text('Waiting to be sent'), isGone: true);
    expect(find.text('Not sent'), findsNothing);

    // A poll. What was begun outlasts the lock, and nobody can read it.
    Finder field(int i) => find
        .descendant(
          of: find.byType(PollDialog),
          matching: find.byType(EditableText),
        )
        .at(i);
    await app.shortcut(LogicalKeyboardKey.keyY, shift: true);
    await app.waitFor(find.byType(PollDialog));
    for (final (i, words) in ['question', 'yes'].indexed) {
      await tester.enterText(field(i), '$marker $words');
      await tester.pump(const Duration(milliseconds: 100));
    }
    await app.shortcut(LogicalKeyboardKey.keyL, shift: true);
    expect(app.phase, isA<Locked>());
    await app.closed();
    _expectNothingReadable([...names, ...keys, passphrase]);
    await app.unlock();
    // The field is there before the conversation is, and a poll needs both.
    await app.waitFor(find.text('$marker two'));
    await app.shortcut(LogicalKeyboardKey.keyY, shift: true);
    await app.waitFor(find.byType(PollDialog));
    expect(
      tester.widget<EditableText>(field(0)).controller.text,
      '$marker question',
    );
    await tester.enterText(field(2), '$marker no');
    await app.press('Start poll');
    await app.waitFor(find.byType(PollDialog), isGone: true);
    AppPoll? card() =>
        tester.widgetList<AppPoll>(find.byType(AppPoll)).firstOrNull;
    await app.waitForValue(card);
    card()!.options.first.onPressed!();
    await app.waitForValue(
      () => (card()?.options.first.isOwn ?? false) && !card()!.isWaiting
          ? true
          : null,
    );
    final answered = await app.openChat();
    PollTally? tally() => answered.state.messages
        .map((m) => m.content)
        .whereType<PollContent>()
        .firstOrNull
        ?.tally;
    await app.waitForValue(
      () => (tally()?.voterCount ?? 0) == 1 && !tally()!.isOwnSending
          ? true
          : null,
    );
    await answered.close();
    _expectNothingReadable([...names, ...keys, passphrase]);

    // A picture, dropped into the window as a file of this computer. It is
    // drawn again before it goes out.
    final drawing = File('${folder.path}/$marker.png');
    drawing.writeAsBytesSync(await _drawing());
    (app.phase as Unlocked).content.read(fileDropsProvider).drop([
      drawing.path,
    ]);
    await app.waitFor(find.byType(SendDialog));
    await tester.enterText(
      find.descendant(
        of: find.byType(SendDialog),
        matching: find.byType(EditableText),
      ),
      '$marker caption',
    );
    await app.press('Send');
    await app.waitFor(find.byType(SendDialog), isGone: true);
    // What waits to be sent is in the vault, and needs the file no longer.
    drawing.deleteSync();
    await app.waitFor(find.text('$marker caption'));
    await app.waitFor(find.text('Waiting to be sent'), isGone: true);
    await app.waitFor(find.textContaining('Being sent, '), isGone: true);
    expect(find.textContaining('Not sent'), findsNothing);
    final got = await app.waitForFile(() => ben.loadFile('$marker.png'));
    expect(got.sublist(1, 4), 'PNG'.codeUnits);
    final shown = find.descendant(
      of: find.byType(AppTimelineView),
      matching: find.byWidgetPredicate(
        (w) => w is AppPicture && w.image != null,
      ),
    );
    await app.waitFor(shown);
    await app.tap(shown);
    await app.waitFor(find.byType(AppViewer));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.waitFor(find.byType(AppViewer), isGone: true);

    // A file there, and one back. The library that encrypts them is loaded once
    // more in a helper, from where this app has it.
    final timeline = await app.openChat();
    await timeline.attachments.send([
      NewAttachment(
        kind: AttachmentKind.file,
        name: '$marker.txt',
        bytes: Stream.value(_file('there')),
      ),
    ]);
    await app.waitFor(find.textContaining('$marker.txt'));
    expect(
      await app.waitForFile(() => ben.loadFile('$marker.txt')),
      _file('there'),
    );
    await app.waitFor(find.text('Waiting to be sent'), isGone: true);
    expect(find.text('Not sent'), findsNothing);
    await ben.sendFile('$marker back.txt', _file('back'));
    expect(
      await app.waitForFile(
        () => TestPerson.loadFrom(timeline, '$marker back.txt'),
      ),
      _file('back'),
    );
    await timeline.close();

    // A voice message, sent, received and played. Its sound is generated, and
    // nobody hears it.
    await app.waitFor(find.textContaining('$marker back.txt'));
    await app.shortcut(LogicalKeyboardKey.keyR, shift: true);
    await app.waitFor(_isRecording);
    await tester.pump(const Duration(seconds: 2));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.waitFor(find.byType(AppVoiceRecorder), isGone: true);
    await app.waitFor(find.byType(AppVoiceMessage));
    await app.waitFor(find.text('Waiting to be sent'), isGone: true);
    await app.waitFor(find.textContaining('Being sent, '), isGone: true);
    expect(find.textContaining('Not sent'), findsNothing);
    final voice = await app.waitForFile(ben.loadVoice);
    expect(voice.take(4), 'OggS'.codeUnits);
    await ben.sendVoice(voice, const Duration(seconds: 2));
    final voices = find.byType(AppVoiceMessage);
    await app.waitForValue(() => voices.evaluate().length == 2 ? true : null);
    final received = find.byWidgetPredicate(
      (w) => w is AppVoiceMessage && !w.onAccent,
    );
    expect(tester.widget<AppVoiceMessage>(received).isUnheard, isTrue);
    await app.tap(
      find.descendant(of: received, matching: find.byType(AppPlayButton)),
    );
    await app.waitForValue(
      () => tester.widget<AppVoiceMessage>(received).value > 0.1 ? true : null,
    );
    await app.waitForValue(
      () => tester.widget<AppVoiceMessage>(received).isPlaying ? null : true,
    );
    expect(tester.widget<AppVoiceMessage>(received).warning, isNull);
    expect(tester.widget<AppVoiceMessage>(received).isUnheard, isFalse);
    // The lock keeps what is being recorded, but not where others can read it.
    await app.shortcut(LogicalKeyboardKey.keyR, shift: true);
    await app.waitFor(_isRecording);
    await tester.pump(const Duration(seconds: 1));
    await app.shortcut(LogicalKeyboardKey.keyL, shift: true);
    expect(app.phase, isA<Locked>());
    await app.closed();
    _expectNothingReadable([...names, ...keys, passphrase, ..._recorded]);
    expect(
      filesWith([
        Uint8List.sublistView(voice, voice.length ~/ 2, voice.length ~/ 2 + 48),
      ], writableFolders()),
      isEmpty,
    );
    await app.unlock();
    await app.waitFor(
      find.byWidgetPredicate(
        (w) => w is AppVoiceRecorder && w.state == AppRecorderState.resting,
      ),
    );
    await app.tap(
      find
          .descendant(
            of: find.byType(AppVoiceRecorder),
            matching: find.byType(AppIconButton),
          )
          .first,
    );
    await app.waitFor(find.byType(AppVoiceRecorder), isGone: true);
    // The recording lies in the vault, the messages come from the account, which
    // can take longer after the lock.
    await app.waitForValue(() => voices.evaluate().length == 2 ? true : null);

    // An invitation. Where the window is narrow, the list is a step back.
    final anna = (app.phase as Unlocked).content
        .read(accountProvider)
        .identity!
        .userId;
    final group = await ben.inviteToGroup('$marker group', anna);
    final accept = find.widgetWithText(AppButton, 'Accept').hitTestable();
    if (find.byType(ChatList).evaluate().isEmpty) {
      await app.tap(find.byType(BackCorner));
    }
    await app.tap(accept);
    while (!await ben.isJoined(group, anna)) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await app.waitFor(find.byType(AppComposer));
    // One fades into the other.
    await app.waitFor(find.byType(AppRequest), isGone: true);
    // Back to the other chat, which is below it.
    await app.step(LogicalKeyboardKey.arrowDown);
    await app.waitFor(find.text('$marker.txt'));

    // Both compare who they are.
    await app.tap(find.byType(AppTitlePill));
    await app.tap(find.widgetWithText(AppRow, 'Not compared yet'));
    await app.press('Compare with pictures');
    await app.waitFor(find.byType(AppComparedPictures));
    await app.press('They are the same');
    await app.waitFor(find.textContaining('You are really writing with'));
    await app.press('Done');
    await app.waitFor(find.textContaining('You have compared'));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.waitFor(find.widgetWithText(AppRow, 'Compared'));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.waitFor(find.byType(AppDialog), isGone: true);
    await tester.enterText(find.byType(EditableText).last, '$marker draft');

    // Locked, nothing is on the screen or readable on the disk.
    await app.shortcut(LogicalKeyboardKey.keyL, shift: true);
    expect(app.phase, isA<Locked>());
    expect(find.textContaining(marker), findsNothing);
    await app.closed();
    _expectNothingReadable([...names, ...keys, passphrase]);

    await app.unlock();
    await app.waitFor(find.text('$marker.txt'));
    await app.scrollTo(find.text('$marker two'), -60);
    await app.scrollTo(find.text('$marker one'), -60);
    expect(find.text('$marker draft'), findsOneWidget);
    // Also while it is open.
    _expectNothingReadable([...names, ...keys, passphrase]);

    await app.scrollTo(find.text('$marker.txt'), 60);

    // From the group, which is above or below it, to a message in this chat.
    await app.step(LogicalKeyboardKey.arrowUp);
    final isHere = find.byWidgetPredicate(
      (w) => w is AppFileRow && w.name == '$marker.txt',
    );
    if (isHere.evaluate().isNotEmpty) {
      await app.step(LogicalKeyboardKey.arrowDown);
    }
    await app.waitFor(isHere, isGone: true);
    await app.shortcut(LogicalKeyboardKey.keyF, shift: true);
    await app.type(find.byType(AppSearchField), '$marker tw');
    await app.tap(find.byType(AppSearchHit));
    await app.waitFor(
      find.descendant(
        of: find.byType(AppBubble),
        matching: find.text('$marker two'),
      ),
    );
    // And from one to the next in it.
    await app.shortcut(LogicalKeyboardKey.keyF);
    await app.type(find.byType(AppFindBar), marker);
    Future<void> isAt(int place) => app.waitForValue(
      () =>
          tester
              .widget<AppFindBar>(find.byType(AppFindBar))
              .count
              .startsWith('$place of ')
          ? true
          : null,
    );
    await isAt(1);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await isAt(2);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.waitFor(find.byType(AppFindBar), isGone: true);
    expect(find.text('$marker draft'), findsOneWidget);
    _expectNothingReadable([...names, ...keys, passphrase]);

    // Other keys for the palette, for the second run as well.
    await app.shortcut(LogicalKeyboardKey.keyK);
    await app.type(_palette, 'keyboard shortcuts');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.tap(find.byType(AppKeyRecorder));
    await app.shortcut(LogicalKeyboardKey.keyJ, shift: true);
    await app.waitFor(find.textContaining('is now on'));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.waitFor(find.byType(AppDialog), isGone: true);

    await ben.close();
    await app.end();
    note.writeAsStringSync('done');
  });

  _testApp('second run', skip: !isSecondRun, (tester) async {
    final app = _App(tester);
    await app.start();
    expect(app.phase, isA<Locked>());
    await tester.enterText(find.byType(EditableText), 'wrong');
    await app.press('Unlock');
    await app.waitFor(find.text('That passphrase is not right.'));
    await app.unlock();
    await app.waitFor(find.text('$marker.txt'));
    await app.scrollTo(find.text('$marker two'), -60);
    await app.scrollTo(find.text('$marker one'), -60);
    expect(find.text('$marker draft'), findsOneWidget);
    final timeline = await app.openChat();
    for (final (name, words) in [('', 'there'), (' back', 'back')]) {
      expect(
        await app.waitForFile(
          () => TestPerson.loadFrom(timeline, '$marker$name.txt'),
        ),
        _file(words),
      );
    }
    await timeline.close();
    // Long enough for tool/check_accessibility.swift to read this screen.
    await tester.pump(const Duration(seconds: 2));
    await app.send('$marker three');
    await app.waitFor(find.text('Waiting to be sent'), isGone: true);
    expect(find.text('Not sent'), findsNothing);

    // The keys that were changed in the first run.
    await app.shortcut(LogicalKeyboardKey.keyJ, shift: true);
    await app.waitFor(_palette);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.waitFor(_palette, isGone: true);

    // The backup has every key, so nothing is lost and nothing asked.
    await app.shortcut(LogicalKeyboardKey.keyA, shift: true);
    await app.press('Sign out');
    await app.press('Sign out');
    final lose = find.widgetWithText(AppButton, 'Sign out and lose them');
    await app.waitForValue(
      () =>
          lose.evaluate().isNotEmpty ||
              find.text('Server or Matrix ID').evaluate().isNotEmpty
          ? true
          : null,
    );
    if (lose.evaluate().isNotEmpty) await app.tap(lose);
    await app.waitFor(find.text('Server or Matrix ID'));
    _expectNothingReadable([passphrase]);
    await app.end();
    folder.deleteSync(recursive: true);
  });

  _testApp('workplace run', skip: isSecondRun, (tester) async {
    final since = DateTime.now().subtract(const Duration(seconds: 2));
    final names = [
      for (final n in ['anna', 'ben']) await _register(n),
    ];
    // The app does this when it starts, and the others are here before it.
    await loadEncryptionLibrary();
    final [anna, ben] = [for (final name in names) await _sideDoor(name)];
    // Anna is in three chats, of which one is never chosen here.
    final token = await _tokenOf(names.first);
    final me = (await _call('GET', '/account/whoami', token))['user_id']!;
    final chats = {
      for (final name in ['kept', 'out', 'never'])
        name: await ben.inviteToGroup('$marker $name', '$me'),
    };
    for (final MapEntry(key: name, value: chat) in chats.entries) {
      await _call('POST', '/join/${Uri.encodeComponent(chat)}', token);
      await ben.sendTo(chat, '$marker $name before');
    }

    // The control: the search for files knows where the app can write.
    for (final place in [folder, Directory.systemTemp]) {
      final file = File('${place.path}/control-$run');
      file.writeAsStringSync(
        '$marker ${base64Encode(utf8.encode(marker))} '
        '${utf8.encode(marker).map((b) => b.toRadixString(16)).join()}',
      );
      expect(
        findWritten([Mark('it', marker)], since)['it'],
        containsAll([
          for (final spelling in ['utf8', 'base64', 'hex'])
            '${file.path} $spelling',
        ]),
      );
      file.deleteSync();
    }

    final app = _App(tester);
    await app.start();
    expect(app.phase, isA<FirstStart>());
    await app.press('Somebody else manages this device');
    await app.press('Continue');
    await tester.enterText(find.byType(EditableText).first, passphrase);
    await tester.enterText(find.byType(EditableText).last, passphrase);
    await app.press('Continue');
    final key = tester.widget<AppKeySheet>(find.byType(AppKeySheet)).text;
    await app.press('I have written it down');
    await tester.enterText(find.byType(EditableText), key);
    await app.press('Finish');
    await app.waitFor(find.text('Server or Matrix ID'));
    await tester.enterText(find.byType(EditableText), homeserver);
    await app.press('Continue');
    await app.waitFor(find.text('User name'));
    await tester.enterText(find.byType(EditableText).first, names.first);
    await tester.enterText(find.byType(EditableText).last, password);
    await app.press('Sign in');
    // Nobody writes to a device that is not confirmed. Anna's other one agrees.
    await app.press('Compare with another device');
    await app.press('They are the same');
    await app.waitFor(find.textContaining('nobody is between them'));
    await app.tap(find.widgetWithText(AppButton, 'Done').last);
    await app.press('Done');

    final marks = [
      Mark('marker', marker),
      for (final name in names) Mark(name, name),
      Mark('passphrase', passphrase),
      Mark('key', key),
      for (final MapEntry(key: name, value: id) in chats.entries)
        Mark('chat $name', id),
    ];
    void expectNothingReadable(String when) {
      expect(findWritten(marks, since), isEmpty, reason: when);
      final left = [
        for (final entry in vaultFolder.parent.listSync(recursive: true))
          if (entry is File && !entry.path.contains('/other-'))
            entry.path.substring(folder.path.length + 1),
      ];
      expect(left, contains('vault/${VaultSession.mainDatabase}'));
      for (final file in left) {
        expect(
          keptFiles.keys.any((name) => fitsKept(name, file)),
          isTrue,
          reason: '$howToList $file',
        );
        if (app.phase is Locked) {
          expect(file, isNot(matches(RegExp(r'-(wal|shm)$'))), reason: when);
        }
      }
    }

    /// Which chats the vault knows, opened as the app does it.
    Future<Set<String>> inVault() async {
      final text = await _rowsOf(app);
      return {
        for (final MapEntry(key: name, value: id) in chats.entries)
          if (text.contains(id) || text.contains('$marker $name')) name,
      };
    }

    // Nothing is here until it is chosen.
    await app.waitFor(find.text('Nothing is stored here yet'));
    expect(find.textContaining(marker), findsNothing);
    await app.lock();
    expect(await inVault(), isEmpty);
    expectNothingReadable('with no chat');
    await app.unlock();
    await app.waitFor(find.text('Nothing is stored here yet'));
    await app.press('Choose chats');
    Finder row(String name) => find.descendant(
      of: find.byType(KeptChatsDialog),
      matching: find.widgetWithText(AppPersonRow, '$marker $name'),
    );
    bool isChosen(String name) =>
        tester.widget<AppPersonRow>(row(name)).isChosen ?? false;
    await app.waitFor(row('never'));
    for (final name in ['kept', 'out']) {
      await app.tap(row(name));
      await app.waitForValue(() => isChosen(name) ? true : null);
    }
    expect(isChosen('never'), isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.waitFor(find.byType(KeptChatsDialog), isGone: true);

    // A little work with both, while the third one goes on elsewhere.
    for (final name in ['out', 'kept']) {
      final content = (app.phase as Unlocked).content;
      content.read(openChatProvider.notifier).open(chats[name]);
      await app.waitFor(find.byType(AppComposer));
      for (final MapEntry(key: other, value: chat) in chats.entries) {
        await ben.sendTo(chat, '$marker $other while $name');
      }
      await app.waitFor(find.text('$marker $name while $name'));
      await app.send('$marker $name from here');
      await app.waitFor(find.text('Waiting to be sent'), isGone: true);
      expect(find.text('Not sent'), findsNothing);
      await tester.enterText(
        find.byType(EditableText).last,
        '$marker $name draft',
      );
    }
    expectNothingReadable('while it is used');
    await app.lock();
    expect(await inVault(), {'kept', 'out'});
    expectNothingReadable('locked');

    // One is taken out.
    await app.unlock();
    await app.waitFor(find.textContaining('$marker kept'));
    await _runAction(app, AppAction.openWorkplaceChats);
    await app.waitFor(row('out'));
    await app.tap(row('out'));
    // It has a draft, so the question says what is lost.
    await app.press('Remove anyway');
    // Its name went as well. The row comes back once the server has told it.
    await app.waitForValue(
      () => row('out').evaluate().isEmpty || isChosen('out') ? null : true,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.waitFor(find.byType(KeptChatsDialog), isGone: true);
    await ben.sendTo(chats['out']!, '$marker out too late');
    await ben.sendTo(chats['kept']!, '$marker kept at last');
    await app.waitFor(find.text('$marker kept at last'));
    expect(find.textContaining('$marker out'), findsNothing);
    await app.lock();
    expect(await inVault(), {'kept'});
    expectNothingReadable('after a chat was taken out');

    // The user ends every session from elsewhere.
    await app.unlock();
    await app.waitFor(find.textContaining('$marker kept'));
    await _call('POST', '/logout/all', token);
    await app.waitFor(find.textContaining('$marker kept'), isGone: true);
    await app.waitForValue(
      () => switch (app.phase) {
        Unlocked(:final content)
            when const {
              AccountState.ended,
              AccountState.signedOut,
            }.contains(content.read(accountProvider).state) =>
          true,
        _ => null,
      },
    );
    await app.lock();
    expect(await inVault(), isEmpty);
    final text = await _rowsOf(app);
    for (final name in names) {
      expect(text, isNot(contains(name)));
    }
    expectNothingReadable('signed out from elsewhere');

    await ben.close();
    await anna.close();
    await app.end();
    folder.deleteSync(recursive: true);
  });
}

/// Without a tree for screen readers from the start, as in the app itself.
/// [testWidgets] keeps one by default. Somebody who switches it on later then
/// gets from Flutter only what changes from there, and the desktop never shows
/// it or crashes.
void _testApp(String name, WidgetTesterCallback run, {required bool skip}) =>
    testWidgets(name, run, skip: skip, semanticsEnabled: false);

final _isRecording = find.byWidgetPredicate(
  (w) => w is AppVoiceRecorder && w.state == AppRecorderState.recording,
);

/// What stands in every recording, also where it is written as text.
final _recorded = [
  'OpusHead',
  'OpusTags',
  for (var i = 0; i < 3; i++)
    base64Encode(utf8.encode('${' ' * i}OpusHead')).substring(4, 10),
];

final _palette = find.byWidgetPredicate((w) => w is AppPalette);

/// More than one piece of the store, with the marker all over it.
Uint8List _file(String words) => utf8.encode('$marker $words ' * 100000);

Future<Uint8List> _drawing() async {
  final recorder = PictureRecorder();
  Canvas(recorder).drawCircle(const Offset(300, 200), 150, Paint());
  final picture = recorder.endRecording();
  final image = await picture.toImage(600, 400);
  final data = await image.toByteData(format: ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

final _primary = Platform.isMacOS
    ? LogicalKeyboardKey.metaLeft
    : LogicalKeyboardKey.controlLeft;

Future<String> _register(String prefix) async {
  final name = '$prefix-${DateTime.now().microsecondsSinceEpoch}';
  final response = await http.post(
    Uri.parse('$homeserver/_matrix/client/v3/register'),
    body: jsonEncode({
      'username': name,
      'password': password,
      'inhibit_login': true,
      'auth': {'type': 'm.login.dummy'},
    }),
  );
  expect(response.statusCode, 200);
  return name;
}

var _sideDoors = 0;

/// The same app without a screen, for somebody else or on another device.
Future<TestPerson> _sideDoor(String name) async {
  final key = await testKey();
  // Without the name, which one run searches for in the names of files too.
  final number = _sideDoors++;
  return TestPerson.signIn(
    server: Uri.parse(homeserver),
    user: name,
    password: password,
    openDatabase: (file) =>
        EncryptedDatabase.open('${folder.path}/other-$number-$file.db', key),
    loadLibrary: loadEncryptionLibrary,
  );
}

Future<Map<String, Object?>> _call(
  String method,
  String path, [
  String? token,
  Object? body,
]) async {
  final request =
      http.Request(method, Uri.parse('$homeserver/_matrix/client/v3$path'))
        ..headers.addAll({if (token != null) 'authorization': 'Bearer $token'})
        ..body = method == 'GET' ? '' : jsonEncode(body ?? {});
  final response = await http.Response.fromStream(await request.send());
  expect(response.statusCode, 200);
  return jsonDecode(response.body) as Map<String, Object?>;
}

/// Of another session, which has nothing but this.
Future<String> _tokenOf(String name) async =>
    (await _call('POST', '/login', null, {
          'type': 'm.login.password',
          'identifier': {'type': 'm.id.user', 'user': name},
          'password': password,
        }))['access_token']!
        as String;

/// Every value in every database of the locked vault, opened as the app does.
Future<String> _rowsOf(_App app) async {
  final session = await app.vault.unlockWithPassphrase(passphrase);
  final text = StringBuffer();
  for (final key in keptTables.keys) {
    final name = key == 'app' ? VaultSession.mainDatabase : key;
    // Opening it would create one that is not there.
    expect(File('${vaultFolder.path}/$name').existsSync(), isTrue);
    final database = await session.openDatabase(name);
    for (final table in await database.query(
      'sqlite_master',
      where: "type = 'table' AND sql NOT LIKE 'CREATE VIRTUAL%'",
    )) {
      for (final row in await database.query('${table['name']}')) {
        text.writeln(
          '$name.${table['name']} '
          '${row.values.map((v) => v is Uint8List ? latin1.decode(v) : v)}',
        );
      }
    }
  }
  await session.lock();
  return '$text';
}

Future<void> _runAction(_App app, AppAction action) async {
  final context = app.tester.element(find.byType(AppSplit).first);
  ActionScope.registryOf(context).run(action);
  await app.tester.pump(const Duration(milliseconds: 600));
}

/// Searches every file of the vault, in both encodings a database can use.
void _expectNothingReadable(List<String> secrets) {
  final files = vaultFolder.listSync(recursive: true).whereType<File>();
  expect(files.length, greaterThan(2));
  for (final file in files) {
    final content = latin1.decode(file.readAsBytesSync());
    for (final secret in [marker, homeserver, password, ...secrets]) {
      final wide = String.fromCharCodes([
        for (final unit in secret.codeUnits) ...[unit, 0],
      ]);
      expect(content.contains(secret), isFalse, reason: file.path);
      expect(content.contains(wide), isFalse, reason: file.path);
    }
  }
}

final class _App {
  _App(this.tester);

  final WidgetTester tester;
  final container = ProviderContainer(
    overrides: [
      environmentProvider.overrideWithValue(
        AppEnvironment(
          openPlayer: () =>
              AppPlayer(microphone: GeneratedVoice.new, isSilent: true),
          openVault: (prompt) => platformVault(vaultFolder, prompt),
          openAccount: (profile, openDatabase, openSearchIndex) =>
              MatrixAccount.open(
                profile: profile,
                openDatabase: openDatabase,
                openSearchIndex: openSearchIndex,
                preparePicture: redrawnPicture,
                loadLibrary: loadEncryptionLibrary,
                // Only the throwaway server on this computer has no certificate.
                allowLoopbackHttp: true,
              ),
        ),
      ),
    ],
  );

  AppPhase get phase => container.read(appControllerProvider);
  AppController get _controller =>
      container.read(appControllerProvider.notifier);

  Future<void> start() async {
    // Otherwise the keyboard of the system answers as well and can put back
    // what was in a field before.
    tester.testTextInput.register();
    addTearDown(tester.testTextInput.unregister);
    // Somebody may work in other windows meanwhile. When this one is left, the
    // field loses the keyboard, and what the test types next is lost.
    SystemChannels.lifecycle.setMessageHandler((_) async => null);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const App(locale: Locale('en')),
      ),
    );
    await waitForValue(() => phase is Starting ? null : true);
  }

  Future<T> waitForValue<T extends Object>(T? Function() probe) async {
    final end = DateTime.now().add(const Duration(seconds: 60));
    while (true) {
      final value = probe();
      if (value != null) return value;
      if (DateTime.now().isAfter(end)) {
        fail(
          'waited too long, on the screen: ${[for (final text in tester.widgetList<Text>(find.byType(Text))) text.data]}',
        );
      }
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// The chat of the two, beside the one on the screen.
  Future<ChatTimeline> openChat() {
    final account = (phase as Unlocked).content.read(accountProvider);
    final chat = account.chats.firstWhere((c) => c.name != '$marker group');
    return account.openTimeline(chat.id);
  }

  Future<Uint8List> waitForFile(Future<Uint8List?> Function() load) async {
    final end = DateTime.now().add(const Duration(seconds: 60));
    while (DateTime.now().isBefore(end)) {
      if (await load() case final file?) return file;
      await tester.pump(const Duration(milliseconds: 100));
    }
    fail('the message with the file did not come');
  }

  /// Turns the wheel until a message of the open chat is there.
  Future<void> scrollTo(Finder message, double by) => waitForValue(() {
    if (message.evaluate().isNotEmpty) return true;
    final center = tester.getCenter(find.byType(AppTimelineView));
    // Without the source it counts as a mouse of the system, which a test does
    // not let through.
    tester.binding.handlePointerEventForSource(
      PointerScrollEvent(position: center, scrollDelta: Offset(0, by)),
      source: TestBindingEventSource.test,
    );
    return null;
  });

  Future<void> waitFor(Finder finder, {bool isGone = false}) =>
      waitForValue(() => finder.evaluate().isEmpty == isGone ? true : null);

  Future<void> tap(Finder finder) async {
    await waitFor(finder);
    // Until moving things have come to rest.
    await tester.pump(const Duration(milliseconds: 600));
    await tester.ensureVisible(finder.first);
    await tester.tap(finder.first);
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> shortcut(LogicalKeyboardKey key, {bool shift = false}) async {
    await tester.sendKeyDownEvent(_primary);
    if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(key);
    if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(_primary);
    await tester.pump();
  }

  /// A key for an action with messages: Option writes characters on a Mac.
  Future<void> act(LogicalKeyboardKey key) => _hold([
    LogicalKeyboardKey.altLeft,
    if (Platform.isMacOS) LogicalKeyboardKey.metaLeft,
  ], key);

  Future<void> step(LogicalKeyboardKey key) =>
      _hold([LogicalKeyboardKey.altLeft], key);

  Future<void> _hold(
    List<LogicalKeyboardKey> held,
    LogicalKeyboardKey key,
  ) async {
    for (final k in held) {
      await tester.sendKeyDownEvent(k);
    }
    await tester.sendKeyEvent(key);
    for (final k in held.reversed) {
      await tester.sendKeyUpEvent(k);
    }
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> press(String label) =>
      tap(find.widgetWithText(AppButton, label));

  /// Into the field of [place], once it is there.
  Future<void> type(Finder place, String text) async {
    final field = find.descendant(
      of: place,
      matching: find.byType(EditableText),
    );
    await waitFor(field);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.enterText(field, text);
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> send(String text) async {
    await tester.enterText(find.byType(EditableText).last, text);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await waitFor(find.text(text));
    await tester.pump(const Duration(milliseconds: 200));
  }

  Future<void> unlock() async {
    await tester.enterText(find.byType(EditableText), passphrase);
    await press('Unlock');
    await waitForValue(() => phase is Unlocked ? true : null);
  }

  Vault get vault => _controller.vault;

  Future<void> lock() async {
    unawaited(_controller.lock());
    await closed();
    await waitFor(find.text('Unlock'));
  }

  Future<void> closed() async {
    var isClosed = false;
    unawaited(_controller.closed.whenComplete(() => isClosed = true));
    await waitForValue(() => isClosed ? true : null);
  }

  Future<void> end() async {
    unawaited(_controller.lock());
    await closed();
    await _stopReading();
    await _controller.vault.release();
    container.dispose();
  }

  /// A test may not leave the tree for screen readers on, and only
  /// tool/check_accessibility.swift, which reads it, can switch it off. Until
  /// then something must be in it: Flutter 3.50.2 crashes if somebody reads a
  /// tree that has become empty (flutter/flutter#195399). The app always has
  /// something in it, but an empty widget has not.
  Future<void> _stopReading() async {
    final controller = TextEditingController();
    await tester.pumpWidget(
      WidgetsApp(
        color: AppColors.light.window,
        builder: (_, _) => AppTheme(
          settings: const AppearanceSettings(),
          child: Overlay.wrap(
            child: AppTextField(label: readUntil, controller: controller),
          ),
        ),
      ),
    );
    final end = DateTime.now().add(const Duration(seconds: 10));
    while (tester.platformDispatcher.semanticsEnabled) {
      if (DateTime.now().isAfter(end)) {
        // Somebody else reads, or the screen is locked and shows no window.
        tester.platformDispatcher.semanticsEnabledTestValue = false;
        addTearDown(tester.platformDispatcher.clearSemanticsEnabledTestValue);
        break;
      }
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  }
}
