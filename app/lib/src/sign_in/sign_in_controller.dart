// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/session_providers.dart';
import '../start/environment.dart';

@immutable
final class SignInState {
  const SignInState({
    this.address = '',
    this.user = '',
    this.server,
    this.isBusy = false,
    this.failure,
  });

  /// As it was typed.
  final String address;

  /// From the address, if it was an ID.
  final String user;

  /// Null until a server has answered.
  final ServerInfo? server;
  final bool isBusy;
  final AccountFailure? failure;

  bool get offersPassword =>
      server?.methods.contains(SignInMethod.password) ?? false;
}

final signInProvider =
    NotifierProvider.autoDispose<SignInController, SignInState>(
      SignInController.new,
    );

final class SignInController extends Notifier<SignInState> {
  @override
  SignInState build() => const SignInState();

  Future<void> findServer(String address) async {
    if (state.isBusy) return;
    final parsed = parseAddress(address);
    if (parsed == null) {
      state = SignInState(
        address: address,
        failure: AccountFailure.invalidServer,
      );
      return;
    }
    final (server, user) = parsed;
    state = SignInState(address: address, isBusy: true);
    try {
      final info = await ref.read(accountProvider).findServer(server);
      if (!ref.mounted) return;
      state = SignInState(address: address, user: user, server: info);
    } on AccountException catch (e) {
      if (!ref.mounted) return;
      state = SignInState(address: address, failure: e.failure);
    }
  }

  Future<void> signIn({required String user, required String password}) async {
    final SignInState(:server, :address, :isBusy) = state;
    if (server == null || isBusy) return;
    SignInState next({bool isBusy = false, AccountFailure? failure}) =>
        SignInState(
          address: address,
          user: user,
          server: server,
          isBusy: isBusy,
          failure: failure,
        );
    state = next(isBusy: true);
    final failure = await failureIn(
      () => ref
          .read(accountProvider)
          .signIn(
            server,
            user: user.trim(),
            password: password,
            deviceName: deviceName(),
          ),
    );
    if (ref.mounted) state = next(failure: failure);
  }

  void back() => state = SignInState(address: state.address);
}

/// The server and the user in what somebody typed: `example.org`,
/// `https://matrix.example.org` or `@anna:example.org`. Null if it is neither,
/// such as an email address, which could name a wrong server.
(String server, String user)? parseAddress(String text) {
  final address = text.trim();
  if (address.startsWith('@')) {
    final split = address.indexOf(':');
    final server = address.substring(split + 1);
    if (split < 2 || server.isEmpty || server.contains(RegExp('[@/]'))) {
      return null;
    }
    return (server, address);
  }
  return address.isEmpty || address.contains(RegExp(r'[@\s]'))
      ? null
      : (address, '');
}

/// Continues a session for which the server wants the password again.
final sessionRenewalProvider =
    NotifierProvider.autoDispose<
      SessionRenewal,
      ({bool isBusy, AccountFailure? failure})
    >(SessionRenewal.new);

final class SessionRenewal
    extends Notifier<({bool isBusy, AccountFailure? failure})> {
  @override
  ({bool isBusy, AccountFailure? failure}) build() =>
      (isBusy: false, failure: null);

  /// True if the session goes on.
  Future<bool> renew(String password) =>
      _run(() => ref.read(accountProvider).continueSession(password));

  /// Ends the session. Fails with [AccountFailure.keysNotBackedUp] unless
  /// [loseKeys].
  Future<bool> signOut({bool loseKeys = false}) =>
      _run(() => ref.read(accountProvider).signOut(loseKeys: loseKeys));

  /// Deletes what a session leaves that the server ended.
  Future<bool> deleteEnded() =>
      _run(() => ref.read(accountProvider).deleteEndedData());

  Future<bool> _run(Future<void> Function() action) async {
    if (state.isBusy) return false;
    state = (isBusy: true, failure: null);
    final failure = await failureIn(action);
    if (ref.mounted) state = (isBusy: false, failure: failure);
    return failure == null;
  }
}
