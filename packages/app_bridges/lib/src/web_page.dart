// SPDX-License-Identifier: AGPL-3.0-or-later
import 'safe_pattern.dart';

/// Where a value of a web sign-in is taken from.
enum WebSource { cookie, cookieHeader, header, storage, userAgent }

/// One value that a bridge needs from the page of a service.
final class WebValue {
  const WebValue({
    required this.id,
    required this.source,
    required this.key,
    this.domain,
    this.url,
    this.pattern,
    this.isOptional = false,
  });

  /// The name under which the bridge expects the value.
  final String id;
  final WebSource source;

  /// The name of the cookie, the header or the entry in the storage.
  final String key;

  /// For a cookie: the domain it has to belong to.
  final String? domain;

  /// For a header: the address of the request it is taken from.
  final SafePattern? url;
  final SafePattern? pattern;
  final bool isOptional;

  /// Whether the bridge can work with [value].
  bool accepts(String value) =>
      value.isNotEmpty && (pattern?.matches(value) ?? true);
}

/// The page of a service on which somebody signs in, and all it may lead to.
final class WebPage {
  const WebPage({
    required this.start,
    required this.domains,
    required this.values,
    this.finishedAt,
    this.asDesktop = false,
  });

  final Uri start;

  /// Only pages on these domains and below them may open.
  final Set<String> domains;
  final List<WebValue> values;
  final SafePattern? finishedAt;

  /// Whether the service shows the page only to a browser on a computer.
  final bool asDesktop;

  /// Whether [address] may open in the window of this sign-in.
  bool allows(String address) {
    final host = secureHost(address);
    return host != null && domains.any((domain) => isWithin(host, domain));
  }

  /// Whether [address] shows that the sign-in is over.
  bool isFinishedAt(String address) =>
      allows(address) && (finishedAt?.matches(address) ?? false);
}

/// Strict on purpose: no user name, port, backslash, space or other alphabet,
/// so that no two programs can read a different host out of the address.
final _address = RegExp(r'^https://([a-z0-9.-]+)(?:[/?#][!-\[\]-~]*)?$');
final _domain = RegExp(
  r'^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]{0,61}[a-z0-9]$',
);

bool isDomain(String text) => text.length <= 253 && _domain.hasMatch(text);

bool isWithin(String host, String domain) =>
    host == domain || host.endsWith('.$domain');

/// The host of an encrypted address. Null for everything unusual.
String? secureHost(String address) {
  if (address.length > 2048) return null;
  final host = _address.firstMatch(address)?[1];
  return host != null && isDomain(host) ? host : null;
}
