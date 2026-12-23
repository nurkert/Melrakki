// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart' show AccountFailure, SignInMethod;
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../chats/session_providers.dart';
import '../shared/action_button.dart';
import '../shared/failure_text.dart';
import '../shared/picture.dart';
import 'sign_in_controller.dart';

/// First the server, then what it asks for.
class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen> {
  final _address = TextEditingController();
  final _user = TextEditingController();
  final _password = TextEditingController();
  final _passwordFocus = FocusNode();

  @override
  void dispose() {
    _password.clear();
    for (final field in [_address, _user, _password]) {
      field.dispose();
    }
    _passwordFocus.dispose();
    super.dispose();
  }

  SignInController get _signIn => ref.read(signInProvider.notifier);

  Future<void> _findServer() async {
    await _signIn.findServer(_address.text);
    if (!mounted) return;
    final state = ref.read(signInProvider);
    if (state.server != null) _user.text = state.user;
  }

  void _submit() {
    if (_user.text.trim().isEmpty || _password.text.isEmpty) return;
    unawaited(_signIn.signIn(user: _user.text, password: _password.text));
  }

  void _back() {
    _password.clear();
    _signIn.back();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final state = ref.watch(signInProvider);
    final error = state.failure == null ? null : texts.failure(state.failure!);
    final server = state.server;
    // With a wrong address, too, nobody answers.
    final serverError = state.failure == AccountFailure.unreachable
        ? texts.signInUnreachable
        : error;
    return PopScope(
      canPop: server == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !state.isBusy) _back();
      },
      child: server == null
          ? AppPage(
              key: const ValueKey('server'),
              title: texts.signInTitle,
              text: texts.signInText,
              children: [
                AppTextField(
                  label: texts.signInAddress,
                  controller: _address,
                  hint: texts.signInAddressHint,
                  error: serverError,
                  autofocus: true,
                  enabled: !state.isBusy,
                  keyboardType: TextInputType.url,
                  action: TextInputAction.done,
                  onSubmitted: (_) => unawaited(_findServer()),
                ),
                const SizedBox(height: 26),
                Center(
                  child: AppButton(
                    label: texts.next,
                    kind: AppButtonKind.primary,
                    busy: state.isBusy,
                    onPressed: () => unawaited(_findServer()),
                  ),
                ),
              ],
            )
          : AppPage(
              key: const ValueKey('password'),
              leading: BackCorner(onPressed: state.isBusy ? null : _back),
              title: texts.signInTitle,
              text: texts.signInAt(foreignName(server.address.authority)),
              children: state.offersPassword
                  ? _passwordForm(texts, state, error)
                  : [
                      AppNotice(
                        icon: AppIcon(AppIcons.info),
                        text: (server.methods.contains(SignInMethod.browser)
                            ? texts.signInBrowserOnly
                            : texts.signInNoWay)(Brand.shortName),
                      ),
                      const SizedBox(height: 26),
                      Center(
                        child: AppButton(
                          label: texts.signInOther,
                          autofocus: true,
                          onPressed: _back,
                        ),
                      ),
                    ],
            ),
    );
  }

  List<Widget> _passwordForm(
    AppLocalizations texts,
    SignInState state,
    String? error,
  ) => [
    AutofillGroup(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppTextField(
            label: texts.signInUser,
            controller: _user,
            autofocus: state.user.isEmpty,
            autofillHints: const [AutofillHints.username],
            onSubmitted: (_) => _passwordFocus.requestFocus(),
          ),
          const SizedBox(height: 18),
          AppTextField(
            label: texts.password,
            controller: _password,
            focusNode: _passwordFocus,
            hint: texts.signInPasswordHint(Brand.shortName),
            error: error,
            autofocus: state.user.isNotEmpty,
            revealLabel: texts.reveal,
            concealLabel: texts.conceal,
            action: TextInputAction.done,
            autofillHints: const [AutofillHints.password],
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
    ),
    const SizedBox(height: 26),
    Center(
      child: AppButton(
        label: texts.signInTitle,
        kind: AppButtonKind.primary,
        busy: state.isBusy,
        onPressed: _submit,
      ),
    ),
  ];
}

/// The server ended the session. What is left here can be deleted now.
class SessionEndedScreen extends ConsumerWidget {
  const SessionEndedScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final (:isBusy, :failure) = ref.watch(sessionRenewalProvider);
    final drafts = ref.watch(draftsProvider).all;
    final user = ref.read(accountProvider).identity?.userId ?? '';
    return AppPage(
      picture: pictureFor(AppScene.locked),
      title: texts.endedTitle,
      text: texts.endedText(foreignId(user)),
      children: [
        if (failure != null) ...[
          AppNotice(
            icon: AppIcon(AppIcons.warning),
            tone: AppNoticeTone.warning,
            text: texts.failure(failure),
          ),
          const SizedBox(height: 20),
        ],
        if (drafts.isNotEmpty) ...[
          Semantics(
            header: true,
            child: Text(
              texts.endedDrafts,
              style: AppTheme.of(context)
                  .text(AppTextSizes.body, weight: FontWeight.w600),
            ),
          ),
          const SizedBox(height: 8),
          for (final draft in drafts) ...[
            AppNotice(
              icon: AppIcon(AppIcons.edit),
              text: draft,
              actions: [
                AppButton(
                  label: texts.copy,
                  onPressed: () =>
                      unawaited(Clipboard.setData(ClipboardData(text: draft))),
                ),
              ],
            ),
            const SizedBox(height: 8),
          ],
          const SizedBox(height: 18),
        ],
        Center(
          child: AppButton(
            label: texts.endedDelete,
            busy: isBusy,
            onPressed: () => unawaited(_askToDelete(context, ref, texts)),
          ),
        ),
      ],
    );
  }

  /// Nobody loses their messages by an Enter that was meant for a text.
  Future<void> _askToDelete(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations texts,
  ) async {
    final deletion = ref.read(sessionRenewalProvider.notifier);
    final sure = await showAppDialog<bool>(
      context,
      closeLabel: texts.close,
      builder: (context) => AppDialog(
        title: texts.endedAskTitle,
        closeLabel: texts.close,
        actions: [
          AppButton(
            label: texts.cancel,
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
          ),
          AppButton(
            label: texts.endedAskDelete,
            kind: AppButtonKind.danger,
            onPressed: () => Navigator.pop(context, true),
          ),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            texts.endedAskText,
            style: AppTheme.of(context).text(AppTextSizes.body),
          ),
        ),
      ),
    );
    if (sure ?? false) await deletion.deleteEnded();
  }
}
