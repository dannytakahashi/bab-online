/**
 * The Leaderboard page's "games counted" filter (Stats screen redesign,
 * owner-approved 2026-12-18): one icon button in the page's header that
 * opens a menu of Human games / Bot games / All games (the choice itself
 * lives in state/statsScope.js). The scope is a saved setting most players
 * never change, so at its default (Human games) only the button shows; any
 * other choice fills the button and the page says what it shows
 * (createScopeFilterLine, with a Change button that opens this menu).
 * The profile keeps its segmented control (StatsScopeControl.js).
 *
 * The WAI-ARIA menu button pattern (as adminPlayers.js createActionMenu):
 * the button carries aria-haspopup / aria-expanded / aria-controls and its
 * name says the current choice ("Games counted: Human games"); the items
 * are menuitemradio (one aria-checked). Opening it (click, Enter, Space,
 * ArrowDown, ArrowUp) focuses the checked item; ArrowUp / ArrowDown (with
 * wrap) / Home / End move, Enter / Space / a click choose and close, focus
 * back on the control that opened it (the button, or the Showing line's
 * Change while it is still shown). Escape closes it the same way; Tab or a
 * click elsewhere closes it. Escape is taken on the window in the capture
 * phase while the menu is open, so it closes the menu and not the page (the
 * kit Modal listens on the document). The outside close waits for the
 * `click`, not the mousedown: the Modal closes on a backdrop mousedown
 * unless the menu is open (LeaderboardPage's dismissible), so one tap on the
 * backdrop closes only the menu.
 */

import { el, createButton } from '../kit/index.js';
import { STATS_SCOPES, STATS_SCOPE_LABELS, isStatsScope, DEFAULT_STATS_SCOPE } from '../../state/statsScope.js';

/** The button's and the menu's name. */
export const GAMES_COUNTED_LABEL = 'Games counted';

/** The line a page shows while the choice is not Human games. */
export const SCOPE_SHOWING_TEXT = Object.freeze({
  bots: 'Showing bot games',
  all: 'Showing all games',
});

// a funnel (Material "filter_alt" shape): outlined at the default, filled otherwise
const FILTER_ICON = '<svg viewBox="0 0 24 24" aria-hidden="true" focusable="false"><path d="M4.5 5h15l-5.8 7.4V19l-3.4-1.8v-4.8L4.5 5z" stroke="currentColor" stroke-width="2" stroke-linejoin="round"/></svg>';

let seq = 0;

/**
 * @param {Object} options
 * @param {string} [options.value] - the selected scope (default 'human')
 * @param {(scope: string) => void} [options.onChange] - called when the user picks another scope
 * @returns {{element: HTMLElement, button: HTMLElement, menu: HTMLElement,
 *   getValue: () => string, setValue: (scope: string) => void,
 *   open: Function, close: Function, isOpen: () => boolean}}
 */
export function createStatsScopeMenu({ value = DEFAULT_STATS_SCOPE, onChange = null } = {}) {
  let current = isStatsScope(value) ? value : DEFAULT_STATS_SCOPE;
  const menuId = `statsScopeMenu-${++seq}`;
  const button = el('button', {
    className: 'kit-icon-btn stats-scope-btn',
    attrs: { type: 'button', 'aria-haspopup': 'menu', 'aria-expanded': 'false', 'aria-controls': menuId },
  });
  button.innerHTML = FILTER_ICON; // a fixed icon, never user text
  const menu = el('div', {
    className: 'stats-scope-menu kit-panel kit-elev-2',
    attrs: { id: menuId, role: 'menu', 'aria-label': GAMES_COUNTED_LABEL, hidden: true },
  });
  const items = {};
  for (const scope of STATS_SCOPES) {
    const item = el('button', {
      className: 'stats-scope-menu__item',
      attrs: { type: 'button', role: 'menuitemradio', 'aria-checked': 'false', tabindex: '-1' },
      dataset: { scope },
      children: [
        el('span', { className: 'stats-scope-menu__check', attrs: { 'aria-hidden': 'true' }, text: '✓' }),
        el('span', { text: STATS_SCOPE_LABELS[scope] }),
      ],
    });
    item.addEventListener('click', () => choose(scope));
    items[scope] = item;
    menu.appendChild(item);
  }
  const element = el('div', { className: 'stats-scope', children: [button, menu] });
  const entries = STATS_SCOPES.map((s) => items[s]);

  function render() {
    for (const scope of STATS_SCOPES) items[scope].setAttribute('aria-checked', String(scope === current));
    const filtered = current !== DEFAULT_STATS_SCOPE;
    button.classList.toggle('is-filtered', filtered);
    const name = `${GAMES_COUNTED_LABEL}: ${STATS_SCOPE_LABELS[current]}`;
    button.setAttribute('aria-label', name);
    button.title = name;
  }

  const isOpen = () => !menu.hidden;
  // where focus goes back on close: open({ returnFocusTo }), else the button
  let returnTo = null;
  const focusItem = (i) => entries[(i + entries.length) % entries.length].focus();

  function onWindowKey(e) {
    if (!isOpen()) return;
    const at = entries.indexOf(document.activeElement);
    if (e.key === 'Escape') {
      e.preventDefault();
      e.stopPropagation();
      close({ focus: true });
    } else if (e.key === 'Tab') {
      close();
    } else if (at !== -1 && ['ArrowDown', 'ArrowUp', 'Home', 'End'].includes(e.key)) {
      e.preventDefault();
      e.stopPropagation();
      if (e.key === 'ArrowDown') focusItem(at + 1);
      else if (e.key === 'ArrowUp') focusItem(at - 1);
      else if (e.key === 'Home') focusItem(0);
      else focusItem(entries.length - 1);
    }
  }
  function onOutside(e) {
    if (isOpen() && !element.contains(e.target)) close();
  }

  /**
   * Open the menu with focus on the checked item (or the first / last:
   * ArrowDown / ArrowUp on the button). `returnFocusTo`: the control that
   * opened it, focused again on close while it is still shown.
   */
  function open({ at = null, returnFocusTo = null } = {}) {
    if (!isOpen()) {
      menu.hidden = false;
      button.setAttribute('aria-expanded', 'true');
      window.addEventListener('keydown', onWindowKey, true);
      document.addEventListener('click', onOutside, true);
      returnTo = returnFocusTo;
    }
    focusItem(at ?? STATS_SCOPES.indexOf(current));
  }
  function close({ focus = false } = {}) {
    if (!isOpen()) return;
    menu.hidden = true;
    button.setAttribute('aria-expanded', 'false');
    window.removeEventListener('keydown', onWindowKey, true);
    document.removeEventListener('click', onOutside, true);
    const back = returnTo;
    returnTo = null;
    if (!focus) return;
    const target = back?.isConnected && !back.closest('[hidden]') ? back : button;
    if (target.isConnected) target.focus();
  }

  // the button's new name is set before focus comes back to it, so a screen
  // reader reads the new choice; onChange runs first, so a Change button it
  // hides (Human games) is not focused
  function choose(scope) {
    if (scope !== current) {
      current = scope;
      render();
      onChange?.(scope);
    }
    close({ focus: true });
  }

  button.addEventListener('click', () => (isOpen() ? close({ focus: true }) : open()));
  button.addEventListener('keydown', (e) => {
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      e.preventDefault();
      open({ at: e.key === 'ArrowDown' ? 0 : entries.length - 1 });
    }
  });
  // focus leaving the menu for somewhere else on the page closes it
  element.addEventListener('focusout', (e) => {
    if (isOpen() && e.relatedTarget && !element.contains(e.relatedTarget)) close();
  });

  render();

  return {
    element,
    button,
    menu,
    getValue: () => current,
    /** Show `scope` as chosen without calling onChange (a reply, another view's change). */
    setValue(scope) {
      if (!isStatsScope(scope) || scope === current) return;
      current = scope;
      render();
    },
    open,
    close,
    isOpen,
  };
}

/**
 * The line under the header while the choice is not Human games: "Showing
 * bot games" / "Showing all games" and a Change button (`onChange`: open the
 * menu; pass `change` as its returnFocusTo). Hidden at the default.
 *
 * @param {{scope: string, onChange: Function}} o
 * @returns {{element: HTMLElement, change: HTMLElement, setScope: (scope: string) => void}}
 */
export function createScopeFilterLine({ scope = DEFAULT_STATS_SCOPE, onChange }) {
  const text = el('span', { className: 'scope-filter-line__text' });
  const change = createButton({
    label: 'Change', variant: 'ghost', size: 'sm', className: 'scope-filter-line__change',
    attrs: { 'aria-label': `Change ${GAMES_COUNTED_LABEL.toLowerCase()}` },
    onClick: () => onChange(),
  });
  const element = el('p', { className: 'scope-filter-line', children: [text, change] });
  const setScope = (next) => {
    const showing = SCOPE_SHOWING_TEXT[next];
    element.hidden = !showing;
    text.textContent = showing || '';
  };
  setScope(scope);
  return { element, change, setScope };
}
