/**
 * The Stats page's games-counted filter: a WAI-ARIA menu button whose
 * items are menuitemradio (Human games / Bot games / All games), the
 * button named for the current choice and filled when it is not Human
 * games; and the "Showing ..." line with Change.
 */
import { describe, it, expect, vi, afterEach } from 'vitest';
import { createStatsScopeMenu, createScopeFilterLine } from './StatsScopeMenu.js';

const key = (k) => new KeyboardEvent('keydown', { key: k, bubbles: true, cancelable: true });
const press = (k) => document.activeElement.dispatchEvent(key(k));
const items = (m) => [...m.menu.querySelectorAll('[role="menuitemradio"]')];
const item = (m, scope) => m.menu.querySelector(`[data-scope="${scope}"]`);
const checked = (m) => items(m).filter((i) => i.getAttribute('aria-checked') === 'true').map((i) => i.dataset.scope);

afterEach(() => document.body.replaceChildren());

function mount(opts) {
  const m = createStatsScopeMenu(opts);
  const outside = document.createElement('button');
  document.body.append(m.element, outside);
  return { m, outside };
}

describe('StatsScopeMenu', () => {
  it('a menu button named for the choice; three menuitemradio, the choice checked; closed at first', () => {
    const { m } = mount({ value: 'human' });
    expect(m.button.getAttribute('aria-haspopup')).toBe('menu');
    expect(m.button.getAttribute('aria-expanded')).toBe('false');
    expect(m.button.getAttribute('aria-controls')).toBe(m.menu.id);
    expect(m.button.getAttribute('aria-label')).toBe('Games counted: Human games');
    expect(m.button.classList.contains('is-filtered')).toBe(false);
    expect(m.menu.getAttribute('role')).toBe('menu');
    expect(m.menu.getAttribute('aria-label')).toBe('Games counted');
    expect(m.menu.hidden).toBe(true);
    expect(items(m).map((i) => i.textContent.replace('✓', ''))).toEqual(['Human games', 'Bot games', 'All games']);
    expect(items(m).every((i) => i.tabIndex === -1)).toBe(true);
    expect(checked(m)).toEqual(['human']);
  });

  it('a click opens it on the checked item; choosing another calls onChange once, closes and gives focus back', () => {
    const onChange = vi.fn();
    const { m } = mount({ value: 'bots', onChange });
    expect(m.button.classList.contains('is-filtered')).toBe(true);
    m.button.click();
    expect(m.isOpen()).toBe(true);
    expect(m.button.getAttribute('aria-expanded')).toBe('true');
    expect(document.activeElement).toBe(item(m, 'bots'));
    item(m, 'all').click();
    expect(onChange).toHaveBeenCalledWith('all');
    expect(m.isOpen()).toBe(false);
    expect(document.activeElement).toBe(m.button);
    expect(m.button.getAttribute('aria-label')).toBe('Games counted: All games');
    // the same choice again: closes, no onChange
    m.button.click();
    item(m, 'all').click();
    expect(onChange).toHaveBeenCalledTimes(1);
    expect(m.isOpen()).toBe(false);
  });

  it('keys: ArrowDown / ArrowUp on the button open on the first / last; arrows wrap, Home / End; Escape closes to the button', () => {
    const { m } = mount();
    m.button.focus();
    press('ArrowUp');
    expect(document.activeElement).toBe(item(m, 'all'));
    press('ArrowDown');
    expect(document.activeElement).toBe(item(m, 'human'));
    press('ArrowUp');
    expect(document.activeElement).toBe(item(m, 'all'));
    press('Home');
    expect(document.activeElement).toBe(item(m, 'human'));
    press('End');
    expect(document.activeElement).toBe(item(m, 'all'));
    const esc = key('Escape');
    document.activeElement.dispatchEvent(esc);
    expect(esc.defaultPrevented).toBe(true);
    expect(m.isOpen()).toBe(false);
    expect(document.activeElement).toBe(m.button);
    press('ArrowDown');
    expect(document.activeElement).toBe(item(m, 'human'));
  });

  it('Tab, a click elsewhere or focus leaving close it without choosing', () => {
    const onChange = vi.fn();
    const { m, outside } = mount({ onChange });
    m.open();
    press('Tab');
    expect(m.isOpen()).toBe(false);
    m.open();
    // the click closes it, not the mousedown (the Stats page's backdrop
    // mousedown must still see it open)
    outside.dispatchEvent(new MouseEvent('mousedown', { bubbles: true }));
    expect(m.isOpen()).toBe(true);
    outside.dispatchEvent(new MouseEvent('click', { bubbles: true }));
    expect(m.isOpen()).toBe(false);
    m.open();
    outside.focus();
    expect(m.isOpen()).toBe(false);
    expect(onChange).not.toHaveBeenCalled();
  });

  it('focus comes back to the button already named for the new choice', () => {
    const { m } = mount({ value: 'human' });
    const names = [];
    m.button.addEventListener('focus', () => names.push(m.button.getAttribute('aria-label')));
    m.button.click();
    item(m, 'bots').click();
    expect(names).toEqual(['Games counted: Bot games']);
  });

  it('open({ returnFocusTo }): Escape or a choice focuses that control while it is shown, else the button', () => {
    const { m, outside } = mount({ value: 'bots' });
    m.open({ returnFocusTo: outside });
    press('Escape');
    expect(document.activeElement).toBe(outside);
    // remembered only until that close
    m.open();
    press('Escape');
    expect(document.activeElement).toBe(m.button);
    m.open({ returnFocusTo: outside });
    item(m, 'all').click();
    expect(document.activeElement).toBe(outside);
    // hidden by the time it closes: the button
    m.open({ returnFocusTo: outside });
    outside.hidden = true;
    press('Escape');
    expect(document.activeElement).toBe(m.button);
  });

  it('setValue shows a choice without onChange; an unknown value is ignored', () => {
    const onChange = vi.fn();
    const { m } = mount({ value: 'nope', onChange });
    expect(m.getValue()).toBe('human');
    m.setValue('bots');
    expect(checked(m)).toEqual(['bots']);
    expect(m.button.classList.contains('is-filtered')).toBe(true);
    m.setValue('x');
    expect(m.getValue()).toBe('bots');
    expect(onChange).not.toHaveBeenCalled();
  });
});

describe('the Showing line', () => {
  it('hidden at Human games; says what is shown otherwise, with Change', () => {
    const onChange = vi.fn();
    const line = createScopeFilterLine({ scope: 'human', onChange });
    expect(line.element.hidden).toBe(true);
    line.setScope('bots');
    expect(line.element.hidden).toBe(false);
    expect(line.element.querySelector('.scope-filter-line__text').textContent).toBe('Showing bot games');
    line.setScope('all');
    expect(line.element.querySelector('.scope-filter-line__text').textContent).toBe('Showing all games');
    const change = line.element.querySelector('button');
    expect(change).toBe(line.change);
    expect(change.textContent).toBe('Change');
    change.click();
    expect(onChange).toHaveBeenCalledTimes(1);
    line.setScope('human');
    expect(line.element.hidden).toBe(true);
  });
});
