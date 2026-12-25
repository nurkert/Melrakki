// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Files on their way from the system and to it, on a real disk, and what waits
// to be sent.
import 'dart:io';

import 'package:app/src/media/chosen_files.dart';
import 'package:app/src/media/system_files.dart';
import 'package:app_core/app_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_attachments.dart';

/// The vault closes while the second piece is read.
final class _Closing extends FakeFile {
  _Closing() : super(Uint8List(3 << 20));

  int reads = 0;

  /// From this reading on it fails.
  int failsAt = 2;

  @override
  Future<Uint8List> read(int start, int length) {
    if (++reads >= failsAt) {
      throw const AccountException(AccountFailure.unexpected);
    }
    return super.read(start, length);
  }
}

void main() {
  // Opening elsewhere asks a plugin that is not there.
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late Directory copies;
  setUp(() {
    root = Directory.systemTemp.createTempSync('app-');
    copies = Directory('${root.path}/copies');
  });
  tearDown(() {
    Process.runSync('chmod', ['-R', 'u+rwx', root.path]);
    root.deleteSync(recursive: true);
  });

  final words = Uint8List.fromList('some words'.codeUnits);
  Export export(AttachmentFile file, [String name = 'a.txt']) =>
      (name: name, type: null, file: file);
  SystemFiles files([String? place]) =>
      SystemFiles.at(copies: () async => copies, place: (_) async => place);
  Future<bool> yes(String name) async => true;

  group('saving', () {
    test('writes all of it, and leaves nothing else', () async {
      final target = File('${root.path}/a.txt')..writeAsStringSync('before');
      expect(
        await files(target.path).save(export(FakeFile(words)), mayReplace: yes),
        Handout.done,
      );
      expect(target.readAsStringSync(), 'some words');
      expect(root.listSync(), hasLength(1));
      expect(
        await files().save(export(FakeFile(words)), mayReplace: yes),
        Handout.stopped,
      );
    });

    test('asks before it replaces a file where the system does not', () async {
      final target = File('${root.path}/a.txt')..writeAsStringSync('mine');
      final asked = <String>[];
      final result = await files(target.path).save(
        export(FakeFile(words)),
        mayReplace: (name) async {
          asked.add(name);
          return false;
        },
      );
      if (Platform.isLinux) {
        expect(result, Handout.stopped);
        expect(asked, ['a.txt']);
        expect(target.readAsStringSync(), 'mine');
      } else {
        expect(result, Handout.done);
        expect(asked, isEmpty);
      }
    });

    test('that fails halfway leaves what there was', () async {
      final target = File('${root.path}/thesis.pdf')
        ..writeAsStringSync('my only copy');
      expect(
        await files(target.path).save(export(_Closing()), mayReplace: yes),
        Handout.failed,
      );
      expect(target.readAsStringSync(), 'my only copy');
      expect(root.listSync(), hasLength(1));
      final fresh = File('${root.path}/new.pdf');
      await files(fresh.path).save(export(_Closing()), mayReplace: yes);
      expect(root.listSync(), hasLength(1));
    });

    test(
      'where only the one file may be written checks first, and says if it is '
      'damaged',
      () async {
        final folder = Directory('${root.path}/closed')..createSync();
        final target = File('${folder.path}/thesis.pdf')
          ..writeAsStringSync('my only copy');
        Process.runSync('chmod', ['u-w', folder.path]);
        expect(
          await files(target.path).save(export(_Closing()), mayReplace: yes),
          Handout.failed,
        );
        expect(target.readAsStringSync(), 'my only copy');
        expect(
          await files(target.path)
              .save(export(_Closing()..failsAt = 5), mayReplace: yes),
          Handout.damaged,
        );
        expect(
          await files(target.path)
              .save(export(FakeFile(words)), mayReplace: yes),
          Handout.done,
        );
        expect(target.readAsStringSync(), 'some words');
      },
      skip: Platform.isWindows ? 'needs chmod' : null,
    );
  });

  group('copies for other programs', () {
    Future<void> open(String name) async {
      // The program is missing in a test, the copy is made before.
      try {
        await files().openElsewhere(export(FakeFile(words), name));
      } on MissingPluginException {
        return;
      }
    }

    test('stay out of backups', () async {
      await open('a.txt');
      final copy = copies.listSync(recursive: true).whereType<File>().single;
      expect(copy.readAsStringSync(), 'some words');
      if (!Platform.isMacOS) return;
      final result = Process.runSync('xattr', ['-l', copies.path]);
      expect(result.stdout, contains('com_apple_backup_excludeItem'));
    });

    test('go, also if one of them cannot', () async {
      for (var i = 0; i < 6; i++) {
        await open('$i.txt');
      }
      final held = copies.listSync()[2];
      Process.runSync('chmod', ['u-w', held.path]);
      await files().forgetCopies();
      expect(copies.listSync().map((e) => e.path), [held.path]);
      Process.runSync('chmod', ['u+w', held.path]);
      await files().forgetCopies();
      expect(copies.existsSync(), isFalse);
      // None there is no failure.
      await files().forgetCopies();
    }, skip: Platform.isWindows ? 'needs chmod' : null);
  });

  test('folders are told apart from what cannot be read', () async {
    final file = File('${root.path}/a.txt')..writeAsBytesSync(words);
    final picked = await files().readPaths([
      file.path,
      root.path,
      '${root.path}/missing',
    ]);
    expect(picked.files.single.name, 'a.txt');
    expect((picked.folders, picked.unreadable), (1, 1));
  });

  test('a refusal is told apart from a failure and a second press', () {
    bool? refused(String code) =>
        SourceException.of(PlatformException(code: code))?.isRefused;
    expect(refused('camera_access_denied'), isTrue);
    expect(refused('photo_access_denied'), isTrue);
    expect(refused('no_available_camera'), isFalse);
    expect(refused('already_active'), isNull);
  });

  group('what waits to be sent', () {
    late WaitingFiles waiting;
    ChosenFile file(String name) => ChosenFile.ofBytes(name, words);
    setUp(() => waiting = WaitingFiles()..unlock());
    tearDown(() => waiting.dispose());

    test('belongs to one person and one chat', () {
      waiting.put('@anna', 'a', PickedFiles([file('1')]));
      expect(waiting.of('@anna', 'a')!.files, hasLength(1));
      expect(waiting.of('@anna', 'b'), isNull);
      expect(waiting.of('@ben', 'a'), isNull);
      waiting.put('@anna', 'a', PickedFiles([file('2')]));
      expect(waiting.of('@anna', 'a')!.files, hasLength(2));
      // Another chat never gets what was chosen for the first one.
      waiting.put('@anna', 'b', PickedFiles([file('3')]));
      expect(waiting.of('@anna', 'b')!.files.single.name, '3');
      expect(waiting.of('@anna', 'a'), isNull);
    });

    test('is gone with the lock, and nothing comes after it', () {
      waiting.put('@anna', 'a', PickedFiles([file('1')]));
      final before = waiting.value!;
      waiting.lock();
      expect(waiting.value, isNull);
      waiting
        ..put('@anna', 'a', PickedFiles([file('2')]))
        ..change(before);
      expect(waiting.value, isNull);
    });

    test('keeps its order, and at most thirty', () {
      final all = [for (var i = 0; i < 33; i++) file('$i')];
      waiting.put('@anna', 'a', PickedFiles(all));
      final files = waiting.value!;
      expect((files.files.length, files.hadMore), (30, true));
      final moved = files.move(all[29], 0);
      expect(moved.files.take(2), [all[29], all[0]]);
      expect(files.move(all[0], 2).files.take(3), [all[1], all[2], all[0]]);
      expect(moved.without(all.take(29).toList()).files, [all[29]]);
    });
  });
}
