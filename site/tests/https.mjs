// SPDX-License-Identifier: AGPL-3.0-or-later
// A local HTTPS server for the tests. Its certificate is made fresh each time, so no key is in the repository.
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { createServer } from 'node:https';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

export function certificate() {
  const dir = mkdtempSync(join(tmpdir(), 'site-cert-'));
  const [key, cert] = [join(dir, 'key.pem'), join(dir, 'cert.pem')];
  execFileSync('openssl', ['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '2', '-subj', '/CN=localhost',
    '-addext', 'subjectAltName=DNS:localhost', '-keyout', key, '-out', cert], { stdio: 'ignore' });
  return { cert, key, remove: () => rmSync(dir, { recursive: true, force: true }) };
}

const read = (name) => readFileSync(new URL(name, import.meta.url), 'utf8');
export const invented = read('./invented-imprint.html');
export const inventedLong = read('./invented-long-imprint.html');

export function serve({ cert, key }, handler) {
  const server = createServer({ cert: readFileSync(cert), key: readFileSync(key) }, handler);
  return new Promise((done) => server.listen(0, 'localhost', () => done({
    address: `https://localhost:${server.address().port}`,
    close: () => { server.closeAllConnections(); return new Promise((end) => server.close(end)); },
  })));
}
