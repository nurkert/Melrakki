// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// What the sender of a message says about a link in it, below the text.
///
/// The line with the [site] comes from the link itself and stands above their
/// words, in the strongest colour. Nothing of the card is read out by itself:
/// it is part of the label of the message.
class AppLinkCard extends StatelessWidget {
  const AppLinkCard({
    super.key,
    required this.site,
    this.title = '',
    this.description = '',
    this.picture,
    this.pictureSize,
    this.onAccent = false,
    this.onPressed,
  });

  /// The name of the site, with its port if that is not the usual one.
  final String site;
  final String title;
  final String description;

  /// Fills the room that it gets.
  final Widget? picture;

  /// What the sender says about the picture. The room depends only on this, so
  /// that nothing moves when the picture arrives.
  final Size? pictureSize;

  /// Whether it lies on an own bubble.
  final bool onAccent;
  final VoidCallback? onPressed;

  /// A bubble with a card is at least so wide where there is room.
  static const width = 300.0;

  /// The side of a picture that stands beside the words.
  static const smallPicture = 64.0;

  /// Whether a picture of this size stands above the words, as wide as the
  /// card. Everything else is small: no picture may push the conversation away.
  static bool isWide(Size? size) =>
      size != null &&
      size.width >= width &&
      size.height > 0 &&
      size.aspectRatio >= 1.4;

  /// The form of a wide picture in the card.
  static double wideForm(Size size) => size.aspectRatio.clamp(1.9, 4);

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final color = onAccent ? colors.onAccent : colors.text;
    final muted = onAccent ? color.withValues(alpha: 0.78) : colors.textMuted;
    final picture = this.picture;
    final size = pictureSize;
    final isWide = AppLinkCard.isWide(size);
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (title.isNotEmpty)
          _Words(
            title,
            style: theme.text(
              AppTextSizes.body,
              weight: FontWeight.w600,
              color: color,
            ),
          ),
        if (description.isNotEmpty)
          _Words(
            description,
            style: theme.text(AppTextSizes.small, color: muted),
          ),
      ],
    );
    return _Width(
      child: MouseRegion(
        cursor: onPressed == null
            ? MouseCursor.defer
            : SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: onPressed,
          child: ExcludeSemantics(
            child: Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: onAccent ? colors.quoteOnAccent : colors.quoteTheirs,
                borderRadius: theme.radius(AppRadii.l),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (picture != null && isWide)
                    AspectRatio(aspectRatio: wideForm(size!), child: picture),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 9),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _Site(
                          site,
                          style: theme.text(AppTextSizes.small, color: color),
                          muted: muted,
                        ),
                        if (picture == null || isWide)
                          words
                        else
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: words),
                              const SizedBox(width: 10),
                              Padding(
                                padding: const EdgeInsets.only(
                                  top: 4,
                                  bottom: 1,
                                ),
                                child: ClipRRect(
                                  borderRadius: theme.radius(AppRadii.s),
                                  child: SizedBox.square(
                                    dimension: smallPicture,
                                    child: picture,
                                  ),
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Words of the sender. Signs that pile up do not reach the line above.
class _Words extends StatelessWidget {
  const _Words(this.text, {required this.style});

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 2),
    child: ClipRect(
      child: Text(
        text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: style,
      ),
    ),
  );
}

/// The name of a site. Its end says whose it is, so it loses parts at its
/// beginning, never within one, and what is left always shows completely.
class _Site extends StatelessWidget {
  const _Site(this.site, {required this.style, required this.muted});

  final String site;
  final TextStyle style;
  final Color muted;

  static const _icon = AppTextSizes.small;
  static const _gap = 5.0;

  /// So many parts stay: `example.co.uk` has three.
  static const _least = 3;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final parts = site.split('.');
      // The icon grows with the text around it.
      final scaler = MediaQuery.textScalerOf(context);
      final room = box.maxWidth - scaler.scale(_icon + _gap) - 1;
      final painter = TextPainter(
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      );
      final whole = DefaultTextStyle.of(context).style.merge(style);
      bool fits(String text) {
        painter
          ..text = TextSpan(text: text, style: whole)
          ..layout();
        return painter.width <= room;
      }

      var text = site;
      for (var gone = 1; parts.length - gone >= _least && !fits(text); gone++) {
        text = '…${parts.skip(gone).join('.')}';
      }
      painter.dispose();
      return Text.rich(
        TextSpan(
          children: [
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.only(right: _gap),
                child: AppIcon(AppIcons.link, size: _icon, color: muted),
              ),
            ),
            TextSpan(text: text),
          ],
        ),
        textDirection: TextDirection.ltr,
        textAlign: Directionality.of(context) == TextDirection.rtl
            ? TextAlign.right
            : TextAlign.left,
        style: style,
      );
    },
  );
}

/// Tells a bubble that is as wide as its content how wide a card wants to be.
/// The card itself can not: it looks at its room first.
class _Width extends SingleChildRenderObjectWidget {
  const _Width({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderWidth();
}

class _RenderWidth extends RenderProxyBox {
  @override
  double computeMinIntrinsicWidth(double height) => 0;

  @override
  double computeMaxIntrinsicWidth(double height) => AppLinkCard.width;

  // A column asks for it on the way to its width, and uses it for nothing: a
  // card fills no room.
  @override
  double computeMinIntrinsicHeight(double width) => 0;

  @override
  double computeMaxIntrinsicHeight(double width) => 0;
}
