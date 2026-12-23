// SPDX-License-Identifier: AGPL-3.0-or-later
// Checks a built site: links and anchors, both languages, nothing from other servers, no script but our own, size.
// It runs on the published build too, so it names files and rules but never prints page text.
// node scripts/check-dist.mjs [folder]
import { existsSync, readdirSync, readFileSync, statSync } from 'node:fs';
import { join, relative, resolve } from 'node:path';
import { gzipSync } from 'node:zlib';
import { fromHtml } from 'hast-util-from-html';
import { parseBrand } from '../src/lib/brand.mjs';

const root = resolve(process.argv[2] ?? 'dist');
const brand = parseBrand(readFileSync(new URL('../../brand.yaml', import.meta.url), 'utf8'));
const site = new URL(process.env.SITE_ADDRESS || brand.website);
const PAIRS = [['', 'en/'], ['impressum/', 'en/imprint/'], ['datenschutz/', 'en/privacy/']];
// Bytes after compression, for one page with everything it loads.
const BUDGET = { home: 30_000, other: 15_000 };

const errors = [];
const files = readdirSync(root, { recursive: true, withFileTypes: true }).filter((f) => f.isFile()).map((f) => relative(root, join(f.parentPath, f.name)));
const elements = (node) => (node.children ?? []).flatMap((child) => (child.type === 'element' ? [child, ...elements(child), ...elements(child.content ?? {})] : []));
const pages = new Map(files.filter((f) => f.endsWith('.html')).map((f) => {
  const tags = elements(fromHtml(readFileSync(join(root, f), 'utf8')));
  return [f, { tags, ids: new Set(tags.map((t) => t.properties.id).filter(Boolean)) }];
}));
const zipped = (f) => gzipSync(readFileSync(join(root, f))).length;

for (const [file, { tags }] of pages) {
  const fail = (message) => errors.push(`${file}: ${message}`);
  const address = new URL(file.replace(/index\.html$/, ''), site);
  const loaded = new Set([file]);
  for (const { tagName, properties: p } of tags) {
    if (['iframe', 'object', 'embed', 'base'].includes(tagName)) fail(`<${tagName}> is not allowed`);
    if (Object.keys(p).some((key) => /^on[A-Z]/.test(key))) fail(`<${tagName}> has an event attribute`);
    const target = p.src ?? p.href;
    if (target === undefined || (tagName === 'use')) continue;
    const url = new URL(target, address);
    const ours = url.origin === site.origin && url.pathname.startsWith(site.pathname);
    const loads = p.src !== undefined || (tagName === 'link' && [p.rel].flat().some((r) => ['stylesheet', 'icon', 'modulepreload', 'preload'].includes(r)));
    if (!ours) {
      if (loads) fail(`<${tagName}> loads something from another server`);
      else if (!['https:', 'mailto:', 'tel:'].includes(url.protocol)) fail(`link with ${url.protocol}`);
      continue;
    }
    const path = decodeURIComponent(url.pathname.slice(site.pathname.length));
    const goal = path === '' || path.endsWith('/') ? `${path}index.html` : path;
    if (!existsSync(join(root, goal)) || !statSync(join(root, goal)).isFile()) fail(`broken link to ${path || '/'}`);
    else if (loads) loaded.add(goal);
    if (url.hash && pages.has(goal) && !pages.get(goal).ids.has(url.hash.slice(1))) fail(`no ${url.hash} on ${goal}`);
  }
  // Scripts load further scripts; styles must not load anything.
  for (const f of loaded) {
    if (!f.endsWith('.js')) continue;
    for (const [, next] of readFileSync(join(root, f), 'utf8').matchAll(/(?:from|import)\s*["']\.\/([\w.-]+\.js)["']/g)) loaded.add(join(f, '..', next));
  }
  const size = [...loaded].reduce((n, f) => n + zipped(f), 0);
  const limit = file === 'index.html' || file === join('en', 'index.html') ? BUDGET.home : BUDGET.other;
  if (size > limit) fail(`${size} bytes compressed, more than ${limit}`);
  console.log(`${file}: ${size} bytes compressed`);
}
for (const f of files.filter((f) => f.endsWith('.css'))) {
  if (/url\(\s*["']?(?!data:|#)|@import|@font-face/.test(readFileSync(join(root, f), 'utf8'))) errors.push(`${f}: a style loads another file`);
}
for (const pair of PAIRS) {
  const [de, en] = pair.map((path) => pages.get(`${path}index.html`));
  if (!de || !en) {
    errors.push(`${pair.join(' and ')}: a language is missing`);
    continue;
  }
  for (const [page, lang] of [[de, 'de'], [en, 'en']]) {
    if (page.tags.find((t) => t.tagName === 'html').properties.lang !== lang) errors.push(`${pair}: wrong language on the ${lang} page`);
    const other = Object.fromEntries(page.tags.filter((t) => t.properties.hrefLang && t.tagName === 'link').map((t) => [t.properties.hrefLang, t.properties.href]));
    if (other.de !== new URL(pair[0], site).href || other.en !== new URL(pair[1], site).href) errors.push(`${pair}: hreflang is wrong on the ${lang} page`);
  }
}
if (!pages.has('404.html')) errors.push('404.html is missing');
console.log(errors.length ? errors.join('\n') : `${pages.size} pages hold.`);
process.exit(errors.length ? 1 : 0);
