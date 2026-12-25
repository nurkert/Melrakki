// SPDX-License-Identifier: AGPL-3.0-or-later

/// What a bridge attaches to a notice about one of its accounts. The only part
/// of the talk that is made for programs.
final class AccountNotice {
  const AccountNotice({
    required this.login,
    required this.state,
    this.name,
    this.message,
  });

  final String login;
  final String state;
  final String? name;
  final String? message;
}

/// A message of a bot, as far as it matters here. The caller has checked who
/// sent it.
final class BotMessage {
  const BotMessage({
    required this.body,
    this.isImage = false,
    this.replaces,
    this.answers,
    this.account,
  });

  /// Reads the content of a message event. Whatever does not have the usual
  /// form is left out; it never throws.
  factory BotMessage.fromContent(Map<String, Object?> content) {
    final relation = _map(content['m.relates_to']);
    final replaces = relation?['rel_type'] == 'm.replace'
        ? _text(relation?['event_id'], _maxId)
        : null;
    // A new version that lacks its content says nothing, not the old text.
    final shown = replaces == null
        ? content
        : _map(content['m.new_content']) ?? const {};
    final type = shown['msgtype'];
    final isImage = type == 'm.image';
    final isText = type == 'm.text' || type == 'm.notice';
    return BotMessage(
      body: isImage || isText ? _text(shown['body'], maxBody) : null,
      isImage: isImage,
      replaces: replaces,
      answers: _text(_map(relation?['m.in_reply_to'])?['event_id'], _maxId),
      account: _account(_map(content[_accountKey])),
    );
  }

  static const maxBody = 16 * 1024;
  static const _maxId = 255;
  static const _accountKey = 'fi.mau.bridge_state';

  /// Null if there is none or it is too long to be read.
  final String? body;
  final bool isImage;

  /// The message of which this is a new version.
  final String? replaces;

  /// The message that this one answers, if it says so.
  final String? answers;
  final AccountNotice? account;

  static AccountNotice? _account(Map<String, Object?>? notice) {
    final login = _text(notice?['remote_id'], _maxId);
    final state = _text(notice?['state_event'], 60);
    if (login == null || state == null) return null;
    return AccountNotice(
      login: login,
      state: state,
      name: _text(notice?['remote_name'], maxBody),
      message: _text(notice?['message'], maxBody),
    );
  }

  static Map<String, Object?>? _map(Object? value) =>
      value is Map<String, Object?> ? value : null;

  static String? _text(Object? value, int max) =>
      value is String && value.isNotEmpty && value.length <= max ? value : null;
}
