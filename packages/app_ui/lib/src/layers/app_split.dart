// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';
import '../window/app_window_frame.dart';

/// A list and what is open in it: side by side where there is room, otherwise
/// one after the other. Both keep their state when the window changes between
/// the two.
class AppSplit extends StatefulWidget {
  const AppSplit({
    super.key,
    required this.list,
    required this.detail,
    required this.empty,
  });

  /// Below this width the two take turns.
  static const breakpoint = 760.0;

  static bool isNarrow(BuildContext context) =>
      MediaQuery.sizeOf(context).width <= breakpoint;

  final Widget list;

  /// Null while nothing is open. Its key says what is open.
  final Widget? detail;

  /// Beside the list while nothing is open.
  final Widget empty;

  @override
  State<AppSplit> createState() => _AppSplitState();
}

class _AppSplitState extends State<AppSplit> {
  final _list = GlobalKey();

  /// A new one for everything that is opened: while one view leaves, the next
  /// is there already.
  var _detail = GlobalKey();

  @override
  void didUpdateWidget(AppSplit old) {
    super.didUpdateWidget(old);
    if (old.detail?.key != widget.detail?.key) _detail = GlobalKey();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final isOpen = widget.detail != null;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final list = KeyedSubtree(key: _list, child: widget.list);
    final detail = isOpen
        ? KeyedSubtree(key: _detail, child: widget.detail!)
        : null;
    if (!AppSplit.isNarrow(context)) {
      return ColoredBox(
        color: colors.window,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(10, 10, 0, 10),
              child: Container(
                width: 308,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: colors.pane,
                  borderRadius: theme.radius(AppRadii.xl),
                ),
                // Only the pane at an edge has to keep clear of it.
                child: MediaQuery.removePadding(
                  context: context,
                  removeRight: !isRtl,
                  removeLeft: isRtl,
                  child: AppWindowColumn(
                    isLeftmost: !isRtl,
                    isRightmost: isRtl,
                    top: 10,
                    child: FocusTraversalGroup(child: list),
                  ),
                ),
              ),
            ),
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeLeft: !isRtl,
                removeRight: isRtl,
                child: AppWindowColumn(
                  isLeftmost: isRtl,
                  isRightmost: !isRtl,
                  child: FocusTraversalGroup(child: detail ?? widget.empty),
                ),
              ),
            ),
          ],
        ),
      );
    }
    return ColoredBox(
      color: colors.window,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Stays, so that coming back finds the same place in it.
          ExcludeSemantics(
            excluding: isOpen,
            child: ExcludeFocus(
              excluding: isOpen,
              child: TickerMode(enabled: !isOpen, child: list),
            ),
          ),
          AnimatedSwitcher(
            duration: theme.duration(AppDurations.base),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            layoutBuilder: (current, previous) => Stack(
              fit: StackFit.expand,
              children: [
                for (final child in previous)
                  IgnorePointer(child: ExcludeFocus(child: child)),
                ?current,
              ],
            ),
            transitionBuilder: (child, animation) => SlideTransition(
              position: Tween(
                begin: const Offset(1, 0),
                end: Offset.zero,
              ).animate(animation),
              textDirection: Directionality.of(context),
              child: child,
            ),
            child: detail == null
                ? const IgnorePointer(
                    key: ValueKey('nothing open'),
                    child: SizedBox.expand(),
                  )
                : ColoredBox(
                    key: widget.detail!.key,
                    color: colors.window,
                    child: detail,
                  ),
          ),
        ],
      ),
    );
  }
}
