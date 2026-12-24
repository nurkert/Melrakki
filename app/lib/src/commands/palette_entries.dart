// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

/// What can be chosen in the palette.
sealed class PaletteTarget {
  const PaletteTarget();
}

final class ChatTarget extends PaletteTarget {
  const ChatTarget(this.chatId, {this.through});

  final String chatId;

  /// The member who was found, if it was not the name of the chat.
  final String? through;

  @override
  bool operator ==(Object other) =>
      other is ChatTarget && other.chatId == chatId && other.through == through;

  @override
  int get hashCode => Object.hash(chatId, through);
}

final class CommandTarget extends PaletteTarget {
  const CommandTarget(this.action);

  final AppAction action;

  @override
  bool operator ==(Object other) =>
      other is CommandTarget && other.action == action;

  @override
  int get hashCode => action.hashCode;
}

/// Looks for [text] in the messages, or among all people.
final class MessagesTarget extends PaletteTarget {
  const MessagesTarget(this.text);

  final String text;
}

final class PeopleTarget extends PaletteTarget {
  const PeopleTarget(this.text);

  final String text;
}

/// A chat as the palette sees it. Without its messages.
typedef PaletteChat = ({String id, String name, List<String> members});
typedef PaletteCommand = ({AppAction action, String name, String group});

const _mostChats = 8;
const _mostCommands = 12;

/// How well the folded [text] fits to a name. 0: not at all.
int scoreOf(String text, String name) {
  if (text.isEmpty || name.isEmpty) return 0;
  if (name == text) return 100;
  if (name.startsWith(text)) return 80;
  final words = _wordsOf(name);
  final wanted = _wordsOf(text);
  if (wanted.isNotEmpty &&
      wanted.every((w) => words.any((word) => word.startsWith(w)))) {
    return 60;
  }
  final initials = [for (final word in words) word[0]].join();
  if (text.length > 1 && initials.startsWith(text)) return 40;
  // Inside a word it is a coincidence with fewer letters.
  return text.length >= 4 && name.contains(text) ? 30 : 0;
}

final _between = RegExp(r'[^\p{L}\p{N}\p{M}]+', unicode: true);

List<String> _wordsOf(String text) => [
  for (final word in text.split(_between))
    if (word.isNotEmpty) word,
];

/// The entries for [text], the best first. [chats] come with the newest
/// activity first and [commands] in the order of the registry. Recent use
/// lifts an entry, but never above one that fits clearly better.
List<PaletteTarget> paletteEntries(
  String text, {
  required List<PaletteChat> chats,
  required List<PaletteCommand> commands,
  List<String> recentChats = const [],
  List<AppAction> recentCommands = const [],
  String? openChatId,
}) {
  final typed = text.trim();
  final folded = _wordsOf(SearchText.fold(typed)).join(' ');
  if (typed.isEmpty) {
    final byId = {for (final chat in chats) chat.id: chat};
    final last = <String>{
      ...recentChats.where(byId.containsKey),
      for (final chat in chats) chat.id,
    }..remove(openChatId);
    final possible = {for (final command in commands) command.action};
    final used = recentCommands.where(possible.contains).take(3).toList();
    return [
      for (final id in last.take(4)) ChatTarget(id),
      for (final action in used) CommandTarget(action),
      for (final action in possible)
        if (!used.contains(action)) CommandTarget(action),
    ];
  }
  int lift<T>(List<T> recent, T value) {
    final at = recent.indexOf(value);
    return at < 0 ? 0 : (15 - at).clamp(0, 15);
  }

  final found = <({int score, int kind, int order, PaletteTarget target})>[];
  for (final (i, chat) in chats.indexed) {
    var score = scoreOf(folded, SearchText.fold(chat.name));
    String? through;
    if (score == 0) {
      // Somebody in it, or both together: "harz mira".
      final words = _wordsOf(folded);
      final all = [
        ..._wordsOf(SearchText.fold(chat.name)),
        for (final member in chat.members) ..._wordsOf(SearchText.fold(member)),
      ];
      bool isIn(String word) => all.any((other) => other.startsWith(word));
      if (words.isEmpty || !words.every(isIn)) continue;
      score = 20;
      through = chat.members
          .where((m) => scoreOf(folded, SearchText.fold(m)) > 0)
          .firstOrNull;
    }
    found.add((
      score: score + lift(recentChats, chat.id),
      kind: 0,
      order: i,
      target: ChatTarget(chat.id, through: through),
    ));
  }
  for (final (i, (:action, :name, :group)) in commands.indexed) {
    var score = scoreOf(folded, SearchText.fold(name));
    if (score == 0) {
      final all = _wordsOf(
        '${SearchText.fold(name)} ${SearchText.fold(group)}',
      );
      final words = _wordsOf(folded);
      if (words.isEmpty ||
          !words.every((w) => all.any((other) => other.startsWith(w)))) {
        continue;
      }
      score = 10;
    }
    found.add((
      score: score + lift(recentCommands, action),
      kind: 1,
      order: i,
      target: CommandTarget(action),
    ));
  }
  found.sort((a, b) {
    if (a.score != b.score) return b.score.compareTo(a.score);
    if (a.kind != b.kind) return a.kind.compareTo(b.kind);
    return a.order.compareTo(b.order);
  });
  final left = [_mostChats, _mostCommands];
  return [
    for (final entry in found)
      if (left[entry.kind]-- > 0) entry.target,
    // One letter is too little to look for in messages.
    if (!SearchQuery(typed).isTooShort) MessagesTarget(typed),
    PeopleTarget(typed),
  ];
}
