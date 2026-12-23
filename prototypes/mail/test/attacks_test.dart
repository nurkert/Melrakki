// SPDX-License-Identifier: AGPL-3.0-or-later
/// Holds what comes of every probe of the reviewers, also where it is wrong.
/// Whether the lists are right about what can be read is asked in browser_test.dart.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mail_prototype/blocks.dart';
import 'package:mail_prototype/mail_reader.dart';

import 'corpus/attacks.dart';
import 'corpus/corpus.dart';

void main() {
  test('no probe is in two lists', () {
    final all = attacks.values.expand((p) => p).toList();
    expect(all.toSet(), hasLength(all.length));
    expect(all.where((p) => !p.contains(marker)), isEmpty);
    expect(attacks.keys, Outcome.values);
  });

  for (final MapEntry(key: outcome, value: probes) in attacks.entries) {
    test('${outcome.name}: ${probes.length} probes', () {
      final wrong = <String>[];
      for (final probe in probes) {
        final mail = readMail(mime(probe));
        final isShown = !mail.fallback && plainText(mail.blocks).contains(marker);
        final inLines = !mail.fallback && plainText(mail.lines.map((l) => l.block)).contains(marker);
        // The source without the note means that the parser failed; that is no way to hide a text.
        if (mail.fallback && !mail.hiddenTextRemoved) wrong.add('failed: $probe');
        if (isShown != outcome.isShown || inLines != outcome.isShown || mail.hiddenTextRemoved != outcome.hasNote) {
          wrong.add('shown $isShown, lines $inLines, note ${mail.hiddenTextRemoved}: $probe');
        }
      }
      expect(wrong, isEmpty);
    });
  }
}
