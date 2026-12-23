// SPDX-License-Identifier: AGPL-3.0-or-later
// Node reads trusted certificates only when it starts, so the tests run in a process of their own.
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { certificate } from '../https.mjs';

const files = certificate();
const { status } = spawnSync(process.execPath, ['--test', fileURLToPath(new URL('*.test.mjs', import.meta.url))], {
  stdio: 'inherit',
  env: { ...process.env, NODE_EXTRA_CA_CERTS: files.cert, TEST_CERT: files.cert, TEST_KEY: files.key },
});
files.remove();
process.exit(status ?? 1);
