// SPDX-License-Identifier: AGPL-3.0-or-later
import 'bot_message.dart';
import 'bot_profile.dart';
import 'bot_reply.dart';
import 'bridge_text.dart';
import 'connector.dart';
import 'sign_in.dart';

/// Reads the messages of one bot with the help of its profile. Never throws:
/// what does not fit exactly is [NotUnderstoodReply].
final class ReplyReader {
  const ReplyReader(this.profile, {required this.server, this.clean = _same});

  final BotProfile profile;

  /// The server of the bot. Links to people elsewhere are left out.
  final String server;

  /// Takes out what must not be shown. It sees every text before it is cut.
  final String Function(String text) clean;

  static String _same(String text) => text;

  BridgeText _text(String text, {int max = 2000}) =>
      BridgeText(clean(withoutInvisible(text)), max: max);

  static const _maxItems = 500;
  static const _maxOptions = 50;

  /// Far more than an honest profile needs. A hostile one can hold patterns
  /// that take long together, though each of them has an end.
  static const _maxTime = Duration(milliseconds: 500);

  /// What [message] means as an answer to [action], or by itself.
  BotReply read(BotMessage message, {BotAction? action}) {
    final account = message.account;
    if (account != null && isPlainId(account.login)) {
      final text = account.message;
      return AccountReply(
        BridgeLogin(
          id: LoginId(account.login),
          name: _text(account.name ?? account.login, max: 200),
          state: profile.stateOf(account.state),
        ),
        text == null ? null : _text(text),
      );
    }
    final body = message.body;
    if (body == null) return const NotUnderstoodReply(NotUnderstood.unreadable);
    final time = Stopwatch()..start();
    final own = action?.replies ?? const <ReplyRule>[];
    for (final (index, rule) in [...own, ...profile.replies].indexed) {
      if (rule.isImage != message.isImage) continue;
      if (time.elapsed > _maxTime) {
        return NotUnderstoodReply(NotUnderstood.unreadable, _text(body));
      }
      final parts = rule.when.read(body);
      if (parts != null) {
        final isOwn = index < own.length;
        return _reply(rule, parts, _text(body), isOwn: isOwn);
      }
    }
    return NotUnderstoodReply(NotUnderstood.unknown, _text(body));
  }

  BotReply _reply(
    ReplyRule rule,
    Map<String, String> parts,
    BridgeText text, {
    required bool isOwn,
  }) {
    final data = parts['data'] ?? '';
    return switch (rule.then) {
      ReplyKind.qr => _show(ShowKind.qr, data, text),
      ReplyKind.code => _show(ShowKind.code, data, text),
      ReplyKind.emoji => _show(ShowKind.emoji, data, text),
      ReplyKind.web => _web(parts['url'] ?? '', text),
      ReplyKind.ask => _ask(rule, parts, text),
      ReplyKind.items => _items(rule, parts['list'] ?? ''),
      ReplyKind.done => _done(parts, isOwn: isOwn),
      ReplyKind.fail => FailedReply(rule.reason!, text),
      ReplyKind.retry => RetryReply(rule.reason!, text),
      ReplyKind.note => NoteReply(text),
      ReplyKind.aside => AsideReply(text),
      ReplyKind.unsupported => UnsupportedReply(text),
    };
  }

  BotReply _show(ShowKind kind, String data, BridgeText text) {
    // No QR code holds more, and nothing invisible belongs into one. Emoji may
    // hold characters that join them.
    final isGood =
        data.isNotEmpty &&
        data.length <= 2900 &&
        (kind == ShowKind.emoji || BridgeText(data, max: 2900).value == data);
    return isGood
        ? ShowReply(kind, Secret(data))
        : NotUnderstoodReply(NotUnderstood.badContent, text);
  }

  BotReply _web(String url, BridgeText text) {
    for (final page in profile.web.values) {
      if (page.allows(url)) return WebReply(page);
    }
    return NotUnderstoodReply(NotUnderstood.pageRefused, text);
  }

  BotReply _ask(ReplyRule rule, Map<String, String> parts, BridgeText text) {
    final field = parts['field'] ?? '';
    final name = _text(field, max: 200);
    final options = _options(rule, parts['options']);
    if (name.isEmpty || options == null) {
      return NotUnderstoodReply(NotUnderstood.badContent, text);
    }
    final hint = _text(parts['hint'] ?? '');
    return AskReply(
      name: name,
      kind: options.isNotEmpty
          ? FieldKind.choice
          : switch (profile.fields[field]) {
              // Without anything to choose from.
              null || FieldKind.choice => FieldKind.unknown,
              final kind => kind,
            },
      hint: hint.isEmpty ? null : hint,
      options: options,
      skipWord: parts['skip'],
    );
  }

  /// Null if one of them cannot be read, since then the choice would be wrong.
  List<FieldOption>? _options(ReplyRule rule, String? list) {
    if (list == null) return const [];
    final result = <FieldOption>[];
    for (final part in list.split(_nextOption)) {
      final option = rule.each?.read(part);
      final value = option?['value'];
      if (value == null ||
          value.contains(RegExp(r'[\r\n]')) ||
          result.length == _maxOptions ||
          result.any((old) => old.value == value)) {
        return null;
      }
      result.add(FieldOption(value, _text(option?['name'] ?? value, max: 200)));
    }
    return result;
  }

  static final _nextOption = RegExp(', (?=`)');

  BotReply _items(ReplyRule rule, String list) {
    final items = <BotItem>[];
    var isComplete = true;
    for (final line in list.split('\n')) {
      if (line.trim().isEmpty) continue;
      final parts = items.length < _maxItems ? rule.each?.read(line) : null;
      final id = parts?['id'];
      if (parts == null || id == null || !isPlainId(id)) {
        isComplete = false;
        continue;
      }
      // People choose their names, and a name can hold a link of its own. With
      // more links than parts nobody can tell which one is meant.
      final links = _personOrRoom.allMatches(line).length;
      final isClear = links <= [parts['user'], parts['room']].nonNulls.length;
      if (!isClear) isComplete = false;
      items.add(
        BotItem(
          id: id,
          name: _text(_or(parts['name'], id), max: 200),
          state: parts['state'] ?? rule.state,
          user: isClear ? _user(parts['user']) : null,
          room: isClear ? _room(parts['room']) : null,
        ),
      );
    }
    return ItemsReply(items, isComplete: isComplete);
  }

  static final _personOrRoom = RegExp(
    r'\]\(\s*https?://matrix\.to/',
    caseSensitive: false,
  );

  static String _or(String? text, String other) =>
      text == null || text.trim().isEmpty ? other : text;

  BotReply _done(Map<String, String> parts, {required bool isOwn}) {
    final id = parts['id'];
    final name = parts['name'];
    final program = parts['program'];
    final version = parts['version'];
    final remark = parts['remark'];
    return DoneReply(
      isOwn: isOwn,
      remark: remark == null ? null : _text(remark),
      id: id != null && isPlainId(id) ? id : null,
      name: name == null ? null : _text(name, max: 200),
      user: _user(parts['user']),
      room: _room(parts['room']),
      version: program == null || version == null
          ? null
          : BotVersion(program, version),
    );
  }

  /// Only users of this bridge: a name can hold a link to anybody.
  String? _user(String? text) {
    final id = _decoded(text);
    if (id == null || !id.startsWith('@') || !id.endsWith(':$server')) {
      return null;
    }
    final localpart = id.substring(1, id.length - server.length - 1);
    return profile.isGhost(localpart) ? id : null;
  }

  static String? _room(String? text) {
    final id = _decoded(text);
    return id != null && _roomId.hasMatch(id) ? id : null;
  }

  static final _roomId = RegExp(
    r'^![A-Za-z0-9_-]{1,100}(?::[A-Za-z0-9.:\[\]-]{1,150})?$',
  );

  static String? _decoded(String? text) {
    if (text == null || text.length > 800) return null;
    try {
      return Uri.decodeComponent(text);
    } on ArgumentError {
      return null;
    } on FormatException {
      return null;
    }
  }
}

final _plainId = RegExp(
  r'^[^\s`\u0000-\u001F\u007F-\u00A0\u200B-\u200F\u2028-\u202E\u2060-\u206F\uFEFF]{1,255}$',
);

/// Whether [text] can stand in a command as one word.
bool isPlainId(String text) => _plainId.hasMatch(text);
