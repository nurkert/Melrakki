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

/// Invisible copies of the ASCII characters. Only a few flags are made of them.
final _tags = RegExp(
  r'(\u{1F3F4}[\u{E0030}-\u{E0039}\u{E0061}-\u{E007A}]{4,6}\u{E007F})'
  r'|[\u{E0000}-\u{E007F}]',
  unicode: true,
);

/// Characters that show nothing, some of which count as letters. The first
/// range has the choice between two forms of a letter, as in Japanese names.
final _blank = RegExp(
  r'[\u{E0000}-\u{E0FFF}\u{1D173}-\u{1D17A}\s\u00AD\u034F\u061C\u115F\u1160'
  r'\u17B4\u17B5\u180B-\u180F\u200B-\u200F\u202A-\u202E\u2060-\u206F\u2800'
  r'\u3164\uFE00-\uFE0F\uFEFF\uFFA0\uFFF0-\uFFFB]',
  unicode: true,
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
      .replaceAllMapped(_tags, (match) => match[1] ?? '')
      .replaceAll(_breaks, ' ')
      .trim();
  if (line.replaceAll(_blank, '').isEmpty) return '';
  return line.runes.length <= longest
      ? line
      : '${String.fromCharCodes(line.runes.take(longest)).trimRight()}…';
}

final _notInFileNames = RegExp('[<>:"|?*]');

/// Blank characters that take room, with every other blank one after them.
final _gap = RegExp(
  '[\\s\\u115F\\u1160\\u2800\\u3164\\uFFA0](?:${_blank.pattern})*',
  unicode: true,
);

/// Emoji need two that take no room in a row, and no script more.
final _hiddenRun = RegExp(
  '(?:(?![\\u{E0000}-\\u{E007F}])${_blank.pattern}){3,}',
  unicode: true,
);
final _gapBeforeExtension = RegExp(r' (?=\.[^. ]+$)');

/// A file name that somebody else chose, as [cleanName] and without a path.
/// What is too long is cut in the middle, and no gap stands before the
/// extension, so that it stays visible.
String cleanFileName(String name) {
  // Cut before the search as well, at the front: the end says what it is.
  final end = name.length > 1000 ? name.substring(name.length - 1000) : name;
  final last = end.substring(end.lastIndexOf(RegExp(r'[/\\]')) + 1);
  final clean = cleanName(last.replaceAll(_notInFileNames, '_'), longest: 1000)
      .replaceAll(_gap, ' ')
      .replaceAll(_hiddenRun, '')
      .replaceFirst(_gapBeforeExtension, '')
      .replaceFirst(RegExp(r'^[. ]+'), '')
      .replaceFirst(RegExp(r'[. ]+$'), '');
  final runes = clean.runes.toList();
  if (runes.length <= 100) return clean;
  return '${String.fromCharCodes(runes.take(79))}…'
      '${String.fromCharCodes(runes.skip(runes.length - 20))}';
}

/// Equal for names that nobody could tell apart by invisible characters,
/// spaces or capitals. Letters that only look alike are not found.
String comparableName(String name) =>
    cleanName(name).replaceAll(_blank, '').toLowerCase();

/// The form of a Matrix ID, also with the wide and small copies of its signs.
/// A time such as @12:30 is none: a server has a letter, a dot or brackets.
final _idLike = RegExp(
  r'[@\uFF20\uFE6B]\S*[:\uFF1A\uFE55\uFE13\uA789\u2236\u02D0]'
  r'\S*(?:\p{L}|\[|\.\p{N})',
  unicode: true,
);

/// What may follow an ID without being a part of it.
const _afterId = r'(?![\p{L}\p{N}.:_=/+-])';

/// Whether [name] looks like the Matrix ID of a person. An honest one is at
/// most the own ID, [userId]; everybody else shows the address of somebody
/// they are not.
bool posesAsId(String name, {String? userId}) {
  final clean = cleanName(name, longest: 1000);
  if (userId == null || userId.isEmpty) return _idLike.hasMatch(clean);
  final own = RegExp(RegExp.escape(userId) + _afterId, unicode: true);
  return _idLike.hasMatch(clean.replaceAll(own, ''));
}

/// [name] as it may stand for [userId]: see [cleanName], and empty if it poses
/// as the ID of somebody else.
String cleanPersonName(String name, String? userId) =>
    posesAsId(name, userId: userId) ? '' : cleanName(name);
