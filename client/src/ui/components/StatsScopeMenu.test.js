/**
 * The Stats page's games-counted filter: a WAI-ARIA menu button whose
 * items are menuitemradio (All games / Human games / Bot games), the
 * button named for the current choice and filled when it is not All games.
 */
import { describe, it, expect, vi, afterEach } from 'vitest';
import { createStatsScopeMenu } from './StatsScopeMenu.js';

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
    const { m } = mount({ value: 'all' });
    expect(m.button.getAttribute('aria-haspopup')).toBe('menu');
    expect(m.button.getAttribute('aria-expanded')).toBe('false');
    expect(m.button.getAttribute('aria-controls')).toBe(m.menu.id);
    expect(m.button.getAttribute('aria-label')).toBe('Games counted: All games');
    expect(m.button.classList.contains('is-filtered')).toBe(false);
    expect(m.menu.getAttribute('role')).toBe('menu');
    expect(m.menu.getAttribute('aria-label')).toBe('Games counted');
    expect(m.menu.hidden).toBe(true);
    expect(items(m).map((i) => i.textContent.replace('✓', ''))).toEqual(['All games', 'Human games', 'Bot games']);
    expect(items(m).every((i) => i.tabIndex === -1)).toBe(true);
    expect(checked(m)).toEqual(['all']);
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
    expect(document.activeElement).toBe(item(m, 'bots'));
    press('ArrowDown');
    expect(document.activeElement).toBe(item(m, 'all'));
    press('ArrowUp');
    expect(document.activeElement).toBe(item(m, 'bots'));
    press('Home');
    expect(document.activeElement).toBe(item(m, 'all'));
    press('End');
    expect(document.activeElement).toBe(item(m, 'bots'));
    const esc = key('Escape');
    document.activeElement.dispatchEvent(esc);
    expect(esc.defaultPrevented).toBe(true);
    expect(m.isOpen()).toBe(false);
    expect(document.activeElement).toBe(m.button);
    press('ArrowDown');
    expect(document.activeElement).toBe(item(m, 'all'));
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

  it('setValue shows a choice without onChange; an unknown value is ignored', () => {
    const onChange = vi.fn();
    const { m } = mount({ value: 'nope', onChange });
    expect(m.getValue()).toBe('all');
    m.setValue('bots');
    expect(checked(m)).toEqual(['bots']);
    expect(m.button.classList.contains('is-filtered')).toBe(true);
    m.setValue('x');
    expect(m.getValue()).toBe('bots');
    expect(onChange).not.toHaveBeenCalled();
  });
});
