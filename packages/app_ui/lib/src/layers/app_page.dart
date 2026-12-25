// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import '../window/app_window_frame.dart';
import 'app_glass.dart';

/// One question or notice on an otherwise empty screen: locked, set-up,
/// sign-in, or the pane without an open conversation.
class AppPage extends StatelessWidget {
  const AppPage({
    super.key,
    this.picture,
    required this.title,
    this.text,
    this.children = const [],
    this.leading,
    this.width = 400,
  });

  /// The place for a picture. Decoration for screen readers.
  final Widget? picture;
  final String title;
  final String? text;
  final List<Widget> children;

  /// In the upper corner, such as the way back.
  final Widget? leading;
  final double width;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final media = MediaQuery.of(context);
    return ColoredBox(
      color: theme.colors.window,
      child: Stack(
        children: [
          Positioned.fill(
            child: LayoutBuilder(
              builder: (context, box) => SingleChildScrollView(
                padding:
                    media.padding +
                    EdgeInsets.only(bottom: media.viewInsets.bottom) +
                    EdgeInsets.fromLTRB(
                      24,
                      leading == null ? 32 : 72,
                      24,
                      leading == null ? 32 : 40,
                    ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight:
                        (box.maxHeight -
                                media.padding.vertical -
                                media.viewInsets.bottom -
                                (leading == null ? 64 : 112))
                            .clamp(0, double.infinity),
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: width),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (picture != null) ...[
                            ExcludeSemantics(child: Center(child: picture)),
                            const SizedBox(height: 28),
                          ],
                          Semantics(
                            header: true,
                            child: Text(
                              title,
                              textAlign: TextAlign.center,
                              style: theme.text(
                                AppTextSizes.display,
                                weight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (text != null) ...[
                            const SizedBox(height: 8),
                            Text(
                              text!,
                              textAlign: TextAlign.center,
                              style: theme.text(
                                AppTextSizes.title,
                                color: theme.colors.textMuted,
                              ),
                            ),
                          ],
                          if (children.isNotEmpty) const SizedBox(height: 28),
                          ...children,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (media.padding.top > 0 || leading != null)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              // Nothing scrolls behind the way back. The page begins below.
              child: leading == null
                  ? AppScrollEdge(covered: media.padding.top)
                  : AppScrollEdge(covered: media.padding.top + 54, fade: 16),
            ),
          if (leading != null)
            Positioned(
              top: 0,
              left: media.padding.left,
              right: media.padding.right,
              child: AppWindowRow(
                padding: const EdgeInsetsDirectional.only(start: 14)
                    .resolve(Directionality.of(context)),
                child: leading!,
              ),
            ),
        ],
      ),
    );
  }
}

enum AppNoticeTone { info, warning }

/// Something the person should know, in the place where it matters.
class AppNotice extends StatelessWidget {
  const AppNotice({
    super.key,
    required this.icon,
    required this.text,
    this.title,
    this.tone = AppNoticeTone.info,
    this.actions = const [],
  });

  final Widget icon;
  final String? title;
  final String text;
  final AppNoticeTone tone;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    return Semantics(
      container: true,
      liveRegion: tone == AppNoticeTone.warning,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
        decoration: BoxDecoration(
          color: colors.card,
          borderRadius: theme.radius(AppRadii.l),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: IconTheme(
                data: IconThemeData(
                  size: AppTextSizes.heading,
                  color: tone == AppNoticeTone.warning
                      ? colors.warning
                      : colors.textMuted,
                ),
                child: icon,
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (title != null)
                    Text(
                      title!,
                      style: theme.text(
                        AppTextSizes.body,
                        weight: FontWeight.w600,
                      ),
                    ),
                  Text(
                    text,
                    style: theme.text(
                      AppTextSizes.small,
                      color: colors.textMuted,
                    ),
                  ),
                  if (actions.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Wrap(spacing: 8, runSpacing: 6, children: actions),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A notice on one line that opens the rest, because it was read before or
/// there is no room for more. A warning is as clear as the text around it.
class AppNoticeLine extends StatelessWidget {
  const AppNoticeLine({
    super.key,
    required this.icon,
    required this.text,
    required this.onPressed,
    this.tone = AppNoticeTone.info,
    this.isTight = false,
  });

  final Widget icon;
  final String text;

  /// Null if the line says everything.
  final VoidCallback? onPressed;
  final AppNoticeTone tone;

  /// Never more than one line, however long the text is.
  final bool isTight;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final warns = tone == AppNoticeTone.warning;
    // With very large text the words need the room more.
    final leadsOn =
        isTight &&
        onPressed != null &&
        MediaQuery.textScalerOf(context).scale(1) <= 1.5;
    Widget line({required bool isHovered}) => Container(
      padding: EdgeInsetsDirectional.fromSTEB(12, 6, isTight ? 10 : 14, 6),
      decoration: BoxDecoration(
        color: isHovered
            ? Color.alphaBlend(colors.hover, colors.card)
            : colors.card,
        borderRadius: theme.radius(AppRadii.full),
      ),
      child: Row(
        mainAxisSize: warns && isTight ? MainAxisSize.max : MainAxisSize.min,
        children: [
          IconTheme(
            data: IconThemeData(
              size: AppTextSizes.title,
              color: warns ? colors.warning : colors.textMuted,
            ),
            child: icon,
          ),
          const SizedBox(width: 7),
          Flexible(
            fit: warns && isTight ? FlexFit.tight : FlexFit.loose,
            child: Text(
              text,
              maxLines: isTight ? 1 : null,
              overflow: isTight ? TextOverflow.ellipsis : null,
              style: warns
                  ? theme.text(AppTextSizes.small, weight: FontWeight.w600)
                  : theme.text(AppTextSizes.small, color: colors.textMuted),
            ),
          ),
          if (leadsOn) ...[
            const SizedBox(width: 4),
            AppIcon(
              AppIcons.chevron,
              size: AppTextSizes.body,
              color: warns ? colors.text : colors.textMuted,
              mirrored: true,
            ),
          ],
        ],
      ),
    );
    return Semantics(
      liveRegion: warns,
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        heightFactor: 1,
        child: onPressed == null
            ? line(isHovered: false)
            : AppPressable(
                onPressed: onPressed,
                minSize: isTouchPlatform ? AppControlSizes.touch : 0,
                builder: (context, state) => line(isHovered: state.hovered),
              ),
      ),
    );
  }
}

/// A value with its name, to read and compare.
class AppFact extends StatelessWidget {
  const AppFact({super.key, required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: theme.text(
                AppTextSizes.small,
                color: theme.colors.textMuted,
              ),
            ),
            Text(value, style: theme.text(AppTextSizes.body)),
          ],
        ),
      ),
    );
  }
}

/// A key to write down, in groups with their number, so that nobody loses the
/// place.
class AppKeySheet extends StatelessWidget {
  const AppKeySheet({super.key, required this.text, required this.label});

  /// Groups separated by hyphens.
  final String text;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: label,
      child: Container(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
        decoration: BoxDecoration(
          color: colors.card,
          borderRadius: theme.radius(AppRadii.xl),
        ),
        child: Wrap(
          spacing: 8,
          runSpacing: 12,
          alignment: WrapAlignment.center,
          children: [
            for (final (i, group) in text.split('-').indexed)
              Semantics(
                container: true,
                // Letter by letter, as it has to be written.
                label: '${i + 1}: ${group.split('').join(' ')}',
                excludeSemantics: true,
                child: SizedBox(
                  width: MediaQuery.textScalerOf(context)
                      .scale(AppTextSizes.title * 4.6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Expanded(
                        flex: 2,
                        child: Text(
                          '${i + 1}',
                          textAlign: TextAlign.end,
                          style: theme.text(
                            AppTextSizes.caption,
                            color: colors.textMuted,
                          ),
                        ),
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        flex: 5,
                        child: Text(
                          group,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.visible,
                          style: theme
                              .text(AppTextSizes.title, weight: FontWeight.w600)
                              .copyWith(
                                // A fixed width tells I, l and 1 apart.
                                fontFamily: 'Menlo',
                                fontFamilyFallback: const [
                                  'Consolas',
                                  'DejaVu Sans Mono',
                                  'Liberation Mono',
                                  'monospace',
                                ],
                                letterSpacing: 1,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                  FontFeature.slashedZero(),
                                ],
                              ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
