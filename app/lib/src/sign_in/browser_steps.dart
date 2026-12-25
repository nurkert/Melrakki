// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../browser/browser_trips.dart';
import '../shared/failure_text.dart';
import 'browser_sign_in_controller.dart';

/// What the browser shows on the way back.
ReturnPage returnPage(AppLocalizations texts) => ReturnPage(
  title: texts.returnTitle(Brand.shortName),
  done: texts.returnDone(Brand.shortName),
  wrong: texts.returnWrong(Brand.shortName),
);

/// Why the browser has not signed anybody in, or null.
String? browserProblem(AppLocalizations texts, BrowserSignInState state) =>
    state.hasNoBrowser
    ? texts.browserNone
    : state.failure == null
    ? null
    : texts.failure(state.failure!);

/// Shows [browserProblem], if there is one.
class BrowserProblem extends ConsumerWidget {
  const BrowserProblem({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final problem = browserProblem(texts, ref.watch(browserSignInProvider));
    if (problem == null) return const SizedBox();
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: AppNotice(
        icon: AppIcon(AppIcons.warning),
        tone: AppNoticeTone.warning,
        text: problem,
      ),
    );
  }
}

/// While somebody is busy in the browser: how to find the page again, and the
/// way out. Then for a moment that it goes on.
class BrowserWait extends ConsumerWidget {
  const BrowserWait({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final state = ref.watch(browserSignInProvider);
    final browser = ref.read(browserSignInProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Center(child: AppSpinner()),
        const SizedBox(height: 26),
        if (state.isBusy)
          Semantics(
            liveRegion: true,
            child: Text(
              texts.browserFinishing,
              textAlign: TextAlign.center,
              style: theme.text(AppTextSizes.body),
            ),
          )
        else ...[
          const BrowserProblem(),
          Center(
            child: Wrap(
              alignment: WrapAlignment.center,
              spacing: 10,
              runSpacing: 10,
              children: [
                AppButton(
                  label: texts.cancel,
                  onPressed: () => unawaited(browser.cancel()),
                ),
                AppButton(
                  label: texts.browserAgain,
                  autofocus: true,
                  onPressed: () => unawaited(browser.openAgain()),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
