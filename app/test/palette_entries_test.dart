// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/src/commands/palette_entries.dart';
import 'package:app/src/search/hit_text.dart';
import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const chats = <PaletteChat>[
    (id: 'mira', name: 'Mira', members: []),
    (id: 'harz', name: 'Hütte im Harz', members: ['Mira', 'Lena Ott']),
    (id: 'work', name: 'Werkstatt', members: ['Ben']),
  ];
  const commands = <PaletteCommand>[
    (action: AppAction.muteChat, name: 'Stumm schalten', group: 'Unterhaltung'),
    (
      action: AppAction.newConversation,
      name: 'Neue Unterhaltung',
      group: 'Navigation',
    ),
    (action: AppAction.lock, name: 'Sperren', group: 'App'),
    (action: AppAction.reply, name: 'Antworten', group: 'Nachricht'),
  ];
  List<String> found(
    String text, {
    List<String> recentChats = const [],
    List<AppAction> recentCommands = const [],
    String? openChatId,
  }) => [
    for (final target in paletteEntries(
      text,
      chats: chats,
      commands: commands,
      recentChats: recentChats,
      recentCommands: recentCommands,
      openChatId: openChatId,
    ))
      switch (target) {
        ChatTarget(:final chatId, :final through) =>
          through == null ? chatId : '$chatId/$through',
        CommandTarget(:final action) => action.name,
        MessagesTarget() => 'messages',
        PeopleTarget() => 'people',
      },
  ];
  const ways = ['messages', 'people'];

  test('a better match comes first', () {
    const text = 'neu';
    final names = {
      'Neu': 100,
      'Neue Unterhaltung': 80,
      'Alles Neue': 60,
      'Nicht einfach umkehren': 40,
      'Erneut senden': 0,
    };
    for (final MapEntry(:key, :value) in names.entries) {
      expect(scoreOf(text, SearchText.fold(key)), value, reason: key);
    }
    expect(scoreOf('neut', SearchText.fold('Erneut senden')), 30);
  });

  for (final (text, expected) in [
    ('mira', ['mira', 'harz/Mira']),
    ('MÍRA', ['mira', 'harz/Mira']),
    ('hutte', ['harz']),
    ('harz mira', ['harz']),
    ('lena', ['harz/Lena Ott']),
    ('nu', ['newConversation']),
    ('unterh', ['newConversation', 'muteChat']),
    ('sperren', ['lock']),
    ('zebra', <String>[]),
  ]) {
    test('"$text" finds $expected', () {
      expect(found(text), [...expected, ...ways]);
    });
  }

  test('too little for messages leads to people only', () {
    expect(found('( * "'), ['people']);
    expect(found('z'), ['people']);
  });

  test('recent use decides between equals, not against a clear match', () {
    expect(found('s').take(2), ['muteChat', 'lock']);
    expect(found('s', recentCommands: [AppAction.lock]).take(2), [
      'lock',
      'muteChat',
    ]);
    expect(found('mira', recentChats: ['harz']).first, 'mira');
  });

  test('without a text: last chats, last commands, then every command', () {
    expect(
      found(
        ' ',
        recentChats: ['work', 'gone', 'mira'],
        recentCommands: [AppAction.lock, AppAction.openPins],
        openChatId: 'mira',
      ),
      ['work', 'harz', 'lock', 'muteChat', 'newConversation', 'reply'],
    );
  });

  test('a hit is one line, from a little before the match', () {
    final long = '${'word ' * 30}then\n\n the 🧑‍🚀 zebra ${'after ' * 100}';
    final (:text, :found) = hitText(long, SearchQuery('zebra'));
    expect(text, startsWith('…'));
    expect(text, contains('then the 🧑‍🚀 zebra after'));
    expect(text.length, lessThan(340));
    expect(found.single.textInside(text), 'zebra');
    expect(text.indexOf('zebra'), lessThan(60));

    final short = hitText('Zebra crossing', SearchQuery('cross zeb'));
    expect(short.text, 'Zebra crossing');
    expect(
      [for (final f in short.found) f.textInside(short.text)],
      ['Zeb', 'cross'],
    );
    // Far behind in a very long message.
    final far = hitText('${'x ' * 20000}zebra', SearchQuery('zebra'));
    expect(far.found.single.textInside(far.text), 'zebra');
  });
}
