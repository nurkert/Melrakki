// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart' show TextCapitalization;
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/chat_settings_controller.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';
import '../shared/people_texts.dart';

/// Who is in a chat, who asks to join, and who is invited or banned.
class MembersView extends StatefulWidget {
  const MembersView({
    super.key,
    required this.view,
    required this.search,
    required this.onSearch,
    required this.isBusy,
    required this.onMember,
    required this.onLetIn,
    required this.onRefuse,
    required this.onTryAgain,
  });

  final ChatSettingsView view;
  final String search;
  final ValueChanged<String> onSearch;
  final bool isBusy;
  final ValueChanged<String> onMember;
  final ValueChanged<String> onLetIn;
  final ValueChanged<String> onRefuse;
  final VoidCallback onTryAgain;

  @override
  State<MembersView> createState() => _MembersViewState();
}

class _MembersViewState extends State<MembersView> {
  /// Rooms can have thousands. Nobody reads them all, but anybody is found.
  static const _step = 40;
  static const _searchFrom = 9;

  late final _text = TextEditingController(text: widget.search);
  int _shown = _step;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final view = widget.view;
    final state = view.state!;
    final namesakes = view.namesakes;
    final words = widget.search.toLowerCase().trim();
    final found = [
      for (final member in state.members)
        if ('${member.person.name} ${member.person.id}'.toLowerCase().contains(
          words,
        ))
          member,
    ];
    var room = _shown;
    List<Widget> section(MemberState kind, String title) {
      final all = [
        for (final member in found)
          if (member.state == kind) member,
      ];
      final shown = all.take(room).toList();
      room -= shown.length;
      return [
        if (shown.isNotEmpty) AppSectionLabel(title),
        for (final member in shown)
          _Row(
            key: ValueKey(member.person.id),
            member: member,
            isNamesake: namesakes.contains(member.person.id),
            isBusy: widget.isBusy,
            onPressed: () => widget.onMember(member.person.id),
            onLetIn: () => widget.onLetIn(member.person.id),
            onRefuse: () => widget.onRefuse(member.person.id),
          ),
      ];
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (state.members.length >= _searchFrom)
          AppSearchField(
            controller: _text,
            label: texts.membersSearch,
            clearLabel: texts.searchClear,
            touch: isTouchPlatform,
            onChanged: widget.onSearch,
          ),
        if (view.membersProblem case final problem?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: '${texts.membersIncomplete} ${texts.problem(problem)}',
              actions: [
                AppButton(label: texts.tryAgain, onPressed: widget.onTryAgain),
              ],
            ),
          ),
        // First what somebody waits for.
        ...section(MemberState.asking, texts.membersAsking),
        ...section(MemberState.joined, texts.membersJoined),
        ...section(MemberState.invited, texts.membersInvited),
        ...section(MemberState.banned, texts.membersBanned),
        if (found.isEmpty)
          Padding(
            padding: const EdgeInsets.all(14),
            child: Text(
              texts.searchNothing,
              style: AppTheme.of(context).text(
                AppTextSizes.small,
                color: AppTheme.of(context).colors.textMuted,
              ),
            ),
          ),
        if (found.length > _shown)
          Center(
            child: AppButton(
              label: texts.membersMore(found.length - _shown),
              kind: AppButtonKind.quiet,
              onPressed: () => setState(() => _shown += _step),
            ),
          ),
        if (view.isLoadingMembers)
          const Padding(
            padding: EdgeInsets.all(14),
            child: Center(child: AppLateSpinner()),
          ),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.member,
    required this.isNamesake,
    required this.isBusy,
    required this.onPressed,
    required this.onLetIn,
    required this.onRefuse,
  });

  final ChatMember member;
  final bool isNamesake;
  final bool isBusy;
  final VoidCallback onPressed;
  final VoidCallback onLetIn;
  final VoidCallback onRefuse;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final ChatMember(:person, :state, :role, :reason) = member;
    final name = person.shownName;
    final isAsking = state == MemberState.asking;
    final said = texts.said(reason ?? '');
    final about = [
      // Before somebody is let in, who it is counts more than their name.
      if (isNamesake || isAsking || name.isEmpty) foreignId(person.id),
      if (said.isNotEmpty) texts.endedReason(said),
    ];
    return AppPersonRow(
      avatar: AppAvatar(id: person.id, name: name, size: 32),
      title: name.isEmpty ? texts.contactTitle : name,
      text: about.isEmpty ? null : about.join('\n'),
      isWhole: true,
      note: [
        if (member.isMe) texts.you,
        if (state == MemberState.joined && role != ChatRole.member)
          texts.role(role),
      ].join(' · '),
      onPressed: onPressed,
      actions: [
        if (member.canInvite)
          AppTextLink(
            label: texts.memberLetIn,
            onPressed: isBusy ? null : onLetIn,
          ),
        if (isAsking && member.canRemove)
          AppTextLink(
            label: texts.memberRefuse,
            onPressed: isBusy ? null : onRefuse,
          ),
      ],
    );
  }
}

/// The role of somebody in this chat, and what the user can do about it.
class MemberView extends StatefulWidget {
  const MemberView({
    super.key,
    required this.member,
    required this.isBusy,
    required this.onRole,
    required this.onRemove,
    required this.onBan,
    required this.onUnban,
  });

  final ChatMember member;
  final bool isBusy;
  final ValueChanged<ChatRole> onRole;
  final VoidCallback onRemove;
  final VoidCallback onBan;
  final VoidCallback onUnban;

  @override
  State<MemberView> createState() => _MemberViewState();
}

class _MemberViewState extends State<MemberView> {
  ChatRole? _role;

  @override
  void didUpdateWidget(MemberView old) {
    super.didUpdateWidget(old);
    if (old.member.role != widget.member.role) _role = null;
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final member = widget.member;
    final now = member.role;
    final role = _role ?? now;
    final isIn = member.state == MemberState.joined;
    // What cannot be taken back again is said before.
    final warning = role == now
        ? null
        : member.isMe
        ? texts.roleOwnWarning
        : role == ChatRole.admin
        ? texts.roleAdminWarning
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!isIn)
          AppRow(icon: AppIcons.info, title: texts.memberState(member.state))
        else if (member.roles.isEmpty)
          AppRow(
            icon: AppIcons.shieldOpen,
            title: texts.roleTitle,
            value: texts.role(now),
          )
        else ...[
          AppSectionLabel(texts.roleTitle),
          AppChoices<ChatRole>(
            label: texts.roleTitle,
            value: role,
            choices: [
              for (final r in ChatRole.values)
                if (r == now || member.roles.contains(r))
                  (value: r, title: texts.role(r), text: texts.roleText(r)),
            ],
            onChanged: widget.isBusy
                ? null
                : (value) => setState(() => _role = value),
          ),
          if (warning != null)
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 4),
              child: AppNotice(
                icon: AppIcon(AppIcons.warning),
                tone: AppNoticeTone.warning,
                text: warning,
              ),
            ),
          if (role != now)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: AppButton(
                  label: texts.roleSave,
                  kind: AppButtonKind.primary,
                  busy: widget.isBusy,
                  onPressed: () => widget.onRole(role),
                ),
              ),
            ),
          const SizedBox(height: 6),
        ],
        if (!member.isMe) ...[
          if (member.canRemove)
            AppRow(
              icon: AppIcons.leave,
              title: switch (member.state) {
                MemberState.invited => texts.memberUninvite,
                MemberState.asking => texts.memberRefuse,
                _ => texts.memberRemove,
              },
              onPressed: widget.onRemove,
            ),
          if (member.canBan)
            AppRow(
              icon: AppIcons.close,
              title: texts.memberBan,
              onPressed: widget.onBan,
            ),
          if (member.canUnban)
            AppRow(
              icon: AppIcons.check,
              title: texts.memberUnban,
              text: texts.memberUnbanText,
              leads: false,
              onPressed: widget.onUnban,
            ),
        ],
      ],
    );
  }
}

/// What happens to somebody who is put out of a chat, and why.
class OutView extends StatefulWidget {
  const OutView({
    super.key,
    required this.text,
    this.reason = '',
    required this.onChanged,
  });

  final String text;

  /// What was typed before.
  final String reason;
  final ValueChanged<String> onChanged;

  @override
  State<OutView> createState() => _OutViewState();
}

class _OutViewState extends State<OutView> {
  late final _reason = TextEditingController(text: widget.reason);

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
          child: Text(
            widget.text,
            style: AppTheme.of(context).text(AppTextSizes.body),
          ),
        ),
        AppTextField(
          label: texts.deleteReason,
          controller: _reason,
          hint: texts.deleteReasonHint,
          maxLines: 3,
          capitalization: TextCapitalization.sentences,
          onChanged: widget.onChanged,
        ),
      ],
    );
  }
}
