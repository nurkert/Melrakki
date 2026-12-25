// SPDX-License-Identifier: AGPL-3.0-or-later
import 'bot_profile.dart';
import 'bridge_text.dart';
import 'profile_reader.dart' show commandGap;
import 'reply_reader.dart' show isPlainId;

/// A value that must not go into a command. Never holds the value.
final class ParamException implements Exception {
  const ParamException(this.param);

  final String param;

  @override
  String toString() => 'ParamException($param)';
}

final _phone = RegExp(r'^\+?[0-9]{4,20}$');
final _phoneFiller = RegExp(r'[ ()./\u00A0-]');
final _username = RegExp(r'^@?[^\s@/:`]{1,64}$');
final _link = RegExp(r'^[a-z]{2,10}:/{0,2}[!-~]{1,2000}$');
final _bareLink = RegExp(r'^[a-z0-9.-]{3,100}/[!-~]{1,2000}$');
final _control = RegExp(r'[\u0000-\u001F\u007F-\u009F\u2028\u2029]');

extension CommandOf on BotAction {
  /// The command with [values] in its gaps, without the prefix. Throws a
  /// [ParamException] if one is missing or does not belong there. It can hold a
  /// token, so it does not print itself.
  Secret command([Map<String, String> values = const {}]) {
    for (final name in values.keys) {
      if (!params.containsKey(name)) throw ParamException(name);
    }
    final checked = {
      for (final MapEntry(:key, :value) in params.entries)
        key: _checked(key, value, values[key] ?? ''),
    };
    // All at once, so that a value with braces is never filled in itself.
    return Secret(send.replaceAllMapped(commandGap, (gap) => checked[gap[1]]!));
  }
}

String _checked(String name, CommandParam param, String raw) {
  final text = raw.trim();
  final value = switch (param.kind) {
    ParamKind.phone => _asPhone(text),
    ParamKind.person => _asPerson(param.accepts, text),
    ParamKind.account ||
    ParamKind.flow ||
    ParamKind.id => isPlainId(text) ? text : null,
    ParamKind.username => _username.hasMatch(text) ? text : null,
    ParamKind.link => _isLink(text) ? text : null,
    ParamKind.text => _isLine(text, 500) ? text : null,
    ParamKind.secret =>
      _isLine(text, 8192) && !text.contains(RegExp(r'\s')) ? text : null,
  };
  if (value == null || !(param.pattern?.matches(value) ?? true)) {
    throw ParamException(name);
  }
  return value;
}

bool _isLine(String text, int max) =>
    text.isNotEmpty && text.length <= max && !text.contains(_control);

bool _isLink(String text) => _link.hasMatch(text) || _bareLink.hasMatch(text);

String? _asPhone(String text) {
  final number = text.replaceAll(_phoneFiller, '');
  return _phone.hasMatch(number) ? number : null;
}

String? _asPerson(Set<PersonKind> accepts, String text) {
  final phone = accepts.contains(PersonKind.phone) ? _asPhone(text) : null;
  if (phone != null) return phone;
  final isGood = accepts.any(
    (kind) => switch (kind) {
      PersonKind.phone => false,
      PersonKind.username => _username.hasMatch(text),
      PersonKind.link => _isLink(text),
      PersonKind.id => isPlainId(text),
    },
  );
  return isGood ? text : null;
}

/// White space as the bots understand it when they look for the first word.
final _space = RegExp(r'[\s\u0085]+');

extension EntryOf on BotProfile {
  /// Whether a bot would run [entry] as a command although it waits for an
  /// answer. Such an entry must not be sent: it would stay in the chat, and the
  /// question would stay open. [prefix] is the actual one of the bot, [also] are
  /// further commands that it names itself.
  bool runsAsCommand(
    String entry, {
    required String prefix,
    Set<String> also = const {},
  }) {
    final words = entry.split(_space).where((word) => word.isNotEmpty);
    if (words.isEmpty) return false;
    // The one letter that Dart and Go put into lower case differently.
    final first = words.first.replaceAll('\u0130', 'i').toLowerCase();
    return reserved.contains(first) ||
        also.contains(first) ||
        words.first.startsWith(prefix);
  }
}
