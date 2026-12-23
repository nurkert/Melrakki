// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../shared/failure_text.dart';
import '../shared/picture.dart';

/// While the app starts, and over everything while it is in the background.
class CoverScreen extends StatelessWidget {
  const CoverScreen({super.key});

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: AppTheme.of(context).colors.window,
    child: Center(child: pictureFor(AppScene.locked)),
  );
}

class InUseScreen extends StatelessWidget {
  const InUseScreen({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return AppPage(
      picture: pictureFor(AppScene.locked),
      title: texts.inUseTitle(Brand.shortName),
      text: texts.inUseText,
      children: [
        Center(
          child: AppButton(
            label: texts.tryAgain,
            kind: AppButtonKind.primary,
            autofocus: true,
            onPressed: onRetry,
          ),
        ),
      ],
    );
  }
}

class StartFailedScreen extends StatelessWidget {
  const StartFailedScreen({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return AppPage(
      picture: pictureFor(AppScene.locked),
      title: texts.startFailedTitle(Brand.shortName),
      text: texts.startFailedText(Brand.shortName),
      children: [
        Center(
          child: AppButton(
            label: texts.tryAgain,
            kind: AppButtonKind.primary,
            autofocus: true,
            onPressed: onRetry,
          ),
        ),
      ],
    );
  }
}

class AccountNotOpenedScreen extends StatelessWidget {
  const AccountNotOpenedScreen({
    super.key,
    required this.failure,
    required this.onRetry,
    required this.onLock,
  });

  final AccountFailure failure;
  final Future<void> Function() onRetry;
  final Future<void> Function() onLock;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return AppPage(
      picture: pictureFor(AppScene.locked),
      title: texts.accountFailedTitle,
      text: texts.failure(failure),
      children: [
        Center(
          child: AppButton(
            label: texts.tryAgain,
            kind: AppButtonKind.primary,
            autofocus: true,
            onPressed: () => unawaited(onRetry()),
          ),
        ),
        Center(
          child: AppButton(
            label: texts.actionLock,
            kind: AppButtonKind.quiet,
            onPressed: () => unawaited(onLock()),
          ),
        ),
      ],
    );
  }
}
