// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';
import 'approval_dialog.dart';
import 'comparison_dialog.dart';
import 'identity_providers.dart';
import 'identity_texts.dart';
import 'owner_question.dart';

enum _Page { signOut, owner, takeBack }

/// Everywhere the account is signed in, and what each device gets from here.
class DevicesDialog extends ConsumerStatefulWidget {
  const DevicesDialog({super.key});

  @override
  ConsumerState<DevicesDialog> createState() => _DevicesDialogState();
}

class _DevicesDialogState extends ConsumerState<DevicesDialog> {
  List<OwnDevice>? _devices;
  AccountFailure? _failure;
  bool _isBusy = false;

  /// The page above the list, and the device it is about.
  (_Page, OwnDevice)? _page;

  /// Chosen on [_Page.owner], but not said yet.
  bool? _isMine;

  OwnIdentity get _identity => ref.read(accountProvider).ownIdentity;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<bool> _run(Future<void> Function() action) async {
    setState(() {
      _isBusy = true;
      _failure = null;
    });
    final failure = await failureIn(action);
    if (!mounted) return false;
    setState(() {
      _isBusy = false;
      _failure = failure;
    });
    return failure == null;
  }

  Future<void> _load() async {
    List<OwnDevice>? devices;
    await _run(() async => devices = await _identity.devices());
    if (mounted && devices != null) setState(() => _devices = devices);
  }

  Future<void> _compare(OwnDevice device) async {
    IdentityComparison? comparison;
    await _run(() async {
      comparison = await _identity.compareDevice(device.id);
    });
    if (!mounted || comparison == null) return;
    await showComparison(context, comparison!);
    if (mounted) await _load();
  }

  Future<void> _signOut(OwnDevice device) async {
    final approve = approveIn(context);
    List<OwnDevice>? left;
    final isDone = await _run(() async {
      try {
        await _identity.signOutDevice(device.id, approve: approve);
      } catch (_) {
        // It is still there, but may get less from now on.
        await failureIn(() async => left = await _identity.devices());
        rethrow;
      }
    });
    if (!mounted) return;
    if (isDone) {
      _show(null);
      return _load();
    }
    final devices = left;
    if (devices == null) return;
    final now = devices.where((d) => d.id == device.id).firstOrNull;
    setState(() {
      _devices = devices;
      _page = now == null ? null : (_Page.signOut, now);
    });
  }

  Future<void> _setOwner(OwnDevice device, {required bool isMine}) async {
    final isDone = await _run(
      () => _identity.setOwner(device.id, isMine: isMine),
    );
    if (!mounted || !isDone) return;
    _show(null);
    await _load();
  }

  void _show((_Page, OwnDevice)? page) => setState(() {
    _page = page;
    _isMine = null;
    _failure = null;
  });

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final page = _page;
    final (title, text) = switch (page) {
      null => (texts.devicesTitle, texts.devicesText),
      (_Page.signOut, _) => (texts.deviceSignOutTitle, texts.deviceSignOutText),
      (_Page.owner, _) => (texts.ownerQuestion, texts.ownerListed),
      (_Page.takeBack, _) => (
        texts.ownerTakeBackTitle,
        texts.ownerTakeBackText,
      ),
    };
    return AppDialog(
      // Each page begins at its top.
      key: ValueKey(page?.$1),
      title: title,
      closeLabel: texts.close,
      actions: [
        if (page != null)
          AppButton(
            label: texts.cancel,
            autofocus: true,
            onPressed: _isBusy ? null : () => _show(null),
          ),
        ...switch (page) {
          null => [
            if (_devices == null && _failure != null)
              AppButton(
                label: texts.tryAgain,
                onPressed: () => unawaited(_load()),
              ),
          ],
          (_Page.signOut, final device) => [
            AppButton(
              label: texts.deviceSignOut,
              kind: AppButtonKind.danger,
              busy: _isBusy,
              onPressed: () => unawaited(_signOut(device)),
            ),
          ],
          (_Page.owner, final device) => [
            AppButton(
              label: texts.identityDone,
              kind: AppButtonKind.primary,
              busy: _isBusy,
              onPressed: switch (_isMine) {
                null => null,
                final isMine => () => unawaited(
                  _setOwner(device, isMine: isMine),
                ),
              },
            ),
          ],
          (_Page.takeBack, final device) => [
            AppButton(
              label: texts.ownerTakeBack,
              kind: AppButtonKind.primary,
              busy: _isBusy,
              onPressed: () => unawaited(_setOwner(device, isMine: false)),
            ),
          ],
        },
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(text, style: theme.text(AppTextSizes.body)),
          ),
          if (page case (final kind, final device)) ...[
            const SizedBox(height: 14),
            _fact(texts, device),
            if (kind == _Page.owner) ...[
              const SizedBox(height: 14),
              OwnerQuestion(
                isMine: _isMine,
                onChanged: _isBusy
                    ? null
                    : (isMine) => setState(() => _isMine = isMine),
              ),
            ],
          ],
          if (_failure case final failure?) ...[
            const SizedBox(height: 14),
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: texts.failure(failure),
            ),
          ],
          if (page == null)
            if (_devices case final devices?)
              for (final device in devices) ...[
                const SizedBox(height: 18),
                _device(texts, device),
              ]
            else if (_failure == null) ...[
              const SizedBox(height: 18),
              const Center(child: AppSpinner()),
            ],
        ],
      ),
    );
  }

  Widget _fact(AppLocalizations texts, OwnDevice device) => AppFact(
    label: [
      if (device.isThis) texts.deviceThis,
      device.isConfirmed ? texts.deviceConfirmed : texts.deviceUnconfirmed,
      if (device.isConfirmed && !device.isThis)
        device.isFull
            ? texts.deviceFull
            : device.asksOwner
            ? texts.deviceNewOnly
            : texts.deviceNotCompared,
      if (device.lastUse case final lastUse? when !device.isThis)
        texts.deviceLastUse(texts.listTime(context, lastUse, DateTime.now())),
    ].join(' · '),
    value: texts.device(device.name, device.id),
  );

  Widget _device(AppLocalizations texts, OwnDevice device) {
    // Without the secrets this device has nothing to give or to refuse.
    final canDecide =
        ref.watch(identityStatusProvider.select((s) => s.isComplete)) &&
        !device.isThis;
    // Also a confirmed one, as long as this device did not see it itself.
    final canCompare =
        canDecide && !device.isFull && !device.asksOwner && device.canCompare;
    AppButton button(String label, VoidCallback onPressed) =>
        AppButton(label: label, onPressed: _isBusy ? null : onPressed);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _fact(texts, device),
        if (!device.isThis) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (canCompare)
                button(texts.compareTitle, () => unawaited(_compare(device))),
              if (canDecide && device.asksOwner)
                button(texts.ownerTitle, () => _show((_Page.owner, device))),
              if (canDecide && device.isFull)
                button(
                  texts.ownerTakeBack,
                  () => _show((_Page.takeBack, device)),
                ),
              button(texts.deviceSignOut, () => _show((_Page.signOut, device))),
            ],
          ),
        ],
      ],
    );
  }
}
