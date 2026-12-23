// SPDX-License-Identifier: AGPL-3.0-or-later
/// Turns the HTML of a mail into [Block]s. An allow-list: elements named here
/// get a meaning, all others count as plain containers of text, and the ones in
/// [_dropped] vanish with everything inside.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

import 'blocks.dart';
import 'css.dart' show Lower;
import 'links.dart';
import 'visibility.dart';

/// Elements nested deeper than this make a mail unreadable on purpose.
const maxDepth = 250;

const _dropped = {
  'applet', 'area', 'audio', 'base', 'canvas', 'datalist', 'dialog', 'embed', 'frame', 'frameset', 'head',
  'iframe', 'input', 'link', 'map', 'math', 'meta', 'meter', 'noembed', 'noframes', 'noscript', 'object', 'option',
  'param', 'plaintext', 'progress', 'rp', 'script', 'select', 'source', 'style', 'svg', 'template', 'textarea',
  'title', 'track', 'video', 'xml', 'xmp',
};

/// Those of them whose text no program shows. For the others the mail gets the note.
const _neverShown = {
  'audio', 'datalist', 'frameset', 'head', 'meter', 'noembed', 'noframes', 'progress', 'rp', 'script', 'style', 'template', 'title', 'video',
};

const _blocks = {
  'address', 'article', 'aside', 'body', 'button', 'caption', 'center', 'dd', 'details', 'div', 'dl', 'dt',
  'fieldset', 'figcaption', 'figure', 'footer', 'form', 'header', 'html', 'legend', 'li', 'main', 'nav', 'p',
  'pre', 'section', 'summary', 'table', 'tbody', 'td', 'tfoot', 'th', 'thead', 'tr',
};

/// Characters without a visible form, and those that reorder text.
final _unseen = RegExp(
    r'[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f-\u009f\u00ad\u034f\u061c\u115f\u1160\u17b4\u17b5\u180b-\u180e'
    r'\u200b\u200e\u200f\u202a-\u202e\u2060-\u206f\u3164\ufeff\uffa0\ufff9-\ufffb\u{e0000}-\u{e0fff}]',
    unicode: true);

String cleanText(String text) => text.replaceAll(_unseen, '');

/// Here the parser and today's browsers disagree about where elements end: the parser knows
/// neither templates nor the new rules for `select`.
final _oddMarkup = RegExp(r'<template\b|<select\b(?:(?!</select)[^])*?<(?:keygen|textarea|input)\b', caseSensitive: false);

/// All elements of HTML, old and new. Browsers may treat any other in a way of its own.
final _known = {
  ..._dropped, ..._blocks,
  ...'a abbr acronym b bdi bdo bgsound big blink br cite code col colgroup data del dfn dir em font h1 h2 h3 h4 h5 h6 hgroup hr i image img ins isindex kbd keygen label layer'
      ' basefont command content shadow listing marquee mark menu menuitem multicol nextid nobr ol optgroup output picture q rb rt rtc ruby s samp search slot small spacer span strike strong sub sup time tt u ul var wbr blockquote'.split(' '),
};

/// These show something of their own instead of their content.
const _replaced = {'fencedframe', 'geolocation', 'install', 'login', 'model', 'permission', 'portal', 'usermedia'};

/// A row of blocks as wide as a letter, which can lie over other text.
final _bars = RegExp(r'[\u2580-\u259f\u25a0\u25a9\u25ac\u25ae\u25fc\u25fe\u2b1b\u2b1c]{3}');

typedef ImageLookup = Uint8List? Function(String contentId);

class Sanitized {
  const Sanitized(this.blocks, {required this.hiddenTextRemoved});
  final List<Block> blocks;

  /// Text was left out, or something was not understood that could hide text.
  final bool hiddenTextRemoved;
}

Sanitized sanitize(String source, {ImageLookup? images}) {
  final parser = html.HtmlParser(source);
  final document = parser.parse();
  if (_depth(document) > maxDepth) throw const FormatException('nested too deeply');
  final styles = Styles(document, quirks: parser.compatMode == 'quirks');
  if (_oddMarkup.hasMatch(source)) styles.note();
  final builder = _Builder(styles, images);
  final body = document.documentElement;
  if (body != null) builder.element(body, styles.root, const _Inline());
  builder.flush();
  return Sanitized(builder.out, hiddenTextRemoved: builder.hiddenTextRemoved || styles.isDoubtful);
}

int _depth(Node root) {
  var depth = 0;
  for (var level = root.nodes.toList(); level.isNotEmpty; depth++) {
    level = [for (final node in level) ...node.nodes];
  }
  return depth;
}

/// Meaning that comes from the elements around a text.
class _Inline {
  const _Inline({this.code = false, this.link, this.heading = 0});
  final bool code;
  final Link? link;
  final int heading;
}

class _Builder {
  _Builder(this._styles, this._images);

  final Styles _styles;
  final ImageLookup? _images;
  var out = <Block>[];
  var hiddenTextRemoved = false;
  final _openDetails = <String>{};

  var _spans = <Span>[];
  var _heading = 0;
  var _preformatted = false;

  void node(Node node, Style style, _Inline inline) {
    if (node is Text) _text(node.data, style, inline);
    if (node is Element) element(node, style, inline);
  }

  void element(Element e, Style parent, _Inline inline) {
    final tag = e.localName ?? '';
    if (_replaced.contains(tag)) {
      hiddenTextRemoved = true;
      return;
    }
    // Outlook writes names with a colon; those with a hyphen are always plain containers.
    if (!_known.contains(tag) && !tag.contains(':') && !tag.contains('-')) hiddenTextRemoved = true;
    hiddenTextRemoved |= _writes(e);
    if (_dropped.contains(e.localName) || e.namespaceUri != 'http://www.w3.org/1999/xhtml') {
      hiddenTextRemoved |= !_neverShown.contains(e.localName) && (e.text.trim().isNotEmpty || e.localName == 'iframe' && e.attributes.containsKey('srcdoc'));
      // They still take up room in a box that cuts off its content.
      if (parent.clip != null && !_neverShown.difference(const {'video'}).contains(e.localName) && e.localName != 'link' && e.localName != 'meta') _styles.compute(e, parent).close();
      return;
    }
    final style = _styles.compute(e, parent);
    _content(e, style, parent, inline);
    style.close();
  }

  /// Text of attributes that programs show and the blocks do not hold.
  static bool _writes(Element e) {
    bool has(String name) => (e.attributes[name] ?? '').trim().isNotEmpty;
    return switch (e.localName) {
      'input' => (e.attributes['type'] ?? '').lower != 'hidden' && (has('value') || has('placeholder')),
      'textarea' => has('placeholder'),
      'optgroup' => has('label'),
      'iframe' || 'embed' => (e.attributes['src'] ?? '').trim().lower.startsWith('data:'),
      'object' => (e.attributes['data'] ?? '').trim().lower.startsWith('data:'),
      _ => false,
    };
  }

  void _content(Element e, Style style, Style parent, _Inline inline) {
    final tag = e.localName!;
    // Closed details show nothing but their first summary. Of several with the
    // same name only the first can be open.
    final name = e.attributes['name'] ?? '';
    final closed = tag == 'details' && (!e.attributes.containsKey('open') || name.isNotEmpty && !_openDetails.add(name));
    final summary = closed ? e.children.where((c) => c.localName == 'summary').firstOrNull : null;
    // Such a template replaces the content of its parent.
    final isHost = e.children.any((c) => c.localName == 'template' && (c.attributes.containsKey('shadowrootmode') || c.attributes.containsKey('shadowroot')));
    void children([_Inline? inside]) {
      for (final child in e.nodes) {
        node(child, isHost || closed && child != summary ? style.hide() : style, inside ?? inline);
      }
    }

    switch (tag) {
      case 'br':
        style.clip?.lineBreak(style);
        if (!style.hidden) _add(Span('\n', link: inline.link));
      case 'hr':
        flush();
        if (!style.hidden) out.add(const RuleBlock());
      case 'img':
        _image(e, style, inline);
      case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
        flush();
        children(_Inline(link: inline.link, heading: int.parse(tag[1])));
        flush();
      case 'ul' || 'ol':
        final items = <List<Block>>[];
        for (final child in e.nodes) {
          final blocks = _inside(() => node(child, style, inline));
          if (blocks.isNotEmpty) items.add(blocks);
        }
        if (items.isNotEmpty) {
          out.add(ListBlock(items, ordered: tag == 'ol', start: int.tryParse(e.attributes['start'] ?? '') ?? 1));
        }
      case 'blockquote':
        final blocks = _inside(children);
        if (blocks.isNotEmpty) out.add(QuoteBlock(blocks));
      case 'table' when !style.hidden && _isDataTable(e):
        _table(e, style, inline);
      case 'a':
        final link = parseLink(e.attributes['href'], e.text);
        children(_Inline(code: inline.code, link: link ?? inline.link, heading: inline.heading));
      case 'code' || 'tt' || 'kbd' || 'samp':
        children(_Inline(code: true, link: inline.link, heading: inline.heading));
      case _ when _blocks.contains(tag):
        flush();
        children();
        flush();
      default:
        children();
    }
  }

  void _text(String data, Style style, _Inline inline) {
    final text = cleanText(data);
    if (_bars.hasMatch(text)) _styles.note();
    final shown = style.show(text);
    if (text.trim().isEmpty && _spans.isEmpty) return;
    if (text.trim().isNotEmpty) hiddenTextRemoved |= style.isDoubtful || shown.trim().length < text.trim().length && !_sameWords(shown, text);
    if (shown.isEmpty) return;
    _heading = inline.heading;
    _preformatted |= style.preformatted;
    _add(Span(style.preformatted ? shown : shown.replaceAll(RegExp(r'[ \t\r\n\f]+'), ' '),
        bold: style.bold, italic: style.italic, strike: style.strike, code: inline.code, link: inline.link));
  }

  static bool _sameWords(String a, String b) => a.trim() == b.trim().replaceAll(RegExp(r'[ \t\r\n\f]+'), ' ');

  void _add(Span span) {
    final last = _spans.lastOrNull;
    var text = span.text;
    // Spaces collapse across elements, too.
    if (!_preformatted && text.startsWith(' ') && (last == null || last.text.endsWith(' ') || last.text.endsWith('\n'))) {
      text = text.substring(1);
    }
    if (text.isEmpty) return;
    if (last != null && last.sameStyle(span)) _spans.removeLast();
    _spans.add(Span(last != null && last.sameStyle(span) ? last.text + text : text,
        bold: span.bold, italic: span.italic, strike: span.strike, code: span.code, link: span.link));
  }

  /// Ends the current paragraph.
  void flush() {
    if (_spans.any((s) => s.text.trim().isNotEmpty)) {
      out.add(TextBlock(_spans, heading: _heading, preformatted: _preformatted));
    }
    _spans = [];
    _heading = 0;
    _preformatted = false;
  }

  /// Collects what [build] adds as blocks of their own.
  List<Block> _inside(void Function() build) {
    flush();
    final outer = out;
    out = [];
    build();
    flush();
    final inner = out;
    out = outer;
    return inner;
  }

  void _image(Element e, Style style, _Inline inline) {
    if (_isTracker(e)) {
      hiddenTextRemoved |= (e.attributes['alt'] ?? '').trim().isNotEmpty;
      return;
    }
    final source = (e.attributes['src'] ?? '').trim();
    var alt = cleanText(e.attributes['alt'] ?? '').trim();
    // The alternative text has the look of ordinary text at this place.
    if (alt.isNotEmpty) {
      final shown = style.isTiny ? '' : style.show(alt);
      hiddenTextRemoved |= style.isDoubtful || shown.length < alt.length;
      alt = shown;
    }
    if (style.hidden || style.invisible) return;
    final uri = Uri.tryParse(source);
    Uint8List? bytes;
    Uri? remote;
    if (uri != null && uri.isScheme('cid')) {
      bytes = _images?.call(Uri.decodeComponent(uri.path));
    } else if (uri != null && uri.isScheme('data') && source.length < 4 << 20) {
      bytes = _checkedImage(_dataBytes(source));
    } else if (uri != null && (uri.isScheme('https') || uri.isScheme('http'))) {
      remote = uri;
    }
    if (bytes == null && remote == null && alt.isEmpty) return;
    flush();
    out.add(ImageBlock(bytes: bytes, remote: remote, alt: alt, link: inline.link));
  }

  static Uint8List? _dataBytes(String source) {
    try {
      return base64.decode(source.substring(source.indexOf(',') + 1).replaceAll(RegExp(r'\s'), ''));
    } on FormatException {
      return null;
    }
  }

  static bool _isTracker(Element e) {
    int? size(String name) =>
        int.tryParse(e.attributes[name] ?? '') ??
        int.tryParse(RegExp('(?:^|[;\\s])$name\\s*:\\s*(\\d+)(?:px)?').firstMatch(e.attributes['style'] ?? '')?[1] ?? '');
    return (size('width') ?? 99) <= 2 || (size('height') ?? 99) <= 2;
  }

  /// A table with headings, or a small grid of text without a table inside.
  static bool _isDataTable(Element table) {
    if (const {'presentation', 'none'}.contains(table.attributes['role'])) return false;
    if (table.querySelector('table') != null || table.querySelector('h1,h2,h3') != null) return false;
    if (table.querySelector('th') != null) return true;
    final rows = table.querySelectorAll('tr');
    final wide = rows.where((r) => r.children.where((c) => c.text.trim().isNotEmpty).length >= 2);
    return wide.length >= 2 && table.querySelectorAll('td').every((c) => c.text.trim().length <= 200);
  }

  void _table(Element table, Style style, _Inline inline) {
    final rows = <List<TableCellBlock>>[];
    void visit(Element parent, Style style) {
      for (final child in parent.children) {
        final own = _styles.compute(child, style);
        if (own.hidden) {
          hiddenTextRemoved |= child.text.trim().isNotEmpty;
          continue;
        }
        switch (child.localName) {
          case 'thead' || 'tbody' || 'tfoot' || 'colgroup':
            visit(child, own);
          case 'caption':
            element(child, style, inline);
          case 'tr':
            final cells = [
              for (final cell in child.children)
                TableCellBlock(_inside(() => element(cell, own, inline)),
                    header: cell.localName == 'th', columns: (int.tryParse(cell.attributes['colspan'] ?? '') ?? 1).clamp(1, 50)),
            ];
            if (cells.any((c) => c.children.isNotEmpty)) rows.add(cells);
        }
      }
    }

    flush();
    visit(table, style);
    flush();
    if (rows.isNotEmpty) out.add(TableBlock(rows));
  }
}

/// The bytes if they start like a PNG, JPEG, GIF or WebP. SVG is never shown.
Uint8List? _checkedImage(Uint8List? bytes) => isKnownImage(bytes) ? bytes : null;

bool isKnownImage(Uint8List? bytes) {
  if (bytes == null || bytes.length < 12) return false;
  bool at(int offset, List<int> magic) => Iterable<int>.generate(magic.length).every((i) => bytes[offset + i] == magic[i]);
  return at(0, const [0x89, 0x50, 0x4e, 0x47]) ||
      at(0, const [0xff, 0xd8, 0xff]) ||
      at(0, const [0x47, 0x49, 0x46, 0x38]) ||
      (at(0, const [0x52, 0x49, 0x46, 0x46]) && at(8, const [0x57, 0x45, 0x42, 0x50]));
}
