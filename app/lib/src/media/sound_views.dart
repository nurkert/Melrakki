// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_player/app_player.dart' show PlayerProblem;
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../chats/session_providers.dart';
import '../shared/action_button.dart';
import '../shared/chat_texts.dart';
import 'attachment_picture.dart' show AttachmentPresses;
import 'attachment_status.dart';
import 'attachment_texts.dart';
import 'heard_voices.dart';
import 'message_media.dart' show FileRowView;
import 'playing.dart';
import 'system_files.dart';
import 'waveforms.dart';

/// Playing in words.
extension PlayingTexts on AppLocalizations {
  /// A time as one says it.
  String spokenLength(Duration length) {
    final minutes = length.inMinutes % 60;
    final seconds = length.inSeconds % 60;
    return [
      if (length.inHours > 0) playHours(length.inHours),
      if (minutes > 0) playMinutes(minutes),
      if (seconds > 0 || length.inMinutes == 0) playSeconds(seconds),
    ].join(' ');
  }

  String _place(Duration at, Duration? length) => length == null
      ? spokenLength(at)
      : playPlace(spokenLength(at), spokenLength(length));

  /// What a screen reader says about a place, and about those around it.
  AppPlaceTexts place(Duration at, Duration? length) {
    Duration to(Duration place) => place < Duration.zero
        ? Duration.zero
        : length != null && place > length
        ? length
        : place;
    return (
      label: playPosition,
      value: _place(at, length),
      later: _place(to(at + Playing.step), length),
      earlier: _place(to(at - Playing.step), length),
    );
  }

  /// Where it is and how long all of it is, for a line beside it.
  String playedOf(Duration at, Duration? total) =>
      total == null ? length(at) : '${length(at)} / ${length(total)}';

  String speed(double speed) => playSpeed(_number(speed));

  String speedLabel(double speed) =>
      speed == 1 ? playNormalSpeed : playSpeedLabel(_number(speed));

  String _number(double speed) {
    final text = speed == speed.roundToDouble() ? '${speed.round()}' : '$speed';
    return localeName.startsWith('de') ? text.replaceAll('.', ',') : text;
  }

  /// Why it cannot be heard or seen here, and what works.
  String playProblem(PlayerProblem problem, SystemFiles system) =>
      switch (problem) {
        PlayerProblem.unsupported =>
          system.canSave ? playUnsupported : playUnsupportedShare,
        PlayerProblem.notAvailable => playNotAvailable(Brand.shortName),
        PlayerProblem.damaged => playDamaged,
        PlayerProblem.unreadable || PlayerProblem.gaveUp => playGaveUp,
      };
}

/// Whether the file could be fine, so that another program may play it.
bool worksElsewhere(PlayerProblem problem) =>
    problem == PlayerProblem.unsupported ||
    problem == PlayerProblem.notAvailable;

/// What was played up to here, from 0 to 1.
double shareAt(Duration at, Duration? length) =>
    length == null || length <= Duration.zero
    ? 0
    : (at.inMicroseconds / length.inMicroseconds).clamp(0, 1).toDouble();

/// Tells [shownSoundsProvider] of a message as long as its controls can be
/// seen. What it builds goes through [sighted].
mixin ShowsSound<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  String get soundKey;
  late final ShownSounds _shown = ref.read(shownSoundsProvider.notifier);

  /// The key that counts as seen now.
  String? _told;

  void _tell(String? key) {
    if (_told == key) return;
    if (_told case final before?) _shown.leave(before);
    if (key != null) _shown.show(key);
    _told = key;
  }

  Widget sighted(Widget child) => AppSight(
    onChanged: (isSeen) => _tell(isSeen ? soundKey : null),
    child: child,
  );

  @override
  void didUpdateWidget(T oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_told != null) _tell(soundKey);
  }

  @override
  void dispose() {
    _tell(null);
    super.dispose();
  }
}

/// A voice message in its bubble.
///
/// Its words get their place in [AppVoiceMessage.below].
class VoiceView extends ConsumerStatefulWidget {
  const VoiceView({
    super.key,
    required this.chatId,
    required this.message,
    required this.presses,
  });

  final String chatId;
  final Message message;
  final AttachmentPresses presses;

  @override
  ConsumerState<VoiceView> createState() => _VoiceViewState();
}

class _VoiceViewState extends ConsumerState<VoiceView> with ShowsSound {
  @override
  String get soundKey => widget.message.key;

  AttachmentPlace get _place => (
    chatId: widget.chatId,
    messageKey: widget.message.key,
    part: AttachmentPart.full,
  );

  @override
  void initState() {
    super.initState();
    // Small ones are here before somebody presses.
    scheduleMicrotask(() {
      if (!mounted) return;
      unawaited(
        ref.read(attachmentStatusProvider(_place).notifier).loadUnasked(),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final VoiceView(:message, :presses) = widget;
    final content = message.content as AttachmentContent;
    final playing = ref.read(playingProvider.notifier);
    final view = ref.watch(playingProvider);
    final now = view.now?.key == message.key ? view.now : null;
    final status = ref.watch(attachmentStatusProvider(_place));
    final system = ref.read(systemFilesProvider);
    final length = playing.lengthOf(message);
    final isUnheard = ref.watch(
      heardVoicesProvider.select((heard) => heard.isUnheard(message)),
    );
    // One that is all the same says nothing.
    final sent = content.waveform.toSet().length > 1
        ? content.waveform
        : ref.watch(waveformProvider(_place)).value ?? const <int>[];
    final levels = [
      for (final level in sent) level / AttachmentContent.loudest,
    ];
    final isOnWay =
        message.delivery != null && message.delivery != Delivery.sent;
    final failed = message.delivery == Delivery.failed;
    final isSending = isOnWay && !failed;
    final progress = failed ? null : status?.progress;
    final problem = view.problems[message.key];
    final loadProblem = isOnWay ? null : status?.problem;
    final isLoading = now?.isLoading ?? false;
    final isPlaying = now?.isPlaying ?? false;
    return sighted(
      ValueListenableBuilder(
        valueListenable: now == null
            ? AlwaysStoppedAnimation(view.places[message.key] ?? Duration.zero)
            : playing.position,
        builder: (context, at, _) => AppVoiceMessage(
          levels: levels,
          value: shareAt(at, length),
          time: now == null && at == Duration.zero
              ? texts.length(length ?? Duration.zero)
              : texts.playedOf(at, length),
          isPlaying: isPlaying,
          isLoading: isLoading,
          progress: isLoading ? shareOf(progress) : null,
          playLabel: isLoading
              ? texts.attachmentStop
              : isPlaying
              ? texts.playPause
              : texts.playPlay,
          onPlay: () => unawaited(playing.toggle(widget.chatId, message)),
          texts: texts.place(at, length),
          onSeek: length == null
              ? null
              : (share) => playing.seek(message, share),
          onStep: (by) => playing.stepBy(message, by),
          isUnheard: isUnheard,
          speed: now == null
              ? null
              : (
                  text: texts.speed(now.speed),
                  label: texts.speedLabel(now.speed),
                  onPressed: playing.nextSpeed,
                ),
          warning: loadProblem != null
              ? texts.loadProblem(loadProblem)
              : problem != null
              ? texts.playProblem(problem, system)
              : content.cameUnencrypted
              ? texts.attachmentUnencrypted
              : null,
          onAccent: message.isMine,
          touch: isTouchPlatform,
          end: _end(
            texts,
            system,
            onAccent: message.isMine,
            failed: failed && status?.problem != AttachmentProblem.tooLarge,
            isSending: isSending && progress != null,
            problem: problem,
          ),
        ),
      ),
    );
  }

  /// What can be done about it besides playing.
  Widget? _end(
    AppLocalizations texts,
    SystemFiles system, {
    required bool onAccent,
    required bool failed,
    required bool isSending,
    required PlayerProblem? problem,
  }) {
    final VoiceView(:message, :presses) = widget;
    final (icon, label, act) = failed
        ? (AppIcons.retry, texts.retry, presses.onRetry)
        : isSending
        ? (AppIcons.close, texts.takeBack, presses.onTakeBack)
        : problem != null && worksElsewhere(problem)
        ? (
            system.canSave ? AppIcons.save : AppIcons.share,
            texts.keeping(system),
            presses.onKeep,
          )
        : (null, '', presses.onOpen);
    if (icon == null) return null;
    return AppIconButton(
      icon: AppIcon(
        icon,
        color: onAccent ? AppTheme.of(context).colors.onAccent : null,
      ),
      label: label,
      touch: isTouchPlatform,
      onPressed: () => act(message),
    );
  }
}

/// A file with sound: its quiet row, with a button in place of the symbol, and
/// a line to move through it. The line is there from the beginning: a row that
/// grew would move the button away from the finger.
class SoundView extends ConsumerStatefulWidget {
  const SoundView({
    super.key,
    required this.chatId,
    required this.message,
    required this.presses,
  });

  final String chatId;
  final Message message;
  final AttachmentPresses presses;

  @override
  ConsumerState<SoundView> createState() => _SoundViewState();
}

class _SoundViewState extends ConsumerState<SoundView> with ShowsSound {
  @override
  String get soundKey => widget.message.key;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final SoundView(:message, :chatId) = widget;
    final playing = ref.read(playingProvider.notifier);
    final view = ref.watch(playingProvider);
    final now = view.now?.key == message.key ? view.now : null;
    final problem = view.problems[message.key];
    final system = ref.read(systemFilesProvider);
    final length = playing.lengthOf(message);
    final place = view.places[message.key];
    final color = message.isMine ? theme.colors.onAccent : theme.colors.text;
    final isLoading = now?.isLoading ?? false;
    final isPlaying = now?.isPlaying ?? false;
    final status = isLoading
        ? ref.watch(
            attachmentStatusProvider((
              chatId: chatId,
              messageKey: message.key,
              part: AttachmentPart.full,
            )),
          )
        : null;
    return sighted(
      FileRowView(
        chatId: chatId,
        message: message,
        presses: widget.presses,
        problem: problem == null ? null : texts.playProblem(problem, system),
        action: problem != null && worksElsewhere(problem)
            ? AppFileAction(
                system.canSave ? AppIcons.save : AppIcons.share,
                texts.keeping(system),
                () => widget.presses.onKeep(message),
              )
            : null,
        play: AppPlayButton(
          isPlaying: isPlaying,
          isLoading: isLoading,
          progress: shareOf(status?.progress),
          label: isLoading
              ? texts.attachmentStop
              : isPlaying
              ? texts.playPause
              : texts.playPlay,
          onPressed: () => unawaited(playing.toggle(chatId, message)),
          color: color,
          ground: message.isMine
              ? theme.colors.quoteOnAccent
              : theme.colors.quoteTheirs,
        ),
        track: problem != null
            ? null
            : ValueListenableBuilder(
                valueListenable: now == null
                    ? AlwaysStoppedAnimation(place ?? Duration.zero)
                    : playing.position,
                builder: (context, at, _) => Row(
                  children: [
                    Expanded(
                      child: AppSlider(
                        value: shareAt(at, length),
                        texts: texts.place(at, length),
                        onChanged: length == null
                            ? null
                            : (share) => playing.seek(message, share),
                        onStep: (by) => playing.stepBy(message, by),
                        color: color,
                        touch: isTouchPlatform,
                      ),
                    ),
                    const SizedBox(width: 10),
                    ExcludeSemantics(
                      child: Text(
                        texts.playedOf(at, length),
                        style: countingStyle(
                          theme.text(AppTextSizes.caption, color: color),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

/// The bar for what plays while its message is somewhere else.
class PlayingBar extends ConsumerWidget {
  const PlayingBar({super.key, this.padding = EdgeInsets.zero});

  /// Around it while it is there.
  final EdgeInsets padding;

  /// Whether something plays that has no controls on the screen.
  static bool isNeeded(WidgetRef ref) {
    final key = ref.watch(playingProvider.select((view) => view.now?.key));
    return key != null &&
        !ref.watch(shownSoundsProvider.select((shown) => shown.contains(key)));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final now = ref.watch(playingProvider.select((view) => view.now));
    final isShown = isNeeded(ref) && now != null;
    return AnimatedSize(
      duration: AppTheme.of(context).duration(AppDurations.fast),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      clipBehavior: Clip.none,
      child: isShown
          ? Padding(padding: padding, child: _bar(context, ref, texts, now))
          : const SizedBox(width: double.infinity),
    );
  }

  Widget _bar(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations texts,
    NowPlaying now,
  ) {
    final playing = ref.read(playingProvider.notifier);
    final content = now.message.content as AttachmentContent;
    final isSound = content.kind == AttachmentKind.sound;
    final title = isSound ? texts.fileName(content) : texts.author(now.message);
    final kind = texts.attachmentKind(content.kind);
    final length = playing.lengthOf(now.message);
    final chat = ref.watch(
      chatsProvider.select(
        (chats) => chats.where((c) => c.id == now.chatId).firstOrNull,
      ),
    );
    // With one person it is the name above it.
    final chatName = chat == null || chat.isDirect && !isSound
        ? null
        : texts.chatName(chat);
    List<String> keys(AppAction action) =>
        isTouchPlatform ? const [] : shortcutOf(context, action);
    return ValueListenableBuilder(
      valueListenable: playing.position,
      builder: (context, at, _) => AppPlayingBar(
        title: title,
        text: [texts.playedOf(at, length), ?chatName].join(' · '),
        semanticLabel: [kind, title, ?chatName].join(', '),
        value: shareAt(at, length),
        isPlaying: now.isPlaying,
        playLabel: now.isPlaying ? texts.playPause : texts.playPlay,
        playKeys: keys(AppAction.playVoiceMessage),
        onPlay: () => unawaited(playing.toggleNow()),
        openLabel: texts.playShow,
        onOpen: () => showPlaying(ref),
        closeLabel: texts.actionStopPlaying,
        closeKeys: keys(AppAction.stopPlaying),
        onClose: playing.stop,
        speed: isSound
            ? null
            : (
                text: texts.speed(now.speed),
                label: texts.speedLabel(now.speed),
                onPressed: playing.nextSpeed,
              ),
      ),
    );
  }
}

/// Goes to the message that plays, whatever chat it is in.
void showPlaying(WidgetRef ref) {
  final now = ref.read(playingProvider).now;
  if (now == null) return;
  ref.read(jumpProvider.notifier).open(now.chatId, messageId: now.message.id);
}
