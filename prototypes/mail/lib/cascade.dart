// SPDX-License-Identifier: AGPL-3.0-or-later
/// Finds the declarations that apply to an element. Where a selector, a
/// condition or a value leaves a doubt, the answer is a list: every value that
/// may be in force, down to the first one that is certain.
library;

import 'dart:convert';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

import 'css.dart';
import 'selectors.dart';
import 'values.dart';

class _Rule {
  const _Rule(this.selectors, this.sure, this.declarations, this.layer, this.order);
  final SelectorList selectors;
  final Match sure;
  final List<Declared> declarations;
  final List<int> layer;
  final int order;
}

class _Weighted {
  const _Weighted(this.declared, this.sure, this.layer, this.weight, this.order);
  final Declared declared;
  final Match sure;
  final List<int> layer;
  final int weight, order;

  /// The strongest first.
  static int compare(_Weighted a, _Weighted b) {
    if (a.declared.important != b.declared.important) return a.declared.important ? -1 : 1;
    // Among important declarations the order of the layers is turned round.
    final layers = _compareLayers(b.layer, a.layer);
    if (layers != 0) return a.declared.important && !identical(a.layer, _inline) && !identical(b.layer, _inline) ? -layers : layers;
    return a.weight != b.weight ? b.weight - a.weight : b.order - a.order;
  }
}

const _last = 1 << 30;
const _noLayer = [_last], _inline = [_last + 1], _animated = [_last + 2];

int _compareLayers(List<int> a, List<int> b) {
  for (var i = 0; i < a.length && i < b.length; i++) {
    if (a[i] != b[i]) return a[i] - b[i];
  }
  return a.length - b.length;
}

/// Values that may be in force, the strongest first. Null stands for "not set".
typedef Values = List<Declared?>;

class Applied {
  Applied(this._values, {required this.doubt});
  final Map<String, Values> _values;

  /// Something was not understood that is not covered by the values.
  final bool doubt;

  static const Values _unset = [null];
  Values operator [](String name) => _values[name] ?? _unset;
  bool has(String name) => _values.containsKey(name);
  bool get isEmpty => _values.isEmpty;
}

/// The conditions around a rule.
class _Scope {
  const _Scope(this.sure, this.layer, [this.parent, this.isForeign = false]);
  final Match sure;
  final List<int> layer;
  final SelectorList? parent;

  /// Below `@namespace` for something else than HTML.
  final bool isForeign;
  _Scope and(Match other) => _Scope(sure.and(other), layer, parent, isForeign);
  _Scope into(List<int> layer) => _Scope(sure, layer, parent, isForeign);
  _Scope below(SelectorList parent) => _Scope(sure, layer, parent, isForeign);
}

const _wideInherited = {
  'color', 'text-fill-color', 'font-size', 'visibility', 'line-height', 'white-space', 'text-wrap-mode', 'font-weight', 'font-style', 'text-align', 'letter-spacing', 'word-break', 'overflow-wrap', //
};

const _overAttributes = {'background-color': 'transparent', 'background-image': 'none', 'color': 'revert'};

class Cascade {
  /// [quirks] is what the parser found out from the doctype: old and odd ones count as none.
  Cascade(this._document, {required this.quirks}) {
    _context = MatchContext(quirks: quirks);
    final all = [
      for (final e in _document.querySelectorAll('*')) ...[
        e,
        // The parser keeps this as text, but programs without scripts read it.
        if (e.localName == 'noscript') ...html.parseFragment(e.text).querySelectorAll('style,link,meta'),
      ],
    ];
    String metaOf(Element e) => e.localName == 'meta' ? (e.attributes['http-equiv'] ?? '').lower.trim() : '';
    // Such a policy can switch off any style.
    _certainty = all.any((e) => metaOf(e) == 'content-security-policy') ? Match.perhaps : Match.yes;
    // Another named sheet than the first may be in use.
    final isChosen = all.any((e) => metaOf(e) == 'default-style');
    // The page itself may be dark, with white as the usual colour of text.
    incomplete |= all.any((e) => e.localName == 'meta' && (e.attributes['name'] ?? '').lower.trim() == 'color-scheme' && !(e.attributes['content'] ?? '').lower.contains(RegExp('light|normal')));
    String? preferred;
    for (final element in all) {
      final isLink = element.localName == 'link';
      if (!isLink && element.localName != 'style') continue;
      final rel = (element.attributes['rel'] ?? '').lower.split(RegExp(r'\s+'));
      if (isLink && !rel.contains('stylesheet')) continue;
      var sure = media(tokenize(element.attributes['media'] ?? ''));
      final type = (element.attributes['type'] ?? '').lower, title = element.attributes['title'] ?? '';
      if (type.isNotEmpty && type != 'text/css' || rel.contains('alternate') || element.attributes.containsKey('disabled') || _inTemplate(element)) sure = sure.and(Match.perhaps);
      // The checksum is not worked out here.
      if (element.attributes.containsKey('integrity')) sure = sure.and(Match.perhaps);
      // Outside of HTML only SVG knows style sheets, and only as plain text.
      if (element.namespaceUri != 'http://www.w3.org/1999/xhtml' && (isLink || element.namespaceUri != 'http://www.w3.org/2000/svg' || element.children.isNotEmpty)) sure = sure.and(Match.perhaps);
      // Of several named sheets browsers use the first.
      if (title.isNotEmpty && (isChosen || (preferred ??= title) != title)) sure = sure.and(Match.perhaps);
      final scope = _Scope(sure, _noLayer);
      isLink ? _load(element.attributes['href'] ?? '', scope, 0, charset: element.attributes['charset']) : _sheet(element.text, scope, 0);
    }
    if (_rules.length * all.length > 50000000) throw const FormatException('too many styles');
  }

  final Document _document;
  final bool quirks;
  late final MatchContext _context;
  late final Match _certainty;
  final _rules = <_Rule>[];
  final _layers = <String, List<int>>{};
  final _children = <String, int>{};
  final _keyframes = <String, List<Declared>>{};

  /// Fonts that may have no visible letters.
  final oddFonts = <String>{};

  /// Something in the sheets was left out that could hide text.
  var incomplete = false;

  /// Some box is closed below its floating children, as `::after { clear: both }` does it.
  var clearsFloats = false;

  /// Cells may be narrower than their content.
  var hasFixedTables = false;
  var _layersInDoubt = false;
  var _order = 0;

  static bool _inTemplate(Element e) {
    for (Node? n = e; n != null; n = n.parentNode) {
      if (n is Element && n.localName == 'template') return true;
    }
    return false;
  }

  void _load(String address, _Scope scope, int depth, {String? charset}) {
    final url = address.replaceAll(RegExp(r'[\t\n\r]'), '').trim();
    if (url.isEmpty) return;
    final data = _dataSheet(url, charset);
    // Nothing is ever loaded, so what such a sheet does is unknown.
    if (data == null || depth > 5) {
      incomplete = true;
      return;
    }
    // Read in another encoding it may say something else.
    incomplete |= !data.$3;
    _sheet(data.$2, data.$1 && data.$3 ? scope : scope.and(Match.perhaps), depth + 1);
  }

  /// Type is right, content, and encoding is certain, of a `data:` address.
  static (bool, String, bool)? _dataSheet(String url, String? charset) {
    if (!url.lower.startsWith('data:')) return null;
    final whole = url.split('#').first, comma = whole.indexOf(',');
    if (comma < 0) return null;
    final head = whole.substring(5, comma).lower.split(';').map((p) => p.trim()).toList();
    try {
      var bytes = _percentDecoded(whole.substring(comma + 1));
      if (head.length > 1 && head.last == 'base64') {
        final text = latin1.decode(bytes).replaceAll(RegExp(r'[\s=]'), '');
        bytes = base64.decode(text.padRight((text.length + 3) ~/ 4 * 4, '='));
      }
      final text = utf8.decode(bytes, allowMalformed: true);
      final named = [?charset, for (final p in head.skip(1)) if (p.startsWith('charset=')) p.substring(8), ?RegExp('^@charset "([^"]*)"').firstMatch(text)?[1]];
      final isUtf8 = named.every((n) => const {'utf-8', 'utf8', 'us-ascii'}.contains(n.replaceAll(RegExp('["\']'), '').lower.trim())) || bytes.every((b) => b < 0x80 && b > 0) && named.every((n) => RegExp(r'^(iso-8859|windows|latin|ascii|cp)', caseSensitive: false).hasMatch(n));
      return (head.first == 'text/css', text, isUtf8 && !text.contains('\ufffd') && !text.contains('\u0000'));
    } on FormatException {
      return null;
    }
  }

  static List<int> _percentDecoded(String text) {
    final bytes = utf8.encode(text), out = <int>[];
    for (var i = 0; i < bytes.length; i++) {
      final code = bytes[i] == 0x25 && i + 2 < bytes.length ? int.tryParse(String.fromCharCodes(bytes, i + 1, i + 3), radix: 16) : null;
      out.add(code ?? bytes[i]);
      if (code != null) i += 2;
    }
    return out;
  }

  void _sheet(String text, _Scope scope, int depth) {
    var importsAllowed = true, isStart = true;
    final items = parseSheet(tokenize(text));
    for (final item in items) {
      if (item is AtRule && item.name == 'import') {
        _import(item.prelude, importsAllowed ? scope : scope.and(Match.perhaps), depth);
      } else {
        if (item is! AtRule || item.name != 'charset' && (item.name != 'layer' || item.block != null)) importsAllowed = false;
        if (item is AtRule && item.name == 'namespace') {
          // Without a prefix it means all selectors of the sheet: they are about SVG, say, and not about HTML.
          if (item.prelude.length > 1) continue;
          scope = isStart ? _Scope(scope.sure, scope.layer, null, true) : scope.and(Match.perhaps);
          if (item.prelude.map(addressOf).firstOrNull == 'http://www.w3.org/1999/xhtml') scope = _Scope(scope.sure, scope.layer);
          continue;
        }
        if (item is! AtRule || !const {'charset', 'import', 'layer'}.contains(item.name)) isStart = false;
        _item(item, scope);
      }
    }
  }

  void _import(List<Token> prelude, _Scope scope, int depth) {
    final address = prelude.isEmpty ? null : addressOf(prelude.first);
    if (address == null) return;
    var rest = trimmed(prelude.sublist(1));
    if (rest.isNotEmpty && rest.first.name == 'layer') {
      final name = rest.first.kind == Kind.function ? _layerName(trimmed(rest.first.inside)) : null;
      if (rest.first.kind == Kind.function && name == null) scope = scope.and(Match.perhaps);
      scope = scope.into(_layer(name, scope));
      rest = trimmed(rest.sublist(1));
    }
    if (rest.isNotEmpty && rest.first.kind == Kind.function) {
      final asked = rest.first.name == 'supports' ? rest.first.inside : null;
      scope = scope.and(asked == null ? Match.perhaps : supports([Token(Kind.block, '', text: '(', inside: asked)], quirks: quirks));
      rest = trimmed(rest.sublist(1));
    }
    _load(address, scope.and(media(rest)), depth);
  }

  /// Null unless [tokens] are names with points and nothing else between them.
  static List<String>? _layerName(List<Token> tokens) {
    if (tokens.length.isEven) return null;
    for (final (i, t) in tokens.indexed) {
      if (i.isEven ? t.kind != Kind.ident || wideWords.contains(t.name) : !t.isDelim('.')) return null;
    }
    return [for (final t in tokens) if (t.kind == Kind.ident) t.text];
  }

  /// The place of a layer below that of [scope]; one without a name is always new.
  List<int> _layer(List<String>? name, _Scope scope) {
    var path = scope.layer.sublist(0, scope.layer.length - 1);
    for (final part in name ?? ['?${_children.length}']) {
      final key = '${path.join(' ')}/$part';
      path = _layers.putIfAbsent(key, () {
        // Whether this layer exists decides on the order of all later ones.
        if (scope.sure != Match.yes) _layersInDoubt = true;
        return [...path, _children.update(path.join(' '), (n) => n + 1, ifAbsent: () => 0)];
      });
    }
    return [...path, _last];
  }

  void _block(List<Token> tokens, _Scope scope) {
    var own = <Declaration>[];
    void finish() {
      if (scope.parent case final parent? when own.isNotEmpty) _add(parent, own, scope);
      own = [];
    }

    for (final item in parseBlock(tokens)) {
      if (item is Declaration) {
        own.add(item);
      } else {
        finish();
        _item(item, scope);
      }
    }
    finish();
  }

  void _add(SelectorList selectors, List<Declaration> own, _Scope scope) {
    final declarations = [for (final d in own) ...expand(d, quirks: quirks)];
    final sure = selectors.understood ? scope.sure : scope.sure.and(Match.perhaps);
    if (declarations.isNotEmpty && sure != Match.no) _rules.add(_Rule(selectors, sure, declarations, scope.layer, _order));
    _order += declarations.length;
    clearsFloats |= own.any((d) => d.name == 'clear');
    hasFixedTables |= own.any((d) => d.name == 'table-layout');
    // Boxes made by ::before and ::after can lie on top of text.
    if (sure != Match.no && selectors.selectors.any((s) => s.generated) && (_mayCover(own) || _writes(own))) {
      incomplete |= _document.querySelectorAll('*').any((e) => selectors.selectors.any((s) => s.generated && s.matchOwner(e, _context) != Match.no));
    }
  }

  static bool _mayCover(List<Declaration> own) {
    bool any(String name, bool Function(Token) test) => own.any((d) => d.name.startsWith(name) && d.value.any(test));
    bool isLarge(Token t) => t.kind == Kind.function && t.name != 'attr' || t.kind == Kind.dimension && pixels(t, 16) == null || (pixels(t, 16, percentOf: viewportWidth) ?? 0) >= 10;
    final paints = any('background', (t) => t.kind != Kind.space && t.name != 'none' && t.name != 'transparent') || any('content', (t) => t.kind == Kind.function || t.kind == Kind.url || t.text.trim().isNotEmpty) || const ['border', 'outline', 'box-shadow'].any((name) => any(name, isLarge));
    // They can also push text out of a box that cuts it off, with a size or with line breaks.
    if (any('content', (t) => t.text.contains('\n') || t.text.length > 40)) return true;
    const sizes = [
      'height', 'min-height', 'width', 'min-width', 'block-size', 'inline-size', 'min-block-size', 'min-inline-size', 'padding', 'line-height', 'font', 'margin', 'aspect-ratio', //
      'flex', 'text-indent', 'letter-spacing', 'word-spacing', 'border', 'box-shadow', 'outline', '-webkit-logical', '-webkit-margin', '-webkit-padding', 'tab-size', 'zoom',
    ];
    if (sizes.any((name) => any(name, name == 'aspect-ratio' ? (_) => true : isLarge))) return true;
    return paints && (any('position', (t) => t.name != 'static') || any('margin', (t) => t.number < 0 || t.kind == Kind.function) || any('transform', (t) => t.name != 'none') || any('inset', (_) => true));
  }

  /// Letters that a rule adds, such as `content: "Sale"`. The blocks do not hold them.
  static bool _writes(List<Declaration> own) =>
      own.any((d) => (d.name == 'content' || d.name.startsWith('list-style')) && d.value.any((t) => t.kind == Kind.string && RegExp(r'\p{L}{2}', unicode: true).hasMatch(t.text)));

  static bool _hasPrefix(List<Token> tokens) => tokens.any((t) => t.isDelim('|') || _hasPrefix(t.inside));

  void _item(Item item, _Scope scope) {
    switch (item) {
      case Declaration():
        break;
      case Rule(:final prelude, :final block):
        if (scope.isForeign && !_hasPrefix(prelude)) break;
        _block(block, scope.below(SelectorList.parse(prelude, scope.parent)));
      case AtRule(:final name, :final prelude, :final block):
        switch (name == '-webkit-keyframes' ? 'keyframes' : name) {
          case 'media':
            if (block != null) _block(block, scope.and(media(prelude)));
          case 'supports':
            if (block != null) _block(block, scope.and(supports(prelude, quirks: quirks)));
          case 'layer':
            final names = [for (final n in prelude.isEmpty ? const <List<Token>>[] : splitAt(prelude, ',')) _layerName(n)];
            if (names.contains(null) || block != null && names.length > 1) {
              // Browsers drop such a rule.
              if (block != null) _block(block, scope.and(Match.perhaps).into(_layer(null, scope.and(Match.perhaps))));
            } else if (block == null) {
              for (final name in names) {
                _layer(name, scope);
              }
            } else {
              _block(block, scope.into(_layer(names.firstOrNull, scope)));
            }
          case 'keyframes':
            final key = prelude.isEmpty ? '' : prelude.first.text;
            final frames = _keyframes.putIfAbsent(key, () => []);
            for (final frame in parseSheet(block ?? const []).whereType<Rule>()) {
              for (final d in parseBlock(frame.block).whereType<Declaration>()) {
                frames.addAll([for (final part in expand(d, quirks: quirks)) Declared(part.name, part.words, part.state)]);
              }
            }
          case 'font-face':
            _fontFace(parseBlock(block ?? const []).whereType<Declaration>());
          case 'charset' || 'namespace' || 'page' || 'property' || 'counter-style' || 'font-feature-values' || 'font-palette-values' || 'view-transition' || 'position-try' || 'viewport':
          case '-ms-viewport' || '-o-viewport' || '-moz-viewport' || '-ms-keyframes' || '-moz-keyframes' || '-o-keyframes':
            break;
          case 'import':
            incomplete = true;
          case 'function':
            // Its calls count as not understood.
            break;
          case 'scope':
            if (block == null) break;
            final root = prelude.firstOrNull;
            // Without a selector the element around the sheet is meant, which could be any.
            final roots = root != null && root.isBlock('(') ? root.inside : const [Token(Kind.delim, '*', text: '*')];
            final inner = scope.and(Match.perhaps);
            _block(block, inner);
            _add(SelectorList.parse(roots, null), parseBlock(block).whereType<Declaration>().toList(), inner);
          default:
            if (block == null) break;
            // Word writes "@list", and names with a prefix are for other programs.
            incomplete |= name != 'list' && !name.startsWith('-') && scope.parent == null && parseBlock(block).any((i) => i is Declaration);
            _block(block, scope.and(Match.perhaps));
        }
    }
  }

  /// A font inside the mail can be empty, and descriptors can shrink any font.
  void _fontFace(Iterable<Declaration> descriptors) {
    var family = '', odd = false;
    for (final d in descriptors) {
      if (d.name == 'font-family') family = familyNames(d.value).join();
      odd |= d.name == 'src' ? d.value.any((t) => (addressOf(t) ?? '').trimLeft().lower.startsWith('data:') || t.name == 'local' && _symbols.hasMatch(t.inside.map((t) => t.text).join())) : d.name == 'size-adjust' || d.name.endsWith('-override');
    }
    if (odd) oddFonts.add(family);
  }

  /// Fonts of the system without letters.
  static final _symbols = RegExp(r'last ?resort|[wW]ingdings|[wW]ebdings|[dD]ingbats|[bB]lank|\.notdef', caseSensitive: false);

  /// Whether [families], as in `font-family`, name a font that may have no visible letters.
  bool isOddFont(List<Token> families) => familyNames(families).any((f) => oddFonts.contains(f) || _symbols.hasMatch(f));

  static List<String> familyNames(List<Token> value) => [for (final f in splitAt(value, ',')) f.where((t) => t.kind != Kind.space).map((t) => t.text).join(' ').lower];

  final _attributes = <String, List<Declared>>{};

  List<Declared> _attribute(String style) => _attributes.putIfAbsent(style, () {
        if (style.lower.contains('table-layout')) hasFixedTables = true;
        final tokens = tokenize(style);
        final brace = tokens.indexWhere((t) => t.isDelim('}') || t.isBlock('{'));
        // It is not settled what follows after a stray bracket.
        List<Declared> read(List<Token> part) => [for (final d in parseBlock(part).whereType<Declaration>()) ...expand(d, quirks: quirks)];
        if (brace < 0) return read(tokens);
        return [
          ...read(tokens.sublist(0, brace)),
          for (final d in read(tokens.sublist(brace + 1))) Declared(d.name, d.words, d.state == State.valid ? State.unsure : d.state, important: d.important),
        ];
      });

  static final _nothing = Applied(const {}, doubt: false);

  Applied apply(Element element) {
    final all = <_Weighted>[];
    for (final rule in _rules) {
      for (final selector in rule.selectors.selectors) {
        final match = selector.match(element, _context).and(rule.sure);
        if (match == Match.no) continue;
        final sure = _layersInDoubt && rule.layer.length > 1 ? Match.perhaps : match;
        for (final (i, d) in rule.declarations.indexed) {
          all.add(_Weighted(d, sure, selector.partial ? _animated : rule.layer, selector.weight, rule.order + i));
        }
      }
    }
    if (element.attributes['style'] case final style?) {
      for (final (i, d) in _attribute(style).indexed) {
        all.add(_Weighted(d, Match.yes, _inline, 0, i));
      }
    }
    if (all.isEmpty) return _nothing;
    if (_keyframes.isNotEmpty) {
      final names = {for (final w in all) if (w.declared.name == 'animation-name') ...w.declared.words.map((t) => t.text)};
      final unclear = all.any((w) => w.declared.name == 'animation-name' && w.declared.opaque);
      for (final name in unclear ? _keyframes.keys : names) {
        for (final d in _keyframes[name] ?? const <Declared>[]) {
          all.add(_Weighted(d, Match.perhaps, _animated, 0, 0));
        }
      }
    }
    all.sort(_Weighted.compare);

    final values = <String, Values>{};
    final settled = <String>{};
    var doubt = false;
    for (final w in all) {
      final d = w.declared;
      if (settled.contains(d.name)) continue;
      final list = values.putIfAbsent(d.name, () => []);
      // What a layer below would say follows further down in this list anyway.
      if (d.word == 'revert-layer') continue;
      final inherited = _wideInherited.contains(d.name);
      if (_overAttributes[d.name] case final word? when const {'initial', 'unset', 'revert'}.contains(d.word) && (d.name != 'color' || d.word == 'revert')) {
        // Attributes such as bgcolor count as a style of the author, which these words end, too.
        list.add(Declared(d.name, [Token(Kind.ident, word, text: word)], State.valid));
      } else if (d.word == 'revert' || !inherited && const {'initial', 'unset'}.contains(d.word)) {
        list.add(null);
      } else {
        // Nothing is known here about how the parent got its place.
        if (d.word == 'inherit' && !inherited && !const {'width', 'height', 'opacity', 'display', 'background-color', 'background-image'}.contains(d.name)) {
          list.add(null);
          doubt = true;
        } else {
          list.add(d);
        }
      }
      if (w.sure == Match.yes && _certainty == Match.yes && d.state == State.valid) settled.add(d.name);
    }
    for (final MapEntry(:key, :value) in values.entries) {
      if (!settled.contains(key)) value.add(null);
    }
    return Applied(values, doubt: doubt || values.containsKey('unknown'));
  }
}
