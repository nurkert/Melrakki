// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import '../chats/drafts.dart';
import '../media/heard_voices.dart';
import '../notices/notice_center.dart';
import '../polls/poll_drafts.dart';
import '../start/local_store.dart';

/// Takes out of [store] what is about chats that are not [chosen], and what is
/// about messages from before [oldest]. For a workplace device, where nothing of
/// them may stay. Fails if it could not be written.
///
/// What is about one chat has its ID at the end of its name, or in lines of its
/// value. A new value that is kept in another way needs a place here.
Future<void> forgetOthers(
  LocalStore store,
  Set<String> chosen,
  DateTime oldest,
) {
  bool isOther(String text) => text.startsWith('!') && !chosen.contains(text);
  for (final name in store.names('')) {
    final value = store[name]!;
    if (isOther(name.substring(name.indexOf(':') + 1))) {
      store[name] = null;
    } else if (value.startsWith('!')) {
      store[name] = value.split('\n').where((id) => !isOther(id)).join('\n');
    }
  }
  if (store[noticeIdsName] case final text?) {
    final ids = (jsonDecode(text) as Map).cast<String, String>()
      ..removeWhere((_, key) => isOther(key));
    store[noticeIdsName] = ids.isEmpty ? null : jsonEncode(ids);
  }
  HeardVoices.forgetBefore(store, oldest);
  Drafts.forgetBefore(store, oldest);
  PollDrafts.forgetBefore(store, oldest);
  return store.settleForGood();
}
