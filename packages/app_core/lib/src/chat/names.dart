// SPDX-License-Identifier: AGPL-3.0-or-later

/// Half of a pair. A text with one cannot be drawn.
final _broken = RegExp(
  '[\\uD800-\\uDBFF](?![\\uDC00-\\uDFFF])|(?<![\\uD800-\\uDBFF])[\\uDC00-\\uDFFF]',
);

/// Control characters and line breaks.
final _breaks = RegExp('[\\u0000-\\u001F\\u007F-\\u009F\\u2028\\u2029\\s]+');

/// Marks that turn the direction of the text around them, and characters that
/// take no room. The two joiners stay: emoji and some scripts need them.
final _hidden = RegExp(
  '[\\u00AD\\u061C\\u180E\\u200B\\u200E\\u200F\\u202A-\\u202E'
  '\\u2060-\\u206F\\uFEFF\\uFFF9-\\uFFFB]',
);

/// Characters that count as letters but show nothing.
final _blank = RegExp(
  '[\\s\\u200C\\u200D\\u034F\\u115F\\u1160\\u17B4\\u17B5\\u2800\\u3164\\uFFA0'
  '\\uFE00-\\uFE0F]',
);

/// A name that somebody else chose, on one line and without characters that
/// hide something. Empty if nothing of it could be seen. No honest name is
/// longer than [longest]; an ID can be.
String cleanName(String name, {int longest = 100}) {
  // Cut before the search as well; a server may send very long ones.
  final short = name.length > 1000 ? name.substring(0, 1000) : name;
  final line = short
      .replaceAll(_broken, '')
      .replaceAll(_hidden, '')
      .replaceAll(_breaks, ' ')
      .trim();
  if (line.replaceAll(_blank, '').isEmpty) return '';
  return line.runes.length <= longest
      ? line
      : '${String.fromCharCodes(line.runes.take(longest)).trimRight()}…';
}

/// Equal for names that nobody could tell apart by invisible characters,
/// spaces or capitals. Letters that only look alike are not found.
String comparableName(String name) =>
    cleanName(name).replaceAll(_blank, '').toLowerCase();
