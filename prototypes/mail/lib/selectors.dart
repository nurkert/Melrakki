// SPDX-License-Identifier: AGPL-3.0-or-later
/// Selectors with three answers: no, perhaps and yes. "Perhaps" stands for
/// everything that is not understood or depends on the reader's program.
library;

import 'package:html/dom.dart';

import 'css.dart';

enum Match {
  no,
  perhaps,
  yes;

  Match and(Match other) => index < other.index ? this : other;
  Match or(Match other) => index > other.index ? this : other;
  Match get not => values[2 - index];
  static Match of(bool value) => value ? yes : no;
}

/// What the matching needs to know about the mail, and how much work is left.
class MatchContext {
  MatchContext({required this.quirks});

  /// Without a doctype, class names and ids ignore case.
  final bool quirks;
  var _work = 0;

  void step() {
    if (++_work > 60000000) throw const FormatException('style sheets that take too long');
  }

  final _places = <Element, (int, int)>{}, _placesOfType = <Element, (int, int)>{};

  /// Number of [e] among its siblings, from 1, and how many there are.
  (int, int) place(Element e, {required bool ofType}) {
    final places = ofType ? _placesOfType : _places;
    if (places[e] case final place?) return place;
    final groups = <String?, List<Element>>{};
    for (final other in _siblings(e)) {
      groups.putIfAbsent(ofType ? other.localName : null, () => []).add(other);
    }
    for (final group in groups.values) {
      for (final (i, other) in group.indexed) {
        places[other] = (i + 1, group.length);
      }
    }
    return places[e]!;
  }
}

class SelectorList {
  SelectorList(this.selectors, {required this.understood});

  /// [inner] lists stand in brackets, where pseudo-elements are not allowed.
  factory SelectorList.parse(List<Token> tokens, SelectorList? parent, {bool relative = false, bool inner = false}) {
    var understood = true;
    final selectors = <Selector>[];
    for (final part in splitAt(tokens, ',')) {
      final parser = _Parser(parent, relative: relative, inner: inner);
      if (parser.selector(part) case final selector?) selectors.add(selector);
      understood &= parser.understood;
    }
    return SelectorList(selectors, understood: understood);
  }

  final List<Selector> selectors;

  /// False if browsers may drop the whole list because of an unknown part.
  final bool understood;

  Match match(Element element, MatchContext context) => selectors.fold(Match.no, (m, s) => m == Match.yes ? m : m.or(s.match(element, context)));
  int get weight => selectors.fold(0, (w, s) => s.weight > w ? s.weight : w);
}

typedef _Test = Match Function(Element, MatchContext);

class Selector {
  Selector._(this._compounds, this._combinators, this.weight, {required this.generated, required this.partial, required this.lead});

  final List<List<_Test>> _compounds;

  /// The sign between a compound and the one before it.
  final List<String> _combinators;

  /// Ids, classes and names as one number.
  final int weight;

  /// Means a box made by `::before`, `::after` or `::marker`, not an element of the mail.
  final bool generated;

  /// Means the first line or letter; the style of the element itself cannot win over it.
  final bool partial;

  /// The sign in front of a relative selector such as `> p`.
  final String lead;

  Match match(Element element, MatchContext context) => generated ? Match.no : _match(element, _compounds.length - 1, context);

  /// The element whose `::before` or `::after` is meant.
  Match matchOwner(Element element, MatchContext context) => _match(element, _compounds.length - 1, context);

  Match _match(Element element, int i, MatchContext context) {
    context.step();
    var result = Match.yes;
    for (final test in _compounds[i]) {
      result = result.and(test(element, context));
      if (result == Match.no) return result;
    }
    if (i == 0) return result;
    var best = Match.no;
    void visit(Element? other) {
      if (other != null) best = best.or(_match(other, i - 1, context));
    }

    switch (_combinators[i - 1]) {
      case ' ':
        for (var e = element.parent; e != null && best != Match.yes; e = e.parent) {
          visit(e);
        }
      case '>':
        visit(element.parent);
      case '+':
        visit(element.previousElementSibling);
      case '~':
        for (final other in _siblings(element)) {
          if (identical(other, element) || best == Match.yes) break;
          visit(other);
        }
      default:
        best = Match.perhaps;
    }
    return result.and(best);
  }
}

Iterable<Element> _siblings(Element element) => (element.parentNode?.nodes ?? const <Node>[]).whereType<Element>();

const _id = 1 << 40, _class = 1 << 20;

/// Browsers stop counting at different numbers, from 255 on.
bool _isCountable(int weight) => weight >> 40 < 255 && (weight >> 20 & 0xfffff) < 255 && (weight & 0xfffff) < 255;

class _Parser {
  _Parser(this._parent, {required this.relative, required this.inner});
  final SelectorList? _parent;
  final bool relative, inner;
  var understood = true;
  var _weight = 0;
  var _generated = false, _partial = false;

  Match _unclear(Element _, MatchContext _) => Match.perhaps;

  Selector? selector(List<Token> tokens) {
    if (tokens.isEmpty) {
      understood = false;
      return null;
    }
    final compounds = <List<_Test>>[[]];
    final combinators = <String>[];
    var lead = ' ', pending = '';
    void combine(String sign) {
      if (compounds.last.isEmpty && compounds.length == 1) {
        if (sign != ' ' && lead != ' ') understood = false;
        if (sign != ' ') lead = sign;
      } else {
        if (pending.isNotEmpty && pending != ' ' && sign != ' ') understood = false;
        if (pending.isEmpty || pending == ' ') pending = sign;
      }
    }

    void add(_Test test) {
      if (pending.isNotEmpty) {
        combinators.add(pending);
        compounds.add([]);
        pending = '';
      }
      compounds.last.add(test);
    }

    // Inside a rule, a selector without "&" is about the content of the parent.
    final nested = _parent != null && !relative && !_usesParent(tokens);
    if (nested) {
      add(_isParent);
      pending = ' ';
    }
    for (var i = 0; i < tokens.length; i++) {
      final token = tokens[i];
      Token? next(int n) => i + n < tokens.length ? tokens[i + n] : null;
      switch (token.kind) {
        case Kind.space:
          combine(' ');
        case Kind.delim when '>+~'.contains(token.text):
          combine(token.text);
        case Kind.delim when token.text == '*':
          if (compounds.last.isNotEmpty && pending.isEmpty) add(_unknown());
          add((_, _) => Match.yes);
        case Kind.delim when token.text == '&':
          if (_parent != null) _weight += _parent.weight;
          add(_isParent);
        case Kind.delim when token.text == '.' && next(1)?.kind == Kind.ident:
          final name = tokens[++i].text;
          _weight += _class;
          add((e, c) => _oneOf(e.attributes['class'], name, c));
        case Kind.hash:
          _weight += _id;
          // "#1" is a colour, not a selector.
          if (!_isName.hasMatch(token.raw)) add(_unknown());
          add((e, c) => _same(e.attributes['id'], token.text, c.quirks));
        case Kind.ident:
          _weight++;
          final name = token.name;
          // A name can only be the start.
          if (compounds.last.isNotEmpty && pending.isEmpty) add(_unknown());
          add((e, _) => Match.of(e.localName == name));
        case Kind.block when token.text == '[':
          _weight += _class;
          add(_attribute(token.inside));
        case Kind.delim when token.text == ':' && (next(1)?.isDelim(':') ?? false) && next(2) != null:
          i += 2;
          add(_pseudoElement(tokens[i]));
        case Kind.delim when token.text == ':' && next(1) != null:
          add(_pseudoClass(tokens[++i]));
        default:
          understood = false;
          add(_unclear);
      }
    }
    if (pending.trim().isNotEmpty) understood = false;
    if (lead != ' ' && !relative && !nested) understood = false;
    if (!_isCountable(_weight)) understood = false;
    return Selector._(compounds, combinators, _weight, generated: _generated, partial: _partial, lead: lead);
  }

  static final _isName = RegExp(r'^#(-?[^0-9-]|--)');

  static bool _usesParent(List<Token> tokens) => tokens.any((t) => t.isDelim('&') || _usesParent(t.inside));

  static bool _uses(List<Token> tokens, String function) => tokens.any((t) => t.kind == Kind.function && t.name == function || _uses(t.inside, function));

  Match _isParent(Element e, MatchContext c) => _parent?.match(e, c) ?? Match.of(e.localName == 'html');

  static Match _same(String? a, String b, bool ignoreCase) => a == null
      ? Match.no
      : a == b
          ? Match.yes
          : a.lower != b.lower
              ? Match.no
              : ignoreCase
                  ? Match.yes
                  : Match.perhaps;

  static final _spaces = RegExp(r'[ \t\r\n\f]+');

  static Match _oneOf(String? list, String name, MatchContext c) =>
      list == null ? Match.no : list.split(_spaces).fold(Match.no, (m, word) => m.or(_same(word, name, c.quirks)));

  _Test _attribute(List<Token> inside) {
    final t = inside.where((t) => t.kind != Kind.space).toList();
    if (t.isEmpty || t.first.kind != Kind.ident) return _unknown();
    final name = t.first.name;
    if (t.length == 1) return (e, _) => Match.of(e.attributes.containsKey(name));
    var i = 1;
    final sign = t[i].isDelim('=') ? '' : t[i].text;
    if (sign.isNotEmpty) i++;
    if (!const {'', '~', '|', '^', r'$', '*'}.contains(sign) || i + 1 >= t.length || !t[i].isDelim('=')) return _unknown();
    // "^ =" is not "^=".
    final at = inside.indexWhere((t) => t.isDelim('='));
    if (sign.isNotEmpty && inside[at - 1].kind == Kind.space) return _unknown();
    final value = t[i + 1];
    if (value.kind != Kind.ident && value.kind != Kind.string) return _unknown();
    final flag = t.length == i + 3 ? t[i + 2].name : '';
    if (t.length > i + 3 || t.length == i + 3 && flag != 'i' && flag != 's') return _unknown();
    bool fits(String a, String b) => switch (sign) {
          '' => a == b,
          '~' => b.isNotEmpty && a.split(_spaces).contains(b),
          '|' => a == b || a.startsWith('$b-'),
          '^' => b.isNotEmpty && a.startsWith(b),
          r'$' => b.isNotEmpty && a.endsWith(b),
          _ => b.isNotEmpty && a.contains(b),
        };
    return (e, _) {
      final actual = e.attributes[name];
      if (actual == null) return Match.no;
      if (fits(actual, value.text)) return Match.yes;
      if (!fits(actual.lower, value.text.lower)) return Match.no;
      // Whether case counts depends on the attribute.
      return flag == 'i' ? Match.yes : Match.perhaps;
    };
  }

  _Test _unknown() {
    understood = false;
    return _unclear;
  }

  _Test _pseudoElement(Token t) {
    _weight++;
    if (inner) return _unknown();
    final name = t.name;
    if (t.kind == Kind.ident && (name == 'first-line' || name == 'first-letter')) {
      _partial = true;
      return _unclear;
    }
    if (t.kind == Kind.ident && (name == 'before' || name == 'after' || name == 'marker')) {
      _generated = true;
      return (_, _) => Match.yes;
    }
    const others = {'selection', 'placeholder', 'backdrop', 'file-selector-button', 'cue', 'spelling-error', 'grammar-error', 'target-text'};
    if (t.kind == Kind.ident && (others.contains(name) || name.startsWith('-webkit-'))) return (_, _) => Match.no;
    return _unknown();
  }

  _Test _pseudoClass(Token t) {
    final name = t.name;
    if (t.kind == Kind.ident && const {'before', 'after', 'first-line', 'first-letter'}.contains(name)) return _pseudoElement(t);
    if (t.kind == Kind.function) return _pseudoFunction(name, t.inside);
    _weight += _class;
    if (t.kind != Kind.ident) return _unknown();
    switch (name) {
      case 'root':
        return (e, _) => Match.of(e.parent == null);
      case 'link' || 'any-link':
        return (e, _) => Match.of((e.localName == 'a' || e.localName == 'area') && e.attributes.containsKey('href'));
      // A mail that nobody has touched yet.
      case 'visited' || 'hover' || 'active' || 'focus' || 'focus-within' || 'focus-visible' || 'target' || 'fullscreen' || 'modal':
        return (_, _) => Match.no;
      case 'empty':
        return (e, _) => Match.of(!e.nodes.any((n) => n is Element || n is Text && n.data.isNotEmpty));
      case 'checked' || 'enabled' || 'disabled' || 'required' || 'optional' || 'default' || 'indeterminate' || 'valid' || 'invalid':
        const controls = {'input', 'option', 'select', 'button', 'textarea', 'fieldset', 'optgroup', 'form', 'progress'};
        return (e, _) => controls.contains(e.localName) ? Match.perhaps : Match.no;
      case 'scope' || 'open' || 'read-only' || 'read-write' || 'defined':
        return _unclear;
      case 'first-child' || 'last-child' || 'only-child' || 'first-of-type' || 'last-of-type' || 'only-of-type':
        return (e, c) {
          final (index, count) = c.place(e, ofType: name.endsWith('type'));
          return Match.of(name.startsWith('first') ? index == 1 : name.startsWith('last') ? index == count : count == 1);
        };
    }
    return _unknown();
  }

  _Test _pseudoFunction(String name, List<Token> inside) {
    switch (name) {
      case 'is' || 'where':
        // Browsers skip unknown parts of these lists and keep the rest.
        final list = SelectorList.parse(inside, _parent, inner: true);
        if (name == 'is') _weight += list.weight;
        return list.match;
      case 'not':
        final list = _list(inside);
        return (e, c) => list.match(e, c).not;
      case 'has':
        if (_uses(inside, 'has')) understood = false;
        final list = _list(inside, relative: true);
        return (e, c) => list.selectors.fold(Match.no, (m, s) => m == Match.yes ? m : m.or(_has(e, s, c)));
      case 'nth-child' || 'nth-last-child' || 'nth-of-type' || 'nth-last-of-type':
        _weight += _class;
        final series = _series(rawText(inside));
        if (series == null) return _unknown();
        return (e, c) {
          final (index, count) = c.place(e, ofType: name.endsWith('type'));
          final n = (name.contains('last') ? count - index + 1 : index) - series.$2;
          return Match.of(series.$1 == 0 ? n == 0 : n % series.$1 == 0 && n ~/ series.$1 >= 0);
        };
      case 'lang' || 'dir':
        _weight += _class;
        return _unclear;
    }
    _weight += _class;
    return _unknown();
  }

  SelectorList _list(List<Token> inside, {bool relative = false}) {
    final list = SelectorList.parse(inside, _parent, relative: relative, inner: true);
    understood &= list.understood;
    _weight += list.weight;
    return list;
  }

  static Match _has(Element e, Selector s, MatchContext c) {
    final Iterable<Element> found = switch (s.lead) {
      '>' when s._compounds.length == 1 => e.children,
      ' ' || '>' => e.querySelectorAll('*'),
      _ => [for (final sibling in _siblings(e)) ...[sibling, ...sibling.querySelectorAll('*')]],
    };
    final result = found.fold(Match.no, (m, other) => m == Match.yes ? m : m.or(s.match(other, c)));
    // A longer selector could reach out of the element, which is not checked.
    return s._compounds.length == 1 && s.lead != '+' && s.lead != '~' ? result : result.and(Match.perhaps);
  }

  /// Step and offset of `an+b`.
  static (int, int)? _series(String text) {
    final t = text.trim().lower;
    if (t == 'odd') return (2, 1);
    if (t == 'even') return (2, 0);
    if (RegExp(r'^[-+]?\d{1,9}$').hasMatch(t)) return (0, int.parse(t));
    final m = RegExp(r'^([-+]?\d{0,9})n(?:\s*([-+])\s*(\d{1,9}))?$').firstMatch(t);
    if (m == null) return null;
    final step = switch (m[1]!) { '' || '+' => 1, '-' => -1, final s => int.parse(s) };
    return (step, m[3] == null ? 0 : int.parse('${m[2]}${m[3]}'));
  }
}
