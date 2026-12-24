// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../shared/failure_text.dart';

/// The way to the page of the server for the account. Whoever signs in in the
/// browser changes password and devices there. The address comes from the
/// server, so it is shown before it is opened.
class AccountPageDialog extends ConsumerStatefulWidget {
  const AccountPageDialog({super.key});

  @override
  ConsumerState<AccountPageDialog> createState() => _AccountPageDialogState();
}

class _AccountPageDialogState extends ConsumerState<AccountPageDialog> {
  Uri? _page;
  String? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_find());
  }

  Future<void> _find() async {
    Uri? page;
    final problem = await problemIn(
      () async => page = await ref.read(accountProvider).accountPage(),
    );
    if (!mounted) return;
    setState(() {
      _page = page;
      _problem = problem == null
          ? null
          : AppLocalizations.of(context).problem(problem);
    });
  }

  Future<void> _open(Uri page) async {
    final isOpen = await ref.read(openLinkProvider)(page);
    if (!mounted) return;
    if (isOpen) return Navigator.pop(context);
    setState(() => _problem = AppLocalizations.of(context).browserNone);
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final page = _page;
    return AppDialog(
      title: texts.accountPage,
      closeLabel: texts.close,
      actions: [
        AppButton(label: texts.cancel, onPressed: () => Navigator.pop(context)),
        if (page != null)
          AppButton(
            label: texts.approveOpen,
            kind: AppButtonKind.primary,
            autofocus: true,
            onPressed: () => unawaited(_open(page)),
          )
        else if (_problem != null)
          AppButton(
            label: texts.tryAgain,
            kind: AppButtonKind.primary,
            onPressed: () {
              setState(() => _problem = null);
              unawaited(_find());
            },
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 18),
            child: Text(
              texts.accountPageText,
              style: AppTheme.of(context).text(AppTextSizes.body),
            ),
          ),
          if (page != null) ...[
            AppFact(label: texts.linkServer, value: page.host),
            const SizedBox(height: 14),
            AppFact(label: texts.linkAddress, value: '$page'),
          ] else if (_problem == null)
            const Center(child: AppSpinner()),
          if (_problem case final problem?) ...[
            if (page != null) const SizedBox(height: 14),
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: problem,
            ),
          ],
        ],
      ),
    );
  }
}
