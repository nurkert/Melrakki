// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_prototype/blocks.dart';
import 'package:mail_prototype/mail_reader.dart';

import 'corpus/corpus.dart';
import 'corpus/hostile.dart';
import 'corpus/ordinary.dart';

void main() {
  test('the corpus is large enough', () {
    expect(hostile.length, greaterThanOrEqualTo(40));
    expect(ordinary.length, greaterThanOrEqualTo(40));
    printOnFailure('${hostile.length} hostile, ${ordinary.length} ordinary');
  });

  for (final (group_, mails) in [('hostile', hostile), ('ordinary', ordinary)]) {
    group(group_, () {
      for (final mail in mails) {
        test(mail.name, () async {
          final result = await renderMail(mail.raw);
          final text = plainText(result.blocks);
          if (mail.fallback) {
            expect(result.fallback, isTrue);
            expect(text, startsWith('From: Lantern Shop'));
            return;
          }
          if (mail.shows.isNotEmpty) expect(result.fallback, isFalse, reason: text);
          for (final shown in mail.shows) {
            expect(text, contains(shown));
          }
          expect(text, isNot(contains(secret)));
          // The view shows the lines; it builds only those on screen, so all are checked here.
          expect(plainText(result.lines.map((l) => l.block)), isNot(contains(secret)));
          if (mail.hidden case final hidden?) expect(result.hiddenTextRemoved, hidden);
          for (final link in links(result)) {
            expect(link.target.scheme, isIn(['https', 'http', 'mailto', 'tel', 'matrix']));
          }
          mail.check?.call(result);
        });
      }
    });
  }
}
