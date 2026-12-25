// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../brand.g.dart';
import '../browser/browser_trips.dart';
import '../chats/session_providers.dart';
import '../start/environment.dart';

/// Leads people to pages in the browser and back. It outlives the open vault.
final browserTripsProvider = Provider<BrowserTrips>(
  (_) => throw StateError('the vault is locked'),
);

@immutable
final class BrowserSignInState {
  const BrowserSignInState({
    this.waiting,
    this.isBusy = false,
    this.failure,
    this.hasNoBrowser = false,
  });

  /// The one that goes on in the browser.
  final BrowserSignIn? waiting;

  /// Beginning, or using the answer.
  final bool isBusy;
  final AccountFailure? failure;
  final bool hasNoBrowser;
}

/// The sign-in in the browser, for a new session and for one that goes on. The
/// attempt lies in the vault and the answer in [BrowserTrips], so this can end
/// with a lock at any point and find both again.
final browserSignInProvider =
    NotifierProvider<BrowserSignInController, BrowserSignInState>(
      BrowserSignInController.new,
    );

final class BrowserSignInController extends Notifier<BrowserSignInState> {
  /// Counts, so that a step that was cancelled changes nothing more.
  var _run = 0;

  /// Whether a way back is open that nobody has gone to yet.
  var _isPreparing = false;

  ChatAccount get _account => ref.read(accountProvider);
  BrowserTrips get _trips => ref.read(browserTripsProvider);

  @override
  BrowserSignInState build() {
    final trips = ref.watch(browserTripsProvider);
    final waiting = ref.watch(accountProvider).browserSignIn;
    trips.addListener(_onTrip);
    ref
      ..onDispose(() {
        trips.removeListener(_onTrip);
        // Locked before there was a page: nothing can come back.
        if (_isPreparing) unawaited(trips.cancel());
      })
      ..listen(accountStateProvider, (_, next) => _onAccount(next));
    if (waiting == null) return const BrowserSignInState();
    if (!waiting.until.isAfter(DateTime.now()) ||
        !trips.resume(waiting.state)) {
      // No answer can come any more.
      unawaited(_forget());
      return BrowserSignInState(failure: _why(trips.end));
    }
    // It may be here already.
    unawaited(Future.microtask(_onTrip));
    return BrowserSignInState(waiting: waiting);
  }

  /// What to say about a trip that ended without an answer. Whoever closed the
  /// page knows it.
  static AccountFailure? _why(TripEnd? end) => switch (end) {
    TripEnd.closed => null,
    TripEnd.notOpened => null,
    TripEnd.tooLate || null => AccountFailure.signInExpired,
  };

  Future<void> _forget() async => failureIn(_account.cancelInBrowser);

  /// Goes to the page of [server].
  Future<void> begin(ServerInfo server, ReturnPage texts) async {
    if (state.isBusy) return;
    final run = ++_run;
    _isPreparing = true;
    state = const BrowserSignInState(isBusy: true);
    BrowserSignIn? begun;
    final failure = await failureIn(() async {
      final Uri returnTo;
      try {
        returnTo = await _trips.prepare(texts);
      } on Exception {
        throw const AccountException(AccountFailure.unexpected);
      }
      begun = await _account.beginInBrowser(
        server,
        returnTo: returnTo,
        app: AppIntroduction(
          name: Brand.name,
          website: Uri.https(PermanentIds.domain, '/'),
          deviceName: deviceName(),
        ),
      );
    });
    // Whoever ended it has closed the way back.
    if (!ref.mounted || run != _run) return;
    _isPreparing = false;
    if (begun case final next?) {
      state = BrowserSignInState(waiting: next);
      await _trips.open(next.page, state: next.state);
    } else {
      state = BrowserSignInState(failure: failure);
      await _trips.cancel();
    }
  }

  /// Forgets why the last one failed: it says nothing about the next.
  void clearProblem() {
    if (!state.isBusy && state.waiting == null) {
      state = const BrowserSignInState();
    }
  }

  /// A session that goes on or is gone needs no sign-in for it any more. Using
  /// an answer changes the state too, and is left alone.
  void _onAccount(AccountState next) {
    if (next != AccountState.online &&
        next != AccountState.signedOut &&
        next != AccountState.ended) {
      return;
    }
    final isUsing = state.waiting != null && state.isBusy;
    if (isUsing) return;
    if (state.waiting != null || state.isBusy) {
      unawaited(cancel());
    } else {
      clearProblem();
    }
  }

  /// For somebody who has lost the page.
  Future<void> openAgain() async {
    final waiting = state.waiting;
    if (waiting == null || state.isBusy) return;
    final isOpen = await _trips.openAgain(waiting.page);
    if (!ref.mounted || state.waiting != waiting || state.isBusy) return;
    state = BrowserSignInState(waiting: waiting, hasNoBrowser: !isOpen);
  }

  /// Shows at once, whatever browser and server do.
  Future<void> cancel() async {
    _run++;
    _isPreparing = false;
    state = const BrowserSignInState();
    await _trips.cancel();
    if (ref.mounted) await _forget();
  }

  void _onTrip() {
    if (!ref.mounted) return;
    final waiting = state.waiting;
    if (waiting == null || state.isBusy) return;
    if (_trips.take(waiting.state) case final answer?) {
      unawaited(_finish(waiting, answer));
    } else if (!_trips.isUnderWay(waiting.state)) {
      state = BrowserSignInState(
        failure: _why(_trips.end),
        hasNoBrowser: _trips.end == TripEnd.notOpened,
      );
      unawaited(_forget());
    }
  }

  Future<void> _finish(BrowserSignIn waiting, Uri answer) async {
    final run = ++_run;
    state = BrowserSignInState(waiting: waiting, isBusy: true);
    final failure = await failureIn(() => _account.finishInBrowser(answer));
    if (!ref.mounted || run != _run) return;
    state = BrowserSignInState(
      // Said no on the page: that is known here too.
      failure: failure == AccountFailure.cancelled ? null : failure,
    );
  }
}
