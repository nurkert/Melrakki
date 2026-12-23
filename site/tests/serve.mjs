// SPDX-License-Identifier: AGPL-3.0-or-later
// Serves a built folder the way GitHub Pages does: under the project's folder, with 404.html for wrong addresses.
// node tests/serve.mjs <folder> <port>
import { existsSync, readFileSync, statSync } from 'node:fs';
import { createServer } from 'node:http';
import { extname, join, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseBrand } from '../src/lib/brand.mjs';

const brand = parseBrand(readFileSync(new URL('../../brand.yaml', import.meta.url), 'utf8'));
const base = new URL(process.env.SITE_ADDRESS || brand.website).pathname;
const [folder, port] = process.argv.slice(2);
const root = resolve(fileURLToPath(new URL('..', import.meta.url)), folder);
const types = { '.html': 'text/html; charset=utf-8', '.css': 'text/css', '.js': 'text/javascript', '.svg': 'image/svg+xml' };

createServer((request, answer) => {
  const { pathname } = new URL(request.url, 'http://localhost');
  let file = join(root, decodeURIComponent(pathname.slice(base.length)));
  const inside = pathname.startsWith(base) && (file + sep).startsWith(root + sep);
  if (inside && existsSync(file) && statSync(file).isDirectory()) {
    if (!pathname.endsWith('/')) return answer.writeHead(301, { location: `${pathname}/` }).end();
    file = join(file, 'index.html');
  }
  const found = inside && existsSync(file);
  if (!found) file = join(root, '404.html');
  return answer.writeHead(found ? 200 : 404, { 'content-type': types[extname(file)] ?? 'application/octet-stream' }).end(readFileSync(file));
}).listen(Number(port), 'localhost');
