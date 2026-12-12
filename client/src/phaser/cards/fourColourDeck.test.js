/**
 * The four-colour deck on the web (owner 2026-12, as iOS since 1.2.3 (23)
 * and Android: older players mix up spades and clubs): spades black, hearts
 * red, diamonds blue, clubs green, always on, no setting. The web's
 * counterpart of iOS CardArtTests.testFourColourDeck.
 *
 *   - the card faces (cardFaces.js CARD_INK, iOS Theme.CardInk.ink): every
 *     face the atlas, the draw slots and Cut for a buck paint (all through
 *     drawCard) is drawn in its suit's ink and in no other suit's;
 *   - suit marks on the dark UI (kit.css --suit-*, iOS Theme.suitOnDark):
 *     the main room's empty state, the scorecard's trump and Game History's
 *     cards use them, never a two-colour red / text rule.
 */
import { describe, it, expect } from 'vitest';
import { cardFontContext } from '../../testing/cardFontContext.js';
import { readClientFile } from '../../testing/files.js';
import { ALL_CARDS, CARD_INK, drawCard } from './cardFaces.js';
import { COLOR } from '../../ui/tokens.js';

const C = COLOR.card;
const SUITS = ['spades', 'hearts', 'diamonds', 'clubs'];
const INKS = [C.black, C.red, C.blue, C.green];

/** Every fill and text the face draws in one of the four suit inks. */
function suitInks(card) {
  const ctx = cardFontContext({ cardFont: true });
  drawCard(ctx, card);
  return ctx.calls.filter((c) => (c.op === 'fill' || c.op === 'fillText') && INKS.includes(c.fillStyle));
}

describe('the four-colour deck: the card faces', () => {
  it('spades black, hearts red, diamonds blue, clubs green (tokens card.*), four distinct inks', () => {
    expect(CARD_INK).toEqual({ spades: C.black, hearts: C.red, diamonds: C.blue, clubs: C.green });
    expect(Object.isFrozen(CARD_INK)).toBe(true);
    expect(new Set(Object.values(CARD_INK).map((v) => v.toLowerCase())).size).toBe(4);
  });

  it('every standard face draws its index (rank + suit) and pip in its suit\'s ink, and nothing in another suit\'s', () => {
    for (const card of ALL_CARDS.filter((c) => c.suit !== 'joker')) {
      const label = `${card.rank} of ${card.suit}`;
      const inked = suitInks(card);
      const own = CARD_INK[card.suit];
      // the corner suit and the centre pip, the rank (the 10: two pieces)
      expect(inked.filter((c) => c.op === 'fill'), label).toHaveLength(2);
      expect(inked.filter((c) => c.op === 'fillText').length, label).toBeGreaterThanOrEqual(1);
      expect(inked.every((c) => c.fillStyle === own), label).toBe(true);
    }
  });

  it('spades and clubs never share an ink; nor do hearts and diamonds', () => {
    const inkOf = (suit) => new Set(suitInks({ suit, rank: 'A' }).map((c) => c.fillStyle));
    expect([...inkOf('spades')]).toEqual([C.black]);
    expect([...inkOf('clubs')]).toEqual([C.green]);
    expect([...inkOf('hearts')]).toEqual([C.red]);
    expect([...inkOf('diamonds')]).toEqual([C.blue]);
  });

  it('the jokers are unchanged: HI in card red, LO in card black, no blue or green', () => {
    expect(suitInks({ suit: 'joker', rank: 'HI' }).filter((c) => c.op === 'fillText').map((c) => c.fillStyle)).toEqual([C.red]);
    expect(suitInks({ suit: 'joker', rank: 'LO' }).filter((c) => c.op === 'fillText').map((c) => c.fillStyle)).toEqual([C.black]);
    for (const rank of ['HI', 'LO']) {
      expect(suitInks({ suit: 'joker', rank }).some((c) => c.fillStyle === C.blue || c.fillStyle === C.green)).toBe(false);
    }
  });
});

/** The declarations of `selector` (exact, as written) in a stylesheet. */
function rule(css, selector) {
  const at = css.indexOf(`${selector} {`);
  if (at < 0) return null;
  return css.slice(at + selector.length + 2, css.indexOf('}', at)).trim();
}

describe('the four-colour deck: suit marks on the dark UI', () => {
  it('kit.css: --suit-* are the lighter inks on dark, as iOS Theme.suitOnDark (tokens only)', () => {
    const css = readClientFile('styles/kit.css');
    const root = rule(css, ':root');
    expect(root).toContain('--suit-spades: var(--text-primary);');
    expect(root).toContain('--suit-hearts: var(--danger-text);');
    expect(root).toContain('--suit-diamonds: var(--card-blue-on-dark);');
    expect(root).toContain('--suit-clubs: var(--card-green-on-dark);');
  });

  const PLACES = [
    ['styles/screens.css', '.room-list__suits'],
    ['styles/screens.css', '.history-card'],
    ['styles/table.css', '.scorecard__suit'],
  ];
  for (const [file, base] of PLACES) {
    it(`${file}: ${base} draws each suit in its own --suit-* ink`, () => {
      const css = readClientFile(file);
      const sel = (suit) => (base === '.room-list__suits' ? `${base} .is-${suit}` : `${base}.is-${suit}`);
      for (const suit of SUITS) expect(rule(css, sel(suit)), `${base} ${suit}`).toBe(`color: var(--suit-${suit});`);
      // no two-colour rule left
      expect(css).not.toMatch(new RegExp(`\\${base}[^{]*\\.is-red\\b`));
    });
  }

  it('the scorecard\'s HI joker trump stays red', () => {
    expect(rule(readClientFile('styles/table.css'), '.scorecard__suit.is-joker.is-hi')).toBe('color: var(--suit-hearts);');
  });

  it('no web stylesheet colours diamonds or clubs with another role\'s colour (team blue, the primary green)', () => {
    for (const file of ['styles/screens.css', 'styles/table.css', 'styles/cut.css', 'styles/kit.css']) {
      const css = readClientFile(file);
      for (const suit of ['diamonds', 'clubs']) {
        const re = new RegExp(`\\.is-${suit}\\s*\\{([^}]*)\\}`, 'g');
        for (const m of css.matchAll(re)) expect(m[1].trim(), `${file} ${suit}`).toBe(`color: var(--suit-${suit});`);
      }
    }
  });
});
