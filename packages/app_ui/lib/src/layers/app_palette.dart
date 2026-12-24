// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_button.dart';
import '../controls/app_key_cap.dart';
import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../input/app_text_input.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_dialog.dart';

/// One thing that an [AppPalette] offers.
@immutable
final class AppPaletteEntry<T> {
  const AppPaletteEntry({
    required this.value,
    required this.title,
    required this.leading,
    this.text,
    this.note,
    this.shortcut = const [],
    this.isWayOn = false,
    required this.label,
  });

  /// What is chosen by it.
  final T value;
  final String title;

  /// A picture or a symbol before the title.
  final Widget leading;

  /// Below the title, never cut: what tells it from another one.
  final String? text;

  /// A quiet word at the end, such as where it belongs. On one line, and cut
  /// before the title loses its room.
  final String? note;
  final List<String> shortcut;

  /// Not something that was found, but where else somebody can look. It is
  /// there for every text.
  final bool isWayOn;

  /// All of it in words. Read aloud.
  final String label;
}

/// Texts of an [AppPalette].
typedef AppPaletteTexts = ({
  /// What the palette is for. Read aloud.
  String title,
  String field,
  String close,

  /// Also read aloud if there are only ways on.
  String nothing,

  /// The label of an entry and its place in the list. Read aloud.
  String Function(String label, int place, int count) place,
});

/// A field and a list below it: whoever types finds, Enter takes the marked
/// entry. Belongs into a dialog, which it closes with the value of the entry.
class AppPalette<T> extends StatefulWidget {
  const AppPalette({super.key, required this.texts, required this.entriesFor});

  final AppPaletteTexts texts;

  /// What fits to the text, the best first. The first one is marked.
  final List<AppPaletteEntry<T>> Function(String text) entriesFor;

  @override
  State<AppPalette<T>> createState() => _AppPaletteState<T>();
}

class _AppPaletteState<T> extends State<AppPalette<T>> {
  static const _width = 560.0;
  static const _mostHeight = 440.0;

  final _text = TextEditingController();
  final _scroll = ScrollController();
  final _marked = GlobalKey();
  late List<AppPaletteEntry<T>> _entries = widget.entriesFor('');
  String _shownFor = '';
  int _at = 0;
  Timer? _saying;

  @override
  void initState() {
    super.initState();
    _text.addListener(_onText);
  }

  @override
  void didUpdateWidget(AppPalette<T> old) {
    super.didUpdateWidget(old);
    // Something behind it changed, such as a new message. The mark stays at
    // what it was at.
    final value = _entries.elementAtOrNull(_at)?.value;
    _entries = widget.entriesFor(_shownFor);
    final now = _entries.indexWhere((e) => e.value == value);
    _at = now < 0 ? 0 : now;
  }

  @override
  void dispose() {
    _saying?.cancel();
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onText() {
    if (_text.text == _shownFor) return;
    _shownFor = _text.text;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _entries = widget.entriesFor(_shownFor);
      _at = 0;
    });
    // Once somebody stops typing: what Enter would take.
    _saying?.cancel();
    _saying = Timer(AppDurations.hint, () {
      _say(
        [
          if (_entries.every((e) => e.isWayOn)) widget.texts.nothing,
          if (_entries.isNotEmpty) _place,
        ].join(' '),
      );
    });
  }

  /// The marked entry in words.
  String get _place =>
      widget.texts.place(_entries[_at].label, _at + 1, _entries.length);

  void _say(String text) => unawaited(
    SemanticsService.sendAnnouncement(
      View.of(context),
      text,
      Directionality.of(context),
    ),
  );

  void _mark(int at, {bool isByKey = true}) {
    if (at == _at || _entries.isEmpty) return;
    setState(() => _at = at);
    if (!isByKey) return;
    // The keyboard stays in the field, so nothing else reads the entry.
    _saying?.cancel();
    _say(_place);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _marked.currentContext?.findRenderObject();
      if (!mounted || row == null || !_scroll.hasClients) return;
      final position = _scroll.position;
      for (final policy in const [
        ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      ]) {
        unawaited(position.ensureVisible(row, alignmentPolicy: policy));
      }
    });
  }

  void _choose(int at) {
    if (at < _entries.length) Navigator.pop(context, _entries[at].value);
  }

  /// Rows on one page.
  int get _page {
    final height = _marked.currentContext?.size?.height ?? 0;
    if (height == 0 || !_scroll.hasClients) return 1;
    return (_scroll.position.viewportDimension / height).floor().clamp(1, 20);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final composing = _text.value.composing;
    if (event is KeyUpEvent || composing.isValid && !composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    final last = _entries.length - 1;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        _mark(_at >= last ? 0 : _at + 1);
      case LogicalKeyboardKey.arrowUp:
        _mark(_at <= 0 ? last : _at - 1);
      case LogicalKeyboardKey.pageDown:
        _mark((_at + _page).clamp(0, last < 0 ? 0 : last));
      case LogicalKeyboardKey.pageUp:
        _mark((_at - _page).clamp(0, last < 0 ? 0 : last));
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        if (event is KeyDownEvent) _choose(_at);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final texts = widget.texts;
    final isSheet = AppDialog.isSheet(context);
    final list = _list(AppTheme.of(context), isSheet: isSheet);
    return AppDialog.pages(
      width: _width,
      isHigh: true,
      closeLabel: texts.close,
      backLabel: texts.close,
      onBack: null,
      pages: [
        AppDialogPage(
          key: const ValueKey('palette'),
          title: texts.title,
          hasTitle: false,
          isList: true,
          head: _field(AppTheme.of(context), isSheet: isSheet),
          child: isSheet
              // The keyboard is open, so its height stays the same.
              ? SizedBox.expand(child: list)
              : ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: _mostHeight),
                  child: list,
                ),
        ),
      ],
    );
  }

  Widget _field(AppThemeData theme, {required bool isSheet}) {
    final texts = widget.texts;
    return Container(
      constraints: const BoxConstraints(minHeight: 60),
      padding: const EdgeInsetsDirectional.fromSTEB(24, 6, 12, 6),
      child: Row(
        children: [
          AppIcon(AppIcons.search, color: theme.colors.textMuted),
          const SizedBox(width: 12),
          Expanded(
            child: Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onKeyEvent: _onKey,
              child: AppTextInput(
                controller: _text,
                label: texts.field,
                placeholder: texts.field,
                autofocus: true,
                style: theme.text(AppTextSizes.title),
                action: TextInputAction.go,
                onSubmitted: (_) => _choose(_at),
              ),
            ),
          ),
          if (isSheet)
            AppIconButton(
              icon: AppIcon(AppIcons.close),
              label: texts.close,
              touch: isTouchPlatform,
              onPressed: () => Navigator.pop(context),
            )
          else
            const SizedBox(width: 12),
        ],
      ),
    );
  }

  Widget _list(AppThemeData theme, {required bool isSheet}) {
    if (_entries.isEmpty) {
      return Align(
        alignment: AlignmentDirectional.topStart,
        heightFactor: 1,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(26, 10, 26, 26),
          child: Text(
            widget.texts.nothing,
            style: theme.text(AppTextSizes.body, color: theme.colors.textMuted),
          ),
        ),
      );
    }
    // Few enough to build all of them, so that the mark can go anywhere.
    return ExcludeFocus(
      child: SingleChildScrollView(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, entry) in _entries.indexed)
              KeyedSubtree(
                key: i == _at ? _marked : null,
                child: MouseRegion(
                  // Not when the list scrolls below a resting pointer.
                  onHover: (_) => _mark(i, isByKey: false),
                  child: _Row(
                    entry: entry,
                    isMarked: i == _at,
                    // A phone has no keys to teach.
                    showsKeys: !isSheet,
                    onPressed: () => _choose(i),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.entry,
    required this.isMarked,
    required this.showsKeys,
    required this.onPressed,
  });

  final AppPaletteEntry<Object?> entry;
  final bool isMarked;
  final bool showsKeys;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final quiet = theme.text(AppTextSizes.small, color: colors.textMuted);
    return AppPressable(
      onPressed: onPressed,
      label: entry.label,
      selected: isMarked,
      radius: AppRadii.m,
      shrinks: false,
      builder: (context, state) => Container(
        constraints: BoxConstraints(minHeight: isTouchPlatform ? 48 : 44),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isMarked || state.pressed ? colors.tint : null,
          borderRadius: theme.radius(AppRadii.m),
        ),
        child: LayoutBuilder(
          builder: (context, space) => Row(
            children: [
              SizedBox(width: 30, child: Center(child: entry.leading)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(entry.title, style: theme.text(AppTextSizes.body)),
                    if (entry.text != null) Text(entry.text!, style: quiet),
                  ],
                ),
              ),
              if (entry.note != null) ...[
                const SizedBox(width: 12),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: space.maxWidth * 0.4),
                  child: Text(
                    entry.note!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: quiet,
                  ),
                ),
              ],
              if (showsKeys && entry.shortcut.isNotEmpty) ...[
                const SizedBox(width: 12),
                AppKeyCaps(entry.shortcut),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
