// SPDX-License-Identifier: AGPL-3.0-or-later
// The four lanes: where they run, how far they are drawn, and what hangs on them.
import { $, all, calm, clamp, place, play, POP, root } from './dom.js';
import { headAt, pointAt, route } from './route.js';

let lanes = [];
let H = 0;
export let stops = [];
export let G = {};
/** How far down the page the lanes are drawn. */
export const reach = () => H;
const svg = $('#lanes');

export function build() {
  const cs = getComputedStyle(root),
    p = parseFloat(cs.getPropertyValue('--p')),
    w = parseFloat(cs.getPropertyValue('--w')),
    W = place($('.hero .wrap')),
    l = Math.round(W.l),
    r = Math.round(W.r);
  const vw = root.clientWidth,
    wide = vw >= 1100,
    phone = vw < 700,
    r0 = wide ? 64 : phone ? 26 : 44,
    rs = wide ? 46 : phone ? 20 : 32;
  const mid = (q) => {
      const b = place($(q));
      return Math.round((b.t + b.b) / 2);
    },
    top = (q) => place($(q)).t;
  const fox = (q) => {
      const b = $(q).getBoundingClientRect(),
        k = b.height / 860;
      return { k, x: b.left + scrollX - 150 * k, y: b.top + scrollY - 100 * k };
    },
    A = fox('#fox1'),
    B = fox('#fox2');
  const tail = (f, i) => Math.round(f.y + 773 * f.k) + (i - 1.5) * p,
    left = (i) => l + w / 2 + (3 - i) * p,
    right = (i) => r - w / 2 - i * p,
    one = l + w / 2,
    two = right(3);
  const leg = (i) => (phone ? r - w / 2 - 3 * p : Math.round(A.x + 650 * A.k) + r0) + i * p,
    y1 = mid('#run1'),
    y2 = mid('#run2'),
    y3 = mid('#run3'),
    rows = all('#sys li').map((e) => place(e).b),
    end = place($('.end')).t;
  const lead = (i) => [
      [leg(i), tail(A, i), r0 + i * p],
      [leg(i), y1 - (i - 1.5) * p, r0 + i * p],
      [left(i), y1 - (i - 1.5) * p, rs + i * p],
      [left(i), y2 + (i - 1.5) * p, rs + i * p],
      [right(i), y2 + (i - 1.5) * p, rs + (3 - i) * p],
    ],
    from = (f, i) => [f.x + 553 * f.k, tail(f, i)];
  const step = Math.round(p * 1.7 + 14),
    hb = $('#house').getBoundingClientRect(),
    m = Math.round(top('#server .text')) + 12,
    ms = Math.min(parseFloat(cs.getPropertyValue('--ms')), Math.floor((hb.top + scrollY - m - p * 3) / 2)),
    base = rows[3] + rs + 20,
    fork = end + (phone ? 10 : 30);
  const first = (i) => {
    const y = m + (3 - i) * ms;
    return [from(A, i), [...lead(i), [right(i), y + p, p]], [right(i - 1), y + p]];
  };
  const row = (j) => [
    [one, rows[j] - rs],
    [
      [one, rows[j], rs],
      [two + (3 - j) * p, rows[j], rs],
      [two + (3 - j) * p, base + j * step + p, p],
    ],
    [two + (2 - j) * p, base + j * step + p],
  ];
  const last = (i) => [
    [two + (i - 1) * p, fork + (i - 1) * step],
    [
      [two + i * p, fork + (i - 1) * step, p],
      [two + i * p, tail(B, i), r0 + i * p],
    ],
    from(B, i),
  ];
  lanes = [
    route(
      1,
      from(A, 0),
      [...lead(0), [right(0), y3, rs], [one, y3, rs], [one, rows[3], rs], [two, rows[3], rs], [two, tail(B, 0), r0]],
      from(B, 0),
      true,
    ),
    route(2, ...first(1), true),
    route(3, ...first(2), true),
    route(4, ...first(3), true),
    route(2, ...row(0)),
    route(3, ...row(1)),
    route(4, ...row(2)),
    route(2, ...last(1)),
    route(3, ...last(2)),
    route(4, ...last(3)),
  ];
  lanes.slice(0, 4).forEach((L) => (L.start = L.K[0][0]));
  /* Nothing joins a lane before that lane is there. */
  const at = (L, y, x) => {
    const q = L.parts.find((q) => q.down && !q.r && Math.abs(q.x - x) < 1 && q.y <= y + 1 && q.y1 >= y - 1);
    return q ? q.s + y - q.y : L.len;
  };
  const joins = (i, k) => {
      const L = lanes[i],
        e = L.parts.at(-1);
      L.to = [lanes[k], at(lanes[k], e.y1, e.x1), L.len - (Math.PI * p) / 2];
    },
    leaves = (i, k) => {
      const f = lanes[i].parts[0];
      lanes[i].of = [lanes[k], at(lanes[k], f.y, f.x)];
    };
  joins(1, 0);
  joins(2, 1);
  joins(3, 2);
  joins(6, 0);
  joins(5, 6);
  joins(4, 5);
  for (const i of [4, 5, 6, 7]) leaves(i, 0);
  leaves(8, 7);
  leaves(9, 8);
  const exit = Math.round(hb.bottom + scrollY);
  lanes[0].exit = at(lanes[0], exit, right(0));
  const height = Math.round(place($('.end')).b);
  G = {
    vw,
    vh: innerHeight,
    tops: all('section').map((e) => place(e).t),
    height,
    max: height - innerHeight,
    server: place($('#server')).b,
    eye: [A.x + 384 * A.k, A.y + 320 * A.k],
    hero: place($('.hero')).b,
    A,
    B,
  };

  /* Messages hang on their lane, like in the app: a stop on the lane and a thin line to the message. */
  const merged = !$('#pile').classList.contains('open'),
    dot = Math.max(2.5, w * 0.27),
    car = Math.min(13, p - w / 2);
  stops = all('[data-lane]')
    .filter((e) => !e.closest('#pile') || (e.id === 'card') === merged)
    .map((el) => {
      const L = lanes[el.dataset.lane - 1],
        inner = el.querySelector(':scope>.b,:scope>.mail') || el,
        b = place(inner),
        y = Math.round(b.t + Math.min(b.h / 2, 26)),
        part = L.parts.find((q) => q.down && q.q && q.y <= y && q.y1 >= y);
      if (!part) return null;
      const x = part.x;
      inner.style.transformOrigin = (b.l > x ? '0' : '100%') + ' 50%';
      return {
        el,
        inner,
        L,
        x,
        y,
        s: part.s + y - part.y,
        q: part.q[0] + ((part.q[1] - part.q[0]) * (y - part.y)) / part.len,
        to: b.l > x ? b.l : b.r,
        sign: el.dataset.sign,
      };
    })
    .filter(Boolean);
  const cast = (f, n) =>
    `<clipPath id="cast${n}"><use href="#torso" transform="translate(${f.x + 17 * f.k} ${f.y + 2 * f.k}) scale(${f.k})"/></clipPath><path class="cast" clip-path="url(#cast${n})" stroke="var(--scene-ink)" stroke-opacity=".26" stroke-width="${w}" d="${[0, 1, 2, 3].map((i) => `M${f.x + 560 * f.k} ${tail(f, i)}h${130 * f.k}`).join('')}"/>`;
  svg.setAttribute('height', height);
  svg.innerHTML =
    stops.map((q) => `<path class="tie c${q.L.c} off" d="M${q.x} ${q.y}H${q.to}"/>`).join('') +
    [...lanes.keys()]
      .reverse()
      .map((i) => `<path class="l c${lanes[i].c}" d="${lanes[i].d}" stroke-dasharray="${lanes[i].len} ${lanes[i].len + 99}"/>`)
      .join('') +
    cast(A, 1) +
    cast(B, 2) +
    stops.map((q) => `<circle class="stop off" cx="${q.x}" cy="${q.y}" r="${dot}"/>`).join('') +
    stops
      .map((q) =>
        q.sign
          ? `<g class="car" style="--n:var(--lane-${q.L.c})" opacity="0"><circle r="${car}"/><use href="#i-${q.sign}" x="${-car * 0.72}" y="${-car * 0.72}" width="${car * 1.44}" height="${car * 1.44}"/></g>`
          : '',
      )
      .join('');
  const P = [...svg.querySelectorAll('.l')].reverse();
  lanes.forEach((L, i) => {
    L.el = P[i];
    L.cur = -9;
  });
  const T = svg.querySelectorAll('.tie'),
    C = svg.querySelectorAll('.stop'),
    R = [...svg.querySelectorAll('.car')];
  stops.forEach((q, i) => {
    q.tie = T[i];
    q.dot = C[i];
    if (q.sign) q.car = R.shift();
  });
  G.cast = svg.querySelectorAll('.cast');
  update(performance.now());
}

/* One loop for everything that follows the page. It sleeps as soon as nothing moves. */
const hills = all('[data-depth]').map((el) => ({ el, k: +el.dataset.depth })),
  near = all('[data-near]').map((el) => ({ el, k: +el.dataset.near })),
  ends = all('[data-end]').map((el) => ({ el, k: +el.dataset.end })),
  orbs = $('#orbs'),
  look = $('#fox1 .look'),
  sleeper = $('#fox2'),
  trail = $('.trail');
const OPEN = 1700;
let t0 = calm.matches || scrollY > innerHeight * 0.6 ? -1e9 : 0,
  asked = 0,
  eye = [0, 0],
  aim = [0, 0];
const inOut = (t) => (t < 0.5 ? 4 * t * t * t : 1 - (2 - 2 * t) ** 3 / 2),
  out = (t) => 1 - (1 - t) ** 4;
const move = (el, y) => {
  y = Math.round(y * 10) / 10;
  if (el._y !== y) {
    el._y = y;
    el.style.transform = y ? `translate3d(0,${y}px,0)` : '';
  }
};
function update(now) {
  if (!t0) t0 = now;
  const y = scrollY,
    t = clamp((now - t0) / OPEN, 0, 1),
    opening = t < 1,
    still = calm.matches,
    rest = G.max - y,
    line = y + G.vh * (0.78 + 0.22 * clamp(1 - rest / (G.vh * 0.6), 0, 1) + 0.26 * clamp(1 - y / (G.vh * 0.6), 0, 1));
  H = still ? 1e9 : line;
  [0, 1, 2, 3, 6, 5, 4, 7, 8, 9].forEach((i) => {
    const L = lanes[i];
    let s = still ? L.len : Math.max(headAt(L, H), L.start ?? -1);
    if (opening && i < 4) s *= inOut(clamp((now - t0 - i * 40) / (OPEN - 120), 0, 1));
    if (!still && L.of) s = Math.min(s, (L.of[0].cur - L.of[1]) * 3);
    if (!still && L.to && !opening) s = Math.min(s, Math.max(L.start ?? 0, L.to[2] + (L.to[0].cur - L.to[1]) * 0.7));
    s = Math.round(s * 2) / 2;
    if (s === L.cur) return;
    L.el.style.visibility = s > 0 ? 'visible' : 'hidden';
    L.el.style.strokeDashoffset = L.len - s;
    L.cur = s;
  });
  for (const q of stops) {
    const on = q.L.cur >= q.s;
    if (q.on !== on || q.held !== q.el.held) {
      if (on && q.on === false && !opening && !q.el.held)
        play(q.inner, [{ transform: 'scale(.965)' }, { transform: 'none' }], POP);
      q.on = on;
      q.held = q.el.held;
      const off = !on || !!q.held;
      q.dot.classList.toggle('off', off);
      q.tie.classList.toggle('off', off);
    }
    if (q.car) {
      const d = q.q - H,
        show = d > 0 && d < 230 && !opening && !still ? clamp((230 - d) / 40, 0, 1) * clamp(y / 80, 0, 1) : 0;
      if (show) {
        const [a, b] = pointAt(q.L, Math.min(q.s - d * 1.9, q.L.cur)),
          k = clamp(0.4 + d / 40, 0.4, 1);
        q.car.style.transform = `translate(${a.toFixed(1)}px,${b.toFixed(1)}px) scale(${k.toFixed(2)})`;
      }
      if (q.shown !== show) {
        q.shown = show;
        q.car.setAttribute('opacity', show);
      }
    }
  }
  if (y < G.hero || !G.set) {
    const e = still ? 1 : out(clamp((now - t0) / 1300, 0, 1)),
      d = still ? 0 : Math.min(y, G.hero);
    hills.forEach((h, i) => move(h.el, d * h.k + (1 - e) * (90 - i * 40)));
    move(orbs, d * 0.42);
  }
  if (!still) {
    near.forEach((h) => move(h.el, clamp((y + G.vh - G.server) * h.k, -50, 0)));
    ends.forEach((h) => move(h.el, clamp((y - G.max) * h.k, -320 * h.k, 0)));
  }
  G.set = 1;
  const home = lanes[0].cur >= lanes[0].len - 1 && lanes[9].cur >= lanes[9].len - 1;
  if (G.home !== home) {
    G.home = home;
    sleeper.classList.toggle('asleep', home);
    G.cast[1].style.opacity = home ? 1 : 0;
  }
  const out1 = lanes[0].cur >= lanes[0].exit;
  if (G.out !== out1) {
    G.out = out1;
    trail.classList.toggle('on', out1);
  }
  G.cast[0].style.opacity = lanes[3].cur > 140 * G.A.k ? 1 : 0;
  let gaze = false;
  for (const i of [0, 1]) {
    const d = aim[i] - eye[i];
    if (Math.abs(d) > 0.05) {
      eye[i] += d * 0.14;
      gaze = true;
    }
  }
  if (gaze) look.style.transform = `translate(${eye[0].toFixed(2)}px,${eye[1].toFixed(2)}px)`;
  if (opening || gaze) wake();
}
export const wake = () => {
  if (!asked)
    asked = requestAnimationFrame((t) => {
      asked = 0;
      update(t);
    });
};
/** The eyes of the fox follow this. */
export const aimAt = (x, y) => {
  aim = [x, y];
  wake();
};

/** Draws the lanes and keeps them in step with the page. */
export function start() {
  addEventListener('scroll', wake, { passive: true });
  new ResizeObserver(() => {
    if (
      G.vw !== root.clientWidth ||
      G.vh !== innerHeight ||
      G.height !== Math.round(place($('.end')).b) ||
      G.talk !== $('#msgs').offsetHeight
    ) {
      G.talk = $('#msgs').offsetHeight;
      const k = G.talk;
      build();
      G.talk = k;
    }
  }).observe(document.body);
  new ResizeObserver(() => {
    if (G.talk !== $('#msgs').offsetHeight) {
      const k = $('#msgs').offsetHeight;
      build();
      G.talk = k;
    }
  }).observe($('#msgs'));
  addEventListener('resize', () => {
    build();
  });
  calm.addEventListener('change', () => {
    build();
  });
  build();
}
