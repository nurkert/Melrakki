// SPDX-License-Identifier: AGPL-3.0-or-later
/// The block model: everything a mail may become on screen. There is no type
/// for scripts, forms, frames, styles or raw HTML, so none of them can get through.
library;

import 'dart:typed_data';

import 'lines.dart';

sealed class Block {
  const Block();
}

class TextBlock extends Block {
  const TextBlock(this.spans, {this.heading = 0, this.preformatted = false});
  final List<Span> spans;

  /// 0 for a paragraph, 1 to 6 for a heading.
  final int heading;
  final bool preformatted;
}

class ListBlock extends Block {
  const ListBlock(this.items, {required this.ordered, this.start = 1});
  final List<List<Block>> items;
  final bool ordered;
  final int start;
}

class QuoteBlock extends Block {
  const QuoteBlock(this.children);
  final List<Block> children;
}

/// A table with data. Layout tables are dissolved into their content.
class TableBlock extends Block {
  const TableBlock(this.rows);
  final List<List<TableCellBlock>> rows;
}

class TableCellBlock {
  const TableCellBlock(this.children, {this.header = false, this.columns = 1});
  final List<Block> children;
  final bool header;
  final int columns;
}

class ImageBlock extends Block {
  const ImageBlock({this.bytes, this.remote, this.alt = '', this.link});

  /// Content of an image that came with the mail.
  final Uint8List? bytes;

  /// Address of an image that is shown as blocked. Nothing loads it.
  final Uri? remote;
  final String alt;
  final Link? link;
}

class RuleBlock extends Block {
  const RuleBlock();
}

class Span {
  const Span(this.text, {this.bold = false, this.italic = false, this.code = false, this.strike = false, this.link});
  final String text;
  final bool bold, italic, code, strike;
  final Link? link;

  bool sameStyle(Span o) =>
      bold == o.bold && italic == o.italic && code == o.code && strike == o.strike && link == o.link;
}

enum LinkWarning { textNamesOtherHost, internationalHost, containsUserInfo }

class Link {
  const Link(this.target, this.warnings);
  final Uri target;
  final Set<LinkWarning> warnings;
}

class Attachment {
  const Attachment(this.name, this.type, this.size);
  final String name, type;
  final int size;
}

/// What the interface gets for one mail.
class RenderedMail {
  RenderedMail({
    required this.subject,
    required this.blocks,
    this.attachments = const [],
    this.hiddenTextRemoved = false,
    this.fallback = false,
  }) : lines = toLines(blocks);
  final String subject;
  final List<Block> blocks;

  /// [blocks] in small pieces for the view, made on the worker isolate.
  final List<Line> lines;
  final List<Attachment> attachments;

  /// The mail contained text that its author made invisible, or styles that
  /// may do so and were not understood. The view says "this mail hid text".
  final bool hiddenTextRemoved;

  /// The mail could not be read; [blocks] hold its source text.
  final bool fallback;
}

/// All text of [blocks] in reading order, for search and for tests.
String plainText(Iterable<Block> blocks) => blocks
    .map((block) => switch (block) {
          TextBlock() => block.spans.map((s) => s.text).join(),
          ListBlock() => block.items.map(plainText).join('\n'),
          QuoteBlock() => plainText(block.children),
          TableBlock() => block.rows.map((r) => r.map((c) => plainText(c.children)).join('\t')).join('\n'),
          ImageBlock() => block.alt,
          RuleBlock() => '',
        })
    .join('\n');
