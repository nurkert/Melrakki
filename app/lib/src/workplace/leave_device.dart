// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../lock/erase_dialog.dart';
import '../shared/failure_text.dart';
import 'kept_chats.dart';

/// The usual way to leave a workplace device: signs out, so that the account
/// no longer lists it, and erases everything here. If signing out fails, the
/// dialog says why, and the next press goes on without it.
class LeaveDeviceDialog extends ConsumerStatefulWidget {
  const LeaveDeviceDialog({super.key});

  @override
  ConsumerState<LeaveDeviceDialog> createState() => _LeaveDeviceDialogState();
}

class _LeaveDeviceDialogState extends ConsumerState<LeaveDeviceDialog> {
  AccountFailure? _failure;
  bool _isBusy = false;

  Future<void> _leave() async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    // Goes on when this dialog is gone, as it is after signing out.
    final erase = ref.read(eraseDeviceProvider);
    final account = ref.read(accountProvider);
    final known = _failure;
    if (known == null || known == AccountFailure.keysNotBackedUp) {
      final failure = await failureIn(
        () => account.signOut(loseKeys: known != null),
      );
      // Without the page nobody knows what is left to decide.
      if (failure != null) {
        if (!mounted) return;
        return setState(() {
          _failure = failure;
          _isBusy = false;
        });
      }
    }
    await erase();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    // Once that has failed, the dialog no longer promises it.
    final signsOut =
        _failure == null || _failure == AccountFailure.keysNotBackedUp;
    return EraseDialog(
      text: signsOut
          ? '${texts.leaveDeviceSignOut} ${texts.leaveDeviceText}'
          : texts.leaveDeviceText,
      label: signsOut ? texts.leaveDevice : texts.lockErase,
      warning: switch (_failure) {
        null => null,
        AccountFailure.keysNotBackedUp => texts.signOutKeysText,
        final failure => '${texts.failure(failure)} ${texts.leaveDeviceListed}',
      },
      isBusy: _isBusy,
      onErase: () => unawaited(_leave()),
    );
  }
}
