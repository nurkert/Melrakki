// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:flutter/foundation.dart';

import '../start/local_store.dart';

/// What stands in the form of a poll, as somebody typed it.
@immutable
final class PollDraft {
  const PollDraft({
    this.question = '',
    this.answers = const ['', ''],
    this.most = 1,
    this.results = PollResults.visible,
  });

  /// The [poll] as it is, to be changed.
  PollDraft.of(PollContent poll)
    : question = poll.question,
      answers = [for (final option in poll.options) option.text],
      most = poll.choices > 1 && poll.choices == poll.options.length
          ? null
          : poll.choices,
      results = poll.results;

  final String question;

  /// Also the empty ones.
  final List<String> answers;

  /// How many of them one may choose, null for all.
  final int? most;
  final PollResults results;

  /// Whether somebody has written nothing yet. A choice alone is quickly made
  /// again.
  bool get isEmpty =>
      question.trim().isEmpty && answers.every((text) => text.trim().isEmpty);

  NewPoll get poll => NewPoll(
    question: question,
    options: answers,
    most: most,
    results: results,
  );

  @override
  bool operator ==(Object other) =>
      other is PollDraft &&
      other.question == question &&
      listEquals(other.answers, answers) &&
      other.most == most &&
      other.results == results;

  @override
  int get hashCode => Object.hash(question, answers.length, most, results);
}

/// Unfinished polls: for each chat one that is new, and every one that is being
/// changed. They lie in the vault like the drafts of texts, so neither a closed form nor the lock loses
/// them.
///
/// A value that cannot be read counts as none.
final class PollDrafts {
  PollDrafts(this._store);

  static const _new = 'poll:';
  static const _changed = 'pollChange:';

  final LocalStore _store;

  /// The new poll, or the one that [changes] the message with this key.
  PollDraft? of(String chatId, {String? changes}) {
    final json = changes == null
        ? _read(_store, '$_new$chatId')
        : _read(_store, '$_changed$chatId')?[changes];
    return switch (json) {
      {
        'question': final String question,
        'answers': final List<Object?> answers,
        'most': final int? most,
        'hidden': final bool isHidden,
      } =>
        PollDraft(
          question: question,
          answers: [...answers.whereType<String>()],
          most: most,
          results: isHidden ? PollResults.hidden : PollResults.visible,
        ),
      _ => null,
    };
  }

  /// Null forgets it.
  void keep(String chatId, PollDraft? draft, {String? changes}) {
    final json = draft == null
        ? null
        : {
            'question': draft.question,
            'answers': draft.answers,
            'most': draft.most,
            'hidden': draft.results == PollResults.hidden,
            'time': DateTime.now().millisecondsSinceEpoch,
          };
    if (changes == null) {
      _store['$_new$chatId'] = json == null ? null : jsonEncode(json);
      return;
    }
    final name = '$_changed$chatId';
    _write(_store, name, {...?_read(_store, name), changes: json});
  }

  /// By the keys of the polls. Null for one that goes.
  static void _write(LocalStore store, String name, Map<String, Object?> all) {
    final left = {
      for (final MapEntry(:key, :value) in all.entries) key: ?value,
    };
    store[name] = left.isEmpty ? null : jsonEncode(left);
  }

  void leaveChat(String chatId) {
    for (final prefix in const [_new, _changed]) {
      _store['$prefix$chatId'] = null;
    }
  }

  /// For a workplace device: takes out of [store] what was written last before
  /// [oldest].
  static void forgetBefore(LocalStore store, DateTime oldest) {
    bool isOld(Object? json) => switch (json) {
      {'time': final int time} => time < oldest.millisecondsSinceEpoch,
      _ => true,
    };
    for (final name in store.namesWith(_new)) {
      if (isOld(_read(store, name))) store[name] = null;
    }
    for (final name in store.namesWith(_changed)) {
      _write(store, name, {
        for (final MapEntry(:key, :value)
            in (_read(store, name) ?? const <String, Object?>{}).entries)
          if (!isOld(value)) key: value,
      });
    }
  }

  static Map<String, Object?>? _read(LocalStore store, String name) {
    final text = store[name];
    if (text == null) return null;
    try {
      return jsonDecode(text) as Map<String, Object?>?;
    } on Object {
      return null;
    }
  }
}
