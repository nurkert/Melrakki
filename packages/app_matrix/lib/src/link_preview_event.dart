// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'attachment_event.dart';
import 'links.dart';

/// Where the previews of a message stand, by the proposal MSC4095. The second
/// name is the one that other apps and bridges know so far.
const previewNames = ['m.url_previews', 'com.beeper.linkpreviews'];

/// More are not looked at: only one is shown.
const _maxEntries = 5;

/// Longer addresses have no preview.
const _maxAddress = 2048;

/// The site can be read as it is: letters, digits and hyphens. Dart writes
/// every other one with escapes, and an address of numbers says nothing.
final _site = RegExp(
  r'^(?=.{1,253}$)(?:[a-z0-9_](?:[a-z0-9_-]{0,61}[a-z0-9_])?\.)+'
  r'[a-z](?:[a-z0-9-]{0,61}[a-z0-9])$',
);

/// Words that are nothing but the address of a site. Below the true one they
/// could be taken for it.
final _addressLike = RegExp(
  // Some signs look like a full stop, and a few count as one in an address.
  r'^[^\p{L}\p{N}]*\S*[^\s.\u2024\u3002\uFE52\uFF0E\uFF61]'
  r'[.\u2024\u3002\uFE52\uFF0E\uFF61][\p{L}\p{M}][\p{L}\p{M}\p{N}-]+'
  r'[.\u2024\u3002\uFE52\uFF0E\uFF61]?(?:[:/?#\\]\S*)?[^\p{L}\p{N}]*$',
  caseSensitive: false,
  unicode: true,
);

/// A preview with the parts of the message that it was made of.
typedef FoundPreview = ({
  LinkPreview preview,

  /// As it came, in the form of a message with a picture.
  Map<String, Object?>? picture,

  /// As it goes out again with an edit, under each of the [previewNames].
  List<Map<String, Object?>> entries,
});

/// The preview for the first link in [text] that has one in the [content] of
/// the message. Nobody is asked for anything that is missing.
FoundPreview? linkPreviewIn(
  Map<String, Object?> content,
  String text, {
  required String source,
  required bool isChatEncrypted,
}) {
  final given = previewNames
      .map((name) => content[name])
      .whereType<List<Object?>>()
      .firstOrNull;
  if (given == null || given.isEmpty) return null;
  final entries = [
    for (final entry in given.take(_maxEntries))
      if (entry is Map<String, Object?>)
        if (entry['matrix:matched_url'] ?? entry['matched_url']
            case final String address when address.length <= _maxAddress)
          (address, entry),
  ];
  if (entries.isEmpty) return null;
  for (final (:start, :end, :address) in linksIn(text)) {
    if (end - start > _maxAddress || !_canBeShown(address)) continue;
    final written = text.substring(start, end);
    for (final (matched, entry) in [...entries]) {
      if (matched != written && _same(matched) != _same('$address')) continue;
      final found = _read(
        entry,
        address,
        written,
        source: source,
        isChatEncrypted: isChatEncrypted,
      );
      if (found != null) return found;
      // Nor for the same link again: a message can repeat one many times.
      entries.removeWhere((other) => identical(other.$2, entry));
    }
  }
  return null;
}

String? _same(String address) {
  final uri = Uri.tryParse(address);
  if (uri == null || !uri.hasAuthority) return null;
  return '${uri.path.isEmpty ? uri.replace(path: '/') : uri}';
}

bool _canBeShown(Uri link) =>
    (link.isScheme('https') || link.isScheme('http')) &&
    link.userInfo.isEmpty &&
    link.port != 0 &&
    _site.hasMatch(link.host) &&
    // This app opens it itself, and knows more about it.
    readMatrixLink('$link') == null;

String _words(Object? text, int longest) {
  final words = text is String ? cleanName(text, longest: longest) : '';
  return _addressLike.hasMatch(words) ? '' : words;
}

FoundPreview? _read(
  Map<String, Object?> entry,
  Uri link,
  String written, {
  required String source,
  required bool isChatEncrypted,
}) {
  final title = _words(entry['og:title'], LinkPreview.longestTitle);
  final description = _words(
    entry['og:description'],
    LinkPreview.longestDescription,
  );
  if (title.isEmpty && description.isEmpty) return null;
  final picture = _pictureIn(entry, isChatEncrypted: isChatEncrypted);
  final shown = picture == null
      ? null
      : attachmentIn(picture, isChatEncrypted: isChatEncrypted);
  final hasPicture = shown?.kind == AttachmentKind.picture;
  return (
    preview: LinkPreview(
      link: link,
      source: source,
      title: title,
      description: description == title ? '' : description,
      picture: hasPicture ? shown : null,
    ),
    picture: hasPicture ? picture : null,
    entries: _entriesFor(
      written,
      title: title,
      description: description,
      picture: hasPicture ? picture : null,
    ),
  );
}

/// Every app and bridge has its own name for an encrypted picture.
const _encryptedNames = [
  'matrix:image:encrypted',
  'matrix:image:encryption',
  'beeper:image:encryption',
];

/// The picture in the form of a message with one, so that the same rules read
/// it. In an encrypted chat a picture that is not encrypted does not count.
Map<String, Object?>? _pictureIn(
  Map<String, Object?> entry, {
  required bool isChatEncrypted,
}) {
  final file = _encryptedNames
      .map((name) => entry[name])
      .whereType<Map<String, Object?>>()
      .firstOrNull;
  final content = {
    'msgtype': MessageTypes.Image,
    if (file != null)
      'file': file
    else if (!isChatEncrypted)
      'url': entry['og:image'],
    'info': {
      'mimetype': entry['og:image:type'],
      'size': _number(entry['matrix:image:size']),
      'w': _number(entry['og:image:width']),
      'h': _number(entry['og:image:height']),
    },
  };
  return linkPictureOf(content) == null ? null : content;
}

/// Where the picture is that [linkPreviewIn] found. A server can make a small
/// version of one that is not encrypted.
RemotePart? linkPictureOf(Map<String, Object?> picture) =>
    remotePart(picture, AttachmentPart.preview) ??
    remotePart(picture, AttachmentPart.full);

/// Bridges allow numbers as texts. Only whole ones: an edit sends them again,
/// and no server takes another one.
int? _number(Object? value) => switch (value) {
  final int number when number >= 0 && number <= 1 << 50 => number,
  final double number when number >= 0 && number <= 1 << 50 => number.round(),
  final String text when text.length <= 12 => _number(num.tryParse(text)),
  _ => null,
};

/// Only what was looked at here, each time with the names that belong to the
/// name of the list.
List<Map<String, Object?>> _entriesFor(
  String written, {
  required String title,
  required String description,
  required Map<String, Object?>? picture,
}) {
  final info = picture?['info'] as Map<String, Object?>?;
  Map<String, Object?> entry(String address, String encrypted) => {
    address: written,
    if (title.isNotEmpty) 'og:title': title,
    if (description.isNotEmpty) 'og:description': description,
    'og:image': ?picture?['url'],
    encrypted: ?picture?['file'],
    'og:image:type': ?info?['mimetype'],
    'matrix:image:size': ?info?['size'],
    'og:image:width': ?info?['w'],
    'og:image:height': ?info?['h'],
  };
  return [
    entry('matrix:matched_url', 'matrix:image:encrypted'),
    entry('matched_url', 'beeper:image:encryption'),
  ];
}

/// A part of an event without any preview, also of an edit somewhere in it. No
/// honest one lies deeper than [levels], and endless ones must not end this app.
Map<String, Object?> withoutPreviews(
  Map<String, Object?> part, {
  int levels = 10,
}) => {
  for (final MapEntry(:key, :value) in part.entries)
    if (!previewNames.contains(key))
      key: value is Map<String, Object?> && levels > 0
          ? withoutPreviews(value, levels: levels - 1)
          : value,
};

/// What an edited message says about its links: the preview it had, if [text]
/// still has its link. Otherwise nothing, see [withPreviewChoice].
Map<String, Object?> keptPreview(FoundPreview? before, String text) =>
    before != null &&
        linksIn(text).any((link) => link.address == before.preview.link)
    ? {
        for (final (i, name) in previewNames.indexed) name: [before.entries[i]],
      }
    : const {};

const _withWords = {
  MessageTypes.Text,
  MessageTypes.Notice,
  MessageTypes.Emote,
  MessageTypes.Location,
};

/// What any app could take for a link, also without the beginning of one. An
/// empty list too many does no harm.
final _linkLike = RegExp(
  r'://|[^\s.\u3002\uFF0E\uFF61][.\u3002\uFF0E\uFF61][^\s.\u3002\uFF0E\uFF61\d]'
  r'|\b(?:mailto|matrix):',
  caseSensitive: false,
);

/// What a message says besides [words] that hold a link: that there is no
/// preview. Nothing without a link.
Map<String, Object?> noPreviewsFor(String words) => {
  if (words.contains(_linkLike))
    for (final name in previewNames) name: const <Object?>[],
};

/// The [content] of a new message as it leaves this device. One with a link
/// and without a preview says that there is none. Otherwise the servers and
/// bridges of others would fetch the page: they would tell it that somebody
/// has written about it.
///
/// The proposal has the first of the [previewNames] for that; Element and the
/// bridges listen only to the second.
Map<String, Object?> withPreviewChoice(Map<String, Object?> content) {
  final edited = content['m.new_content'];
  final isFile = hasAttachment(content);
  final words = isFile
      ? captionIn(content)
      : _withWords.contains(content['msgtype'])
      ? content['body']
      : null;
  final needsChoice =
      words is String &&
      words.contains(_linkLike) &&
      !previewNames.any(content.containsKey);
  if (!needsChoice && edited is! Map<String, Object?>) return content;
  return {
    ...content,
    if (needsChoice)
      for (final name in previewNames) name: const <Object?>[],
    if (edited is Map<String, Object?>)
      'm.new_content': withPreviewChoice(edited),
  };
}
