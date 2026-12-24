// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

const _ben = '@ben:example.org';
final _start = DateTime.utc(2026, 12, 24, 12);

/// A keeper, the chats it hears of, and what the system would show.
final class _Desk {
  _Desk(this.time, {NoticeLevel level = NoticeLevel.neutral}) {
    keeper = NoticeKeeper(
      now: () => now,
      show: (notice, alert) {
        shown[notice.key] = notice;
        log.add('${alert.name} ${notice.key} ${notice.count}');
      },
      withdraw: (key) {
        expect(shown.remove(key), isNotNull, reason: 'nothing to withdraw');
        log.add('gone $key');
      },
    )..level = level;
  }

  final FakeAsync time;
  late final NoticeKeeper keeper;
  final shown = <String, Notice>{};
  final log = <String>[];
  final chats = <String, Chat>{};
  final unread = <String, List<Message>>{};
  Duration clockError = Duration.zero;

  DateTime get now => _start.add(time.elapsed + clockError);

  Message message(
    String id, {
    String text = 'secret',
    MessageContent? content,
    Protection protection = Protection.confirmed,
    bool mentionsMe = false,
    Duration age = Duration.zero,
  }) => Message(
    id: id,
    senderId: _ben,
    senderName: 'Ben',
    time: now.subtract(age),
    content: content ?? TextContent(text),
    protection: protection,
    mentionsMe: mentionsMe,
  );

  /// What the account says after something happened in [chat].
  ChatNews about(
    String chat, {
    List<Message>? messages,
    Set<String> arrived = const {},
    ChatNotices? notices,
    bool isEncrypted = true,
    int? count,
  }) {
    final now = unread[chat] = messages ?? unread[chat] ?? [];
    final next = chats[chat] = Chat(
      id: chat,
      name: 'Chat $chat',
      people: const ['Ben'],
      isDirect: true,
      isEncrypted: isEncrypted,
      unread: count ?? now.length,
      mentions: now.where((m) => m.mentionsMe).length,
      notices: notices ?? chats[chat]?.notices ?? ChatNotices.all,
      lastMessage: null,
    );
    return ChatNews(next, unread: now, arrived: arrived);
  }

  void take(List<ChatNews> news, [Arrival arrival = Arrival.live]) =>
      keeper.take(AccountNews(arrival, chats: news));

  /// New messages on top of those that are unread already.
  void arrive(
    String chat,
    List<Message> messages, {
    Arrival arrival = Arrival.live,
    ChatNotices? notices,
    bool isEncrypted = true,
    int? count,
  }) => take([
    about(
      chat,
      messages: [...messages.reversed, ...?unread[chat]],
      arrived: {for (final message in messages) message.id},
      notices: notices,
      isEncrypted: isEncrypted,
      count: count,
    ),
  ], arrival);

  void read(String chat) => take([about(chat, messages: [])]);

  void wait([Duration duration = NoticeKeeper.pause]) => time.elapse(duration);

  /// What has happened since the last time.
  List<String> get news {
    final result = [...log];
    log.clear();
    return result;
  }
}

void main() {
  void check(
    String name,
    void Function(_Desk desk) body, {
    NoticeLevel level = NoticeLevel.neutral,
  }) => test(name, () {
    fakeAsync((time) {
      body(_Desk(time, level: level));
      expect(time.pendingTimers, isEmpty);
    });
  });

  group('news', () {
    check('is a message that arrives', (d) {
      d.arrive('a', [d.message('1')]);
      expect(d.news, isEmpty, reason: 'it waits for a moment');
      d.wait();
      expect(d.news, ['loud a 1']);
    });

    check('is not what was there after opening', (d) {
      d
        ..arrive('a', [d.message('1')], arrival: Arrival.first)
        ..wait();
      expect(d.news, isEmpty);
      // And it is not counted later either.
      d
        ..arrive('a', [d.message('2')])
        ..wait();
      expect(d.news, ['loud a 1']);
    });

    check('is only what is recent after a lost connection', (d) {
      d
        ..arrive('a', [
          d.message('old', age: const Duration(minutes: 6)),
        ], arrival: Arrival.late)
        ..arrive('b', [
          d.message('older', age: const Duration(hours: 1)),
          d.message('new', age: const Duration(minutes: 4)),
        ], arrival: Arrival.late)
        ..wait();
      expect(d.news, ['loud b 1']);
    });

    check('is not a history that a bridge brings along', (d) {
      d
        ..arrive('a', [
          for (var i = 2; i < 50; i++) d.message('$i', age: Duration(days: i)),
        ])
        ..wait();
      expect(d.news, isEmpty);
      // A server that was away for some hours delivers late.
      d
        ..arrive('a', [d.message('1', age: const Duration(hours: 3))])
        ..wait();
      expect(d.news, ['loud a 1']);
    });

    check('is not a reaction, an edit or an own message', (d) {
      d
        ..arrive('a', [d.message('1')])
        ..wait()
        ..news;
      // None of them is among the unread messages.
      d
        ..take([
          d.about('a', arrived: {'reaction', 'edit', 'own'}),
        ])
        ..wait();
      expect(d.news, isEmpty);
    });

    check('is not in the chat somebody looks at', (d) {
      d.keeper.watched = 'a';
      d
        ..arrive('a', [d.message('1')])
        ..arrive('b', [d.message('2')])
        ..wait();
      expect(d.news, ['loud b 1']);
      d.keeper.watched = null;
      d.wait();
      expect(d.news, isEmpty);
      d
        ..arrive('a', [d.message('3')])
        ..wait();
      expect(d.news, ['loud a 1']);
    });

    check('is not what the server does not count, as for bots', (d) {
      d
        ..arrive('a', [d.message('1')], count: 0)
        ..wait();
      expect(d.news, isEmpty);
    });
  });

  group('a chat that is', () {
    check('muted says nothing, also afterwards', (d) {
      d
        ..arrive('a', [
          d.message('1', mentionsMe: true),
        ], notices: ChatNotices.none)
        ..wait()
        ..take([d.about('a', notices: ChatNotices.all)])
        ..wait();
      expect(d.news, isEmpty);
    });

    check('muted now loses its notice', (d) {
      d
        ..arrive('a', [d.message('1')])
        ..wait()
        ..news
        ..about('a', notices: ChatNotices.none);
      d.keeper.chats = [...d.chats.values];
      expect(d.news, ['gone a']);
      d.about('a', notices: ChatNotices.all);
      d.keeper.chats = [...d.chats.values];
      d.wait();
      expect(d.news, isEmpty);
    });

    check('for mentions only tells about those', (d) {
      d
        ..arrive('a', [
          d.message('1'),
          d.message('2', mentionsMe: true),
          d.message('3'),
        ], notices: ChatNotices.mentions)
        ..wait();
      expect(d.news, ['loud a 1']);
    });

    check('for mentions only waits for the key of a message', (d) {
      const locked = UndecryptableContent();
      d
        ..arrive('a', [
          d.message('1', content: locked),
          d.message('2', content: locked),
        ], notices: ChatNotices.mentions)
        ..wait();
      expect(d.news, isEmpty);
      d
        ..take([
          d.about(
            'a',
            messages: [d.message('2'), d.message('1', mentionsMe: true)],
          ),
        ])
        ..wait();
      expect(d.news, ['quiet a 1']);
    });

    check('gone takes its notice along', (d) {
      d
        ..arrive('a', [d.message('1')])
        ..wait()
        ..news;
      d.keeper.chats = [];
      expect(d.news, ['gone a']);
    });
  });

  group('a notice', () {
    check('stands for all new messages of its chat', (d) {
      d
        ..arrive('a', [d.message('1'), d.message('2')])
        ..arrive('b', [d.message('3')])
        ..arrive('a', [d.message('4')])
        ..wait();
      expect(d.news, ['loud a 3', 'loud b 1']);
      d
        ..arrive('b', [d.message('5')])
        ..wait();
      expect(d.news, ['quiet b 2']);
    });

    check('goes when its chat is read, here or elsewhere', (d) {
      d
        ..arrive('a', [d.message('1')])
        ..wait()
        ..read('a');
      expect(d.news, ['loud a 1', 'gone a']);
    });

    check('goes when its chat is opened', (d) {
      d
        ..arrive('a', [d.message('1')])
        ..wait();
      d.keeper.watched = 'a';
      expect(d.news, ['loud a 1', 'gone a']);
    });

    check('never comes for what is read or deleted at once', (d) {
      d
        ..arrive('a', [d.message('1')])
        ..wait(const Duration(milliseconds: 500))
        ..read('a')
        ..wait();
      expect(d.news, isEmpty);
    });

    check('changes without a sound when a message is deleted', (d) {
      final first = d.message('1');
      d
        ..arrive('a', [first, d.message('2')])
        ..wait()
        ..take([
          d.about('a', messages: [first]),
        ]);
      expect(d.news, ['loud a 2', 'update a 1']);
    });

    check('that was put away comes back only with something new', (d) {
      d
        ..arrive('a', [d.message('1')])
        ..wait();
      d.keeper.dismissed('a');
      d
        ..shown.clear()
        ..take([d.about('a')])
        ..wait();
      expect(d.news, ['loud a 1']);
      d
        ..arrive('a', [d.message('2')])
        ..wait();
      expect(d.news, ['quiet a 1']);
      d.keeper.dismissed('unknown');
      expect(d.news, isEmpty);
    });

    check('of each kind goes on lock and sign-out, for good', (d) {
      d
        ..arrive('a', [d.message('1')])
        ..wait()
        ..arrive('b', [d.message('2')]);
      d.keeper.clear();
      d.wait();
      expect(d.news, ['loud a 1', 'gone a']);
      d
        ..take([d.about('a'), d.about('b')])
        ..wait();
      expect(d.news, isEmpty);
    });
  });

  check('nothing comes after the end', (d) {
    d
      ..arrive('a', [d.message('1')])
      ..wait()
      ..arrive('b', [d.message('2')])
      ..news;
    d.keeper.close();
    d
      ..wait()
      ..arrive('a', [d.message('3')])
      ..wait();
    expect(d.news, isEmpty);
  });

  group('many', () {
    check('messages of one chat make a sound now and then', (d) {
      for (var i = 0; i < 12; i++) {
        d
          ..arrive('a', [d.message('$i')])
          ..wait(const Duration(seconds: 2));
      }
      final news = d.news;
      expect(news, hasLength(12));
      expect(news.where((n) => n.startsWith('loud')), hasLength(3));
      expect(news.last, 'quiet a 12');
    });

    check('chats share one notice, and get their own back', (d) {
      for (var i = 0; i < NoticeKeeper.mostChats; i++) {
        d.arrive('$i', [d.message('m$i')]);
      }
      d.wait();
      expect(d.news, hasLength(NoticeKeeper.mostChats));
      d
        ..arrive('x', [d.message('y')])
        ..wait();
      expect(d.shown.keys, [ManyNotice.only]);
      expect(d.news.last, 'loud ${ManyNotice.only} 6');
      expect((d.shown.values.single as ManyNotice).chats, 6);
      d
        ..read('0')
        ..wait();
      expect(d.shown, hasLength(5));
      expect(
        d.news,
        everyElement(anyOf(startsWith('quiet'), startsWith('gone'))),
      );
    });

    check('chats are put away together', (d) {
      for (var i = 0; i < 9; i++) {
        d.arrive('$i', [d.message('m$i')]);
      }
      d
        ..wait()
        ..news;
      d.keeper.dismissed(ManyNotice.only);
      d
        ..take([d.about('1')])
        ..wait();
      expect(d.news, isEmpty);
    });

    check('chats in turn cannot make a noise without an end', (d) {
      for (var i = 0; i < 40; i++) {
        d
          ..arrive('${i % 5}', [d.message('$i')])
          ..wait(const Duration(seconds: 1));
      }
      expect(
        d.news.where((n) => n.startsWith('loud')).length,
        lessThanOrEqualTo(6),
      );
    });

    check('sounds are possible again after the clock was set back', (d) {
      d
        ..arrive('a', [d.message('1')])
        ..wait()
        ..clockError = const Duration(days: -30)
        ..arrive('a', [d.message('2')])
        ..wait();
      expect(d.news, ['loud a 1', 'loud a 2']);
    });
  });

  group('content', () {
    check('is not in a neutral notice', (d) {
      d
        ..arrive('a', [d.message('1')])
        ..wait();
      final notice = d.shown['a']! as ChatNotice;
      expect(notice.chat, isNull);
      expect(notice.message, isNull);
    });

    check('is in a full one, and follows the message', (d) {
      d
        ..arrive('a', [d.message('1'), d.message('2', text: 'before')])
        ..wait();
      var notice = d.shown['a']! as ChatNotice;
      expect(notice.chat!.name, 'Chat a');
      expect(notice.message!.content, const TextContent('before'));
      d
        ..news
        ..take([
          d.about(
            'a',
            messages: [
              d.message('2', text: 'after'),
              d.message('1'),
            ],
          ),
        ]);
      notice = d.shown['a']! as ChatNotice;
      expect(notice.message!.content, const TextContent('after'));
      expect(d.news, ['update a 2']);
      // The same again says nothing.
      d.take([d.about('a')]);
      expect(d.news, isEmpty);
    }, level: NoticeLevel.full);

    check('leaves out a text that would need a warning', (d) {
      for (final protection in Protection.values) {
        d
          ..arrive('a', [d.message(protection.name, protection: protection)])
          ..wait();
        expect(
          (d.shown['a']! as ChatNotice).message,
          protection == Protection.confirmed ? isNotNull : isNull,
          reason: protection.name,
        );
      }
      d
        ..arrive('b', [
          d.message('1', protection: Protection.none),
        ], isEncrypted: false)
        ..arrive('c', [d.message('2', content: const UnsupportedContent())])
        ..wait();
      expect((d.shown['b']! as ChatNotice).message, isNotNull);
      expect((d.shown['c']! as ChatNotice).message, isNull);
    }, level: NoticeLevel.full);

    check('goes at once when the setting changes', (d) {
      d
        ..arrive('a', [d.message('1')])
        ..wait()
        ..news;
      d.keeper.level = NoticeLevel.neutral;
      expect(d.news, ['update a 1']);
      expect((d.shown['a']! as ChatNotice).chat, isNull);
      d.keeper.level = NoticeLevel.off;
      expect(d.news, ['gone a']);
      d
        ..arrive('a', [d.message('2')])
        ..wait();
      d.keeper.level = NoticeLevel.neutral;
      d.wait();
      expect(d.news, isEmpty, reason: 'what came while it was off is old');
    }, level: NoticeLevel.full);
  });

  group('invitations', () {
    Invitation invitation(String chat, {String by = _ben}) => Invitation(
      chatId: chat,
      inviter: Person(by, 'Your bank'),
      name: 'Win money',
      topic: null,
      isDirect: false,
      isEncrypted: true,
    );
    void invite(_Desk d, Set<String> chats, [Arrival arrival = Arrival.live]) {
      d.keeper.take(AccountNews(arrival, invitations: chats));
    }

    check('share one notice until they are answered', (d) {
      d.keeper.invitations = [invitation('old'), invitation('a')];
      invite(d, {'old'}, Arrival.first);
      invite(d, {'a'}, Arrival.late);
      d.wait();
      expect(d.news, ['loud +invitations 1']);
      final many = [for (var i = 0; i < 30; i++) invitation('$i')];
      d.keeper.invitations = [invitation('a'), ...many];
      invite(d, {for (final i in many) i.chatId});
      d.wait();
      expect(d.news, ['quiet +invitations 31']);
      d.keeper.invitations = const [];
      expect(d.news, ['gone +invitations']);
    });

    check('of ignored people are none', (d) {
      invite(d, {'a'});
      d.wait();
      expect(d.news, isEmpty);
    });

    check('name only the ID, and only if that is wanted', (d) {
      d.keeper.invitations = [invitation('a'), invitation('b')];
      invite(d, {'a'});
      d.wait();
      InvitationNotice shown() =>
          d.shown[InvitationNotice.only]! as InvitationNotice;
      expect(shown().inviterId, isNull);
      d.keeper.level = NoticeLevel.full;
      expect(shown().inviterId, _ben);
      invite(d, {'b'});
      d.wait();
      expect(shown().inviterId, isNull);
      d.keeper.dismissed(InvitationNotice.only);
      d
        ..news
        ..wait();
      expect(d.news, isEmpty);
    });
  });
}
