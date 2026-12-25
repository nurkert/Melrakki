// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../icons/icons.g.dart';
import '../media/app_picture.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// A sticker: a picture that stands in the conversation without a bubble.
class AppSticker extends StatelessWidget {
  const AppSticker({
    super.key,
    required this.size,
    this.image,
    this.middle,
    this.isResting = false,
    this.label,
    this.onPressed,
  });

  /// Its place, see [roomFor].
  final Size size;

  /// Null while it is not here. It belongs to whoever gives it.
  final ui.Image? image;

  /// Such as how far it is.
  final Widget? middle;

  /// It can move and does not now.
  final bool isResting;

  /// What a press does, for a screen reader.
  final String? label;
  final VoidCallback? onPressed;

  /// Neither wider nor higher than this.
  static const longest = 160.0;

  /// The room for one of so many [pixels]. It depends only on what the message
  /// says, so nothing moves when the picture arrives. Null if nobody said it.
  static Size roomFor(Size? pixels, {double widest = longest}) {
    final most = math.min(widest, longest);
    if (pixels == null || pixels.isEmpty) return Size.square(most);
    // Never larger than it is, but with room for a finger.
    final scale = math.min(1.0, most / pixels.longestSide);
    double side(double pixels) => math.min(
      most,
      math.max(AppControlSizes.touch.toDouble(), pixels * scale),
    );
    return Size(side(pixels.width), side(pixels.height));
  }

  @override
  Widget build(BuildContext context) {
    final picture = SizedBox.fromSize(
      size: size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          AppPicture(image: image, isCut: false, hasGround: false),
          if (middle != null) Center(child: middle),
          if (isResting)
            // Reactions reach up from below.
            PositionedDirectional(
              top: 4,
              end: 4,
              child: AppPictureTag(icon: AppIcons.play),
            ),
        ],
      ),
    );
    if (onPressed == null) return picture;
    return Semantics(
      container: true,
      button: true,
      label: label,
      onTap: onPressed,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: onPressed,
          child: picture,
        ),
      ),
    );
  }
}

/// Stands in the place of a sticker that is not shown: what it is, why, and
/// what can be done. As high as its words need.
class AppStickerNote extends StatelessWidget {
  const AppStickerNote({
    super.key,
    required this.title,
    this.icon,
    this.text,
    this.action,
    this.onPressed,
  });

  /// The label of the message has it as well.
  final String title;
  final AppIconData? icon;

  /// Why it is not shown.
  final String? text;
  final String? action;
  final VoidCallback? onPressed;

  static const width = 260.0;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    return Container(
      padding: EdgeInsets.fromLTRB(
        14,
        theme.space(10),
        14,
        action == null ? theme.space(10) : 0,
      ),
      decoration: BoxDecoration(
        border: Border.all(color: colors.separator),
        borderRadius: theme.radius(AppRadii.xl),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (icon != null) ...[
                  AppIcon(icon!, color: colors.textMuted),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: Text(
                    title,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: theme.text(AppTextSizes.body),
                  ),
                ),
              ],
            ),
          ),
          if (text != null)
            Semantics(
              container: true,
              child: Text(
                text!,
                style: theme.text(AppTextSizes.small, color: colors.textMuted),
              ),
            ),
          if (action != null)
            AppPressable(
              onPressed: onPressed,
              label: action,
              minSize: AppControlSizes.touch,
              // A short word begins where the others do.
              builder: (context, state) => ConstrainedBox(
                constraints: const BoxConstraints(
                  minWidth: AppControlSizes.touch,
                ),
                child: Text(
                  action!,
                  style: theme
                      .text(AppTextSizes.small, weight: FontWeight.w600)
                      .copyWith(decoration: TextDecoration.underline),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
