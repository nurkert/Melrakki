// SPDX-License-Identifier: AGPL-3.0-or-later
// Every page: day and night, and the place on the page when the language changes.
// No cookie, no storage. What the next page needs travels in its address, "#~<section.part>~<theme>",
// and the first lines in the head (Page.astro) remove it again. For Back, Forward and Reload the theme
// is noted in the tab's history. A page visited before the theme changed elsewhere does not learn of it.
const root = document.documentElement;
const night = matchMedia('(prefers-color-scheme:dark)');
const sections = () =>
  [...document.querySelectorAll('section')].map((e) => {
    const box = e.getBoundingClientRect();
    return { top: box.top + scrollY, height: box.height };
  });

document.querySelector('#day').onclick = () => {
  const dark = root.dataset.theme ? root.dataset.theme === 'dark' : night.matches;
  root.dataset.theme = dark ? 'light' : 'dark';
  note();
};

function note() {
  if (root.dataset.theme) history.replaceState({ theme: root.dataset.theme }, '');
}
// A jump to a section is an entry of its own.
addEventListener('hashchange', note);

/** The section under the header and how much of it is scrolled away, such as 3.25. */
function spot() {
  if (scrollY <= 40) return '';
  const list = sections();
  const i = list.findLastIndex((s) => s.top <= scrollY + 140);
  if (i < 0) return '';
  return (i + Math.min(0.999, Math.max(0, (scrollY + 140 - list[i].top) / list[i].height))).toFixed(3);
}

document.addEventListener(
  'click',
  (e) => {
    const link = e.target.closest?.('a[href]');
    if (!link || link.origin !== location.origin || link.pathname === location.pathname) return;
    const place = 'lang' in link.dataset ? spot() : '';
    const theme = root.dataset.theme ?? '';
    link.hash = `${link.hash.split('~')[0].slice(1)}${place || theme ? `~${place}~${theme}` : ''}`;
  },
  true,
);

if (root.dataset.at) {
  const at = Number(root.dataset.at);
  const target = sections()[Math.floor(at)];
  if (target) scrollTo({ top: target.top + (at % 1) * target.height - 140, behavior: 'instant' });
}
