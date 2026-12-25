// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../shared/action_button.dart';
import '../shared/picture.dart';
import 'setup_controller.dart';

/// From the first start to a vault, one question at a time.
class SetupScreen extends ConsumerStatefulWidget {
  const SetupScreen({super.key});

  @override
  ConsumerState<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends ConsumerState<SetupScreen> {
  // Here and not in the steps, so that going back loses nothing.
  final _first = TextEditingController();
  final _second = TextEditingController();
  final _typedKey = TextEditingController();
  final _secondFocus = FocusNode();

  @override
  void dispose() {
    for (final field in [_first, _second, _typedKey]) {
      field
        ..clear()
        ..dispose();
    }
    _secondFocus.dispose();
    super.dispose();
  }

  SetupController get _setup => ref.read(setupProvider.notifier);

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(setupProvider);
    final texts = AppLocalizations.of(context);
    AppPage page(SetupStep step) => switch (step) {
      SetupStep.welcome => AppPage(
        key: ValueKey(step),
        picture: pictureFor(AppScene.welcome),
        title: texts.welcomeTitle(Brand.shortName),
        text: texts.welcomeText,
        children: [
          Center(
            child: AppButton(
              label: texts.welcomeBegin,
              kind: AppButtonKind.primary,
              autofocus: true,
              onPressed: _setup.begin,
            ),
          ),
          if (_setup.offersWorkplace) ...[
            const SizedBox(height: 12),
            Center(
              child: AppButton(
                label: texts.workplaceBegin,
                kind: AppButtonKind.quiet,
                onPressed: _setup.beginWorkplace,
              ),
            ),
          ],
        ],
      ),
      SetupStep.workplace => _workplace(texts, state),
      SetupStep.passphrase => _passphrase(texts, state),
      SetupStep.showKey => AppPage(
        key: ValueKey(step),
        leading: const BackCorner(),
        width: 460,
        title: texts.setupKeyTitle,
        text: texts.setupKeyText(Brand.shortName),
        children: [
          AppKeySheet(text: state.recoveryKey!.text, label: texts.recoveryKey),
          const SizedBox(height: 14),
          Text(
            texts.setupKeyKeep,
            textAlign: TextAlign.center,
            style: AppTheme.of(context).text(
              AppTextSizes.small,
              color: AppTheme.of(context).colors.textMuted,
            ),
          ),
          const SizedBox(height: 22),
          Center(
            child: AppButton(
              label: texts.setupKeyWritten,
              kind: AppButtonKind.primary,
              autofocus: true,
              onPressed: _setup.keyWritten,
            ),
          ),
        ],
      ),
      SetupStep.confirmKey => _confirm(texts, state),
    };
    return AppPageStack(
      onBack: state.isBusy ? null : _setup.back,
      pages: [for (final step in state.path) page(step)],
    );
  }

  AppPage _workplace(AppLocalizations texts, SetupState state) {
    final theme = AppTheme.of(context);
    Widget note(String text) => Text(
      text,
      style: theme.text(AppTextSizes.small, color: theme.colors.textMuted),
    );
    return AppPage(
      key: const ValueKey(SetupStep.workplace),
      leading: const BackCorner(),
      width: 460,
      title: texts.workplaceTitle,
      text: texts.workplaceText(Brand.shortName),
      children: [
        AppNotice(
          icon: AppIcon(AppIcons.warning),
          tone: AppNoticeTone.warning,
          title: texts.workplaceUnfinishedTitle,
          text: texts.workplaceUnfinishedText(Brand.shortName),
        ),
        const SizedBox(height: 24),
        // Read aloud as the name of the choices.
        ExcludeSemantics(
          child: Text(
            texts.workplaceDays,
            style: theme.text(AppTextSizes.body, weight: FontWeight.w600),
          ),
        ),
        const SizedBox(height: 4),
        note(texts.workplaceFixed(texts.lockUseKey, texts.lockErase)),
        const SizedBox(height: 8),
        AppChoices<KeptDays>(
          label: texts.workplaceDays,
          value: state.days,
          onChanged: _setup.keepFor,
          choices: [
            for (final kept in KeptDays.values)
              (value: kept, title: texts.workplaceKept(kept.days), text: null),
          ],
        ),
        const SizedBox(height: 14),
        note(texts.workplaceLimit(Brand.shortName)),
        const SizedBox(height: 26),
        Center(
          child: AppButton(
            // Without the keyboard: in a small window it lies below, and Enter
            // would go past what nobody has seen.
            label: texts.next,
            kind: AppButtonKind.primary,
            onPressed: _setup.daysChosen,
          ),
        ),
      ],
    );
  }

  AppPage _passphrase(AppLocalizations texts, SetupState state) {
    void choose() => _setup.choosePassphrase(_first.text, _second.text);
    return AppPage(
      key: const ValueKey(SetupStep.passphrase),
      leading: const BackCorner(),
      title: texts.setupPassTitle,
      text: texts.setupPassText(Brand.shortName),
      children: [
        AppTextField(
          label: texts.passphrase,
          controller: _first,
          hint: texts.setupPassAdvice,
          error: state.problem == SetupProblem.passphraseTooShort
              ? texts.setupPassShort(SetupController.shortestPassphrase)
              : null,
          revealLabel: texts.reveal,
          concealLabel: texts.conceal,
          autofocus: true,
          onSubmitted: (_) => _secondFocus.requestFocus(),
        ),
        const SizedBox(height: 18),
        AppTextField(
          label: texts.setupPassRepeat,
          controller: _second,
          focusNode: _secondFocus,
          error: state.problem == SetupProblem.passphrasesDiffer
              ? texts.setupPassDiffer
              : null,
          revealLabel: texts.reveal,
          concealLabel: texts.conceal,
          action: TextInputAction.done,
          onSubmitted: (_) => choose(),
        ),
        if (_setup.offersDevice) ...[
          const SizedBox(height: 18),
          AppSwitchRow(
            label: texts.setupDevice,
            hint: texts.setupDeviceHint,
            value: state.withDevice,
            onChanged: _setup.useDevice,
          ),
        ],
        const SizedBox(height: 26),
        Center(
          child: AppButton(
            label: texts.next,
            kind: AppButtonKind.primary,
            onPressed: choose,
          ),
        ),
      ],
    );
  }

  AppPage _confirm(AppLocalizations texts, SetupState state) {
    void confirm() => unawaited(_setup.confirm(_typedKey.text));
    return AppPage(
      key: const ValueKey(SetupStep.confirmKey),
      leading: const BackCorner(),
      width: 460,
      title: texts.setupConfirmTitle,
      text: texts.setupConfirmText,
      children: [
        RecoveryKeyField(
          controller: _typedKey,
          enabled: !state.isBusy,
          error: switch (state.problem) {
            SetupProblem.keyDiffers => texts.setupConfirmDiffers,
            SetupProblem.deviceUnlock => texts.setupDeviceFailed,
            SetupProblem.creation => texts.setupCreateFailed,
            _ => null,
          },
          onSubmitted: confirm,
        ),
        const SizedBox(height: 26),
        Center(
          child: AppButton(
            label: texts.setupCreate,
            kind: AppButtonKind.primary,
            busy: state.isBusy,
            onPressed: confirm,
          ),
        ),
      ],
    );
  }
}

/// Where somebody types a recovery key from paper.
class RecoveryKeyField extends StatelessWidget {
  const RecoveryKeyField({
    super.key,
    required this.controller,
    required this.onSubmitted,
    this.enabled = true,
    this.error,
  });

  final TextEditingController controller;
  final VoidCallback onSubmitted;
  final bool enabled;
  final String? error;

  @override
  Widget build(BuildContext context) => AppTextField(
    label: AppLocalizations.of(context).recoveryKey,
    controller: controller,
    maxLines: 3,
    autofocus: true,
    enabled: enabled,
    error: error,
    capitalization: TextCapitalization.characters,
    // Without this it would offer to correct the groups.
    keyboardType: TextInputType.visiblePassword,
    action: TextInputAction.done,
    formatters: [RecoveryKeyFormatter()],
    onSubmitted: (_) => onSubmitted(),
  );
}

/// Shows what is typed as on the paper: capitals in groups of four.
class RecoveryKeyFormatter extends TextInputFormatter {
  static const _characters = 52;
  static final _ignored = RegExp(r'[^0-9A-Za-z]');

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue old,
    TextEditingValue now,
  ) {
    if (now.composing.isValid && !now.composing.isCollapsed) return now;
    String clean(String text) => text.replaceAll(_ignored, '').toUpperCase();
    final all = clean(now.text);
    // More than a key is left as it is, so that the error is visible.
    if (all.length > _characters) return now;
    String grouped(String text) => [
      for (var i = 0; i < text.length; i += 4)
        text.substring(i, (i + 4).clamp(0, text.length)),
    ].join('-');
    final before = clean(
      now.text.substring(0, now.selection.end.clamp(0, now.text.length)),
    ).length;
    final hyphens = before == 0 ? 0 : (before - 1) ~/ 4;
    return TextEditingValue(
      text: grouped(all),
      selection: TextSelection.collapsed(offset: before + hyphens),
    );
  }
}
