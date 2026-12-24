// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

/// Longer ones are not read. An honest link has two IDs of at most 255 bytes
/// and a few servers.
const _maxLink = 2000;
const _maxServers = 5;

/// What takes no room, looks like nothing or turns the text around it.
final _odd = RegExp(
  r'[\s\p{Cc}\p{Cf}\p{Cs}\p{Co}\u034F\u115F\u1160\u17B4\u17B5\u2800\u3164'
  r'\uFFA0\uFE00-\uFE0F]',
  unicode: true,
);

/// All that a server may put into an ID: visible ASCII.
final _plain = RegExp(r'^[\x21-\x7E]+$');

/// Whether [id] can be the full ID of a person. Stricter than the SDK, which
/// accepts any character before the server.
bool isUserId(Object? id) =>
    id is String &&
    _plain.hasMatch(id) &&
    UserId(id).isValid &&
    UserId(id).localpart.isNotEmpty;

bool isChatId(Object? id) =>
    id is String && id.length > 1 && _plain.hasMatch(id) && RoomId(id).isValid;

/// Whether [address] can be an address such as `#garden:example.org`. Letters
/// of all scripts are allowed there.
bool isChatAddress(Object? address) =>
    address is String &&
    !address.contains(_odd) &&
    RoomAlias(address).isValid &&
    RoomAlias(address).localpart.isNotEmpty;

bool isServerName(String name) => UserId('@a:$name').isValid;

/// The address of a file on a Matrix server, or null if [url] cannot be one.
Uri? mediaAddress(Object? url) {
  final uri = url is String && url.length <= 500 ? Uri.tryParse(url) : null;
  return uri != null &&
          uri.isScheme('mxc') &&
          isServerName(uri.authority) &&
          // They would lead to another path of the user's own server.
          !uri.host.startsWith('.') &&
          !uri.host.contains('..') &&
          RegExp(r'^/[\w-]+$').hasMatch(uri.path) &&
          !uri.hasQuery &&
          !uri.hasFragment
      ? uri
      : null;
}

bool _isMessageId(String id) =>
    id.startsWith(r'$') &&
    id.length > 1 &&
    id.length <= 255 &&
    _plain.hasMatch(id);

const _web = 'https://matrix.to/#/';

/// See [ChatDirectory.readLink].
///
/// The SDK takes the link apart. It also reads much that is not a link, such
/// as one with a third part or with a message of a person, so the shape is
/// checked here first and every part afterwards.
ChatLink? readMatrixLink(String text) {
  final link = text.trim();
  if (link.length > _maxLink || link.contains(_odd)) return null;
  if (isUserId(link)) return PersonLink(link);
  if (isChatId(link) || isChatAddress(link)) return RoomLink(link);
  if (!_isWebLink(link) && !_isAppLink(link)) return null;
  final MatrixIdentifierStringExtensionResults? parts;
  try {
    parts = link.parseIdentifierIntoParts();
  } catch (_) {
    return null; // escapes that stand for nothing
  }
  if (parts == null) return null;
  final address = parts.primaryIdentifier;
  final messageId = parts.secondaryIdentifier;
  if (isUserId(address)) return messageId == null ? PersonLink(address) : null;
  if (!isChatId(address) && !isChatAddress(address) ||
      messageId != null && !_isMessageId(messageId) ||
      !parts.via.every(isServerName)) {
    return null;
  }
  return RoomLink(
    address,
    servers: [...parts.via.take(_maxServers)],
    messageId: messageId,
  );
}

bool _isWebLink(String link) {
  if (!link.toLowerCase().startsWith(_web)) return false;
  final path = link.substring(_web.length).split('?').first.split('/');
  return path.length <= 2 && !path.contains('');
}

bool _isAppLink(String link) {
  final uri = Uri.tryParse(link);
  if (uri == null ||
      !uri.isScheme('matrix') ||
      uri.hasAuthority ||
      uri.hasFragment ||
      uri.path.startsWith('/')) {
    return false;
  }
  final path = uri.path.split('/');
  return !path.contains('') &&
      switch (path) {
        ['u' || 'r' || 'roomid', _] || ['r' || 'roomid', _, 'e', _] => true,
        _ => false,
      };
}

/// See [ChatDirectory.writeLink].
Uri writeMatrixLink(ChatLink link, LinkForm form) {
  String escaped(String id) =>
      Uri.encodeComponent(id).replaceAll('%3A', ':').replaceAll('%40', '@');
  final (address, messageId, servers) = switch (link) {
    PersonLink(:final userId) => (userId, null, const <String>[]),
    RoomLink(:final address, :final messageId, :final servers) => (
      address,
      messageId,
      servers,
    ),
  };
  final query = servers.isEmpty
      ? ''
      : '?${[for (final s in servers) 'via=${escaped(s)}'].join('&')}';
  if (form == LinkForm.web) {
    return Uri.parse(
      [
        '$_web${escaped(address)}',
        if (messageId != null) '/${escaped(messageId)}',
        query,
      ].join(),
    );
  }
  final kind = switch (address[0]) {
    '@' => 'u',
    '#' => 'r',
    _ => 'roomid',
  };
  return Uri.parse(
    [
      'matrix:$kind/${escaped(address.substring(1))}',
      if (messageId != null) '/e/${escaped(messageId.substring(1))}',
      query,
    ].join(),
  );
}
