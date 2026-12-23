// SPDX-License-Identifier: AGPL-3.0-or-later
import brandFile from '../../../brand.yaml?raw';
import de from '../text/de.json';
import en from '../text/en.json';
import { parseBrand } from './brand.mjs';

export type Lang = 'de' | 'en';
export type Page = 'home' | 'imprint' | 'privacy';
export type Text = typeof de;

export const brand = parseBrand(brandFile);
const base = import.meta.env.BASE_URL.replace(/\/*$/, '/');

const paths: Record<Page, Record<Lang, string>> = {
  home: { de: '', en: 'en/' },
  imprint: { de: 'impressum/', en: 'en/imprint/' },
  privacy: { de: 'datenschutz/', en: 'en/privacy/' },
};

/** Address of a page on this host, with the folder the site is published under. */
export const href = (page: Page, lang: Lang, place = '') => base + paths[page][lang] + (place && `#${place}`);

const fill = (value: string) => value.replaceAll('{name}', brand.name).replaceAll('{short}', brand.short_name);
const texts = Object.fromEntries(
  Object.entries({ de, en }).map(([lang, text]) => [lang, JSON.parse(JSON.stringify(text), (_, v) => (typeof v === 'string' ? fill(v) : v))]),
) as Record<Lang, Text>;

export const textOf = (lang: Lang) => texts[lang];
