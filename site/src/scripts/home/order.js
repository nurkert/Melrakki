// SPDX-License-Identifier: AGPL-3.0-or-later
import { $, all, calm, ms, play, POP, SOFT } from './dom.js';
import { build } from './lanes.js';

/* The order: mails fly into their card, and back */
const pile = $('#pile'),
  card = $('#card');
const ghost = (el, r) => {
  const g = el.cloneNode(true);
  g.removeAttribute('data-lane');
  g.inert = true;
  g.setAttribute('aria-hidden', 'true');
  Object.assign(g.style, {
    position: 'fixed',
    margin: 0,
    left: r.left + 'px',
    top: r.top + 'px',
    width: r.width + 'px',
    height: r.height + 'px',
    zIndex: 5,
    pointerEvents: 'none',
  });
  document.body.append(g);
  return g;
};
function fold(join) {
  const mails = all('.three .mail'),
    rects = mails.map((m) => m.getBoundingClientRect()),
    art = card.querySelector('.art').getBoundingClientRect();
  const to = (r) =>
    `translate(${art.left + art.width / 2 - r.left - r.width / 2}px,${art.top + art.height / 2 - r.top - r.height / 2}px) scale(.22)`;
  pile.classList.toggle('open', !join);
  build();
  if (!calm.matches) {
    if (join) {
      mails.forEach((m, i) => {
        const g = ghost(m, rects[i]);
        g.animate(
          [
            { transform: 'none', opacity: 1 },
            { opacity: 1, offset: 0.45 },
            { transform: to(rects[i]), opacity: 0 },
          ],
          { ...SOFT, fill: 'both', delay: i * 45 },
        ).onfinish = () => g.remove();
      });
      play(
        card,
        [
          { transform: 'scale(.94)', opacity: 0 },
          { transform: 'none', opacity: 1 },
        ],
        { ...POP, delay: 110 },
      );
      card.querySelectorAll('.steps li').forEach((s, i) =>
        play(
          s,
          [
            { opacity: 0, transform: 'scaleX(0)', transformOrigin: 'left' },
            { opacity: 1, transform: 'none', transformOrigin: 'left' },
          ],
          { delay: 330 + i * 60, duration: ms('--base-t') },
        ),
      );
    } else
      mails.forEach((m, i) =>
        play(
          m,
          [
            { transform: to(rects[i]), opacity: 0 },
            { transform: 'none', opacity: 1 },
          ],
          { delay: i * 30 },
        ),
      );
  }
  $(join ? '#split' : '#join').focus({ preventScroll: true });
}
$('#join').onclick = () => fold(true);
$('#split').onclick = () => fold(false);
