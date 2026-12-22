// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// The keys of one shortcut. The texts come translated from the app.
class AppKeyCaps extends StatelessWidget {
  const AppKeyCaps(this.keys, {super.key});

  final List<String> keys;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return Semantics(
      label: keys.join(' '),
      excludeSemantics: true,
      child: Wrap(
        spacing: 3,
        runSpacing: 3,
        children: [
          for (final key in keys)
            Container(
              constraints: const BoxConstraints(minWidth: 24),
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: theme.colors.tint,
                borderRadius: theme.radius(AppRadii.xs),
              ),
              child: Text(
                key,
                textAlign: TextAlign.center,
                style: theme.text(AppTextSizes.small, weight: FontWeight.w600),
              ),
            ),
        ],
      ),
    );
  }
}
