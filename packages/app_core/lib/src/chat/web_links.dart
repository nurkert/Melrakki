// SPDX-License-Identifier: AGPL-3.0-or-later

/// A web address or a Matrix link in a text, from its first character to the one after the
/// last.
typedef FoundLink = ({int start, int end, Uri address});

final _link = RegExp(
  // Characters that hide something or turn the direction end an address.
  '\\b(?:https?://|matrix:(?:u|r|roomid)/)[^\\s<>"\\u0000-\\u001F\\u007F-\\u009F\\u00AD\\u061C\\u180E'
  '\\u200B-\\u200F\\u2028-\\u202E\\u2060-\\u206F\\uFEFF]+',
  caseSensitive: false,
);

/// Longer texts are no place to look for links.
const _most = 20;

/// The addresses in [text] as they are written there. Only complete ones of
/// the web and those that this app opens itself: nothing is guessed, and no
/// other program can be started.
List<FoundLink> linksIn(String text) => [
  for (final match in _link.allMatches(text).take(_most))
    if (_trimmed(match[0]!) case final written)
      if (Uri.tryParse(written) case final address?
          when address.host != '' || address.isScheme('matrix'))
        (
          start: match.start,
          end: match.start + written.length,
          address: address,
        ),
];

/// Without the punctuation of the sentence around it.
String _trimmed(String address) {
  // Counted once: somebody can send ten thousand brackets.
  final counts = {
    for (final bracket in const ['(', ')', '[', ']'])
      bracket: bracket.allMatches(address).length,
  };
  var end = address.length;
  while (end > 0) {
    final last = address[end - 1];
    final opens = switch (last) {
      ')' => '(',
      ']' => '[',
      _ => null,
    };
    final isAround = opens == null
        ? '.,;:!?\'*»”’…'.contains(last)
        : counts[opens]! < counts[last]!;
    if (!isAround) break;
    if (opens != null) counts[last] = counts[last]! - 1;
    end--;
  }
  return address.substring(0, end);
}
