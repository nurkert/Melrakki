// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';

void main() => runApp(const App());

/// Root of the interface. Screens arrive with stage 1a.
class App extends StatelessWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context) {
    final dark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    return ColoredBox(color: (dark ? AppColors.dark : AppColors.light).window);
  }
}
