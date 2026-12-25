// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../shared/chat_texts.dart';
import 'composer_bars.dart';

/// Some of those who get the messages cannot read along.
ComposerBar? issueBar(WidgetRef ref, String chatId) {
  final issues = [
    for (final issue in ref.watch(timelineProvider(chatId)).issues)
      if (issue.problem != RecipientProblem.identityChanged) issue,
  ];
  if (issues.isEmpty) return null;
  return (
    rank: BarRank.people,
    bar: AppComposerBar(
      id: 'issues ${IssueNote.about(issues)}',
      name: AppLocalizations.of(ref.context).issueTitle,
      room: 120 + 54.0 * issues.take(IssueNote.named).length,
      build: (context, {required isTight}) =>
          IssueNote(chatId: chatId, issues: issues, isTight: isTight),
    ),
  );
}

/// Says who cannot read along: in full the first time, afterwards on one line
/// that opens the explanation.
class IssueNote extends ConsumerStatefulWidget {
  const IssueNote({
    super.key,
    required this.chatId,
    required this.issues,
    required this.isTight,
  });

  final String chatId;
  final List<RecipientIssue> issues;
  final bool isTight;

  /// More would push the messages off the screen.
  static const named = 3;

  static String about(List<RecipientIssue> issues) =>
      [for (final issue in issues) '${issue.userId} ${issue.problem.name}']
          .join(' ');

  @override
  ConsumerState<IssueNote> createState() => _IssueNoteState();
}

class _IssueNoteState extends ConsumerState<IssueNote> {
  late final _store = ref.read(localStoreProvider);
  late final _name = 'issues:${widget.chatId}';
  late final _about = IssueNote.about(widget.issues);
  late bool _isFull = _store[_name] != _about;

  /// Once it was there in full, a line is enough the next time.
  void _keep() => _store[_name] = _about;

  String _text(AppLocalizations texts, Iterable<RecipientIssue> issues) => [
    for (final issue in issues)
      issue.problem == RecipientProblem.noKeys
          ? texts.issueNoKeys(texts.person(issue.name, issue.userId))
          : texts.issueUnconfirmed(texts.person(issue.name, issue.userId)),
  ].join('\n');

  Future<void> _explain(AppLocalizations texts) {
    _keep();
    setState(() => _isFull = false);
    return showAppDialog<void>(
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
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    if (!_isFull || widget.isTight) {
      return AppNoticeLine(
        icon: AppIcon(AppIcons.info),
        isTight: widget.isTight,
        text: texts.issueTitle,
        onPressed: () => unawaited(_explain(texts)),
      );
    }
    // The area may still find out that there is no room for it.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _isFull && !widget.isTight) _keep();
        });
      })
      ..scheduleFrame();
    return AppNotice(
      icon: AppIcon(AppIcons.info),
      title: texts.issueTitle,
      text: _text(texts, widget.issues.take(IssueNote.named)),
      actions: [
        AppButton(
          label: texts.issueSeen,
          onPressed: () => setState(() => _isFull = false),
        ),
      ],
    );
  }
}
