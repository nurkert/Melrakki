// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/timeline_controller.dart';

/// One part of the file of a message, by the key that the message keeps.
typedef AttachmentPlace = ({
  String chatId,
  String messageKey,
  AttachmentPart part,
});

/// Where a part is now, as long as somebody looks at it. Null until that is
/// known, a moment later.
final attachmentStatusProvider = NotifierProvider.autoDispose
    .family<AttachmentWatch, AttachmentStatus?, AttachmentPlace>(
      AttachmentWatch.new,
    );

final class AttachmentWatch extends Notifier<AttachmentStatus?> {
  AttachmentWatch(this.place);

  final AttachmentPlace place;

  ChatAttachments? get _attachments =>
      ref.read(timelineProvider(place.chatId).notifier).attachments;

  @override
  AttachmentStatus? build() {
    // The timeline stays as long as one of its files is looked at.
    ref.listen(timelineProvider(place.chatId).select((v) => v.isOpen), (_, _) {
      ref.invalidateSelf();
    });
    final updates = _attachments
        ?.watch(place.messageKey, place.part)
        .listen((next) => state = next);
    ref.onDispose(() => unawaited(updates?.cancel()));
    return null;
  }

  /// Only what may come without a click.
  Future<void> loadUnasked() async {
    try {
      await _attachments?.loadUnasked(place.messageKey, place.part);
    } on AccountException {
      // The status says why, and what can be done.
    }
  }

  Future<AttachmentFile?> load() async {
    try {
      return await _attachments?.load(place.messageKey, place.part);
    } on AccountException {
      return null;
    }
  }

  void cancel() => _attachments?.cancelLoading(place.messageKey, place.part);
}
