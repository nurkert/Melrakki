// SPDX-License-Identifier: AGPL-3.0-or-later
import { readFileSync } from 'node:fs';
import { parseBrand } from '../../src/lib/brand.mjs';

const brand = parseBrand(readFileSync(new URL('../../../brand.yaml', import.meta.url), 'utf8'));
const base = new URL(process.env.SITE_ADDRESS || brand.website).pathname;
export const address = { plain: `http://localhost:4391${base}`, full: `http://localhost:4392${base}`, long: `http://localhost:4393${base}` };

export const home = { de: address.plain, en: `${address.plain}en/` };
export const imprint = { de: `${address.full}impressum/`, en: `${address.full}en/imprint/` };
export const pages = {
  'home de': home.de, 'home en': home.en,
  'imprint de': imprint.de, 'imprint en': imprint.en,
  'long imprint de': `${address.long}impressum/`,
  'no imprint de': `${address.plain}impressum/`, 'no imprint en': `${address.plain}en/imprint/`,
  'privacy de': `${address.plain}datenschutz/`, 'privacy en': `${address.plain}en/privacy/`,
  'wrong address': `${address.plain}a/b/c`,
};
