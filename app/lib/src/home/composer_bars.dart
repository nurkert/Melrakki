// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/drafts.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../identity/identity_providers.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';
import 'identity_dialog.dart';

/// What stands above the field, and in which order. Only the first is shown,
/// see "Around the field" in DESIGN.md.
///
/// A name is no setting and may change.
enum BarRank {
  /// Nothing can be sent until somebody has decided something.
  blocked,

  /// The recording ends soon. Nothing else here goes by itself.
  limit,

  /// Something did not go out.
  notSent,

  /// What the text answers or changes.
  target,

  /// What the text will bring along.
  preview,

  /// A voice message that waits to be sent, or one that has ended by itself.
  recording,

  /// Another version of the text.
  otherDraft,

  /// Who cannot read along, and who is ignored.
  people,

  /// What goes out later.
  scheduled;

  /// Somebody has just begun it, so it is never hidden from them.
  bool get isOwnStep => this == target || this == preview || this == recording;
}

typedef ComposerBar = ({BarRank rank, AppComposerBar bar});

/// Sorted by rank. Within a rank the one that came first in [arrived] stays
/// first, so that nothing pushes away what somebody reads.
List<ComposerBar> orderBars(
  Iterable<ComposerBar> bars, {
  List<String> arrived = const [],
}) {
  int age(ComposerBar bar) {
    final at = arrived.indexOf(bar.bar.id);
    return at < 0 ? arrived.length : at;
  }

  final all = bars.indexed.toList()
    ..sort((a, b) {
      final byRank = a.$2.rank.index.compareTo(b.$2.rank.index);
      if (byRank != 0) return byRank;
      final byAge = age(a.$2).compareTo(age(b.$2));
      return byAge != 0 ? byAge : a.$1.compareTo(b.$1);
    });
  return [for (final (_, bar) in all) bar];
}

/// What Esc lets go of, one at a time. Menus and dialogs have closed before.
enum EscapeStep { panel, bars, preview, target, find, lane }

/// The first of what is there now.
EscapeStep? nextEscape(Set<EscapeStep> there) =>
    EscapeStep.values.where(there.contains).firstOrNull;

/// The chat in which everything above the field is shown.
final openBarsProvider = NotifierProvider<OpenBars, String?>(OpenBars.new);

final class OpenBars extends Notifier<String?> {
  @override
  String? build() {
    ref.watch(userIdProvider);
    return null;
  }

  void open(String chatId) => state = chatId;

  void close(String chatId) {
    // The chat may go together with everything else.
    if (ref.mounted && state == chatId) state = null;
  }
}

/// What can be done about a notice.
typedef BarWay = ({String label, VoidCallback go});

/// All of a notice of which there was room for one line only.
void showNotice(
  BuildContext context, {
  required String title,
  required String text,
  List<BarWay> ways = const [],
}) {
  final close = AppLocalizations.of(context).close;
  unawaited(
    showAppDialog<void>(
      context,
      closeLabel: close,
      builder: (context) => AppDialog(
        title: title,
        closeLabel: close,
        actions: [
          for (final way in ways)
            AppButton(
              label: way.label,
              onPressed: () {
                Navigator.pop(context);
                way.go();
              },
            ),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            text,
            style: AppTheme.of(context).text(AppTextSizes.body),
          ),
        ),
      ),
    ),
  );
}

/// A bar that says something. On one line it opens the whole.
ComposerBar noticeBar(
  BarRank rank, {
  required String id,
  required AppIconData icon,
  required String title,
  required String text,
  AppNoticeTone tone = AppNoticeTone.info,
  List<BarWay> ways = const [],

  /// Not where [text] says it all.
  bool showsTitle = true,

  /// For one line, where the [title] is too long to end in time. It has to be
  /// understood without the rest.
  String? line,
}) => (
  rank: rank,
  bar: AppComposerBar(
    id: id,
    name: title,
    warns: tone == AppNoticeTone.warning,
    build: (context, {required isTight}) => isTight
        ? AppNoticeLine(
            icon: AppIcon(icon),
            tone: tone,
            isTight: true,
            text: line ?? (showsTitle ? title : text),
            onPressed: () =>
                showNotice(context, title: title, text: text, ways: ways),
          )
        : AppNotice(
            icon: AppIcon(icon),
            tone: tone,
            title: showsTitle ? title : null,
            text: text,
            actions: [
              for (final way in ways)
                AppButton(label: way.label, onPressed: way.go),
            ],
          ),
  ),
);

/// Somebody has a new identity, and nothing is sent until that is checked.
ComposerBar? identityBar(WidgetRef ref, String chatId) {
  final changed = ref
      .watch(timelineProvider(chatId))
      .changedIdentities
      .firstOrNull;
  if (changed == null) return null;
  final texts = AppLocalizations.of(ref.context);
  final isOwn = changed.userId == ref.read(accountProvider).identity?.userId;
  return noticeBar(
    BarRank.blocked,
    id: 'identity ${changed.userId}',
    icon: AppIcons.warning,
    tone: AppNoticeTone.warning,
    title: isOwn
        ? texts.identityOwnTitle
        : texts.identityTitle(texts.person(changed.name, changed.userId)),
    text: texts.identityNotice,
    line: texts.barIdentity,
    ways: [
      (
        label: texts.identityReview,
        go: isOwn
            ? ref.read(identityPageProvider.notifier).open
            : () => unawaited(
                showAppDialog<void>(
                  ref.context,
                  closeLabel: texts.close,
                  builder: (_) =>
                      IdentityDialog(chatId: chatId, userId: changed.userId),
                ),
              ),
      ),
    ],
  );
}

/// The text in the field could not be stored for sending. The title says what
/// the text is, because the answer or edit itself waits behind this.
ComposerBar? failureBar(WidgetRef ref, String chatId, {VoidCallback? onAgain}) {
  final drafts = ref.read(draftsProvider);
  final failure = drafts.failureOf(chatId);
  if (failure == null) return null;
  final texts = AppLocalizations.of(ref.context);
  final use = drafts.targetOf(chatId)?.use;
  return noticeBar(
    BarRank.notSent,
    id: 'failure',
    icon: AppIcons.warning,
    tone: AppNoticeTone.warning,
    title: switch (use) {
      null => texts.barNotSent,
      DraftUse.reply => texts.barAnswerNotSent,
      DraftUse.edit => texts.barChangeNotSaved,
    },
    line: use == DraftUse.edit ? texts.barNotSaved : texts.barNotSent,
    text: texts.failure(failure),
    ways: [if (onAgain != null) (label: texts.tryAgain, go: onAgain)],
  );
}

/// The user ignores the only other person here.
ComposerBar? ignoredBar(
  WidgetRef ref,
  String chatId, {
  required void Function(String text) onProblem,
}) {
  final id = ref.watch(
    chatsProvider.select(
      (chats) => chats.where((c) => c.id == chatId).firstOrNull?.contactId,
    ),
  );
  if (id == null || !ref.watch(ignoredProvider).contains(id)) return null;
  final texts = AppLocalizations.of(ref.context);
  final account = ref.read(accountProvider);
  return noticeBar(
    BarRank.people,
    id: 'ignored',
    icon: AppIcons.eyeOff,
    title: texts.barIgnored,
    text: texts.ignoreNotice,
    showsTitle: false,
    ways: [
      (
        label: texts.ignoreEnd,
        go: () async {
          final problem = await problemIn(() => account.stopIgnoring(id));
          if (problem != null) onProblem(texts.problem(problem));
        },
      ),
    ],
  );
}
