// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../shared/failure_text.dart';
import 'identity_providers.dart';
import 'identity_texts.dart';
import 'owner_question.dart';

Future<void> showComparison(
  BuildContext context,
  IdentityComparison comparison,
) => showAppDialog<void>(
  context,
  closeLabel: AppLocalizations.of(context).close,
  builder: (_) => ComparisonDialog(comparison),
);

/// Leads through one comparison. Closing it ends the comparison. Closing the
/// question whose device it is leaves it without an answer, which gives nothing.
class ComparisonDialog extends ConsumerStatefulWidget {
  const ComparisonDialog(this.comparison, {super.key});

  final IdentityComparison comparison;

  @override
  ConsumerState<ComparisonDialog> createState() => _ComparisonDialogState();
}

class _ComparisonDialogState extends ConsumerState<ComparisonDialog> {
  late final StreamSubscription<void> _states;
  bool _isBusy = false;
  AccountFailure? _failure;

  /// What the user has chosen, but not said yet.
  bool? _isMine;

  IdentityComparison get _comparison => widget.comparison;

  @override
  void initState() {
    super.initState();
    _states = _comparison.states.listen((_) => setState(() => _isBusy = false));
  }

  @override
  void dispose() {
    unawaited(_states.cancel());
    // Does nothing if it is over.
    unawaited(failureIn(_comparison.cancel));
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _isBusy = true;
      _failure = null;
    });
    final failure = await failureIn(action);
    if (!mounted) return;
    setState(() {
      _failure = failure;
      _isBusy = _isBusy && failure == null;
    });
  }

  Future<void> _setOwner(bool isMine) async {
    await _run(() => _comparison.setOwner(isMine: isMine));
    // It may have been closed meanwhile.
    if (!mounted || _failure != null) return;
    if (ModalRoute.of(context)?.isCurrent ?? false) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final state = _comparison.state;
    final asksOwner =
        state == ComparisonState.confirmed && _comparison.asksOwner;
    final lacksSecrets = !ref.watch(
      identityStatusProvider.select(
        (status) => status.isComplete || !status.keepsSecrets,
      ),
    );
    final user = foreignId(_comparison.userId);
    final isOwn = _comparison.isOwnDevice;
    final hasPictures = _comparison.pictures.isNotEmpty;
    final text = switch (state) {
      ComparisonState.asked =>
        isOwn ? texts.compareAskedDevice : texts.compareAskedPerson(user),
      ComparisonState.waiting => texts.compareWaiting,
      ComparisonState.comparing =>
        hasPictures ? texts.comparePictures : texts.compareNumbers,
      ComparisonState.checking => texts.compareChecking,
      ComparisonState.confirmed =>
        !isOwn
            ? texts.compareDonePerson(user)
            : asksOwner
            ? texts.ownerCompared
            : lacksSecrets
            ? texts.compareDoneWaiting
            : texts.compareDoneDevice,
      ComparisonState.cancelled => texts.compareCancelled,
      ComparisonState.mismatch => texts.compareMismatch,
    };
    void leave() => Navigator.pop(context);
    void answer({required bool isSame}) =>
        unawaited(_run(() => _comparison.answer(isSame: isSame)));
    return AppDialog(
      // The question begins at its top, also if the pictures were scrolled.
      key: ValueKey(asksOwner),
      title: asksOwner ? texts.ownerQuestion : texts.compareTitle,
      closeLabel: texts.close,
      actions: switch (state) {
        ComparisonState.asked => [
          // Enter, pressed while writing, must not accept it.
          AppButton(label: texts.cancel, autofocus: true, onPressed: leave),
          AppButton(
            label: texts.compareAccept,
            kind: AppButtonKind.primary,
            busy: _isBusy,
            onPressed: () => unawaited(_run(_comparison.accept)),
          ),
        ],
        ComparisonState.waiting || ComparisonState.checking => [
          AppButton(label: texts.cancel, onPressed: leave),
        ],
        ComparisonState.comparing => [
          AppButton(
            label: texts.compareDifferent,
            onPressed: _isBusy ? null : () => answer(isSame: false),
          ),
          AppButton(
            label: texts.compareSame,
            kind: AppButtonKind.primary,
            busy: _isBusy,
            onPressed: () => answer(isSame: true),
          ),
        ],
        // Nothing has the keyboard, so that Enter answers nothing.
        _ when asksOwner => [
          AppButton(
            label: texts.identityDone,
            kind: AppButtonKind.primary,
            busy: _isBusy,
            onPressed: switch (_isMine) {
              null => null,
              final isMine => () => unawaited(_setOwner(isMine)),
            },
          ),
        ],
        _ => [
          AppButton(
            label: texts.identityDone,
            kind: AppButtonKind.primary,
            autofocus: true,
            onPressed: leave,
          ),
        ],
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (state == ComparisonState.mismatch)
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: text,
            )
          else
            Semantics(
              liveRegion: true,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(text, style: theme.text(AppTextSizes.body)),
              ),
            ),
          if (asksOwner) ...[
            const SizedBox(height: 14),
            AppFact(
              label: texts.ownerDevice,
              value: texts.device(_comparison.deviceName, _comparison.deviceId),
            ),
            const SizedBox(height: 14),
            OwnerQuestion(
              isMine: _isMine,
              onChanged: _isBusy
                  ? null
                  : (isMine) => setState(() => _isMine = isMine),
            ),
          ],
          if (state == ComparisonState.comparing) ...[
            const SizedBox(height: 16),
            hasPictures
                ? AppComparedPictures(texts.pictures(_comparison.pictures))
                : AppKeySheet(
                    text: _comparison.numbers.join('-'),
                    label: texts.compareTitle,
                  ),
          ],
          if (state == ComparisonState.waiting ||
              state == ComparisonState.checking) ...[
            const SizedBox(height: 18),
            const Center(child: AppSpinner()),
          ],
          if (_failure case final failure?) ...[
            const SizedBox(height: 14),
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: texts.failure(failure),
            ),
          ],
        ],
      ),
    );
  }
}

/// Shows what other devices and people ask for, one after the other.
class ComparisonRequests extends ConsumerStatefulWidget {
  const ComparisonRequests({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<ComparisonRequests> createState() => _ComparisonRequestsState();
}

class _ComparisonRequestsState extends ConsumerState<ComparisonRequests> {
  late final StreamSubscription<void> _requests;
  final _waiting = <IdentityComparison>[];
  bool _isShowing = false;

  @override
  void initState() {
    super.initState();
    _requests = ref
        .read(accountProvider)
        .ownIdentity
        .requests
        .listen((request) => unawaited(_show(request)));
  }

  @override
  void dispose() {
    unawaited(_requests.cancel());
    super.dispose();
  }

  Future<void> _show(IdentityComparison request) async {
    // Nobody can fill the screen by asking again and again.
    _waiting
      ..removeWhere((old) => old.userId == request.userId)
      ..add(request);
    if (_isShowing) return;
    _isShowing = true;
    while (_waiting.isNotEmpty && mounted) {
      final next = _waiting.removeAt(0);
      // It may have been taken back meanwhile.
      if (next.state != ComparisonState.asked) continue;
      await showComparison(context, next);
    }
    _isShowing = false;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
