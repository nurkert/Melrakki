// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';

import 'l10n/generated/app_localizations.dart';
import 'src/brand.g.dart';

void main() => runApp(const App());

/// Root of the interface. Screens arrive with stage 1a.
class App extends StatelessWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context) => WidgetsApp(
    title: Brand.name,
    color: AppColors.light.accent,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    debugShowCheckedModeBanner: false,
    builder: (context, _) {
      final dark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
      return ColoredBox(
        color: (dark ? AppColors.dark : AppColors.light).window,
        child: const SizedBox.expand(),
      );
    },
  );
}
