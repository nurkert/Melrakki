// SPDX-License-Identifier: AGPL-3.0-or-later
// The imprint is not in this repository. The official build sets IMPRINT_URL and fetches the
// owner's page once; other builds show a note instead. The text never appears in an error or a log.
import type { Element, ElementContent, Root, RootContent } from 'hast';
import { fromHtml } from 'hast-util-from-html';
import { sanitize, type Schema } from 'hast-util-sanitize';
import { toHtml } from 'hast-util-to-html';
import { toString } from 'hast-util-to-string';

export interface Block { html: string; /** Short facts, such as a postal address or a phone number. */ lines: boolean }
export interface Section { heading: string | null; blocks: Block[] }

export const LIMITS = { milliseconds: 15_000, bytes: 64 * 1024, minimumText: 40 };

const HEADINGS = ['h1', 'h2', 'h3', 'h4', 'h5', 'h6'];
const BLOCKS = ['p', 'ul', 'ol', ...HEADINGS];
const LINKS = ['https:', 'mailto:', 'tel:'];
const TITLE = /^(impressum|imprint|legal notice)$/i;
// A postcode and a place, in the German, Austrian and Swiss form.
const ADDRESS = /(?:^|[\s,-])\d{5} \p{L}|(?:^|, ?|-)\d{4} \p{Lu}/u;
/** Longest line that still counts as a fact and not as running text. */
const FACT = 60;
const SCHEMA: Schema = {
  tagNames: [...BLOCKS, 'li', 'br', 'strong', 'b', 'em', 'i', 'a'],
  attributes: { a: ['href'] },
  protocols: { href: LINKS.map((protocol) => protocol.slice(0, -1)) },
  ancestors: { li: ['ul', 'ol'] },
  // Everything else loses its tag and keeps its text; these lose their text as well.
  strip: ['head', 'title', 'script', 'style', 'template', 'noscript', 'iframe', 'object', 'svg', 'math', 'nav',
    'form', 'button', 'select', 'textarea', 'audio', 'video', 'canvas'],
};

const fail = (reason: string): never => {
  throw new Error(`Imprint: ${reason}. Nothing is published without it.`);
};

/** Fetches the page: HTTPS, no redirects, limited in time and size, HTML in UTF-8. */
export async function fetchPage(address: string, limits = LIMITS): Promise<string> {
  let url: URL;
  try {
    url = new URL(address);
  } catch {
    return fail('IMPRINT_URL is not an address');
  }
  if (url.protocol !== 'https:') fail('IMPRINT_URL must start with https://');
  if (url.username || url.password) fail('IMPRINT_URL must not contain a password');

  const signal = AbortSignal.timeout(limits.milliseconds);
  try {
    const answer = await fetch(url, { redirect: 'manual', signal, headers: { accept: 'text/html' } });
    if (answer.status >= 300 && answer.status < 400) fail('the address redirects; set the final one');
    if (answer.status !== 200 || !answer.body) fail(`the server answered with status ${answer.status}`);
    const type = (answer.headers.get('content-type') ?? '').toLowerCase();
    if (!/^text\/html\s*(;|$)/.test(type)) fail('the answer is not HTML');
    const charset = type.match(/charset\s*=\s*"?([\w-]+)/)?.[1] ?? 'utf-8';
    if (!['utf-8', 'utf8', 'us-ascii'].includes(charset)) fail('the answer is not UTF-8');

    const chunks: Uint8Array[] = [];
    let size = 0;
    for await (const chunk of answer.body!) {
      size += chunk.length;
      if (size > limits.bytes) fail(`the page is larger than ${limits.bytes} bytes`);
      chunks.push(chunk);
    }
    try {
      return new TextDecoder('utf-8', { fatal: true }).decode(Buffer.concat(chunks));
    } catch {
      return fail('the answer is not UTF-8');
    }
  } catch (error) {
    if (error instanceof Error && error.message.startsWith('Imprint: ')) throw error;
    if (signal.aborted) return fail(`no complete answer within ${limits.milliseconds / 1000} seconds`);
    const cause = (error as { cause?: { code?: string } }).cause?.code;
    return fail(`the address could not be reached${cause ? ` (${cause})` : ''}`);
  }
}

const isTag = (node: RootContent | ElementContent | undefined, ...names: string[]): node is Element =>
  node?.type === 'element' && names.includes(node.tagName);
const words = (node: Parameters<typeof toString>[0]) => toString(node).replace(/\s+/g, ' ').trim();

/** Keeps https, mailto and tel links, turns every other link into its text. */
function cleanLinks(nodes: ElementContent[]): ElementContent[] {
  return nodes.flatMap((node): ElementContent[] => {
    if (node.type !== 'element') return [node];
    const children = cleanLinks(node.children);
    if (node.tagName !== 'a') return [{ ...node, children }];
    const href = allowed(node);
    return href ? [{ ...node, properties: { href }, children }] : children;
  });
}

/** A link within the old page's own site, such as "Back". */
const isInternal = (link: Element) => {
  const href = String(link.properties.href ?? '').trim();
  return href !== '' && !/^([a-z][a-z\d+.-]*:|\/\/)/i.test(href);
};

function allowed(link: Element): string | null {
  try {
    const url = new URL(String(link.properties.href ?? ''));
    return LINKS.includes(url.protocol) ? url.href : null;
  } catch {
    return null; // relative links lead nowhere on this site
  }
}

/** An address written as plain text becomes a link. */
function linkMail(nodes: ElementContent[]): ElementContent[] {
  return nodes.flatMap((node): ElementContent[] => {
    if (node.type === 'element') return [node.tagName === 'a' ? node : { ...node, children: linkMail(node.children) }];
    if (node.type !== 'text') return [];
    return node.value.split(/([\w.+-]+@[\w-]+(?:\.[\w-]+)+)/).filter(Boolean).map((part, i, all): ElementContent =>
      part.includes('@') && /^[\w.+-]+@[\w-]+(\.[\w-]+)+$/.test(part)
        ? { type: 'element', tagName: 'a', properties: { href: `mailto:${part}` }, children: [{ type: 'text', value: part }] }
        : { type: 'text', value: part });
  });
}

const isGap = (node: ElementContent) => isTag(node, 'br') || (node.type === 'text' && !node.value.trim());

function trim(nodes: ElementContent[]): ElementContent[] {
  const list = [...nodes];
  while (list.length && isGap(list[0])) list.shift();
  while (list.length && isGap(list.at(-1)!)) list.pop();
  return list;
}

const linesOf = (html: string) => html.split(/<br>|<\/li>/).map((line) => words(fromHtml(line, { fragment: true })));

/**
 * Reduces a page to headings and text. No tag outside the list and no attribute but href survives.
 * A notice such as "Back soon" sent with status 200 is refused: the page needs the title of an imprint
 * and a postal address. The reasons name the rule, never the text.
 */
export function readPage(html: string, expected?: string, minimumText = LIMITS.minimumText): Section[] {
  const { children } = sanitize(fromHtml(html), SCHEMA) as Root;
  const title = children.findIndex((node) => isTag(node, 'h1'));
  const name = title < 0 ? '' : words(children[title] as Element);
  if (expected ? name.toLowerCase() !== expected.trim().toLowerCase() : !TITLE.test(name)) {
    fail('the first h1 is not the title of an imprint; IMPRINT_TITLE can name another one');
  }

  // Text without a paragraph of its own gets one.
  const blocks: Element[] = [];
  let loose: ElementContent[] = [];
  const flush = () => {
    if (loose.some((node) => !isGap(node))) blocks.push({ type: 'element', tagName: 'p', properties: {}, children: loose });
    loose = [];
  };
  for (const node of children.slice(title + 1)) {
    if (isTag(node, ...BLOCKS)) {
      flush();
      blocks.push(node);
    } else if (node.type === 'element' || node.type === 'text') loose.push(node);
  }
  flush();

  const sections: Section[] = [];
  const open = (heading: string | null) => sections.push({ heading, blocks: [] });
  for (const [i, block] of blocks.entries()) {
    const text = words(block);
    const parts = block.children.filter((node) => !isGap(node));
    if (!text) continue;
    // "Back" and similar links of the old page are not part of the text.
    if (parts.every((node) => isTag(node, 'a') && isInternal(node))) continue;
    const bold = isTag(block, 'p') && parts.length === 1 && isTag(parts[0], 'strong', 'b') && isTag(blocks[i + 1], 'p', 'ul', 'ol');
    if (bold || isTag(block, ...HEADINGS)) {
      open(text);
      continue;
    }
    if (!sections.length) open(null);
    const inner = trim(linkMail(cleanLinks(block.children)));
    const list = isTag(block, 'ul', 'ol');
    const result = toHtml(list ? { ...block, properties: {}, children: inner } : { type: 'root', children: inner });
    sections.at(-1)!.blocks.push({ lines: !list && linesOf(result).every((line) => line.length <= FACT), html: result });
  }
  const length = sections.reduce((n, s) => n + (s.heading ?? '').length + s.blocks.reduce((m, b) => m + words(fromHtml(b.html, { fragment: true })).length, 0), 0);
  if (length < minimumText) fail(`the page has fewer than ${minimumText} characters of text`);
  if (!sections.some((s) => s.blocks.some((b) => linesOf(b.html).some((line) => ADDRESS.test(line))))) {
    fail('the page has no postal address with a postcode');
  }
  return sections;
}

let once: Promise<Section[]> | undefined;

/** The imprint of this build, or null when IMPRINT_URL is not set. Fetched once for all pages. */
export async function loadImprint(address = process.env.IMPRINT_URL, title = process.env.IMPRINT_TITLE): Promise<Section[] | null> {
  if (!address?.trim()) return null;
  return (once ??= fetchPage(address.trim()).then((html) => readPage(html, title?.trim() || undefined)));
}
