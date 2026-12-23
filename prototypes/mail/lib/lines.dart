// SPDX-License-Identifier: AGPL-3.0-or-later
/// Cuts blocks into lines of limited size, so that the view can build only what
/// is on screen. One paragraph of a megabyte would otherwise be laid out at once.
library;

import 'blocks.dart';

const _maxText = 1200;
const _maxCells = 24;

/// One row of the list view. [block] is a text, image, rule or a table with a single row.
class Line {
  const Line(this.block, {this.indent = 0, this.quotes = 0, this.marker, this.continues = false});
  final Block block;
  final int indent, quotes;
  final String? marker;

  /// Belongs to the line above without a gap.
  final bool continues;
}

List<Line> toLines(List<Block> blocks) {
  final lines = <Line>[];
  _add(lines, blocks, 0, 0, null);
  return lines;
}

void _add(List<Line> lines, List<Block> blocks, int indent, int quotes, String? marker) {
  for (final block in blocks) {
    switch (block) {
      case TextBlock():
        var first = true;
        for (final piece in _pieces(block)) {
          lines.add(Line(piece, indent: indent, quotes: quotes, marker: marker, continues: !first));
          first = false;
          marker = null;
        }
      case ListBlock(:final items, :final ordered, :final start):
        for (final (i, item) in items.indexed) {
          _add(lines, item, indent + 1, quotes, ordered ? '${start + i}.' : '•');
        }
      case QuoteBlock(:final children):
        _add(lines, children, indent, quotes + 1, marker);
      case TableBlock(:final rows):
        for (final (i, row) in rows.indexed) {
          if (row.length > _maxCells || row.any((c) => c.children.length > 20 || plainText(c.children).length > _maxText)) {
            _add(lines, [for (final cell in row) ...cell.children], indent, quotes, null);
          } else {
            lines.add(Line(TableBlock([row]), indent: indent, quotes: quotes, marker: marker, continues: i > 0));
          }
        }
      case ImageBlock() || RuleBlock():
        lines.add(Line(block, indent: indent, quotes: quotes, marker: marker));
    }
    marker = null;
  }
}

/// Splits long text at a line end, else at a space, else anywhere but inside a character.
Iterable<TextBlock> _pieces(TextBlock block) sync* {
  var spans = <Span>[];
  var length = 0;
  TextBlock take() {
    final piece = TextBlock(spans, heading: block.heading, preformatted: block.preformatted);
    spans = [];
    length = 0;
    return piece;
  }

  for (final span in block.spans) {
    var text = span.text;
    while (length + text.length > _maxText) {
      final room = _maxText - length;
      var cut = text.lastIndexOf('\n', room);
      if (cut <= room ~/ 2) cut = text.lastIndexOf(' ', room);
      if (cut <= 0) cut = room;
      if (cut < text.length && (text.codeUnitAt(cut) & 0xfc00) == 0xdc00) cut--;
      if (cut > 0) spans.add(_with(span, text.substring(0, cut)));
      text = text.substring(cut);
      if (text.startsWith('\n') || text.startsWith(' ')) text = text.substring(1);
      if (spans.isNotEmpty) yield take();
    }
    if (text.isNotEmpty) spans.add(_with(span, text));
    length += text.length;
  }
  if (spans.isNotEmpty) yield take();
}

Span _with(Span s, String text) => Span(text, bold: s.bold, italic: s.italic, code: s.code, strike: s.strike, link: s.link);
