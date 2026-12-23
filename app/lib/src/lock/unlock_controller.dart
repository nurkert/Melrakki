// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_vault/app_vault.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../start/app_controller.dart';

enum UnlockProblem {
  wrongPassphrase,
  wrongRecoveryKey,

  /// Cancelled, or the enrolled biometrics changed.
  deviceRefused,

  /// This way in is damaged or gone.
  slotUnusable,
  eraseFailed,
  unexpected,
}

@immutable
final class UnlockState {
  const UnlockState({
    this.isBusy = false,
    this.problem,
    this.wait = Duration.zero,
  });

  final bool isBusy;
  final UnlockProblem? problem;

  /// How long no passphrase is accepted.
  final Duration wait;
}

final unlockProvider =
    NotifierProvider.autoDispose<UnlockController, UnlockState>(
      UnlockController.new,
    );

final class UnlockController extends Notifier<UnlockState> {
  Timer? _timer;

  @override
  UnlockState build() {
    ref.onDispose(() => _timer?.cancel());
    // Wrong attempts before a restart still count.
    unawaited(Future(_countDown));
    return const UnlockState();
  }

  AppController get _app => ref.read(appControllerProvider.notifier);

  Future<void> withPassphrase(String passphrase) => passphrase.isEmpty
      ? Future.value()
      : _try((vault) => vault.unlockWithPassphrase(passphrase));

  Future<void> withRecoveryKey(String key) =>
      _try((vault) => vault.unlockWithRecoveryKey(key));

  Future<void> withDevice() => _try((vault) => vault.unlockWithDevice());

  Future<void> erase() async {
    if (state.isBusy) return;
    state = const UnlockState(isBusy: true);
    try {
      await _app.erase();
    } catch (_) {
      if (ref.mounted) {
        state = const UnlockState(problem: UnlockProblem.eraseFailed);
      }
    }
  }

  Future<void> _try(Future<VaultSession> Function(Vault vault) open) async {
    if (state.isBusy) return;
    state = UnlockState(isBusy: true, wait: state.wait);
    UnlockProblem? problem;
    try {
      await _app.unlock(open);
    } on TooManyAttempts {
      // The countdown says it.
    } on SlotNotOpened catch (e) {
      problem = switch (e) {
        SlotNotOpened(failure: SlotFailure.missing || SlotFailure.damaged) =>
          UnlockProblem.slotUnusable,
        SlotNotOpened(slot: Slot.passphrase) => UnlockProblem.wrongPassphrase,
        SlotNotOpened(slot: Slot.recovery) => UnlockProblem.wrongRecoveryKey,
        SlotNotOpened(slot: Slot.device) => UnlockProblem.deviceRefused,
      };
    } catch (_) {
      problem = UnlockProblem.unexpected;
    }
    if (!ref.mounted) return;
    state = UnlockState(problem: problem, wait: state.wait);
    await _countDown();
  }

  /// Asks the vault each time, so the answer is right after a sleep as well.
  Future<void> _countDown() async {
    _timer?.cancel();
    if (!ref.mounted) return;
    final wait = await _app.vault.passphraseWait();
    if (!ref.mounted) return;
    if (wait != state.wait) {
      state = UnlockState(
        isBusy: state.isBusy,
        problem: state.problem,
        wait: wait,
      );
    }
    if (wait > Duration.zero) {
      _timer = Timer(const Duration(seconds: 1), () => unawaited(_countDown()));
    }
  }
}
