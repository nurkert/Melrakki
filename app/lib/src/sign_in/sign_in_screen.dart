// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart' show AccountFailure, ServerInfo;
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
import '../workplace/kept_chats.dart';
import 'browser_sign_in_controller.dart';
import 'browser_steps.dart';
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
    ref.read(browserSignInProvider.notifier).clearProblem();
    await _signIn.findServer(_address.text);
    if (!mounted) return;
    final state = ref.read(signInProvider);
    if (state.server != null) _user.text = state.user;
  }

  void _submit() {
    if (_user.text.trim().isEmpty || _password.text.isEmpty) return;
    unawaited(_signIn.signIn(user: _user.text, password: _password.text));
  }

  /// One page back, whichever is in front.
  void _back() {
    final browser = ref.read(browserSignInProvider);
    if (browser.waiting != null || browser.isBusy) {
      return unawaited(ref.read(browserSignInProvider.notifier).cancel());
    }
    _password.clear();
    ref.read(browserSignInProvider.notifier).clearProblem();
    _signIn.back();
  }

  void _openBrowser(ServerInfo server) {
    final texts = AppLocalizations.of(context);
    unawaited(
      ref.read(browserSignInProvider.notifier).begin(server, returnPage(texts)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final state = ref.watch(signInProvider);
    final browser = ref.watch(browserSignInProvider);
    final error = state.failure == null ? null : texts.failure(state.failure!);
    final server = state.server;
    // With a wrong address, too, nobody answers.
    final serverError = state.failure == AccountFailure.unreachable
        ? texts.signInUnreachable
        : error;
    final at = server == null
        ? ''
        : texts.signInAt(foreignName(server.address.authority));
    return AppPageStack(
      // Using an answer cannot be taken back, everything before it can.
      onBack: state.isBusy || browser.isBusy && browser.waiting != null
          ? null
          : _back,
      pages: [
        AppPage(
          key: const ValueKey('server'),
          title: texts.signInTitle,
          text: texts.signInText,
          children: [
            // After a lock or a restart there is no page above this one.
            if (server == null) const BrowserProblem(),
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
        ),
        if (server != null)
          AppPage(
            key: const ValueKey('ways'),
            leading: const BackCorner(),
            title: texts.signInTitle,
            text: at,
            children: state.offersBrowser
                ? _browser(texts, state, browser)
                : state.offersPassword
                ? _passwordForm(texts, state, error)
                : [
                    AppNotice(
                      icon: AppIcon(AppIcons.info),
                      text: texts.signInNoWay(Brand.shortName),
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
        if (server != null && state.offersBrowser && state.wantsPassword)
          AppPage(
            key: const ValueKey('password'),
            leading: const BackCorner(),
            title: texts.signInTitle,
            text: at,
            children: _passwordForm(texts, state, error),
          ),
        if (browser.waiting case final waiting?)
          AppPage(
            key: const ValueKey('browser'),
            leading: browser.isBusy ? null : const BackCorner(),
            title: texts.browserTitle,
            text: texts.browserText(
              Brand.shortName,
              foreignName(waiting.page.host),
            ),
            children: const [BrowserWait()],
          ),
      ],
    );
  }

  List<Widget> _browser(
    AppLocalizations texts,
    SignInState state,
    BrowserSignInState browser,
  ) => [
    const BrowserProblem(),
    AppNotice(
      icon: AppIcon(AppIcons.info),
      text: texts.signInBrowserText(Brand.shortName),
    ),
    const SizedBox(height: 26),
    Center(
      child: AppButton(
        label: texts.signInBrowser,
        kind: AppButtonKind.primary,
        autofocus: true,
        busy: browser.isBusy,
        onPressed: () => _openBrowser(state.server!),
      ),
    ),
    if (state.offersPassword) ...[
      const SizedBox(height: 14),
      Center(
        child: AppButton(
          label: texts.signInPasswordInstead,
          onPressed: browser.isBusy ? null : _signIn.usePassword,
        ),
      ),
    ],
  ];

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
    // On a workplace device everything is gone already.
    final isKept = ref.read(keptChatsProvider) == null;
    return AppPage(
      picture: pictureFor(AppScene.locked),
      title: texts.endedTitle,
      text: isKept
          ? texts.endedText(foreignId(user))
          : texts.endedGone(foreignId(user)),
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
            label: isKept ? texts.endedDelete : texts.endedAgain,
            busy: isBusy,
            onPressed: () => unawaited(
              isKept
                  ? _askToDelete(context, ref, texts)
                  : ref.read(sessionRenewalProvider.notifier).deleteEnded(),
            ),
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
