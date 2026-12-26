// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import '../chats/drafts.dart';
import '../media/heard_voices.dart';
import '../notices/notice_center.dart';
import '../polls/poll_drafts.dart';
import '../start/local_store.dart';

/// What may stay of the [value] called [name] where only the chats [chosen] may
/// be named: null for nothing.
///
/// What is about one chat has its ID at the end of its name, or in lines of its
/// value. A new value that is kept in another way needs a place here.
String? keptPart(String name, String value, Set<String> chosen) {
  bool isOther(String text) => text.startsWith('!') && !chosen.contains(text);
  if (isOther(name.substring(name.indexOf(':') + 1))) return null;
  if (name == noticeIdsName) {
    final ids = (jsonDecode(value) as Map).cast<String, String>()
      ..removeWhere((_, key) => isOther(key));
    return ids.isEmpty ? null : jsonEncode(ids);
  }
  if (!value.startsWith('!')) return value;
  final left = value.split('\n').where((id) => !isOther(id)).join('\n');
  return left.isEmpty ? null : left;
}

/// Takes out of [store] what is about chats that are not [chosen], and what is
/// about messages from before [oldest]. For a workplace device, where nothing of
/// them may stay. Fails if it could not be written.
Future<void> forgetOthers(
  LocalStore store,
  Set<String> chosen,
  DateTime oldest,
) {
  for (final name in store.namesWith('')) {
    store[name] = keptPart(name, store[name]!, chosen);
  }
  HeardVoices.forgetBefore(store, oldest);
  Drafts.forgetBefore(store, oldest);
  PollDrafts.forgetBefore(store, oldest);
  return store.settleForGood();
}
