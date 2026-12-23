// SPDX-License-Identifier: AGPL-3.0-or-later
/// Works out which text the author of a mail made invisible. Styles are used
/// for this and for bold, italic and the like; none reaches the screen.
///
/// The principle: a declaration that is not understood, or may not apply, can
/// hide text but never brings text back. [Cascade] therefore gives every value
/// that may be in force, and here text counts as hidden if any of them hides it.
/// Where even that is unclear, [Style.doubt] sets the note on the mail.
library;

import 'dart:math' as math;

import 'package:html/dom.dart';

import 'cascade.dart';
import 'colors.dart';
import 'css.dart';
import 'values.dart';

/// Shared by all boxes of a mail: set when text is shown although it may be hidden.
class Notes {
  var doubt = false;

  /// Some text reaches out of its box, or stands in a floating one. What follows can lie over it.
  var spills = false, floats = false;
}

/// A box that cuts off its content. Counts how much of it the text before used
/// up, with an average width of letters: an estimate, not a layout.
class Clip {
  Clip(this.width, this.height, this._content, this.outer, {required this.x, required this.y, required this.left, required this.up, this.used = 0, this.behind, this.isSolid = false, required this.notes, this.isPage = false});

  final Notes notes;

  /// The whole mail, which can be scrolled to the right and down but not to the left and up.
  final bool isPage;
  bool get cutsOff => behind == null && !isPage;

  /// Some text in it was shown.
  var _holdsText = false;

  /// By the estimate the content is higher than the box. What it cuts off then depends
  /// on more than is worked out here.
  bool get overflows => _holdsText && height.isFinite && used - _gap + (_column > 0 ? _line : 0) > height * 1.1 + _tolerance;
  static const _tolerance = 6;

  final double width;

  /// Infinite if the box grows with its content.
  final double height;
  final double Function() _content;
  final Clip? outer;

  /// How far the box itself was moved to the right and down, and to the left and up.
  final double x, y, left, up;

  /// Set for a box that cuts nothing off but has a background: the colours that text has
  /// behind it when it lies outside of the box.
  final List<Rgb>? behind;

  /// The background cannot be seen through.
  final bool isSolid;
  var _isOutside = false;
  double used, _column = 0, _line = 0, _gap = 0, _perLine = double.infinity;

  /// The same box for content that starts at its corner again.
  Clip restarted() => Clip(width, height, _content, outer?.restarted(), x: x, y: y, left: left, up: up, behind: behind, isSolid: isSolid, notes: notes, isPage: isPage);

  void flush() {
    if (_column > 0) used += math.max(1, (_column / _perLine).ceil()) * _line;
    _column = _line = 0;
    outer?.flush();
  }

  void space(double points) {
    if (points <= 0) return;
    flush();
    for (Clip? c = this; c != null; c = c.outer) {
      c.used += points;
      c._gap = 0;
    }
  }

  /// The margin of a block. Of two margins that meet only the larger one counts.
  void margin(double points) {
    if (points <= 0) return;
    flush();
    for (Clip? c = this; c != null; c = c.outer) {
      if (points > c._gap) {
        c.used += points - c._gap;
        c._gap = points;
      }
    }
  }

  /// The content goes on at [end], also further up if that is known [exactly].
  void endAt(double end, {required bool exactly}) {
    final missing = end - used;
    if (missing == 0 || missing < 0 && !exactly) return;
    for (Clip? c = this; c != null; c = c.outer) {
      c.used += missing;
      c._gap = 0;
    }
  }

  /// Moves on within the line.
  void skip(double points) {
    if (points <= 0) return;
    for (Clip? c = this; c != null; c = c.outer) {
      c._column += points;
    }
  }

  /// Colours outside of the boxes with a background that the last text did not fit into.
  Iterable<Rgb> get exposed sync* {
    for (Clip? c = this; c != null; c = c.outer) {
      if (c.behind == null) continue;
      if (c._isOutside) {
        yield* c.behind!;
      } else if (c.isSolid) {
        return;
      }
    }
  }

  void lineBreak(Style style) {
    for (Clip? c = this; c != null; c = c.outer) {
      if (c._column == 0) c.used += style.lineHeight;
      c._gap = 0;
    }
    flush();
  }

  /// A tab counts as eight letters.
  static double _width(String text, double font, Style style) =>
      text.runes.fold(0, (w, c) => w + (c == 9 ? 4 : c < 0x1100 ? .5 : 1) * font + style.spacing + (c == 0x20 || c == 0xa0 ? style.wordSpacing : 0));

  /// Scripts without spaces between words break anywhere.
  static final _breaks = RegExp(r'[ \u2e80-\u9fff\uac00-\ud7af\uf900-\ufaff\uff00-\uffef]');

  /// The same as [place] for the whole mail.
  int _placeOnPage(String text, Style style) {
    final all = _width(text, style.fontLarge, style), start = _column, line = math.max(style.lineHeight, style.strut);
    _line = math.max(_line, line);
    _perLine = style.noWrap ? double.infinity : 600;
    _column += all;
    _gap = 0;
    final aside = style.x + style.indent, left = aside + style.push + 8;
    if (aside < 0 && start + all + left <= 0) return 0;
    if (style.y < 0 && used + line * .75 + style.y + style.down <= 0) return 0;
    // Partly outside, or moved so far that the estimate of the place cannot be relied on.
    if (aside < 0 && left <= -style.fontLarge || aside <= -100 || style.y <= -150 || style.y < 0 && used + style.y + style.down < -line / 4) notes.doubt = true;
    return text.length;
  }

  /// How many letters of [text] can be seen, and moves on behind them.
  int place(String text, Style style) {
    // Boxes with a place of their own do not make the box around them higher.
    final alone = style.isAlone;
    if (isPage) return _placeOnPage(text, style);
    final font = style.fontLarge, right = style.right - x, down = style.down - y;
    final all = _width(text, font, style), start = _column;
    final line = _line = math.max(_line, math.max(style.lineHeight, style.strut));
    _gap = 0;
    _perLine = style.noWrap ? double.infinity : math.max(width, font);
    _column += all;
    var visible = double.infinity;
    if (right >= width * .95) visible = 0;
    if (height.isInfinite) {
      if ((down > 0 || alone) && down + line / 2 >= _content()) visible = 0;
    } else {
      // A line counts while its middle is inside.
      final lines = ((height - used - down - line / 2) / line).ceil();
      visible = visible == 0 || lines <= (style.noWrap ? 0 : (start / _perLine).floor()) ? 0 : style.noWrap ? visible : lines * _perLine - start;
    }
    // Moved out at the top or the left.
    if (style.y < up && used + line * .75 + style.y - up < 0) visible = 0;
    final aside = style.x + style.indent - left;
    if (aside < 0 && start + all + aside <= 0) visible = 0;
    if (aside <= -font && behind == null) notes.doubt = true;
    if (style.noWrap) visible = math.min(visible, width - right - start);
    if (!style.noWrap && !style.breaksWords && all > width) {
      var before = 0.0;
      for (final word in text.split(_breaks)) {
        final own = _width(word, font, style);
        if (own > width * 1.15) {
          visible = math.min(visible, before + width);
          break;
        }
        before += own + font * .5 + style.spacing + style.wordSpacing;
      }
    }
    final inner = visible <= 0 ? 0 : visible * 1.15 >= all ? text.length : (text.length * visible / all).floor();
    final rest = outer?.place(text, style) ?? text.length;
    _isOutside = inner < text.length;
    _holdsText |= inner > 0;
    return behind == null ? math.min(inner, rest) : rest;
  }
}

/// Counts the width that the children of a flexible box or a row have used up.
class FlexRow {
  FlexRow(this.width, this.count, {this.columns = const [], this.wraps = false, this.isTable = false});

  /// Widths of the columns of a grid.
  final List<double> columns;
  final double width;
  final int count;
  final bool wraps, isTable;
  double used = 0;
  int _count = 0;

  /// Where the next child starts, which takes up [own]. Cells and children that [shrinks]
  /// share the space, if there is too little.
  double next(double own, {required bool shrinks}) {
    if (columns.isNotEmpty) return columns.take(_count++ % columns.length).fold(0.0, (a, b) => a + b);
    if (wraps && used + own > width * 1.01) used = 0;
    final start = used;
    used += (shrinks || isTable) && !wraps ? math.min(own, width / math.max(count, 1)) : own;
    return start;
  }
}

/// Computed values that matter, passed from parent to child.
class Style {
  const Style({
    this.hidden = false,
    this.invisible = false,
    this.doubt = false,
    this.clipped = false,
    this.clip,
    this.room = double.infinity,
    this.width = viewportWidth,
    this.height,
    this.squeezes = false,
    this.tall = 0,
    this.toBottom = 0,
    this.flexes = false,
    this.scale = 1,
    this.opacity = 1,
    this.ownOpacity = 1,
    this.x = 0,
    this.y = 0,
    this.right = 0,
    this.down = 0,
    this.fontSize = 16,
    this.fontLarge = 16,
    this.lines = const [(1.15, true)],
    this.colors = const [black],
    this.fills = const [null],
    this.linkColor = const Rgb(0, 0, 238),
    this.bodyColors = const [black],
    this.backgrounds = const [white],
    this.picture = false,
    this.pictureColors = const [],
    this.spacing = 0,
    this.breaksWords = false,
    this.toRight = 0,
    this.row,
    this.preformatted = false,
    this.noWrap = false,
    this.bold = false,
    this.italic = false,
    this.strike = false,
    this.end = double.nan,
    this.after = 0,
    this.isBlock = false,
    this.isAlone = false,
    this.flow,
    this.strut = 0,
    this.indent = 0,
    this.wordSpacing = 0,
    this.isInline = false,
    this.outer = const [white],
    this.isRtl = false,
    this.inCut = false,
    this.cellPadding = 1,
    this.cellGap = 2,
    this.isGrey = false,
    this.hasCanvas = false,
    this.pushes = false,
    this.isColumn = false,
    this.isGrid = false,
    this.afterMargin = 0,
    this.maybeBehind = const [],
    this.isTiny = false,
    this.hasHeight = false,
    this.leansRight = false,
    this.push = 0,
  });

  /// In a box that is too wide and ends at the right end of the one that cuts it off: only text at its right is seen.
  final bool leansRight;

  /// The same as [right], but only what moves the start of a line, for text that was moved to the left.
  final double push;

  /// The height does not follow from the content.
  final bool hasHeight;

  /// No higher or wider than two points; a picture does not show its text then.
  final bool isTiny;

  /// The box that this one stands in; the same as [clip] unless this one cuts off or has a background.
  final Clip? flow;

  /// Line height that the block gives to all of its lines.
  final double strut;

  /// A negative `text-indent`.
  final double indent;
  final double wordSpacing;

  /// For sure a plain part of a line, for which size, `overflow` and `transform` do not count.
  final bool isInline;

  /// What lies behind blocks inside of an inline element, or behind the caption of a table.
  final List<Rgb> outer;
  final bool isRtl;

  /// Inside a box that cuts off without scrolling.
  final bool inCut;
  final double cellPadding, cellGap;

  /// Inside `filter: grayscale()`.
  final bool isGrey;

  /// The root element has a background, so that of the body fills only its box.
  final bool hasCanvas;

  /// A flexible box or grid that does not put its children at the start, one with columns, or a grid.
  final bool pushes, isColumn, isGrid;
  final double afterMargin;

  /// Colours of a gradient that may lie behind the text.
  final List<Rgb> maybeBehind;

  /// Cannot be undone by a child: `display: none`, zero size, off screen.
  final bool hidden;

  /// Can be undone by a child: `visibility: hidden`.
  final bool invisible;

  /// Something about this element was not understood and could hide its text.
  final bool doubt;

  /// Inside a box that cuts off its content, also one that scrolls.
  final bool clipped;

  /// The innermost box that cuts off without scrolling.
  final Clip? clip;

  /// Smallest height or width of a surrounding box that cuts off its content.
  final double room;

  /// Size of the box, for percentages; the height is null if unknown.
  final double width;
  final double? height;

  /// Height of the table around a cell, and how much of the free height lies above the content.
  final double tall, toBottom;

  /// Children get no space: a grid with an empty track.
  final bool squeezes, flexes;

  /// Product of all `zoom` and `scale`, and of all `opacity`.
  final double scale, opacity, ownOpacity;

  /// How far the boxes around this were moved out to the left and the top, never positive,
  /// and to the right and down, never negative. One does not make up for the other.
  final double x, y, right, down;

  /// Smallest and largest size that the letters may have.
  final double fontSize, fontLarge;

  /// Line heights, each in points or as a factor of the font size.
  final List<(double, bool)> lines;
  final List<Rgb> colors;

  /// `-webkit-text-fill-color`, which wins over [colors]; null where not set.
  final List<Rgb?> fills;
  final Rgb linkColor;
  final List<Rgb> bodyColors;

  /// Colours that may lie behind the text, without pictures.
  final List<Rgb> backgrounds;

  /// A picture or gradient lies above [backgrounds]. Only the colours of gradients are
  /// known; other pictures are not relied on, as they may be missing or see-through.
  final bool picture;
  final List<Rgb> pictureColors;

  /// Space between letters, and how much of the free space lies left of the text: 0, a half or 1.
  final double spacing, toRight;

  /// Words that are too long go on in the next line.
  final bool breaksWords;

  /// For the children of a flexible box.
  final FlexRow? row;
  final bool preformatted, noWrap, bold, italic, strike;

  /// Where the box ends inside [clip], if it has a height of its own.
  final double end;

  /// Space below the content, or behind it within a line.
  final double after;
  final bool isBlock;

  /// Inside a box with `position: absolute` or `fixed`.
  final bool isAlone;

  double get lineHeight => lines.map((l) => l.$2 ? l.$1 * fontLarge : l.$1).fold(1, math.max);

  /// The same place and look, but hidden.
  Style hide() => Style(hidden: true, fontSize: fontSize, fontLarge: fontLarge, colors: colors, backgrounds: backgrounds);

  Iterable<Rgb> get _inks => {for (final fill in fills) if (fill == null) ...colors else fill}.map((c) => c.fade(opacity));

  bool get _tooPale {
    final inks = _inks;
    if (inks.any((c) => c.a < .1)) return true;
    bool lost(List<Rgb> behind) => inks.any((c) => behind.any((b) => !c.readableOn(b) || isGrey && (c.over(b).grey.r - b.grey.r).abs() <= 40));
    if (pictureColors.isEmpty) return lost(backgrounds);
    return inks.any((c) => !pictureColors.any((p) => c.readableOn(p)));
  }

  bool get _overPicture =>
      picture && {for (final fill in fills) if (fill == null) ...colors else fill}.any((c) => (pictureColors.isEmpty ? [...backgrounds, ...maybeBehind] : pictureColors).any((b) => !c.fade(opacity).readableOn(b)));

  bool get hidesText =>
      hidden ||
      invisible ||
      fontSize * scale < 4 ||
      fontLarge * scale > 500 ||
      room < fontLarge / 2 ||
      (clipped && lines.any((l) => (l.$2 ? l.$1 * fontSize : l.$1) < fontSize * .3)) ||
      _tooPale;

  /// Whether the text may be hidden in a way that cannot be told.
  bool get isDoubtful => doubt || leansRight && toRight < 1 || _overPicture;

  /// The part of [text] that can be seen.
  String show(String text) {
    if (hidesText) return '';
    if (clip == null) return text;
    final parts = preformatted ? text.split('\n') : [text.replaceAll(RegExp(r'[ \t\r\n\f]+'), ' ')];
    final out = <String>[];
    for (final (i, part) in parts.indexed) {
      if (i > 0) clip!.lineBreak(this);
      if (!_visibleOrFixed.hasMatch(part)) {
        out.add(part);
        continue;
      }
      final count = clip!.place(part, this);
      if (_inks.any((c) => clip!.exposed.any((b) => !c.readableOn(b)))) return '';
      if (count < part.length) {
        // Not within a word, unless it is the only one.
        final space = part.lastIndexOf(' ', count);
        out.add(part.substring(0, space > 0 ? space : 0));
        for (final rest in parts.skip(i + 1)) {
          clip!.lineBreak(this);
          clip!.place(rest, this);
        }
        break;
      }
      out.add(part);
    }
    return out.join('\n');
  }

  /// Fixed spaces take up room, too.
  static final _visibleOrFixed = RegExp(r'[^ \t\r\n\f]');

  /// Called after the last child.
  void close() {
    final clip = this.clip, flow = this.flow;
    if (clip == null || flow == null) return;
    final isOwn = !identical(clip, flow);
    if (isOwn && clip.cutsOff && clip.overflows) clip.notes.doubt = true;
    if (!isBlock) {
      if (!isAlone) flow.skip(after);
      return;
    }
    clip.flush();
    if (hasHeight && !(isOwn && clip.cutsOff) && flow.used > end + 6) clip.notes.spills = true;
    flow.endAt(end, exactly: hasHeight);
    flow.space(after);
    flow.margin(afterMargin);
  }
}

const _pictures = {'img', 'svg', 'video', 'canvas', 'iframe', 'object', 'embed'};

const _inlineTags = {
  'a', 'abbr', 'acronym', 'b', 'bdi', 'bdo', 'big', 'cite', 'code', 'data', 'del', 'dfn', 'em', 'font', 'i', 'img', 'ins', 'kbd', 'label', 'mark', 'nobr', 'q', 'rt', 'ruby', //
  's', 'samp', 'small', 'span', 'strike', 'strong', 'sub', 'sup', 'time', 'tt', 'u', 'var', 'wbr', 'br', 'td', 'th',
};

class Styles {
  Styles(Document document, {required bool quirks}) : _cascade = Cascade(document, quirks: quirks) {
    rootFont = 16;
  }
  final Cascade _cascade;

  /// Something in the mail was not understood, or lies where it may cover text.
  bool get isDoubtful => _cascade.incomplete || _covered || _notes.doubt;
  var _covered = false;
  final _notes = Notes();

  /// Something outside of the styles makes it unclear what programs show.
  void note() => _notes.doubt = true;

  /// The style around the root element.
  late final root = Style(clip: Clip(viewportWidth, double.infinity, () => 0, null, x: 0, y: 0, left: 0, up: 0, notes: _notes, isPage: true));

  /// Margins of browsers above and below a block, in letters.
  static double _usualMargin(Element e) => switch (e.localName) {
        'p' || 'blockquote' || 'dl' || 'figure' || 'h3' || 'pre' => 1,
        'ul' || 'ol' || 'menu' || 'dir' => const {'li', 'ul', 'ol'}.contains(e.parent?.localName) ? 0 : 1,
        'h1' => .67,
        'h2' => .83,
        'h4' => 1.33,
        'h5' => 1.67,
        'h6' => 2.33,
        'hr' => .5,
        _ => 0,
      };

  static double _usualIndent(Element e) => const {'ul', 'ol', 'menu', 'dir', 'blockquote', 'figure', 'dd'}.contains(e.localName) ? 40 : 0;

  static const _colored = {'body', 'table', 'thead', 'tbody', 'tfoot', 'tr', 'td', 'th', 'marquee'};

  /// Chrome knows the attribute only on these.
  static Rgb? _ownColor(Element e) => _colored.contains(e.localName) ? Rgb.attribute(e.attributes['bgcolor']) : null;

  /// The style of [element] inside a parent with [parent].
  Style compute(Element element, Style parent) {
    final v = _cascade.apply(element);
    final tag = element.localName;

    // Letters.
    final sizes = <double>[];
    for (final d in v['font-size']) {
      for (final p in {parent.fontSize, parent.fontLarge}) {
        sizes.add(_fontSize(d, tag, p, element));
      }
    }
    final size = sizes.reduce(math.min), large = sizes.reduce(math.max);
    double? points(Declared? d, double? percentOf) {
      if (d == null || d.words.length != 1) return null;
      return pixels(d.words.single, d.words.single.number < 0 ? large : size, percentOf: percentOf);
    }

    /// Smallest or largest value in points; a value that is not understood is [opaque].
    double extreme(String name, double Function(double, double) pick, double opaque, {double percentOf = viewportWidth}) {
      double? result;
      for (final d in v[name]) {
        final n = d == null ? 0.0 : d.opaque ? opaque : points(d, percentOf) ?? 0;
        result = result == null ? n : pick(result, n);
      }
      return result!;
    }

    double low(String name) => extreme(name, math.min, -1e6);
    double high(String name) => extreme(name, math.max, 1e6, percentOf: parent.width);

    final linkColor = (tag == 'body' ? Rgb.attribute(element.attributes['link']) : null) ?? parent.linkColor;
    final attribute = switch (tag) {
      'body' => Rgb.attribute(element.attributes['text']),
      'font' => Rgb.attribute(element.attributes['color']),
      'a' when element.attributes.containsKey('href') => linkColor,
      'button' || 'mark' => black,
      _ => null,
    };
    final natural = attribute != null
        ? [attribute]
        // Old mails without a doctype give tables the colour of the body.
        : tag == 'table' && _cascade.quirks
            ? parent.bodyColors
            : parent.colors;
    final colors = _few({
      for (final d in v['color'])
        ...switch (d?.word) {
          null => natural,
          'inherit' || 'unset' || 'currentcolor' => parent.colors,
          'revert' => tag == 'a' ? [linkColor] : tag == 'button' || tag == 'mark' ? const [black] : parent.colors,
          'initial' => const [black],
          _ => [_color(d!)],
        },
    });
    final fills = _few({
      for (final d in v['text-fill-color'])
        ...switch (d?.word) {
          null || 'inherit' || 'unset' => parent.fills,
          'initial' || 'currentcolor' => const <Rgb?>[null],
          _ => [_color(d!)],
        },
    });

    // Boxes that cut off.
    final overflow = [...v['overflow-x'], ...v['overflow-y']].map((d) => d == null ? 'visible' : d.opaque ? 'hidden' : d.word);
    final contained = {for (final d in v['contain']) if (d != null) ...d.opaque ? const ['strict'] : d.words.map((t) => t.name)};
    final paints = contained.any(const {'paint', 'strict', 'content'}.contains);
    final display = {for (final d in v['display']) if (d != null) d.opaque ? 'none' : d.words.last.name};
    final position = {for (final d in v['position']) d == null ? 'static' : d.opaque ? 'absolute' : d.word};
    final placed = position.any((p) => p != 'static'), apart = position.contains('absolute') || position.contains('fixed');
    final floats = v['float'].any((d) => d != null && (d.opaque || d.word != 'none'));
    final isInline = display.every((d) => d == 'inline') && _inlineTags.contains(tag) && !const {'img', 'td', 'th'}.contains(tag) && !floats && !apart && !parent.flexes && !parent.isGrid;
    // Cells, rows and tables grow with their content.
    final isCell = (tag == 'td' || tag == 'th') && display.isEmpty, isTable = const {'table', 'thead', 'tbody', 'tfoot', 'tr'}.contains(tag) && display.isEmpty;
    final grows = isInline || (isTable || isCell && !v.has('max-width')) && !_cascade.hasFixedTables;
    final cuts = tag == 'marquee' || !grows && (paints || overflow.any(const {'hidden', 'clip'}.contains));
    final clips = cuts || !isInline && overflow.any(const {'auto', 'scroll', 'overlay'}.contains);
    final own = switch (tag) {
      'hr' => double.tryParse(element.attributes['size'] ?? ''),
      'textarea' => (double.tryParse(element.attributes['rows'] ?? '') ?? 2) * 15,
      'select' => (double.tryParse(element.attributes['size'] ?? '') ?? 1) * 17,
      _ when tag != 'img' && _pictures.contains(tag) => double.tryParse(element.attributes['height'] ?? '') ?? 150.0,
      'img' => switch (double.tryParse(element.attributes['height'] ?? '')) { null => null, final h => h + 2 * (double.tryParse(element.attributes['vspace'] ?? '') ?? 0) },
      _ => null,
    };
    var width = _side(v, 'width', size, parent.width);
    final height = _side(v, 'height', size, parent.height);
    // The usual way to cut a long line in a cell: no width of its own, but all that is left.
    if (isCell && v['width'].every((d) => d != null && !d.opaque && d.words.single.kind == Kind.percent && d.words.single.number >= 50)) width = points(v['width'].first, parent.width);
    var room = grows ? double.infinity : math.min(width ?? double.infinity, isCell || isTable ? double.infinity : height ?? double.infinity);
    if ((parent.flexes || parent.isGrid) && clips && !apart && (parent.height ?? 99) < 4) room = 0;
    final emptyTracks = v['grid-tracks'].any((d) => d?.opaque ?? false);
    final sizeless = contained.any(const {'size', 'strict'}.contains) || v['container-type'].any((d) => d != null && (d.opaque || d.word == 'size'));
    if (emptyTracks || parent.squeezes || sizeless && height == null) room = 0;
    if (parent.flexes && v['flex-grow'].any((d) => d == null || d.opaque || d.words.single.number <= .001)) {
      for (final d in v['flex-basis']) {
        if (d != null) room = math.min(room, d.opaque ? 0 : points(d, parent.width) ?? room);
      }
    }
    bool isPast(String a, String b) => [a, b].every((n) => v[n].any((d) => d != null && !d.opaque && d.word.isEmpty)) &&
        [a, b].expand((n) => v[n].nonNulls).where((d) => d.words.single.kind == Kind.percent).fold(0.0, (sum, d) => sum + d.words.single.number) >= 99;
    if (apart && (height == null && isPast('top', 'bottom') || width == null && isPast('left', 'right'))) room = 0;
    if (parent.flexes && clips && !apart && width == null && !v['flex-basis'].any((d) => (points(d, parent.width) ?? 0) >= 4)) {
      // What the other children take for sure.
      var taken = 0.0;
      for (final other in element.parent?.children ?? const <Element>[]) {
        if (identical(other, element)) continue;
        final o = _cascade.apply(other);
        taken += [...o['flex-basis'], ...o['width'], ...o['min-width']].map((d) => points(d, parent.width)).nonNulls.fold(0.0, math.max);
      }
      if (taken >= parent.width * .99) room = 0;
    }
    if (apart && (parent.height ?? 99) < 4 && height == null && v.has('top') && v.has('bottom')) room = 0;

    // Lines.
    final lines = _few({
      for (final d in v['line-height'])
        ...switch (d?.word) {
          null || 'inherit' || 'unset' => parent.lines,
          'normal' || 'initial' => const [(1.15, true)],
          _ => [d!.opaque ? (0.0, true) : d.words.single.kind == Kind.number ? (d.words.single.number, true) : (points(d, size) ?? 0, false)],
        },
    });
    final line = lines.map((l) => l.$2 ? l.$1 * large : l.$1).fold(1.0, math.max);
    final strut = isInline ? math.max(line, parent.strut) : line;
    var limit = isCell || isTable || isInline ? double.infinity : height ?? double.infinity;
    if (cuts && parent.flexes && !parent.isColumn && !apart) limit = math.min(limit, parent.height ?? double.infinity);
    for (final d in v['line-clamp']) {
      if (d != null && d.word != 'none') limit = math.min(limit, d.opaque ? 0 : d.words.single.number * line);
    }

    // Place.
    var scale = parent.scale, moveX = 0.0, moveY = 0.0, right = 0.0, down = 0.0, turned = false, isTilted = false;
    for (final name in const ['zoom', 'scale', 'rotate', 'translate', 'transform']) {
      if (!v.has(name) || isInline && name != 'zoom') continue;
      var smallest = double.infinity, leftmost = double.infinity, top = double.infinity;
      for (final d in v[name]) {
        final t = d == null || name == 'zoom' && d.word == 'normal'
            ? Transform.none
            : d.opaque
                ? null
                : name == 'zoom'
                    ? Transform(factor(d.words.single)!, factor(d.words.single)!, 0, 0)
                    : Transform.parse(name, d.words, size, viewportWidth);
        turned |= t != null && !identical(t, Transform.none);
        isTilted |= t != null && name != 'zoom' && (t.isTilted || t.largest > 1.15);
        smallest = math.min(smallest, t == null || t.largest > 20 ? 0 : t.scale);
        leftmost = math.min(leftmost, t?.x ?? 0);
        top = math.min(top, t?.y ?? 0);
        right = math.max(right, t?.x ?? 0);
        down = math.max(down, t?.y ?? 0);
      }
      scale *= smallest;
      moveX += leftmost;
      moveY += top;
    }
    double ifPlaced(double n) => placed ? n : 0;
    final marginLeft = low('margin-left'), marginTop = isInline ? 0.0 : low('margin-top');
    final indent = v.has('text-indent') && !isInline ? math.min(low('text-indent'), 0.0) : parent.indent;
    // A relative box moves away from the side that is named.
    final fromRight = placed ? high('right') : 0.0, fromBottom = placed ? high('bottom') : 0.0;
    double sized(String name, double of) {
      final text = element.attributes[name] ?? '', n = double.tryParse(text.replaceFirst('%', '')) ?? 0;
      return text.endsWith('%') ? n * of / 100 : n;
    }

    final inTable = const {'table', 'tr', 'td', 'th', 'tbody', 'thead', 'tfoot'}.contains(tag);
    final tall = inTable ? math.max(parent.tall, math.max(height ?? 0, sized('height', 0))) : 0.0;
    final alignments = {for (final d in v['align']) if (d != null) ...d.opaque ? const ['end'] : d.words.map((t) => t.name)};
    final reversed = v['flex-direction'].any((d) => d != null && (d.opaque || d.words.any((t) => t.name.endsWith('reverse'))));
    final toBottom = reversed || alignments.any((w) => w.endsWith('end') || w == 'baseline') ? 1.0 : alignments.contains('center') ? .5 : 0.0;
    final isFlexible = display.any((d) => d.contains('flex') || d.contains('grid') || d.startsWith('-webkit-'));
    final pushes = isFlexible && (toBottom > 0 || v['shift'].any((d) => d != null));
    if (isCell) down += v.has('padding-top') ? high('padding-top') : parent.cellPadding;
    if (parent.clip?.height case final limit? when limit.isFinite) {
      down += math.max(0, (height ?? 0) - limit) * parent.toBottom;
      if (tag == 'td' || tag == 'th' || display.contains('table-cell')) {
        final vertical = [...v['vertical-align'].nonNulls.map((d) => d.word), element.attributes['valign'] ?? ''].join(' ').lower;
        final share = vertical.contains('top') ? 0.0 : vertical.contains('bottom') ? 1.0 : tag == 'td' || tag == 'th' || vertical.contains('middle') ? .5 : 0.0;
        final all = math.max(tall, height ?? 0);
        if (all > limit) down += (all - line) * share;
      }
    }
    final aligned = {for (final d in v['text-align']) if (d != null && !const {'inherit', 'unset'}.contains(d.word)) d.opaque ? 'right' : d.word};
    final align = aligned.isEmpty ? tag == 'center' ? 'center' : (element.attributes['align'] ?? '').lower : aligned.join(' ');
    final toRight = align.contains('right') || align.contains('end') ? 1.0 : align.contains('center') || align.contains('middle') ? .5 : aligned.isEmpty ? parent.toRight : 0.0;
    // Text at the right of a box that is wider than the one that cuts it off.
    final outside = (width ?? 0) - (parent.clip?.width ?? viewportWidth);
    if (outside > 0) right += outside * toRight;
    var spacing = parent.spacing;
    for (final d in v['letter-spacing']) {
      if (d != null) spacing = d.word == 'normal' ? 0 : math.max(points(d, null) ?? 0, 0);
    }
    var wordSpacing = parent.wordSpacing;
    for (final d in v['word-spacing']) {
      if (d != null) wordSpacing = d.word == 'normal' ? 0 : math.max(points(d, null) ?? 0, 0);
    }
    if (width != null && width >= 900 && turned) right += width;
    final x = parent.x + ifPlaced(low('left')) + marginLeft + moveX - (position.contains('relative') && !v.has('left') ? math.max(fromRight, 0) : 0);
    final y = parent.y + ifPlaced(low('top')) + marginTop + moveY - (position.contains('relative') && !v.has('top') ? math.max(fromBottom, 0) : 0);
    final push = parent.push + math.max(high('margin-left'), 0) + math.max(high('padding-left'), 0) + (v.has('margin-left') || v.has('padding-left') ? 0 : _usualIndent(element)) + ifPlaced(math.max(high('left'), 0));
    final lowest = low('vertical-align');
    right += parent.right + ifPlaced(math.max(high('left'), -low('right'))) + high('margin-left') + high('padding-left') + (v.has('margin-left') || v.has('padding-left') ? 0 : _usualIndent(element)) + math.max(high('text-indent'), 0);
    down += parent.down + ifPlaced(math.max(high('top'), -low('bottom'))) + math.max(-lowest, 0);
    final farthest = [high('left'), high('top'), high('right'), high('bottom'), high('margin-left'), high('margin-top'), high('margin-right'), high('text-indent')];
    // Scrolling never reaches what is fixed outside of the window.
    final fixed = position.contains('fixed');
    final away = fixed && (right >= viewportWidth * .95 || down >= viewportWidth * .95 || ifPlaced(low('bottom')) <= -1.5 * size || ifPlaced(low('right')) <= -4 * size) ||
        [x, y, down, indent].any((n) => n.abs() >= 3000) ||
        right >= 900 ||
        farthest.any((n) => n >= 3000) ||
        fromRight >= viewportWidth ||
        position.contains('fixed') && down >= 1000 ||
        apart && !v.has('top') && fromBottom >= 300 ||
        [ifPlaced(low('right')), ifPlaced(low('bottom')), low('margin-right')].any((n) => n <= -300) ||
        low('letter-spacing') < -size / 2.1 ||
        low('word-spacing') < -size * 4 ||
        math.max(high('letter-spacing'), high('word-spacing')) >= 100;

    var opacity = 1.0;
    for (final d in v['opacity']) {
      if (d != null) opacity = math.min(opacity, d.opaque ? 0 : d.word == 'inherit' ? parent.ownOpacity : factor(d.words.single)!.clamp(0.0, 1.0));
    }

    // Background.
    var (backgrounds, picture, pictureColors, maybeBehind, isOddPicture) = _background(element, v, parent, colors, isBlockInLine: parent.isInline && !isInline);
    final clippedBackground = v['background-clip'].any((d) => d != null && (d.opaque || d.word == 'text'));
    final clippedToContent = v['background-clip'].any((d) => d?.word == 'content-box');

    // Beside the other children of a flexible box, a grid or a row.
    if (parent.row case final row? when !apart && !(row.isTable && display.contains('block'))) {
      right += row.next(math.max(sized('width', parent.width), v['flex-basis'].map((d) => points(d, parent.width)).nonNulls.fold(width ?? 0, math.max)) + high('padding-left') + high('padding-right') + math.max(high('margin-left'), 0) + math.max(high('margin-right'), 0),
          shrinks: v['flex-shrink'].every((d) => d == null || !d.opaque && d.words.single.number > 0));
    }

    final noWrap = v['text-wrap-mode'].any((d) => d == null || const {'inherit', 'unset'}.contains(d.word) ? parent.noWrap || tag == 'nobr' || element.attributes.containsKey('nowrap') : d.opaque || d.word == 'nowrap');

    // The place inside the box that cuts off.
    final isBlock = floats ||
        (display.isEmpty ? !_inlineTags.contains(tag) : !display.any((d) => d == 'inline' || noWrap && d.startsWith('inline')));
    final inLine = !isBlock && noWrap;
    double borderOf(String name) => v[name].nonNulls.expand((d) => d.words).map((t) => pixels(t, size) ?? 0).fold(0.0, math.max);
    final border = borderOf('border-size'), side = borderOf('border-side');
    right += side;
    double marginOf(String name) => isInline || isTable || isCell ? 0 : v[name].map((d) => d == null ? _usualMargin(element) * size : points(d, parent.width) ?? 0).fold(0.0, math.max).clamp(0, 3000);
    var clip = apart ? parent.clip?.restarted() : parent.clip;
    if (isBlock && !apart) {
      clip?.flush();
      clip?.margin(marginOf('margin-top'));
      clip?.space(high('padding-top').clamp(0, 3000) + border + (tag == 'tr' ? parent.cellGap : 0));
    }
    final started = clip?.used ?? 0;
    final before = math.max(high('margin-left'), 0) + math.max(high('padding-left'), 0) + side;
    if (!isBlock && !apart) clip?.skip(before.clamp(0, 3000) + (tag == 'td' || tag == 'th' ? 0 : math.max(width ?? 0, tag == 'img' ? sized('width', 0) : 0)));
    // White text on a dark box is only seen where the box is.
    final flow = clip;
    final ownColors = v['background-color'].any((d) => d != null && d.word != 'transparent') || _ownColor(element) != null || pictureColors.isNotEmpty && v.has('background-image');
    if (ownColors && !cuts && (tag != 'body' || parent.hasCanvas) && tag != 'html' && !(display.isEmpty ? _inlineTags.contains(tag) && tag != 'td' && tag != 'th' : display.contains('inline'))) {
      final stretches = inTable || tag == 'td';
      final boxWidth = math.max(stretches ? parent.width : width ?? parent.width, 1).toDouble();
      double? content;
      final holdsFloats = inTable || floats || apart || display.any(const {'flow-root', 'inline-block', 'flex', 'grid', 'table', 'table-cell'}.contains) || _cascade.clearsFloats || height != null || element.querySelector('[style*=clear],br[clear]') != null;
      clip = Clip(boxWidth, stretches ? double.infinity : limit, () => content ??= _contentHeight(element, line, large, boxWidth, floats: holdsFloats), clip,
          x: right - math.max(high('text-indent'), 0) - high('padding-left'), y: down, left: math.min(x, 0), up: math.min(y, 0), notes: _notes, behind: parent.backgrounds, isSolid: picture || v['background-color'].every((d) => d == null || !d.opaque && (colorValue(d.words.single)?.a ?? 0) == 1));
    }
    if (cuts) {
      final inside = v['box-sizing'].any((d) => d != null && (d.opaque || d.word == 'border-box'));
      final boxWidth = math.max(width ?? parent.width, 1).toDouble();
      double? content;
      clip = Clip(boxWidth, limit, () => content ??= _contentHeight(element, line, large, boxWidth, floats: true), clip, left: math.min(x, 0), up: math.min(y, 0), x: right - math.max(high('text-indent'), 0) - high('padding-left'), y: down, notes: _notes, used: inside ? high('padding-top') + (side > 0 ? 2 * border : border) : 0);
    }

    final visibility = {
      for (final d in v['visibility'])
        switch (d?.word) {
          null || 'inherit' || 'unset' => parent.invisible,
          'visible' || 'initial' => false,
          _ => true,
        },
    };
    // The background of a box that is not seen itself is not drawn.
    if (visibility.contains(true)) backgrounds = _few({...backgrounds, ...parent.backgrounds});

    // An inner shadow lies above the background and below the text.
    final inks = [for (final fill in fills) if (fill == null) ...colors else fill];
    for (final d in v['box-shadow']) {
      if (d == null || d.opaque || d.word.isNotEmpty) continue;
      final shadows = Shadow.parse(d.words, size) ?? const [];
      final inner = shadows.where((s) => s.isInset);
      final high = inner.fold(0.0, (sum, s) => sum + s.y.abs() + 2 * math.max(s.spread, 0) + s.blur), wide = inner.map((s) => s.x.abs() + math.max(s.spread, 0) + s.blur / 2).fold(0.0, math.max);
      if (high >= line / 2 || wide >= size) {
        backgrounds = _few({...backgrounds, for (final s in inner) for (final b in backgrounds) ...s.color == null ? inks.map((c) => c.over(b)) : [s.color!.over(b)]});
      }
      _covered |= shadows.any((s) => !s.isInset && (s.color?.a ?? 1) >= .5 && math.max(s.x.abs(), -s.y) + s.spread >= 10);
    }

    // An outline moved inwards lies above the text, one that is wide above that of others.
    var outline = 0.0;
    for (final d in [...v['outline'], ...v['outline-width']].nonNulls) {
      if (d.opaque || d.words.any((t) => t.name == 'none')) continue;
      outline = math.max(outline, d.words.map((t) => pixels(t, size) ?? 3).fold(0.0, math.max));
    }
    final offsets = v['outline-offset'].nonNulls.map((d) => points(d, null) ?? -99.0).fold(0.0, math.min);
    final isOutlined = offsets < 0 && outline >= line * .3;
    _covered |= outline >= 8 || offsets < 0 && outline >= line * .15;

    // The same for lines through the text; one below it does no harm unless it was moved.
    var isStruck = false;
    final marks = {for (final name in const ['text-decoration', 'text-decoration-line']) for (final d in v[name].nonNulls) ...d.words.map((t) => t.name)};
    for (final d in [...v['text-decoration'], ...v['text-decoration-thickness']].nonNulls) {
      final thickness = d.words.map((t) => pixels(t, size, percentOf: size) ?? 0).fold(0.0, math.max);
      isStruck |= thickness > (marks.contains('line-through') || marks.contains('overline') || v.has('underline-offset') ? math.min(size * .3, 4) : size * .6);
    }

    // Round corners cut off text, or leave it without its background.
    var isRound = false;
    if (v.has('radius') && height != null && (cuts || ownColors) && toRight == 0) {
      for (final t in v['radius'].nonNulls.expand((d) => d.words)) {
        final radius = math.min(pixels(t, size, percentOf: math.min(height, width ?? viewportWidth)) ?? 99, math.min(height, width ?? viewportWidth) / 2);
        isRound |= radius * .29 > size * .8 + math.min(high('padding-left'), high('padding-top'));
      }
    }

    final isRtl = switch ((element.attributes['dir'] ?? '').lower) {
      _ when v.has('direction') => v['direction'].any((d) => d?.word == 'rtl'),
      'rtl' => true,
      'ltr' => false,
      _ => parent.isRtl,
    };
    final inCut = cuts || parent.inCut;
    final boxWidth = math.max(width ?? 0, sized('width', parent.width));
    // What is wider than its box can go beyond the left side, or lie where the box cuts off.
    final isTooWide = !isInline && boxWidth > parent.width * 1.05 && (parent.inCut || parent.pushes || isRtl) || (isRtl || pushes) && (width ?? viewportWidth) < 100 || isRtl && noWrap && width != null;
    // Its right end lies at the right end of the box, so what stands there can be seen.
    final isAtRight = v['float'].any((d) => d?.word == 'right') || tag == 'table' && (element.attributes['align'] ?? '').lower == 'right';
    final isLeft = fixed && ([ifPlaced(low('left')), ifPlaced(low('top')), low('bottom'), low('right'), marginLeft, marginTop, moveX, moveY].any((n) => n < 0) || right > 300 || down > 200) ||
        apart && !v.has('left') && fromRight > parent.width - size;
    // Scrolling reaches it, but nobody looks there. Or it stands at the right end of a box and is moved further.
    final isFar = (ifPlaced(high('left')) >= viewportWidth * .95 || ifPlaced(high('top')) >= 500 || marginOf('margin-top') >= 500 || high('padding-top') >= 500 || math.max(high('margin-left'), high('padding-left')) > viewportWidth) ||
        toRight > 0 && ifPlaced(high('left')) + math.max(moveX, 0) >= math.max(size, 10) && !(parent.clip?.isPage ?? true);
    final shifts = v['shift'].any((d) => d != null && (inCut || d.words.any((t) => t.kind == Kind.string && t.text.trim().length > 1)));
    final isUnscrolled = (tag == 'html' || tag == 'body') && v['overflow-y'].any((d) => d != null && const {'hidden', 'clip'}.contains(d.word));
    final space = v['white-space'].first;
    final weight = v['font-weight'].first, slant = v['font-style'].first;
    final decoration = [...v['text-decoration'], ...v['text-decoration-line']].nonNulls;
    bool isOpaque(String name) => v[name].any((d) => d?.opaque ?? false);
    final oddFont = v['font-family'].nonNulls.any((d) => d.opaque ? _cascade.oddFonts.isNotEmpty : _cascade.isOddFont(d.words)) ||
        element.attributes['face'] != null && _cascade.isOddFont(tokenize(element.attributes['face']!));
    final hidden = parent.hidden ||
        element.attributes.containsKey('hidden') ||
        element.attributes.containsKey('popover') ||
        clips && room <= 1 ||
        scale < .05 ||
        away ||
        opacity <= .1 ||
        oddFont ||
        isOutlined ||
        isStruck ||
        tag == 'marquee' && (sized('height', 999) < size * .6 && element.attributes.containsKey('height') || sized('width', 999) < size * .6 && element.attributes.containsKey('width')) ||
        turned && isOpaque('transform-origin') ||
        display.any(const {'none', 'table-column', 'table-column-group'}.contains) ||
        v['z-index'].any((d) => d != null && (d.opaque || d.word.isEmpty && d.words.single.number < 0)) ||
        _hiding.any(isOpaque) ||
        _isCollapsed(element);
    if (v['visibility'].any((d) => d != null && (d.opaque || d.word == 'collapse')) && (tag == 'col' || tag == 'colgroup')) _collapse(element);
    // The next element can lie above the end of this one.
    if (!isInline && low('margin-bottom') <= -math.max(size, 10) * .6) _covered = true;
    final pulled = [marginTop, marginLeft, low('margin-right'), ifPlaced(low('top')), ifPlaced(low('left')), -fromRight, -fromBottom].reduce(math.min);
    if ((apart || moveX.abs() > size || pulled <= -math.max(size, 10) * .4 || math.min(x, y) < -math.max(size, 10) || v.has('grid-place')) && !hidden) _covered |= _paints(element, v);
    if (_notes.spills && (placed || opacity < 1 || !isBlock || turned || display.any((d) => d.startsWith('inline-'))) || _notes.floats && placed) _covered |= !hidden && _paints(element, v);
    if (floats) _notes.floats = true;
    // Something high up in a line moves the rest of it down.
    if (inCut && high('vertical-align') > line / 2) _covered = true;
    _covered |= v['outline'].followedBy(v['outline-width']).any((d) => d?.opaque ?? false) || shifts || v['covers'].any((d) => d != null);
    if (tag == 'html') rootFont = size;
    return Style(
      hidden: hidden,
      invisible: visibility.contains(true),
      doubt: parent.doubt || v.doubt || clippedBackground || clippedToContent || isOddPicture || isTilted || isRound || isTooWide && !isAtRight || isUnscrolled || isLeft || isFar ||
          isCell && clips && _cascade.hasFixedTables && (element.parent?.children.length ?? 0) > 1 ||
          clips && parent.isColumn && parent.height != null && !apart || _doubtful.any(isOpaque),
      clipped: parent.clipped || clips,
      clip: clip,
      room: clips ? math.min(parent.room, room) : parent.room,
      width: isInline ? parent.width : width ?? (boxWidth > 0 ? boxWidth : parent.width),
      height: isInline ? parent.height : height,
      squeezes: emptyTracks,
      flexes: display.contains('flex') || display.contains('inline-flex') || display.contains('-webkit-flex'),
      scale: scale,
      opacity: parent.opacity * opacity,
      ownOpacity: opacity,
      x: math.min(x, 0),
      y: math.min(y, 0),
      right: math.max(right, 0),
      down: math.max(down, 0),
      fontSize: size,
      fontLarge: large,
      lines: lines,
      colors: colors,
      fills: fills,
      linkColor: linkColor,
      bodyColors: tag == 'body' ? colors : parent.bodyColors,
      backgrounds: clippedBackground || display.contains('contents') ? _few({...backgrounds, ...parent.backgrounds}) : backgrounds,
      picture: picture,
      pictureColors: pictureColors,
      spacing: spacing,
      breaksWords: [...v['word-break'], ...v['overflow-wrap']].any((d) => d != null)
          ? [...v['word-break'], ...v['overflow-wrap']].any((d) => d != null && d.state == State.valid && const {'break-all', 'break-word', 'anywhere'}.contains(d.word))
          : parent.breaksWords,
      toRight: toRight,
      tall: tall,
      toBottom: display.any(const {'flex', 'inline-flex', 'grid', 'inline-grid'}.contains) ? toBottom : 0,
      row: tag == 'tr' || (display.contains('flex') || display.contains('inline-flex')) && !v['flex-direction'].any((d) => d != null && d.words.any((t) => t.name.startsWith('column')))
          ? FlexRow(width ?? parent.width, element.children.length, isTable: tag == 'tr', wraps: [...v['flex-direction'], ...v['flex-wrap']].any((d) => d != null && d.words.any((t) => t.name.startsWith('wrap'))))
          : display.contains('grid') && v.has('grid-columns')
              ? FlexRow(width ?? parent.width, 0, columns: [for (final t in v['grid-columns'].nonNulls.first.words) pixels(t, size, percentOf: width ?? parent.width) ?? 0])
              : null,
      preformatted: space == null || const {'inherit', 'unset'}.contains(space.word) ? tag == 'pre' || parent.preformatted : space.word.startsWith('pre') || space.word == 'break-spaces',
      noWrap: noWrap,
      bold: weight == null || weight.opaque || const {'inherit', 'unset'}.contains(weight.word)
          ? parent.bold || const {'b', 'strong', 'th'}.contains(tag)
          : const {'bold', 'bolder'}.contains(weight.word) || weight.words.single.number >= 600,
      italic: slant == null || const {'inherit', 'unset'}.contains(slant.word)
          ? parent.italic || const {'i', 'em', 'cite', 'var', 'dfn'}.contains(tag)
          : slant.words.first.name == 'italic',
      strike: parent.strike || const {'s', 'del', 'strike'}.contains(tag) || decoration.any((d) => d.words.any((t) => t.name == 'line-through')),
      end: started + math.max(height ?? own ?? 0, v.has('min-height') ? high('min-height') : 0),
      after: isBlock ? high('padding-bottom').clamp(0, 3000) + border + (tag == 'tr' ? 2 * parent.cellPadding : 0) : high('margin-right').clamp(0, 3000) + high('padding-right').clamp(0, 3000),
      afterMargin: isBlock ? marginOf('margin-bottom') : 0,
      flow: flow,
      strut: strut,
      indent: indent,
      wordSpacing: wordSpacing,
      isInline: isInline,
      outer: isInline ? (parent.isInline ? parent.outer : parent.backgrounds) : tag == 'table' ? (parent.isInline ? parent.outer : parent.backgrounds) : tag == 'tr' || tag == 'tbody' ? parent.outer : backgrounds,
      isRtl: isRtl,
      inCut: inCut,
      cellPadding: tag == 'table' ? (element.attributes.containsKey('cellpadding') ? sized('cellpadding', 0) : 1) : parent.cellPadding,
      cellGap: tag == 'table' ? (element.attributes.containsKey('cellspacing') ? sized('cellspacing', 0) : 2) : parent.cellGap,
      isGrey: parent.isGrey || v['filter'].any((d) => d != null && !d.opaque && d.word.isEmpty),
      hasCanvas: parent.hasCanvas || tag == 'html' && (v['background-color'].any((d) => d != null && d.word != 'transparent') || picture),
      pushes: pushes,
      isColumn: isFlexible && [...v['flex-direction'], ...v['flex-wrap']].any((d) => d != null && d.words.any((t) => t.name.startsWith('column'))),
      isGrid: display.any((d) => d.contains('grid')),
      maybeBehind: maybeBehind,
      leansRight: (isTooWide && isAtRight) || parent.leansRight,
      push: push,
      hasHeight: limit.isFinite,
      isTiny: math.min(width ?? 99, height ?? 99) <= 2,
      isBlock: (isBlock || !inLine && (own != null || height != null)) && !apart,
      isAlone: apart || floats || !cuts && parent.isAlone,
    );
  }

  static const _hiding = [
    'backdrop-filter', 'clip', 'clip-path', 'mask', 'mask-image', 'mask-border', 'mask-border-source', 'mask-box-image', 'mask-box-image-source', 'offset-path', 'offset', //
    'offset-position', 'mix-blend-mode', 'text-security', 'content-visibility', 'filter', 'content', 'font-size-adjust', 'text-stroke-width', 'transform', 'translate', 'scale', //
    'rotate', 'zoom', 'border-huge', 'box-shadow', 'outline', 'outline-width', 'text-decoration', 'text-decoration-thickness', 'text-size-adjust',
  ];

  static const _doubtful = [
    'unicode-bidi', 'writing-mode', 'color-scheme', 'background-blend-mode', 'direction', 'text-orientation', 'background-color', 'background-image', 'border-size', 'border-side', 'radius', //
  ];

  /// More than a few possible values are cut to one that hides.
  static List<T> _few<T>(Set<T> values) => values.length <= 16 ? values.toList() : throw const FormatException('too many possible styles');

  static Rgb _color(Declared d) => d.opaque ? const Rgb(0, 0, 0, 0) : colorValue(d.words.single)!;

  static double _fontSize(Declared? d, String? tag, double parent, Element element) {
    if (d == null) {
      if (tag == 'font') return _fontAttribute(element.attributes['size']) ?? parent;
      return switch (tag) { 'small' || 'sub' || 'sup' => parent / 1.2, 'h1' => parent * 2, 'h2' => parent * 1.5, _ => parent };
    }
    if (d.opaque) return 0;
    return switch (d.word) {
      '' => pixels(d.words.single, parent, percentOf: parent) ?? 0,
      'inherit' || 'unset' => parent,
      'initial' => 16,
      'smaller' => parent / 1.2,
      'larger' => parent * 1.2,
      final word => fontWords[word] ?? 0,
    };
  }

  /// `<font size>`, from 1 to 7, or a step from 3.
  static double? _fontAttribute(String? size) {
    final m = RegExp(r'^\s*([+-]?)(\d+)').firstMatch(size ?? '');
    if (m == null) return null;
    final n = int.parse(m[2]!.length > 3 ? '999' : m[2]!);
    return const [10.0, 13.0, 16.0, 18.0, 24.0, 32.0, 48.0][((m[1] == '+' ? 3 + n : m[1] == '-' ? 3 - n : n) - 1).clamp(0, 6)];
  }

  /// The smallest width or height the box may have; null if it follows from the content.
  static double? _side(Applied v, String side, double font, double? outer) {
    double? of(Declared? d) {
      if (d == null) return null;
      if (d.opaque) return 0;
      if (d.word == 'inherit') return outer;
      return d.word.isNotEmpty ? null : pixels(d.words.single, font, percentOf: outer);
    }

    final ratio = v['aspect-ratio'].nonNulls.where((d) => d.word.isEmpty).firstOrNull;
    if (side == 'height' && ratio != null && !v.has('height')) {
      final n = [for (final t in ratio.words) if (t.kind == Kind.number) t.number];
      return ratio.opaque || n.isEmpty ? 0 : (_side(v, 'width', font, outer) ?? viewportWidth) / (n.length > 1 ? n[0] / n[1] : n[0]);
    }
    final sizes = [for (final d in [...v[side], ...v['max-$side']]) ?of(d)];
    if (sizes.isEmpty) return null;
    // A smallest size counts only if it is certain.
    final floor = v['min-$side'].length == 1 ? of(v['min-$side'].single) ?? 0 : 0.0;
    return math.max(sizes.reduce(math.min), floor);
  }

  /// Roughly how high the content is, for boxes that grow with it.
  double _contentHeight(Element element, double line, double font, double width, {required bool floats}) {
    var height = 0.0, letters = 0;
    void visit(Element e) {
      if (!identical(e, element)) {
        final v = _cascade.apply(e);
        if (v['position'].any((d) => d != null && const {'absolute', 'fixed'}.contains(d.word))) return;
        if (!floats && v['float'].any((d) => d != null && d.word != 'none')) return;
      }
      letters += e.nodes.whereType<Text>().fold(0, (n, t) => n + t.data.trim().length);
      final own = _side(_cascade.apply(e), 'height', font, null);
      if (_pictures.contains(e.localName)) height += own ?? double.tryParse(e.attributes['height'] ?? '') ?? 0;
      if (own != null && !identical(e, element) && !_pictures.contains(e.localName)) {
        height += own;
        return;
      }
      if (e.localName == 'br' || !_inlineTags.contains(e.localName) && e.nodes.any((n) => n is Text && n.data.trim().isNotEmpty)) height += line;
      e.children.forEach(visit);
    }

    visit(element);
    return height == 0 && letters > 0 ? line : height + (letters * font * .5 / width).floor() * line;
  }

  /// Columns of a table that are folded away.
  final _collapsed = <Element, Set<int>>{};

  static int _span(Element e, String name) => (int.tryParse(e.attributes[name] ?? '') ?? 1).clamp(1, 1000);

  static Element? _tableOf(Element e) {
    var table = e.parent;
    while (table != null && table.localName != 'table') {
      table = table.parent;
    }
    return table;
  }

  void _collapse(Element column) {
    // The columns are counted without cells that reach over several rows.
    _covered = true;
    final table = _tableOf(column);
    if (table == null) return;
    var index = 0;
    for (final group in table.children.where((c) => c.localName == 'colgroup')) {
      final columns = group.children.where((c) => c.localName == 'col').toList();
      for (final c in columns.isEmpty ? [group] : columns) {
        for (var i = 0; i < _span(c, 'span'); i++, index++) {
          if (identical(c, column) || identical(group, column)) (_collapsed[table] ??= {}).add(index);
        }
      }
    }
  }

  bool _isCollapsed(Element cell) {
    if (_collapsed.isEmpty || cell.localName != 'td' && cell.localName != 'th') return false;
    final columns = _collapsed[_tableOf(cell)];
    if (columns == null) return false;
    var index = 0;
    for (final other in cell.parent!.children) {
      if (identical(other, cell)) break;
      index += _span(other, 'colspan');
    }
    return columns.contains(index);
  }

  /// Drawn with a surface of their own.
  static const _solid = {'img', 'svg', 'video', 'canvas', 'iframe', 'object', 'embed', 'button', 'input', 'textarea', 'select', 'marquee', 'hr', 'meter', 'progress'};

  /// Whether the box can cover what lies below it.
  static bool _paints(Element element, Applied v) {
    if (element.attributes.containsKey('bgcolor') || element.attributes.containsKey('background') || _solid.contains(element.localName)) return true;
    if (v['background-color'].any((d) => d != null && (d.opaque || (colorValue(d.words.first)?.a ?? 0) > 0)) || v['background-image'].any((d) => d != null && d.word != 'none')) return true;
    if (v['box-shadow'].any((d) => d != null && d.word != 'none') || v['border-size'].any((d) => d != null && d.words.any((t) => (pixels(t, 16) ?? 0) >= 8))) return true;
    return element.querySelector('${_solid.join(',')},[bgcolor],[background],[style*=background]') != null;
  }

  /// The colours behind the text, whether a picture lies above them, the colours of a gradient that is
  /// certain to be there, those of one that may be there, and whether the picture is part of the mail
  /// and could have any colour.
  (List<Rgb>, bool, List<Rgb>, List<Rgb>, bool) _background(Element element, Applied v, Style parent, List<Rgb> inks, {required bool isBlockInLine}) {
    final below = isBlockInLine || element.localName == 'caption' ? parent.outer : parent.backgrounds;
    final colors = <Rgb>{};
    var covered = true;
    for (final d in v['background-color']) {
      final own = switch (d) {
        null => _ownColor(element) ?? switch (element.localName) { 'button' => const Rgb(239, 239, 239), 'mark' => const Rgb(255, 255, 0), _ => null },
        Declared(word: 'currentcolor') => inks.first,
        Declared(word: 'inherit') => null,
        Declared(opaque: true) => null,
        _ => colorValue(d.words.single),
      };
      colors.addAll(own == null ? below : below.map(own.over));
      covered &= own != null && own.a == 1;
    }
    // Colours of a gradient count only if it is certain to be there and to fill the box.
    final own = v['background-image'];
    final attribute = _colored.contains(element.localName) ? element.attributes['background'] : null;
    bool isImage(Declared? d) => d == null ? attribute != null : !d.opaque && d.word.isEmpty;
    final fills = own.length == 1 && own.single != null && own.single!.words.every((t) => isGradient(t) || t.isDelim(',')) && ![...v['background-place'], ...v['background-extent']].any((d) => d?.opaque ?? false);
    final gradient = <Rgb>[];
    void add(Iterable<Token> words) {
      for (final t in words) {
        if (colorOf(t) case final color?) gradient.addAll(colors.map(color.over));
        if (t.name == 'currentcolor') gradient.addAll(inks);
        if (t.kind == Kind.function && colorOf(t) == null) add(t.inside);
      }
    }

    if (own.any(isImage)) {
      // A picture inside the mail can have the colour of the text, and nothing looks into it here.
      final addresses = [for (final d in own) if (d == null) ?attribute else if (!d.opaque) ...d.words.map(addressOf).nonNulls];
      final isInside = addresses.any((a) => RegExp(r'^\s*(data|cid):', caseSensitive: false).hasMatch(a));
      for (final d in own.nonNulls) {
        if (!d.opaque) add(d.words.where(isGradient));
      }
      return (_few(colors), true, fills ? _few(gradient.toSet()) : const [], _few(gradient.toSet()), isInside);
    }
    if (covered) return (_few(colors), false, const [], const [], false);
    return isBlockInLine ? (_few(colors), false, const [], const [], false) : (_few(colors), parent.picture, parent.pictureColors, parent.maybeBehind, false);
  }
}
