// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../shared/failure_text.dart';

/// Finds people by name, full Matrix ID or link while somebody types. Everybody
/// is shown with their ID, because a name can be chosen freely.
class PeopleFinder extends ConsumerStatefulWidget {
  const PeopleFinder({
    super.key,
    required this.label,
    required this.initial,
    required this.onChanged,
    required this.onPerson,
    this.hint,
    this.noteOf,
    this.isChosen,
    this.canPress,
    this.busyId,
    this.onRoom,
    this.whenEmpty = const [],
  });

  final String label;
  final String initial;
  final ValueChanged<String> onChanged;
  final ValueChanged<Person> onPerson;
  final String? hint;

  /// Something to know about a person, at the end of the line.
  final String? Function(String userId)? noteOf;

  /// For choosing several.
  final bool Function(String userId)? isChosen;

  /// Whether a person can be chosen. Without it everybody can.
  final bool Function(String userId)? canPress;

  /// With whom something is being done now.
  final String? busyId;

  /// If links to chats have a use here.
  final ValueChanged<RoomLink>? onRoom;

  /// Below the field while it is empty, before the known people.
  final List<Widget> whenEmpty;

  @override
  ConsumerState<PeopleFinder> createState() => _PeopleFinderState();
}

class _PeopleFinderState extends ConsumerState<PeopleFinder> {
  /// What is left from last time is chosen, so that typing replaces it.
  late final _text = TextEditingController.fromValue(
    TextEditingValue(
      text: widget.initial,
      selection: TextSelection(
        baseOffset: 0,
        extentOffset: widget.initial.length,
      ),
    ),
  );
  Timer? _pause;

  /// The first line below the field.
  final _first = FocusNode();

  /// The words that [_found] belongs to, while there are any.
  String _asked = '';
  List<FoundPerson>? _found;
  AccountException? _problem;

  /// A name as servers allow them, without its server.
  static final _localPart = RegExp(r'^@?[a-z0-9._=/+-]+$');

  @override
  void initState() {
    super.initState();
    if (widget.initial.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _search());
    }
  }

  @override
  void dispose() {
    _pause?.cancel();
    _first.dispose();
    _text.dispose();
    super.dispose();
  }

  void _onChanged(String text) {
    widget.onChanged(text);
    _pause?.cancel();
    setState(() {
      _found = null;
      _problem = null;
      _asked = '';
    });
    // Not every letter is a question to the server.
    _pause = Timer(AppDurations.base, _search);
  }

  Future<void> _search() async {
    if (!mounted) return;
    final words = _text.text.trim();
    final account = ref.read(accountProvider);
    final directory = account.directory;
    // A link to a chat is only looked at after a press.
    if (words.isEmpty || directory.readLink(words) is RoomLink) return;
    setState(() {
      _asked = words;
      _problem = null;
    });
    List<FoundPerson>? found;
    AccountException? problem;
    try {
      found = await directory.findPeople(words);
      // Not everybody is in the list of the server. Who knows the exact name
      // finds them all the same.
      final own = account.identity?.userId;
      if (found.isEmpty && own != null && _localPart.hasMatch(words)) {
        final name = words.startsWith('@') ? words : '@$words';
        found = [
          for (final person in await directory.findPeople(
            '$name${own.substring(own.indexOf(':'))}',
          ))
            if (person.isConfirmed) person,
        ];
      }
    } on AccountException catch (e) {
      problem = e;
    }
    if (!mounted || _asked != words) return;
    setState(() {
      _found = found;
      _problem = problem;
    });
  }

  /// Who [words] name exactly, by their ID, their link, or their name on the
  /// server of the user.
  String? _named(String words) {
    final account = ref.read(accountProvider);
    if (account.directory.readLink(words) case PersonLink(:final userId)) {
      return userId;
    }
    if (!_localPart.hasMatch(words)) return null;
    final own = account.identity?.userId ?? ':';
    final name = words.startsWith('@') ? words : '@$words';
    return '$name${own.substring(own.indexOf(':'))}';
  }

  /// Whom Enter takes: somebody the user knows, or the one person that was
  /// named exactly. For everybody else the keyboard goes to the list first.
  Person? _next(Map<String, FoundPerson> shown, Set<String> contacts) {
    final words = _text.text.trim();
    final first = shown.values.firstOrNull;
    if (words.isEmpty || first == null || !_canPress(first.person.id)) {
      return null;
    }
    final confirmed = shown.values.where((f) => f.isConfirmed);
    final isNamed =
        first.isConfirmed &&
        confirmed.length == 1 &&
        first.person.id == _named(words);
    return contacts.contains(first.person.id) || isNamed ? first.person : null;
  }

  void _submit(Person? next, {required bool hasRows}) {
    if (next != null) return widget.onPerson(next);
    if (hasRows && _found != null) return _first.requestFocus();
    _pause?.cancel();
    unawaited(_search());
  }

  /// From the field into the lines. Up again goes by itself.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.arrowDown ||
        _first.context == null) {
      return KeyEventResult.ignored;
    }
    _first.requestFocus();
    return KeyEventResult.handled;
  }

  bool _canPress(String id) =>
      id != ref.read(accountProvider).identity?.userId &&
      (widget.canPress?.call(id) ?? true);

  /// Those the user writes with, who need no question to the server.
  List<Person> _known(String words) {
    final parts = words.toLowerCase().split(RegExp(r'\s+'));
    return [
      for (final person in ref.watch(contactsProvider).values)
        if ('${person.shownName} ${person.id}'.toLowerCase() case final text
            when parts.every(text.contains))
          person,
    ];
  }

  Widget _row(
    AppLocalizations texts,
    FoundPerson found,
    String? own, {
    required bool isFirst,
    required bool isNext,
  }) {
    final FoundPerson(:person, :isConfirmed) = found;
    final isMe = person.id == own;
    final name = person.shownName;
    final isChosen = isMe ? null : widget.isChosen?.call(person.id);
    return AppPersonRow(
      key: ValueKey(person.id),
      avatar: AppAvatar(id: person.id, name: name, size: 36),
      title: name.isEmpty ? foreignId(person.id) : name,
      text: [
        if (name.isNotEmpty) foreignId(person.id),
        if (!isConfirmed) texts.finderUnconfirmed,
      ].join('\n'),
      isWhole: true,
      note: isMe
          ? texts.you
          : widget.busyId == person.id
          ? texts.finderOpening
          : _text.text.trim().isEmpty
          ? null
          : widget.noteOf?.call(person.id),
      isChosen: isChosen,
      isNext: isNext,
      focusNode: isFirst ? _first : null,
      onPressed: _canPress(person.id) ? () => widget.onPerson(person) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final account = ref.read(accountProvider);
    final own = account.identity?.userId;
    final words = _text.text.trim();
    final link = account.directory.readLink(words);
    final known = words.isEmpty || link == null
        ? _known(words)
        : const <Person>[];
    final shown = <String, FoundPerson>{
      for (final person in known.take(words.isEmpty ? 6 : 20))
        person.id: FoundPerson(person),
      for (final found in _found ?? const <FoundPerson>[])
        found.person.id: found,
    };
    final next = _next(shown, {for (final person in known) person.id});
    final isWaiting =
        words.isNotEmpty &&
        link is! RoomLink &&
        _found == null &&
        _problem == null;
    Widget quiet(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
      child: Text(
        text,
        style: theme.text(AppTextSizes.small, color: theme.colors.textMuted),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: _onKey,
          child: AppTextField(
            label: widget.label,
            controller: _text,
            hint: widget.hint,
            autofocus: true,
            keyboardType: TextInputType.emailAddress,
            action: TextInputAction.search,
            onChanged: _onChanged,
            onSubmitted: (_) => link is RoomLink && widget.onRoom != null
                ? widget.onRoom!(link)
                : _submit(next, hasRows: shown.isNotEmpty),
          ),
        ),
        const SizedBox(height: 8),
        ConstrainedBox(
          // What is found does not push the field around.
          constraints: BoxConstraints(
            minHeight: AppDialog.isSheet(context) ? 200 : 260,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (words.isEmpty) ...widget.whenEmpty,
              if (words.isEmpty && shown.isNotEmpty)
                AppSectionLabel(texts.finderKnown),
              if (link is RoomLink)
                widget.onRoom == null
                    ? quiet(texts.finderOnlyPeople)
                    : AppRow(
                        icon: AppIcons.group,
                        title: texts.finderRoom,
                        text: foreignId(link.address),
                        onPressed: () => widget.onRoom!(link),
                      ),
              for (final (i, found) in shown.values.indexed)
                _row(
                  texts,
                  found,
                  own,
                  isFirst: i == 0,
                  isNext: found.person == next,
                ),
              if (isWaiting)
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Center(
                    child: Semantics(
                      label: texts.finderSearching,
                      child: const AppSpinner(),
                    ),
                  ),
                ),
              if (_found != null && shown.isEmpty)
                Semantics(liveRegion: true, child: quiet(texts.finderNothing)),
              if (_problem case final problem?)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: AppNotice(
                    icon: AppIcon(AppIcons.warning),
                    tone: AppNoticeTone.warning,
                    text: texts.problem(problem),
                    actions: [
                      AppButton(
                        label: texts.tryAgain,
                        onPressed: () => unawaited(_search()),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
