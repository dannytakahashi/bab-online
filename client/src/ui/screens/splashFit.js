/**
 * Where the sign-in plaque's one-liner goes and how big it is. Pure: the
 * plaque is 100 units wide (the units screens.css draws it in, cqw).
 *
 * The line reads up at 15 degrees, centred on ANCHOR. A long one shrinks and
 * moves left (a little up or down), so its box stays inside the inner
 * rule and off ONLINE EDITION and the jokers' lower tip.
 */

/** The logo frame (723 x 337) in the plaque: 80 wide, centred. */
export const FRAME = Object.freeze({ x: 10, y: 5.5, w: 80, h: (80 * 337) / 723 });
export const PLAQUE_HEIGHT = FRAME.y + 0.95 * FRAME.h + 7.5;

export const SPLASH_ANGLE = -15;
/** Font size at scale 1. */
export const SPLASH_FONT = 0.058 * FRAME.w;
/** The text box's height in ems: ascenders to descenders. */
const LINE = 0.95;
/** A floor for an odd system font; the longest phrase stays at about 0.62. */
export const SPLASH_MIN_SCALE = 0.55;
export const ANCHOR = Object.freeze({ x: FRAME.x + 0.8 * FRAME.w, y: FRAME.y + 0.86 * FRAME.h });

/** Inside the inner rule (its 12 px inset and line at 440, and some air). */
const INSET = 3.3;
/** [left, top, right, bottom] */
export const INNER = Object.freeze([INSET, INSET, 100 - INSET, PLAQUE_HEIGHT - INSET]);
export const ONLINE_EDITION = Object.freeze([27.4, 30.8, 65.8, 36.9]);
export const JOKER_TIP = Object.freeze([72, 30, 74.2, 33.9]);

const MAX_LEFT = 8;
const MAX_UP_DOWN = 1.5;

/** The rotated text box's corners; `w` x `h` around (cx, cy). */
export function splashCorners(cx, cy, w, h) {
  const a = (SPLASH_ANGLE * Math.PI) / 180;
  const [c, s] = [Math.cos(a), Math.sin(a)];
  return [[-1, -1], [1, -1], [1, 1], [-1, 1]].map(([i, j]) => {
    const [x, y] = [(i * w) / 2, (j * h) / 2];
    return [cx + x * c - y * s, cy + x * s + y * c];
  });
}

const inside = (corners, [l, t, r, b]) => corners.every(([x, y]) => x >= l && x <= r && y >= t && y <= b);

/** Separating axes: the rotated box against an upright one. */
export function overlaps(corners, [l, t, r, b]) {
  const box = [[l, t], [r, t], [r, b], [l, b]];
  const a = (SPLASH_ANGLE * Math.PI) / 180;
  const axes = [[1, 0], [0, 1], [Math.cos(a), Math.sin(a)], [-Math.sin(a), Math.cos(a)]];
  return axes.every(([ax, ay]) => {
    const span = (pts) => {
      const d = pts.map(([x, y]) => x * ax + y * ay);
      return [Math.min(...d), Math.max(...d)];
    };
    const [a0, a1] = span(corners);
    const [b0, b1] = span(box);
    return a0 < b1 && b0 < a1;
  });
}

/** Does the line fit at this scale, moved by (dx, dy)? */
export function splashFits(emWidth, { scale, dx, dy }) {
  const font = SPLASH_FONT * scale;
  const corners = splashCorners(ANCHOR.x + dx, ANCHOR.y + dy, emWidth * font, LINE * font);
  return inside(corners, INNER) && !overlaps(corners, ONLINE_EDITION) && !overlaps(corners, JOKER_TIP);
}

/**
 * The biggest scale that fits, then the smallest move.
 * @param {number} emWidth - the phrase's width in ems (font size 1)
 * @returns {{scale: number, dx: number, dy: number}}
 */
export function fitSplash(emWidth) {
  for (let s = 100; s >= SPLASH_MIN_SCALE * 100; s -= 1) {
    let best = null;
    for (let x = 0; x <= MAX_LEFT * 4; x += 1) {
      for (let y = -MAX_UP_DOWN * 4; y <= MAX_UP_DOWN * 4; y += 1) {
        const at = { scale: s / 100, dx: x ? -x / 4 : 0, dy: y / 4 };
        const move = x + Math.abs(y);
        if ((!best || move < best.move) && splashFits(emWidth, at)) best = { at, move };
      }
    }
    if (best) return best.at;
  }
  return { scale: SPLASH_MIN_SCALE, dx: -MAX_LEFT / 2, dy: 0 };
}
