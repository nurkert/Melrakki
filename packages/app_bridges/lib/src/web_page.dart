// SPDX-License-Identifier: AGPL-3.0-or-later
import 'safe_pattern.dart';

/// Where a value of a web sign-in is taken from.
enum WebSource {
  cookie,

  /// All cookies of a request in one line.
  cookieHeader,
  header,
  storage,
  userAgent,

  /// A field of the body of a request.
  requestBody,

  /// The address that the page leads to in the end.
  redirectUrl,

  /// Something with a name that the app has to know. Unknown ones cannot be
  /// read.
  special,
}

/// One place in which a value can be found.
final class WebPlace {
  const WebPlace({
    required this.source,
    required this.key,
    this.domain,
    this.url,
  });

  final WebSource source;

  /// The name of the cookie, the header, the entry or the field.
  final String key;

  /// For a cookie: the domain it has to belong to.
  final String? domain;

  /// The address of the request it is taken from. See [WebPage.mayRead].
  final SafePattern? url;
}

/// One value that a bridge needs from the page of a service.
final class WebValue {
  const WebValue({
    required this.id,
    required this.places,
    this.pattern,
    this.isOptional = false,
  });

  /// The name under which the bridge expects the value.
  final String id;

  /// Any of them will do.
  final List<WebPlace> places;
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

  /// Whether a value may be taken from [place] at [address], which is that of
  /// the page or of the request. Has to be asked every time: the pattern of a
  /// place can fit addresses that do not belong to this sign-in.
  bool mayRead(WebPlace place, String address) {
    if (!allows(address)) return false;
    final domain = place.domain;
    return (domain == null || isWithin(secureHost(address)!, domain)) &&
        (place.url?.matches(address) ?? true);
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
