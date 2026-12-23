// SPDX-License-Identifier: AGPL-3.0-or-later
// Turns docs/design/tokens.json into CSS while the site is built. Import it as "virtual:tokens.css".
import { readFileSync } from 'node:fs';

const FILE = new URL('../../../docs/design/tokens.json', import.meta.url);
const ID = 'virtual:tokens.css';

// These fade when day turns to night. Text flips at the moment the sky is halfway.
const FADING = ['sky', 'hill-far', 'hill-near', 'snow', 'snow-shade', 'ground', 'slope', 'moon', 'sun', 'lane-1', 'lane-2',
  'lane-3', 'lane-4', 'them', 'card', 'sel', 'paper', 'base', 'glass'];
const FLIPPING = ['ink', 'mut'];
// White text sits on these, and it is only readable on the darker day values.
const DAY_ONLY = ['wa', 'l2'];

/** A damped spring as an easing curve: "<duration> linear(...)". */
export function spring({ damping: z, response }) {
  const w = (2 * Math.PI) / response;
  const length = response * (z < 1 ? 2.1 : 1.5);
  const at = (t) => {
    if (z >= 1) return 1 - (1 + w * t) * Math.exp(-w * t);
    const d = w * Math.sqrt(1 - z * z);
    return 1 - Math.exp(-z * w * t) * (Math.cos(d * t) + ((z * w) / d) * Math.sin(d * t));
  };
  const points = Array.from({ length: 41 }, (_, i) => (i === 40 ? 1 : +at((length * i) / 40).toFixed(4)));
  return `${Math.round(length * 1000)}ms linear(${points})`;
}

const outsideBrackets = /,(?![^(]*\))/;

/** Both appearances in one value. Shadows keep their own geometry: the layers of the other appearance are transparent. */
function both(light, dark) {
  if (light === dark) return light;
  if (!/^(inset )?-?[\d.]+(px)? /.test(light)) return `light-dark(${light},${dark})`;
  const layers = (value, wrap) => value.split(outsideBrackets).map((layer) => {
    const [, size, colour] = layer.match(/^(.*?) ((?:#|rgba?\().*)$/);
    return `${size} ${wrap(colour)}`;
  });
  return [...layers(light, (c) => `light-dark(${c},transparent)`), ...layers(dark, (c) => `light-dark(transparent,${c})`)].join();
}

export function tokensCss(t) {
  const light = { ...t.light, ...t.site.light };
  const dark = { ...light, ...t.dark, ...t.site.dark };
  const px = (prefix, sizes) => Object.entries(sizes).map(([k, v]) => [`${prefix}-${k}`, typeof v === 'number' ? `${v}px` : v]);
  const seconds = (d) => Object.entries(d).map(([k, v]) => [k in light ? `${k}-t` : k, `${v}s`]);
  const rules = [
    ['f', t.type.family],
    ...px('t', t.type.sizes), ...px('t', t.site.type), ...px('r', t.radii),
    ...seconds(t.durations), ...seconds(t.site.durations),
    ...Object.entries(t.springs).map(([k, v]) => [k, spring(v)]),
    ...Object.keys(light).map((k) => [k, both(light[k], dark[k])]),
    ...DAY_ONLY.map((k) => [`${k}-day`, light[k]]),
    ...t.avatars.map((a, i) => [`avatar-${i + 1}`, a.deep]),
    ['turn', [...FADING.map((k) => `--${k} var(--sky-t) ease-in-out`), ...FLIPPING.map((k) => `--${k} var(--flip) var(--flip-wait)`)].join()],
  ];
  return [
    // Registered as colours, so the whole picture changes in one step.
    ...[...FADING, ...FLIPPING].map((k) => `@property --${k}{syntax:"<color>";inherits:true;initial-value:${light[k]}}`),
    `:root{${rules.map(([k, v]) => `--${k}:${v}`).join(';')}}`,
  ].join('\n');
}

export const readTokens = () => JSON.parse(readFileSync(FILE, 'utf8'));

export const tokensPlugin = () => ({
  name: 'design-tokens',
  resolveId: (id) => (id === ID ? `\0${ID}` : undefined),
  load(id) {
    if (id !== `\0${ID}`) return undefined;
    this.addWatchFile(FILE.pathname);
    return tokensCss(readTokens());
  },
});
