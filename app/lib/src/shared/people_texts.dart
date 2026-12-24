// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart' show AppChoice;

import '../../l10n/generated/app_localizations.dart';
import 'chat_texts.dart';
import 'failure_text.dart';

/// People, their roles, and the ways into a chat in words.
extension PeopleTexts on AppLocalizations {
  String access(ChatAccess access) => switch (access) {
    ChatAccess.invited => accessInvited,
    ChatAccess.askOrInvited => accessAsk,
    ChatAccess.membersElsewhere => accessElsewhere,
    ChatAccess.everybody => accessEverybody,
    ChatAccess.unknown => accessUnknown,
  };

  List<AppChoice<ChatAccess>> accessChoices(Set<ChatAccess> possible) => [
    for (final access in ChatAccess.values)
      if (possible.contains(access))
        (
          value: access,
          title: this.access(access),
          text: switch (access) {
            ChatAccess.invited => accessInvitedText,
            ChatAccess.askOrInvited => accessAskText,
            ChatAccess.everybody => accessEverybodyText,
            _ => null,
          },
        ),
  ];

  String history(ChatHistory history) => switch (history) {
    ChatHistory.sinceJoined => historyJoined,
    ChatHistory.sinceInvited => historyInvited,
    ChatHistory.everything => historyEverything,
    ChatHistory.readableByEverybody => historyReadable,
  };

  String notices(ChatNotices notices) => switch (notices) {
    ChatNotices.all => noticesAll,
    ChatNotices.mentions => noticesMentions,
    ChatNotices.none => noticesNone,
  };

  String? noticesText(ChatNotices notices) => switch (notices) {
    ChatNotices.all => null,
    ChatNotices.mentions => noticesMentionsText,
    ChatNotices.none => noticesNoneText,
  };

  String role(ChatRole role) => switch (role) {
    ChatRole.owner => roleOwner,
    ChatRole.admin => roleAdmin,
    ChatRole.moderator => roleModerator,
    ChatRole.member => roleMember,
  };

  String roleText(ChatRole role) => switch (role) {
    ChatRole.owner => roleOwnerText,
    ChatRole.admin => roleAdminText,
    ChatRole.moderator => roleModeratorText,
    ChatRole.member => roleMemberText,
  };

  String memberState(MemberState state) => switch (state) {
    MemberState.joined => stateJoined,
    MemberState.invited => stateInvited,
    MemberState.asking => stateAsking,
    MemberState.banned => stateBanned,
  };

  String linkShareText(ChatAccess access) => switch (access) {
    ChatAccess.everybody => linkShareEverybody,
    ChatAccess.askOrInvited => linkShareAsk,
    _ => linkShareInvited,
  };

  String leaveText(ChatAccess access, Chat chat) =>
      access == ChatAccess.everybody || chat.isDirect
      ? leaveTextOpen
      : leaveTextInvited;

  /// Who or what an invitation is about.
  String invitationTitle(Invitation invitation) {
    return invitation.isDirect
        ? personHeading(invitation.inviter)
        : groupTitle(invitation.name);
  }

  String invitationText(Invitation invitation) {
    final by = personName(invitation.inviter);
    return invitation.isDirect
        ? invitationDirect
        : invitation.wasAskedFor
        ? invitationAnswer(by)
        : invitation.isSpace
        ? invitationSpace(by)
        : invitationGroup(by);
  }

  String ending(ChatEnding ending) {
    final by = personName(ending.by);
    final why = said(ending.reason ?? '');
    return [
      switch (ending.kind) {
        EndingKind.removed => endedRemoved(by),
        EndingKind.banned => endedBanned(by),
        EndingKind.refused => endedRefused,
      },
      if (why.isNotEmpty) endedReason(why),
    ].join('\n');
  }

  /// What a Matrix link leads to.
  String linkGoal(ChatLink link) => linkMatrix(
    foreignId(switch (link) {
      PersonLink(:final userId) => userId,
      RoomLink(:final address) => address,
    }),
  );
}
