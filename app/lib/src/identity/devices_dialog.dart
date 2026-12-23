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

/// Everywhere the account is signed in.
class DevicesDialog extends ConsumerStatefulWidget {
  const DevicesDialog({super.key});

  @override
  ConsumerState<DevicesDialog> createState() => _DevicesDialogState();
}

class _DevicesDialogState extends ConsumerState<DevicesDialog> {
  List<OwnDevice>? _devices;
  AccountFailure? _failure;
  bool _isBusy = false;

  /// The device that somebody is about to sign out.
  OwnDevice? _leaving;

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
    final isDone = await _run(
      () => _identity.signOutDevice(device.id, approve: approveIn(context)),
    );
    if (!mounted || !isDone) return;
    setState(() => _leaving = null);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final leaving = _leaving;
    return AppDialog(
      title: leaving == null ? texts.devicesTitle : texts.deviceSignOutTitle,
      closeLabel: texts.close,
      actions: [
        if (leaving != null) ...[
          AppButton(
            label: texts.cancel,
            autofocus: true,
            onPressed: _isBusy
                ? null
                : () => setState(() {
                    _leaving = null;
                    _failure = null;
                  }),
          ),
          AppButton(
            label: texts.deviceSignOut,
            kind: AppButtonKind.danger,
            busy: _isBusy,
            onPressed: () => unawaited(_signOut(leaving)),
          ),
        ] else if (_devices == null && _failure != null)
          AppButton(label: texts.tryAgain, onPressed: () => unawaited(_load())),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              leaving == null ? texts.devicesText : texts.deviceSignOutText,
              style: theme.text(AppTextSizes.body),
            ),
          ),
          if (leaving != null) ...[
            const SizedBox(height: 14),
            _fact(texts, leaving),
          ],
          if (_failure case final failure?) ...[
            const SizedBox(height: 14),
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: texts.failure(failure),
            ),
          ],
          if (leaving == null)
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

  /// Two devices can have the same name, and anyone can choose one.
  Widget _fact(AppLocalizations texts, OwnDevice device) => AppFact(
    label: [
      if (device.isThis) texts.deviceThis,
      device.isConfirmed ? texts.deviceConfirmed : texts.deviceUnconfirmed,
      if (device.lastUse case final lastUse? when !device.isThis)
        texts.deviceLastUse(texts.listTime(context, lastUse, DateTime.now())),
    ].join(' · '),
    value: '${texts.device(device)}\n${foreignId(device.id)}',
  );

  Widget _device(AppLocalizations texts, OwnDevice device) {
    final canCompare =
        ref.watch(identityStatusProvider.select((s) => s.isComplete)) &&
        !device.isThis &&
        !device.isConfirmed &&
        device.canCompare;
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
                AppButton(
                  label: texts.compareTitle,
                  onPressed: _isBusy ? null : () => unawaited(_compare(device)),
                ),
              AppButton(
                label: texts.deviceSignOut,
                onPressed: _isBusy
                    ? null
                    : () => setState(() {
                        _leaving = device;
                        _failure = null;
                      }),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
