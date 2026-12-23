// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart' show AccountFailure;
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/new_chat_controller.dart';
import '../shared/failure_text.dart';

class NewChatDialog extends ConsumerStatefulWidget {
  const NewChatDialog({super.key});

  @override
  ConsumerState<NewChatDialog> createState() => _NewChatDialogState();
}

class _NewChatDialogState extends ConsumerState<NewChatDialog> {
  late final _input = ref.read(newChatInputProvider);
  late final _people = TextEditingController(text: _input.people);
  late final _name = TextEditingController(text: _input.name);

  @override
  void initState() {
    super.initState();
    _people.addListener(() => _input.people = _people.text);
    _name.addListener(() => _input.name = _name.text);
  }

  @override
  void dispose() {
    _people.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final isDone = await ref
        .read(newChatProvider.notifier)
        .create(_people.text, name: _name.text);
    if (isDone && mounted) _end();
  }

  /// Closed in any other way, the dialog keeps what was typed for the next
  /// time.
  void _end() {
    _people.clear();
    _name.clear();
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final state = ref.watch(newChatProvider);
    return AppDialog(
      title: texts.newChatTitle,
      closeLabel: texts.close,
      actions: [
        AppButton(label: texts.cancel, onPressed: _end),
        AppButton(
          label: texts.newChatCreate,
          kind: AppButtonKind.primary,
          busy: state.isBusy,
          onPressed: () => unawaited(_create()),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppTextField(
            label: texts.newChatPeople,
            controller: _people,
            hint: texts.newChatPeopleHint,
            placeholder: '@anna:example.org',
            autofocus: true,
            enabled: !state.isBusy,
            keyboardType: TextInputType.emailAddress,
            error: switch (state.problem) {
              NewChatProblem.noPeople => texts.newChatNoPeople,
              NewChatProblem.invalidPerson => texts.newChatInvalid,
              NewChatProblem.onlySelf => texts.newChatSelf,
              NewChatProblem.failed =>
                state.failure == AccountFailure.refused
                    ? texts.newChatRefused
                    : texts.failure(state.failure!),
              null => null,
            },
          ),
          const SizedBox(height: 18),
          AppTextField(
            label: texts.newChatName,
            controller: _name,
            hint: texts.newChatNameHint,
            enabled: !state.isBusy,
            capitalization: TextCapitalization.sentences,
            action: TextInputAction.done,
            onSubmitted: (_) => unawaited(_create()),
          ),
          const SizedBox(height: 18),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(width: 18),
              AppIcon(
                AppIcons.lock,
                size: AppTextSizes.title,
                color: theme.colors.textMuted,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  texts.newChatEncrypted,
                  style: theme.text(
                    AppTextSizes.small,
                    color: theme.colors.textMuted,
                  ),
                ),
              ),
              const SizedBox(width: 18),
            ],
          ),
        ],
      ),
    );
  }
}
