// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:typed_data';

import 'package:mail_prototype/blocks.dart';

/// An invented mail. Texts in [shows] must be visible. In hostile mails every
/// text that must never appear contains [secret].
class Mail {
  Mail(this.name, this.raw, {this.shows = const [], this.check, this.hidden, this.fallback = false, this.html});

  /// A mail with one HTML part.
  Mail.html(String name, String html, {List<String> shows = const [], void Function(RenderedMail)? check, bool? hidden, bool fallback = false})
      : this(name, mime(html), shows: shows, check: check, hidden: hidden, fallback: fallback, html: html);

  final String name;
  final Uint8List raw;

  /// The markup, for mails with one HTML part.
  final String? html;
  final List<String> shows;
  final void Function(RenderedMail)? check;

  /// Whether the note "this mail hid text" is expected; null if it does not matter.
  final bool? hidden;
  final bool fallback;
}

const secret = 'ZEBRA';

/// Text that looks as if it were hidden but is not; the browser test looks for it.
const marker = 'OTTER';

/// Every address in the corpus is below a reserved name and is never reachable.
const tracker = 'https://tracker.example/pixel';

Uint8List bytes(String text) => utf8.encode(text.replaceAll('\r\n', '\n').replaceAll('\n', '\r\n'));

String headers(String subject, [String from = 'Lantern Shop <news@lantern.example>']) =>
    'From: $from\nTo: Ada <ada@example.org>\nSubject: $subject\nMessage-ID: <1@lantern.example>\n'
    'Date: Tue, 01 Dec 2026 10:00:00 +0100\nMIME-Version: 1.0\n';

Uint8List mime(String html, {String type = 'text/html; charset=utf-8', String subject = 'Invented mail'}) =>
    bytes('${headers(subject)}Content-Type: $type\nContent-Transfer-Encoding: base64\n\n${wrapped(utf8.encode(html))}\n');

String wrapped(List<int> data) => base64.encode(data).replaceAllMapped(RegExp('.{76}'), (m) => '${m[0]}\n');

/// `multipart/<kind>` from complete parts, each with its own headers.
Uint8List multipart(String kind, List<String> parts, {String subject = 'Invented mail'}) =>
    bytes('${headers(subject)}Content-Type: multipart/$kind; boundary="b0"\n\n${[for (final p in parts) '--b0\n$p\n'].join()}--b0--\n');

String part(String type, String body, {String extra = ''}) =>
    'Content-Type: $type\n${extra}Content-Transfer-Encoding: base64\n\n${wrapped(utf8.encode(body))}';

/// A valid picture of 8 × 8 points.
final png = base64.decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAEUlEQVR4nGOwqdiCFTEMLQkADNVaAaRyP9sAAAAASUVORK5CYII=');

String imagePart(String id, {String type = 'image/png', List<int>? data}) =>
    'Content-Type: $type\nContent-ID: <$id>\nContent-Disposition: inline; filename="p.png"\nContent-Transfer-Encoding: base64\n\n${wrapped(data ?? png)}';

Iterable<Block> allBlocks(Iterable<Block> blocks) sync* {
  for (final block in blocks) {
    yield block;
    switch (block) {
      case ListBlock():
        yield* allBlocks(block.items.expand((i) => i));
      case QuoteBlock():
        yield* allBlocks(block.children);
      case TableBlock():
        yield* allBlocks(block.rows.expand((r) => r).expand((c) => c.children));
      default:
    }
  }
}

List<Link> links(RenderedMail mail) => [
      for (final block in allBlocks(mail.blocks))
        ...switch (block) {
          TextBlock() => block.spans.map((s) => s.link).nonNulls.toSet(),
          ImageBlock(:final link?) => [link],
          _ => const <Link>[],
        },
    ];

List<T> blocksOf<T extends Block>(RenderedMail mail) => allBlocks(mail.blocks).whereType<T>().toList();
