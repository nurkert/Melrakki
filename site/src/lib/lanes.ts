// SPDX-License-Identifier: AGPL-3.0-or-later
// Lanes as plain boxes with round corners, for pages and visitors without script.
// A box draws one, two or three of its sides. Distances are CSS lengths; --p is the distance
// of two lanes, --w their width, --rr the radius of the inner bend, --wl the page margin.
type Side = 'left' | 'top' | 'right' | 'bottom';
type Corner = 'top-left' | 'top-right' | 'bottom-left' | 'bottom-right';
type Edge = Side | 'width' | 'height';

export interface Lane { lane: number; style: string }

const p = (n: number) => `${n}*var(--p)`;
const bend = (n = 0) => `calc(var(--rr) + ${p(n)})`;
const small = 'calc(var(--p) + var(--w)/2)';
const step = '(var(--p)*1.7 + 14px)';

function box(lane: number, place: Partial<Record<Edge, string>>, sides: Side[], corners: Partial<Record<Corner, string>> = {}): Lane {
  const style = [
    ...Object.entries(place).map(([k, v]) => `${k}:${/^[\d.]+(px|%)?$/.test(v) ? v : `calc(${v})`}`),
    ...sides.map((side) => `border-${side}-width:var(--w)`),
    ...Object.entries(corners).map(([k, v]) => `border-${k}-radius:${v}`),
  ];
  return { lane, style: style.join(';') };
}

const four = [0, 1, 2, 3];
const L = (i: number) => `var(--wl) + ${p(3 - i)}`;
const R = (i: number) => `var(--wl) + ${p(i)}`;

export const home = {
  run: () => four.map((i) =>
    box(i + 1, { left: p(3 - i), right: p(3 - i), top: `50% + ${p(1.5 - i)} - var(--w)/2`, bottom: '0' }, ['left', 'top', 'right'],
      { 'top-left': bend(i), 'top-right': bend(i) })),
  fox: () => four.flatMap((i) => [
    box(i + 1, { left: p(3 - i), top: '0', bottom: '0' }, ['left']),
    box(i + 1, { left: 'var(--tl)', right: p(3 - i), top: '0', bottom: `var(--tb) + ${p(1.5 - i)} - var(--w)/2` }, ['right', 'bottom'],
      { 'bottom-right': bend(i) }),
  ]),
  chat: () => four.map((i) => box(i + 1, { left: L(i), top: '0', bottom: '0' }, ['left'])),
  swing: () => four.flatMap((i) => [
    box(i + 1, { left: L(i), right: '50%', top: '0', bottom: `50% + ${p(1.5 - i)} - var(--w)/2` }, ['left', 'bottom'], { 'bottom-left': bend(i) }),
    box(i + 1, { left: '50%', right: R(i), top: `50% + ${p(i - 1.5)} - var(--w)/2`, bottom: '0' }, ['top', 'right'], { 'top-right': bend(3 - i) }),
  ]),
  order: () => four.map((i) => box(i + 1, { right: R(i), top: 'var(--swing)', bottom: '0' }, ['right'])),
  server: () => [
    ...[3, 2, 1].map((i) =>
      box(i + 1, { right: R(i - 1), width: 'var(--p) + var(--w)', top: '0', height: `${3 - i}*var(--ms) + var(--sp) + 12px + var(--p) + var(--w)/2` },
        ['left', 'bottom'], { 'bottom-left': small })),
    box(1, { right: R(0), top: '0', bottom: '0' }, ['right']),
  ],
  swingBack: () => [
    box(1, { left: '50%', right: R(0), top: '0', bottom: '50% - var(--w)/2' }, ['right', 'bottom'], { 'bottom-right': bend() }),
    box(1, { left: 'var(--wl)', right: '50%', top: '50% - var(--w)/2', bottom: '0' }, ['left', 'top'], { 'top-left': bend() }),
  ],
  security: () => [box(1, { left: 'var(--wl)', top: 'var(--swing1)', bottom: '0' }, ['left'])],
  systems: () => [box(1, { left: 'var(--wl)', top: '0', height: '100% - var(--under)' }, ['left'])],
  /** Row j of the systems: the lanes of the rows above pass by, its own leaves the main lane. */
  row: (j: number) => {
    const lanes = [2, 3, 4, 1];
    return [
      ...lanes.slice(0, j).map((lane, m) => box(lane, { right: p(m), top: m === j - 1 ? 'var(--rr)' : '0', bottom: '0' }, ['right'])),
      box(lanes[j], { left: '0px - var(--one)', right: `${p(j)} + 59px`, bottom: '0px - var(--w)/2', height: 'var(--rr) + var(--w)' }, ['left', 'bottom'],
        { 'bottom-left': bend() }),
      box(lanes[j], { right: p(j), width: '60px', top: '100% - var(--w)/2', height: 'var(--rr) + var(--w)' }, ['top', 'right'], { 'top-right': bend() }),
    ];
  },
  join: () => [
    ...[0, 1, 2].map((m) =>
      box(m + 2, { right: p(m), top: '0', width: 'var(--p) + var(--w)', height: `${m}*${step} + var(--p) + 40px` }, ['right', 'bottom'], { 'bottom-right': small })),
    box(1, { right: p(3), top: 'var(--rr)', bottom: '-40px' }, ['right']),
  ],
  source: () => [box(1, { right: R(3), top: '0', bottom: '0' }, ['right'])],
  ending: () => [
    ...[3, 2, 1].flatMap((i) => [
      box(i + 1, { right: R(3 - i), width: 'var(--p) + var(--w)', top: `${i - 1}*${step} + 20px - var(--w)/2`, bottom: '35%' }, ['top', 'right'],
        { 'top-right': small }),
      box(i + 1, { left: 'var(--tl2)', right: R(3 - i), top: '40%', bottom: `var(--tb2) + ${p(1.5 - i)} - var(--w)/2` }, ['right', 'bottom'],
        { 'bottom-right': bend(i) }),
    ]),
    box(1, { left: 'var(--tl2)', right: R(3), top: '0', bottom: `var(--tb2) + ${p(1.5)} - var(--w)/2` }, ['right', 'bottom'], { 'bottom-right': bend() }),
  ],
};

/** The pages beside the home page. */
export const leaf = {
  /** In from the right edge, under the title and down the left margin. Not through the header: its text sits there. */
  lead: () => four.map((i) =>
    box(i + 1, { left: L(i), right: '0', top: `100% - var(--lead)/2 + ${p(1.5 - i)} - var(--w)/2`, bottom: '0' }, ['left', 'top'],
      { 'top-left': bend(i) })),
  /** All four stay apart beside the text. */
  apart: () => four.map((i) => box(i + 1, { left: L(i), top: '0', bottom: '0' }, ['left'])),
  /** The outer lanes join the inner one, one after the other. */
  merge: () => [
    ...[3, 2, 1].map((i) =>
      box(i + 1, { left: L(i), width: 'var(--p) + var(--w)', top: '0', height: `${4 - i}*var(--ms)` }, ['left', 'bottom'], { 'bottom-left': small })),
    box(1, { left: L(0), top: '0', bottom: '0' }, ['left']),
  ],
  /** One lane becomes the path to the front door. */
  door: () => [
    box(1, { left: L(0), right: '100% - var(--door) + var(--rr) - 1px', top: '0', bottom: 'var(--path)' }, ['left', 'bottom'], { 'bottom-left': bend() }),
    box(1, { left: 'var(--door) - var(--rr)', width: 'var(--rr) + var(--w)/2', bottom: 'var(--path)', height: 'var(--walk)' }, ['right', 'bottom'],
      { 'bottom-right': 'var(--rr)' }),
  ],
  /** All four end in the tail of the fox. */
  tail: () => four.map((i) =>
    box(i + 1, { left: L(i), right: 'var(--tail)', top: '0', bottom: `var(--tb3) + ${p(1.5 - i)} - var(--w)/2` }, ['left', 'bottom'],
      { 'bottom-left': bend(i) })),
  /** All four stop in the snow, short of the fox. */
  stop: () => four.map((i) =>
    box(i + 1, { left: L(i), right: short(i), top: '0', bottom: `var(--tb3) + ${p(1.5 - i)} - var(--w)/2` }, ['left', 'bottom'], { 'bottom-left': bend(i) })),
};

const short = (i: number) => `var(--tail) + .17*var(--fox3) + ${[0.8, 2.8, 1.8, 3.8][i]}*var(--gap)`;

/** The white stops at which lanes end: in the door, or in the snow. */
export const ends = {
  door: (): Lane[] => [{ lane: 1, style: 'left:var(--door);bottom:calc(var(--path) + var(--walk));translate:-50% 50%' }],
  stop: (): Lane[] => four.map((i) => ({ lane: i + 1, style: `right:calc(${short(i)});bottom:calc(var(--tb3) + ${p(1.5 - i)});translate:50% 50%` })),
};
