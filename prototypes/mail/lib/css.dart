// SPDX-License-Identifier: AGPL-3.0-or-later
/// Splits CSS into rules, declarations and values as CSS Syntax Module Level 3
/// says. It knows no property and no selector.
///
/// The parser of csslib is not used for this because it recovers from errors in
/// a way of its own: after `x color:#000` or `:is(p,div)` it misreads the rest
/// of the sheet, it skips everything between `<!--` and `-->`, and it does not
/// know `@layer` or `@container`. Each of these lets a mail hide text.
library;

extension Lower on String {
  /// Small letters as CSS and HTML mean it: only A to Z change. Dart also turns
  /// the Kelvin sign into "k", which would make a word valid that browsers drop.
  String get lower {
    for (var i = 0; i < length; i++) {
      if (codeUnitAt(i) >= 0x80) return replaceAllMapped(_capitals, (m) => m[0]!.toLowerCase());
    }
    return toLowerCase();
  }

  static final _capitals = RegExp('[A-Z]+');
}

enum Kind { ident, function, at, hash, string, url, number, percent, dimension, space, delim, block, comment, bad }

class Token {
  const Token(this.kind, this.raw, {this.text = '', this.number = 0, this.inside = const []});
  final Kind kind;

  /// As written, for messages, keys and `an+b`.
  final String raw;

  /// The name, the content of a string or address, the unit, the opening bracket or the sign; without escapes.
  final String text;
  final double number;

  /// Content of a function or a block.
  final List<Token> inside;

  String get name => text.lower;
  bool isDelim(String sign) => kind == Kind.delim && text == sign;
  bool isBlock(String open) => kind == Kind.block && text == open;
}

String rawText(Iterable<Token> tokens) => tokens.map((t) => t.raw).join();

/// Without comments and without spaces at the ends.
List<Token> trimmed(List<Token> tokens) {
  var start = 0, end = tokens.length;
  while (start < end && tokens[start].kind == Kind.space) {
    start++;
  }
  while (end > start && tokens[end - 1].kind == Kind.space) {
    end--;
  }
  return tokens.sublist(start, end);
}

List<List<Token>> splitAt(List<Token> tokens, String sign) {
  final parts = <List<Token>>[[]];
  for (final token in tokens) {
    token.isDelim(sign) ? parts.add([]) : parts.last.add(token);
  }
  return [for (final part in parts) trimmed(part)];
}

List<Token> tokenize(String css) =>
    _Tokenizer(css.replaceAll(RegExp(r'\r\n|\r|\f'), '\n').replaceAll('\u0000', '\ufffd')).list(null, 0);

class _Tokenizer {
  _Tokenizer(this._s);
  final String _s;
  var _i = 0;

  static const _closing = {'(': ')', '[': ']', '{': '}'};
  static const _maxDepth = 100;

  static bool _digit(int c) => c >= 0x30 && c <= 0x39;
  static bool _hex(int c) => _digit(c) || (c | 0x20) >= 0x61 && (c | 0x20) <= 0x66;
  static bool _space(int c) => c == 0x20 || c == 0x09 || c == 0x0a;
  static bool _nameStart(int c) => (c | 0x20) >= 0x61 && (c | 0x20) <= 0x7a || c == 0x5f || c >= 0x80;
  static bool _namePart(int c) => _nameStart(c) || _digit(c) || c == 0x2d;

  int _at(int offset) => _i + offset < _s.length ? _s.codeUnitAt(_i + offset) : -1;
  bool _escape(int offset) => _at(offset) == 0x5c && _at(offset + 1) != 0x0a && _at(offset + 1) != -1;
  bool _startsName() => _at(0) == 0x2d ? _nameStart(_at(1)) || _at(1) == 0x2d || _escape(1) : _nameStart(_at(0)) || _escape(0);
  bool _startsNumber() {
    final sign = _at(0) == 0x2b || _at(0) == 0x2d ? 1 : 0;
    return _digit(_at(sign)) || _at(sign) == 0x2e && _digit(_at(sign + 1));
  }

  /// Everything up to [close] or the end, where CSS closes all brackets by itself.
  List<Token> list(String? close, int depth) {
    if (depth > _maxDepth) throw const FormatException('brackets nested too deeply');
    final out = <Token>[];
    while (_i < _s.length) {
      if (close != null && _s[_i] == close) {
        _i++;
        break;
      }
      final token = _next(depth);
      if (token != null) out.add(token);
    }
    return out;
  }

  /// The next token; null for a comment.
  Token? _next(int depth) {
    final start = _i;
    String raw() => _s.substring(start, _i);
    final c = _at(0);
    if (_s.startsWith('/*', _i)) {
      final end = _s.indexOf('*/', _i + 2);
      _i = end < 0 ? _s.length : end + 2;
      return null;
    }
    if (_space(c)) {
      while (_space(_at(0))) {
        _i++;
      }
      return const Token(Kind.space, ' ');
    }
    if (c == 0x22 || c == 0x27) return _string(c, start);
    if (_startsNumber()) {
      final number = _number();
      if (_startsName()) {
        final unit = _name();
        return Token(Kind.dimension, raw(), text: unit.lower, number: number);
      }
      if (_at(0) == 0x25) {
        _i++;
        return Token(Kind.percent, raw(), number: number);
      }
      return Token(Kind.number, raw(), number: number);
    }
    if (_s.startsWith('<!--', _i) || _s.startsWith('-->', _i)) {
      _i += c == 0x3c ? 4 : 3;
      return Token(Kind.comment, raw());
    }
    if (_startsName()) {
      final name = _name();
      if (_at(0) != 0x28) return Token(Kind.ident, raw(), text: name);
      _i++;
      if (name.lower == 'url') {
        var ahead = 0;
        while (_space(_at(ahead))) {
          ahead++;
        }
        if (_at(ahead) != 0x22 && _at(ahead) != 0x27) return _url(start);
      }
      final inside = list(')', depth + 1);
      return Token(Kind.function, raw(), text: name, inside: inside);
    }
    if (c == 0x23 && (_namePart(_at(1)) || _escape(1))) {
      _i++;
      final name = _name();
      return Token(Kind.hash, raw(), text: name);
    }
    _i++;
    if (c == 0x40 && _startsName()) {
      final name = _name();
      return Token(Kind.at, raw(), text: name);
    }
    final sign = _s[start];
    if (_closing[sign] case final close?) {
      final inside = list(close, depth + 1);
      return Token(Kind.block, raw(), text: sign, inside: inside);
    }
    return Token(Kind.delim, sign, text: sign);
  }

  double _number() {
    final start = _i;
    if (_at(0) == 0x2b || _at(0) == 0x2d) _i++;
    void digits() {
      while (_digit(_at(0))) {
        _i++;
      }
    }

    digits();
    if (_at(0) == 0x2e && _digit(_at(1))) {
      _i++;
      digits();
    }
    final sign = _at(1) == 0x2b || _at(1) == 0x2d ? 2 : 1;
    if ((_at(0) | 0x20) == 0x65 && _digit(_at(sign))) {
      _i += sign;
      digits();
    }
    return double.parse(_s.substring(start, _i)).clamp(-1e9, 1e9);
  }

  String _name() {
    final out = StringBuffer();
    while (true) {
      if (_escape(0)) {
        _i++;
        out.write(_escaped());
      } else if (_namePart(_at(0))) {
        out.writeCharCode(_at(0));
        _i++;
      } else {
        return out.toString();
      }
    }
  }

  String _escaped() {
    var end = _i;
    while (end < _s.length && end < _i + 6 && _hex(_s.codeUnitAt(end))) {
      end++;
    }
    if (end == _i) return _s[_i++];
    final code = int.parse(_s.substring(_i, end), radix: 16);
    _i = end;
    if (_space(_at(0))) _i++;
    return code == 0 || code > 0x10ffff || code >= 0xd800 && code < 0xe000 ? '\ufffd' : String.fromCharCode(code);
  }

  Token _string(int quote, int start) {
    final out = StringBuffer();
    _i++;
    while (_i < _s.length) {
      final c = _at(0);
      if (c == quote) {
        _i++;
        break;
      }
      if (c == 0x0a) return Token(Kind.bad, _s.substring(start, _i));
      _i++;
      if (c != 0x5c) {
        out.writeCharCode(c);
      } else if (_at(0) == 0x0a) {
        _i++;
      } else if (_i < _s.length) {
        out.write(_escaped());
      }
    }
    return Token(Kind.string, _s.substring(start, _i), text: out.toString());
  }

  Token _url(int start) {
    final out = StringBuffer();
    var bad = false, ended = false;
    while (_i < _s.length) {
      final c = _at(0);
      if (_escape(0)) {
        _i++;
        out.write(_escaped());
        continue;
      }
      _i++;
      if (c == 0x29) break;
      if (_space(c)) {
        ended = out.isNotEmpty;
      } else {
        bad |= ended || c == 0x22 || c == 0x27 || c == 0x28 || c == 0x5c || c < 0x20 || c == 0x7f;
        out.writeCharCode(c);
      }
    }
    return Token(bad ? Kind.bad : Kind.url, _s.substring(start, _i), text: out.toString());
  }
}

sealed class Item {
  const Item();
}

class Declaration extends Item {
  const Declaration(this.name, this.value, {required this.important});
  final String name;

  /// Without the mark for importance.
  final List<Token> value;
  final bool important;
}

class Rule extends Item {
  const Rule(this.prelude, this.block);
  final List<Token> prelude, block;
}

class AtRule extends Item {
  const AtRule(this.name, this.prelude, this.block);
  final String name;
  final List<Token> prelude;
  final List<Token>? block;
}

/// A whole style sheet.
List<Item> parseSheet(List<Token> tokens) {
  final out = <Item>[];
  for (var i = 0; i < tokens.length;) {
    if (tokens[i].kind == Kind.space || tokens[i].kind == Kind.comment) {
      i++;
    } else if (tokens[i].kind == Kind.at) {
      i = _atRule(tokens, i, out);
    } else {
      final brace = tokens.indexWhere((t) => t.isBlock('{'), i);
      if (brace < 0) break;
      out.add(Rule(trimmed(tokens.sublist(i, brace)), tokens[brace].inside));
      i = brace + 1;
    }
  }
  return out;
}

/// The content of a rule or of a style attribute: declarations and nested
/// rules. What is neither is dropped up to the next semicolon.
List<Item> parseBlock(List<Token> tokens) {
  final out = <Item>[];
  for (var i = 0; i < tokens.length;) {
    if (tokens[i].kind == Kind.space || tokens[i].isDelim(';')) {
      i++;
      continue;
    }
    if (tokens[i].kind == Kind.at) {
      i = _atRule(tokens, i, out);
      continue;
    }
    var end = tokens.indexWhere((t) => t.isDelim(';'), i);
    if (end < 0) end = tokens.length;
    final brace = tokens.indexWhere((t) => t.isBlock('{'), i);
    final custom = tokens[i].kind == Kind.ident && tokens[i].text.startsWith('--');
    if (custom || brace < 0 || brace > end) {
      if (_declaration(tokens.sublist(i, end)) case final declaration?) out.add(declaration);
      i = end + 1;
    } else {
      out.add(Rule(trimmed(tokens.sublist(i, brace)), tokens[brace].inside));
      i = brace + 1;
    }
  }
  return out;
}

int _atRule(List<Token> tokens, int start, List<Item> out) {
  var end = start + 1;
  while (end < tokens.length && !tokens[end].isDelim(';') && !tokens[end].isBlock('{')) {
    end++;
  }
  final block = end < tokens.length && tokens[end].isBlock('{') ? tokens[end].inside : null;
  out.add(AtRule(tokens[start].name, trimmed(tokens.sublist(start + 1, end)), block));
  return end + 1;
}

/// Null unless [tokens] are a name, a colon and a value without broken parts.
Declaration? _declaration(List<Token> tokens) {
  if (tokens.first.kind != Kind.ident) return null;
  final colon = tokens.indexWhere((t) => t.kind != Kind.space, 1);
  if (colon < 0 || !tokens[colon].isDelim(':')) return null;
  var value = trimmed(tokens.sublist(colon + 1));
  var important = false;
  if (value.isNotEmpty && value.last.kind == Kind.ident && value.last.name == 'important') {
    final before = trimmed(value.sublist(0, value.length - 1));
    if (before.isNotEmpty && before.last.isDelim('!')) {
      important = true;
      value = trimmed(before.sublist(0, before.length - 1));
    }
  }
  if (_broken(value)) return null;
  return Declaration(tokens.first.text.startsWith('--') ? tokens.first.text : tokens.first.name, value, important: important);
}

/// Nothing valid holds a broken string, a stray bracket or, outside of brackets, an exclamation mark.
bool _broken(List<Token> value) =>
    value.any((t) => t.isDelim('!')) || _any(value, (t) => t.kind == Kind.bad || t.kind == Kind.delim && ')]}'.contains(t.text));

bool _any(List<Token> tokens, bool Function(Token) test) => tokens.any((t) => test(t) || _any(t.inside, test));
