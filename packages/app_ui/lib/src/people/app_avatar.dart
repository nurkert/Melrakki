// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'service.dart';

/// Up to two initials: the first of the first and of the last word.
String initialsOf(String name) {
  final words = [
    for (final word in name.trim().split(RegExp(r'\s+')))
      // Skips brackets, quotes and the like, but keeps emoji.
      if (word.replaceFirst(RegExp(r'^[!-/:-@\[-`{-~]+'), '') case final w
          when w.isNotEmpty)
        w.characters.first.toUpperCase(),
  ];
  if (words.isEmpty) return '?';
  return words.length == 1 ? words.first : words.first + words.last;
}

/// The colour pair of a person. The same [id] gives the same colours on every
/// device and in every version, which Object.hashCode does not promise.
({Color light, Color deep}) avatarColorsFor(String id) {
  var hash = 0;
  for (final unit in id.codeUnits) {
    hash = (hash * 31 + unit) & 0x3FFFFFFF;
  }
  return AppAvatarColors.pairs[hash % AppAvatarColors.pairs.length];
}

/// The picture of a person, group or sender, or initials or an icon on a
/// calm ground. Decoration for screen readers: the name stands next to it.
class AppAvatar extends StatelessWidget {
  const AppAvatar({
    super.key,
    required this.id,
    required this.name,
    this.image,
    this.icon,
    this.service = ServiceLook.matrix,
    this.size = 40,
    this.ground,
  });

  /// A stable identifier, which decides the colour.
  final String id;
  final String name;
  final ImageProvider? image;
  final AppIconData? icon;
  final ServiceLook service;
  final double size;

  /// The colour behind the avatar, for the ring around the badge.
  final Color? ground;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final pair = avatarColorsFor(id);
    final background = theme.isDark
        ? Color.lerp(colors.onLight, pair.deep, 0.38)!
        : Color.lerp(colors.window, pair.deep, 0.24)!;
    final foreground = theme.isDark
        ? Color.lerp(colors.mixLight, pair.light, 0.70)!
        : Color.lerp(colors.mixDark, pair.deep, 0.50)!;
    final placeholder = ColoredBox(
      color: background,
      child: Center(
        child: icon != null
            ? AppIcon(icon!, size: size * 0.5, color: foreground)
            : Text(
                initialsOf(name),
                // The circle does not grow with the text, so neither may this.
                textScaler: TextScaler.noScaling,
                style: theme
                    .text(
                      size * 0.37,
                      weight: FontWeight.w600,
                      color: foreground,
                    )
                    .copyWith(letterSpacing: 0, height: 1),
              ),
      ),
    );
    final badge = service.icon;
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: Stack(
          clipBehavior: Clip.none,
          fit: StackFit.expand,
          children: [
            ClipOval(
              child: image == null
                  ? placeholder
                  : Image(
                      image: image!,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => placeholder,
                    ),
            ),
            if (badge != null)
              PositionedDirectional(
                end: -3,
                bottom: -3,
                child: AppServiceBadge(
                  service: service,
                  size: size * 0.2 + 9,
                  ground: ground ?? colors.pane,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A small circle with the symbol of a service.
class AppServiceBadge extends StatelessWidget {
  const AppServiceBadge({
    super.key,
    required this.service,
    required this.ground,
    this.size = 17,
  });

  final ServiceLook service;
  final Color ground;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.of(context).colors;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: service.color(colors),
        shape: BoxShape.circle,
        boxShadow: [BoxShadow(color: ground, spreadRadius: 2.5)],
      ),
      child: service.icon == null
          ? null
          : AppIcon(service.icon!, size: size * 0.7, color: colors.onColor),
    );
  }
}
