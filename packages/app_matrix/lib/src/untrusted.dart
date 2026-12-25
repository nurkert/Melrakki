// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:characters/characters.dart';
import 'package:matrix/matrix.dart';

/// Control characters, marks that turn the direction of the text around them,
/// and spaces without a width.
final _invisible = RegExp(
  '[\\u0000-\\u001F\\u007F-\\u009F\\u00AD\\u061C\\u180E\\u200B\\u200E\\u200F'
  '\\u2028-\\u202E\\u2060-\\u206F\\uFEFF]+',
);

/// More than a server may accept for one event.
const _maxText = 65536;

String cleanText(Object? text, [int max = _maxText]) =>
    text is String ? _cut(text, max) : '';

/// Several lines that somebody else wrote and that stand outside a message,
/// without characters that hide something. Null if nothing is left.
String? cleanLines(Object? text, int max) {
  final lines = cleanText(text, max)
      .replaceAll('\r\n', '\n')
      .split('\n')
      .map((line) => line.replaceAll(_invisible, ''))
      .join('\n')
      .trim();
  return lines.isEmpty ? null : lines;
}

String _cut(String text, int max) {
  if (text.length <= max) return text;
  final isInPair = text.codeUnitAt(max - 1) & 0xFC00 == 0xD800;
  return text.substring(0, isInPair ? max - 1 : max);
}

/// Without the quote that older apps put before an answer.
String withoutQuote(String text) {
  if (!text.startsWith('> <@') && !text.startsWith('> * <@')) return text;
  var start = 0;
  while (text.startsWith('>', start)) {
    final end = text.indexOf('\n', start);
    if (end < 0) return text;
    start = end + 1;
  }
  return text.startsWith('\n', start) ? text.substring(start + 1) : text;
}

/// Whether [id] can be the ID of an event on the server.
bool isEventId(Object? id) =>
    id is String && id.length > 1 && id.length <= 255 && id.startsWith(r'$');

/// What a message says about another one. Never encrypted: of an opened message
/// only what stood outside counts. New ones are stored without the other, but
/// an earlier version kept it.
Map<String, Object?>? _relationOf(MatrixEvent event) {
  final source = event is Event ? event.originalSource ?? event : event;
  return _relationIn(source.content);
}

Map<String, Object?>? _relationIn(Map<String, Object?> content) =>
    content.tryGetMap<String, Object?>('m.relates_to');

/// The message that [event] belongs to with a relation of [type].
String? relatedTo(MatrixEvent event, String type) {
  final relation = _relationOf(event);
  final id = relation?['event_id'];
  return relation?['rel_type'] == type && id is String && id.isNotEmpty
      ? id
      : null;
}

/// The event that [event] says something about, with any relation but a thread
/// or a plain answer. It stands in the same thread as that one.
String? aboutWhat(MatrixEvent event) {
  if (event.type == EventTypes.Redaction) return event.redacts;
  final relation = _relationOf(event);
  final type = relation?['rel_type'];
  final id = relation?['event_id'];
  return type is String &&
          type != RelationshipTypes.thread &&
          id is String &&
          id.isNotEmpty &&
          id.length <= 255 &&
          id != event.eventId
      ? id
      : null;
}

/// The first message of the thread that [event] says it is in. Null in the main
/// lane, where everything odd stands too. No chain is followed: the thread is
/// the one it names, whatever that message says about itself.
String? threadOf(MatrixEvent event) {
  final root = relatedTo(event, RelationshipTypes.thread);
  if (root == null || root == event.eventId || root.length > 255) return null;
  // Until it is sent, an own message can name another one that is not.
  final isOnlyHere = event is Event && !event.status.isSynced;
  return isEventId(root) || isOnlyHere ? root : null;
}

/// The message that [event] answers.
String? answeredBy(MatrixEvent event) {
  final relation = _relationOf(event);
  // Every message of a thread names the one before it, for older apps.
  if (relation?['is_falling_back'] == true) return null;
  final id = relation?.tryGetMap<String, Object?>('m.in_reply_to')?['event_id'];
  return id is String && id.isNotEmpty && id.length <= 255 ? id : null;
}

/// Makes symbols equal that look the same: apps disagree on whether the mark
/// for a colourful symbol belongs to it.
String sameSymbol(String symbol) => symbol.replaceAll('\uFE0F', '');

/// The symbol of a reaction, or null for one that cannot be shown. Some apps
/// and bridges allow short words.
String? symbolOf(Event event) {
  final key = _relationOf(event)?['key'];
  if (key is! String || key.length > 64) return null;
  return key.trim().isEmpty || key.contains(_invisible) ? null : key;
}

final _emoji = RegExp(
  // The analysis server does not know the first property; programs do.
  // ignore: valid_regexps
  r'\p{Extended_Pictographic}|\p{Regional_Indicator}|\u20E3',
  unicode: true,
);

/// Whether [symbol] is one emoji.
bool isSingleSymbol(String symbol) =>
    symbol.length <= 64 &&
    symbol.characters.length == 1 &&
    symbol.contains(_emoji);

/// Whether nothing but a reaction is in [body]. It is the only thing that goes
/// to an encrypted chat in plain text, as in every Matrix app.
bool isBareReaction(Map<String, Object?> body) {
  final relation = _relationIn(body);
  final key = relation?['key'];
  return body.length == 1 &&
      relation != null &&
      relation.length == 3 &&
      relation['rel_type'] == RelationshipTypes.reaction &&
      relation['event_id'] is String &&
      key is String &&
      isSingleSymbol(key);
}
