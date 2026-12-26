// SPDX-License-Identifier: AGPL-3.0-or-later
part of 'message.dart';

/// What the sender of a message says about a link in it. Everything but [link]
/// is their word and can be wrong: nobody has looked at the page here.
final class LinkPreview {
  const LinkPreview({
    required this.link,
    required this.source,
    this.title = '',
    this.description = '',
    this.picture,
  });

  /// The link itself, as it stands in the text of the message.
  final Uri link;

  /// The ID of the message or of the edit that brought it. An edit can bring
  /// another picture, which is then another file.
  final String source;

  /// On one line. One of the two can be empty, but not both.
  final String title;
  final String description;

  /// Null if there is none, or none that may be loaded in this chat.
  final AttachmentContent? picture;

  static const longestTitle = 200;
  static const longestDescription = 300;

  /// The name of the site that would be opened, from the [link]. With the port
  /// if it is not the usual one.
  String get site => link.hasPort ? '${link.host}:${link.port}' : link.host;

  @override
  bool operator ==(Object other) =>
      other is LinkPreview &&
      other.link == link &&
      other.source == source &&
      other.title == title &&
      other.description == description &&
      other.picture == picture;

  @override
  int get hashCode => Object.hash(link, source, title, description, picture);
}
