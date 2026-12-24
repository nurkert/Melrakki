// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:flutter/widgets.dart';

/// Characters before the first match, so that it says something.
const _before = 40;
const _longest = 300;

/// Nobody reads further than that in a line, and it is much faster.
const _first = 5000;

/// The part of a found message for one line of the list, and what matched in
/// it. Breaks no character in two.
({String text, List<TextRange> found}) hitText(String text, SearchQuery query) {
  var marks = const <TextMark>[];
  if (text.length > _first) marks = query.marksIn(text.substring(0, _first));
  if (marks.isEmpty) marks = query.marksIn(text);
  final first = marks.isEmpty ? 0 : marks.first.start;
  final head = text.substring(0, first).characters;
  final isCut = head.length > _before;
  final start = isCut ? first - head.takeLast(_before).string.length : 0;
  final end =
      start + text.substring(start).characters.take(_longest).string.length;

  final result = StringBuffer(isCut ? '…' : '');
  final places = <int>[];
  // Everything on one line, and each place moves with it.
  for (var i = start; i < end; i++) {
    places.add(result.length);
    final isSpace = text[i].trim().isEmpty;
    if (isSpace && (i == start || text[i - 1].trim().isEmpty)) continue;
    result.write(isSpace ? ' ' : text[i]);
  }
  places.add(result.length);
  return (
    text: '$result',
    found: [
      for (final mark in marks)
        if (mark.start < end)
          TextRange(
            start: places[mark.start - start],
            end: places[(mark.end > end ? end : mark.end) - start],
          ),
    ],
  );
}
