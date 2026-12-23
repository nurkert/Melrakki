// SPDX-License-Identifier: AGPL-3.0-or-later
// Geometry. A route is a list of corners; lanes run straight between them and turn with quarter circles.
import { clamp } from './dom.js';

export function route(c, start, corners, end, lead) {
  let [x, y] = start,
    s = 0;
  const parts = [],
    list = [...corners, [...end, 0]];
  list.forEach(([vx, vy, r], i) => {
    const dx = Math.sign(vx - x),
      dy = Math.abs(vx - x) > 0.5 ? 0 : Math.sign(vy - y),
      ux = dy ? 0 : dx,
      ax = vx - ux * r,
      ay = vy - dy * r,
      len = Math.abs(ax - x) + Math.abs(ay - y);
    if (len > 0.01) {
      parts.push({ s, len, x, y, x1: ax, y1: ay, down: dy > 0 });
      s += len;
    }
    x = ax;
    y = ay;
    if (r) {
      const n = list[i + 1],
        hx = dy ? Math.sign(n[0] - vx) : 0,
        hy = dy ? 0 : Math.sign(n[1] - vy),
        ex = vx + hx * r,
        ey = vy + hy * r;
      parts.push({ s, len: (Math.PI * r) / 2, x, y, x1: ex, y1: ey, r, sweep: ux * hy - dy * hx > 0 ? 1 : 0, vert: !!dy });
      s += (Math.PI * r) / 2;
      x = ex;
      y = ey;
    }
  });
  const L = {
    c,
    parts,
    len: s,
    cur: -1,
    d:
      `M${start[0]} ${start[1]}` +
      parts.map((p) => (p.r ? `A${p.r} ${p.r} 0 0 ${p.sweep} ${p.x1} ${p.y1}` : `L${p.x1} ${p.y1}`)).join(''),
  };
  /* When is a point reached? Going down, a lane keeps pace with the page. Across, it borrows a little way before and after. */
  const K = [],
    long = parts.map((p, i) => (p.down && !p.r && p.len > 40 ? i : -1)).filter((i) => i >= 0);
  const across = (a, b) => {
    let n = 0;
    for (let i = a; i < b; i++) n += parts[i].len;
    return n;
  };
  if (!long.length) K.push([0, start[1]], [s, Math.max(end[1], start[1] + 1)]);
  long.forEach((i, j) => {
    const p = parts[i],
      prev = j ? long[j - 1] + 1 : 0,
      next = long[j + 1] ?? parts.length,
      give = (n, h) => clamp(n * 0.34 - h, 0, Math.min(300, p.len * 0.4)),
      before = j ? give(across(prev, i) * 0.5, 0) : i && !lead ? give(across(prev, i), 0) : 0,
      after = i < parts.length - 1 && (j < long.length - 1 || across(i + 1, next) > 200) ? give(across(i + 1, next) * 0.5, 0) : 0;
    if (!j && i && !lead) K.push([0, start[1]]);
    K.push([p.s, p.y + before], [p.s + p.len, p.y1 - after]);
    p.q = [p.y + before, p.y1 - after];
    if (j === long.length - 1 && i < parts.length - 1) K.push([s, Math.max(end[1], p.y1 - after + 1)]);
  });
  L.K = K;
  return L;
}
export const headAt = (L, q) => {
  const K = L.K;
  if (q <= K[0][1]) return q < K[0][1] ? -1 : K[0][0];
  for (let i = 1; i < K.length; i++)
    if (q <= K[i][1]) {
      const a = K[i - 1],
        b = K[i];
      return a[0] + ((b[0] - a[0]) * (q - a[1])) / (b[1] - a[1] || 1);
    }
  return L.len;
};
export const pointAt = (L, s) => {
  s = clamp(s, 0, L.len);
  const p = L.parts.find((p) => s <= p.s + p.len) || L.parts.at(-1),
    t = (s - p.s) / p.len;
  if (!p.r) return [p.x + (p.x1 - p.x) * t, p.y + (p.y1 - p.y) * t];
  const a = (t * Math.PI) / 2,
    k = Math.sin(a),
    m = 1 - Math.cos(a);
  return p.vert ? [p.x + (p.x1 - p.x) * m, p.y + (p.y1 - p.y) * k] : [p.x + (p.x1 - p.x) * k, p.y + (p.y1 - p.y) * m];
};
