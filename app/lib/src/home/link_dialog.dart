// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';

/// Shows where a link really leads. Only a press here opens it.
class LinkDialog extends ConsumerStatefulWidget {
  const LinkDialog({super.key, required this.address, this.title, this.text});

  final Uri address;

  /// For an address that the app made itself: what it is for, and what follows.
  final String? title;
  final String? text;

  @override
  ConsumerState<LinkDialog> createState() => _LinkDialogState();
}

class _LinkDialogState extends ConsumerState<LinkDialog> {
  bool _hasFailed = false;

  Future<void> _open() async {
    final isOpen = await ref.read(openLinkProvider)(widget.address);
    if (!mounted) return;
    if (isOpen) return Navigator.pop(context);
    setState(() => _hasFailed = true);
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final address = widget.address;
    return AppDialog(
      title: widget.title ?? texts.linkTitle,
      closeLabel: texts.close,
      actions: [
        AppButton(
          label: texts.linkCopy,
          onPressed: () {
            unawaited(Clipboard.setData(ClipboardData(text: '$address')));
            Navigator.pop(context);
          },
        ),
        AppButton(
          label: texts.linkOpen,
          kind: AppButtonKind.primary,
          autofocus: true,
          onPressed: () => unawaited(_open()),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
            child: Text(
              widget.text ??
                  (address.isScheme('https')
                      ? texts.linkText
                      : texts.linkUnencrypted),
              style: theme.text(AppTextSizes.body),
            ),
          ),
          // One for another app names no server.
          if (address.host.isNotEmpty) ...[
            AppFact(label: texts.linkServer, value: address.host),
            const SizedBox(height: 14),
          ],
          AppFact(label: texts.linkAddress, value: '$address'),
          if (_hasFailed) ...[
            const SizedBox(height: 14),
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: texts.failureUnexpected,
            ),
          ],
        ],
      ),
    );
  }
}
