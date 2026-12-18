/**
 * Leaderboard rows: a player's avatar opens their profile over the page
 * (owner 2026-11-28, as iOS), mine included, never the population row's;
 * redraws (sort, scope reply) keep focus on it and the profile gives it back.
 */
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { showLeaderboardPage, updateLeaderboardPage, removeLeaderboardPage } from './LeaderboardPage.js';
import { showPlayerProfilePage, removePlayerProfilePage } from './ProfilePage.js';
import { setStatsScope, _resetStatsScopeForTests } from '../../state/statsScope.js';
import { openModalCount, clearToasts } from '../kit/index.js';

const row = (username, winRate, extra = {}) => ({
  username, profilePic: 5, customProfilePic: null, gamesPlayed: 10, winRate, pointsPerGame: 100, bidsPerGame: 3,
  tricksPerBid: 1, setRate: 10, drag: -5, avgHSI: 20, ...extra,
});
const ROWS = () => [
  row('kim', 60), row('Zach', 50, { customProfilePic: '/avatar/x/1.webp' }), row('hal', 40),
  row('Population', 45, { isPopulation: true }),
];
const button = (name) => [...document.querySelectorAll('.lb-avatar')].find((b) => b.parentElement.textContent === name);
const names = () => [...document.querySelectorAll('.lb-row')].map((r) => r.children[1].textContent);
const escape = () => document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true, cancelable: true }));

let socket;
const open = () => showLeaderboardPage(ROWS(), socket, 'human', { me: 'Zach' });
const profileOf = (username) => showPlayerProfilePage({ username, profilePic: 5, stats: {} }, socket, { scope: 'human', me: 'Zach' });

function memoryStorage() {
  const map = new Map();
  return { getItem: (k) => map.get(k) ?? null, setItem: (k, v) => map.set(k, String(v)), removeItem: (k) => map.delete(k), clear: () => map.clear() };
}

beforeEach(() => {
  vi.stubGlobal('localStorage', memoryStorage());
  vi.useFakeTimers();
  _resetStatsScopeForTests();
  document.body.innerHTML = '';
  socket = { emit: vi.fn(), on: vi.fn(), off: vi.fn() };
});
afterEach(() => {
  removePlayerProfilePage();
  removeLeaderboardPage();
  clearToasts();
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe('the leaderboard avatar button', () => {
  it('asks for that player\'s profile with the chosen scope; mine too', () => {
    setStatsScope('all');
    open();
    button('kim').click();
    button('Zach').click();
    expect(socket.emit.mock.calls).toEqual([
      ['getPlayerProfile', { username: 'kim', scope: 'all' }],
      ['getPlayerProfile', { username: 'Zach', scope: 'all' }],
    ]);
    expect(document.getElementById('leaderboardPageOverlay')).not.toBeNull();
  });

  it('is a named button with the picture; the name and the rest of the row open nothing', () => {
    open();
    expect(button('kim').tagName).toBe('BUTTON');
    expect(button('kim').type).toBe('button');
    expect(button('kim').getAttribute('aria-label')).toBe("kim's profile");
    expect(button('Zach').getAttribute('aria-label')).toBe('Your profile');
    const img = button('Zach').querySelector('img');
    expect([img.getAttribute('src'), img.alt, img.getAttribute('loading')]).toEqual(['/avatar/x/1.webp', '', 'lazy']);
    button('kim').nextElementSibling.click();
    button('kim').closest('tr').click();
    expect(socket.emit).not.toHaveBeenCalled();
    expect(document.getElementById('leaderboardPanel').textContent).not.toMatch(/view profile/i);
  });

  it('the population row has none', () => {
    open();
    const population = document.querySelector('.lb-row--population');
    expect(population.querySelector('button, img')).toBeNull();
    population.click();
    expect(socket.emit).not.toHaveBeenCalled();
    expect(document.querySelectorAll('.lb-avatar')).toHaveLength(3);
  });

  it('the profile opens over the page; Escape closes only it and focus is back on the avatar', () => {
    open();
    button('hal').click();
    expect(document.activeElement).toBe(button('hal'));
    profileOf('hal');
    expect(openModalCount()).toBe(2);
    escape();
    expect(document.getElementById('playerProfilePageOverlay')).toBeNull();
    expect(document.getElementById('leaderboardPageOverlay')).not.toBeNull();
    expect(document.activeElement).toBe(button('hal'));
    escape();
    expect(document.getElementById('leaderboardPageOverlay')).toBeNull();
  });

  it('my own profile from here has no Report or Block', () => {
    open();
    button('Zach').click();
    profileOf('Zach');
    expect(document.getElementById('playerBlockButton')).toBeNull();
    removePlayerProfilePage();
    profileOf('kim');
    expect(document.getElementById('playerBlockButton')).not.toBeNull();
  });

  it('a sort redraw keeps the same buttons, one request a click', () => {
    open();
    const before = button('kim');
    expect(names()).toEqual(['kim', 'Zach', 'Population', 'hal']);
    document.querySelector('.lb-col--winRate .lb-sort').click();
    expect(names()).toEqual(['hal', 'Population', 'Zach', 'kim']);
    expect(button('kim')).toBe(before);
    expect(document.activeElement).toBe(document.querySelector('.lb-col--winRate .lb-sort'));
    before.click();
    expect(socket.emit).toHaveBeenCalledTimes(1);
    // a fresh page builds its own
    removeLeaderboardPage();
    open();
    expect(button('kim')).not.toBe(before);
  });

  it('a late reply keeps focus on the avatar and points it at the new picture; a player gone leaves it to the filter button', () => {
    open();
    button('hal').focus();
    updateLeaderboardPage([row('hal', 90, { profilePic: 7 }), row('kim', 10)], 'human');
    expect(document.activeElement).toBe(button('hal'));
    expect(button('hal').querySelector('img').getAttribute('src')).toBe('assets/avatars/v1/profile7.webp');
    updateLeaderboardPage([row('kim', 10)], 'human');
    expect(document.activeElement).toBe(document.querySelector('#leaderboardPageModal .stats-scope-btn'));
  });

  it('a redraw under the open profile: focus returns to the avatar, or into the page when that player left', () => {
    open();
    button('hal').click();
    profileOf('hal');
    const inProfile = document.activeElement;
    updateLeaderboardPage([row('hal', 90), row('kim', 10)], 'human');
    expect(document.activeElement).toBe(inProfile);
    escape();
    expect(document.activeElement).toBe(button('hal'));

    button('hal').click();
    profileOf('hal');
    updateLeaderboardPage([row('kim', 10)], 'human');
    escape();
    expect(document.getElementById('leaderboardPageModal').contains(document.activeElement)).toBe(true);
  });

  it('a scope switched on the profile is the page\'s too (one choice per device)', () => {
    open();
    button('kim').click();
    profileOf('kim');
    document.querySelector('#playerProfilePageModal [role="radio"][data-scope="bots"]').click();
    vi.advanceTimersByTime(1000);
    const sent = socket.emit.mock.calls.slice(1);
    expect(sent).toContainEqual(['getPlayerProfile', { username: 'kim', scope: 'bots' }]);
    expect(sent).toContainEqual(['getLeaderboard', { scope: 'bots' }]);
    expect(sent).toHaveLength(2);
    expect(document.querySelector('#leaderboardPageModal [role="menuitemradio"][aria-checked="true"]').dataset.scope).toBe('bots');
    expect(document.querySelector('#leaderboardPageModal .scope-filter-line').hidden).toBe(false);
    // closed, it hears nothing more
    removePlayerProfilePage();
    removeLeaderboardPage();
    setStatsScope('all');
    vi.advanceTimersByTime(1000);
    expect(socket.emit).toHaveBeenCalledTimes(3);
  });

  it('is a 44 px target laid out as the 24 px picture', () => {
    const css = readFileSync(resolve(process.cwd(), 'client/styles/screens.css'), 'utf8');
    const rule = css.slice(css.indexOf('\n.lb-avatar {'), css.indexOf('}', css.indexOf('\n.lb-avatar {')));
    expect(rule).toContain('width: var(--hit-target)');
    expect(rule).toContain('height: var(--hit-target)');
    expect(rule).toContain('margin: calc((24px - var(--hit-target)) / 2)');
  });
});
