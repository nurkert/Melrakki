// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

/// Names of chats and of the people in them, as they may be shown.
extension ChatNames on Chat {
  /// The name somebody gave the chat, empty without one. Nobody can call a
  /// chat like the ID of a person who is not in it.
  String get shownName => cleanPersonName(name ?? '', contactId);

  /// The names of the others. The ID stands for a name that poses as another
  /// one, and where the ID is not known, nothing does.
  List<String> get shownPeople => [
    for (final person in people)
      if (cleanPersonName(person, contactId) case final name
          when name.isNotEmpty)
        name
      else
        ?contactId,
  ];
}
