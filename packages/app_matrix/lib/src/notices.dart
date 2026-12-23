// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'matrix_client.dart';

/// How loud each chat is, as the push rules of the account say. Chats that are
/// not named are [ChatNotices.all].
///
/// Read from the raw rules: the SDK gives up on all of them when one is odd,
/// also takes a rule that is switched off for one that mutes, and reads the
/// whole set again for every chat.
final class NoticeRules {
  BasicEvent? _from;
  Map<String, ChatNotices> _notices = const {};

  /// Rules that exist and are switched off.
  Set<(PushRuleKind, String)> _disabled = const {};

  void _read(MatrixClient client) {
    final data = client.accountData[EventTypes.PushRules];
    if (identical(data, _from)) return;
    _from = data;
    final notices = <String, ChatNotices>{};
    final disabled = <(PushRuleKind, String)>{};
    final global = data?.content['global'];
    // The first kind is the stronger one.
    for (final (kind, value) in [
      (PushRuleKind.override, ChatNotices.none),
      (PushRuleKind.room, ChatNotices.mentions),
    ]) {
      final rules = global is Map ? global[kind.name] : null;
      if (rules is! List) continue;
      for (final rule in rules) {
        if (rule
            case {
              'rule_id': final String id,
              'actions': final List<Object?> actions,
            }
            when id.startsWith('!')) {
          if (rule['enabled'] == false) {
            disabled.add((kind, id));
          } else if (!actions.contains('notify')) {
            notices.putIfAbsent(id, () => value);
          }
        }
      }
    }
    _notices = notices;
    _disabled = disabled;
  }

  ChatNotices of(MatrixClient client, String chatId) {
    _read(client);
    return _notices[chatId] ?? ChatNotices.all;
  }

  /// First the new rule, then the old one goes. The SDK does it the other way
  /// round, so a lost connection could make a muted chat loud.
  Future<void> set(
    MatrixClient client,
    String chatId,
    ChatNotices value,
  ) async {
    Future<void> put(PushRuleKind kind, [List<PushCondition>? when]) async {
      await client.setPushRule(kind, chatId, const [], conditions: when);
      // Written again, it stays switched off.
      if (_disabled.contains((kind, chatId))) {
        await client.setPushRuleEnabled(kind, chatId, true);
      }
    }

    Future<void> remove(PushRuleKind kind) async {
      try {
        await client.deletePushRule(kind, chatId);
      } on MatrixException catch (e) {
        if (e.error != MatrixError.M_NOT_FOUND) rethrow;
      }
    }

    _read(client);
    switch (value) {
      case ChatNotices.none:
        await put(PushRuleKind.override, [
          PushCondition(
            kind: PushRuleConditions.eventMatch.name,
            key: 'room_id',
            pattern: chatId,
          ),
        ]);
      case ChatNotices.mentions:
        await put(PushRuleKind.room);
        await remove(PushRuleKind.override);
      case ChatNotices.all:
        await remove(PushRuleKind.room);
        await remove(PushRuleKind.override);
    }
    await client.sees(() => of(client, chatId) == value);
  }
}
