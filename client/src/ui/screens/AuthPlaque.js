/**
 * The sign-in / register logo: a cream plaque with the vector lettering,
 * the two hand-drawn jokers and (sign-in) a one-liner. All of it is sized
 * from the plaque's width (styles/screens.css), so it scales as a whole.
 */
import { el } from '../kit/index.js';
import { WEIGHT } from '../tokens.js';
import { fitSplash } from './splashFit.js';
// hashed by the build, so a new drawing is never held back by a cached one
import lettersUrl from '../../../assets/logo-letters.svg?url';
import jokersUrl from '../../../assets/logo-jokers.png?url';

/** The plaque's printed face (screens.css `.auth-splash`, `.auth-plaque__suit`). */
export const PLAQUE_FONT = 'Georgia, "Times New Roman", serif';

// U+FE0E: text, never emoji
const SUITS = [['♠︎', 'tl'], ['♥︎', 'tr'], ['♦︎', 'bl'], ['♣︎', 'br']];

/**
 * A phrase's width in ems, as the splash draws it. Measured at about the
 * smallest size it is drawn at (fonts may space small text wider), so one
 * fit holds at every plaque width.
 */
export function measureEms(text) {
  const size = 10;
  const ctx = globalThis.CanvasRenderingContext2D ? document.createElement('canvas').getContext('2d') : null;
  if (!ctx) return text.length * 0.55;
  ctx.font = `italic ${WEIGHT.bold} ${size}px ${PLAQUE_FONT}`;
  return ctx.measureText(text).width / size;
}

function splashLine(phrase) {
  const splash = el('span', { className: 'auth-splash', attrs: { 'aria-hidden': 'true' }, text: phrase });
  const { scale, dx, dy } = fitSplash(measureEms(phrase));
  splash.style.setProperty('--splash-scale', String(scale));
  splash.style.setProperty('--splash-dx', String(dx));
  splash.style.setProperty('--splash-dy', String(dy));
  return splash;
}

/**
 * @param {Object} [o]
 * @param {string|null} [o.phrase] - the one-liner (none on register)
 */
export function createAuthPlaque({ phrase = null } = {}) {
  const art = el('div', {
    className: 'auth-plaque__art',
    children: [
      el('img', { className: 'auth-plaque__jokers', attrs: { src: jokersUrl, alt: '', draggable: 'false' } }),
      el('img', { className: 'auth-plaque__letters', attrs: { src: lettersUrl, alt: '', draggable: 'false' } }),
    ],
  });
  const card = el('div', {
    className: 'auth-plaque__card',
    attrs: { role: 'img', 'aria-label': 'BAB Online' },
    children: [
      ...SUITS.map(([suit, corner]) => el('span', {
        className: `auth-plaque__suit auth-plaque__suit--${corner}`, attrs: { 'aria-hidden': 'true' }, text: suit,
      })),
      art,
      phrase ? splashLine(phrase) : null,
    ],
  });
  return el('div', { className: 'auth-plaque', children: [card] });
}
