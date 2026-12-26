// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';

/// Where the previews of links are shown.
@immutable
final class LinkPreviews {
  const LinkPreviews({required this.inEncrypted, required this.inOthers});

  final bool inEncrypted;
  final bool inOthers;

  bool isShown({required bool isEncrypted}) =>
      isEncrypted ? inEncrypted : inOthers;
}

/// What the user of this account has chosen on this device. In encrypted chats
/// previews are off until then.
final linkPreviewsProvider =
    NotifierProvider<LinkPreviewsSetting, LinkPreviews>(
      LinkPreviewsSetting.new,
    );

final class LinkPreviewsSetting extends Notifier<LinkPreviews> {
  static const _encrypted = 'link_previews_encrypted';
  static const _others = 'link_previews';
  static const _on = 'on';
  static const _off = 'off';

  @override
  LinkPreviews build() {
    // The store belongs to one account and is empty for the next.
    ref.watch(userIdProvider);
    final store = ref.watch(localStoreProvider);
    return LinkPreviews(
      inEncrypted: store[_encrypted] == _on,
      inOthers: store[_others] != _off,
    );
  }

  void set({bool? inEncrypted, bool? inOthers}) {
    state = LinkPreviews(
      inEncrypted: inEncrypted ?? state.inEncrypted,
      inOthers: inOthers ?? state.inOthers,
    );
    // Only what differs from the start is kept.
    ref.read(localStoreProvider)
      ..[_encrypted] = state.inEncrypted ? _on : null
      ..[_others] = state.inOthers ? null : _off;
  }
}

extension LinkPreviewTexts on AppLocalizations {
  /// What a screen reader says about [preview]. Its words were cleaned when it
  /// was read, and stand for themselves.
  String linkPreview(LinkPreview preview) => linkPreviewSpoken(
    '\u2068${preview.site}\u2069',
    [
      for (final words in [preview.title, preview.description])
        if (words.isNotEmpty) '\u2068$words\u2069',
    ].join('. '),
  );

  String openLinkOf(LinkPreview preview) =>
      linkMenu('\u2068${preview.site}\u2069');
}

/// The line in the settings. A workplace device never shows a preview, so it
/// has none.
class LinkPreviewsRow extends ConsumerWidget {
  const LinkPreviewsRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(deviceProfileProvider) is WorkplaceProfile) {
      return const SizedBox();
    }
    final texts = AppLocalizations.of(context);
    return AppRow(
      icon: AppIcons.link,
      title: texts.linkPreviewsTitle,
      onPressed: () => unawaited(
        showAppDialog<void>(
          context,
          closeLabel: texts.close,
          builder: (_) => const LinkPreviewsDialog(),
        ),
      ),
    );
  }
}

class LinkPreviewsDialog extends ConsumerWidget {
  const LinkPreviewsDialog({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final previews = ref.watch(linkPreviewsProvider);
    final setting = ref.read(linkPreviewsProvider.notifier);
    return AppDialog(
      title: texts.linkPreviewsTitle,
      closeLabel: texts.close,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
            child: Text(
              texts.linkPreviewsText,
              style: theme.text(
                AppTextSizes.small,
                color: theme.colors.textMuted,
              ),
            ),
          ),
          AppSwitchRow(
            label: texts.linkPreviewsEncrypted,
            hint: texts.linkPreviewsEncryptedText,
            value: previews.inEncrypted,
            onChanged: (isOn) => setting.set(inEncrypted: isOn),
          ),
          const SizedBox(height: 8),
          AppSwitchRow(
            label: texts.linkPreviewsOther,
            value: previews.inOthers,
            onChanged: (isOn) => setting.set(inOthers: isOn),
          ),
        ],
      ),
    );
  }
}
