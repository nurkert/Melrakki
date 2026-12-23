// SPDX-License-Identifier: AGPL-3.0-or-later
// Everything here is invented. tests/unit/run.mjs starts it with a fresh certificate that Node trusts.
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { after, before, test } from 'node:test';
import { fetchPage, loadImprint, readPage } from '../../src/lib/imprint.ts';
import { invented, inventedLong, serve } from '../https.mjs';

const html = { 'content-type': 'text/html; charset=utf-8' };
const limits = { milliseconds: 400, bytes: 64 * 1024, minimumText: 40 };
let server;

before(async () => {
  server = await serve({ cert: process.env.TEST_CERT, key: process.env.TEST_KEY }, (request, answer) => {
    const routes = {
      '/good': () => answer.writeHead(200, html).end(invented),
      '/moved': () => answer.writeHead(302, { location: '/good' }).end(),
      '/gone': () => answer.writeHead(404, html).end(invented),
      '/broken': () => answer.writeHead(500, html).end(invented),
      '/text': () => answer.writeHead(200, { 'content-type': 'text/plain' }).end(invented),
      '/untyped': () => answer.writeHead(200).end(invented),
      '/latin': () => answer.writeHead(200, { 'content-type': 'text/html; charset=iso-8859-1' }).end(invented),
      '/notutf8': () => answer.writeHead(200, html).end(Buffer.from([0x3c, 0x70, 0x3e, 0xff, 0xfe, 0xe4])),
      '/huge': () => answer.writeHead(200, html).end(invented + ' '.repeat(100_000)),
      '/silent': () => {},
      '/slow': () => answer.writeHead(200, html).write('<h1>'),
      '/cut': () => { answer.writeHead(200, { ...html, 'content-length': 9000 }); answer.write('<h1>'); setTimeout(() => answer.destroy(), 20); },
    };
    routes[request.url]();
  });
});
after(() => server.close());

const refuses = (path, reason) => assert.rejects(() => fetchPage(server.address + path, limits), (error) => {
  assert.match(error.message, reason);
  assert.ok(!error.message.includes('Musterstadt'), 'an error must not contain the page');
  return true;
});

test('a proper page is fetched', async () => assert.equal(await fetchPage(`${server.address}/good`, limits), invented));
test('a redirect is refused', () => refuses('/moved', /redirects/));
test('error pages are refused', async () => { await refuses('/gone', /status 404/); await refuses('/broken', /status 500/); });
test('other types are refused', async () => { await refuses('/text', /not HTML/); await refuses('/untyped', /not HTML/); });
test('other encodings are refused', async () => { await refuses('/latin', /not UTF-8/); await refuses('/notutf8', /not UTF-8/); });
test('a huge page is refused', () => refuses('/huge', /larger than/));
test('no answer in time is refused', async () => { await refuses('/silent', /within/); await refuses('/slow', /within/); });
test('a cut answer is refused', () => refuses('/cut', /could not be reached/));
test('only https is allowed', async () => {
  const plain = createServer((_, answer) => answer.writeHead(200, html).end(invented));
  await new Promise((done) => plain.listen(0, 'localhost', done));
  await assert.rejects(fetchPage(`http://localhost:${plain.address().port}/`), /https/);
  plain.close();
  await assert.rejects(fetchPage('file:///etc/hosts'), /https/);
  await assert.rejects(fetchPage('https://name:secret@localhost/'), /password/);
  await assert.rejects(fetchPage('nonsense'), /not an address/);
});
test('a server without a trusted certificate is refused', () =>
  assert.rejects(fetchPage(server.address.replace('localhost', '127.0.0.1') + '/good', limits), /could not be reached/));
test('without an address there is no imprint', async () => {
  assert.equal(await loadImprint(undefined), null);
  assert.equal(await loadImprint('  '), null);
});

test('the page becomes sections of our own', () => {
  const sections = readPage(invented);
  assert.deepEqual(sections.map((s) => s.heading), ['Angaben gemäß § 5 DDG', 'Verantwortlich für den Inhalt nach § 18 Abs. 2 MStV', 'Streitbeilegung']);
  assert.deepEqual(sections[0].blocks, [
    { lines: true, html: 'Erika Beispiel<br>Musterstraße 1<br>12345 Musterstadt' },
    { lines: true, html: 'E-Mail: <a href="mailto:erika@beispiel.example">erika@beispiel.example</a>' },
  ]);
  assert.equal(sections[2].blocks[0].lines, false, 'running text is no short fact');
  const all = JSON.stringify(sections);
  assert.ok(!all.includes('Zurück') && !all.includes('Datenschutzerklärung'), 'links of the old page are left out');
});

const long = 'Dies ist ein erfundener Text, der lang genug ist, um nicht als leer zu gelten.';
const address = '<p>Erika Beispiel<br>Musterstraße 1<br>12345 Musterstadt</p>';
const page = (body) => readPage(`<h1>Impressum</h1>${body}${address}`);
const markup = (body) => readPage(`<h1>Impressum</h1>${address}<p>${long}</p>${body}`).flatMap((s) => [s.heading ?? '', ...s.blocks.map((b) => b.html)]).join('\n');

test('no script, no foreign tag and no attribute gets through', () => {
  const attacks = [
    '<script>alert(1)</script>', '<ScRiPt src=//evil.example></sCrIpT >', '<p onclick="alert(1)" style="x" class="y" id="z">a</p>',
    '<img src=x onerror=alert(1)>', '<svg><script>alert(1)</script><a href="javascript:alert(1)">b</a></svg>', '<math><mi href="javascript:alert(1)">c</mi></math>',
    '<style>*{display:none}</style>', '<iframe srcdoc="<script>alert(1)</script>"></iframe>', '<template><img src=x onerror=alert(1)></template>',
    '<noscript><p title="</noscript><img src=x onerror=alert(1)>"></noscript>', '<p><!--><img src=x onerror=alert(1)>--></p>', '<<script>script>alert(1)<</script>/script>',
    '<p>&lt;script&gt;alert(1)&lt;/script&gt;</p>', '<base href="https://evil.example/">', '<meta http-equiv="refresh" content="0;url=https://evil.example/">',
    '<form action="https://evil.example"><input name=a><button>d</button></form>', '<h2 onmouseover="alert(1)">Kopf</h2><p>e</p>',
  ];
  for (const attack of attacks) {
    const out = markup(attack);
    const tags = [...out.matchAll(/<\/?([a-z][\w-]*)([^>]*)>/gi)];
    for (const [tag, name, attributes] of tags) {
      assert.ok(['p', 'br', 'strong', 'b', 'em', 'i', 'a', 'ul', 'ol', 'li'].includes(name), `${tag} came through from ${attack}`);
      assert.match(attributes, /^( href="(https:\/\/|mailto:|tel:)[^"]*")?$/, `${tag} came through from ${attack}`);
    }
  }
});

test('only https, mailto and tel links stay links', () => {
  const links = markup(`<p>x <a href="https://example.org/a" target=_blank onclick=x>1</a> <a href="mailto:a@example.org">2</a> <a href="http://example.org">3</a>
    <a href="javascript:alert(1)">4</a> <a href=" java\nscript:alert(1)">5</a> <a href="data:text/html,x">6</a> <a href="//example.org">7</a> <a href="/z">8</a> <a>9</a> <a href="tel:+490000000">10</a></p>`);
  assert.deepEqual([...links.matchAll(/href="([^"]*)"/g)].map((m) => m[1]), ['https://example.org/a', 'mailto:a@example.org', 'tel:+490000000']);
  for (const n of [3, 4, 5, 6, 7, 8, 9]) assert.ok(links.includes(String(n)), 'the text of a dropped link stays');
});

test('an empty page stops the build', () => {
  for (const body of ['<h1>Impressum</h1>', '<h1>Impressum</h1><p>Zu kurz.</p>', `<h1>Impressum</h1><script>${long}</script>`, `<h1>Impressum</h1><title>${long}</title>`]) {
    assert.throws(() => readPage(body), /fewer than 40/);
  }
});

test('a page that is no imprint stops the build', () => {
  const notices = [
    '', `<title>Impressum</title><p>${long}</p>${address}`,
    '<h1>Wartungsarbeiten</h1><p>Diese Seite ist gerade nicht erreichbar. Bitte versuche es in ein paar Minuten noch einmal.</p>',
    '<h1>Seite nicht gefunden</h1><p>Die gewünschte Seite gibt es leider nicht oder nicht mehr auf diesem Server.</p>',
  ];
  const quiet = (reason) => (error) => {
    assert.match(error.message, reason);
    assert.ok(!/gerade|gewünscht|erfunden|Muster/.test(error.message), 'an error must not contain the page');
    return true;
  };
  for (const body of notices) assert.throws(() => readPage(body), quiet(/not the title of an imprint/));
  assert.throws(() => readPage(`<h1>Impressum</h1><p>${long}</p>`), quiet(/no postal address/));
  assert.throws(() => readPage(`<h1>Impressum</h1><p>${long} Fehler 503, Vorgang 2026.</p>`), quiet(/no postal address/));
});

test('a fork can use another title and another country', () => {
  const colophon = `<h1>Mentions légales</h1><p>${long}</p>${address}`;
  assert.throws(() => readPage(colophon), /IMPRINT_TITLE/);
  assert.equal(readPage(colophon, 'mentions légales').length, 1);
  for (const place of ['1010 Musterstadt', 'A-1010 Musterstadt', 'CH-8000 Musterstadt', 'Weg des Musters, 8000 Musterstadt', '<b>12345</b>&nbsp;Musterstadt']) {
    assert.equal(readPage(`<h1>Imprint</h1><p>${long}</p><p>Erika Beispiel<br>${place}</p>`).length, 1, place);
  }
});

test('contact details are never dropped', () => {
  const out = markup(`<p><a href="tel:+490000000">+49 000 0000</a></p><p><a href="http://beispiel.example">beispiel.example</a></p>
    <p><a name="x">Anker</a></p><p><a href="/">Zurück</a> <a href="kontakt.html">Weiter</a></p><footer><p>Kontakt: 000 0000</p><a href="/">Start</a></footer>`);
  assert.ok(out.includes('<a href="tel:+490000000">+49 000 0000</a>'));
  for (const kept of ['beispiel.example', 'Anker', 'Kontakt: 000 0000']) assert.ok(out.includes(kept), kept);
  for (const link of ['Zurück', 'Weiter', 'Start']) assert.ok(!out.includes(link), link);
});

test('short facts look alike, with or without a line break', () => {
  const kinds = readPage(inventedLong).map((s) => s.blocks.map((b) => b.lines));
  assert.deepEqual(kinds, [[true], [true, false], [true], [true], [false, false, true]]);
  assert.equal(page(`<p>${long}<br>${long}</p>`)[0].blocks[0].lines, false, 'a break does not make running text a fact');
});

test('odd but honest pages work', () => {
  assert.equal(page(`${long}<br>`)[0].blocks[0].html, long);
  const [section] = page(`<main><h2>Kopf</h2>${long}<ul><li>eins</li><li>zwei</li></ul></main>`);
  assert.equal(section.heading, 'Kopf');
  assert.equal(section.blocks[1].html, '<ul><li>eins</li><li>zwei</li></ul>');
  assert.equal(readPage(`<h1>Impressum</h1>${address}<p><strong>${long}</strong></p>`)[0].heading, null, 'bold text without anything after it is no heading');
});
