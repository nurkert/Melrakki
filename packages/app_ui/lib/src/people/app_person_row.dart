// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../controls/app_choices.dart';
import '../controls/app_pressable.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// Somebody, or something somebody wrote, in the list of a dialog.
class AppPersonRow extends StatelessWidget {
  const AppPersonRow({
    super.key,
    this.avatar,
    required this.title,
    this.text,
    this.note,
    this.isChosen,
    this.isWhole = false,
    this.isNext = false,
    this.focusNode,
    this.actions = const [],
    this.onPressed,
  });

  final Widget? avatar;
  final String title;

  /// Below the title, up to three lines if it can be pressed.
  final String? text;

  /// Never cuts [text]: the end of an ID says whose it is.
  final bool isWhole;

  /// Such as a time, at the end of the line.
  final String? note;

  /// For choosing several: a check at the end of the line. Null shows none.
  final bool? isChosen;

  /// What Enter in the field above takes.
  final bool isNext;
  final FocusNode? focusNode;

  /// Below the text.
  final List<Widget> actions;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final content = Row(
      crossAxisAlignment: text == null || isChosen != null
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        if (avatar != null) ...[avatar!, const SizedBox(width: 12)],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: double.infinity,
                // With large text the note goes below.
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 10,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.text(
                        AppTextSizes.body,
                        weight: FontWeight.w600,
                      ),
                    ),
                    if (note != null)
                      Text(
                        note!,
                        style: theme.text(
                          AppTextSizes.caption,
                          color: colors.textMuted,
                        ),
                      ),
                  ],
                ),
              ),
              if (text != null)
                Text(
                  text!,
                  maxLines: onPressed == null || isWhole ? null : 3,
                  overflow: onPressed == null || isWhole
                      ? null
                      : TextOverflow.ellipsis,
                  style: theme.text(
                    AppTextSizes.small,
                    color: colors.textMuted,
                  ),
                ),
            ],
          ),
        ),
        if (isChosen != null) ...[
          const SizedBox(width: 12),
          AppCheckMark(isOn: isChosen!),
        ],
      ],
    );
    Widget padded(Color? ground) => Container(
      constraints: const BoxConstraints(minHeight: AppControlSizes.touch),
      padding: EdgeInsets.symmetric(horizontal: 8, vertical: theme.space(7)),
      alignment: AlignmentDirectional.centerStart,
      decoration: BoxDecoration(
        color: ground,
        borderRadius: theme.radius(AppRadii.m),
      ),
      child: content,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        onPressed == null
            ? MergeSemantics(child: padded(null))
            : AppPressable(
                onPressed: onPressed,
                focusNode: focusNode,
                selected: isChosen,
                radius: AppRadii.m,
                shrinks: false,
                builder: (context, state) => padded(
                  state.hovered || state.pressed || isNext
                      ? colors.hover
                      : null,
                ),
              ),
        if (actions.isNotEmpty)
          Padding(
            padding: EdgeInsetsDirectional.only(start: avatar == null ? 4 : 46),
            child: Wrap(spacing: 4, children: actions),
          ),
      ],
    );
  }
}

/// Names a part of a dialog.
class AppSectionLabel extends StatelessWidget {
  const AppSectionLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(8, theme.space(16), 8, 4),
      child: Semantics(
        header: true,
        child: Text(
          text,
          style: theme.text(
            AppTextSizes.small,
            weight: FontWeight.w600,
            color: theme.colors.textMuted,
          ),
        ),
      ),
    );
  }
}
