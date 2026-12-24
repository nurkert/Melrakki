// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/chat_actions.dart';
import '../chats/chat_settings_controller.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../home/identity_dialog.dart';
import '../identity/identity_providers.dart';
import '../identity/person_dialog.dart';
import '../search/chat_finder.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';
import '../shared/people_texts.dart';
import 'contact_dialog.dart';
import 'member_pages.dart';
import 'people_chooser.dart';

/// A page above the first one. [_Member] and [_Out] say whom they are about.
sealed class _Page {
  const _Page();
}

enum _Plain { edit, notices, access, history, encryption, link, members }

final class _Simple extends _Page {
  const _Simple(this.kind);
  final _Plain kind;
}

final class _Invite extends _Page {
  const _Invite();
}

final class _Leave extends _Page {
  const _Leave();
}

final class _Member extends _Page {
  const _Member(this.userId);
  final String userId;
}

final class _Out extends _Page {
  const _Out(this.userId, {required this.isBan});
  final String userId;
  final bool isBan;
}

/// Everything about a chat but its messages. Shows only what the user may do.
class ChatDialog extends ConsumerStatefulWidget {
  const ChatDialog({super.key, required this.chatId, this.picture});

  final String chatId;

  /// Chosen before, while the app was covered. The user is asked again.
  final Uint8List? picture;

  @override
  ConsumerState<ChatDialog> createState() => _ChatDialogState();
}

class _ChatDialogState extends ConsumerState<ChatDialog> {
  late final _pages = <_Page>[
    if (widget.picture != null) const _Simple(_Plain.edit),
  ];
  late Uint8List? _chosenPicture = widget.picture;

  /// Whom to invite, in the order they were chosen.
  Map<String, Person> _invited = const {};

  /// Who could not be, together with [_problem].
  String? _problemAbout;
  bool _isBusy = false;
  AccountException? _problem;

  /// What was done on this page, said once.
  String? _done;

  // What is chosen or typed on a page and not saved yet.
  ChatAccess? _access;
  ChatHistory? _history;
  TextEditingController? _name;
  TextEditingController? _topic;
  String _search = '';
  Uri? _link;

  ChatSettingsController get _settings =>
      ref.read(chatSettingsProvider(widget.chatId).notifier);

  /// Outlives this dialog, so that nothing typed is lost by going back.
  late final ChatEdit _edits = ref
      .read(chatEditsProvider)
      .putIfAbsent(widget.chatId, ChatEdit.new);

  @override
  void dispose() {
    _name?.dispose();
    _topic?.dispose();
    super.dispose();
  }

  void _go(_Page page) => setState(() {
    _pages.add(page);
    _problem = _problemAbout = null;
    _done = null;
    _access = null;
    _history = null;
    if (page case _Simple(kind: _Plain.members) || _Leave()) {
      unawaited(Future(_settings.loadMembers));
    }
  });

  void _back() => setState(() {
    if (_pages.removeLast() case _Simple(kind: _Plain.edit)) {
      _name?.dispose();
      _topic?.dispose();
      _name = _topic = null;
    }
    _problem = _problemAbout = null;
    _done = null;
  });

  /// Runs [action] and goes back, or says why it failed.
  Future<bool> _run(
    Future<void> Function() action, {
    int pagesBack = 1,
    String? done,
  }) async {
    if (_isBusy) return false;
    setState(() {
      _isBusy = true;
      _problem = _problemAbout = null;
      _done = null;
    });
    final problem = await problemIn(action);
    if (!mounted) return problem == null;
    setState(() {
      _isBusy = false;
      _problem = problem;
    });
    if (problem != null) return false;
    for (var i = 0; i < pagesBack && _pages.isNotEmpty; i++) {
      _back();
    }
    if (done != null) setState(() => _done = done);
    return true;
  }

  Future<bool> _change(
    Future<void> Function(ChatSettings settings) action, {
    int pagesBack = 1,
    String? done,
  }) => _run(
    () async {
      final problem = await _settings.change(action);
      if (problem != null) throw problem;
    },
    pagesBack: pagesBack,
    done: done,
  );

  Future<void> _leave() async {
    final account = ref.read(accountProvider);
    final open = ref.read(openChatProvider.notifier);
    final isOpen = ref.read(openChatProvider) == widget.chatId;
    if (await _run(() => account.leave(widget.chatId))) {
      if (isOpen) open.open(null);
      if (mounted) Navigator.pop(context);
    }
  }

  /// The identity of the other person, and the way to be sure of it. Null where
  /// there is nobody or more than one to compare with.
  Widget? _identity(AppLocalizations texts, ChatSettingsState state) {
    // What was compared or proven meanwhile.
    ref.watch(identityStatusProvider);
    final person = ref
        .read(accountProvider)
        .ownIdentity
        .personIn(widget.chatId);
    if (person == null) return null;
    final id = person.userId;
    // It can change while somebody looks at this.
    final isNew = ref
        .watch(timelineProvider(widget.chatId))
        .changedIdentities
        .any((i) => i.userId == id);
    final known =
        ref.watch(contactsProvider)[id] ??
        state.members.where((m) => m.person.id == id).firstOrNull?.person;
    return AppRow(
      icon: isNew
          ? AppIcons.warning
          : person.isCompared
          ? AppIcons.shield
          : AppIcons.shieldOpen,
      title: texts.personKey,
      text: isNew ? texts.identityNew : null,
      value: isNew
          ? null
          : person.key == null
          ? texts.identityNone
          : person.isCompared
          ? texts.identityCompared
          : texts.identityNotCompared,
      warns: isNew,
      onPressed: () async {
        await showAppDialog<void>(
          context,
          closeLabel: texts.close,
          // A new identity has to be accepted before it can be compared.
          builder: (_) => isNew
              ? IdentityDialog(chatId: widget.chatId, userId: id)
              : PersonDialog(
                  chatId: widget.chatId,
                  name: texts.personName(known ?? Person(id, '')),
                ),
        );
        if (mounted) setState(() {});
      },
    );
  }

  Future<void> _loadLink() async {
    final directory = ref.read(accountProvider).directory;
    Uri? link;
    await _run(
      () async =>
          link = directory.writeLink(await directory.linkTo(widget.chatId)),
      pagesBack: 0,
    );
    if (mounted && link != null) setState(() => _link = link);
  }

  Future<void> _pickPicture() async {
    final userId = ref.read(userIdProvider);
    final waiting = ref.read(waitingPictureProvider);
    final file = await ref.read(pickPictureProvider)();
    if (file == null) return;
    if (!mounted) {
      // On a phone the chooser covers the app, which closes what is open.
      if (userId != null) {
        waiting.put((userId: userId, chatId: widget.chatId, file: file));
      }
      return;
    }
    await _setPicture(file);
  }

  Future<void> _setPicture(Uint8List? file) async {
    final isDone = await _change((s) => s.setPicture(file), pagesBack: 0);
    if (isDone && mounted) setState(() => _chosenPicture = null);
  }

  /// One after the other. Who could not be invited stays chosen.
  Future<void> _invite() async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _problem = _problemAbout = null;
      _done = null;
    });
    final texts = AppLocalizations.of(context);
    final left = {..._invited};
    AccountException? problem;
    for (final id in _invited.keys) {
      final now = await _settings.change((s) => s.invite(id));
      if (!mounted) return;
      if (now == null) left.remove(id);
      problem ??= now;
      // The others would wait for the same.
      if (now?.failure == AccountFailure.unreachable) break;
    }
    final invited = [
      for (final person in _invited.values)
        if (!left.containsKey(person.id)) person,
    ];
    setState(() {
      _isBusy = false;
      _invited = left;
      if (problem == null) {
        _pages.removeLast();
        _done = invited.length == 1
            ? texts.inviteDone(
                texts.person(invited.single.name, invited.single.id),
              )
            : texts.inviteDoneMany(invited.length);
      } else {
        _problem = problem;
        _problemAbout = texts.inviteFailed(
          left.values.map((p) => texts.person(p.name, p.id)).join(', '),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final view = ref.watch(chatSettingsProvider(widget.chatId));
    ref.listen(chatSettingsProvider(widget.chatId), (_, next) {
      // A field that nobody has touched shows what holds now.
      final (name, topic) = (next.state?.name ?? '', next.state?.topic ?? '');
      if (_edits.name.text == null && _name?.text != name) _name?.text = name;
      if (_edits.topic.text == null && _topic?.text != topic) {
        _topic?.text = topic;
      }
    });
    final chat = ref.watch(
      chatsProvider.select(
        (chats) => chats.where((c) => c.id == widget.chatId).firstOrNull,
      ),
    );
    final state = view.state;
    if (state == null || !state.isMember || chat == null) {
      return AppDialog.pages(
        closeLabel: texts.close,
        backLabel: texts.back,
        onBack: null,
        pages: [
          AppDialogPage(
            key: const ValueKey('none'),
            title: texts.actionChatDetails,
            child: state == null && view.problem == null
                ? const Padding(
                    padding: EdgeInsets.all(40),
                    child: Center(child: AppLateSpinner()),
                  )
                : AppNotice(
                    icon: AppIcon(AppIcons.info),
                    text: state == null
                        ? texts.problem(view.problem!)
                        : texts.detailsOut,
                    actions: [
                      if (state == null)
                        AppButton(
                          label: texts.tryAgain,
                          onPressed: () => unawaited(_settings.open()),
                        ),
                    ],
                  ),
          ),
        ],
      );
    }
    return AppDialog.pages(
      closeLabel: texts.close,
      backLabel: texts.back,
      onBack: _isBusy ? null : _back,
      pages: [
        _main(texts, chat, view, state),
        for (final page in _pages) _page(texts, page, chat, view, state),
      ],
    );
  }

  /// [child] with what went wrong or was done, if [isTop].
  Widget _with(AppLocalizations texts, Widget child, {required bool isTop}) =>
      !isTop || _problem == null && _done == null
      ? child
      : Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _problem == null
                  ? AppNotice(icon: AppIcon(AppIcons.check), text: _done!)
                  : AppNotice(
                      icon: AppIcon(AppIcons.warning),
                      tone: AppNoticeTone.warning,
                      text: [
                        ?_problemAbout,
                        texts.problem(_problem!),
                      ].join('\n'),
                    ),
            ),
            child,
          ],
        );

  AppDialogPage _main(
    AppLocalizations texts,
    Chat chat,
    ChatSettingsView view,
    ChatSettingsState state,
  ) {
    final theme = AppTheme.of(context);
    final rights = state.rights;
    final canEdit =
        rights.canSetName || rights.canSetTopic || rights.canSetPicture;
    final contactId = chat.contactId;
    ref.watch(watchedChatProvider);
    final isUnread = ref.read(chatToastProvider.notifier).isUnread(chat);
    void go(_Plain kind) => _go(_Simple(kind));
    final head = Row(
      children: [
        ChatPicture(chat: chat, picture: view.picture, size: 60),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                texts.chatName(chat),
                style: theme.text(
                  AppTextSizes.heading,
                  weight: FontWeight.w700,
                ),
              ),
              if (contactId ?? state.address case final id?)
                Text(
                  foreignId(id),
                  style: theme.text(
                    AppTextSizes.small,
                    color: theme.colors.textMuted,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
    return AppDialogPage(
      key: const ValueKey('main'),
      title: texts.actionChatDetails,
      child: _with(
        texts,
        isTop: _pages.isEmpty,
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: head,
            ),
            if (state.topic case final topic?)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
                child: Text(topic, style: theme.text(AppTextSizes.body)),
              ),
            const SizedBox(height: 12),
            AppRow(
              icon: state.isEncrypted ? AppIcons.lock : AppIcons.unlocked,
              title: state.isEncrypted
                  ? texts.encrypted
                  : texts.chatUnencrypted,
              text: state.isEncrypted
                  ? texts.encryptedText
                  : rights.canTurnOnEncryption
                  ? texts.encryptionOffer
                  : texts.unencryptedText,
              warns: !state.isEncrypted,
              onPressed: rights.canTurnOnEncryption
                  ? () => go(_Plain.encryption)
                  : null,
            ),
            ?_identity(texts, state),
            AppRow(
              icon: AppIcons.search,
              title: texts.actionSearchChat,
              leads: false,
              onPressed: () {
                Navigator.pop(context);
                if (ref.read(openChatProvider) != chat.id) {
                  ref.read(openChatProvider.notifier).open(chat.id);
                }
                ref.read(chatFinderProvider.notifier).open(chat.id);
              },
            ),
            AppRow(
              icon: chat.notices == ChatNotices.none
                  ? AppIcons.bellOff
                  : AppIcons.bell,
              title: texts.noticesTitle,
              value: texts.notices(chat.notices),
              onPressed: () => go(_Plain.notices),
            ),
            AppRow(
              icon: isUnread ? AppIcons.check : AppIcons.unread,
              title: isUnread ? texts.menuMarkRead : texts.menuMarkUnread,
              leads: false,
              onPressed: () {
                unawaited(
                  ref.read(chatToastProvider.notifier).toggleRead(chat),
                );
                Navigator.pop(context);
              },
            ),
            AppRow(
              icon: AppIcons.group,
              title: texts.membersTitle,
              value: state.memberCount == null ? null : '${state.memberCount}',
              onPressed: () => go(_Plain.members),
            ),
            if (rights.canInvite)
              AppRow(
                icon: AppIcons.invite,
                title: texts.inviteTitle,
                text: contactId == null ? null : texts.inviteToDirect,
                onPressed: () => _go(const _Invite()),
              ),
            if (contactId == null) ...[
              if (canEdit)
                AppRow(
                  icon: AppIcons.edit,
                  title: texts.editChat,
                  onPressed: () => go(_Plain.edit),
                ),
              AppRow(
                icon: AppIcons.globe,
                title: texts.accessTitle,
                value: texts.access(state.access),
                onPressed: rights.accesses.length > 1
                    ? () => go(_Plain.access)
                    : null,
              ),
              AppRow(
                icon: AppIcons.clock,
                title: texts.historyTitle,
                value: texts.history(state.history),
                onPressed: rights.histories.length > 1
                    ? () => go(_Plain.history)
                    : null,
              ),
              AppRow(
                icon: AppIcons.link,
                title: texts.linkShare,
                onPressed: () {
                  _link = null;
                  go(_Plain.link);
                  unawaited(_loadLink());
                },
              ),
            ] else
              AppRow(
                icon: AppIcons.person,
                title: texts.contactMore,
                onPressed: () => _go(_Member(contactId)),
              ),
            AppRow(
              icon: AppIcons.leave,
              title: texts.leave,
              warns: true,
              onPressed: () => _go(const _Leave()),
            ),
          ],
        ),
      ),
    );
  }

  AppDialogPage _page(
    AppLocalizations texts,
    _Page page,
    Chat chat,
    ChatSettingsView view,
    ChatSettingsState state,
  ) {
    final isTop = page == _pages.last;
    AppDialogPage built(
      Object key,
      String title,
      Widget child, [
      List<Widget> actions = const [],
    ]) => AppDialogPage(
      key: ValueKey(key),
      title: title,
      actions: actions,
      child: _with(texts, child, isTop: isTop),
    );
    AppButton save(VoidCallback? action, {String? label}) => AppButton(
      label: label ?? texts.save,
      kind: AppButtonKind.primary,
      busy: _isBusy,
      onPressed: action,
    );
    ChatMember? member(String id) =>
        state.members.where((m) => m.person.id == id).firstOrNull;
    switch (page) {
      case _Simple(kind: _Plain.notices):
        return built(
          _Plain.notices,
          texts.noticesTitle,
          AppChoices<ChatNotices>(
            label: texts.noticesTitle,
            value: chat.notices,
            choices: [
              for (final notices in ChatNotices.values)
                (
                  value: notices,
                  title: texts.notices(notices),
                  text: texts.noticesText(notices),
                ),
            ],
            onChanged: (notices) => unawaited(
              _run(
                () => ref
                    .read(chatToastProvider.notifier)
                    .setNotices(widget.chatId, chat.notices, notices),
              ),
            ),
          ),
        );
      case _Simple(kind: _Plain.access):
        final access = _access ?? state.access;
        return built(
          _Plain.access,
          texts.accessTitle,
          AppChoices<ChatAccess>(
            label: texts.accessTitle,
            value: access,
            choices: texts.accessChoices({
              state.access,
              ...state.rights.accesses,
            }),
            onChanged: (value) => setState(() => _access = value),
          ),
          [
            save(
              access == state.access
                  ? null
                  : () => unawaited(_change((s) => s.setAccess(access))),
            ),
          ],
        );
      case _Simple(kind: _Plain.history):
        final history = _history ?? state.history;
        return built(
          _Plain.history,
          texts.historyTitle,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppChoices<ChatHistory>(
                label: texts.historyTitle,
                value: history,
                choices: [
                  for (final h in ChatHistory.values)
                    if (h == state.history ||
                        state.rights.histories.contains(h))
                      (value: h, title: texts.history(h), text: null),
                ],
                onChanged: (value) => setState(() => _history = value),
              ),
              _Quiet(
                state.isEncrypted
                    ? texts.historyEncrypted
                    : texts.historyOnlyLater,
              ),
            ],
          ),
          [
            save(
              history == state.history
                  ? null
                  : () => unawaited(_change((s) => s.setHistory(history))),
            ),
          ],
        );
      case _Simple(kind: _Plain.encryption):
        return built(
          _Plain.encryption,
          texts.encryptionTurnOn,
          _Words(texts.encryptionTurnOnText),
          [
            AppButton(label: texts.cancel, onPressed: _back),
            save(
              () => unawaited(_change((s) => s.turnOnEncryption())),
              label: texts.encryptionTurnOn,
            ),
          ],
        );
      case _Simple(kind: _Plain.link):
        final link = _link;
        return built(
          _Plain.link,
          texts.linkShare,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (link == null)
                if (_problem == null)
                  const SizedBox(
                    height: 60,
                    child: Center(child: AppLateSpinner()),
                  )
                else
                  AppButton(
                    label: texts.tryAgain,
                    onPressed: () => unawaited(_loadLink()),
                  )
              else ...[
                AppFact(label: texts.linkAddress, value: '$link'),
                const SizedBox(height: 10),
                _Quiet(texts.linkShareText(state.access)),
              ],
            ],
          ),
          [
            save(
              link == null
                  ? null
                  : () {
                      unawaited(
                        Clipboard.setData(ClipboardData(text: '$link')),
                      );
                      setState(() => _done = texts.linkCopied);
                    },
              label: texts.copy,
            ),
          ],
        );
      case _Simple(kind: _Plain.edit):
        return _edit(texts, chat, view, state, built, save);
      case _Simple(kind: _Plain.members):
        return built(
          _Plain.members,
          texts.membersTitle,
          MembersView(
            view: view,
            search: _search,
            onSearch: (text) => setState(() => _search = text),
            isBusy: _isBusy,
            onMember: (id) => _go(_Member(id)),
            onLetIn: (id) =>
                unawaited(_change((s) => s.invite(id), pagesBack: 0)),
            onRefuse: (id) =>
                unawaited(_change((s) => s.remove(id), pagesBack: 0)),
            onTryAgain: () => unawaited(_settings.loadMembers()),
          ),
        );
      case _Invite():
        final names = {
          for (final m in state.members)
            if (m.state != MemberState.asking) m.person.id: m,
        };
        return built(
          'invite',
          texts.inviteTitle,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (chat.contactId != null) ...[
                _Words(texts.inviteToDirect),
                const SizedBox(height: 14),
              ],
              PeopleChooser(
                people: _invited,
                onChanged: (next) => setState(() => _invited = next),
                noteOf: (id) => switch (names[id]?.state) {
                  null => null,
                  final s => texts.memberState(s),
                },
                // Whoever is in it or banned cannot be invited.
                canChoose: (id) => !names.containsKey(id) && !_isBusy,
              ),
            ],
          ),
          [
            save(
              _invited.isEmpty ? null : () => unawaited(_invite()),
              label: texts.inviteSend,
            ),
          ],
        );
      case _Leave():
        final manages = state.role.index <= ChatRole.admin.index;
        final isUnchecked = manages && !state.hasAllMembers;
        return built(
          'leave',
          texts.leaveTitle,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Words(texts.leaveText(state.access, chat)),
              if (state.isOnlyAdmin) ...[
                const SizedBox(height: 14),
                AppNotice(
                  icon: AppIcon(AppIcons.warning),
                  tone: AppNoticeTone.warning,
                  text: texts.leaveOnlyAdmin,
                  actions: [
                    AppButton(
                      label: texts.leaveChooseAdmin,
                      onPressed: () => setState(() {
                        _pages.last = const _Simple(_Plain.members);
                      }),
                    ),
                  ],
                ),
              ] else if (isUnchecked) ...[
                const SizedBox(height: 14),
                if (view.membersProblem case final problem?)
                  AppNotice(
                    icon: AppIcon(AppIcons.warning),
                    tone: AppNoticeTone.warning,
                    text: '${texts.leaveUnchecked} ${texts.problem(problem)}',
                    actions: [
                      AppButton(
                        label: texts.tryAgain,
                        onPressed: () => unawaited(_settings.loadMembers()),
                      ),
                    ],
                  )
                else
                  Semantics(
                    liveRegion: true,
                    child: AppRow(
                      icon: AppIcons.clock,
                      title: texts.leaveChecking,
                    ),
                  ),
              ],
            ],
          ),
          [
            AppButton(
              label: texts.cancel,
              autofocus: true,
              onPressed: _isBusy ? null : _back,
            ),
            AppButton(
              label: texts.leave,
              kind: AppButtonKind.danger,
              busy: _isBusy,
              onPressed: () => unawaited(_leave()),
            ),
          ],
        );
      case _Member(:final userId):
        final now = member(userId);
        final person =
            now?.person ??
            ref.read(contactsProvider)[userId] ??
            Person(userId, '');
        return built(
          ('member', userId),
          texts.personHeading(person),
          ContactView(
            person: person,
            canWrite: chat.contactId != userId,
            onOpened: () => Navigator.pop(context),
            children: [
              if (now != null)
                MemberView(
                  member: now,
                  isBusy: _isBusy,
                  onRole: (role) => unawaited(
                    _change((s) => s.setRole(userId, role), pagesBack: 0),
                  ),
                  onRemove: () => _go(_Out(userId, isBan: false)),
                  onBan: () => _go(_Out(userId, isBan: true)),
                  onUnban: () => unawaited(_change((s) => s.unban(userId))),
                ),
            ],
          ),
        );
      case _Out(:final userId, :final isBan):
        final person = member(userId)?.person ?? Person(userId, '');
        return AppDialogPage(
          key: ValueKey(('out', userId)),
          title: isBan ? texts.memberBan : texts.memberRemove,
          child: _with(
            texts,
            OutView(
              text: isBan
                  ? texts.memberBanText(texts.person(person.name, person.id))
                  : texts.memberRemoveText(
                      texts.person(person.name, person.id),
                    ),
              reason: _edits.reasons[userId] ?? '',
              onChanged: (reason) => _edits.reasons[userId] = reason,
            ),
            isTop: isTop,
          ),
          actions: [
            AppButton(label: texts.cancel, onPressed: _isBusy ? null : _back),
            AppButton(
              label: isBan ? texts.memberBan : texts.memberRemove,
              kind: AppButtonKind.danger,
              busy: _isBusy,
              onPressed: () {
                final words = (_edits.reasons[userId] ?? '').trim();
                final reason = words.isEmpty ? null : words;
                unawaited(
                  _change(
                    (s) async {
                      await (isBan
                          ? s.ban(userId, reason: reason)
                          : s.remove(userId, reason: reason));
                      _edits.reasons.remove(userId);
                    },
                    // Back to the list.
                    pagesBack: 2,
                  ),
                );
              },
            ),
          ],
        );
    }
  }

  AppDialogPage _edit(
    AppLocalizations texts,
    Chat chat,
    ChatSettingsView view,
    ChatSettingsState state,
    AppDialogPage Function(Object, String, Widget, [List<Widget>]) built,
    AppButton Function(VoidCallback?, {String? label}) save,
  ) {
    final rights = state.rights;
    final (nowName, nowTopic) = (state.name ?? '', state.topic ?? '');
    final edits = _edits;
    final name = _name ??= TextEditingController(
      text: edits.name.text ?? nowName,
    );
    final topic = _topic ??= TextEditingController(
      text: edits.topic.text ?? nowTopic,
    );
    // Only what the user has changed: somebody else can have changed the rest.
    Future<void> apply() => _change((s) async {
      if (edits.name.text?.trim() case final text? when rights.canSetName) {
        if (text != nowName) await s.setName(text);
        edits.name.text = null;
      }
      if (edits.topic.text?.trim() case final text? when rights.canSetTopic) {
        if (text != nowTopic) await s.setTopic(text);
        edits.topic.text = null;
      }
    });
    String? overtaken(EditedText edit, String now) => !edit.isOvertaken(now)
        ? null
        : now.trim().isEmpty
        ? texts.editRemoved
        : texts.editChanged(texts.said(now));
    return built(
      _Plain.edit,
      texts.editChat,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_chosenPicture case final file? when rights.canSetPicture)
            Padding(
              padding: const EdgeInsets.only(bottom: 18),
              child: AppNotice(
                icon: AppIcon(AppIcons.info),
                text: texts.pictureWaiting,
                actions: [
                  AppButton(
                    label: texts.changeDrop,
                    onPressed: _isBusy
                        ? null
                        : () => setState(() => _chosenPicture = null),
                  ),
                  AppButton(
                    label: texts.pictureUse,
                    kind: AppButtonKind.primary,
                    busy: _isBusy,
                    onPressed: () => unawaited(_setPicture(file)),
                  ),
                ],
              ),
            ),
          if (rights.canSetPicture)
            Padding(
              padding: const EdgeInsets.only(bottom: 18),
              child: Row(
                children: [
                  ChatPicture(chat: chat, picture: view.picture, size: 72),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        AppButton(
                          label: texts.pictureChoose,
                          onPressed: _isBusy
                              ? null
                              : () => unawaited(_pickPicture()),
                        ),
                        if (state.pictureId != null)
                          AppButton(
                            label: texts.pictureRemove,
                            kind: AppButtonKind.quiet,
                            onPressed: _isBusy
                                ? null
                                : () => unawaited(_setPicture(null)),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          if (rights.canSetName) ...[
            AppTextField(
              label: texts.groupName,
              controller: name,
              hint: overtaken(edits.name, nowName),
              enabled: !_isBusy,
              onChanged: (text) =>
                  setState(() => edits.name.type(text, now: nowName)),
              capitalization: TextCapitalization.sentences,
              action: TextInputAction.done,
              onSubmitted: (_) => unawaited(apply()),
            ),
            const SizedBox(height: 14),
          ],
          if (rights.canSetTopic) ...[
            AppTextField(
              label: texts.groupTopic,
              controller: topic,
              hint: overtaken(edits.topic, nowTopic),
              enabled: !_isBusy,
              onChanged: (text) =>
                  setState(() => edits.topic.type(text, now: nowTopic)),
              maxLines: 4,
              capitalization: TextCapitalization.sentences,
            ),
            const SizedBox(height: 10),
          ],
          _Quiet(texts.editChatNote),
        ],
      ),
      [
        if (rights.canSetName || rights.canSetTopic)
          save(() => unawaited(apply())),
      ],
    );
  }
}

class _Words extends StatelessWidget {
  const _Words(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: Text(text, style: AppTheme.of(context).text(AppTextSizes.body)),
  );
}

class _Quiet extends StatelessWidget {
  const _Quiet(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Text(
        text,
        style: theme.text(AppTextSizes.small, color: theme.colors.textMuted),
      ),
    );
  }
}

/// The picture of a chat the user is in, or its initials.
class ChatPicture extends StatelessWidget {
  const ChatPicture({
    super.key,
    required this.chat,
    required this.picture,
    required this.size,
  });

  final Chat chat;
  final Uint8List? picture;
  final double size;

  @override
  Widget build(BuildContext context) => picture == null
      ? ChatAvatar(chat: chat, size: size)
      : AppAvatar(
          id: chat.id,
          name: '',
          image: MemoryImage(picture!),
          size: size,
        );
}
