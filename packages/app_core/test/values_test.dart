// SPDX-License-Identifier: AGPL-3.0-or-later
// Equal ones must not be the same object.
// ignore_for_file: prefer_const_constructors
import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

/// A timeline reports only what differs, so nothing that shows may be left out
/// of a comparison. Each list starts with a value and goes on with others that
/// differ from it in one point.
void main() {
  final time = DateTime.utc(2026);
  final later = DateTime.utc(2027);
  Person ben([String name = 'Ben']) => Person('@ben:example.org', name);
  Message message({
    String id = 'a',
    String? key,
    String senderId = '@ben:example.org',
    String senderName = 'Ben',
    DateTime? at,
    MessageContent content = const TextContent('x'),
    Protection protection = Protection.confirmed,
    Delivery? delivery,
    MessageReference? replyTo,
    MessageEdit? edit,
    bool mentionsMe = false,
    List<Reaction>? reactions,
    List<ReadReceipt>? readBy,
    List<PendingChange>? pending,
    bool isNameShared = false,
  }) => Message(
    id: id,
    key: key,
    senderId: senderId,
    senderName: senderName,
    isNameShared: isNameShared,
    time: at ?? time,
    content: content,
    protection: protection,
    delivery: delivery,
    replyTo: replyTo,
    edit: edit,
    mentionsMe: mentionsMe,
    reactions: reactions ?? [],
    readBy: readBy ?? [],
    pending: pending ?? [],
  );
  PendingChange change({
    String id = 'c',
    ChangeKind kind = ChangeKind.edit,
    Delivery delivery = Delivery.sending,
    String? text,
  }) => PendingChange(id: id, kind: kind, delivery: delivery, text: text);

  final cases = <String, List<Object> Function()>{
    'Message': () => [
      message(),
      message(id: 'b', key: 'a'),
      message(key: 'b'),
      message(senderId: '@other:example.org'),
      message(senderName: 'Other'),
      message(isNameShared: true),
      message(at: later),
      message(content: const TextContent('y')),
      message(protection: Protection.none),
      message(delivery: Delivery.sent),
      message(replyTo: MessageReference('q', ReferenceState.missing)),
      message(edit: MessageEdit(later)),
      message(mentionsMe: true),
      message(
        reactions: [
          Reaction('👍', [ben()], isMine: false),
        ],
      ),
      message(readBy: [ReadReceipt(ben(), time)]),
      message(pending: [change()]),
    ],
    'RedactedContent': () => [
      RedactedContent(byId: 'a', byName: 'A', reason: 'x'),
      RedactedContent(byId: 'b', byName: 'A', reason: 'x'),
      RedactedContent(byId: 'a', byName: 'B', reason: 'x'),
      RedactedContent(byId: 'a', byName: 'A', reason: 'y'),
    ],
    'Reaction': () => [
      Reaction('👍', [ben()], isMine: false),
      Reaction('🎉', [ben()], isMine: false),
      Reaction('👍', [ben('Other')], isMine: false),
      Reaction('👍', [ben()], isMine: true),
    ],
    'ReadReceipt': () => [
      ReadReceipt(ben(), time),
      ReadReceipt(ben('Other'), time),
      ReadReceipt(ben(), later),
    ],
    'MessageEdit': () => [
      MessageEdit(time),
      MessageEdit(later),
      MessageEdit(time, hidesNewer: true),
    ],
    'PendingChange': () => [
      change(),
      change(id: 'd'),
      change(kind: ChangeKind.pin),
      change(delivery: Delivery.failed),
      change(text: 'x'),
    ],
    'MessageReference': () => [
      MessageReference('a', ReferenceState.found, message()),
      MessageReference('b', ReferenceState.found, message()),
      MessageReference('a', ReferenceState.missing, message()),
      MessageReference('a', ReferenceState.found, message(id: 'b')),
    ],
    'Pin': () => [
      Pin(MessageReference('a', ReferenceState.missing)),
      Pin(MessageReference('b', ReferenceState.missing)),
      Pin(MessageReference('a', ReferenceState.missing), pending: change()),
    ],
    'RecipientIssue': () => [
      RecipientIssue('a', RecipientProblem.noKeys),
      RecipientIssue('b', RecipientProblem.noKeys),
      RecipientIssue('a', RecipientProblem.unconfirmedDevices),
      RecipientIssue('a', RecipientProblem.noKeys, identity: 'x'),
      RecipientIssue('a', RecipientProblem.noKeys, name: 'A'),
    ],
    'ChatRights': () => [
      ChatRights(),
      ChatRights(canSend: true),
      ChatRights(canReact: true),
      ChatRights(canDeleteOwn: true),
      ChatRights(canDeleteOthers: true),
      ChatRights(canPin: true),
    ],
    'Draft': () => [
      Draft('x'),
      Draft('y'),
      Draft('x', replyTo: 'a'),
      Draft('x', editOf: 'a'),
      Draft('x', threadId: 'a'),
      Draft('x', editOf: 'a', behind: Draft('y')),
    ],
    'MessageChange': () => [
      MessagesInserted(1, 2),
      MessagesInserted(2, 2),
      MessagesInserted(1, 3),
      MessagesRemoved(1, 2),
      MessagesRemoved(2, 2),
      MessagesRemoved(1, 3),
      MessageUpdated(1),
      MessageUpdated(2),
    ],
  };
  cases.forEach((name, values) {
    test('$name is equal only when nothing differs', () {
      final some = values();
      final same = values();
      for (var i = 0; i < some.length; i++) {
        for (var j = 0; j < some.length; j++) {
          expect(some[i] == same[j], i == j, reason: '$i and $j');
        }
        expect(some[i].hashCode, same[i].hashCode);
      }
    });
  });

  test('a name is one line of visible characters', () {
    expect(cleanName('\u202EBen\u202C\u200B\n\n B.\u0000'), 'Ben B.');
    expect(cleanName('\uD83D'), isEmpty);
    expect(cleanName('\u200D\u3164 '), isEmpty);
    expect(cleanName('👨‍👩‍👧'), '👨‍👩‍👧');
    expect(cleanName('x' * 5000), hasLength(101));
    // Letters that nobody can see, alone or behind a name.
    const letter = '\u{E0061}';
    expect(cleanName(letter), isEmpty);
    expect(cleanName('\u{E0100}\u{1D173}\uFFF0'), isEmpty);
    expect(cleanName('Ben$letter'), 'Ben');
    expect(comparableName('Ben$letter\u{E0100}'), comparableName('ben'));
    // Those that make a flag, or choose the form of a letter, are seen.
    const flag =
        '\u{1F3F4}\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}';
    expect(cleanName('Ben $flag$letter'), 'Ben $flag');
    expect(cleanName('葛\u{E0100}城'), '葛\u{E0100}城');
    expect(comparableName('B e\u200Dn'), comparableName('ben'));
  });
}
