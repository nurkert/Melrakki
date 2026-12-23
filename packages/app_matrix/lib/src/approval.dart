// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

/// Runs [work] and passes what the server asks for on the way to [approve].
///
/// The time for each answer of the server is limited, the time the user takes
/// is not. When it is over, the caller has to make sure that [work] ends.
Future<T> withApproval<T>(
  Client client,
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
    final isPassword = request.nextStages.contains(
      AuthenticationTypes.password,
    );
    if (isPassword) {
      question = ApprovalRequest(isRepeated: !asked.add(request));
    } else {
      final (page, isLasting: isLasting) = _pageOf(client, request);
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
