// SPDX-License-Identifier: AGPL-3.0-or-later
/// What is known about CSS properties and conditions. Every answer has room for
/// "not understood", and [Declared.state] decides what that means: such a value
/// may hide text, but the declarations below it stay in force as well.
library;

import 'dart:math' as math;

import 'colors.dart';
import 'css.dart';
import 'selectors.dart' show Match;

/// Width of the window for `@media` and percentages, that of a usual desktop mail.
const viewportWidth = 600.0;

enum State {
  /// Browsers ignore this declaration.
  dropped,

  /// Not understood: counts as hiding, and never replaces anything.
  opaque,

  /// Understood, but not whether it replaces an earlier one.
  unsure,
  valid,
}

/// One value of a long property, after short forms were taken apart.
class Declared {
  const Declared(this.name, this.words, this.state, {this.important = false});
  final String name;
  final List<Token> words;
  final State state;
  final bool important;

  bool get opaque => state == State.opaque;

  /// The only word, in small letters; empty for anything else.
  String get word => words.length == 1 && words.single.kind == Kind.ident ? words.single.name : '';
}

const wideWords = {'inherit', 'initial', 'unset', 'revert', 'revert-layer'};

final _units = {
  'px': 1.0, 'pt': 4 / 3, 'pc': 16.0, 'in': 96.0, 'cm': 96 / 2.54, 'mm': 9.6 / 2.54, 'q': 2.4 / 2.54, //
  for (final size in ['', 's', 'l', 'd'])
    for (final side in ['w', 'h', 'min', 'max', 'i', 'b']) '${size}v$side': 6.0,
};
const _fontUnits = {'em', 'ex', 'ch'};
const _knownUnits = {'lh', 'rlh', 'cap', 'rcap', 'ic', 'ric', 'rex', 'rch', 'cqw', 'cqh', 'cqi', 'cqb', 'cqmin', 'cqmax'};

/// Font size of the page, for the unit `rem`. Set while a mail is read, which happens in one go.
var rootFont = 16.0;

/// Points of a length; null for anything else.
double? pixels(Token t, double font, {double? percentOf}) => switch (t.kind) {
      Kind.number => t.number,
      Kind.percent when percentOf != null => t.number * percentOf / 100,
      Kind.dimension when _units[t.text] != null => t.number * _units[t.text]!,
      Kind.dimension when _fontUnits.contains(t.text) => t.number * font,
      Kind.dimension when t.text == 'rem' => t.number * rootFont,
      Kind.function => _calculated(t, font, percentOf),
      _ => null,
    };

const _calculations = {'calc', 'min', 'max', 'clamp'};

/// The result of `calc`, `min`, `max` or `clamp`; null unless it is a length and every part is understood.
double? _calculated(Token call, double font, double? percentOf) {
  (double, bool)? sum(List<Token> tokens) {
    // Plus and minus need spaces around them; a sign without one belongs to the number.
    (double, bool)? term(Token t) {
      if (t.kind == Kind.number) return (t.number, false);
      if (t.kind == Kind.function && _calculations.contains(t.name) || t.isBlock('(')) {
        final parts = [for (final part in splitAt(t.inside, ',')) sum(part)];
        if (parts.contains(null) || parts.map((p) => p!.$2).toSet().length != 1) return null;
        final n = [for (final p in parts) p!.$1];
        final value = switch ((t.kind == Kind.block ? 'calc' : t.name, n.length)) {
          ('calc', 1) => n.single,
          ('min', _) => n.reduce(math.min),
          ('max', _) => n.reduce(math.max),
          ('clamp', 3) => math.max(n[0], math.min(n[1], n[2])),
          _ => null,
        };
        return value == null ? null : (value, parts.first!.$2);
      }
      // The height of the window is not known well enough to calculate with it.
      if (t.kind == Kind.dimension && t.text.contains('v') && t.text != 'vw') return null;
      final value = t.kind == Kind.function ? null : pixels(t, font, percentOf: percentOf);
      return value == null ? null : (value, true);
    }

    (double, bool)? total, product;
    var sign = 1.0, pending = '';
    for (var i = 0; i < tokens.length; i++) {
      final t = tokens[i];
      if (t.kind == Kind.space) continue;
      if (t.kind == Kind.delim) {
        if (product == null || pending.isNotEmpty || !'+-*/'.contains(t.text)) return null;
        if (t.text == '+' || t.text == '-') {
          if (tokens[i - 1].kind != Kind.space || i + 1 >= tokens.length || tokens[i + 1].kind != Kind.space) return null;
          if (total != null && total.$2 != product.$2) return null;
          total = ((total?.$1 ?? 0) + sign * product.$1, product.$2);
          sign = t.text == '-' ? -1 : 1;
          product = null;
        } else {
          pending = t.text;
        }
        continue;
      }
      final next = term(t);
      if (next == null) return null;
      if (product == null) {
        product = next;
      } else if (pending == '*' && !(product.$2 && next.$2)) {
        product = (product.$1 * next.$1, product.$2 || next.$2);
      } else if (pending == '/' && !next.$2 && next.$1 != 0) {
        product = (product.$1 / next.$1, product.$2);
      } else {
        return null;
      }
      pending = '';
    }
    if (product == null || pending.isNotEmpty || total != null && total.$2 != product.$2) return null;
    return ((total?.$1 ?? 0) + sign * product.$1, product.$2);
  }

  if (!_calculations.contains(call.name)) return null;
  final result = sum([call]);
  return result != null && result.$2 ? result.$1 : null;
}

double? factor(Token t) => switch (t.kind) { Kind.number => t.number, Kind.percent => t.number / 100, _ => null };

const fontWords = {
  'xx-small': 9.0, 'x-small': 10.0, 'small': 13.0, 'medium': 16.0, 'large': 18.0, 'x-large': 24.0, 'xx-large': 32.0, 'xxx-large': 48.0, //
  'smaller': 0.0, 'larger': 0.0,
};

const _sizeWords = 'min-content max-content fit-content stretch -webkit-fit-content -webkit-fill-available';
const _displays = 'none block inline inline-block flex inline-flex grid inline-grid table inline-table table-row table-cell table-row-group '
    'table-header-group table-footer-group table-column table-column-group table-caption list-item contents flow-root ruby '
    '-webkit-box -webkit-inline-box -webkit-flex -webkit-inline-flex';

/// In drafts or in old programs, but not in browsers.
const _oldDisplays = {'ruby-text', 'ruby-base', 'ruby-text-container', 'ruby-base-container', 'run-in', 'compact', 'marker', 'box', 'flow'};

/// Properties that take one of a few words.
final _words = {
  for (final MapEntry(:key, :value) in const {
    'display': _displays,
    'visibility': 'visible hidden collapse',
    'position': 'static relative absolute fixed sticky -webkit-sticky',
    'overflow-x': 'visible hidden clip auto scroll overlay',
    'overflow-y': 'visible hidden clip auto scroll overlay',
    'box-sizing': 'content-box border-box',
    'float': 'none left right inline-start inline-end',
    'word-break': 'normal break-all keep-all break-word auto-phrase',
    'overflow-wrap': 'normal break-word anywhere',
    'text-align': 'left right center justify start end -webkit-left -webkit-right -webkit-center match-parent',
    'white-space': 'normal nowrap pre pre-wrap pre-line break-spaces',
    'text-wrap-mode': 'wrap nowrap balance pretty stable',
    'contain': 'none strict content size inline-size layout style paint',
    'container-type': 'normal size inline-size',
    'font-style': 'normal italic oblique',
    'background-clip': 'border-box padding-box content-box text',
    'table-layout': 'auto fixed',
    'direction': 'ltr rtl',
  }.entries)
    key: value.split(' ').toSet(),
};

/// Properties that take a length, with the words that they allow.
final _lengths = {
  for (final MapEntry(:key, :value) in const {
    'width height min-width min-height': 'auto $_sizeWords',
    'max-width max-height': 'none $_sizeWords',
    'flex-basis': 'auto content $_sizeWords',
    'left top right bottom margin-left margin-top margin-right margin-bottom': 'auto',
    'padding-left padding-top padding-right padding-bottom text-indent': '',
    'letter-spacing word-spacing': 'normal',
    'line-height': 'normal',
    'font-size': 'xx-small x-small small medium large x-large xx-large xxx-large smaller larger',
    'vertical-align': 'baseline sub super text-top text-bottom middle top bottom',
  }.entries)
    for (final name in key.split(' ')) name: value.split(' ').toSet(),
};

final _notNegative = RegExp(r'^((min-|max-)?(width|height)|padding-.*|font-size|line-height|flex-basis)$');

/// Properties that hide text unless their value is one of these words.
const _closed = {
  'backdrop-filter': 'none', 'clip': 'auto', 'clip-path': 'none', 'mask': 'none', 'mask-image': 'none', 'mask-border': 'none', //
  'mask-border-source': 'none', 'mask-box-image': 'none', 'mask-box-image-source': 'none', 'offset-path': 'none', 'offset': 'none', //
  'offset-position': 'normal auto', 'mix-blend-mode': 'normal', 'text-security': 'none', 'content-visibility': 'visible auto', 'all': '',
};

/// Properties of which these words are harmless and everything else gives the note.
const _watched = {
  'unicode-bidi': 'normal embed isolate', 'writing-mode': 'horizontal-tb', 'color-scheme': 'light normal', 'background-blend-mode': 'normal', //
  'text-orientation': 'mixed',
};

const _logical = {
  'block-size': 'height', 'inline-size': 'width', 'min-block-size': 'min-height', 'min-inline-size': 'min-width', 'max-block-size': 'max-height', //
  'max-inline-size': 'max-width', 'inset-block-start': 'top', 'inset-block-end': 'bottom', 'inset-inline-start': 'left', 'inset-inline-end': 'right', //
  'margin-block-start': 'margin-top', 'margin-block-end': 'margin-bottom', 'margin-inline-start': 'margin-left', 'margin-inline-end': 'margin-right', //
  'padding-block-start': 'padding-top', 'padding-block-end': 'padding-bottom', 'padding-inline-start': 'padding-left', 'padding-inline-end': 'padding-right', //
  'overflow-block': 'overflow-y', 'overflow-inline': 'overflow-x', 'word-wrap': 'overflow-wrap', 'text-wrap': 'text-wrap-mode',
};

/// These cannot make text unreadable, whatever their value is. Nothing that paints,
/// moves or resizes a box belongs here.
final _harmless = RegExp(r'^(font-(variant.*|stretch|width|kerning|feature-settings|smoothing|smooth|optical-sizing|language-override|synthesis.*)|text-(transform|rendering|overflow|'
    r'justify|shadow|wrap-style|underline-position|underline-(style|color|mode)|decoration-(color|style|skip.*)|emphasis.*|combine.*|autospace)|border-(collapse|color|style|(top|right|bottom|left|block|inline|block-start|block-end|inline-start|inline-end)-(color|style))|'
    r'outline-(color|style)|empty-cells|cursor|clear|hyphens|hyphenate.*|line-break|user-select|user-modify|user-drag|appearance|pointer-events|object-(fit|position)|'
    r'background-(repeat|attachment|origin).*|counter-.*|page|page-break-.*|break-.*|orphans|widows|grid-template-areas|transition.*|will-change|resize|'
    r'tab-stops|image-rendering|tap-highlight-color|scroll-behavior|overscroll-.*|isolation|accent-color|caret-color|speak.*|src|(print-)?color-adjust|overflow-scrolling|'
    r'touch-callout|touch-action|box-(align|orient|flex|lines|decoration-break)|animation-(duration|delay|timing-function|iteration-count|direction|'
    r'fill-mode|play-state)|layout-grid.*|tab-interval|nbsp-mode|supported-color-schemes|text-underline|punctuation-wrap|line|behavior|zoom-animation|margin-collapse|perspective-origin|transform-style|backface-visibility|scrollbar-.*|orientation|font-display|text-justify-trim|panose-1|mask-type)$');

/// These move content within its box. That matters where a box cuts off what lies outside.
final _shifts = RegExp(r'^(gap|row-gap|column-gap|grid-(gap|row-gap|column-gap|auto-flow)|order|tab-size|caption-side|text-align-last|border-spacing|(justify-items|justify-self|place)-?.*|'
    r'box-(pack|direction|ordinal-group)|quotes|list-style.*)$');
const _still = {'normal', 'start', 'left', 'top', 'auto', 'none', 'row', 'stretch', 'flex-start', 'baseline', 'inherit', 'initial', 'unset', 'inside', 'outside', 'disc', 'circle', 'square', 'decimal'};
bool _isStill(Token t) => t.kind == Kind.ident && _still.contains(t.name) || (pixels(t, 16)?.abs() ?? 99) < 10;

/// What Chrome knows with "-webkit-" in front. It drops every other name of that kind.
final _prefixed = RegExp(r'^(align-(content|items|self)|animation.*|appearance|backface-visibility|background-(clip|origin|size)|border-(radius|(top|bottom)-(left|right)-radius|image|'
    r'(before|after|start|end).*|(horizontal|vertical)-spacing)|box-.*|clip-path|column.*|filter|flex.*|font-(feature-settings|smoothing)|hyphen.*|justify-content|line-(break|clamp)|locale|'
    r'((min|max)-)?logical-(width|height)|(margin|padding)-(before|after|start|end)|mask.*|opacity|order|perspective.*|print-color-adjust|rtl-ordering|ruby-position|shape-.*|'
    r'tap-highlight-color|text-(combine|emphasis.*|fill-color|orientation|security|size-adjust|stroke.*)|transform.*|transition.*|user-(select|drag|modify)|writing-mode)$');

/// Some of them exist only with it.
final _onlyPrefixed = RegExp(r'^(text-(fill-color|security|stroke.*)|mask-box-image.*|box-reflect)$');

const _oldLogical = {
  'logical-height': 'height', 'logical-width': 'width', 'min-logical-height': 'min-height', 'min-logical-width': 'min-width', 'max-logical-height': 'max-height', //
  'max-logical-width': 'max-width', 'margin-before': 'margin-top', 'margin-after': 'margin-bottom', 'margin-start': 'margin-left', 'margin-end': 'margin-right', //
  'padding-before': 'padding-top', 'padding-after': 'padding-bottom', 'padding-start': 'padding-left', 'padding-end': 'padding-right', //
  'border-before': 'border-top', 'border-after': 'border-bottom', 'border-start': 'border-left', 'border-end': 'border-right', //
};

/// Without a proper doctype these take numbers without a unit, or colours without "#".
final _lenient = RegExp(r'^(font-size|((min|max)-)?(width|height)|top|right|bottom|left|(margin|padding)(-(top|right|bottom|left))?|text-indent|letter-spacing|word-spacing|vertical-align|color|background-color)$');

final _borderSize = RegExp(r'^border(-(top|bottom|block|block-start|block-end))?(-width)?$'), _borderSide = RegExp(r'^border(-(left|right|inline|inline-start|inline-end))?(-width)?$');
final _radius = RegExp(r'^border-.*radius$');

final _foreign = RegExp(r'^(_|-(ms|moz|o|khtml|apple|epub|xv|wap|hp|ah|ro|tc|rim)-|mso-|--)');

final _modelled = {
  ..._words.keys, ..._lengths.keys, ..._closed.keys, ..._watched.keys, //
  'color', 'background-color', 'background-image', 'background-place', 'background-extent', 'text-fill-color', 'opacity', 'zoom', 'filter', 'content', 'transform', 'transform-origin', 'translate', 'scale', 'rotate',
  'z-index', 'font-weight', 'font-size-adjust', 'font-family', 'flex-grow', 'text-stroke-width', 'line-clamp', 'text-decoration', 'text-decoration-line',
  'text-decoration-thickness', 'animation-name', 'border-huge', 'border-size', 'border-side', 'radius', 'shift', 'covers', 'flex-shrink', 'flex-wrap', 'outline-offset', 'underline-offset', 'text-align', 'aspect-ratio', 'align', 'flex-direction', 'grid-columns', 'grid-place', 'grid-tracks', 'box-shadow', 'outline', 'outline-width', 'text-size-adjust',
};

/// Takes [d] apart into long properties; empty if it cannot matter.
List<Declared> expand(Declaration d, {required bool quirks}) {
  var name = d.name;
  if (_foreign.hasMatch(name)) return const [];
  final words = [for (final t in d.value) if (t.kind != Kind.space) t];
  if (words.isEmpty) return const [];
  quirks = quirks && _lenient.hasMatch(name);
  Declared opaque(String name) => Declared(name, words, State.opaque, important: d.important);
  if (name.startsWith('-webkit-')) {
    name = name.substring(8);
    if (!_prefixed.hasMatch(name)) return _harmless.hasMatch(name) ? const [] : [opaque('unknown')];
    name = _oldLogical[name] ?? name;
  } else if (_onlyPrefixed.hasMatch(name)) {
    return [opaque('unknown')];
  }
  name = _logical[name] ?? name;
  final states = [for (final t in words) t.kind == Kind.dimension && pixels(t, 16) == null || t.kind == Kind.function && pixels(t, 16) == null && Rgb.function(t) == null];
  if (_radius.hasMatch(name)) return [Declared('radius', words, states.contains(true) ? State.opaque : State.unsure, important: d.important)];
  // The filling of such a border lies above the background.
  if (name.startsWith('border-image') || name == 'box-reflect') {
    return name == 'box-reflect' ? words.length == 1 && words.single.name == 'none' ? const [] : [opaque('covers')] : words.any((t) => t.name == 'fill') || _substitutes(words) ? [opaque('unknown')] : const [];
  }
  if (_shifts.hasMatch(name)) return words.every((t) => _isStill(t) && (name != 'order' || t.number == 0)) ? const [] : [opaque('shift')];
  final top = _borderSize.hasMatch(name), side = _borderSide.hasMatch(name);
  if (top || side) {
    // A border as wide as the window pushes the text out of it.
    if (words.any((t) => (pixels(t, 16) ?? 0) >= 100)) return [opaque('border-huge')];
    // Of several parts that are not understood, one may be the width; "1px solid var(--line)" has its width.
    final unclear = states.contains(true) && !words.any((t) => pixels(t, 16) != null || const {'thin', 'medium', 'thick'}.contains(t.name));
    return [for (final n in [if (top) 'border-size', if (side) 'border-side']) Declared(n, words, unclear ? State.opaque : State.unsure, important: d.important)];
  }
  if (_harmless.hasMatch(name)) return const [];
  Declared long(String name, List<Token> words, [State? state]) =>
      Declared(name, words, state ?? validate(name, words, quirks: quirks), important: d.important);

  /// One state for all parts: a short form counts as a whole or not at all.
  List<Declared> together(List<Declared> parts) {
    if (parts.any((p) => p.state == State.dropped)) return const [];
    // How a picture lies in its box says nothing about whether the rest is valid.
    final telling = parts.where((p) => p.name != 'background-extent' && p.name != 'background-place');
    if (!telling.any((p) => p.opaque)) {
      return telling.any((p) => p.state == State.unsure) ? [for (final p in parts) Declared(p.name, p.words, p.opaque ? p.state : State.unsure, important: d.important)] : parts;
    }
    return [for (final p in parts) Declared(p.name, words, State.opaque, important: d.important)];
  }

  final wide = words.length == 1 && words.single.kind == Kind.ident && wideWords.contains(words.single.name);
  List<Declared> sides(List<String> names) {
    if (wide || _substitutes(words)) return [for (final n in names) long(n, words)];
    if (words.length > names.length) return const [];
    // Top, right, bottom, left; or start and end.
    Token at(int i) => i < words.length ? words[i] : i == 3 && words.length > 1 ? words[1] : words[i == 2 && words.length < 3 || words.length == 1 ? 0 : i % words.length];
    return together([for (final (i, n) in names.indexed) long(n, [at(i)])]);
  }

  List<Declared> all(List<String> names, List<Declared> Function() parts) =>
      wide || _substitutes(words) ? [for (final n in names) long(n, words)] : parts();

  switch (name) {
    case 'all':
      return wide ? [for (final n in _modelled) if (n != 'direction' && n != 'unicode-bidi' && n != 'all') long(n, words)] : const [];
    case 'margin' || 'padding':
      return sides(['$name-top', '$name-right', '$name-bottom', '$name-left']);
    case 'inset':
      return sides(const ['top', 'right', 'bottom', 'left']);
    case 'inset-block':
      return sides(const ['top', 'bottom']);
    case 'inset-inline':
      return sides(const ['left', 'right']);
    case 'margin-block' || 'padding-block':
      final base = name.split('-').first;
      return sides(['$base-top', '$base-bottom']);
    case 'margin-inline' || 'padding-inline':
      final base = name.split('-').first;
      return sides(['$base-left', '$base-right']);
    case 'overflow':
      return sides(const ['overflow-x', 'overflow-y']);
    case 'white-space':
      return [long(name, words), if (words.length == 1) long('text-wrap-mode', [_ident(words.single.name == 'nowrap' || words.single.name == 'pre' ? 'nowrap' : 'wrap')], validate(name, words, quirks: quirks))];
    case 'text-stroke':
      final width = words.where((t) => t.kind != Kind.hash && !(t.kind == Kind.ident && !const {'thin', 'medium', 'thick'}.contains(t.name)) && Rgb.function(t) == null).toList();
      return [long('text-stroke-width', wide || width.isNotEmpty ? (wide ? words : width) : [_zero])];
    case 'background-size':
      return [long('background-extent', words)];
    case 'background-position' || 'background-position-x' || 'background-position-y':
      return [long('background-place', words)];
    case 'text-underline-offset':
      return [Declared('underline-offset', words, State.unsure, important: d.important)];
    case 'background':
      return all(const ['background-image', 'background-color', 'background-clip', 'background-place', 'background-extent'], () => together(_background(words, long)));
    case 'font':
      return all(const ['font-size', 'line-height', 'font-weight', 'font-style', 'font-family'], () => together(_font(words, long)));
    case 'flex':
      return all(const ['flex-grow', 'flex-shrink', 'flex-basis'], () => _flex(words, long));
    case 'animation':
      return [long('animation-name', words)];
    case 'grid' || 'grid-template' || 'grid-template-rows' || 'grid-template-columns' || 'grid-auto-rows' || 'grid-auto-columns':
      // One place for all of them: a track without size stays, whatever comes later.
      return [long('grid-tracks', words), if (name == 'grid-template-columns') long('grid-columns', words)];
    case 'grid-row' || 'grid-column' || 'grid-area' || 'grid-row-start' || 'grid-column-start' || 'grid-row-end' || 'grid-column-end':
      return [long('grid-place', words)];
    case 'align-items' || 'align-content' || 'align-self' || 'justify-content':
      return [long('align', words)];
    case 'flex-flow':
      return [long('flex-direction', words)];
  }
  if (!_modelled.contains(name)) return [Declared('unknown', words, State.opaque, important: d.important)];
  final state = validate(name, words, quirks: quirks);
  // A word that is not in the lists may be newer than they are.
  if (state == State.dropped && _words.containsKey(name) && words.length == 1 && words.single.kind == Kind.ident && !words.single.text.startsWith('-') && !_oldDisplays.contains(words.single.name)) return [opaque('unknown')];
  return state == State.dropped ? const [] : [Declared(name, words, state, important: d.important)];
}

const _zero = Token(Kind.number, '0');
Token _ident(String name) => Token(Kind.ident, name, text: name);

/// Functions whose result depends on something else than the declaration.
bool _substitutes(List<Token> words) =>
    words.any((t) => t.kind == Kind.function && const {'var', 'env', 'attr', 'if', 'inherit'}.contains(t.name) || t.text.startsWith('--') || _substitutes(t.inside));

State validate(String name, List<Token> words, {required bool quirks}) {
  if (words.isEmpty) return State.dropped;
  if (_substitutes(words)) return State.opaque;
  final t = words.first, single = words.length == 1;
  final word = single && t.kind == Kind.ident ? t.name : '';
  if (wideWords.contains(word)) return State.valid;
  final functions = words.any((t) => t.kind == Kind.function);
  State only(bool valid) => valid ? State.valid : functions ? State.opaque : State.dropped;
  if (_words[name] case final allowed?) {
    final fits = words.every((t) => t.kind == Kind.ident && allowed.contains(t.name));
    if (name == 'display' && words.length == 2) {
      return only(RegExp(r'^(block|inline) (flow|flow-root|flex|grid|table|ruby)$').hasMatch('${t.name} ${words[1].name}'));
    }
    if (name == 'white-space' && !single || name == 'font-style') return fits ? State.valid : State.opaque;
    if (name == 'contain' && !single) {
      final names = {for (final t in words) t.name};
      return only(fits && names.length == words.length && !names.any(const {'none', 'strict', 'content'}.contains));
    }
    return only(fits && single);
  }
  if (_lengths[name] case final allowed?) {
    if (!single) return name == 'text-indent' ? State.opaque : only(false);
    if (t.kind == Kind.ident) return only(allowed.contains(t.name));
    if (t.kind == Kind.dimension && _knownUnits.contains(t.text)) return State.opaque;
    if (t.kind == Kind.number && t.number != 0 && name != 'line-height' && !quirks) return State.dropped;
    if (t.kind == Kind.percent && name.endsWith('spacing')) return State.opaque;
    return only(pixels(t, 16, percentOf: 100) != null && !(t.number < 0 && _notNegative.hasMatch(name)));
  }
  if (_closed[name] case final harmless?) return harmless.split(' ').contains(word) ? State.valid : State.opaque;
  if (_watched[name] case final harmless?) {
    return words.every((t) => t.kind == Kind.ident && harmless.split(' ').contains(t.name)) || name == 'color-scheme' && words.any((t) => t.name == 'light') ? State.valid : State.opaque;
  }
  switch (name) {
    case 'font-family':
      return only(splitAt(words, ',').every((f) =>
          f.length == 1 && f.single.kind == Kind.string || f.isNotEmpty && f.every((t) => t.kind == Kind.ident && !wideWords.contains(t.name) && t.name != 'default')));
    case 'animation-name':
      return word == 'none' ? State.valid : State.unsure;
    case 'radius' || 'flex-wrap' || 'border-size' || 'border-side' || 'outline-offset' || 'underline-offset':
      return State.unsure;
    case 'color' || 'background-color' || 'text-fill-color':
      if (!single) return only(false);
      if (colorOf(t) != null || word == 'currentcolor') return State.valid;
      if (quirks && _bareHex(t) != null) return State.valid;
      return functions || _systemColors.contains(word) ? State.opaque : State.dropped;
    case 'background-place':
      // Where a gradient starts. A percentage is one of the space that is left, and there is none.
      return words.every((t) => t.kind == Kind.ident || t.kind == Kind.percent || t.isDelim(',') || (pixels(t, 16) ?? 1) == 0) ? State.unsure : State.opaque;
    case 'background-extent':
      // A gradient fills its box with these; anything else may leave the text without it.
      final fills = words.every((t) => const {'cover', 'contain', 'auto'}.contains(t.name) || t.isDelim(',') || t.kind == Kind.percent && t.number >= 100);
      return fills ? State.unsure : State.opaque;
    case 'background-image':
      final states = [for (final l in splitAt(words, ',')) l.length != 1 ? State.dropped : l.single.name == 'none' ? State.valid : _picture(l.single)];
      return [State.dropped, State.opaque, State.unsure, State.valid].firstWhere(states.contains);
    case 'opacity' || 'flex-grow' || 'flex-shrink':
      return only(single && factor(t) != null);
    case 'zoom':
      return only(word == 'normal' || single && (factor(t) ?? -1) >= 0);
    case 'z-index':
      return only(word == 'auto' || single && t.kind == Kind.number && !t.raw.contains('.'));
    case 'font-weight':
      return only(single && (t.kind == Kind.number && t.number >= 1 && t.number <= 1000 || const {'normal', 'bold', 'bolder', 'lighter'}.contains(word)));
    case 'font-size-adjust':
      return word == 'none' || single && t.kind == Kind.number && t.number >= .3 && t.number <= 2 ? State.valid : State.opaque;
    case 'line-clamp':
      return only(word == 'none' || single && t.kind == Kind.number && t.number >= 1);
    case 'text-stroke-width':
      return single && t.kind != Kind.ident && pixels(t, 16) == 0 ? State.valid : State.opaque;
    case 'filter':
      // The filters of the old Internet Explorer.
      if (words.any((t) => t.isDelim(':') || t.isDelim('=') || t.name == 'alpha' && t.kind == Kind.function)) return State.dropped;
      bool grey(Token t) => t.name == 'grayscale' && (t.inside.isEmpty || t.inside.length == 1 && (factor(t.inside.single) ?? -1) >= 0);
      return word == 'none' || words.every((t) => t.kind == Kind.function && grey(t)) ? State.valid : State.opaque;
    case 'content':
      return word == 'none' || word == 'normal' || words.every((t) => t.kind == Kind.string) ? State.valid : State.opaque;
    case 'transform' || 'translate' || 'scale' || 'rotate':
      return Transform.parse(name, words, 16, viewportWidth) == null ? State.opaque : State.valid;
    case 'transform-origin':
      return words.every((t) => const {'left', 'right', 'top', 'bottom', 'center'}.contains(t.name) || t.kind == Kind.percent && t.number >= 0 && t.number <= 100 || t.kind == Kind.number && t.number == 0)
          ? State.valid
          : State.opaque;
    case 'aspect-ratio':
      final ratio = words.where((t) => t.name != 'auto' && !t.isDelim('/')).toList();
      return word == 'auto' || ratio.length == words.length - (ratio.length - 1) && ratio.every((t) => t.kind == Kind.number && t.number > 0) ? State.valid : State.opaque;
    case 'grid-tracks':
      return _hasEmptyTrack(words) ? State.opaque : State.unsure;
    case 'box-shadow':
      return word == 'none' || Shadow.parse(words, 16) != null ? State.valid : State.opaque;
    case 'outline' || 'outline-width':
      return words.any((t) => t.kind == Kind.function && colorOf(t) == null || t.kind == Kind.dimension && pixels(t, 16) == null)
          ? State.opaque
          : single && (word == 'none' || pixels(t, 16) == 0)
              ? State.valid
              : State.unsure;
    case 'text-size-adjust':
      return word == 'none' || word == 'auto' || single && t.kind == Kind.percent && t.number >= 50 ? State.valid : State.opaque;
    case 'text-decoration' || 'text-decoration-thickness':
      return words.any((t) => t.kind == Kind.function && colorOf(t) == null || t.kind == Kind.dimension && pixels(t, 16) == null)
          ? State.opaque
          : only(words.every((t) => const {'none', 'underline', 'overline', 'line-through', 'solid', 'double', 'dotted', 'dashed', 'wavy', 'auto', 'from-font', 'blink'}.contains(t.name) || colorOf(t) != null || pixels(t, 16, percentOf: 16) != null));
  }
  return State.unsure;
}

bool _hasEmptyTrack(List<Token> words) => words.any((t) => switch (t.kind) {
      Kind.number || Kind.percent => t.number == 0 && t.raw != '/',
      Kind.dimension => t.text == 'fr' ? t.number <= .05 : (pixels(t, 16) ?? 0) < 4,
      // The lower limit of a track may be zero, as in minmax(0, 1fr).
      Kind.function when t.name == 'minmax' => _hasEmptyTrack(splitAt(t.inside, ',').last),
      Kind.function when t.name == 'repeat' => _hasEmptyTrack(splitAt(t.inside, ',').skip(1).expand((p) => p).toList()),
      Kind.function => true,
      _ => false,
    });

const _systemColors = {
  'accentcolor', 'accentcolortext', 'activetext', 'buttonborder', 'buttonface', 'buttontext', 'graytext', 'highlight', 'highlighttext', 'linktext', 'mark', 'marktext', //
  'selecteditem', 'selecteditemtext', 'visitedtext', 'activeborder', 'activecaption', 'appworkspace', 'background', 'buttonhighlight', 'buttonshadow', 'captiontext', //
  'inactiveborder', 'inactivecaption', 'inactivecaptiontext', 'infobackground', 'infotext', 'menu', 'menutext', 'scrollbar', 'threeddarkshadow', 'threedface', //
  'threedhighlight', 'threedlightshadow', 'threedshadow', 'windowframe', '-webkit-link', '-webkit-activelink', '-webkit-text', '-webkit-focus-ring-color',
};

Rgb? colorOf(Token t) => switch (t.kind) {
      Kind.ident => switch (t.name) {
          'transparent' => const Rgb(0, 0, 0, 0),
          'canvas' || 'field' || 'window' => white,
          'canvastext' || 'fieldtext' || 'windowtext' => black,
          final name => Rgb.named(name),
        },
      Kind.hash => Rgb.hex(t.text),
      Kind.function => Rgb.function(t),
      _ => null,
    };

Rgb? _bareHex(Token t) => (t.raw.length == 3 || t.raw.length == 6) && RegExp(r'^[0-9a-fA-F]+$').hasMatch(t.raw) ? Rgb.hex(t.raw) : null;

/// The colour of a valid value, also in the old writing without "#".
Rgb? colorValue(Token t) => colorOf(t) ?? _bareHex(t);

bool isPicture(Token t) => t.kind == Kind.url || t.kind == Kind.function && (t.name == 'url' || t.name.endsWith('gradient') || t.name.endsWith('image-set') || t.name.endsWith('cross-fade') || t.name == 'image');

bool isGradient(Token t) => t.kind == Kind.function && t.name.endsWith('gradient');

/// How well a picture is understood. Colours that are not understood make it opaque, other parts unsure.
State _picture(Token t) {
  if (!isPicture(t)) return State.dropped;
  if (addressOf(t) != null) return State.valid;
  if (!isGradient(t)) return State.unsure;
  if (!RegExp(r'^(-webkit-)?(repeating-)?(linear|radial)-gradient$|^(repeating-)?conic-gradient$|^-webkit-gradient$').hasMatch(t.name)) return State.dropped;
  bool isOdd(Token t) => _systemColors.contains(t.name) && t.kind == Kind.ident || t.kind == Kind.function && !const {'from', 'to', 'color-stop'}.contains(t.name) && colorOf(t) == null && pixels(t, 16) == null || const {'from', 'to', 'color-stop'}.contains(t.name) && t.inside.any(isOdd);
  if (t.inside.any(isOdd)) return State.opaque;
  if (t.name == '-webkit-gradient') {
    final parts = splitAt(t.inside, ',');
    bool isEnd(List<Token> part, String name) => part.length == 1 && part.single.name == name && part.single.inside.length == 1 && colorOf(part.single.inside.single) != null;
    return parts.length == 5 && parts[0].length == 1 && parts[0].single.name == 'linear' && isEnd(parts[3], 'from') && isEnd(parts[4], 'to') && parts.sublist(1, 3).every((p) => p.where((w) => w.kind != Kind.space).length == 2)
        ? State.valid
        : State.unsure;
  }
  final isConic = t.name.endsWith('conic-gradient');
  bool isStop(List<Token> part) {
    final words = [for (final w in part) if (w.kind != Kind.space) w];
    bool isPlace(Token w) => w.kind == Kind.percent || (isConic ? Transform._isAngle(w) : w.kind == Kind.dimension && pixels(w, 16) != null || w.kind == Kind.number && w.number == 0);
    return words.isNotEmpty && words.length <= 3 && (colorOf(words.first) != null || words.first.name == 'currentcolor') && words.skip(1).every(isPlace) || words.length == 1 && isPlace(words.single);
  }

  final parts = splitAt(t.inside, ',');
  final first = [for (final w in parts.first) if (w.kind != Kind.space) w];
  final isLead = first.isNotEmpty && (t.name.endsWith('linear-gradient') ? RegExp(t.name.startsWith('-webkit-') ? r'^((left|right)( (top|bottom))?|(top|bottom)( (left|right))?)$' : r'^to ((left|right)( (top|bottom))?|(top|bottom)( (left|right))?)$').hasMatch(first.map((w) => w.name).join(' ')) || first.length == 1 && Transform._isAngle(first.single)
      : RegExp(isConic ? r'^(from \S+)?( ?at center)?$' : r'^(circle|ellipse)?( ?at (center|(left|right)( (top|bottom))?|(top|bottom)( (left|right))?))?$').hasMatch(first.map((w) => w.kind == Kind.dimension ? w.raw : w.name).join(' ')));
  final stops = isLead && !first.any((w) => colorOf(w) != null || w.name == 'currentcolor') ? parts.skip(1).toList() : parts;
  bool isHint(List<Token> stop) => stop.length == 1 && colorOf(stop.first) == null && stop.first.name != 'currentcolor';
  for (var i = 1; i < stops.length; i++) {
    if (isHint(stops[i]) && isHint(stops[i - 1])) return State.unsure;
  }
  return stops.length >= 2 && stops.every(isStop) && [stops.first, stops.last].every((s) => colorOf(s.first) != null || s.first.name == 'currentcolor') ? State.valid : State.unsure;
}

/// One part of `box-shadow`.
class Shadow {
  const Shadow(this.x, this.y, this.blur, this.spread, this.color, {required this.isInset});
  final double x, y, blur, spread;

  /// Null for that of the text.
  final Rgb? color;
  final bool isInset;

  /// Null if a part is not understood.
  static List<Shadow>? parse(List<Token> words, double font) {
    final out = <Shadow>[];
    for (final part in splitAt(words, ',')) {
      final sizes = <double>[];
      Rgb? color;
      var isInset = false;
      for (final t in part) {
        if (t.kind == Kind.space) continue;
        if (t.name == 'inset') {
          isInset = true;
        } else if (t.name == 'currentcolor') {
          continue;
        } else if (colorOf(t) case final c?) {
          color = c;
        } else if (pixels(t, font) case final n?) {
          sizes.add(n);
        } else {
          return null;
        }
      }
      if (sizes.length < 2 || sizes.length > 4) return null;
      out.add(Shadow(sizes[0], sizes[1], sizes.length > 2 ? sizes[2] : 0, sizes.length > 3 ? sizes[3] : 0, color, isInset: isInset));
    }
    return out;
  }
}

/// The address in `url(...)`, with or without quotes.
String? addressOf(Token t) => switch (t.kind) {
      Kind.url || Kind.string => t.text,
      Kind.function when t.name == 'url' || t.name == 'src' => t.inside.where((t) => t.kind == Kind.string).firstOrNull?.text,
      _ => null,
    };

typedef _Long = Declared Function(String, List<Token>, [State?]);

List<Declared> _background(List<Token> words, _Long long) {
  const known = {
    'repeat', 'repeat-x', 'repeat-y', 'no-repeat', 'space', 'round', 'scroll', 'fixed', 'local', 'left', 'right', 'top', 'bottom', 'center', 'cover', 'contain', 'auto', 'none', //
    'border-box', 'padding-box', 'content-box', 'text',
  };
  const horizontal = {'left', 'right'}, vertical = {'top', 'bottom'}, sizes = {'cover', 'contain', 'auto'};
  final layers = splitAt(words, ',');
  final pictures = <Token>[], colors = <Token>[], clips = <Token>[], place = <Token>[], extent = <Token>[];
  // Only the usual ways to write a layer count as understood.
  var usual = true;
  for (final (i, layer) in layers.indexed) {
    if (layer.isEmpty) return [long('background-color', const [])];
    var images = 0, repeats = 0, boxes = 0, fixed = 0, lastPlace = -1, slash = -1;
    final places = <Token>[], after = <Token>[];
    for (final (at, t) in layer.indexed) {
      final isLength = t.kind != Kind.function && pixels(t, 16, percentOf: 100) != null;
      if (isLength && t.kind == Kind.number && t.number != 0) return [long('background-color', const [])];
      if (isPicture(t)) {
        images++;
        if (pictures.isNotEmpty) pictures.add(const Token(Kind.delim, ',', text: ','));
        pictures.add(t);
      } else if (t.isDelim('/')) {
        usual &= slash < 0 && lastPlace == at - 1 && places.isNotEmpty;
        slash = at;
      } else if (slash >= 0 && at <= slash + 2 && after.length == at - slash - 1 && (isLength || sizes.contains(t.name))) {
        after.add(t);
      } else if (isLength || horizontal.contains(t.name) || vertical.contains(t.name) || t.name == 'center' && t.kind == Kind.ident) {
        usual &= slash < 0 && (places.isEmpty || lastPlace == at - 1);
        lastPlace = at;
        places.add(t);
      } else if (t.kind == Kind.ident && known.contains(t.name)) {
        usual &= !sizes.contains(t.name);
        if (t.name == 'none') {
          images++;
        } else if (t.name.endsWith('-box') || t.name == 'text') {
          boxes++;
          clips.add(t);
        } else if (const {'scroll', 'fixed', 'local'}.contains(t.name)) {
          fixed++;
        } else {
          repeats++;
        }
      } else {
        colors.add(t);
        if (i < layers.length - 1 || colors.length > 1) return [long('background-color', const [])];
      }
    }
    place.addAll(places);
    extent.addAll(after);
    usual &= images <= 1 && repeats <= 1 && boxes <= 1 && fixed <= 1 && places.length <= 2 && (slash < 0 || after.isNotEmpty);
    if (places case [final a, final b]) {
      final across = [a, b].where((t) => horizontal.contains(t.name)).length, down = [a, b].where((t) => vertical.contains(t.name)).length;
      usual &= across < 2 && down < 2 && !(vertical.contains(a.name) && b.kind != Kind.ident) && !(horizontal.contains(b.name) && a.kind != Kind.ident);
    }
  }
  if (!usual) return [long('background-color', words, State.opaque), long('background-image', words, State.opaque)];
  return [
    long('background-image', pictures.isEmpty ? [_ident('none')] : pictures),
    if (colors.isEmpty) long('background-color', [_ident('transparent')]) else long('background-color', colors, _bareHex(colors.single) != null && colorOf(colors.single) == null ? State.dropped : null),
    long('background-place', place.isEmpty ? [_zero] : place),
    long('background-extent', extent.isEmpty ? [_ident('auto')] : extent),
    long('background-clip', [clips.where((t) => t.name == 'text').firstOrNull ?? clips.where((t) => t.name == 'content-box').firstOrNull ?? _ident('border-box')]),
  ];
}

List<Declared> _font(List<Token> words, _Long long) {
  if (words.length == 1) {
    if (!const {'caption', 'icon', 'menu', 'message-box', 'small-caption', 'status-bar'}.contains(words.single.name)) return const [];
    return [long('font-size', [_ident('small')]), long('line-height', [_ident('normal')])];
  }
  const weights = {'bold', 'bolder', 'lighter'}, styles = {'italic', 'oblique'};
  const widths = {
    'condensed', 'expanded', 'semi-condensed', 'semi-expanded', 'extra-condensed', 'extra-expanded', 'ultra-condensed', 'ultra-expanded', //
  };
  var i = 0;
  var weight = _ident('normal'), style = _ident('normal');
  // At most four words before the size, and only one of each kind.
  final seen = <String>[];
  for (; i < words.length; i++) {
    final t = words[i];
    final isWord = t.kind == Kind.ident;
    final kind = isWord && t.name == 'normal'
        ? 'normal'
        : isWord && weights.contains(t.name) || t.kind == Kind.number && t.number >= 1 && t.number <= 1000
            ? 'weight'
            : isWord && styles.contains(t.name)
                ? 'style'
                : isWord && t.name == 'small-caps'
                    ? 'variant'
                    : isWord && widths.contains(t.name)
                        ? 'width'
                        : '';
    if (kind.isEmpty) break;
    if (kind != 'normal' && seen.contains(kind)) return const [];
    seen.add(kind);
    if (kind == 'weight') weight = t;
    if (kind == 'style') {
      style = t;
      if (t.name == 'oblique' && i + 1 < words.length && Transform._isAngle(words[i + 1]) && words[i + 1].kind == Kind.dimension) i++;
    }
  }
  if (seen.length > 4) return const [];
  if (i >= words.length || words[i].kind == Kind.number && words[i].number != 0) return const [];
  final size = words[i++];
  var line = _ident('normal');
  if (i + 1 < words.length && words[i].isDelim('/')) {
    line = words[i + 1];
    i += 2;
  }
  final family = words.sublist(i);
  // A calculation can stand for the weight as well as for the size.
  if (words.any((t) => t.kind == Kind.function) && (size.kind != Kind.function || pixels(size, 16, percentOf: 100) == null)) return [long('font-size', words, State.opaque)];
  return [long('font-size', [size]), long('line-height', [line]), long('font-weight', [weight]), long('font-style', [style]), long('font-family', family, family.isEmpty ? State.dropped : null)];
}

List<Declared> _flex(List<Token> words, _Long long) {
  Token number(double n) => Token(Kind.number, '$n', number: n);
  if (words.length == 1 && words.single.kind == Kind.ident) {
    final word = words.single.name;
    if (word != 'none' && word != 'auto') return [long('flex-basis', words), long('flex-grow', [number(1)]), long('flex-shrink', [number(1)])];
    return [long('flex-grow', [number(word == 'none' ? 0 : 1)]), long('flex-shrink', [number(word == 'none' ? 0 : 1)]), long('flex-basis', [_ident('auto')])];
  }
  final numbers = words.where((t) => t.kind == Kind.number).toList();
  final others = words.where((t) => t.kind != Kind.number).toList();
  final wrong = numbers.length > 3 || others.length > 1 || numbers.any((t) => t.number < 0) || numbers.length == 3 && (others.isNotEmpty || numbers.last.number != 0);
  if (wrong || others.isNotEmpty && !identical(words.first, others.single) && !identical(words.last, others.single)) return const [];
  return [
    long('flex-grow', [numbers.firstOrNull ?? number(1)]),
    long('flex-shrink', [numbers.elementAtOrNull(1) ?? number(1)]),
    long('flex-basis', others.isNotEmpty ? others : [_zero]),
  ];
}

/// What a flat transform does to a box. Everything with a third dimension is not understood.
class Transform {
  const Transform(this.scale, this.largest, this.x, this.y, {this.isTilted = false});
  static const none = Transform(1, 1, 0, 0);
  static double get _whole => 1;
  final double scale, largest, x, y;

  /// Turned by more than a little, which moves letters far away from where they were.
  final bool isTilted;

  static Transform? parse(String property, List<Token> words, double font, double width) {
    double? length(Token t, double percentOf) => t.kind == Kind.number && t.number != 0 ? null : pixels(t, font, percentOf: percentOf);
    // Not the same object as [none], so that a turned box can be told from one that is not.
    Transform turned(Token t) => Transform(1, _whole, 0, 0, isTilted: _degrees(t).abs() > 10);
    if (words.length == 1 && words.single.kind == Kind.ident) return words.single.name == 'none' ? none : null;
    switch (property) {
      case 'translate':
        if (words.length > 2) return null;
        final x = length(words.first, width), y = words.length > 1 ? length(words[1], font * 1.5) : 0.0;
        return x == null || y == null ? null : Transform(1, 1, x, y);
      case 'scale':
        if (words.length > 2) return null;
        return _scaled([for (final w in words) factor(w)]);
      case 'rotate':
        return words.length == 1 && _isAngle(words.single) ? turned(words.single) : null;
    }
    var result = none;
    for (final t in words) {
      if (t.kind != Kind.function) return null;
      final args = splitAt(t.inside, ',');
      if (args.any((a) => a.length != 1)) return null;
      final a = [for (final arg in args) arg.single];
      final numbers = [for (final arg in a) arg.kind == Kind.number ? arg.number : null];
      final Transform? next = switch ((t.name, a.length)) {
        ('translate', 1) || ('translatex', 1) => _moved(length(a[0], width), 0),
        ('translate', 2) => _moved(length(a[0], width), length(a[1], font * 1.5)),
        ('translatey', 1) => _moved(0, length(a[0], font * 1.5)),
        ('scale', 1 || 2) || ('scalex' || 'scaley', 1) => _scaled([for (final arg in a) factor(arg)]),
        ('rotate' || 'rotatez', 1) => _isAngle(a[0]) ? turned(a[0]) : null,
        ('matrix', 6) when !numbers.contains(null) => _matrix(numbers.cast<double>()),
        _ => null,
      };
      if (next == null) return null;
      result = Transform(result.scale * next.scale, result.largest * next.largest, result.x + next.x * result.largest, result.y + next.y * result.largest, isTilted: result.isTilted || next.isTilted);
    }
    return result;
  }

  static double _degrees(Token t) => t.number * switch (t.text) { 'grad' => .9, 'rad' => 180 / math.pi, 'turn' => 360, _ => 1 };

  static bool _isAngle(Token t) => t.kind == Kind.dimension && const {'deg', 'grad', 'rad', 'turn'}.contains(t.text) || t.kind == Kind.number && t.number == 0;

  static Transform? _moved(double? x, double? y) => x == null || y == null ? null : Transform(1, 1, x, y);

  static Transform? _scaled(List<double?> factors) {
    if (factors.contains(null)) return null;
    final sizes = factors.map((f) => f!.abs());
    return Transform(sizes.reduce(math.min), sizes.reduce(math.max), 0, 0);
  }

  /// Largest and smallest stretching of the matrix (its singular values).
  static Transform _matrix(List<double> m) {
    final [a, b, c, d, x, y] = m;
    final sum = a * a + b * b + c * c + d * d, area = (a * d - b * c).abs();
    final root = math.sqrt(math.max(0, sum * sum - 4 * area * area));
    final largest = math.sqrt((sum + root) / 2);
    return Transform(largest == 0 ? 0 : area / largest, largest, x, y, isTilted: b.abs() > .18 * largest || c.abs() > .18 * largest || a < 0 || d < 0);
  }
}

/// Whether [tokens], a list of media queries, fits a usual window with a light design.
Match media(List<Token> tokens) => tokens.every((t) => t.kind == Kind.space) ? Match.yes : splitAt(tokens, ',').fold(Match.no, (m, query) => m.or(_query(query)));

Match _query(List<Token> tokens) {
  final words = [for (final t in tokens) if (t.kind != Kind.space) t];
  if (words.isEmpty) return Match.perhaps;
  bool isWord(int i, [String? name]) => i < words.length && words[i].kind == Kind.ident && (name == null || words[i].name == name);
  final not = isWord(0, 'not') && isWord(1);
  final i = not || isWord(0, 'only') && isWord(1) ? 1 : 0;
  if (!isWord(i) || isWord(i, 'not')) return i == 0 ? _condition(words, _feature) : Match.perhaps;
  if (const {'and', 'or', 'not', 'only', 'layer'}.contains(words[i].name)) return Match.perhaps;
  var result = Match.of(words[i].name == 'all' || words[i].name == 'screen');
  final rest = words.sublist(i + 1);
  if (rest.isNotEmpty) {
    if (rest.first.name != 'and' || rest.any((t) => t.name == 'or')) return Match.perhaps;
    result = result.and(_condition(rest.sublist(1), _feature));
  }
  return not ? result.not : result;
}

/// Whether browsers understand what `@supports` asks for.
Match supports(List<Token> tokens, {required bool quirks}) => _condition([for (final t in tokens) if (t.kind != Kind.space) t], (inside) {
      if (!inside.any((t) => t.isDelim(';')) && parseBlock(inside).singleOrNull is Declaration) {
        final d = parseBlock(inside).single as Declaration;
        final parts = expand(d, quirks: false);
        if (parts.isNotEmpty && parts.every((p) => p.state == State.valid && p.name != 'unknown')) return Match.yes;
      }
      return Match.perhaps;
    });

Match _condition(List<Token> words, Match Function(List<Token>) leaf) {
  Match term(Token t) {
    if (!t.isBlock('(')) return Match.perhaps;
    final inside = trimmed(t.inside);
    if (inside.isEmpty) return Match.perhaps;
    final nested = inside.first.isBlock('(') || inside.first.name == 'not' && inside.length > 1 && !inside.any((t) => t.isDelim(':'));
    return nested ? _condition([for (final t in inside) if (t.kind != Kind.space) t], leaf) : leaf(inside);
  }

  if (words.isEmpty) return Match.perhaps;
  if (words.first.name == 'not') return words.length == 2 ? term(words[1]).not : Match.perhaps;
  var result = term(words.first);
  final sign = words.length > 1 ? words[1].name : '';
  if (words.length.isEven || words.length > 1 && sign != 'and' && sign != 'or') return Match.perhaps;
  for (var i = 1; i < words.length; i += 2) {
    if (words[i].name != sign) return Match.perhaps;
    result = sign == 'and' ? result.and(term(words[i + 1])) : result.or(term(words[i + 1]));
  }
  return result;
}

/// Lowest and highest value that a feature has for usual readers.
const _ranges = {
  'width': (viewportWidth, viewportWidth), 'height': (250.0, 2000.0), 'device-width': (1024.0, 4000.0), 'device-height': (250.0, 4000.0), //
  'resolution': (1.0, 4.0), '-webkit-device-pixel-ratio': (1.0, 4.0),
};

Match _feature(List<Token> tokens) {
  final words = [for (final t in tokens) if (t.kind != Kind.space) t];
  // "< =" is not "<=".
  for (var i = 1; i < tokens.length; i++) {
    if (tokens[i].isDelim('=') && tokens[i - 1].kind == Kind.space && tokens.take(i).lastWhere((t) => t.kind != Kind.space, orElse: () => tokens[i]).kind == Kind.delim) return Match.perhaps;
  }
  double? value(String name, List<Token> v) {
    if (v.length != 1) return null;
    final t = v.single;
    if (name == '-webkit-device-pixel-ratio') return t.kind == Kind.number ? t.number : null;
    if (name == 'resolution') {
      return t.kind == Kind.dimension ? switch (t.text) { 'dppx' || 'x' => t.number, 'dpi' => t.number / 96, 'dpcm' => t.number * 2.54 / 96, _ => null } : null;
    }
    return t.kind == Kind.number && t.number != 0 ? null : pixels(t, 16);
  }

  Match compare((double, double) range, String sign, double? limit) {
    if (limit == null) return Match.perhaps;
    final (low, high) = range;
    bool holds(double v) => switch (sign) { '<' => v < limit, '<=' => v <= limit, '>' => v > limit, '>=' => v >= limit, _ => v == limit };
    if (sign == '=' && low != high) return limit < low || limit > high ? Match.no : Match.perhaps;
    return holds(low) == holds(high) ? Match.of(holds(low)) : Match.perhaps;
  }

  if (words.length > 2 && words.first.kind == Kind.ident && words[1].isDelim(':')) {
    final name = words.first.name;
    if (name == 'prefers-color-scheme' && words.length == 3) {
      return switch (words[2].name) { 'light' => Match.yes, 'dark' => Match.no, _ => Match.perhaps };
    }
    final m = RegExp(r'^(-webkit-)?(min-|max-)?(.*)$').firstMatch(name)!;
    final base = '${m[1] ?? ''}${m[3]}';
    final range = _ranges[base];
    if (range == null) return Match.perhaps;
    return compare(range, switch (m[2]) { 'min-' => '>=', 'max-' => '<=', _ => '=' }, value(base, words.sublist(2)));
  }
  // The newer writing: 100px <= width < 700px.
  final parts = <List<Token>>[[]];
  final signs = <String>[];
  for (final t in words) {
    if (t.kind == Kind.delim && '<>='.contains(t.text)) {
      if (parts.last.isEmpty) {
        if (signs.isEmpty || t.text != '=' || signs.last.length > 1 || signs.last == '=') return Match.perhaps;
        signs.last += '=';
      } else {
        signs.add(t.text);
        parts.add([]);
      }
    } else {
      parts.last.add(t);
    }
  }
  String nameAt(int i) => parts[i].length == 1 && parts[i].single.kind == Kind.ident ? parts[i].single.name : '';
  String turned(String sign) => sign.startsWith('<') ? sign.replaceFirst('<', '>') : sign.replaceFirst('>', '<');
  final at = parts.length == 2 && _ranges.containsKey(nameAt(0)) ? 0 : 1;
  if (parts.length < 2 || parts.length > 3 || !_ranges.containsKey(nameAt(at))) return Match.perhaps;
  final name = nameAt(at), range = _ranges[name]!;
  if (at == 0) return compare(range, signs[0], value(name, parts[1]));
  final first = compare(range, turned(signs[0]), value(name, parts[0]));
  if (parts.length == 2) return first;
  if (signs[0][0] != signs[1][0] || signs[0][0] == '=') return Match.perhaps;
  return first.and(compare(range, signs[1], value(name, parts[2])));
}
