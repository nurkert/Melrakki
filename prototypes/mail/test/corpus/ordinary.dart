// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mail_prototype/blocks.dart';

import 'corpus.dart';
import 'probes.dart';

void Function(RenderedMail) hasLinks(List<String> targets) => (m) {
      expect(links(m).map((l) => '${l.target}'), targets);
      expect(links(m).expand((l) => l.warnings), isEmpty);
    };

void Function(RenderedMail) has<T extends Block>(int count) => (m) => expect(blocksOf<T>(m), hasLength(count));

Mail encoded(String name, String charset, List<int> body, List<String> shows) => Mail(
    name, bytes('${headers('x')}Content-Type: text/plain; charset=$charset\nContent-Transfer-Encoding: base64\n\n${wrapped(body)}\n'),
    shows: shows);

/// Layout of a usual newsletter: nested tables, preheader, buttons, styles for phones.
String newsletter({int articles = 3, String extra = ''}) => '''
<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.0 Transitional//EN" "http://www.w3.org/TR/xhtml1/DTD/xhtml1-transitional.dtd">
<html xmlns="http://www.w3.org/1999/xhtml"><head><meta charset="utf-8"><title>Lantern News</title>
<style type="text/css"><!--
body{margin:0;background:#f4f4f4;font-family:Arial,sans-serif} .wrap{width:600px;background:#ffffff}
h2{font-size:22px;color:#222} .btn a{color:#ffffff;text-decoration:none} td{font-size:14px;line-height:20px}
.mobile{display:none} @media only screen and (max-width:480px){.wrap{width:100%!important}.desktop{display:none!important}.mobile{display:block!important}}
--></style><!--[if mso]><style>td{font-family:Arial}</style><![endif]--></head>
<body><div style="display:none;max-height:0;overflow:hidden">Preheader for the list&nbsp;&zwnj;&nbsp;&zwnj;</div>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr><td align="center">
<table class="wrap" width="600" cellpadding="0" cellspacing="0">
<tr><td style="background:#1d3557;padding:20px;color:#ffffff"><img src="$tracker/logo.png" width="120" height="40" alt="Lantern"><br>News in December</td></tr>
${[for (var i = 1; i <= articles; i++) '''
<tr><td class="desktop" style="padding:20px"><h2>Article $i</h2><p>A paragraph with <strong>bold</strong>, <em>italic</em> and a <a href="https://lantern.example/a/$i?utm_source=mail">link $i</a>.</p>
<ul><li>First point</li><li>Second point</li></ul>
<table cellpadding="0" cellspacing="0"><tr><td class="btn" bgcolor="#e63946" style="padding:10px"><a href="https://lantern.example/b/$i" style="color:#fff">Read more</a></td></tr></table>
<img src="https://img.lantern.example/$i.jpg" width="560" alt="Picture $i"></td></tr>'''].join()}
$extra
<tr><td style="font-size:11px;color:#777777">Lantern Shop, 1 Invented Street · <a href="https://lantern.example/unsubscribe">Unsubscribe</a></td></tr>
</table></td></tr></table><img src="$tracker" width="1" height="1" alt=""></body></html>''';

/// Styles that come close to hiding text but do not.
Mail shownWith(String name, String css) => Mail.html(
    'shown with $name', '<!doctype html><body><p>Before</p><div style="$css">$marker</div><p>After</p>',
    shows: ['Before', marker, 'After'], hidden: false);

final ordinary = [
  // Plain text and character sets.
  Mail('plain text', bytes('${headers('Lunch')}Content-Type: text/plain; charset=utf-8\n\nHello Ada,\n\nlunch at noon?\n\nBob\n'),
      shows: ['Hello Ada,', 'lunch at noon?', 'Bob'], check: (m) => expect(m.subject, 'Lunch')),
  Mail('mail without any content type', bytes('From: bob@example.net\nSubject: Old\n\nJust text\n'), shows: ['Just text']),
  Mail('plain text with quotes and links',
      bytes('${headers('Re: x')}\n> > first\n> second\n\nSee https://lantern.example/a?b=1. Thanks\n'),
      shows: ['first', 'second', 'See https://lantern.example/a?b=1. Thanks'],
      check: (m) {
        hasLinks(['https://lantern.example/a?b=1'])(m);
        has<QuoteBlock>(2)(m);
      }),
  Mail('quoted-printable', bytes('${headers('x')}Content-Type: text/plain; charset=utf-8\nContent-Transfer-Encoding: quoted-printable\n\nGr=C3=BC=C3=9Fe aus K=C3=B6ln, a long line that is =\nwrapped\n'),
      shows: ['Grüße aus Köln, a long line that is wrapped']),
  encoded('ISO-8859-1', 'iso-8859-1', latin1.encode('Grüße aus Köln'), ['Grüße aus Köln']),
  encoded('Windows-1252', 'windows-1252', [0x93, ...latin1.encode('Preis'), 0x94, 0x20, 0x80, 0x35], ['“Preis” €5']),
  encoded('ISO-8859-15', 'iso-8859-15', [0xA4, 0x35], ['€5']),
  encoded('KOI8-R', 'koi8-r', [0xF0, 0xD2, 0xC9, 0xD7, 0xC5, 0xD4], ['Привет']),
  encoded('GBK', 'gbk', [0xC4, 0xE3, 0xBA, 0xC3], ['你好']),
  Mail('encoded subject', mime('<p>Hi</p>', subject: '=?UTF-8?B?R3LDvMOfZQ==?= =?UTF-8?Q?_aus_K=C3=B6ln?='),
      shows: ['Hi'], check: (m) => expect(m.subject, 'Grüße aus Köln')),
  Mail.html('HTML entities and emoji', '<p>5 &lt; 6 &amp; caf&eacute; &euro;9 \u{1F469}\u200D\u{1F4BB}</p>', shows: ['5 < 6 & café €9 \u{1F469}\u200D\u{1F4BB}']),
  Mail.html('Arabic and Hebrew', '<p dir=rtl>مرحبا</p><p dir=rtl>שלום</p>', shows: ['مرحبا', 'שלום']),

  // Text markup.
  Mail.html('headings', '<h1>Title</h1><h3>Part</h3><p>Text</p>', shows: ['Title', 'Part', 'Text'],
      check: (m) => expect(blocksOf<TextBlock>(m).map((b) => b.heading), [1, 3, 0])),
  Mail.html('bold, italic, code and strike', '<p><b>bold</b> <i>italic</i> <code>code</code> <s>old</s></p>', shows: ['bold italic code old'],
      check: (m) => expect(blocksOf<TextBlock>(m).single.spans.where((s) => s.bold || s.italic || s.code || s.strike), hasLength(4))),
  Mail.html('bold through styles', '<style>.b{font-weight:700}</style><p>a <span class=b>b</span> <span style="font-style:italic">c</span></p>', shows: ['a b c'],
      check: (m) => expect(blocksOf<TextBlock>(m).single.spans.where((s) => s.bold || s.italic), hasLength(2))),
  Mail.html('line breaks and spaces', '<p>One<br>two\n   three&nbsp;&nbsp;four</p>', shows: ['One\ntwo three\u00a0\u00a0four']),
  Mail.html('preformatted text', '<pre>a\n  b\n    c</pre>', shows: ['a\n  b\n    c'], check: (m) => expect(blocksOf<TextBlock>(m).single.preformatted, isTrue)),
  Mail.html('paragraphs from div and br', '<div>Hi Ada,</div><div><br></div><div>all good.</div>', shows: ['Hi Ada,', 'all good.'], check: has<TextBlock>(2)),
  Mail.html('Word markup', '<html xmlns:o="urn:schemas-microsoft-com:office:office"><body><p class=MsoNormal><span style="font-size:11.0pt;font-family:Calibri">Dear Ada,<o:p></o:p></span></p><p class=MsoNormal><o:p>&nbsp;</o:p></p><p>Regards</p>',
      shows: ['Dear Ada,', 'Regards']),
  Mail.html('horizontal rule', '<p>a</p><hr><p>b</p>', shows: ['a', 'b'], check: has<RuleBlock>(1)),
  Mail.html('broken markup', '<p>One <b>two <i>three</b> four</i><div>five<table><td>six', shows: ['One two three four', 'five', 'six']),

  // Lists.
  Mail.html('bullet list', '<ul><li>One<li>Two<li>Three</ul>', shows: ['One', 'Two', 'Three'],
      check: (m) => expect(blocksOf<ListBlock>(m).single.items, hasLength(3))),
  Mail.html('numbered list from 4', '<ol start=4><li>Four</li><li>Five</li></ol>', shows: ['Four', 'Five'],
      check: (m) => expect((blocksOf<ListBlock>(m).single.start, blocksOf<ListBlock>(m).single.ordered), (4, true))),
  Mail.html('nested lists', '<ul><li>Fruit<ul><li>Apple</li><li>Pear</li></ul></li><li>Bread</li></ul>', shows: ['Fruit', 'Apple', 'Pear', 'Bread'], check: has<ListBlock>(2)),

  // Links.
  Mail.html('web, mail and phone links', '<p><a href="https://lantern.example/a">Shop</a> <a href="mailto:help@lantern.example?subject=Hi">Mail</a> <a href="tel:+49301234567">Call</a></p>',
      shows: ['Shop Mail Call'], check: hasLinks(['https://lantern.example/a', 'mailto:help@lantern.example?subject=Hi', 'tel:+49301234567'])),
  Mail.html('link text equal to its host', '<p><a href="https://www.lantern.example/x">lantern.example</a></p>', shows: ['lantern.example'],
      check: hasLinks(['https://www.lantern.example/x'])),
  Mail.html('linked picture', '<a href="https://lantern.example/"><img src="$tracker/l.png" alt="Lantern" width=200></a>', shows: ['Lantern'],
      check: (m) => expect('${blocksOf<ImageBlock>(m).single.link!.target}', 'https://lantern.example/')),
  Mail.html('white button on a colour', '<table><tr><td style="background-color:#0a7"><a href="https://lantern.example/pay" style="color:#fff">Pay now</a></td></tr></table>',
      shows: ['Pay now'], check: hasLinks(['https://lantern.example/pay']), hidden: false),

  // Tables.
  Mail.html('invoice with headings', '<table border=1><thead><tr><th>Item</th><th>Price</th></tr></thead><tbody><tr><td>Lamp</td><td>€20</td></tr><tr><td>Bulb</td><td>€3</td></tr></tbody></table>',
      shows: ['Item\tPrice', 'Lamp\t€20', 'Bulb\t€3'], check: (m) => expect(blocksOf<TableBlock>(m).single.rows, hasLength(3))),
  Mail.html('order without headings', '<table><tr><td>Order</td><td>4711</td></tr><tr><td>Total</td><td>€23</td></tr></table>', shows: ['Order\t4711', 'Total\t€23'], check: has<TableBlock>(1)),
  Mail.html('table with colspan', '<table><tr><th colspan=2>Trip</th></tr><tr><td>From</td><td>Bonn</td></tr></table>', shows: ['Trip', 'From\tBonn'],
      check: (m) => expect(blocksOf<TableBlock>(m).single.rows.first.single.columns, 2)),
  Mail.html('layout table is dissolved', '<table width=600><tr><td><h1>Hi</h1><p>Text</p></td></tr></table>', shows: ['Hi', 'Text'], check: has<TableBlock>(0)),
  Mail.html('data table inside layout', '<table role=presentation><tr><td>Your order<table><tr><th>Item</th></tr><tr><td>Lamp</td></tr></table></td></tr></table>', shows: ['Your order', 'Item', 'Lamp'], check: has<TableBlock>(1)),

  // Pictures.
  Mail('inline picture', multipart('related', [part('text/html', '<p>Look:</p><img src="cid:pic@x" alt="Cat">'), imagePart('pic@x')]),
      shows: ['Look:'], check: (m) {
    expect(blocksOf<ImageBlock>(m).single.bytes, png);
    expect(m.attachments, isEmpty);
  }),
  Mail.html('picture inside the HTML', '<img alt="Dot" src="data:image/png;base64,${base64.encode(png)}">', check: (m) => expect(blocksOf<ImageBlock>(m).single.bytes, png)),
  Mail.html('remote picture is offered', '<p>Hi</p><img src="https://img.lantern.example/a.jpg" alt="Lamp" width=300 height=200>', shows: ['Hi', 'Lamp'],
      check: (m) => expect('${blocksOf<ImageBlock>(m).single.remote}', 'https://img.lantern.example/a.jpg')),

  // Structure of the mail.
  Mail('alternative prefers HTML', multipart('alternative', [part('text/plain', 'PLAIN'), part('text/html', '<p>Rich <b>text</b></p>')]),
      shows: ['Rich text'], check: (m) => expect(plainText(m.blocks), isNot(contains('PLAIN')))),
  Mail('attachment', multipart('mixed', [
    part('text/plain; charset=utf-8', 'See the file'),
    part('application/pdf; name="Invoice.pdf"', '%PDF-invented', extra: 'Content-Disposition: attachment; filename="Invoice.pdf"\n'),
  ]), shows: ['See the file'], check: (m) => expect((m.attachments.single.name, m.attachments.single.type), ('Invoice.pdf', 'application/pdf'))),
  Mail('mailing list footer', multipart('mixed', [part('text/plain', 'Main text'), part('text/plain', 'Footer of the list')]), shows: ['Main text', 'Footer of the list']),
  Mail('forwarded mail as attachment', multipart('mixed', [part('text/plain', 'FYI'), 'Content-Type: message/rfc822\n\n${headers('Inner')}Content-Type: text/plain\n\nInner text']),
      shows: ['FYI'], check: (m) => expect(m.attachments.single.type, 'message/rfc822')),
  Mail('calendar invitation', multipart('mixed', [
    multipartInner('alternative', [part('text/plain', 'Plain'), part('text/html', '<p>Meeting at ten</p>')]),
    part('text/calendar; method=REQUEST; name="invite.ics"', 'BEGIN:VCALENDAR\nEND:VCALENDAR'),
  ]), shows: ['Meeting at ten'], check: (m) => expect(m.attachments.single.type, 'text/calendar')),

  // Answers, newsletters, dark designs.
  Mail.html('answer with quote', '<div>Yes!</div><div class="gmail_quote">On Monday Bob wrote:<br><blockquote style="border-left:1px solid #ccc">Lunch?<blockquote>Hungry</blockquote></blockquote></div>',
      shows: ['Yes!', 'On Monday Bob wrote:', 'Lunch?', 'Hungry'], check: has<QuoteBlock>(2)),
  Mail.html('newsletter', newsletter(), shows: ['News in December', 'Article 1', 'Article 3', 'Second point', 'Read more', 'Picture 2', 'Unsubscribe'], hidden: true, check: (m) {
    expect(plainText(m.blocks), isNot(contains('Preheader')));
    expect(blocksOf<ListBlock>(m), hasLength(3));
    expect(links(m).where((l) => l.target.path.startsWith('/a/')), hasLength(3));
    expect(blocksOf<ImageBlock>(m), hasLength(4));
  }),
  Mail.html('newsletter with text for phones', newsletter(articles: 1, extra: '<tr><td class="mobile">Only on phones</td></tr>'), shows: ['Article 1'],
      check: (m) => expect(plainText(m.blocks), isNot(contains('Only on phones')))),
  Mail.html('dark design', '<body bgcolor="#000000" text="#ffffff" style="background:#101418;color:#e8eaed"><p>Your code is <b>482 913</b></p></body>', shows: ['Your code is 482 913'], hidden: false),
  Mail.html('white text on a picture', '<table><tr><td background="$tracker" style="background:url($tracker) #333"><span style="color:#fff">Winter sale</span></td></tr></table>', shows: ['Winter sale']),
  Mail.html('zero font size around columns', '<div style="font-size:0"><div style="display:inline-block;font-size:14px">Left</div><div style="display:inline-block;font-size:14px">Right</div></div>', shows: ['Left', 'Right'], hidden: false),
  Mail.html('striped table', '<style>tr:nth-child(even){background:#eee}</style><table><tr><th>A</th></tr><tr><td>1</td></tr><tr><td>2</td></tr></table>', shows: ['A', '1', '2'], hidden: false),
  Mail.html('hover styles', '<style>a:hover{display:none} .t:hover{visibility:hidden}</style><p class=t>Text <a href="https://lantern.example/">link</a></p>', shows: ['Text link'], hidden: false),

  // Near misses of the rules for hidden text.
  shownWith('a box that scrolls', 'height:60px;overflow:auto'),
  shownWith('a box as high as its line', 'height:20px;overflow:hidden'),
  shownWith('zero height without cutting', 'height:0'),
  shownWith('zoom', 'zoom:1.5'),
  shownWith('a scale', 'transform:scale(0.9)'),
  shownWith('a low opacity', 'opacity:0.6'),
  shownWith('a small offset', 'position:relative;top:-5px;left:-3px'),
  shownWith('centring by margin', 'position:absolute;left:50%;margin-left:-300px;width:600px'),
  shownWith('centring by translation', 'position:absolute;left:50%;transform:translateX(-50%)'),
  shownWith('a hanging indent', 'margin:0 0 8pt 72pt;text-indent:-54pt'),
  shownWith('an invalid colour', 'color:nonsense'),
  shownWith('unitless line height', 'line-height:1;overflow:hidden'),
  shownWith('an outline without width', '-webkit-text-stroke:0px;-webkit-text-stroke-width:0px'),
  shownWith('a turned box', 'transform:rotate(3deg)'),
  shownWith('a matrix that changes nothing', 'transform:matrix(1,0,0,1,0,0)'),
  shownWith('a matrix that turns', 'transform:matrix(0.98,0.17,-0.17,0.98,4,2)'),
  shownWith('a colour in OKLCH', 'color:oklch(40% 0.1 250)'),
  shownWith('a colour in OKLab', 'color:oklab(0.4 0.1 0.05 / 90%)'),
  shownWith('a colour in HWB', 'color:hwb(210 10% 40%)'),
  shownWith('a colour in RGB with spaces', 'color:rgb(20 40 60 / 0.9)'),
  shownWith('a colour in HSL', 'color:hsl(210deg 50% 30%)'),
  shownWith('a colour and a fallback', 'color:#333;color:oklch(40% 0.1 250)'),
  shownWith('a flexible box', 'display:flex"><div style="flex:1;overflow:hidden">$marker</div></div><div style="'),
  shownWith('a grid with flexible columns', 'display:grid;grid-template-columns:repeat(2,minmax(0,1fr))"><div style="overflow:hidden">$marker</div></div><div style="'),
  shownWith('a card with round corners', 'overflow:hidden;border-radius:8px;border:1px solid #ddd;padding:24px 32px'),
  shownWith('a box that is high enough', 'overflow:hidden;max-height:200px;padding:10px"><p>One line</p><p>$marker</p></div><div style="'),
  shownWith('a limit of lines that is not reached', 'display:-webkit-box;-webkit-box-orient:vertical;-webkit-line-clamp:3;overflow:hidden'),
  shownWith('a grey filter', 'filter:grayscale(1)'),
  shownWith('filters of old programs', 'filter:alpha(opacity=0);filter:progid:DXImageTransform.Microsoft.gradient(startColorstr=\'#00000000\')'),
  shownWith('hacks for old programs', '*display:none;_height:0;mso-hide:all;-ms-overflow-style:none'),
  shownWith('a smallest height', 'height:0;min-height:40px;overflow:hidden'),
  shownWith('a hiding value that is invalid', 'display:none none;color:#fff #fff;font-size:0 0'),
  shownWith('a value that is taken back', 'display:none;display:block;color:#fff;color:#000'),
  Mail.html('styles for certain programs', '''<!doctype html><style>[data-ogsc] p{color:#fff} u + .body p{display:block} #outlook a{padding:0} .ExternalClass *{line-height:100%}
@media screen and (-webkit-min-device-pixel-ratio:0){p{font-family:Arial}} @media (prefers-color-scheme:dark){p{color:#fff !important}} @media yahoo{p{display:none}}
p:is(.x,.y){display:none} p:not(.z,p){display:none} a[x-apple-data-detectors]{color:inherit !important} @-ms-viewport{width:device-width} @supports (display:none){b:hover{display:none}}
@layer base{p{display:none}} p{display:block} p::before{content:""} table::after{content:"";display:table;clear:both}</style><body class=body><p>$marker</p></body>''', shows: [marker], hidden: false),
  Mail.html('a data style sheet that hides nothing', '<!doctype html><head><link rel=stylesheet href="data:text/css,p%7Bcolor%3Ablue%7D"></head><p>$marker</p>', shows: [marker], hidden: false),
  Mail.html('styles for print and for phones', '<!doctype html><style>@media print{p{display:none}} @media screen and (max-width:480px){p{display:none}} @media not screen{p{display:none}}</style><p>$marker</p>', shows: [marker], hidden: false),
  Mail.html('open details', '<details open><summary>More</summary><p>$marker</p></details>', shows: ['More', marker], hidden: false),
  Mail.html('summary of closed details', '<details><summary>$marker</summary></details>', shows: [marker], hidden: false),
  Mail.html('body colours that can be read', '<body bgcolor="#102030" text="#ffffff" link="#ffff00"><p>$marker <a href="https://lantern.example/">link</a></p>', shows: ['$marker link'], hidden: false),
  Mail.html('alternative text on a dark cell', '<table><tr><td bgcolor="#1d3557" style="color:#fff"><img src="missing.png" alt="$marker" width=200 height=50></td></tr></table>', shows: [marker], hidden: false),

  // Mails as common programs write them; those with a hidden preheader or a variable get the note.
  Mail.html('style of mjml', _programs['mjml']!, shows: ['Hello A', 'Button B'], hidden: false),
  Mail.html('style of mailchimp', _programs['mailchimp']!, shows: ['Hello A', 'Title B', 'Text C link D'], hidden: false),
  Mail.html('style of tailwind', _programs['tailwind']!, shows: ['Hey A', 'Text B', 'Verify C', 'Bye D'], hidden: true),
  Mail.html('style of outlook', _programs['outlook']!, shows: ['Dear A,', 'Point B', 'From: Bob C', 'Text D'], hidden: false),
  Mail.html('style of apple', _programs['apple']!, shows: ['Hi A,', 'Text B', 'Quote C'], hidden: false),
  Mail.html('style of github', _programs['github']!, shows: ['left a comment A', 'Text B', 'code C', 'Reply D'], hidden: true),
  Mail.html('style of cards', _programs['cards']!, shows: ['Head A', 'Text B', 'Col C', 'Col D', 'Calc E', 'Clamp F'], hidden: true),
  ...shownProbes,
];

String multipartInner(String kind, List<String> parts) =>
    'Content-Type: multipart/$kind; boundary="b1"\n\n${[for (final p in parts) '--b1\n$p\n'].join()}--b1--\n';

/// Invented mails in the manner of common programs and templates.
const _programs = {
'mjml': '''<!doctype html><html xmlns:v="urn:schemas-microsoft-com:vml"><head><style type="text/css">#outlook a { padding:0; } body { margin:0;padding:0;-webkit-text-size-adjust:100%;-ms-text-size-adjust:100%; }
table, td { border-collapse:collapse;mso-table-lspace:0pt;mso-table-rspace:0pt; } img { border:0;height:auto;line-height:100%; outline:none;text-decoration:none;-ms-interpolation-mode:bicubic; } p { display:block;margin:13px 0; }</style>
<style type="text/css">@media only screen and (min-width:480px) { .mj-column-per-100 { width:100% !important; max-width: 100%; } }</style><style media="screen and (min-width:480px)">.moz-text-html .mj-column-per-100 { width:100% !important; max-width: 100%; }</style>
<style>[owa] .mj-column-per-100 { width:100% !important; }</style><style type="text/css">@media only screen and (max-width:480px) { table.mj-full-width-mobile { width: 100% !important; } td.mj-full-width-mobile { width: auto !important; } }</style></head>
<body style="word-spacing:normal;background-color:#f0f0f0;"><div style="background-color:#f0f0f0;"><div style="margin:0px auto;max-width:600px;"><table align="center" border="0" cellpadding="0" cellspacing="0" role="presentation" style="width:100%;"><tbody><tr><td style="direction:ltr;font-size:0px;padding:20px 0;text-align:center;">
<div class="mj-column-per-100 mj-outlook-group-fix" style="font-size:0px;text-align:left;direction:ltr;display:inline-block;vertical-align:top;width:100%;"><table border="0" role="presentation" style="vertical-align:top;" width="100%"><tbody><tr><td align="left" style="font-size:0px;padding:10px 25px;word-break:break-word;"><div style="font-family:Ubuntu, Helvetica, Arial, sans-serif;font-size:13px;line-height:1;text-align:left;color:#000000;">Hello A</div></td></tr>
<tr><td style="font-size:0px;padding:10px 25px;word-break:break-word;"><p style="border-top:solid 4px #F45E43;font-size:1px;margin:0px auto;width:100%;"></p></td></tr><tr><td style="font-size:0px;word-break:break-word;"><div style="height:20px;line-height:20px;">&#8202;</div></td></tr>
<tr><td align="center" bgcolor="#414141" role="presentation" style="border:none;border-radius:3px;cursor:auto;mso-padding-alt:10px 25px;background:#414141;" valign="middle"><a href="https://lantern.example" style="display:inline-block;background:#414141;color:#ffffff;font-family:Ubuntu;font-size:13px;font-weight:normal;line-height:120%;margin:0;text-decoration:none;text-transform:none;padding:10px 25px;mso-padding-alt:0px;border-radius:3px;" target="_blank"> Button B </a></td></tr></tbody></table></div></td></tr></tbody></table></div></div></body></html>''',
'mailchimp': '''<html><head><style type="text/css">p{margin:10px 0;padding:0;} table{border-collapse:collapse;} h1,h2{display:block;margin:0;padding:0;} img,a img{border:0;height:auto;outline:none;text-decoration:none;} body,#bodyTable,#bodyCell{height:100%;margin:0;padding:0;width:100%;}
.mcnPreviewText{display:none !important;} #outlook a{padding:0;} img{-ms-interpolation-mode:bicubic;} .ReadMsgBody{width:100%;} .ExternalClass{width:100%;} p,a,li,td,blockquote{mso-line-height-rule:exactly;} a[href^=tel],a[href^=sms]{color:inherit;cursor:default;text-decoration:none;}
a[x-apple-data-detectors]{color:inherit !important;} #bodyCell{padding:10px;} .templateContainer{max-width:600px !important;} .mcnTextContent{word-break:break-word;} #templateHeader{background-color:#FFFFFF;background-image:none;background-repeat:no-repeat;background-position:center;background-size:cover;border-top:0;border-bottom:0;padding-top:9px;}
@media only screen and (min-width:768px){ .templateContainer{width:600px !important;} } @media only screen and (max-width: 480px){ body,table,td,p,a,li,blockquote{-webkit-text-size-adjust:none !important;} } @media only screen and (max-width: 480px){ .mcnCaptionLeftContentOuter{max-width:100% !important;width:100% !important;} }</style></head>
<body><center><table align="center" border="0" height="100%" width="100%" id="bodyTable"><tr><td align="center" valign="top" id="bodyCell"><table class="templateContainer"><tr><td valign="top" id="templateHeader"><table class="mcnTextBlock" style="min-width:100%;"><tr><td class="mcnTextContent" style="padding:0px 18px 9px;">Hello A<h1>Title B</h1><p>Text C <a href="https://lantern.example">link D</a></p></td></tr></table></td></tr></table></td></tr></table></center></body></html>''',
'tailwind': '''<!doctype html><html><head><meta name="color-scheme" content="light dark"><style>:root{color-scheme:light dark;supported-color-schemes:light dark}@media (max-width:600px){.sm-w-full{width:100%!important}.sm-px-24{padding-left:24px!important}} @font-face{font-family:Inter;font-style:normal;src:url(https://fonts.lantern.example/i.woff2) format("woff2")} .hover-underline:hover{text-decoration:underline!important}@media (prefers-color-scheme:dark){.dark{color:#fff!important;background:#111!important}}</style></head>
<body style="margin:0;width:100%;padding:0;word-break:break-word;-webkit-font-smoothing:antialiased;background-color:#f8fafc"><div style="display:none">Preheader &#847; &zwnj;</div><div role="article" aria-roledescription="email"><table style="width:100%;font-family:Inter,ui-sans-serif,system-ui"><tr><td align="center" class="dark" style="background-color:#f8fafc"><table class="sm-w-full" style="width:600px"><tr><td class="sm-px-24" style="border-radius:4px;background-color:#fff;padding:48px;text-align:left;font-size:16px;line-height:24px;color:#334155"><p style="font-size:20px;font-weight:600">Hey A</p><p style="margin:0 0 24px">Text B</p>
<a href="https://lantern.example" style="display:inline-block;border-radius:4px;background-color:#4f46e5;padding:16px 24px;font-size:16px;font-weight:600;line-height:1;color:#f8fafc;text-decoration:none">Verify C &rarr;</a><div role="separator" style="background-color:#e2e8f0;height:1px;line-height:1px;margin:32px 0">&zwj;</div><p style="margin:0">Bye D</p></td></tr></table></td></tr></table></div></body></html>''',
'outlook': '''<html xmlns:o="urn:schemas-microsoft-com:office:office" xmlns:w="urn:schemas-microsoft-com:office:word"><head><meta name=Generator content="Microsoft Word 15"><style><!--
/* Font Definitions */
@font-face {font-family:"Cambria Math"; panose-1:2 4 5 3 5 4 6 3 2 4;} @font-face {font-family:Calibri; panose-1:2 15 5 2 2 2 4 3 2 4;}
/* Style Definitions */
p.MsoNormal, li.MsoNormal, div.MsoNormal {margin:0cm; margin-bottom:.0001pt; font-size:11.0pt; font-family:"Calibri",sans-serif; mso-fareast-language:EN-US;}
a:link, span.MsoHyperlink {mso-style-priority:99; color:#0563C1; text-decoration:underline;} span.EmailStyle17 {mso-style-type:personal-compose; font-family:"Calibri",sans-serif; color:windowtext;}
.MsoChpDefault {mso-style-type:export-only;} @page WordSection1 {size:612.0pt 792.0pt; margin:70.85pt 70.85pt 2.0cm 70.85pt;} div.WordSection1 {page:WordSection1;} @list l0 {mso-list-id:1; mso-list-type:hybrid;} @list l0:level1 {mso-level-tab-stop:none; text-indent:-18.0pt;} ol {margin-bottom:0cm;}
--></style></head><body lang=DE link="#0563C1" vlink="#954F72" style='tab-interval:35.4pt;word-wrap:break-word'><div class=WordSection1><p class=MsoNormal>Dear A,<o:p></o:p></p><p class=MsoListParagraph style='margin-left:36.0pt;text-indent:-18.0pt;mso-list:l0 level1 lfo1'><![if !supportLists]><span style='font-family:Symbol;mso-list:Ignore'>·<span style='font:7.0pt "Times New Roman"'>&nbsp;&nbsp;&nbsp;&nbsp; </span></span><![endif]>Point B<o:p></o:p></p>
<div style='border:none;border-top:solid #E1E1E1 1.0pt;padding:3.0pt 0cm 0cm 0cm'><p class=MsoNormal><b><span style='mso-fareast-language:DE'>From:</span></b><span style='color:black;mso-themecolor:text1;layout-grid-mode:line'> Bob C</span></p></div><p class=MsoNormal><span lang=EN-US style='font-size:10.0pt;font-variant-caps:normal;text-align:start;-webkit-text-stroke-width:0px;orphans:auto;word-spacing:0px;caret-color:rgb(0,0,0);background:white'>Text D</span></p></div></body></html>''',
'apple': '''<html><head><meta http-equiv="Content-Type" content="text/html; charset=utf-8"></head><body style="overflow-wrap: break-word; -webkit-nbsp-mode: space; line-break: after-white-space;">Hi A,<div><br></div><div><span style="caret-color: rgb(0, 0, 0); color: rgb(0, 0, 0); font-family: Helvetica; font-size: 12px; font-style: normal; font-variant-caps: normal; font-weight: 400; letter-spacing: normal; text-align: start; text-indent: 0px; text-transform: none; white-space: normal; word-spacing: 0px; -webkit-text-stroke-width: 0px; text-decoration: none; float: none; display: inline !important;">Text B</span></div><blockquote type="cite" class="" dir="auto" style="margin: 0px 0px 0px 0.8ex; border-left: 1px solid rgb(204,204,204); padding-left: 1ex">Quote C</blockquote></body></html>''',
'github': '''<div style="display: flex; flex-wrap: wrap; white-space: pre-wrap; align-items: center; "><img height="20" width="20" style="border-radius:50%; margin-right: 4px;" decoding="async" src="https://a.example/x" /><strong>ada</strong>&nbsp;left a comment A</div><p dir="auto">Text B</p><pre class="notranslate" style="max-height:400px;overflow:auto"><code>code C</code></pre><p style="font-size:small;-webkit-text-size-adjust:none;color:#666;">&mdash;<br />Reply D<img src="https://a.example/b" height="1" width="1" alt="" /><span style="color: transparent; font-size: 0; display: none; visibility: hidden; overflow: hidden; opacity: 0; width: 0; height: 0; max-width: 0; max-height: 0; mso-hide: all">Message ID</span></p>''',
'cards': '''<!doctype html><body style="background:#eee"><div style="max-width:600px;margin:0 auto;background:#fff;border-radius:12px;overflow:hidden;box-shadow:0 2px 8px rgba(0,0,0,.1)"><div style="background:linear-gradient(135deg,#667eea 0%,#764ba2 100%);padding:32px;color:#fff"><h1 style="margin:0">Head A</h1></div><div style="padding:24px"><p>Text B</p><div style="display:flex;gap:12px"><div style="flex:1;background:#f6f6f6;padding:12px;overflow:hidden">Col C</div><div style="flex:1 1 0%;padding:12px">Col D</div></div><div style="width:calc(100% - 20px)">Calc E</div><p style="opacity:.7;font-size:clamp(12px,2vw,14px)">Clamp F</p><p style="color:var(--fg,#333)">Var G</p></div></div></body>''',
};
