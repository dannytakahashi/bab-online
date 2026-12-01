import { describe, it, expect } from 'vitest';
import {
  fitSplash, splashFits, splashCorners, overlaps, SPLASH_MIN_SCALE, SPLASH_FONT,
  ANCHOR, INNER, ONLINE_EDITION, JOKER_TIP, PLAQUE_HEIGHT,
} from './splashFit.js';

const cornersOf = (ems, { scale, dx, dy }) => splashCorners(ANCHOR.x + dx, ANCHOR.y + dy, ems * SPLASH_FONT * scale, 0.95 * SPLASH_FONT * scale);

describe('fitSplash', () => {
  it('a short phrase is full size at its place', () => {
    for (const ems of [0, 3, 4.5]) expect(fitSplash(ems)).toEqual({ scale: 1, dx: 0, dy: 0 });
  });

  it('every width the phrases reach (16.4 ems, and 10% for a wider system font) stays inside the inner rule, off ONLINE EDITION and the jokers', () => {
    for (let ems = 1; ems <= 18; ems += 0.1) {
      const at = fitSplash(ems);
      expect(splashFits(ems, at), `${ems} ems`).toBe(true);
      expect(at.scale).toBeGreaterThanOrEqual(0.61);
      expect(at.scale).toBeLessThanOrEqual(1);
      const pts = cornersOf(ems, at);
      for (const [x, y] of pts) {
        expect(x).toBeGreaterThanOrEqual(INNER[0]);
        expect(x).toBeLessThanOrEqual(INNER[2]);
        expect(y).toBeLessThanOrEqual(INNER[3]);
        expect(y).toBeLessThan(PLAQUE_HEIGHT);
      }
      expect(overlaps(pts, ONLINE_EDITION)).toBe(false);
      expect(overlaps(pts, JOKER_TIP)).toBe(false);
    }
  });

  it('a longer phrase never gets bigger, and only moves left', () => {
    let last = 1;
    for (let ems = 1; ems <= 18; ems += 0.1) {
      const { scale, dx } = fitSplash(ems);
      expect(scale).toBeLessThanOrEqual(last);
      expect(dx).toBeLessThanOrEqual(0);
      last = scale;
    }
  });

  it('a phrase too long even at the smallest size still gets a finite place', () => {
    const at = fitSplash(60);
    expect(at.scale).toBe(SPLASH_MIN_SCALE);
    expect(Number.isFinite(at.dx) && Number.isFinite(at.dy)).toBe(true);
  });
});

describe('overlaps', () => {
  it('follows the turned box, not its upright bounds', () => {
    const pts = splashCorners(50, 50, 40, 4);
    expect(overlaps(pts, [49, 49, 51, 51])).toBe(true);
    // up-left of a line that reads up to the right: inside the bounds, off the box
    expect(overlaps(pts, [32, 45, 34, 47])).toBe(false);
  });
});
