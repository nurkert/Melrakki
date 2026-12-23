// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ui';

import 'package:flutter/widgets.dart';

import '../controls/app_button.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../input/app_text_input.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// Opens [builder] above everything else. Esc, the close button and a click
/// beside it close it.
Future<T?> showAppDialog<T>(
  BuildContext context, {
  required String closeLabel,
  required WidgetBuilder builder,
}) {
  final theme = AppTheme.of(context);
  return showGeneralDialog<T>(
    context: context,
    useRootNavigator: false,
    barrierDismissible: true,
    barrierLabel: closeLabel,
    barrierColor: theme.colors.dialogBackdrop,
    transitionDuration: theme.duration(AppDurations.base),
    pageBuilder: (context, _, _) => builder(context),
    transitionBuilder: (context, animation, _, child) {
      final value = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      final moved = AnimatedBuilder(
        animation: value,
        builder: (context, child) => Transform.translate(
          offset: Offset(0, 24 * (1 - value.value)),
          child: Transform.scale(
            scale: 0.97 + 0.03 * value.value,
            child: child,
          ),
        ),
        child: FadeTransition(opacity: value, child: child),
      );
      if (theme.reduceTransparency) return moved;
      // The background steps back while something is in front of it.
      return AnimatedBuilder(
        animation: value,
        builder: (context, child) => Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(
              child: BackdropFilter(
                filter: ImageFilter.blur(
                  sigmaX: 9 * value.value,
                  sigmaY: 9 * value.value,
                ),
                child: const SizedBox.expand(),
              ),
            ),
            child!,
          ],
        ),
        child: moved,
      );
    },
  );
}

/// The window that [showAppDialog] opens.
class AppDialog extends StatelessWidget {
  const AppDialog({
    super.key,
    required this.title,
    required this.closeLabel,
    required this.child,
    this.actions = const [],
  });

  final String title;
  final String closeLabel;
  final Widget child;

  /// The way on comes last. They stack when they do not fit side by side.
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final media = MediaQuery.of(context);
    return Padding(
      padding: media.viewInsets + media.padding + const EdgeInsets.all(12),
      child: Center(
        child: Semantics(
          scopesRoute: true,
          namesRoute: true,
          explicitChildNodes: true,
          label: title,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 480),
            decoration: BoxDecoration(
              color: theme.colors.dialog,
              borderRadius: theme.radius(AppRadii.xxl),
              boxShadow: theme.shadow(theme.colors.dialogShadow),
            ),
            child: FocusTraversalGroup(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(
                      26,
                      18,
                      16,
                      0,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: ExcludeSemantics(
                            child: Text(
                              title,
                              style: theme.text(
                                AppTextSizes.heading,
                                weight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        AppIconButton(
                          icon: AppIcon(AppIcons.close),
                          label: closeLabel,
                          touch: isTouchPlatform,
                          onPressed: () => Navigator.maybePop(context),
                        ),
                      ],
                    ),
                  ),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(22, 14, 22, 22),
                      child: child,
                    ),
                  ),
                  if (actions.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(22, 0, 22, 22),
                      child: Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 8,
                        runSpacing: 4,
                        children: actions,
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
