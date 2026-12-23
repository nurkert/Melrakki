// SPDX-License-Identifier: AGPL-3.0-or-later
// Helpers for the parts of the home page that move.
export const $ = (q) => document.querySelector(q);
export const all = (q) => [...document.querySelectorAll(q)];
export const root = document.documentElement;
export const calm = matchMedia('(prefers-reduced-motion:reduce)');
export const clamp = (x, a, b) => Math.max(a, Math.min(b, x));

const styles = getComputedStyle(root);
/** A duration token in milliseconds. */
export const ms = (name) => {
  const value = styles.getPropertyValue(name).trim();
  return parseFloat(value) * (/^[\d.]+ms/.test(value) ? 1 : 1000);
};
/** The springs of the app: the tokens hold a duration and an easing curve. */
const spring = (name) => ({
  duration: ms(name),
  easing: styles
    .getPropertyValue(name)
    .trim()
    .replace(/^\S+\s+/, ''),
});
export const SOFT = spring('--soft');
export const POP = spring('--pop');
export const play = (el, frames, o) => (calm.matches ? null : el.animate(frames, { fill: 'backwards', ...SOFT, ...o }));

/** Where an element sits on the page, without its transforms. */
export const place = (el) => {
  let x = 0,
    y = 0,
    e = el;
  while (e) {
    x += e.offsetLeft;
    y += e.offsetTop;
    e = e.offsetParent;
  }
  return { l: x, t: y, r: x + el.offsetWidth, b: y + el.offsetHeight, h: el.offsetHeight };
};
