// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// Pictures that two people hold against each other. Every one has its name
/// below, because fonts draw them differently.
class AppComparedPictures extends StatelessWidget {
  const AppComparedPictures(this.pictures, {super.key});

  /// What is drawn, and what it is called.
  final List<(String symbol, String name)> pictures;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    // Room for long names, but always at least two beside each other.
    final width = MediaQuery.textScalerOf(context)
        .scale(AppTextSizes.small * 10);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 18),
      decoration: BoxDecoration(
        color: theme.colors.card,
        borderRadius: theme.radius(AppRadii.xl),
      ),
      child: LayoutBuilder(
        builder: (context, box) => Wrap(
          alignment: WrapAlignment.center,
          spacing: 6,
          runSpacing: 14,
          children: [
            for (final (i, (symbol, name)) in pictures.indexed)
              Semantics(
                container: true,
                label: '${i + 1}: $name',
                excludeSemantics: true,
                child: SizedBox(
                  width: min(width, (box.maxWidth - 6) / 2),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(symbol, style: theme.text(AppTextSizes.hero)),
                      const SizedBox(height: 4),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          name,
                          style: theme.text(
                            AppTextSizes.small,
                            weight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
