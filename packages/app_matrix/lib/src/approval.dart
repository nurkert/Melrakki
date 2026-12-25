// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'matrix_client.dart';

/// Runs [work] and passes what the server asks for on the way to [approve].
///
/// The time for each answer of the server is limited, the time the user takes
/// is not. When it is over, the caller has to make sure that [work] ends.
Future<T> withApproval<T>(
  MatrixClient client,
  Approve approve,
  Future<T> Function() work, {
  required bool Function(Uri page) accepts,
  Duration limit = const Duration(minutes: 2),
}) async {
  final expired = Completer<T>();
  expired.future.ignore();
  Timer? timer;
  void startTimer() {
    timer?.cancel();
    timer = Timer(limit, () {
      if (!expired.isCompleted) expired.completeError(TimeoutException(null));
    });
  }

  final asked = <Object>{};
  Future<void> answer(UiaRequest<dynamic> request) async {
    final ApprovalRequest question;
    final session = request.session;
    // Who signs in in the browser never types the password into this app.
    final isPassword =
        !client.isFromBrowser &&
        request.nextStages.contains(AuthenticationTypes.password);
    if (isPassword) {
      question = ApprovalRequest(isRepeated: !asked.add(request));
    } else {
      final Uri? page;
      final bool isLasting;
      try {
        (page, isLasting: isLasting) = client.isFromBrowser
            ? (await _accountPageFor(client, request), isLasting: true)
            : _pageOf(client, request);
      } on Exception catch (e) {
        return request.cancel(e);
      }
      if (page == null || !accepts(page) || page.userInfo.isNotEmpty) {
        return request.cancel(const AccountException(AccountFailure.refused));
      }
      question = ApprovalRequest(
        page: page,
        isLasting: isLasting,
        isRepeated: !asked.add(request),
      );
    }
    timer?.cancel();
    final given = await approve(question).onError((_, _) => null);
    startTimer();
    if (given == null) {
      return request.cancel(const AccountException(AccountFailure.cancelled));
    }
    await request.completeStage(
      isPassword
          ? AuthenticationPassword(
              session: session,
              password: given,
              identifier: AuthenticationUserIdentifier(user: client.userID!),
            )
          : AuthenticationData(session: session),
    );
  }

  final requests = client.onUiaRequest.stream
      .where((request) => request.state == UiaRequestState.waitForUser)
      .listen((request) => unawaited(answer(request)));
  startTimer();
  try {
    return await Future.any([work(), expired.future]);
  } finally {
    timer?.cancel();
    unawaited(requests.cancel());
  }
}

/// The page of the account, from the server's description of itself. What a
/// request names is ignored: it says nothing about who wrote it.
Future<Uri?> _accountPageFor(
  MatrixClient client,
  UiaRequest<dynamic> request,
) async => request.nextStages.any({'m.oauth', _resetIdentity}.contains)
    ? await client.accountPage(_resetIdentity)
    : null;

const _resetIdentity = 'org.matrix.cross_signing_reset';

/// Asks to do something on the page of the account until [isDone]. The server
/// does not tell the app about it.
Future<void> onAccountPage(
  Uri page,
  Approve approve,
  Future<bool> Function() isDone,
) async {
  var isRepeated = false;
  do {
    final given = await approve(
      ApprovalRequest(
        page: page,
        isLasting: true,
        happensThere: true,
        isRepeated: isRepeated,
      ),
    ).onError((_, _) => null);
    if (given == null) throw const AccountException(AccountFailure.cancelled);
    isRepeated = true;
  } while (!await isDone());
}

/// Where the user approves the first stage that has a page. The sign-in page
/// belongs to one request, an account page of its own to the account.
(Uri?, {bool isLasting}) _pageOf(Client client, UiaRequest<dynamic> request) {
  for (final stage in request.nextStages) {
    if (stage == AuthenticationTypes.sso) {
      final page = client.homeserver!.resolveUri(
        Uri(
          path: '/_matrix/client/v3/auth/$stage/fallback/web',
          queryParameters: {'session': request.session},
        ),
      );
      return (page, isLasting: false);
    }
    if (request.params[stage] case {'url': final String url}) {
      return (Uri.tryParse(url), isLasting: true);
    }
  }
  return (null, isLasting: false);
}
