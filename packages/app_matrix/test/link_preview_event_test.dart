// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What the sender of a message says about its links is their word. These tests
// are the lies.
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/src/link_preview_event.dart';
import 'package:flutter_test/flutter_test.dart';

const _link = 'https://example.org/garden';
const _stable = 'm.url_previews';
const _older = 'com.beeper.linkpreviews';
const _mxc = 'mxc://example.test/picture';
const _file = {
  'url': _mxc,
  'key': {'k': 'invented'},
  'iv': 'invented',
  'hashes': {'sha256': 'invented'},
};

FoundPreview? _find(
  Object? list, {
  String text = _link,
  String name = _stable,
  bool isChatEncrypted = false,
}) => linkPreviewIn(
  {'body': text, name: list},
  text,
  source: r'$event',
  isChatEncrypted: isChatEncrypted,
);

Map<String, Object?> _entry({
  Object? address = _link,
  Object? title = 'A garden',
  Map<String, Object?> more = const {},
}) => {'matrix:matched_url': address, 'og:title': title, ...more};

/// The preview of a message with one entry.
LinkPreview? _read(
  Map<String, Object?> more, {
  String text = _link,
  bool isChatEncrypted = false,
}) => _find(
  [_entry(more: more)],
  text: text,
  isChatEncrypted: isChatEncrypted,
)?.preview;

void main() {
  group('the address', () {
    /// The site on the card for a message with [link] and a preview of it.
    String? site(String link) =>
        _find([_entry(address: link)], text: link)?.preview.site;

    test('is always the one in the text', () {
      for (final address in [
        'https://bank.example/',
        'https://example.org/garden2',
        'http://example.org/garden',
        'https://example.org/Garden',
        'https://example.org.evil.example/garden',
        '',
        null,
        5,
        [_link],
      ]) {
        expect(_find([_entry(address: address)]), isNull, reason: '$address');
      }
      final found = _read({
        'og:url': 'https://bank.example/',
        'og:site_name': 'Bank',
      })!;
      expect('${found.link}', _link);
      expect(found.site, 'example.org');
      expect('$found', isNot(contains('bank')));
    });

    test('may be written in another way', () {
      expect(
        _find([
          _entry(address: 'https://example.org'),
        ], text: 'https://EXAMPLE.org/')?.preview.link,
        Uri.parse('https://example.org/'),
      );
      expect(
        _find([
          _entry(address: 'https://example.org/'),
        ], text: 'See https://example.org:443.')?.preview.site,
        'example.org',
      );
    });

    test('shows the site that is really asked', () {
      expect(site('https://example.org:8443/x'), 'example.org:8443');
      expect(site('https://example.org#@bank.example'), 'example.org');
      expect(site('https://example.org?@bank.example'), 'example.org');
      expect(site(r'https://example.org\@bank.example/'), 'example.org');
      expect(site('https://xn--bcher-kva.example/'), 'xn--bcher-kva.example');
    });

    test('has no card if the site cannot be told at a glance', () {
      for (final link in [
        'https://bank.example@example.org/',
        'https://bank.example:x@example.org/',
        'https://b\u00FCcher.example/',
        // Cyrillic letters that look like Latin ones.
        'https://\u0430\u0440\u0440\u04CF\u0435.example/',
        'https://\uFF45xample.org/',
        'https://bank.example%2F.example.org/',
        'https://bank.example;.example.org/',
        'https://192.0.2.1/',
        'https://3221225985/',
        'https://[2001:db8::1]/',
        'http://localhost/',
        'http://router/',
        'https://example.org./',
        'https://a..example/',
        'https://example.org:0/',
        'https://${'a' * 64}.example/',
        'https://${'a.' * 130}example/',
        'https://example.org/${'a' * 2048}',
        // This app opens it itself.
        'https://matrix.to/#/@ben:example.org',
        'matrix:u/ben:example.org',
      ]) {
        expect(site(link), isNull, reason: link);
      }
    });
  });

  test('both names count, and the later one of the proposal first', () {
    expect(_find([_entry()], name: _older)?.preview.title, 'A garden');
    expect(
      _find([
        {'matched_url': _link, 'og:title': 'Older'},
      ], name: _older)?.preview.title,
      'Older',
    );
    FoundPreview? both(Object? stable) => linkPreviewIn(
      {
        _stable: stable,
        _older: [_entry(title: 'Older')],
      },
      _link,
      source: r'$event',
      isChatEncrypted: false,
    );
    expect(both([_entry()])?.preview.title, 'A garden');
    // The sender wants none.
    expect(both(<Object?>[]), isNull);
    expect(both('nonsense')?.preview.title, 'Older');
  });

  test('one is shown: for the first link that has something to show', () {
    const text = 'https://a.example https://b.example https://c.example';
    final found = _find([
      _entry(address: 'https://c.example', title: 'C'),
      _entry(address: 'https://a.example', title: '\u200B'),
      _entry(address: 'https://b.example', title: 'B'),
    ], text: text);
    expect(found!.preview.title, 'B');
    expect(found.preview.site, 'b.example');
  });

  test('no more than five entries are looked at', () {
    final many = [
      for (var i = 0; i < 100000; i++)
        _entry(address: 'https://other.example/$i'),
    ];
    final time = Stopwatch()..start();
    expect(_find([...many, _entry()]), isNull);
    expect(_find([...many.take(4), _entry()]), isNotNull);
    expect(_find([...many.take(5), _entry()]), isNull);
    expect(time.elapsedMilliseconds, lessThan(500));
  });

  test('huge texts take no time', () {
    final huge = 'xy.' * 2000000;
    final time = Stopwatch()..start();
    final found = _read({'og:title': huge, 'og:description': 'y ' * 2000000})!;
    expect(found.title, isEmpty);
    expect(found.description.length, LinkPreview.longestDescription);
    expect(_find([_entry(address: 'https://$huge')]), isNull);
    expect(
      _find([_entry()], text: 'https://example.org/${')' * 65000}'),
      isNull,
    );
    expect(
      _find([_entry()], text: '$_link ${'https://a.example ' * 3000}'),
      isNotNull,
    );
    expect(time.elapsedMilliseconds, lessThan(1500));
  });

  test('one link many times is no more work than once', () {
    // Each looks like an address only after much else was tried.
    final slow = '${'!' * 100}${'a.aa/' * 20}${'!' * 99}';
    int time(int times) {
      final text = '$_link ' * times;
      final watch = Stopwatch()..start();
      for (var i = 0; i < 50; i++) {
        final entry = _entry(title: slow, more: {'og:description': slow});
        expect(
          _find(List.filled(5, entry).map((e) => {...e}).toList(), text: text),
          isNull,
        );
      }
      return watch.elapsedMicroseconds;
    }

    time(20);
    expect(time(20), lessThan(time(1) * 6));
  });

  test('invalid types show nothing and throw nothing', () {
    const odd = <Object?>[
      null,
      true,
      5,
      1.5,
      'x',
      <Object?>[],
      {'a': 1},
    ];
    for (final value in odd) {
      expect(_find(value), isNull);
      expect(_find([value]), isNull);
      if (value is! String) {
        expect(_find([_entry(title: value)]), isNull, reason: '$value');
      }
      for (final name in [
        'og:title',
        'og:description',
        'og:image',
        'og:image:type',
        'og:image:width',
        'og:image:height',
        'matrix:image:size',
        'matrix:image:encrypted',
        'beeper:image:encryption',
      ]) {
        final found = _read({name: value, 'og:description': 'words'});
        expect(found, isNotNull, reason: '$name $value');
        expect(found!.picture, isNull, reason: '$name $value');
      }
      for (final name in _file.keys) {
        final found = _read({
          'matrix:image:encrypted': {..._file, name: value},
          'matrix:image:size': 5,
        });
        if (value is! String || name != 'iv') {
          expect(found!.picture, isNull, reason: '$name $value');
        }
      }
    }
  });

  group('the words', () {
    test('stand on one line and hide nothing', () {
      final found = _read({
        'og:title': 'A\n\u202Egarden\u0000 \u200Fnow\r\n',
        'og:description': '\u2067turned\u2069\ttwice',
      })!;
      expect(found.title, 'A garden now');
      expect(found.description, 'turned twice');
    });

    test('are cut', () {
      final found = _read({
        'og:title': 'a ' * 500,
        'og:description': '\u{1F98A}' * 400,
      })!;
      expect(found.title.length, lessThan(LinkPreview.longestTitle + 2));
      expect(found.title, endsWith('…'));
      expect(
        found.description.runes.length,
        LinkPreview.longestDescription + 1,
      );
    });

    test('are no address of another site', () {
      for (final title in [
        'bank.example',
        'www.bank.example',
        'https://bank.example/login',
        'BANK.EXAMPLE',
        ' \u{1F512} bank.example ',
        'bank.example:443',
        'bank。example',
        'bank\uFF0Eexample',
        'bank\u2024example',
        'bank\uFE52example',
        'b\u00E4nk.example/x',
        '\u202Eelpmaxe.knab',
        'bank.example.',
        '(bank.example)',
      ]) {
        final found = _read({'og:title': title, 'og:description': 'words'})!;
        expect(found.title, isEmpty, reason: title);
        expect(_read({'og:title': title}), isNull, reason: title);
        expect(
          _read({'og:description': title})!.description,
          isEmpty,
          reason: title,
        );
      }
      for (final title in ['Garden 2.0', 'A garden.', 'e. g. this', '3.14']) {
        expect(_read({'og:title': title})!.title, title);
      }
    });

    test('are not said twice', () {
      final found = _read({'og:description': 'A garden'})!;
      expect((found.title, found.description), ('A garden', ''));
    });

    test('without any there is no card', () {
      expect(
        _find([
          {
            'matched_url': _link,
            'og:image': _mxc,
            'og:url': _link,
            'og:site_name': 'Garden',
          },
        ]),
        isNull,
      );
    });
  });

  group('the picture', () {
    const size = {'matrix:image:size': 5000};
    AttachmentContent? picture(
      Map<String, Object?> more, {
      bool isChatEncrypted = false,
    }) => _read({...size, ...more}, isChatEncrypted: isChatEncrypted)!.picture;

    test('is encrypted in an encrypted chat, or none', () {
      expect(picture({'og:image': _mxc}, isChatEncrypted: true), isNull);
      final found = picture({
        'og:image': _mxc,
        'matrix:image:encrypted': _file,
      }, isChatEncrypted: true)!;
      expect(found.cameUnencrypted, isFalse);
      // Not even when the encrypted one is broken.
      expect(
        picture({
          'og:image': _mxc,
          'matrix:image:encrypted': {..._file, 'hashes': <String, Object?>{}},
        }, isChatEncrypted: true),
        isNull,
      );
    });

    test('has another name in every app', () {
      for (final name in [
        'matrix:image:encrypted',
        'matrix:image:encryption',
        'beeper:image:encryption',
      ]) {
        final found = _find([
          _entry(more: {name: _file, ...size}),
        ], isChatEncrypted: true)!;
        expect(linkPictureOf(found.picture!)!.secret, isNotNull);
      }
    });

    test('is only ever on the own server', () {
      for (final address in [
        'https://example.org/x.png',
        'data:image/png;base64,AAAA',
        'mxc://example.test/a/b',
        'mxc://../x',
        '//example.org/x',
      ]) {
        expect(picture({'og:image': address}), isNull, reason: address);
        expect(
          picture({
            'beeper:image:encryption': {..._file, 'url': address},
          }),
          isNull,
        );
      }
    });

    test('that is not encrypted comes small from the server', () {
      final found = _find([
        _entry(more: {'og:image': _mxc}),
      ])!;
      expect(linkPictureOf(found.picture!)!.isMadeByServer, isTrue);
      expect(
        loadsUnasked(found.preview.picture!, AttachmentPart.linkPicture),
        isTrue,
      );
    });

    test('that is encrypted has to say that it is small', () {
      bool loads(Object? size) => loadsUnasked(
        picture({
          'matrix:image:encrypted': _file,
          'matrix:image:size': size,
        }, isChatEncrypted: true)!,
        AttachmentPart.linkPicture,
      );
      expect(loads(5000), isTrue);
      // As bridges may write it.
      expect(loads('5000'), isTrue);
      for (final size in [null, -1, 5000001, '9' * 13, 1e300, 'x']) {
        expect(loads(size), isFalse, reason: '$size');
      }
    });

    test('is one that can be drawn, with sides that can be', () {
      for (final type in ['image/svg+xml', 'text/html', 'video/mp4']) {
        expect(picture({'og:image': _mxc, 'og:image:type': type}), isNull);
      }
      (int?, int?) sides(Object? width, Object? height) {
        final found = picture({
          'og:image': _mxc,
          'og:image:width': width,
          'og:image:height': height,
        })!;
        return (found.width, found.height);
      }

      expect(sides(1200, '630'), (1200, 630));
      for (final odd in [0, -5, 1e9, 'x', double.nan, null]) {
        expect(sides(odd, 630), (null, null));
      }
    });
  });

  group('a message that leaves', () {
    Map<String, Object?> sent(String body, [Map<String, Object?>? more]) =>
        withPreviewChoice({'msgtype': 'm.text', 'body': body, ...?more});
    final saysNone = allOf(
      containsPair(_stable, isEmpty),
      containsPair(_older, isEmpty),
    );
    final saysNothing = isNot(anyOf(contains(_stable), contains(_older)));

    test('says that there is no preview for its link', () {
      for (final body in [
        'See $_link.',
        'HTTP://EXAMPLE.ORG',
        // Other apps guess.
        'example.org',
        'www.example.org/x',
        'ben@example.org',
        'b\u00FCcher.example',
        'matrix:u/ben:example.org',
        'ftp://a',
        'line\n$_link',
      ]) {
        expect(sent(body), saysNone, reason: body);
      }
      for (final body in ['', 'No link.', 'Well... yes. Now', '3.14', 'a: b']) {
        expect(sent(body), saysNothing, reason: body);
      }
    });

    test('says it for a caption, not for the name of a file', () {
      Map<String, Object?> file(String body, {String type = 'm.image'}) =>
          sent(body, {'msgtype': type, 'filename': 'site.org.jpg'});
      for (final type in ['m.image', 'm.video', 'm.audio', 'm.file']) {
        expect(file(_link, type: type), saysNone);
        expect(file('site.org.jpg', type: type), saysNothing);
      }
      expect(sent('x.org', {'msgtype': 'm.image'}), saysNothing);
      expect(sent(_link, {'msgtype': 'm.location'}), saysNone);
      expect(
        sent(_link, {'msgtype': 'm.key.verification.request'}),
        saysNothing,
      );
    });

    test('says it in both texts of an edit', () {
      final edited = sent('* $_link', {
        'm.new_content': {'msgtype': 'm.text', 'body': _link},
      });
      expect(edited, saysNone);
      expect(edited['m.new_content'], saysNone);
      final without = sent('* gone', {
        'm.new_content': {'msgtype': 'm.text', 'body': 'gone'},
      });
      expect(without, saysNothing);
      expect(without['m.new_content'], saysNothing);
    });

    test('keeps the preview that it has', () {
      final list = [_entry()];
      final content = sent(_link, {_older: list});
      expect(content[_older], same(list));
      expect(content, isNot(contains(_stable)));
    });
  });

  group('an edit', () {
    final before = _find([
      _entry(
        more: {
          'og:description': 'All year',
          'beeper:image:encryption': _file,
          'og:image:width': '1200',
          'og:image:height': 630,
          'matrix:image:size': 5000,
          'og:image:type': 'image/png',
          'unknown': 'left out',
        },
      ),
    ], isChatEncrypted: true);

    test('keeps the preview as long as its link is there', () {
      final kept = keptPreview(before, 'Look here: $_link !');
      expect(kept.keys, [_stable, _older]);
      for (final MapEntry(key: name, value: list) in kept.entries) {
        expect('$list', isNot(contains('left out')));
        final again = _find(list, name: name, isChatEncrypted: true)!;
        expect(again.preview, before!.preview);
        expect(again.picture, before.picture);
      }
      final older = (kept[_older]! as List).single as Map;
      expect(older['matched_url'], _link);
      expect(older['beeper:image:encryption'], _file);
      expect(older, isNot(contains('matrix:matched_url')));
      expect(keptPreview(before, 'https://example.org/other'), isEmpty);
      expect(keptPreview(before, 'no link'), isEmpty);
      expect(keptPreview(null, _link), isEmpty);
    });
  });

  test('an edit sends only numbers that a server takes', () {
    for (final (said, sent) in <(Object?, Object?)>[
      ('630', 630),
      (630.4, 630),
      ('1e999', null),
      (double.infinity, null),
      (double.nan, null),
      (-1, null),
      (1 << 60, null),
      ('x', null),
    ]) {
      final found = _find([
        _entry(
          more: {
            'og:image': _mxc,
            'og:image:width': said,
            'matrix:image:size': said,
          },
        ),
      ])!;
      for (final entry in found.entries) {
        expect(entry['og:image:width'], sent, reason: '$said');
        expect(entry['matrix:image:size'], sent, reason: '$said');
        expect(jsonEncode(entry), isNotEmpty);
      }
    }
  });

  test('an endless event is cut without an end of this app', () {
    var deep = <String, Object?>{'body': _link};
    for (var i = 0; i < 100000; i++) {
      deep = {'a': deep};
    }
    final cut = withoutPreviews({
      ...deep,
      _older: [_entry()],
    });
    expect(cut.keys, ['a']);
  });

  test('nothing of a preview is left in an event', () {
    final cut = withoutPreviews({
      'body': _link,
      _stable: [_entry()],
      _older: [_entry()],
      'm.new_content': {
        'body': _link,
        _older: [_entry()],
      },
      'm.relations': {
        'm.replace': {
          'content': {
            _stable: [_entry()],
          },
        },
      },
    });
    expect('$cut', isNot(contains('preview')));
    expect('$cut', contains(_link));
  });
}
