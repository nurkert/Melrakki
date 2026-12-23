// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../shared/chat_texts.dart';

/// Says who cannot read along: in full the first time, afterwards on one line
/// that opens the explanation. Its key says whom it is about.
class IssueNote extends ConsumerStatefulWidget {
  IssueNote({required this.chatId, required this.issues})
    : super(key: ValueKey('$chatId ${_about(issues)}'));

  final String chatId;
  final List<RecipientIssue> issues;

  static String _about(List<RecipientIssue> issues) =>
      [for (final issue in issues) '${issue.userId} ${issue.problem.name}']
          .join(' ');

  @override
  ConsumerState<IssueNote> createState() => _IssueNoteState();
}

class _IssueNoteState extends ConsumerState<IssueNote> {
  late bool _isFull;

  @override
  void initState() {
    super.initState();
    final store = ref.read(localStoreProvider);
    final name = 'issues:${widget.chatId}';
    final about = IssueNote._about(widget.issues);
    _isFull = store[name] != about;
    store[name] = about;
  }

  String _text(AppLocalizations texts, Iterable<RecipientIssue> issues) => [
    for (final issue in issues)
      issue.problem == RecipientProblem.noKeys
          ? texts.issueNoKeys(texts.person(issue.name, issue.userId))
          : texts.issueUnconfirmed(texts.person(issue.name, issue.userId)),
  ].join('\n');

  Future<void> _explain(AppLocalizations texts) => showAppDialog<void>(
    context,
    closeLabel: texts.close,
    builder: (context) => AppDialog(
      title: texts.issueTitle,
      closeLabel: texts.close,
      child: Text(
        _text(texts, widget.issues),
        style: AppTheme.of(context).text(AppTextSizes.body),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: _isFull
          ? AppNotice(
              icon: AppIcon(AppIcons.info),
              title: texts.issueTitle,
              // More would push the messages off the screen.
              text: _text(texts, widget.issues.take(3)),
              actions: [
                AppButton(
                  label: texts.issueSeen,
                  onPressed: () => setState(() => _isFull = false),
                ),
              ],
            )
          : AppNoticeLine(
              icon: AppIcon(AppIcons.info),
              text: texts.issueTitle,
              onPressed: () => unawaited(_explain(texts)),
            ),
    );
  }
}
