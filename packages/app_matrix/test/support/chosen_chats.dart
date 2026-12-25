// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:http/http.dart' hide Client;
import 'package:http/http.dart' as http show Client;
import 'package:matrix/matrix.dart';

/// The kinds of account data that a device with chosen chats may have.
const keptAccountData = [
  'm.direct',
  'm.push_rules',
  'm.ignored_user_list',
  'm.media_preview_config',
];

/// Asks the server only for [chats]. For the first request of a device it also
/// asks for one message of each only, as our usual filter does.
///
/// Without [loadsMembersLate] the answer has all members of these chats. With
/// it the server also tells who is in the other ones.
Filter chosenFilter(
  Iterable<String> chats, {
  bool isFirst = false,
  bool loadsMembersLate = false,
}) => Filter(
  presence: EventFilter(notTypes: ['*']),
  accountData: EventFilter(types: keptAccountData),
  room: RoomFilter(
    rooms: [for (final id in chats) RoomId(id)],
    state: StateFilter(lazyLoadMembers: loadsMembersLate),
    timeline: StateFilter(
      lazyLoadMembers: loadsMembersLate,
      limit: isFirst ? 1 : null,
    ),
  ),
);

/// Where an answer of the server names one of [marks]: the names of the marks
/// by place. IDs in a place are written as `*`.
Map<String, Set<String>> placesOf(Object? json, Map<String, String> marks) {
  final found = <String, Set<String>>{};
  void look(String text, String place) {
    marks.forEach((name, mark) {
      if (text.contains(mark)) (found[place] ??= {}).add(name);
    });
  }

  void walk(Object? value, String place) {
    if (value is Map<String, Object?>) {
      value.forEach((key, inner) {
        final isId = RegExp(r'^[!@$]').hasMatch(key);
        look(key, '$place/*');
        walk(inner, '$place/${isId ? '*' : key}');
      });
    } else if (value is List) {
      for (final inner in value) {
        walk(inner, place);
      }
    } else if (value is String) {
      look(value, place);
    }
  }

  walk(json, '');
  return found;
}

/// The line of an app that asks for everything: on the way out its filter is
/// limited to [chats]. Keeps the answers of the server as they came.
final class ChosenLine extends BaseClient {
  ChosenLine(this.chats, {this.loadsMembersLate = false});

  final _real = http.Client();

  Set<String> chats;
  final bool loadsMembersLate;

  /// Answers to a sync: whether it was a first one, and the text.
  final answers = <({bool isFirst, String body})>[];

  Set<String>? _asking;

  /// Whether the sync that is running asks for all of [chats].
  bool isAsking(Set<String> chats) => _asking?.containsAll(chats) ?? false;

  /// Paths of all other requests, without IDs.
  final asked = <String>[];

  @override
  Future<StreamedResponse> send(BaseRequest request) async {
    final url = request.url;
    if (!url.path.endsWith('/v3/sync') ||
        (url.queryParameters['filter']?.contains('"rooms"') ?? false)) {
      asked.add('${request.method} ${Uri.decodeComponent(url.path)}');
      return _real.send(request);
    }
    final isFirst = !url.queryParameters.containsKey('since');
    final filter = chosenFilter(
      chats,
      isFirst: isFirst,
      loadsMembersLate: loadsMembersLate,
    );
    _asking = {...chats};
    final limited = Request(
      request.method,
      url.replace(
        queryParameters: {
          ...url.queryParameters,
          'filter': jsonEncode(filter.toJson()),
        },
      ),
    )..headers.addAll(request.headers);
    final response = await _real.send(limited);
    final bytes = await response.stream.toBytes();
    answers.add((isFirst: isFirst, body: utf8.decode(bytes)));
    return StreamedResponse(
      ByteStream.fromBytes(bytes),
      response.statusCode,
      headers: response.headers,
      request: request,
    );
  }

  @override
  void close() {}
}
