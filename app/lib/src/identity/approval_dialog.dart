// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../chats/session_providers.dart';

/// Asks above [context] what the server wants to know.
Approve approveIn(BuildContext context) => (request) async {
  if (!context.mounted) return null;
  return showAppDialog<String>(
    context,
    closeLabel: AppLocalizations.of(context).close,
    builder: (_) => ApprovalDialog(request: request),
  );
};

/// The account password once more, or a page of the server. Its address is
/// shown first and only a press opens it.
class ApprovalDialog extends ConsumerStatefulWidget {
  const ApprovalDialog({super.key, required this.request});

  final ApprovalRequest request;

  @override
  ConsumerState<ApprovalDialog> createState() => _ApprovalDialogState();
}

class _ApprovalDialogState extends ConsumerState<ApprovalDialog> {
  final _password = TextEditingController();
  bool _wasOpened = false;
  bool _hasFailed = false;

  @override
  void dispose() {
    _password
      ..clear()
      ..dispose();
    super.dispose();
  }

  Future<void> _open(Uri page) async {
    final isOpen = await ref.read(openLinkProvider)(page);
    if (!mounted) return;
    setState(() {
      _wasOpened = _wasOpened || isOpen;
      _hasFailed = !isOpen;
    });
  }

  void _give() {
    if (_password.text.isNotEmpty) Navigator.pop(context, _password.text);
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final ApprovalRequest(:page, :isLasting, :happensThere, :isRepeated) =
        widget.request;
    // The page opens in another app, and leaving this one ends the set-up.
    final endsHere = page != null && ref.watch(closesWhenLeftProvider);
    return AppDialog(
      title: texts.approveTitle,
      closeLabel: texts.close,
      actions: [
        if (page == null) ...[
          AppButton(
            label: texts.cancel,
            onPressed: () => Navigator.pop(context),
          ),
          AppButton(
            label: texts.next,
            kind: AppButtonKind.primary,
            onPressed: _give,
          ),
        ] else if (endsHere && !isLasting)
          AppButton(
            label: texts.cancel,
            autofocus: true,
            onPressed: () => Navigator.pop(context),
          )
        else ...[
          AppButton(
            label: texts.approveOpen,
            kind: _wasOpened ? AppButtonKind.secondary : AppButtonKind.primary,
            onPressed: () => unawaited(_open(page)),
          ),
          AppButton(
            label: happensThere ? texts.approveThere : texts.approveDone,
            kind: _wasOpened ? AppButtonKind.primary : AppButtonKind.secondary,
            onPressed: _wasOpened ? () => Navigator.pop(context, 'done') : null,
          ),
        ],
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 18),
            child: Text(
              page == null
                  ? texts.approvePassword
                  : happensThere
                  ? texts.approvePageThere
                  : !endsHere
                  ? texts.approvePage
                  : isLasting
                  ? texts.approvePageTwice
                  : texts.approvePageElsewhere,
              style: theme.text(AppTextSizes.body),
            ),
          ),
          if (page == null)
            AppTextField(
              label: texts.password,
              controller: _password,
              hint: texts.signInPasswordHint(Brand.shortName),
              error: isRepeated ? texts.approvePasswordWrong : null,
              revealLabel: texts.reveal,
              concealLabel: texts.conceal,
              autofocus: true,
              action: TextInputAction.done,
              autofillHints: const [AutofillHints.password],
              onSubmitted: (_) => _give(),
            )
          else ...[
            AppFact(label: texts.linkServer, value: page.host),
            const SizedBox(height: 14),
            AppFact(label: texts.linkAddress, value: '$page'),
            if (isRepeated || _hasFailed) ...[
              const SizedBox(height: 14),
              AppNotice(
                icon: AppIcon(AppIcons.warning),
                tone: AppNoticeTone.warning,
                text: _hasFailed
                    ? texts.failureUnexpected
                    : happensThere
                    ? texts.approvePageStill
                    : texts.approvePageWrong,
              ),
            ],
          ],
        ],
      ),
    );
  }
}
