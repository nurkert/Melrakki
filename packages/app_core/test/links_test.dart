// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

LinkPreview _preview(
  String link, {
  String source = r'$1',
  String title = 'A garden',
  String description = 'All year',
}) => LinkPreview(
  link: Uri.parse(link),
  source: source,
  title: title,
  description: description,
);

void main() {
  test('the site of a preview is the one of its link', () {
    for (final (link, site) in [
      ('https://example.org/a?b=evil.example#c', 'example.org'),
      ('https://EXAMPLE.org', 'example.org'),
      ('https://example.org:443/', 'example.org'),
      ('http://example.org:443/', 'example.org:443'),
      ('https://example.org:8443/', 'example.org:8443'),
      ('https://bank.example@evil.example/', 'evil.example'),
    ]) {
      expect(_preview(link).site, site);
    }
  });

  test('a text with another preview is another content', () {
    TextContent of(LinkPreview? preview) =>
        TextContent('See https://example.org', preview: preview);
    final one = of(_preview('https://example.org'));
    expect(one, of(_preview('https://example.org')));
    expect(one.hashCode, of(_preview('https://example.org')).hashCode);
    for (final other in [
      of(null),
      of(_preview('https://example.org/2')),
      of(_preview('https://example.org', source: r'$2')),
      of(_preview('https://example.org', title: 'Another')),
      of(_preview('https://example.org', description: '')),
    ]) {
      expect(one, isNot(other));
    }
  });

  test('brackets in and around a link', () {
    for (final (text, link) in [
      ('(https://example.org/a)', 'https://example.org/a'),
      ('https://example.org/a_(b)', 'https://example.org/a_(b)'),
      ('(https://example.org/a_(b)).', 'https://example.org/a_(b)'),
      ('https://example.org/a)))', 'https://example.org/a'),
    ]) {
      final found = linksIn(text).single;
      expect(text.substring(found.start, found.end), link);
    }
  });

  test('a link before very many brackets takes no time', () {
    // Counting them again for each one took minutes.
    final text = 'https://example.org/${')' * 200000}';
    final watch = Stopwatch()..start();
    expect(linksIn(text).single.address, Uri.parse('https://example.org/'));
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
  });
}
