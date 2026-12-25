// SPDX-License-Identifier: AGPL-3.0-or-later

/// A message that is not finished.
final class Draft {
  const Draft(
    this.text, {
    this.replyTo,
    this.editOf,
    this.threadId,
    this.behind,
  }) : assert(replyTo == null || editOf == null),
       assert(behind == null || editOf != null);

  /// Reads what [toJson] has written. Another device may have made it, so
  /// whatever does not fit is left out.
  factory Draft.fromJson(Map<String, Object?> json) {
    String? id(String name) => switch (json[name]) {
      final String id when id.isNotEmpty => id,
      _ => null,
    };
    final editOf = id('editOf');
    return Draft(
      switch (json['text']) {
        final String text => text,
        _ => '',
      },
      replyTo: editOf == null ? id('replyTo') : null,
      editOf: editOf,
      threadId: id('threadId'),
      behind: switch (json['behind']) {
        final Map<String, Object?> behind when editOf != null => Draft.fromJson(
          // Only a new message waits, and nothing behind it.
          {...behind, 'editOf': null},
        ),
        _ => null,
      },
    );
  }

  final String text;

  /// The ID of the message it answers, or of the own one it changes.
  final String? replyTo;
  final String? editOf;

  /// The first message of the thread it is for. Null in the main lane.
  final String? threadId;

  /// The new message that stood in the field before the edit and comes back
  /// after it.
  final Draft? behind;

  /// Whether there is nothing to keep. A thread is only a place, not something
  /// that somebody has written.
  bool get isEmpty => text.isEmpty && replyTo == null && editOf == null;

  Draft withText(String text) => Draft(
    text,
    replyTo: replyTo,
    editOf: editOf,
    threadId: threadId,
    behind: behind,
  );

  /// Names every field, also the empty ones: see `LocalRecord.changed`.
  Map<String, Object?> toJson() => {
    'text': text,
    'replyTo': replyTo,
    'editOf': editOf,
    'threadId': threadId,
    'behind': behind?.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is Draft &&
      other.text == text &&
      other.replyTo == replyTo &&
      other.editOf == editOf &&
      other.threadId == threadId &&
      other.behind == behind;

  @override
  int get hashCode => Object.hash(text, replyTo, editOf, threadId, behind);
}
