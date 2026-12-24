// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:flutter/widgets.dart';

import '../controls/app_button.dart';
import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../icons/icons.g.dart';
import '../layers/app_glass.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_text_input.dart' show isTouchPlatform;

/// Above the field: which message is answered or changed. It rises when it
/// comes. With [actions] something is wrong with that message, and [text] says
/// what.
class AppReplyBar extends StatefulWidget {
  const AppReplyBar({
    super.key,
    required this.icon,
    required this.title,
    required this.text,
    required this.closeLabel,
    required this.onClose,
    this.onPressed,
    this.actions = const [],
  });

  final AppIconData icon;
  final String title;
  final String text;
  final String closeLabel;
  final VoidCallback onClose;

  /// Leads to the message.
  final VoidCallback? onPressed;

  /// What can be done now.
  final List<Widget> actions;

  @override
  State<AppReplyBar> createState() => _AppReplyBarState();
}

class _AppReplyBarState extends State<AppReplyBar>
    with SingleTickerProviderStateMixin {
  late final _rise = AnimationController(
    vsync: this,
    duration: AppDurations.base,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_rise.isCompleted) return;
    AppTheme.of(context).reduceMotion
        ? _rise.value = 1
        : unawaited(_rise.forward());
  }

  @override
  void dispose() {
    _rise.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final warns = widget.actions.isNotEmpty;
    return AnimatedBuilder(
      animation: _rise,
      builder: (context, child) {
        final value = Curves.easeOutCubic.transform(_rise.value);
        return Opacity(
          opacity: value,
          child: Transform.translate(
            offset: Offset(0, 14 * (1 - value)),
            child: child,
          ),
        );
      },
      child: Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: AppGlass(
          radius: AppRadii.xl,
          isSolid: true,
          padding: const EdgeInsetsDirectional.fromSTEB(16, 6, 6, 6),
          child: Row(
            children: [
              AppIcon(
                warns ? AppIcons.warning : widget.icon,
                size: AppTextSizes.title,
                color: warns ? colors.warning : colors.textMuted,
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    MouseRegion(
                      cursor: widget.onPressed == null
                          ? MouseCursor.defer
                          : SystemMouseCursors.click,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        excludeFromSemantics: true,
                        onTap: widget.onPressed,
                        child: Semantics(
                          liveRegion: warns,
                          child: MergeSemantics(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  widget.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.text(
                                    AppTextSizes.small,
                                    weight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  widget.text,
                                  maxLines: warns ? 3 : 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.text(
                                    AppTextSizes.small,
                                    color: colors.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (warns)
                      // The room around the words of a link starts earlier.
                      Transform.translate(
                        offset: const Offset(-6, 0),
                        child: Wrap(spacing: 14, children: widget.actions),
                      ),
                  ],
                ),
              ),
              AppIconButton(
                icon: AppIcon(AppIcons.close),
                label: widget.closeLabel,
                touch: isTouchPlatform,
                onPressed: widget.onClose,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
