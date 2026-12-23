// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/action_labels.dart';
import '../../l10n/generated/app_localizations.dart';

/// The keys of [action] as they are bound now, for tooltips and hints.
List<String> shortcutOf(BuildContext context, AppAction action) =>
    AppLocalizations.of(context).keys(
      ActionScope.keymapOf(context).comboFor(action),
      onApple: isApplePlatform,
    );

/// An icon that runs an action of the registry, with its name and shortcut.
class ActionButton extends StatelessWidget {
  const ActionButton({
    super.key,
    required this.action,
    required this.icon,
    this.label,
  });

  final AppAction action;
  final AppIconData icon;

  /// Where the name of the action does not say what happens next.
  final String? label;

  @override
  Widget build(BuildContext context) => AppIconButton(
    icon: AppIcon(icon),
    label: label ?? AppLocalizations.of(context).action(action),
    shortcut: isTouchPlatform ? const [] : shortcutOf(context, action),
    touch: isTouchPlatform,
    onPressed: () => ActionScope.registryOf(context).run(action),
  );
}

/// The way back in the corner of a page of an [AppPageStack].
class BackCorner extends StatelessWidget {
  const BackCorner({super.key, this.onPressed});

  /// Null does what the [AppPageStack] around it does.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => AppIconButton(
    icon: AppIcon(AppIcons.back, mirrored: true),
    label: AppLocalizations.of(context).back,
    touch: true,
    onPressed: onPressed ?? AppPageStack.backOf(context),
  );
}
