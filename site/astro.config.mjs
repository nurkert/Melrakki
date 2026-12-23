// SPDX-License-Identifier: AGPL-3.0-or-later
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { defineConfig } from 'astro/config';
import { parseBrand } from './src/lib/brand.mjs';
import { tokensPlugin } from './src/lib/tokens.mjs';

const brand = parseBrand(readFileSync(new URL('../brand.yaml', import.meta.url), 'utf8'));
// SITE_ADDRESS builds the same site for another address, for example the root of a domain.
const address = new URL(process.env.SITE_ADDRESS || brand.website);

export default defineConfig({
  site: address.origin,
  base: address.pathname,
  trailingSlash: 'always',
  devToolbar: { enabled: false },
  vite: {
    // Scripts and icons stay files, so the content policy needs no exception for them.
    build: { assetsInlineLimit: 0 },
    plugins: [tokensPlugin()],
    // Name, tokens and logo live outside this folder.
    server: { fs: { allow: [fileURLToPath(new URL('..', import.meta.url))] } },
  },
});
