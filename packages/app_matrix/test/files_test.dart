// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/files.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List start(String text) => Uint8List.fromList(text.codeUnits);

void main() {
  test('tells what can be sent by the first bytes', () {
    expect(kindOfFile(start('GIF89a')), AttachmentKind.picture);
    expect(
      kindOfFile(start('\u0000\u0000\u0000 ftypisom')),
      AttachmentKind.video,
    );
    expect(kindOfFile(start('fLaC')), AttachmentKind.sound);
    expect(kindOfFile(start('%PDF-1.7')), AttachmentKind.file);
    expect(kindOfFile(Uint8List(0)), AttachmentKind.file);
  });

  test('a file leaves with the ending of what it is', () {
    String name(String name, String? type) =>
        exportName(name, type, fallback: 'file');
    expect(name('sea.JPEG', 'image/jpeg'), 'sea.JPEG');
    expect(name('sea.html', 'image/gif'), 'sea.gif');
    expect(name('sea', 'image/png'), 'sea.png');
    expect(name('', 'image/png'), 'file.png');
    expect(name('../../plan.pdf', null), 'plan.pdf');
    expect(name('', null), 'file');
  });

  test('warns of what does something when it is opened', () {
    final text = start('hello, all of you');
    for (final name in [
      'a.exe',
      'a.pdf.SCR',
      'a.command',
      'a.html',
      'a.exe. ',
      // Relatives of others in the list, found by a review.
      'plan.afploc',
      'a.ftploc',
      'test.wsb',
      'a.website',
      'a.oxt',
    ]) {
      expect(isProgram(name, text), isTrue, reason: name);
    }
    expect(isProgram('a.pdf', text), isFalse);
    expect(isProgram('exe', text), isFalse);
    expect(isProgram('holiday.pdf', start('MZ\u0090')), isTrue);
    expect(isProgram('notes', start('#!/bin/sh')), isTrue);
  });
}
