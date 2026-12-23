// SPDX-License-Identifier: AGPL-3.0-or-later
import 'blocks.dart';

const _schemes = {'https', 'http', 'mailto', 'tel', 'matrix'};
final _controls = RegExp(r'[\x00-\x20\x7f-\x9f]');
final _hostInText = RegExp(r'(?:https?://)?((?:[\w-]+\.)+[a-z]{2,})(?=[/:?#\s]|$)', caseSensitive: false, unicode: true);

/// The link, or null if it is of a kind that is never opened.
Link? parseLink(String? href, String text) {
  if (href == null || href.length > 8192) return null;
  // Browsers ignore these characters, so "java\nscript:" is a script for them.
  final uri = Uri.tryParse(href.trim().replaceAll(_controls, ''));
  if (uri == null || !_schemes.contains(uri.scheme)) return null;
  if (uri.scheme == 'mailto') return Link(_plainMailto(uri), const {});
  if (uri.scheme != 'http' && uri.scheme != 'https') return Link(uri, const {});
  if (uri.host.isEmpty) return null;
  final named = _hostInText.firstMatch(text.trim())?.group(1)?.toLowerCase();
  return Link(uri, {
    if (uri.userInfo.isNotEmpty) LinkWarning.containsUserInfo,
    if (uri.host.contains('%') || uri.host.contains('xn--') || uri.host.runes.any((r) => r > 0x7f))
      LinkWarning.internationalHost,
    if (named != null && _bare(named) != _bare(uri.host)) LinkWarning.textNamesOtherHost,
  });
}

String _bare(String host) => host.startsWith('www.') ? host.substring(4) : host;

/// Keeps address, subject and body; "attach" and other fields are dropped.
Uri _plainMailto(Uri uri) {
  final fields = {
    for (final name in const ['subject', 'body'])
      if (uri.queryParameters[name] case final value?) name: value,
  };
  final query = fields.entries.map((e) => '${e.key}=${Uri.encodeComponent(e.value)}').join('&');
  return Uri(scheme: 'mailto', path: uri.path, query: query.isEmpty ? null : query);
}
