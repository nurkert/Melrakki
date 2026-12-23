// SPDX-License-Identifier: AGPL-3.0-or-later
/// Colours of CSS and HTML, and whether text in one can be read on another.
library;

import 'dart:math' as math;

import 'css.dart';

const black = Rgb(0, 0, 0);
const white = Rgb(255, 255, 255);

class Rgb {
  const Rgb(this.r, this.g, this.b, [this.a = 1]);
  final num r, g, b, a;

  Rgb fade(double opacity) => Rgb(r, g, b, a * opacity);

  /// What `filter: grayscale(1)` makes of it.
  Rgb get grey {
    final light = .2126 * r + .7152 * g + .0722 * b;
    return Rgb(light, light, light, a);
  }

  Rgb over(Rgb below) => Rgb(r * a + below.r * (1 - a), g * a + below.g * (1 - a), b * a + below.b * (1 - a));

  double get luminance {
    double linear(num v) {
      final c = v / 255;
      return c <= .03928 ? c / 12.92 : math.pow((c + .055) / 1.055, 2.4).toDouble();
    }

    return .2126 * linear(r) + .7152 * linear(g) + .0722 * linear(b);
  }

  /// Whether text in this colour stands out from [background]: a WCAG contrast of at least 1.2.
  bool readableOn(Rgb background) {
    if (a < .1) return false;
    final x = over(background).luminance, y = background.luminance;
    return (math.max(x, y) + .05) / (math.min(x, y) + .05) >= 1.2;
  }

  @override
  bool operator ==(Object other) => other is Rgb && r == other.r && g == other.g && b == other.b && a == other.a;

  @override
  int get hashCode => Object.hash(r, g, b, a);

  static Rgb? named(String name) => switch (_names[name]) { final value? => _int(value), _ => null };

  static Rgb _int(int n) => Rgb(n >> 16 & 255, n >> 8 & 255, n & 255);

  static Rgb? hex(String text) {
    var hex = text;
    if (hex.length == 3 || hex.length == 4) hex = hex.split('').map((c) => c + c).join();
    if (hex.length != 6 && hex.length != 8 || !RegExp(r'^[0-9a-fA-F]+$').hasMatch(hex)) return null;
    final n = int.parse(hex.substring(0, 6), radix: 16);
    return hex.length == 6 ? _int(n) : _int(n).fade(int.parse(hex.substring(6), radix: 16) / 255);
  }

  /// The rules of HTML for colour attributes, which find a colour in any text.
  static Rgb? attribute(String? text) {
    var value = (text ?? '').trim().lower;
    if (value.isEmpty || value == 'transparent') return null;
    if (named(value) case final color?) return color;
    if (RegExp(r'^#[0-9a-f]{3}$').hasMatch(value)) return hex(value.substring(1));
    value = value.replaceAll(RegExp(r'[\u{10000}-\u{10ffff}]', unicode: true), '00');
    if (value.length > 128) value = value.substring(0, 128);
    value = value.replaceFirst(RegExp('^#'), '').replaceAll(RegExp(r'[^0-9a-f]'), '0');
    while (value.isEmpty || value.length % 3 != 0) {
      value += '0';
    }
    final size = value.length ~/ 3;
    var parts = [for (var i = 0; i < 3; i++) value.substring(i * size, (i + 1) * size)];
    if (size > 8) parts = [for (final p in parts) p.substring(size - 8)];
    while (parts.first.length > 2 && parts.every((p) => p.startsWith('0'))) {
      parts = [for (final p in parts) p.substring(1)];
    }
    final [r, g, b] = [for (final p in parts) int.parse(p.length > 2 ? p.substring(0, 2) : p, radix: 16)];
    return Rgb(r, g, b);
  }

  /// `rgb()`, `hsl()`, `hwb()`, `oklab()` and `oklch()`; null for others and for arguments that do not fit.
  static Rgb? function(Token call) {
    final name = call.name;
    final commas = call.inside.any((t) => t.isDelim(','));
    final List<Token> parts;
    if (commas) {
      final groups = splitAt(call.inside, ',');
      if (!const {'rgb', 'rgba', 'hsl', 'hsla'}.contains(name) || groups.any((g) => g.length != 1)) return null;
      parts = [for (final g in groups) g.single];
    } else {
      final groups = splitAt(call.inside, '/');
      List<Token> words(List<Token> group) => group.where((t) => t.kind != Kind.space).toList();
      if (groups.length > 2 || words(groups.first).length != 3 || groups.length == 2 && words(groups[1]).length != 1) return null;
      parts = [for (final g in groups) ...words(g)];
    }
    if (parts.length < 3 || parts.length > 4) return null;

    /// A number, or a percentage of [full].
    double? number(Token t, double full) => switch (t.kind) {
          Kind.number => t.number,
          Kind.percent => t.number * full / 100,
          Kind.ident when t.name == 'none' && !commas => 0,
          _ => null,
        };
    double? angle(Token t) => switch ((t.kind, t.text)) {
          (Kind.dimension, 'deg') => t.number,
          (Kind.dimension, 'grad') => t.number * .9,
          (Kind.dimension, 'rad') => t.number * 180 / math.pi,
          (Kind.dimension, 'turn') => t.number * 360,
          (Kind.percent, _) => null,
          _ => number(t, 0),
        };
    final alpha = parts.length == 4 ? number(parts[3], 1)?.clamp(0.0, 1.0) : 1.0;
    final [first, second, third] = switch (name) {
      'rgb' || 'rgba' => [for (final p in parts.take(3)) number(p, 255)?.clamp(0.0, 255.0)],
      'hsl' || 'hsla' || 'hwb' => [angle(parts[0]), number(parts[1], 100)?.clamp(0.0, 100.0), number(parts[2], 100)?.clamp(0.0, 100.0)],
      'oklab' => [number(parts[0], 1), number(parts[1], .4), number(parts[2], .4)],
      'oklch' => [number(parts[0], 1), number(parts[1], .4), angle(parts[2])],
      _ => const [null, null, null],
    };
    if (alpha == null || first == null || second == null || third == null) return null;
    // Old writing takes only numbers or only percentages for rgb, and percentages for hsl.
    if (commas && (name.startsWith('rgb') ? parts.take(3).map((p) => p.kind).toSet().length > 1 : parts.skip(1).take(2).any((p) => p.kind != Kind.percent))) {
      return null;
    }
    switch (name) {
      case 'rgb' || 'rgba':
        return Rgb(first, second, third, alpha);
      case 'hsl' || 'hsla':
        final s = second / 100, l = third / 100;
        return _hue(first, (n) => l - s * math.min(l, 1 - l) * n, alpha);
      case 'hwb':
        final w = second / 100, b = third / 100;
        if (w + b >= 1) return Rgb(255 * w / (w + b), 255 * w / (w + b), 255 * w / (w + b), alpha);
        return _hue(first, (n) => (.5 - .5 * n) * (1 - w - b) + w, alpha);
      case 'oklab':
        return _oklab(first, second, third, alpha);
      default:
        final h = third * math.pi / 180;
        return _oklab(first, math.max(second, 0) * math.cos(h), math.max(second, 0) * math.sin(h), alpha);
    }
  }

  /// The sample code of CSS Color 4 for `hsl`, where [level] turns -1 to 1 into a channel.
  static Rgb _hue(double hue, double Function(double) level, double alpha) {
    double channel(int n) {
      final k = (n + hue / 30) % 12;
      return 255 * level(math.max(-1, math.min(math.min(k - 3, 9 - k), 1)));
    }

    return Rgb(channel(0), channel(8), channel(4), alpha);
  }

  static Rgb _oklab(double lightness, double a, double b, double alpha) {
    final light = lightness.clamp(0.0, 1.0);
    if (light == 0) return black.fade(alpha);
    if (light == 1) return white.fade(alpha);
    double cube(double v) => v * v * v;
    final l = cube(light + .3963377774 * a + .2158037573 * b);
    final m = cube(light - .1055613458 * a - .0638541728 * b);
    final s = cube(light - .0894841775 * a - 1.2914855480 * b);
    double channel(double v) => 255 * (v <= .0031308 ? 12.92 * v : 1.055 * math.pow(v, 1 / 2.4) - .055).clamp(0.0, 1.0);
    return Rgb(channel(4.0767416621 * l - 3.3077115913 * m + .2309699292 * s), channel(-1.2684380046 * l + 2.6097574011 * m - .3413193965 * s),
        channel(-.0041960863 * l - .7034186147 * m + 1.7076147010 * s), alpha);
  }
}

/// The names of CSS Color 4. csslib has a wrong value for aliceblue and does not know rebeccapurple.
const _names = {
  'aliceblue': 0xf0f8ff, 'antiquewhite': 0xfaebd7, 'aqua': 0x00ffff, 'aquamarine': 0x7fffd4, 'azure': 0xf0ffff, 'beige': 0xf5f5dc, //
  'bisque': 0xffe4c4, 'black': 0x000000, 'blanchedalmond': 0xffebcd, 'blue': 0x0000ff, 'blueviolet': 0x8a2be2, 'brown': 0xa52a2a, //
  'burlywood': 0xdeb887, 'cadetblue': 0x5f9ea0, 'chartreuse': 0x7fff00, 'chocolate': 0xd2691e, 'coral': 0xff7f50, 'cornflowerblue': 0x6495ed, //
  'cornsilk': 0xfff8dc, 'crimson': 0xdc143c, 'cyan': 0x00ffff, 'darkblue': 0x00008b, 'darkcyan': 0x008b8b, 'darkgoldenrod': 0xb8860b, //
  'darkgray': 0xa9a9a9, 'darkgreen': 0x006400, 'darkgrey': 0xa9a9a9, 'darkkhaki': 0xbdb76b, 'darkmagenta': 0x8b008b, 'darkolivegreen': 0x556b2f, //
  'darkorange': 0xff8c00, 'darkorchid': 0x9932cc, 'darkred': 0x8b0000, 'darksalmon': 0xe9967a, 'darkseagreen': 0x8fbc8f, 'darkslateblue': 0x483d8b, //
  'darkslategray': 0x2f4f4f, 'darkslategrey': 0x2f4f4f, 'darkturquoise': 0x00ced1, 'darkviolet': 0x9400d3, 'deeppink': 0xff1493, //
  'deepskyblue': 0x00bfff, 'dimgray': 0x696969, 'dimgrey': 0x696969, 'dodgerblue': 0x1e90ff, 'firebrick': 0xb22222, 'floralwhite': 0xfffaf0, //
  'forestgreen': 0x228b22, 'fuchsia': 0xff00ff, 'gainsboro': 0xdcdcdc, 'ghostwhite': 0xf8f8ff, 'gold': 0xffd700, 'goldenrod': 0xdaa520, //
  'gray': 0x808080, 'green': 0x008000, 'greenyellow': 0xadff2f, 'grey': 0x808080, 'honeydew': 0xf0fff0, 'hotpink': 0xff69b4, 'indianred': 0xcd5c5c, //
  'indigo': 0x4b0082, 'ivory': 0xfffff0, 'khaki': 0xf0e68c, 'lavender': 0xe6e6fa, 'lavenderblush': 0xfff0f5, 'lawngreen': 0x7cfc00, //
  'lemonchiffon': 0xfffacd, 'lightblue': 0xadd8e6, 'lightcoral': 0xf08080, 'lightcyan': 0xe0ffff, 'lightgoldenrodyellow': 0xfafad2, //
  'lightgray': 0xd3d3d3, 'lightgreen': 0x90ee90, 'lightgrey': 0xd3d3d3, 'lightpink': 0xffb6c1, 'lightsalmon': 0xffa07a, 'lightseagreen': 0x20b2aa, //
  'lightskyblue': 0x87cefa, 'lightslategray': 0x778899, 'lightslategrey': 0x778899, 'lightsteelblue': 0xb0c4de, 'lightyellow': 0xffffe0, //
  'lime': 0x00ff00, 'limegreen': 0x32cd32, 'linen': 0xfaf0e6, 'magenta': 0xff00ff, 'maroon': 0x800000, 'mediumaquamarine': 0x66cdaa, //
  'mediumblue': 0x0000cd, 'mediumorchid': 0xba55d3, 'mediumpurple': 0x9370db, 'mediumseagreen': 0x3cb371, 'mediumslateblue': 0x7b68ee, //
  'mediumspringgreen': 0x00fa9a, 'mediumturquoise': 0x48d1cc, 'mediumvioletred': 0xc71585, 'midnightblue': 0x191970, 'mintcream': 0xf5fffa, //
  'mistyrose': 0xffe4e1, 'moccasin': 0xffe4b5, 'navajowhite': 0xffdead, 'navy': 0x000080, 'oldlace': 0xfdf5e6, 'olive': 0x808000, //
  'olivedrab': 0x6b8e23, 'orange': 0xffa500, 'orangered': 0xff4500, 'orchid': 0xda70d6, 'palegoldenrod': 0xeee8aa, 'palegreen': 0x98fb98, //
  'paleturquoise': 0xafeeee, 'palevioletred': 0xdb7093, 'papayawhip': 0xffefd5, 'peachpuff': 0xffdab9, 'peru': 0xcd853f, 'pink': 0xffc0cb, //
  'plum': 0xdda0dd, 'powderblue': 0xb0e0e6, 'purple': 0x800080, 'rebeccapurple': 0x663399, 'red': 0xff0000, 'rosybrown': 0xbc8f8f, //
  'royalblue': 0x4169e1, 'saddlebrown': 0x8b4513, 'salmon': 0xfa8072, 'sandybrown': 0xf4a460, 'seagreen': 0x2e8b57, 'seashell': 0xfff5ee, //
  'sienna': 0xa0522d, 'silver': 0xc0c0c0, 'skyblue': 0x87ceeb, 'slateblue': 0x6a5acd, 'slategray': 0x708090, 'slategrey': 0x708090, 'snow': 0xfffafa, //
  'springgreen': 0x00ff7f, 'steelblue': 0x4682b4, 'tan': 0xd2b48c, 'teal': 0x008080, 'thistle': 0xd8bfd8, 'tomato': 0xff6347, 'turquoise': 0x40e0d0, //
  'violet': 0xee82ee, 'wheat': 0xf5deb3, 'white': 0xffffff, 'whitesmoke': 0xf5f5f5, 'yellow': 0xffff00, 'yellowgreen': 0x9acd32,
};
