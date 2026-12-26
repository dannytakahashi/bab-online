/**
 * The table's bare keys and the keyboard-mode pill (owner 2026-12-08: the
 * Mac app's table keys on the web; iOSClient State/Table/TableKeys.swift is
 * the model, its bid entry ported here as BidKeyEntry).
 *
 * Keys, with no Ctrl / Cmd / Alt, read only while no text field, modal or
 * popup has the keyboard:
 *
 *   my bid sheet up    a digit highlights that bid (two digits within
 *                      BID_KEY_WINDOW_MS a bid of 10 to 13); B the bore the
 *                      sheet offers (the next one again where it offers
 *                      more); Enter sends the highlighted bid (never before:
 *                      owner, "bid only after enter"); Esc clears it. A held
 *                      key is one press. A mouse click on a bid still sends
 *                      at once, as before.
 *   my hand            Left / Right / Up / Down / Home / End put the
 *                      keyboard on my hand from anywhere at the table (the
 *                      hand's own keys, ui/handA11y.js, take it from there:
 *                      the arrows move, Enter / Space play).
 *   Esc                with no bid highlighted, leaves keyboard mode.
 *
 * Keyboard mode is on from the first of those keys (or a Tab into the hand)
 * until Esc, a click on the table or the mouse moving over it (which let go
 * of a focused card in any case, mode or not). While on,
 * the pill `.hud-keys` shows under my cards (the layout's keysPillSpot:
 * below the hand, so never over the tricks on the table) with the keys that
 * work now: the bid keys on my bid turn, the card keys on my turn to play,
 * the label alone otherwise. It is decoration for sighted players
 * (aria-hidden); a screen reader hears the mode once from the announcer.
 *
 * The voice keys (backquote, M: voice/voiceHotkeys.js) are not touched.
 * Everything is read from the DOM the table already draws (the bid sheet's
 * buttons, the hand toolbar), so nothing here knows the game's state.
 */
import { hudRoot } from './tableHud.js';
import { announce, focusedHandKey, handBar, focusHand, releaseHand } from './handA11y.js';
import { isTypingTarget } from '../voice/voiceHotkeys.js';
import { openModalCount } from './kit/modal.js';

/** Two digits within this many ms are one bid (10 to 13). */
export const BID_KEY_WINDOW_MS = 800;
/** How far the mouse moves over the table before it takes over from the keys (px). */
export const POINTER_TAKEOVER_PX = 24;

const SVG_NS = 'http://www.w3.org/2000/svg';
/** Where an arrow key may take the keyboard from (the table's own controls). */
const TABLE_CONTROLS = '.hud-hand, .hud-announcer, #bidContainer, .hud-draw, .hud-teams, .hud-keys';
/** Widgets that use the arrow keys or Esc themselves. */
const OWN_KEYS = '[role="dialog"], [role="menu"], [role="listbox"], [role="radiogroup"], [role="tablist"], [role="slider"], .assist-card';

/**
 * Typing a bid (pure; TableKeys.swift BidKeyEntry). `panel`:
 * {maxBid, offers(n), bores: ['B', ...] in the sheet's order, selected, locked}.
 * Returns {type: 'select', bid} | {type: 'submit'} | {type: 'clear'} |
 * {type: 'swallow'} (ours, nothing to do) | {type: 'pass'} (not ours).
 */
export class BidKeyEntry {
  constructor() {
    this.pending = null;
  }

  press(key, at, panel) {
    const first = this.pending;
    this.pending = null;
    if (key.type === 'digit') {
      if (panel.locked) return { type: 'swallow' };
      const d = key.digit;
      // a second digit in time: 10 to 13 (only where the sheet offers it)
      if (first && at >= first.at && at - first.at <= BID_KEY_WINDOW_MS) {
        const two = first.digit * 10 + d;
        if (panel.offers(two)) return { type: 'select', bid: String(two) };
      }
      // "1" may start 10 to 13 where the hand has 10 or more cards
      if (d === 1 && panel.maxBid >= 10) this.pending = { digit: d, at };
      return panel.offers(d) ? { type: 'select', bid: String(d) } : { type: 'swallow' };
    }
    if (key.type === 'bore') {
      if (panel.locked || !panel.bores.length) return { type: 'swallow' };
      const i = panel.bores.indexOf(panel.selected);
      return { type: 'select', bid: panel.bores[(i + 1) % panel.bores.length] };
    }
    if (key.type === 'enter') {
      if (panel.selected == null) return { type: 'pass' };
      return panel.locked ? { type: 'swallow' } : { type: 'submit' };
    }
    if (key.type === 'escape') return panel.selected != null ? { type: 'clear' } : { type: 'pass' };
    return { type: 'pass' };
  }
}

/** The key as the table reads it, or null. */
export function tableKey(e) {
  const k = e.key;
  if (typeof k !== 'string') return null;
  if (k.length === 1 && k >= '0' && k <= '9') return { type: 'digit', digit: Number(k) };
  if (k === 'b' || k === 'B') return { type: 'bore' };
  if (k === 'Enter') return { type: 'enter' };
  if (k === 'Escape') return { type: 'escape' };
  if (k === 'Home') return { type: 'nav', to: 'first' };
  if (k === 'End') return { type: 'nav', to: 'last' };
  if (k === 'ArrowLeft' || k === 'ArrowRight' || k === 'ArrowUp' || k === 'ArrowDown') return { type: 'nav', to: 'playable' };
  return null;
}

let on = false;
let keyed = null;
let entry = new BidKeyEntry();
let moveFrom = null;

/** Keyboard mode is on (the pill shows). */
export const keyboardMode = () => on;
/** The bid highlighted from the keyboard and not sent yet, or null. */
export const keyedBid = () => keyed;

/** My bid sheet (never a watched seat's read-only one), newest first, or null. */
function mySheet(doc) {
  const all = doc.querySelectorAll('#bidContainer:not(.bid-sheet--readonly)');
  return all.length ? all[all.length - 1] : null;
}

const bidButtons = (sheet) => Array.from(sheet.querySelectorAll('button.bid-button'));
const offered = (b) => !!b && !b.disabled && !b.classList.contains('is-forbidden');

/** My bid sheet as the keys see it, while it is open for my turn; else null. */
function bidPanel(doc) {
  const sheet = mySheet(doc);
  if (!sheet || !sheet.classList.contains('is-open')) return null;
  const all = bidButtons(sheet);
  const numbers = all.filter((b) => !b.classList.contains('bore-button'));
  const find = (bid) => all.find((b) => b.textContent === bid);
  return {
    find,
    maxBid: numbers.length - 1,
    offers: (n) => offered(numbers.find((b) => b.textContent === String(n))),
    bores: all.filter((b) => b.classList.contains('bore-button') && offered(b)).map((b) => b.textContent),
    selected: keyed,
    // sent and waiting for the server, or the bid clock ran out here
    locked: sheet.classList.contains('bid-sheet--expired') || all.some((b) => b.classList.contains('is-selected')),
  };
}

/** The highlight on the sheet's buttons follows `keyed` (a rebuilt sheet too). */
function markKeyed(doc) {
  const sheet = mySheet(doc);
  if (!sheet) return;
  let found = false;
  for (const b of bidButtons(sheet)) {
    const hit = keyed != null && b.textContent === keyed && offered(b);
    b.classList.toggle('is-keyed', hit);
    found = found || hit;
  }
  if (!found) keyed = null;
}

/** What the pill says: 'bid', 'play' or 'idle'. */
function pillState(doc) {
  const panel = bidPanel(doc);
  if (panel && !panel.locked) return 'bid';
  if (doc.querySelector('.hud-hand:not([hidden]) > .hud-hand__card[aria-disabled="false"]')) return 'play';
  return 'idle';
}

function keyboardIcon(doc) {
  const svg = doc.createElementNS(SVG_NS, 'svg');
  svg.setAttribute('viewBox', '0 0 24 24');
  svg.setAttribute('aria-hidden', 'true');
  svg.setAttribute('class', 'hud-keys__icon');
  const box = doc.createElementNS(SVG_NS, 'rect');
  for (const [k, v] of [['x', 2], ['y', 6], ['width', 20], ['height', 12], ['rx', 2]]) box.setAttribute(k, v);
  const keys = doc.createElementNS(SVG_NS, 'path');
  keys.setAttribute('d', 'M6 10h.01M10 10h.01M14 10h.01M18 10h.01M7 14h10');
  svg.append(box, keys);
  return svg;
}

/** Hints as [keys, word] pairs. */
function hintsFor(state, doc) {
  if (state === 'bid') {
    const bores = !!mySheet(doc)?.querySelector('.bore-button');
    return [[['0', '9'], 'bid'], ...(bores ? [[['B'], 'bore']] : []), [['Enter'], 'confirm'], [['Esc'], 'clear']];
  }
  if (state === 'play') return [[['←', '→'], 'choose'], [['Enter'], 'play'], [['Esc'], 'leave']];
  return [];
}

function renderPill(doc) {
  const hud = doc.getElementById('table-hud');
  const old = (hud || doc.body).querySelector(':scope > .hud-keys');
  const bar = handBar({ create: false });
  if (!on || !bar || bar.hidden) {
    old?.remove();
    return;
  }
  const state = pillState(doc);
  let pill = old;
  if (!pill) {
    pill = doc.createElement('div');
    pill.className = 'hud-keys';
    pill.setAttribute('aria-hidden', 'true');
    const label = doc.createElement('span');
    label.className = 'hud-keys__label';
    label.append(keyboardIcon(doc), 'Keyboard');
    pill.append(label);
    hudRoot().appendChild(pill);
  }
  const sig = `${state}:${state === 'bid' && mySheet(doc)?.querySelector('.bore-button') ? 'b' : ''}`;
  if (pill.dataset.state === sig) return;
  pill.dataset.state = sig;
  pill.querySelector('.hud-keys__hints')?.remove();
  const hints = hintsFor(state, doc);
  if (!hints.length) return;
  const row = doc.createElement('span');
  row.className = 'hud-keys__hints';
  for (const [keys, word] of hints) {
    const hint = doc.createElement('span');
    hint.className = 'hud-keys__hint';
    keys.forEach((k, i) => {
      if (i) hint.append(keys.length === 2 && keys[0] === '0' ? '–' : ' ');
      const cap = doc.createElement('kbd');
      cap.className = 'hud-keys__key';
      cap.textContent = k;
      hint.append(cap);
    });
    hint.append(` ${word}`);
    row.append(hint);
  }
  pill.append(row);
}

function setMode(next, doc = document) {
  if (on === next) return;
  on = next;
  moveFrom = null;
  if (on) announce('Keyboard controls on. Press Escape to leave.');
  else {
    keyed = null;
    entry = new BidKeyEntry();
    markKeyed(doc);
    releaseHand();
  }
  renderPill(doc);
}

/**
 * The table changed (the bid sheet shown, rebuilt, opened or closed; my
 * hand or its legality): the highlight and the pill follow. BidManager and
 * CardManager call it.
 */
export function refreshTableKeys() {
  if (typeof document === 'undefined') return;
  markKeyed(document);
  renderPill(document);
}

/** The highlighted bid is no longer wanted (a bid was sent, the sheet closed). */
export function clearKeyedBid() {
  keyed = null;
  entry = new BidKeyEntry();
  if (typeof document === 'undefined') return;
  markKeyed(document);
  renderPill(document);
}

/** Whether an arrow key may take the keyboard to my hand from `active`. */
function navFree(active, doc) {
  if (!active || active === doc.body || active === doc.documentElement) return true;
  if (active.tagName === 'CANVAS' || active.closest(TABLE_CONTROLS)) return true;
  // a plain button of the table's HUD (the mic, the lightbulb): arrows do nothing there
  return active.tagName === 'BUTTON' && !!active.closest('#table-hud');
}

/**
 * @param {Object} [o]
 * @param {Document} [o.doc=document]
 * @param {function(): number} [o.now] - ms on a monotonic clock
 * @returns {Function} uninstall
 */
export function installTableKeys({ doc = document, now = () => performance.now() } = {}) {
  const take = (e) => {
    e.preventDefault();
    e.stopPropagation();
  };

  const onKeyDown = (e) => {
    if (e.ctrlKey || e.metaKey || e.altKey) return;
    const key = tableKey(e);
    if (!key) return;
    // a table is up: my hand or my bid sheet
    if (!doc.querySelector('.hud-hand, #bidContainer')) return;
    const active = doc.activeElement;
    if (isTypingTarget(active) || openModalCount() > 0) return;
    const inWidget = !!active?.closest?.(OWN_KEYS);

    if (key.type === 'nav') {
      if (active?.closest?.('.hud-hand')) {
        // the hand's own keys move; the mode follows
        setMode(true, doc);
        return;
      }
      if (inWidget || !navFree(active, doc)) return;
      if (!focusHand(key.to)) return;
      take(e);
      setMode(true, doc);
      return;
    }

    if (inWidget) return;
    const panel = bidPanel(doc);
    if (key.type === 'escape') {
      if (panel && keyed != null) {
        take(e);
        clearKeyedBid();
        announce('Bid cleared.');
      } else if (on) {
        take(e);
        setMode(false, doc);
      }
      return;
    }
    if (!panel) {
      if (keyed != null) clearKeyedBid();
      return;
    }
    // a held key is one press: its repeat would turn a held 1 into 11, cycle
    // a held B through every bore or send Enter twice (Enter with nothing
    // highlighted stays the focused control's)
    if (e.repeat) {
      if (!(key.type === 'enter' && keyed == null)) take(e);
      return;
    }
    const act = entry.press(key, now(), panel);
    if (act.type === 'pass') return;
    take(e);
    setMode(true, doc);
    if (act.type === 'select') {
      keyed = act.bid;
      markKeyed(doc);
      announce(`Bid ${act.bid} highlighted. Press Enter to confirm.`);
    } else if (act.type === 'submit') {
      const btn = panel.find(keyed);
      keyed = null;
      markKeyed(doc);
      btn?.click();
    }
    renderPill(doc);
  };

  // a Tab into my hand is keyboard mode too
  const onFocusIn = (e) => {
    const t = e.target;
    if (on || !t?.classList?.contains('hud-hand__card')) return;
    let visible = false;
    try { visible = t.matches(':focus-visible'); } catch { visible = false; }
    if (visible) setMode(true, doc);
  };

  const onTable = (t) => !!t?.closest?.('#game-container') && !t.closest('.hud-keys');
  // the mouse takes over: a click on the table, or real movement over it
  // (a browser's synthetic move under a still cursor has not moved)
  const mouseTakesOver = () => {
    setMode(false, doc);
    releaseHand();
    moveFrom = null;
  };
  const keysHold = () => on || focusedHandKey() !== null;
  const onPointerDown = (e) => {
    if (keysHold() && onTable(e.target)) mouseTakesOver();
  };
  const onPointerMove = (e) => {
    if (!keysHold() || !onTable(e.target)) return;
    if (!moveFrom) {
      moveFrom = { x: e.clientX, y: e.clientY };
      return;
    }
    if (Math.hypot(e.clientX - moveFrom.x, e.clientY - moveFrom.y) >= POINTER_TAKEOVER_PX) mouseTakesOver();
  };

  doc.addEventListener('keydown', onKeyDown, true);
  doc.addEventListener('focusin', onFocusIn);
  doc.addEventListener('pointerdown', onPointerDown, true);
  doc.addEventListener('pointermove', onPointerMove, true);
  return () => {
    doc.removeEventListener('keydown', onKeyDown, true);
    doc.removeEventListener('focusin', onFocusIn);
    doc.removeEventListener('pointerdown', onPointerDown, true);
    doc.removeEventListener('pointermove', onPointerMove, true);
  };
}

/** Forget everything (tests). */
export function resetTableKeys() {
  on = false;
  keyed = null;
  entry = new BidKeyEntry();
  moveFrom = null;
}
