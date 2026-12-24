// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import 'contact_dialog.dart';
import 'room_page.dart';

/// Opens what a Matrix link names: at once if it is a chat of the user,
/// otherwise with a question. Nobody is asked about it before a press.
Future<void> openMatrixLink(
  BuildContext context,
  WidgetRef ref,
  ChatLink link,
) async {
  if (link case RoomLink(:final address, :final messageId)
      when ref.read(chatsProvider).any((chat) => chat.id == address)) {
    return ref.read(jumpProvider.notifier).open(address, messageId: messageId);
  }
  await showAppDialog<void>(
    context,
    closeLabel: AppLocalizations.of(context).close,
    builder: (_) => switch (link) {
      PersonLink(:final userId) => ContactDialog(person: Person(userId, '')),
      RoomLink() => RoomDialog(link: link),
    },
  );
}

/// The way into a chat behind a link in a message or from outside the app.
class RoomDialog extends ConsumerWidget {
  const RoomDialog({super.key, required this.link});

  final RoomLink link;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    return AppDialog.pages(
      closeLabel: texts.close,
      backLabel: texts.back,
      onBack: null,
      pages: [
        roomPage(context, ref, link, onDone: () => Navigator.pop(context)),
      ],
    );
  }
}
