// SPDX-License-Identifier: AGPL-3.0-or-later

/// A message that is not finished.
final class Draft {
  const Draft(this.text, {this.replyTo, this.editOf})
    : assert(replyTo == null || editOf == null);

  final String text;

  /// The ID of the message it answers, or of the own one it changes.
  final String? replyTo;
  final String? editOf;

  bool get isEmpty => text.isEmpty && replyTo == null && editOf == null;

  @override
  bool operator ==(Object other) =>
      other is Draft &&
      other.text == text &&
      other.replyTo == replyTo &&
      other.editOf == editOf;

  @override
  int get hashCode => Object.hash(text, replyTo, editOf);
}
