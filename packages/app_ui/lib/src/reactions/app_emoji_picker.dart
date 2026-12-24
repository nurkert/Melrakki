// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../controls/app_spinner.dart';
import '../controls/app_tooltip.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../input/app_text_field.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../layers/app_glass.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';

@immutable
final class AppEmoji {
  AppEmoji(this.symbol, this.name, String words)
    : _search = ' $name $words'.toLowerCase();

  final String symbol;
  final String name;

  /// Every word has a space before it.
  final String _search;

  bool _matches(List<String> words) =>
      words.every((word) => _search.contains(' $word'));
}

@immutable
final class AppEmojiGroup {
  const AppEmojiGroup(this.name, this.emoji);

  final String name;
  final List<AppEmoji> emoji;
}

/// The emoji of [groups] that fit to [text]: first those that have it as whole
/// words, then those whose name begins with it.
List<AppEmoji> findEmoji(List<AppEmojiGroup> groups, String text) {
  final words = text
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((word) => word.isNotEmpty)
      .toList();
  if (words.isEmpty) return const [];
  final found = [
    for (final group in groups)
      for (final emoji in group.emoji)
        if (emoji._matches(words)) emoji,
  ];
  final whole = [for (final word in words) ' $word '];
  int rank(AppEmoji emoji) {
    final isNamed = emoji._search.startsWith(' ${words.first}');
    final hasWords = whole.every('${emoji._search} '.contains);
    return (hasWords ? 0 : 2) + (isNamed ? 0 : 1);
  }

  final ranks = {for (final emoji in found) emoji: rank(emoji)};
  return [
    for (var i = 0; i < 4; i++) ...found.where((emoji) => ranks[emoji] == i),
  ];
}

/// Texts of the picker.
typedef AppEmojiPickerTexts = ({
  String title,
  String search,
  String clear,
  String recent,
  String nothing,
  String failed,
  String close,
});

/// All emoji with a search, near [place] on the screen, on a phone at its
/// lower edge.
Future<void> showAppEmojiPicker(
  BuildContext context, {
  required Rect place,
  required Future<List<AppEmojiGroup>> groups,
  required AppEmojiPickerTexts texts,

  /// The symbols that were chosen last, the newest first.
  List<String> recent = const [],

  /// Below the symbols, such as who can see them.
  String? note,

  /// Gets the place of the symbol on the screen, from where it can fly.
  required void Function(String symbol, Rect from) onSymbol,
}) {
  final box = Navigator.of(context).context.findRenderObject()! as RenderBox;
  final from = box.globalToLocal(place.topLeft) & place.size;
  return showGeneralDialog<void>(
    context: context,
    useRootNavigator: false,
    barrierDismissible: true,
    barrierLabel: texts.close,
    barrierColor: const Color(0x00000000),
    transitionDuration: AppTheme.of(context).reduceMotion
        ? AppDurations.fast
        : AppDurations.base,
    transitionBuilder: (context, animation, _, child) {
      final value = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
      );
      final faded = FadeTransition(opacity: value, child: child);
      return AppTheme.of(context).reduceMotion
          ? faded
          : SlideTransition(
              position: value.drive(
                Tween(begin: const Offset(0, 0.02), end: Offset.zero),
              ),
              child: faded,
            );
    },
    pageBuilder: (context, _, _) {
      final media = MediaQuery.of(context);
      return CustomSingleChildLayout(
        delegate: _PickerPlace(
          from,
          media.padding +
              EdgeInsets.only(bottom: media.viewInsets.bottom) +
              const EdgeInsets.all(12),
        ),
        child: Semantics(
          scopesRoute: true,
          namesRoute: true,
          explicitChildNodes: true,
          label: texts.title,
          child: _Picker(
            groups: groups,
            texts: texts,
            recent: recent,
            note: note,
            onSymbol: onSymbol,
          ),
        ),
      );
    },
  );
}

class _PickerPlace extends SingleChildLayoutDelegate {
  const _PickerPlace(this.from, this.safe);

  final Rect from;
  final EdgeInsets safe;

  static const _size = Size(8 * AppControlSizes.touch + 20, 410);

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final room = safe.deflateSize(constraints.biggest);
    return BoxConstraints.tightFor(
      width: math.min(_size.width, math.max(0, room.width)),
      height: math.min(_size.height, math.max(0, room.height)),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size child) {
    final room = safe.deflateRect(Offset.zero & size);
    // Not much wider than itself: near the thumb.
    if (size.width < 560) {
      return Offset((size.width - child.width) / 2, room.bottom - child.height);
    }
    final fits = from.top - 10 - child.height >= room.top;
    final top = fits ? from.top - 10 - child.height : from.bottom + 10;
    return Offset(
      (from.center.dx - child.width / 2).clamp(
        room.left,
        math.max(room.left, room.right - child.width),
      ),
      top.clamp(room.top, math.max(room.top, room.bottom - child.height)),
    );
  }

  @override
  bool shouldRelayout(_PickerPlace old) => from != old.from || safe != old.safe;
}

class _Picker extends StatefulWidget {
  const _Picker({
    required this.groups,
    required this.texts,
    required this.recent,
    required this.note,
    required this.onSymbol,
  });

  final Future<List<AppEmojiGroup>> groups;
  final AppEmojiPickerTexts texts;
  final List<String> recent;
  final String? note;
  final void Function(String symbol, Rect from) onSymbol;

  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  final _searchFocus = FocusNode();
  final _first = FocusNode();
  final _box = GlobalKey();
  List<AppEmojiGroup> _groups = const [];

  /// With the ones that were chosen last, and a key for the title of each.
  List<(AppEmojiGroup, GlobalKey)> _shown = const [];

  @override
  void initState() {
    super.initState();
    _search.addListener(_onSearch);
    if (!isTouchPlatform) _searchFocus.requestFocus();
  }

  void _onSearch() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {});
  }

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    _searchFocus.dispose();
    _first.dispose();
    super.dispose();
  }

  void _choose(String symbol, BuildContext context) {
    final box = context.findRenderObject()! as RenderBox;
    final from = box.localToGlobal(Offset.zero) & box.size;
    Navigator.pop(this.context);
    widget.onSymbol(symbol, from);
  }

  void _onLoaded(List<AppEmojiGroup> groups) {
    if (identical(groups, _groups)) return;
    _groups = groups;
    final recent = <AppEmoji>[
      for (final symbol in widget.recent)
        ?groups
            .expand((group) => group.emoji)
            .where((emoji) => emoji.symbol == symbol)
            .firstOrNull,
    ];
    _shown = [
      if (recent.isNotEmpty)
        (AppEmojiGroup(widget.texts.recent, recent), GlobalKey()),
      for (final group in groups)
        if (group.emoji.isNotEmpty) (group, GlobalKey()),
    ];
  }

  void _jump(GlobalKey title) {
    final box = title.currentContext?.findRenderObject();
    if (box == null || !_scroll.hasClients) return;
    final position = _scroll.position;
    final to = RenderAbstractViewport.of(box)
        .getOffsetToReveal(box, 0)
        .offset
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    final duration = AppTheme.of(context).duration(AppDurations.base);
    if (duration == Duration.zero) return position.jumpTo(to);
    unawaited(
      position.animateTo(to, duration: duration, curve: Curves.easeOutCubic),
    );
  }

  /// A symbol for each group, which leads there.
  Widget _tabs(AppThemeData theme) {
    Widget tab(AppEmojiGroup group, GlobalKey title) => AppTooltip(
      text: group.name,
      child: AppPressable(
        label: group.name,
        minSize: isTouchPlatform ? AppControlSizes.touch : 0,
        onPressed: () => _jump(title),
        builder: (context, state) => Container(
          height: isTouchPlatform ? AppControlSizes.touch : 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: state.hovered ? theme.colors.hover : null,
            borderRadius: theme.radius(AppRadii.full),
          ),
          child: group.name == widget.texts.recent
              ? AppIcon(
                  AppIcons.clock,
                  size: AppTextSizes.title,
                  color: theme.colors.textMuted,
                )
              : Text(
                  group.emoji.first.symbol,
                  textScaler: TextScaler.noScaling,
                  style: theme
                      .text(AppTextSizes.title)
                      .copyWith(letterSpacing: 0),
                ),
        ),
      ),
    );
    if (isTouchPlatform) {
      // Each keeps its size for fingers, so the row can be longer.
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(
          children: [
            for (final (group, title) in _shown)
              SizedBox(width: AppControlSizes.touch, child: tab(group, title)),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 2),
      child: Row(
        children: [
          for (final (group, title) in _shown)
            Expanded(child: tab(group, title)),
        ],
      ),
    );
  }

  /// From the field into the symbols. Up again goes by itself.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.arrowDown ||
        _first.context == null) {
      return KeyEventResult.ignored;
    }
    _first.requestFocus();
    return KeyEventResult.handled;
  }

  Widget _cell(AppThemeData theme, AppEmoji emoji, {required bool isFirst}) =>
      Builder(
        key: ValueKey(emoji.symbol),
        builder: (context) => AppPressable(
          focusNode: isFirst ? _first : null,
          label: emoji.name,
          minSize: AppControlSizes.touch,
          onPressed: () => _choose(emoji.symbol, context),
          builder: (context, state) => Container(
            width: AppControlSizes.touch,
            height: AppControlSizes.touch,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: state.hovered ? theme.colors.tint : null,
              shape: BoxShape.circle,
            ),
            child: Text(
              emoji.symbol,
              textScaler: TextScaler.noScaling,
              style: theme.text(AppTextSizes.large).copyWith(letterSpacing: 0),
            ),
          ),
        ),
      );

  Widget _grid(AppThemeData theme, List<AppEmoji> emoji, {bool isTop = false}) {
    const cells = SliverGridDelegateWithMaxCrossAxisExtent(
      // Slightly more than one cell, so that each keeps its size for fingers.
      maxCrossAxisExtent: AppControlSizes.touch * 1.18,
      mainAxisExtent: AppControlSizes.touch,
    );
    return SliverGrid.builder(
      gridDelegate: cells,
      itemCount: emoji.length,
      itemBuilder: (_, i) => _cell(theme, emoji[i], isFirst: isTop && i == 0),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final texts = widget.texts;
    final small = theme.text(AppTextSizes.small, color: colors.textMuted);
    Widget said(String text) => SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Semantics(
          liveRegion: true,
          child: Text(text, textAlign: TextAlign.center, style: small),
        ),
      ),
    );
    return AppGlass(
      key: _box,
      isSolid: true,
      radius: AppRadii.xxl,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
            child: Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onKeyEvent: _onKey,
              child: AppSearchField(
                controller: _search,
                focusNode: _searchFocus,
                label: texts.search,
                clearLabel: texts.clear,
                touch: isTouchPlatform,
                onSubmitted: (_) {
                  final first = findEmoji(_groups, _search.text).firstOrNull;
                  if (first == null) return;
                  _choose(first.symbol, _box.currentContext!);
                },
              ),
            ),
          ),
          Expanded(
            child: FutureBuilder(
              future: widget.groups,
              builder: (context, loaded) {
                if (loaded.hasData) _onLoaded(loaded.data!);
                final isSearching = _search.text.trim().isNotEmpty;
                final found = isSearching
                    ? findEmoji(_groups, _search.text)
                    : const <AppEmoji>[];
                final symbols = CustomScrollView(
                  controller: _scroll,
                  slivers: [
                    if (loaded.hasError)
                      said(texts.failed)
                    else if (!loaded.hasData)
                      const SliverFillRemaining(
                        child: Center(child: AppLateSpinner()),
                      )
                    else if (isSearching && found.isEmpty)
                      said(texts.nothing)
                    else if (isSearching)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
                        sliver: _grid(theme, found, isTop: true),
                      )
                    else
                      for (final (i, (group, title)) in _shown.indexed) ...[
                        SliverToBoxAdapter(
                          child: Padding(
                            key: title,
                            padding: EdgeInsets.fromLTRB(
                              20,
                              i == 0 ? 6 : 14,
                              20,
                              2,
                            ),
                            child: Semantics(
                              header: true,
                              child: Text(
                                group.name,
                                style: theme.text(
                                  AppTextSizes.small,
                                  weight: FontWeight.w600,
                                  color: colors.textMuted,
                                ),
                              ),
                            ),
                          ),
                        ),
                        SliverPadding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          sliver: _grid(theme, group.emoji, isTop: i == 0),
                        ),
                      ],
                    const SliverToBoxAdapter(child: SizedBox(height: 10)),
                  ],
                );
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!isSearching && _shown.length > 1) _tabs(theme),
                    Expanded(child: symbols),
                  ],
                );
              },
            ),
          ),
          if (widget.note case final note?)
            Container(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: colors.separator)),
              ),
              child: Text(
                note,
                style: theme.text(
                  AppTextSizes.caption,
                  color: colors.textMuted,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
