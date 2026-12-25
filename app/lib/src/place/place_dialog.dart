// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../lanes/lane_texts.dart';
import '../lanes/lanes_controller.dart';
import '../shared/failure_text.dart';
import 'place_texts.dart';

/// Sends a place whose coordinates somebody types or pastes. It asks neither the
/// system nor a server for anything.
///
/// What was typed stays in this dialog: it is no draft and is stored nowhere.
class PlaceDialog extends ConsumerStatefulWidget {
  const PlaceDialog({
    super.key,
    required this.chatId,
    required this.to,
    this.onStored,
  });

  /// The place goes there, whichever chat is open below by then.
  final String chatId;

  /// The name of the chat.
  final String to;

  /// The place is stored, and will go out.
  final VoidCallback? onStored;

  @override
  ConsumerState<PlaceDialog> createState() => _PlaceDialogState();
}

enum _Exactness { exact, area }

class _PlaceDialogState extends ConsumerState<PlaceDialog> {
  final _text = TextEditingController();
  final _focus = FocusNode();

  /// Nobody is told that something is wrong while they are still typing.
  Timer? _pause;
  TypedPlaceProblem? _shownProblem;
  String _before = '';

  /// Never chosen beforehand.
  _Exactness? _exactness;
  bool _isStoring = false;
  AccountFailure? _failure;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
  }

  @override
  void dispose() {
    _pause?.cancel();
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  TypedPlace get _typed => readTypedPlace(
    _text.text,
    // "Ost". Elsewhere it can be "ouest" or "oeste".
    oIsEast: Localizations.localeOf(context).languageCode == 'de',
  );

  void _onFocus() {
    if (!_focus.hasFocus) _showProblem();
  }

  void _onChanged(String text) {
    final isPasted = text.length > _before.length + 1;
    _before = text;
    _pause?.cancel();
    _failure = null;
    final problem = _typed.problem;
    if (problem == null || isPasted || problem == _shownProblem) {
      return setState(() => _shownProblem = problem);
    }
    setState(() => _shownProblem = null);
    _pause = Timer(AppDurations.linger, _showProblem);
  }

  void _showProblem() {
    _pause?.cancel();
    if (mounted) setState(() => _shownProblem = _typed.problem);
  }

  /// Enter never sends a place: it leads on to the question how exactly.
  void _onSubmitted(String _) {
    _showProblem();
    if (_typed.point == null) return;
    isTouchPlatform ? _focus.unfocus() : _focus.nextFocus();
  }

  Future<void> _send() async {
    final point = switch (_exactness) {
      _Exactness.exact => _typed.point,
      _Exactness.area => _typed.point?.area,
      null => null,
    };
    if (point == null || _isStoring) return;
    setState(() {
      _isStoring = true;
      _failure = null;
    });
    final failure = await ref
        .read(timelineProvider(widget.chatId).notifier)
        .sendNew(NewPlace(point));
    if (failure == null) widget.onStored?.call();
    if (!mounted) return;
    if (failure == null) {
      // The dialog can have been taken away meanwhile.
      if (ModalRoute.of(context)?.isActive ?? false) Navigator.pop(context);
      return;
    }
    setState(() {
      _isStoring = false;
      _failure = failure;
    });
  }

  @override
  Widget build(BuildContext context) {
    // Keeps the messages open as long as this is.
    ref.listen(timelineProvider(widget.chatId), (_, _) {});
    final lanes = ref.watch(lanesProvider(widget.chatId));
    final isOpenToAll = ref.watch(
      chatsProvider.select(
        (chats) =>
            chats.any((chat) => chat.id == widget.chatId && !chat.isEncrypted),
      ),
    );
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final quiet = theme.text(AppTextSizes.small, color: theme.colors.textMuted);
    final point = _typed.point;
    return AppDialog(
      title: texts.actionShareLocation,
      closeLabel: texts.close,
      isHeld: _isStoring,
      actions: [
        AppButton(
          label: texts.send,
          kind: AppButtonKind.primary,
          busy: _isStoring,
          onPressed: point == null || _exactness == null
              ? null
              : () => unawaited(_send()),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
            child: Text(
              texts.goesTo(context, widget.to, lanes, lanes.selected?.threadId),
              style: quiet,
            ),
          ),
          if (isOpenToAll) ...[
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: texts.placeUnencrypted,
            ),
            const SizedBox(height: 16),
          ],
          AppTextField(
            label: texts.placeField,
            controller: _text,
            focusNode: _focus,
            autofocus: true,
            enabled: !_isStoring,
            placeholder: placeExample,
            hint: texts.placeHint,
            error: switch (_shownProblem) {
              final problem? => texts.placeProblem(problem),
              null => null,
            },
            action: TextInputAction.done,
            onChanged: _onChanged,
            onSubmitted: _onSubmitted,
          ),
          const SizedBox(height: 18),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 4),
            // The choices carry it for screen readers.
            child: ExcludeSemantics(
              child: Text(
                texts.placeChoice,
                style: theme.text(AppTextSizes.small, weight: FontWeight.w600),
              ),
            ),
          ),
          AppChoices<_Exactness>(
            label: texts.placeChoice,
            value: _exactness,
            onChanged: point == null || _isStoring
                ? null
                : (value) => setState(() => _exactness = value),
            choices: [
              (
                value: _Exactness.exact,
                title: texts.placeExact,
                text: _leaves(texts, point) ?? texts.placeExactHint,
              ),
              (
                value: _Exactness.area,
                title: texts.placeArea,
                text: _leaves(texts, point?.area) ?? texts.placeAreaHint,
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
            child: Text(texts.placeNote, style: quiet),
          ),
          if (_failure case final failure?) ...[
            const SizedBox(height: 14),
            Semantics(
              liveRegion: true,
              child: AppNotice(
                icon: AppIcon(AppIcons.warning),
                tone: AppNoticeTone.warning,
                text: texts.failure(failure),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// What others will get, in the words of the card.
  static String? _leaves(AppLocalizations texts, GeoPoint? point) =>
      point == null
      ? null
      : [
          texts.placeCoordinates(point),
          ?texts.placeAccuracy(point),
        ].join(' · ');
}
