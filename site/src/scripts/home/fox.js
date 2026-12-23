// SPDX-License-Identifier: AGPL-3.0-or-later
import { $, calm } from './dom.js';
import { aimAt, G } from './lanes.js';

/* The fox: rarely a blink or an ear, eyes towards the pointer. */
addEventListener(
  'pointermove',
  (e) => {
    if (e.pointerType !== 'mouse' || calm.matches || scrollY > G.hero) return;
    const dx = e.clientX - G.eye[0],
      dy = e.clientY + scrollY - G.eye[1],
      n = Math.hypot(dx, dy) || 1,
      f = Math.min(1, n / 260);
    aimAt((dx / n) * f * 11, (dy / n) * f * 8);
  },
  { passive: true },
);
document.addEventListener('pointerleave', () => {
  aimAt(0, 0);
});
const flick = (el, c, ms) => {
  el.classList.add(c);
  setTimeout(() => el.classList.remove(c), ms);
};
const life = () =>
  setTimeout(
    () => {
      if (!document.hidden && !calm.matches && scrollY < G.hero - 120) {
        const f = $('#fox1');
        if (Math.random() < 0.72) flick(f, 'blink', 120);
        else flick(f.querySelector(Math.random() < 0.5 ? '.ear.a' : '.ear.b'), 'twitch', 190);
      }
      life();
    },
    3800 + Math.random() * 5200,
  );
life();
