/**
 * A page's "one view | the other" control, the same pattern as the results
 * modal's "Summary | Scorecard" (Scorecard.js createResultTabs): a WAI-ARIA
 * radio group in the scope control's look, one tab stop, the arrow keys move
 * and select with wrap, Home / End go to the first / last; the chosen view's
 * panel shows and the others are hidden.
 */
import { el } from '../kit/index.js';

/**
 * @param {Object} o
 * @param {string} o.label - the group's accessible name
 * @param {Array<{key: string, label: string, panel: HTMLElement}>} o.tabs
 * @param {Function} [o.onChoose] - (key) each time the user picks a view
 *   (the one already shown too: a failed view is asked again)
 * @returns {{element: HTMLElement, getValue: () => string}}
 */
export function createViewTabs({ label, tabs, onChoose = null }) {
  const keys = tabs.map((t) => t.key);
  const group = el('div', { className: 'scope-control view-tabs', attrs: { role: 'radiogroup', 'aria-label': label } });
  const buttons = {};
  let current = keys[0];
  const render = () => {
    for (const t of tabs) {
      buttons[t.key].setAttribute('aria-checked', String(t.key === current));
      buttons[t.key].tabIndex = t.key === current ? 0 : -1;
      t.panel.hidden = t.key !== current;
    }
  };
  const choose = (key, { focus = false } = {}) => {
    if (focus) buttons[key].focus();
    current = key;
    render();
    onChoose?.(key);
  };
  for (const t of tabs) {
    buttons[t.key] = el('button', {
      className: 'scope-control__option',
      attrs: { type: 'button', role: 'radio', 'aria-checked': 'false', tabindex: '-1', 'aria-controls': t.panel.id || null },
      dataset: { tab: t.key },
      text: t.label,
    });
    buttons[t.key].addEventListener('click', () => choose(t.key));
    group.appendChild(buttons[t.key]);
  }
  group.addEventListener('keydown', (e) => {
    const i = keys.indexOf(current);
    let next = null;
    if (e.key === 'ArrowRight' || e.key === 'ArrowDown') next = keys[(i + 1) % keys.length];
    else if (e.key === 'ArrowLeft' || e.key === 'ArrowUp') next = keys[(i - 1 + keys.length) % keys.length];
    else if (e.key === 'Home') next = keys[0];
    else if (e.key === 'End') next = keys[keys.length - 1];
    if (next) {
      e.preventDefault();
      choose(next, { focus: true });
    }
  });
  render();
  return { element: group, getValue: () => current };
}
