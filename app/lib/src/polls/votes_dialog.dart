// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../messages/poll_view.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';

/// Who voted for what. Every device in the conversation knows it, so it is
/// better shown than kept quiet about. Follows the votes while it is open.
class VotesDialog extends ConsumerStatefulWidget {
  const VotesDialog({
    super.key,
    required this.chatId,
    required this.messageKey,
  });

  final String chatId;
  final String messageKey;

  @override
  ConsumerState<VotesDialog> createState() => _VotesDialogState();
}

class _VotesDialogState extends ConsumerState<VotesDialog> {
  final _people = <String, Person>{};

  /// Their names as they are compared, by the ID. Kept, because there can be
  /// thousands, and every new vote builds this again.
  final _names = <String, String>{};

  /// Whose names were asked for last.
  var _asked = const <String>{};

  PollContent? _pollIn(TimelineView view) =>
      switch (view.find(widget.messageKey)?.content) {
        final PollContent poll => poll,
        _ => null,
      };

  /// Many people can have voted who never wrote, so their names are not here
  /// from the beginning.
  Future<void> _readNames(String pollId, Set<String> ids) async {
    if (ids.every(_asked.contains)) return;
    _asked = ids;
    final polls = ref.read(timelineProvider(widget.chatId).notifier).polls;
    if (polls == null) return;
    try {
      final people = await polls.votersOf(pollId);
      final names = <String, String>{};
      final pauses = WorkPauses();
      for (final MapEntry(key: id, value: person) in people.entries) {
        if (_people[id]?.name == person.name) continue;
        names[id] = comparableName(person.shownName);
        await pauses.pause();
      }
      if (!mounted) return;
      setState(() {
        _people.addAll(people);
        _names.addAll(names);
      });
    } on AccountException {
      // Then their IDs stand there.
      _asked = const {};
    }
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final view = ref.watch(timelineProvider(widget.chatId));
    final ownId = ref.watch(userIdProvider);
    final message = view.find(widget.messageKey);
    final poll = _pollIn(view);
    final tally = poll?.tally;
    if (poll == null || tally == null || tally.isWithheld) {
      return AppDialog(
        title: texts.pollVotesTitle,
        closeLabel: texts.close,
        child: Text(texts.quoteMissing, style: theme.text(AppTextSizes.body)),
      );
    }
    final voters = {for (final ids in tally.voters.values) ...ids};
    scheduleMicrotask(() {
      if (mounted) unawaited(_readNames(message!.id, voters));
    });
    final names = <String, int>{};
    for (final id in voters) {
      names.update(_names[id] ?? '', (n) => n + 1, ifAbsent: () => 1);
    }
    final percent = NumberFormat.percentPattern(texts.localeName);
    final number = NumberFormat.decimalPattern(texts.localeName);
    final quiet = theme.text(AppTextSizes.small, color: theme.colors.textMuted);
    final doubts = remarksOn(texts, poll, isShown: true).doubts;
    // Built as they are scrolled to: there can be thousands.
    final rows = <Widget Function()>[
      () => Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 2),
        child: Text(
          poll.question,
          style: theme.text(AppTextSizes.body, weight: FontWeight.w600),
        ),
      ),
      for (final doubt in doubts)
        () => Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
          child: Text(doubt.text, style: quiet),
        ),
      for (final option in poll.options) ...[
        () => AppSectionLabel(
          [
            texts.said(option.text),
            number.format(tally.countOf(option.id)),
            percent.format(tally.percentOf(option.id) / 100),
            if (tally.isWinner(option.id)) texts.pollSpokenMost,
          ].join(' · '),
        ),
        if (tally.countOf(option.id) == 0)
          () => Padding(
            padding: const EdgeInsets.fromLTRB(8, 2, 8, 2),
            child: Text(texts.pollNobody, style: quiet),
          ),
        for (final id in tally.voters[option.id] ?? const <String>[])
          () => _voter(texts, id, ownId: ownId, names: names, view: view),
      ],
    ];
    return AppDialog(
      title: texts.pollVotesTitle,
      closeLabel: texts.close,
      isList: true,
      child: ListView.builder(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(22, 14, 22, 22),
        itemCount: rows.length,
        itemBuilder: (_, i) => rows[i](),
      ),
    );
  }

  Widget _voter(
    AppLocalizations texts,
    String id, {
    required String? ownId,
    required Map<String, int> names,
    required TimelineView view,
  }) {
    final person = _people[id] ?? Person(id, '');
    final name = person.shownName;
    final isShared =
        (names[_names[id]] ?? 0) > 1 || view.sharedNames.contains(_names[id]);
    return AppPersonRow(
      avatar: AppAvatar(id: id, name: name, size: 32),
      title: id == ownId
          ? texts.you
          : name.isEmpty
          ? foreignId(id)
          : name,
      // The ID tells two people with one name apart.
      text: id != ownId && name.isNotEmpty && isShared ? foreignId(id) : null,
    );
  }
}
