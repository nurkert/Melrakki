// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

/// Reports the height of [child] when it changes, or when [of] does.
class AppMeasured extends StatefulWidget {
  const AppMeasured({
    super.key,
    required this.onHeight,
    this.of,
    required this.child,
  });

  /// What is measured. Something else is reported even if it is as high.
  final Object? of;
  final ValueChanged<double> onHeight;
  final Widget child;

  @override
  State<AppMeasured> createState() => _AppMeasuredState();
}

class _AppMeasuredState extends State<AppMeasured> {
  double _height = 0;

  void _measure() {
    if (!mounted) return;
    final height = context.size?.height ?? 0;
    if (height == _height) return;
    _height = height;
    widget.onHeight(height);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  @override
  void didUpdateWidget(AppMeasured old) {
    super.didUpdateWidget(old);
    if (old.of == widget.of) return;
    _height = 0;
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<SizeChangedLayoutNotification>(
        onNotification: (_) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
          return true;
        },
        child: SizeChangedLayoutNotifier(child: widget.child),
      );
}
