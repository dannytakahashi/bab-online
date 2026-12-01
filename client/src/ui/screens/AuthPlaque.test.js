/**
 * The sign-in / register logo plaque: what it says to assistive technology,
 * its phrases, its drawing and its size.
 */
import { describe, it, expect, vi, afterEach } from 'vitest';
import { existsSync } from 'node:fs';
import { resolve } from 'node:path';
import { createSignInScreen, SPLASH_PHRASES } from './SignIn.js';
import { createRegisterScreen } from './Register.js';
import { createAuthPlaque, measureEms, PLAQUE_FONT } from './AuthPlaque.js';
import { PLAQUE_HEIGHT, FRAME, ANCHOR, SPLASH_FONT } from './splashFit.js';
import { CLIENT_ROOT, readClientFile } from '../../testing/files.js';

const css = readClientFile('styles/screens.css');
const rule = (sel) => {
  const i = css.indexOf(`\n${sel} {`);
  expect(i, sel).toBeGreaterThan(-1);
  return css.slice(i, css.indexOf('}', i));
};

afterEach(() => {
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});

describe('the logo plaque', () => {
  it('is one picture named "BAB Online"; the suits, the drawing and the splash say nothing', () => {
    const card = createAuthPlaque({ phrase: 'heartless!' }).querySelector('[role="img"]');
    expect(card.getAttribute('aria-label')).toBe('BAB Online');
    for (const img of card.querySelectorAll('img')) expect(img.getAttribute('alt')).toBe('');
    const spans = [...card.querySelectorAll('span')];
    expect(spans).toHaveLength(5);
    for (const s of spans) expect(s.getAttribute('aria-hidden')).toBe('true');
    // text suits, never emoji; no tagline
    expect(card.textContent).toBe('♠︎♥︎♦︎♣︎heartless!');
  });

  it('sign-in shows one of the phrases, register none', () => {
    vi.spyOn(Math, 'random').mockReturnValue(0.999);
    const signIn = createSignInScreen({ onSignIn() {}, onCreateAccount() {} });
    expect(signIn.container.querySelector('.auth-splash').textContent).toBe('coulda bored!');
    const register = createRegisterScreen({ onRegister() {}, onBackToSignIn() {} });
    expect(register.container.querySelector('.auth-plaque [role="img"]')).not.toBeNull();
    expect(register.container.querySelector('.auth-splash')).toBeNull();
  });

  it('the phrases are the owner\'s list', () => {
    expect(SPLASH_PHRASES).toEqual([
      'he sends a boy!', 'i got my bid...', 'out of boolats!', 'heartless!', 'this one is mandatory.',
      'i bid on that one.', 'you need to get my one.', 'surely...', 'no guts, no glory!',
      'the locusts descend!', 'eat fast, kick ass!', "5...what's trump?", "this is a man's game!",
      'you should be dealing already!', "i did it frank's way, that bastard!", "alls we gotta do...",
      'coulda bored!',
    ]);
  });

  it('draws the vector lettering (two layers) and the hand-drawn jokers, not the old bitmap', () => {
    const svg = readClientFile('assets/logo-letters.svg');
    expect(svg).toContain('viewBox="0 0 466.72 282.78"');
    expect([...svg.matchAll(/fill="(#\w+)"/g)].map((m) => m[1])).toEqual(['#000000', '#a2192a']);
    expect(existsSync(resolve(CLIENT_ROOT, 'assets/logo-jokers.png'))).toBe(true);
    expect(existsSync(resolve(CLIENT_ROOT, 'assets/logo.png'))).toBe(false);
    const srcs = [...createAuthPlaque().querySelectorAll('img')].map((i) => i.getAttribute('src'));
    expect(srcs[0]).toContain('logo-jokers');
    expect(srcs[1]).toContain('logo-letters');
    // sized by the frame's height alone: a sharper cut-out needs no change
    expect(rule('.auth-plaque__jokers')).toMatch(/right: 0;\s*top: 0;\s*width: auto;\s*height: 100%/);
  });

  it('is as wide as the card, a third of a short window high at most, and scales as a whole', () => {
    // uncapped in a taller window: a few px less than the card looked misaligned
    expect(rule('.auth-plaque')).toMatch(/width: min\(440px, 100%\);/);
    const short = css.match(/@media \(max-height: 600px\) \{\s*\.auth-plaque \{([^}]*)\}/)[1];
    expect(short).toMatch(/width: min\(440px, 100%, 68\.8vh\);\s*width: min\(440px, 100%, 68\.8dvh\);/);
    expect((68.8 * PLAQUE_HEIGHT) / 100).toBeLessThanOrEqual(33.34);
    expect(rule('.auth-card')).toMatch(/width: 100%;\s*max-width: 440px/);
    expect(rule('.auth-plaque')).toContain('container-type: inline-size');
    // the stylesheet and splashFit.js agree on the geometry
    const num = (re, text) => Number(text.match(re)[1]);
    expect(num(/height: ([\d.]+)cqw/, rule('.auth-plaque__card'))).toBeCloseTo(PLAQUE_HEIGHT, 1);
    const art = rule('.auth-plaque__art');
    expect(num(/left: ([\d.]+)cqw/, art)).toBe(FRAME.x);
    expect(num(/top: ([\d.]+)cqw/, art)).toBe(FRAME.y);
    expect(num(/width: ([\d.]+)cqw/, art)).toBe(FRAME.w);
    const splash = rule('.auth-splash');
    expect(num(/left: calc\(([\d.]+)cqw/, splash)).toBeCloseTo(ANCHOR.x, 2);
    expect(num(/top: calc\(([\d.]+)cqw/, splash)).toBeCloseTo(ANCHOR.y, 2);
    expect(num(/font-size: calc\(([\d.]+)cqw/, splash)).toBeCloseTo(SPLASH_FONT, 2);
  });

  it('a window shorter than the form scrolls from its top: auto margins, not justify-content', () => {
    expect(rule('.auth-screen')).not.toContain('justify-content');
    expect(rule('.auth-screen')).toContain('overflow-y: auto');
    expect(rule('.auth-plaque')).toMatch(/margin: auto 0 /);
    expect(rule('.auth-card')).toContain('margin-bottom: auto');
  });

  it('measures the phrase in the font it is drawn in, and guesses without a canvas', () => {
    vi.stubGlobal('CanvasRenderingContext2D', class {});
    const ctx = { measureText: vi.fn(() => ({ width: 73 })) };
    const spy = vi.spyOn(HTMLCanvasElement.prototype, 'getContext').mockReturnValue(ctx);
    expect(measureEms('out of boolats!')).toBe(7.3);
    expect(ctx.font).toBe(`italic 700 10px ${PLAQUE_FONT}`);
    expect(rule('.auth-splash')).toContain(`font-family: ${PLAQUE_FONT};`);
    spy.mockReturnValue(null);
    expect(measureEms('heartless!')).toBeCloseTo(5.5, 5);
  });
});
