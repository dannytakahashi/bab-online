/**
 * The table's bare keys and the keyboard-mode pill (ui/tableKeys.js): the
 * bid entry's rules (the Mac's TableKeysTests cases), then the keys against
 * a bid sheet and a hand as the table draws them: a digit highlights and
 * only Enter sends, where keys are left alone, and when the pill shows.
 */
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';
import {
  BidKeyEntry, BID_KEY_WINDOW_MS, POINTER_TAKEOVER_PX, tableKey, installTableKeys, refreshTableKeys,
  clearKeyedBid, keyboardMode, keyedBid, resetTableKeys,
} from './tableKeys.js';
import { syncHand, resetHandA11y, announcer } from './handA11y.js';

const digit = (d) => ({ type: 'digit', digit: d });
const panelOf = ({ maxBid = 12, forbidden = null, bores = ['B'], selected = null, locked = false } = {}) => ({
  maxBid, bores, selected, locked, offers: (n) => n >= 0 && n <= maxBid && n !== forbidden,
});

describe('typing a bid (BidKeyEntry)', () => {
  it('a digit highlights that bid; a bid above the hand is swallowed', () => {
    const e = new BidKeyEntry();
    expect(e.press(digit(3), 0, panelOf({ maxBid: 6 }))).toEqual({ type: 'select', bid: '3' });
    expect(e.press(digit(7), 5000, panelOf({ maxBid: 6 }))).toEqual({ type: 'swallow' });
  });

  it('two digits inside the window are 10 to 13, only where the hand has them', () => {
    const e = new BidKeyEntry();
    expect(e.press(digit(1), 0, panelOf())).toEqual({ type: 'select', bid: '1' });
    expect(e.press(digit(2), BID_KEY_WINDOW_MS, panelOf({ selected: '1' }))).toEqual({ type: 'select', bid: '12' });
    // too late: a plain 2
    expect(e.press(digit(1), 5000, panelOf())).toEqual({ type: 'select', bid: '1' });
    expect(e.press(digit(2), 5000 + BID_KEY_WINDOW_MS + 1, panelOf())).toEqual({ type: 'select', bid: '2' });
    // 13 is not offered on a 12-card hand: the 3 stands alone
    expect(e.press(digit(1), 9000, panelOf())).toEqual({ type: 'select', bid: '1' });
    expect(e.press(digit(3), 9100, panelOf())).toEqual({ type: 'select', bid: '3' });
    // a 6-card hand never waits for a second digit
    const small = new BidKeyEntry();
    small.press(digit(1), 0, panelOf({ maxBid: 6 }));
    expect(small.pending).toBe(null);
    // three digits: 1, 1 → 11, then 1 starts again
    const three = new BidKeyEntry();
    three.press(digit(1), 0, panelOf());
    expect(three.press(digit(1), 100, panelOf())).toEqual({ type: 'select', bid: '11' });
    expect(three.press(digit(1), 200, panelOf())).toEqual({ type: 'select', bid: '1' });
  });

  it('the Forbidden Bid is never highlighted', () => {
    const e = new BidKeyEntry();
    expect(e.press(digit(4), 0, panelOf({ maxBid: 6, forbidden: 4, bores: [] }))).toEqual({ type: 'swallow' });
  });

  it('B highlights the bore offered, the next one again, and nothing where there is none', () => {
    const e = new BidKeyEntry();
    expect(e.press({ type: 'bore' }, 0, panelOf({ bores: ['B', '2B'] }))).toEqual({ type: 'select', bid: 'B' });
    expect(e.press({ type: 'bore' }, 0, panelOf({ bores: ['B', '2B'], selected: 'B' }))).toEqual({ type: 'select', bid: '2B' });
    expect(e.press({ type: 'bore' }, 0, panelOf({ bores: ['B', '2B'], selected: '2B' }))).toEqual({ type: 'select', bid: 'B' });
    expect(e.press({ type: 'bore' }, 0, panelOf({ bores: [] }))).toEqual({ type: 'swallow' });
  });

  it('Enter sends only a highlighted bid; Esc clears it; a locked sheet takes nothing', () => {
    const e = new BidKeyEntry();
    expect(e.press({ type: 'enter' }, 0, panelOf())).toEqual({ type: 'pass' });
    expect(e.press({ type: 'enter' }, 0, panelOf({ selected: '3' }))).toEqual({ type: 'submit' });
    expect(e.press({ type: 'escape' }, 0, panelOf({ selected: '3' }))).toEqual({ type: 'clear' });
    expect(e.press({ type: 'escape' }, 0, panelOf())).toEqual({ type: 'pass' });
    expect(e.press(digit(3), 0, panelOf({ locked: true }))).toEqual({ type: 'swallow' });
    expect(e.press({ type: 'bore' }, 0, panelOf({ locked: true }))).toEqual({ type: 'swallow' });
    expect(e.press({ type: 'enter' }, 0, panelOf({ locked: true, selected: '3' }))).toEqual({ type: 'swallow' });
  });

  it('reads the keys it knows', () => {
    expect(tableKey({ key: '7' })).toEqual(digit(7));
    expect(tableKey({ key: 'b' })).toEqual({ type: 'bore' });
    expect(tableKey({ key: 'ArrowLeft' })).toEqual({ type: 'nav', to: 'playable' });
    expect(tableKey({ key: 'End' })).toEqual({ type: 'nav', to: 'last' });
    expect(tableKey({ key: 'm' })).toBe(null);
    expect(tableKey({ key: ' ' })).toBe(null);
  });
});

// ---------- against the table's DOM ----------

let uninstall;
let clock;
let sent;

/** A bid sheet as BidManager builds it (0..max, the bores), open for my turn. */
function sheet({ max = 6, bores = ['B', '2B'], boreOn = ['B'], open = true, forbidden = null, readOnly = false } = {}) {
  const el = document.createElement('div');
  el.id = 'bidContainer';
  el.className = `bid-sheet${open ? ' is-open' : ''}${readOnly ? ' bid-sheet--readonly' : ''}`;
  const add = (label, bore) => {
    const b = document.createElement('button');
    b.type = 'button';
    b.className = bore ? 'bid-button bore-button' : 'bid-button';
    b.textContent = label;
    if (bore && !boreOn.includes(label)) b.disabled = true;
    if (!bore && String(forbidden) === label) { b.disabled = true; b.classList.add('is-forbidden'); }
    b.addEventListener('click', () => { sent.push(label); b.classList.add('is-selected'); clearKeyedBid(); });
    el.appendChild(b);
  };
  for (let i = 0; i <= max; i++) add(String(i), false);
  for (const b of bores) add(b, true);
  document.getElementById('table-hud').appendChild(el);
  return el;
}
const bidBtn = (label) => Array.from(document.querySelectorAll('.bid-button')).find((b) => b.textContent === label);
const keyedLabels = () => Array.from(document.querySelectorAll('.bid-button.is-keyed')).map((b) => b.textContent);
const card = (key, legal = true, i = 0) => ({ key, label: key, legal, rect: { x: 10 + 30 * i, y: 100, w: 30, h: 90 } });
const hand = (spec) => syncHand({ cards: spec.map(([k, legal], i) => card(k, legal, i)) });
const press = (k, { on = document.activeElement || document.body, ...init } = {}) => {
  const e = new KeyboardEvent('keydown', { key: k, bubbles: true, cancelable: true, ...init });
  on.dispatchEvent(e);
  return e;
};
const pill = () => document.querySelector('.hud-keys');
const hints = () => Array.from(document.querySelectorAll('.hud-keys__hint')).map((h) => h.textContent);
const pointer = (type, x = 0, y = 0, on = document.getElementById('table-hud')) => {
  const e = new MouseEvent(type, { bubbles: true, clientX: x, clientY: y });
  on.dispatchEvent(e);
};

beforeEach(() => {
  document.body.replaceChildren();
  const game = document.createElement('div');
  game.id = 'game-container';
  const hud = document.createElement('div');
  hud.id = 'table-hud';
  game.appendChild(hud);
  document.body.appendChild(game);
  resetHandA11y();
  resetTableKeys();
  clock = 0;
  sent = [];
  uninstall = installTableKeys({ now: () => clock });
});

afterEach(() => uninstall());

describe('bidding from the keyboard', () => {
  it('a digit highlights the bid and sends nothing; Enter sends it', () => {
    hand([['a', false], ['b', false]]);
    sheet();
    const e = press('3');
    expect(e.defaultPrevented).toBe(true);
    expect(keyedLabels()).toEqual(['3']);
    expect(sent).toEqual([]);
    expect(keyboardMode()).toBe(true);
    // another digit replaces it
    clock = 5000;
    press('5');
    expect(keyedLabels()).toEqual(['5']);
    expect(sent).toEqual([]);
    press('Enter');
    expect(sent).toEqual(['5']);
    expect(keyedLabels()).toEqual([]);
    expect(keyedBid()).toBe(null);
  });

  it('Enter with nothing highlighted is not ours; Esc clears a highlight before it leaves the mode', () => {
    hand([['a', false]]);
    sheet();
    expect(press('Enter').defaultPrevented).toBe(false);
    press('2');
    expect(press('Escape').defaultPrevented).toBe(true);
    expect(keyedLabels()).toEqual([]);
    expect(keyboardMode()).toBe(true);
    press('Escape');
    expect(keyboardMode()).toBe(false);
    expect(sent).toEqual([]);
  });

  it('1 then 2 quickly is 12 on a 12-card hand; a held key is one press', () => {
    hand([['a', false]]);
    sheet({ max: 12 });
    press('1');
    // the key's auto-repeat never makes 11
    expect(press('1', { repeat: true }).defaultPrevented).toBe(true);
    expect(keyedLabels()).toEqual(['1']);
    clock = 300;
    press('2');
    expect(keyedLabels()).toEqual(['12']);
    // a held Enter sends once
    press('Enter');
    press('Enter', { repeat: true });
    expect(sent).toEqual(['12']);
  });

  it('B takes only a bore the sheet offers; the Forbidden Bid and a bid above the hand are not highlighted', () => {
    hand([['a', false]]);
    sheet({ boreOn: ['2B'], forbidden: 4 });
    press('b');
    expect(keyedLabels()).toEqual(['2B']);
    press('4');
    expect(keyedLabels()).toEqual(['2B']);
    press('9');
    expect(keyedLabels()).toEqual(['2B']);
    press('Enter');
    expect(sent).toEqual(['2B']);
  });

  it('nothing once a bid is on its way, on a closed sheet, or on a watched seat\'s read-only sheet', () => {
    hand([['a', false]]);
    const el = sheet();
    bidBtn('2').classList.add('is-selected');
    press('3');
    expect(keyedLabels()).toEqual([]);
    el.remove();
    sheet({ open: false });
    expect(press('3').defaultPrevented).toBe(false);
    document.getElementById('bidContainer').remove();
    sheet({ readOnly: true });
    expect(press('3').defaultPrevented).toBe(false);
    expect(keyedLabels()).toEqual([]);
    expect(sent).toEqual([]);
  });

  it('a rebuilt sheet keeps the highlight; a mouse bid or a closed sheet drops it', () => {
    hand([['a', false]]);
    const el = sheet();
    press('3');
    el.remove();
    sheet();
    refreshTableKeys();
    expect(keyedLabels()).toEqual(['3']);
    bidBtn('5').click();
    expect(sent).toEqual(['5']);
    expect(keyedLabels()).toEqual([]);
    expect(keyedBid()).toBe(null);
  });

  it('leaves typing alone: an input, Ctrl / Cmd / Alt, and with no table', () => {
    hand([['a', false]]);
    sheet();
    const input = document.createElement('input');
    document.body.appendChild(input);
    input.focus();
    expect(press('3').defaultPrevented).toBe(false);
    input.blur();
    expect(press('3', { metaKey: true }).defaultPrevented).toBe(false);
    expect(press('3', { ctrlKey: true }).defaultPrevented).toBe(false);
    expect(keyedLabels()).toEqual([]);
    document.getElementById('table-hud').replaceChildren();
    expect(press('3').defaultPrevented).toBe(false);
    expect(keyboardMode()).toBe(false);
  });
});

describe('my hand from the keyboard', () => {
  it('an arrow from nowhere focuses my first playable card; Home and End the ends', () => {
    hand([['a', false], ['b', true], ['c', true]]);
    const e = press('ArrowRight', { on: document.body });
    expect(e.defaultPrevented).toBe(true);
    expect(document.activeElement.dataset.key).toBe('b');
    expect(keyboardMode()).toBe(true);
    // inside the hand the hand's own keys move
    press('ArrowRight');
    expect(document.activeElement.dataset.key).toBe('c');
    document.activeElement.blur();
    press('Home', { on: document.body });
    expect(document.activeElement.dataset.key).toBe('a');
    document.activeElement.blur();
    press('End', { on: document.body });
    expect(document.activeElement.dataset.key).toBe('c');
  });

  it('never while no card is playable (not my turn, bidding): no focus, no ring', () => {
    hand([['a', false], ['b', false]]);
    for (const k of ['ArrowRight', 'Home', 'End']) {
      expect(press(k, { on: document.body }).defaultPrevented).toBe(false);
      expect(document.activeElement.classList.contains('hud-hand__card')).toBe(false);
    }
    expect(keyboardMode()).toBe(false);
    // the ring's switch (table.css .hud-hand.is-live) follows my turn
    expect(document.querySelector('.hud-hand').classList.contains('is-live')).toBe(false);
    hand([['a', false], ['b', true]]);
    expect(document.querySelector('.hud-hand').classList.contains('is-live')).toBe(true);
    hand([['a', false], ['b', false]]);
    expect(document.querySelector('.hud-hand').classList.contains('is-live')).toBe(false);
  });

  it('never from a widget with arrow keys of its own or a control outside the table', () => {
    hand([['a', true]]);
    const group = document.createElement('div');
    group.setAttribute('role', 'radiogroup');
    const radio = document.createElement('button');
    group.appendChild(radio);
    const outside = document.createElement('button');
    document.body.append(group, outside);
    radio.focus();
    expect(press('ArrowRight').defaultPrevented).toBe(false);
    expect(document.activeElement).toBe(radio);
    outside.focus();
    expect(press('ArrowRight').defaultPrevented).toBe(false);
    expect(document.activeElement).toBe(outside);
    expect(keyboardMode()).toBe(false);
  });

  it('Esc leaves keyboard mode and lets go of the card', () => {
    hand([['a', true], ['b', true]]);
    press('ArrowLeft', { on: document.body });
    expect(document.activeElement.classList.contains('hud-hand__card')).toBe(true);
    press('Escape');
    expect(keyboardMode()).toBe(false);
    expect(document.activeElement.classList.contains('hud-hand__card')).toBe(false);
    expect(pill()).toBe(null);
  });
});

describe('the keyboard-mode pill', () => {
  it('is not there for a mouse player', () => {
    hand([['a', true]]);
    sheet();
    refreshTableKeys();
    expect(pill()).toBe(null);
  });

  it('shows the bid keys on my bid turn, the card keys on my turn to play, the label alone otherwise', () => {
    hand([['a', false], ['b', false]]);
    const el = sheet();
    press('3');
    expect(pill().getAttribute('aria-hidden')).toBe('true');
    expect(pill().querySelector('.hud-keys__label').textContent).toBe('Keyboard');
    expect(hints()).toEqual(['0–9 bid', 'B bore', 'Enter confirm', 'Esc clear']);
    // sent: waiting for the others
    press('Enter');
    expect(hints()).toEqual([]);
    expect(pill()).not.toBe(null);
    // my turn to play
    el.remove();
    hand([['a', true], ['b', false]]);
    refreshTableKeys();
    expect(hints()).toEqual(['← → choose', 'Enter play', 'Esc leave']);
    // not my turn
    hand([['a', false], ['b', false]]);
    refreshTableKeys();
    expect(hints()).toEqual([]);
    expect(pill().querySelector('.hud-keys__label').textContent).toBe('Keyboard');
  });

  it('names no bore key in Get Your Bid (no bores row)', () => {
    hand([['a', false]]);
    sheet({ bores: [] });
    press('2');
    expect(hints()).toEqual(['0–9 bid', 'Enter confirm', 'Esc clear']);
  });

  it('goes when the mouse takes over: a click on the table, or real movement over it', () => {
    hand([['a', true]]);
    press('ArrowRight', { on: document.body });
    expect(pill()).not.toBe(null);
    pointer('pointerdown');
    expect(pill()).toBe(null);
    expect(keyboardMode()).toBe(false);
    expect(document.activeElement.classList.contains('hud-hand__card')).toBe(false);

    press('ArrowRight', { on: document.body });
    // the first move is where the mouse is; a still cursor's repeats never count
    pointer('pointermove', 100, 100);
    pointer('pointermove', 100, 100);
    pointer('pointermove', 100 + POINTER_TAKEOVER_PX - 1, 100);
    expect(keyboardMode()).toBe(true);
    pointer('pointermove', 100 + POINTER_TAKEOVER_PX, 100);
    expect(keyboardMode()).toBe(false);
  });

  it('the mouse lets go of a focused card with the mode off too', () => {
    const held = () => document.activeElement.classList.contains('hud-hand__card');
    hand([['a', true]]);
    // focus with no key and no :focus-visible (a script's, a screen reader's): no mode, no pill
    const focus = () => {
      const card = document.querySelector('.hud-hand__card');
      card.matches = () => false;
      card.focus();
      expect(held()).toBe(true);
      expect(keyboardMode()).toBe(false);
    };
    focus();
    pointer('pointerdown');
    expect(held()).toBe(false);

    focus();
    pointer('pointermove', 100, 100);
    expect(held()).toBe(true);
    pointer('pointermove', 100 + POINTER_TAKEOVER_PX, 100);
    expect(held()).toBe(false);
  });

  it('stays through a click outside the table (the chat) and drops a highlighted bid with the mode', () => {
    hand([['a', false]]);
    sheet();
    press('3');
    const chat = document.createElement('button');
    document.body.appendChild(chat);
    pointer('pointerdown', 0, 0, chat);
    expect(keyboardMode()).toBe(true);
    expect(keyedLabels()).toEqual(['3']);
    pointer('pointerdown');
    expect(keyboardMode()).toBe(false);
    expect(keyedLabels()).toEqual([]);
  });

  it('says the mode once for a screen reader', () => {
    hand([['a', true]]);
    press('ArrowRight', { on: document.body });
    const lines = Array.from(announcer().children).map((p) => p.textContent);
    expect(lines).toContain('Keyboard controls on. Press Escape to leave.');
  });
});
