// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';

import 'l10n/generated/app_localizations.dart';
import 'src/brand.g.dart';
import 'src/window/window_frame.dart';

void main() => runApp(const App());

/// Root of the interface. Screens arrive with stage 1a.
class App extends StatefulWidget {
  const App({super.key});

  @override
  State<App> createState() => _AppState();
}

class _AppState extends State<App> {
  final _registry = ActionRegistry();

  @override
  Widget build(BuildContext context) => WidgetsApp(
    title: Brand.name,
    color: AppColors.light.accent,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    debugShowCheckedModeBanner: false,
    builder: (context, _) => AppTheme(
      child: ActionScope(
        registry: _registry,
        keymap: Keymap.defaults,
        child: WindowFrame(
          child: Builder(
            builder: (context) => ColoredBox(
              color: AppTheme.of(context).colors.window,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ),
    ),
  );
}
