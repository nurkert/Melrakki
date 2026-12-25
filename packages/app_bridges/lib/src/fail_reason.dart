// SPDX-License-Identifier: AGPL-3.0-or-later

/// Why something failed. The app has a sentence of its own for each.
enum FailReason {
  wrongInput,
  captcha,

  /// Nobody finished it in time.
  expired,

  /// Refused on the phone or by the service.
  declined,
  cancelled,

  /// Another sign-in is open.
  busy,
  tooManyAccounts,
  alreadySignedIn,
  notSignedIn,
  notAllowed,
  notFound,
  limitedByService,
  needsOtherMethod,
  notSupported,

  /// The bot does not know the command, or no longer waits for an answer.
  unknownCommand,

  /// The bot does not trust this device, so it cannot talk to it.
  deviceNotTrusted,

  /// The bot could not open the message.
  notReadable,
  bridgeError,

  /// The bot knows nothing about it any more.
  lost(isFromBot: false),
  noAnswer(isFromBot: false),
  unreachable(isFromBot: false),

  /// Somebody else is in the chat with the bot, or it is not safe otherwise.
  chatNotSafe(isFromBot: false),
  notUnderstood(isFromBot: false);

  const FailReason({this.isFromBot = true});

  /// Whether a sentence of a bot can say so. The app finds out the others.
  final bool isFromBot;
}
