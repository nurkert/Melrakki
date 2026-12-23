// SPDX-License-Identifier: AGPL-3.0-or-later
import { $, all, calm, ms, place, play, POP } from './dom.js';
import { build, G, reach, stops, wake } from './lanes.js';

const form = $('#write');
let way = 1;

/* The conversation */
$('#lease').onclick = (e) => {
  const b = e.currentTarget;
  b.setAttribute('aria-expanded', b.getAttribute('aria-expanded') !== 'true');
};
const heart = (b) => {
  const l = b.parentNode,
    r = l.querySelector('.rx');
  b.setAttribute('aria-pressed', !r);
  if (r) r.remove();
  else {
    const s = document.createElement('span');
    s.className = 'rx';
    s.textContent = '❤️';
    l.append(s);
    play(s, [{ transform: 'scale(.3)' }, { transform: 'none' }], POP);
  }
};
const alive = (b) => {
  b.tabIndex = 0;
  b.setAttribute('role', 'button');
  b.setAttribute('aria-pressed', 'false');
  b.ondblclick = () => heart(b);
  b.onkeydown = (e) => {
    if (e.key === 'Enter' || e.key === ' ') {
      e.preventDefault();
      heart(b);
    }
  };
};
all('.msgs .b').forEach(alive);
all('.pill').forEach(
  (b) =>
    (b.onclick = () => {
      way = +b.dataset.way;
      all('.pill').forEach((x) => x.setAttribute('aria-pressed', x === b));
      $('#cw').style.setProperty('--n', way === 1 ? 'var(--wa-day)' : 'var(--l2-day)');
      $('#draft').placeholder = form.dataset[`draft${way}`];
      $('#draft').focus({ preventScroll: true });
    }),
);
const make = (tag, cls, text) => {
  const e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text) e.textContent = text;
  return e;
};
form.onsubmit = (e) => {
  e.preventDefault();
  const text = $('#draft').value.trim();
  if (!text) return;
  $('#draft').value = '';
  const l = make('div', 'ln gap me');
  l.dataset.lane = way;
  let b;
  if (way === 1) {
    b = make('div', 'b', text);
    alive(b);
  } else {
    b = make('div', 'mail');
    b.append(make('span', 'mt', form.dataset.head), make('strong', '', form.dataset.title), make('span', 'ms', text));
  }
  l.append(b);
  l.held = !calm.matches;
  const sent = all('.msgs .sent');
  if (sent.length > 2) sent[0].remove();
  l.classList.add('sent');
  $('#msgs').append(l);
  const from = $('#cw').getBoundingClientRect();
  build();
  G.talk = $('#msgs').offsetHeight;
  const q = stops.find((q) => q.el === l);
  if (!q) return;
  if (q.q > reach() - 20) scrollBy({ top: q.q - reach() + 90, behavior: calm.matches ? 'auto' : 'smooth' });
  if (calm.matches) return;
  const to = b.getBoundingClientRect();
  play(b, [{ transform: `translate(${from.left - to.left}px,${from.top - to.top}px)` }, { transform: 'none' }], POP);
  const d = document.createElementNS('http://www.w3.org/2000/svg', 'circle');
  d.setAttribute('r', q.dot.getAttribute('r'));
  d.setAttribute('class', 'stop');
  $('#lanes').append(d);
  const a = d.animate(
    [{ transform: `translate(${q.x}px,${place($('#cw')).t + 28}px)` }, { transform: `translate(${q.x}px,${q.y}px)` }],
    { duration: ms('--base-t'), easing: 'cubic-bezier(.33,1,.68,1)', fill: 'both' },
  );
  a.onfinish = a.oncancel = () => {
    d.remove();
    l.held = false;
    wake();
  };
};
