// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart' show TextCapitalization;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../chats/room_entry.dart';
import '../shared/failure_text.dart';

/// What a server says about the chat behind [link], and the way in that there
/// is. Before that it says who will be asked, and waits for a press.
///
/// [onDone] closes the dialog, because the chat is open now.
AppDialogPage roomPage(
  BuildContext context,
  WidgetRef ref,
  RoomLink link, {
  required VoidCallback onDone,
}) {
  final texts = AppLocalizations.of(context);
  final entry = ref.watch(roomEntryProvider(link));
  final controller = ref.read(roomEntryProvider(link).notifier);
  final preview = entry.preview;
  Future<void> join() async {
    if (await controller.join() && context.mounted) onDone();
  }

  AppButton button(String label, Future<void> Function() action) => AppButton(
    label: label,
    kind: AppButtonKind.primary,
    busy: entry.isBusy,
    onPressed: () => unawaited(action()),
  );
  return AppDialogPage(
    key: ValueKey(('room', link)),
    title: preview == null ? texts.roomTitle : texts.roomPreviewTitle,
    actions: [
      if (preview == null)
        button(
          entry.problem == null ? texts.roomLook : texts.tryAgain,
          controller.look,
        )
      else
        ...switch (preview.entry) {
          ChatEntry.open => [button(texts.roomJoin, join)],
          ChatEntry.unknown => [button(texts.roomTry, join)],
          ChatEntry.invited => [button(texts.requestAccept, join)],
          ChatEntry.member => [button(texts.roomOpen, join)],
          ChatEntry.ask => [button(texts.roomAsk, controller.ask)],
          ChatEntry.asked => [
            AppButton(
              label: texts.requestWithdraw,
              busy: entry.isBusy,
              onPressed: () => unawaited(controller.withdraw()),
            ),
          ],
          ChatEntry.invitationNeeded || ChatEntry.banned => const [],
        },
    ],
    child: _RoomView(link: link, entry: entry, controller: controller),
  );
}

class _RoomView extends StatefulWidget {
  const _RoomView({
    required this.link,
    required this.entry,
    required this.controller,
  });

  final RoomLink link;
  final RoomEntry entry;
  final RoomEntryController controller;

  @override
  State<_RoomView> createState() => _RoomViewState();
}

class _RoomViewState extends State<_RoomView> {
  late final _reason = TextEditingController(text: widget.controller.reason);

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final preview = widget.entry.preview;
    final problem = widget.entry.problem;
    Widget words(String text) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(text, style: theme.text(AppTextSizes.body)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (preview == null) ...[
          words(texts.roomAsksServer),
          const SizedBox(height: 16),
          AppFact(
            label: texts.roomAddress,
            value: foreignId(widget.link.address),
          ),
          if (widget.link.servers.isNotEmpty) ...[
            const SizedBox(height: 14),
            AppFact(
              label: texts.roomServers,
              value: widget.link.servers.map(foreignId).join(', '),
            ),
          ],
        ] else
          ..._preview(texts, theme, preview, words),
        if (problem != null) ...[
          const SizedBox(height: 14),
          AppNotice(
            icon: AppIcon(AppIcons.warning),
            tone: AppNoticeTone.warning,
            text: preview == null && problem.reason == RefusalReason.notFound
                ? texts.roomNotFound
                : texts.problem(problem),
          ),
        ],
      ],
    );
  }

  List<Widget> _preview(
    AppLocalizations texts,
    AppThemeData theme,
    ChatPreview preview,
    Widget Function(String) words,
  ) {
    final name = cleanPersonName(preview.name ?? '', null);
    final address = preview.address ?? widget.link.address;
    final isOut = switch (preview.entry) {
      ChatEntry.member || ChatEntry.asked || ChatEntry.banned => false,
      _ => true,
    };
    return [
      Row(
        children: [
          // Its own picture is not loaded: a stranger chose it.
          AppAvatar(
            id: preview.chatId ?? address,
            name: name,
            icon: AppIcons.group,
            size: 52,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name.isEmpty ? texts.chatNameless : name,
                  style: theme.text(
                    AppTextSizes.title,
                    weight: FontWeight.w600,
                  ),
                ),
                Text(
                  [
                    foreignId(address),
                    if (preview.memberCount case final count?)
                      texts.membersCount(count),
                  ].join('\n'),
                  style: theme.text(
                    AppTextSizes.small,
                    color: theme.colors.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      if (preview.topic case final topic?) ...[
        const SizedBox(height: 14),
        words(topic),
      ],
      const SizedBox(height: 14),
      if (preview.isSpace)
        AppRow(icon: AppIcons.box, title: texts.roomSpace(Brand.shortName)),
      if (preview.isEncrypted case final isEncrypted?)
        AppRow(
          icon: isEncrypted ? AppIcons.lock : AppIcons.unlocked,
          title: isEncrypted ? texts.encrypted : texts.chatUnencrypted,
          text: isEncrypted ? null : texts.unencryptedText,
          warns: !isEncrypted,
        ),
      if (isOut && (preview.isReadableByEverybody ?? false))
        AppRow(icon: AppIcons.globe, title: texts.roomReadable),
      ...switch (preview.entry) {
        ChatEntry.asked => [
          AppRow(
            icon: AppIcons.clock,
            title: texts.roomAsked,
            text: texts.roomAskedText,
          ),
        ],
        ChatEntry.invitationNeeded => [
          AppRow(
            icon: AppIcons.info,
            title: texts.roomInvitationNeeded,
            text: texts.roomInvitationNeededText,
          ),
        ],
        ChatEntry.banned => [
          AppRow(icon: AppIcons.info, title: texts.roomBanned),
        ],
        ChatEntry.unknown => [
          AppRow(icon: AppIcons.info, title: texts.roomUnknown),
        ],
        ChatEntry.ask => [
          const SizedBox(height: 10),
          AppTextField(
            controller: _reason,
            label: texts.roomReason,
            hint: texts.roomReasonHint,
            enabled: !widget.entry.isBusy,
            maxLines: 3,
            capitalization: TextCapitalization.sentences,
            onChanged: (text) => widget.controller.reason = text,
          ),
        ],
        _ => const <Widget>[],
      },
    ];
  }
}
