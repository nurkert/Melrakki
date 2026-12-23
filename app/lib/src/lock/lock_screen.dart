// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart' show Slot;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../setup/setup_screen.dart';
import '../shared/picture.dart';
import 'unlock_controller.dart';

class LockScreen extends ConsumerStatefulWidget {
  const LockScreen({super.key, required this.ways});

  final Set<Slot> ways;

  @override
  ConsumerState<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends ConsumerState<LockScreen> {
  final _passphrase = TextEditingController();
  final _passphraseFocus = FocusNode();
  final _recoveryKey = TextEditingController();
  late bool _withKey = !widget.ways.contains(Slot.passphrase);

  @override
  void dispose() {
    _passphrase
      ..clear()
      ..dispose();
    _recoveryKey
      ..clear()
      ..dispose();
    _passphraseFocus.dispose();
    super.dispose();
  }

  UnlockController get _unlock => ref.read(unlockProvider.notifier);

  Future<void> _tryPassphrase() async {
    await _unlock.withPassphrase(_passphrase.text);
    if (!mounted) return;
    // Selected, so that typing replaces it and looking at it is still possible.
    _passphrase.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _passphrase.text.length,
    );
    _passphraseFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final state = ref.watch(unlockProvider);
    final theme = AppTheme.of(context);
    return AppPage(
      picture: pictureFor(AppScene.locked),
      width: _withKey ? 460 : 360,
      title: texts.lockTitle(Brand.shortName),
      text: _withKey ? texts.lockKeyText : texts.lockText,
      children: [
        ..._withKey ? _keyForm(texts, state) : _passphraseForm(texts, state),
        const SizedBox(height: 12),
        if (widget.ways.contains(Slot.device))
          Center(
            child: AppButton(
              label: texts.lockOpenDevice,
              icon: AppIcon(AppIcons.fingerprint),
              onPressed: state.isBusy
                  ? null
                  : () => unawaited(_unlock.withDevice()),
            ),
          ),
        if (_withKey
            ? widget.ways.contains(Slot.passphrase)
            : widget.ways.contains(Slot.recovery))
          Center(
            child: AppButton(
              label: _withKey ? texts.lockUsePassphrase : texts.lockUseKey,
              kind: AppButtonKind.quiet,
              onPressed: state.isBusy
                  ? null
                  : () => setState(() => _withKey = !_withKey),
            ),
          ),
        if (_withKey)
          Center(
            child: AppButton(
              label: texts.lockErase,
              kind: AppButtonKind.quiet,
              onPressed: state.isBusy
                  ? null
                  : () => unawaited(_askToErase(context, texts)),
            ),
          ),
        if (state.problem case UnlockProblem.eraseFailed)
          Semantics(
            liveRegion: true,
            child: Text(
              texts.eraseFailed,
              textAlign: TextAlign.center,
              style: theme.text(
                AppTextSizes.small,
                color: theme.colors.warning,
              ),
            ),
          ),
      ],
    );
  }

  String? _problem(AppLocalizations texts, UnlockProblem? problem) =>
      switch (problem) {
        UnlockProblem.wrongPassphrase => texts.lockWrongPassphrase,
        UnlockProblem.wrongRecoveryKey => texts.lockWrongKey,
        UnlockProblem.deviceRefused => texts.lockDeviceRefused,
        UnlockProblem.slotUnusable => texts.lockSlotUnusable,
        UnlockProblem.unexpected => texts.lockUnexpected,
        UnlockProblem.eraseFailed || null => null,
      };

  List<Widget> _passphraseForm(AppLocalizations texts, UnlockState state) {
    final mustWait = state.wait > Duration.zero;
    // Rounded up: at "0:00" it goes on.
    final seconds = (state.wait.inMilliseconds / 1000).ceil();
    final time = '${seconds ~/ 60}:${'${seconds % 60}'.padLeft(2, '0')}';
    return [
      AppTextField(
        key: const ValueKey('passphrase'),
        label: texts.passphrase,
        controller: _passphrase,
        focusNode: _passphraseFocus,
        autofocus: true,
        error: mustWait ? texts.lockWait(time) : _problem(texts, state.problem),
        revealLabel: texts.reveal,
        concealLabel: texts.conceal,
        action: TextInputAction.done,
        onSubmitted: (_) {
          if (!mustWait) unawaited(_tryPassphrase());
        },
      ),
      const SizedBox(height: 22),
      Center(
        child: AppButton(
          label: texts.lockOpen,
          kind: AppButtonKind.primary,
          busy: state.isBusy,
          onPressed: mustWait ? null : () => unawaited(_tryPassphrase()),
        ),
      ),
    ];
  }

  List<Widget> _keyForm(AppLocalizations texts, UnlockState state) {
    void open() => unawaited(_unlock.withRecoveryKey(_recoveryKey.text));
    return [
      RecoveryKeyField(
        key: const ValueKey('recovery key'),
        controller: _recoveryKey,
        error: _problem(texts, state.problem),
        onSubmitted: open,
      ),
      const SizedBox(height: 22),
      Center(
        child: AppButton(
          label: texts.lockOpen,
          kind: AppButtonKind.primary,
          busy: state.isBusy,
          onPressed: open,
        ),
      ),
    ];
  }

  Future<void> _askToErase(BuildContext context, AppLocalizations texts) async {
    final sure = await showAppDialog<bool>(
      context,
      closeLabel: texts.close,
      builder: (_) => const _EraseDialog(),
    );
    if (sure ?? false) await _unlock.erase();
  }
}

/// The last way out. It takes reading and typing a word, so that nobody gets
/// here by a wrong click.
class _EraseDialog extends StatefulWidget {
  const _EraseDialog();

  @override
  State<_EraseDialog> createState() => _EraseDialogState();
}

class _EraseDialogState extends State<_EraseDialog> {
  final _word = TextEditingController();

  @override
  void dispose() {
    _word.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    return ValueListenableBuilder(
      valueListenable: _word,
      builder: (context, value, _) {
        final matches =
            value.text.trim().toUpperCase() == texts.eraseWord.toUpperCase();
        return AppDialog(
          title: texts.eraseTitle,
          closeLabel: texts.close,
          actions: [
            AppButton(
              label: texts.cancel,
              onPressed: () => Navigator.pop(context, false),
            ),
            AppButton(
              label: texts.lockErase,
              kind: AppButtonKind.danger,
              onPressed: matches ? () => Navigator.pop(context, true) : null,
            ),
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  texts.eraseText,
                  style: theme.text(AppTextSizes.body),
                ),
              ),
              const SizedBox(height: 20),
              AppTextField(
                label: texts.eraseField(texts.eraseWord),
                controller: _word,
                autofocus: true,
                action: TextInputAction.done,
              ),
            ],
          ),
        );
      },
    );
  }
}
