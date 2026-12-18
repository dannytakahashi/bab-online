/**
 * The stats scope on the Leaderboard, Records and Profile views: the main
 * room asks with the device's choice, the control re-asks with the new
 * scope (saved per device, shared by every view), the view waits
 * (aria-busy) and is updated in place by the reply (the modal stays,
 * focus stays on the control), an empty Bot games view says why. The
 * Stats page's control is the header's filter menu (StatsScopeMenu.js,
 * 2026-12-18); the profile keeps its segmented control.
 */
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';
import { showMainRoom, removeMainRoom } from './MainRoom.js';
import {
  showLeaderboardPage, updateLeaderboardPage, leaderboardRequestFailed, updateRecordsPage, recordsRequestFailed, removeLeaderboardPage, LEADERBOARD_MIN_NOTE,
  STATS_REQUEST_TIMEOUT_MS,
} from './LeaderboardPage.js';
import { periodCounts, RECORDS_LOADING, RECORDS_FAILED } from './RecordsPage.js';
import { openRecords, closeRecords, recordsTab, leaderboardTab } from '../../testing/recordsPage.js';
import {
  showProfilePage, showPlayerProfilePage, updateProfileStats, updatePlayerProfileStats, profileStatsRequestFailed,
  removeProfilePage, removePlayerProfilePage,
} from './ProfilePage.js';
import { clearToasts } from '../kit/index.js';
import { STATS_SCOPE_KEY, BOT_STATS_EMPTY_NOTE, getStatsScope, _resetStatsScopeForTests } from '../../state/statsScope.js';

function fakeSocket() {
  const sent = [];
  return {
    sent,
    emit: vi.fn((event, data) => sent.push([event, data])),
    on: vi.fn(),
    off: vi.fn(),
    emitted: (e) => sent.filter(([n]) => n === e).map(([, d]) => d),
  };
}

const radio = (root, scope) => root.querySelector(`[role="radio"][data-scope="${scope}"]`);
const checkedIn = (root) => [...root.querySelectorAll('[role="radio"][data-scope][aria-checked="true"]')].map((r) => r.dataset.scope);
// the Stats page's filter menu
const scopeButton = () => document.querySelector('#leaderboardPageModal .stats-scope-btn');
const scopeItem = (scope) => document.querySelector(`#leaderboardPageModal [role="menuitemradio"][data-scope="${scope}"]`);
const pageScope = () => [...document.querySelectorAll('#leaderboardPageModal [role="menuitemradio"][aria-checked="true"]')].map((r) => r.dataset.scope);
const pick = (scope) => {
  scopeButton().click();
  scopeItem(scope).click();
};
const scopeLine = () => document.querySelector('#leaderboardPageModal .scope-filter-line');

const row = (username, gamesPlayed, extra = {}) => ({
  username, profilePic: 1, customProfilePic: null, gamesPlayed, winRate: 50, pointsPerGame: 100, bidsPerGame: 3,
  tricksPerBid: 1, setRate: 10, drag: -5, faultsPerGame: 0, avgHSI: 20, ...extra,
});

// Node 25+ ships its own global localStorage (unusable without
// --localstorage-file) that shadows jsdom's, so provide a plain one
function memoryStorage() {
  const map = new Map();
  return {
    getItem: (k) => (map.has(k) ? map.get(k) : null),
    setItem: (k, v) => map.set(k, String(v)),
    removeItem: (k) => map.delete(k),
    clear: () => map.clear(),
  };
}

let socket;

beforeEach(() => {
  socket = fakeSocket();
  _resetStatsScopeForTests();
  vi.stubGlobal('localStorage', memoryStorage());
  vi.useFakeTimers();
});

afterEach(() => {
  vi.useRealTimers();
  removeMainRoom();
  removeLeaderboardPage();
  closeRecords();
  removeProfilePage();
  removePlayerProfilePage();
  clearToasts();
  document.body.replaceChildren();
  vi.unstubAllGlobals();
  _resetStatsScopeForTests();
});

describe('the main room asks with the device\'s scope', () => {
  const nav = (label) => [...document.querySelectorAll('nav.screen-nav button')].find((b) => b.textContent === label);

  it('human by default, the saved choice after a switch', () => {
    showMainRoom({ onlineCount: 1 }, socket, 'Bea');
    nav('Leaderboard').click();
    document.getElementById('mainRoomProfileButton').click();
    expect(socket.sent).toEqual([['getLeaderboard', { scope: 'human' }], ['getProfile', { scope: 'human' }]]);
    localStorage.setItem(STATS_SCOPE_KEY, 'bots');
    nav('Leaderboard').click();
    expect(socket.emitted('getLeaderboard').pop()).toEqual({ scope: 'bots' });
  });
});

describe('Leaderboard', () => {
  it('says under the table that players appear after 5 games (the server leaves out fewer)', () => {
    showLeaderboardPage([row('ann', 5), row('Population', 4, { isPopulation: true })], socket, 'human');
    const note = document.querySelector('#leaderboardPageModal .lb-min-note');
    expect(note?.textContent).toBe('Players appear in the standings after 5 games.');
    expect(LEADERBOARD_MIN_NOTE).toBe(note.textContent);
    // after the table, not inside the scope region a switch dims
    expect(document.getElementById('leaderboardRegion').contains(note)).toBe(false);
  });

  it('the filter menu in the header (Human games checked); a choice saves, waits, re-asks once and updates in place', () => {
    showLeaderboardPage([row('ann', 4), row('Population', 4, { isPopulation: true })], socket, 'human');
    const dialog = document.getElementById('leaderboardPageModal');
    expect(dialog.querySelector('[role="radiogroup"]:not(.view-tabs)')).toBeNull();
    expect(pageScope()).toEqual(['human']);
    const region = document.getElementById('leaderboardRegion');
    const menu = dialog.querySelector('[role="menu"]');
    expect(menu.getAttribute('aria-controls')).toBe('leaderboardRegion');

    scopeButton().click();
    scopeItem('bots').click();
    expect(localStorage.getItem(STATS_SCOPE_KEY)).toBe('bots');
    expect(region.getAttribute('aria-busy')).toBe('true');
    expect(socket.sent).toEqual([]);
    vi.advanceTimersByTime(200);
    expect(socket.sent).toEqual([['getLeaderboard', { scope: 'bots' }]]);

    expect(updateLeaderboardPage([row('cat', 7)], 'bots')).toBe(true);
    expect(document.getElementById('leaderboardPageModal')).toBe(dialog);
    expect(region.hasAttribute('aria-busy')).toBe(false);
    expect([...dialog.querySelectorAll('.lb-player span')].map((s) => s.textContent)).toEqual(['cat']);
    expect(document.activeElement).toBe(scopeButton());
  });

  it('an empty Bot games view says bot games count from now on; Human games keeps its message', () => {
    showLeaderboardPage([], socket, 'bots');
    expect(document.querySelector('.lb-empty').textContent).toBe(BOT_STATS_EMPTY_NOTE);
    pick('human');
    updateLeaderboardPage([], 'human');
    expect(document.querySelector('.lb-empty').textContent).toBe('No players have completed games yet.');
  });

  it('keeps the sort across a switch', () => {
    showLeaderboardPage([row('ann', 4), row('bob', 9)], socket, 'human');
    document.querySelector('.lb-col--gamesPlayed .lb-sort').click();
    updateLeaderboardPage([row('cat', 1), row('dan', 3)], 'all');
    expect([...document.querySelectorAll('.lb-player span')].map((s) => s.textContent)).toEqual(['dan', 'cat']);
    expect(pageScope()).toEqual(['all']);
  });

  it('a failed request stops the wait; with no page open an update does nothing', () => {
    showLeaderboardPage([], socket, 'human');
    pick('all');
    const region = document.getElementById('leaderboardRegion');
    expect(region.getAttribute('aria-busy')).toBe('true');
    leaderboardRequestFailed();
    expect(region.hasAttribute('aria-busy')).toBe(false);
    removeLeaderboardPage();
    expect(updateLeaderboardPage([], 'all')).toBe(false);
    // a pending request is cancelled with the page
    vi.advanceTimersByTime(500);
    expect(socket.sent).toEqual([]);
  });

  it('arrow keys move through the menu without choosing; Enter on one sends one request', () => {
    showLeaderboardPage([], socket, 'human');
    const press = (key) => document.activeElement.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true }));
    scopeButton().focus();
    press('ArrowDown');
    expect(document.activeElement).toBe(scopeItem('human'));
    press('ArrowDown');
    press('ArrowDown');
    expect(document.activeElement).toBe(scopeItem('all'));
    vi.advanceTimersByTime(500);
    expect(socket.sent).toEqual([]);
    document.activeElement.click(); // Enter / Space on a button
    vi.advanceTimersByTime(200);
    expect(socket.sent).toEqual([['getLeaderboard', { scope: 'all' }]]);
    expect(getStatsScope()).toBe('all');
  });

  it('Human games shows no line and an outlined button; another choice fills it and says what is shown, Change opens the menu', () => {
    showLeaderboardPage([], socket, 'human');
    expect(scopeLine().hidden).toBe(true);
    expect(scopeButton().classList.contains('is-filtered')).toBe(false);
    expect(scopeButton().getAttribute('aria-label')).toBe('Games counted: Human games');
    pick('bots');
    expect(scopeLine().hidden).toBe(false);
    expect(scopeLine().textContent).toBe('Showing bot gamesChange');
    expect(scopeButton().classList.contains('is-filtered')).toBe(true);
    expect(scopeButton().getAttribute('aria-label')).toBe('Games counted: Bot games');
    const change = scopeLine().querySelector('button');
    expect(change.getAttribute('aria-label')).toBe('Change games counted');
    change.click();
    expect(scopeButton().getAttribute('aria-expanded')).toBe('true');
    expect(document.activeElement).toBe(scopeItem('bots'));
    scopeItem('all').click();
    expect(scopeLine().querySelector('.scope-filter-line__text').textContent).toBe('Showing all games');
    // a reply for another scope (a profile's switch) moves the line too
    updateLeaderboardPage([], 'human');
    expect(scopeLine().hidden).toBe(true);
    // opened on a saved choice: the line is there from the start
    removeLeaderboardPage();
    showLeaderboardPage([], socket, 'all');
    expect(scopeLine().hidden).toBe(false);
    expect(scopeButton().classList.contains('is-filtered')).toBe(true);
  });

  it('Escape with the menu open closes the menu, not the page', () => {
    showLeaderboardPage([], socket, 'human');
    scopeButton().click();
    document.activeElement.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true, cancelable: true }));
    expect(document.getElementById('leaderboardPageModal')).not.toBeNull();
    expect(scopeButton().getAttribute('aria-expanded')).toBe('false');
    expect(document.activeElement).toBe(scopeButton());
    document.activeElement.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true, cancelable: true }));
    expect(document.getElementById('leaderboardPageModal')).toBeNull();
  });

  it('a tap on the backdrop with the menu open closes the menu, not the page; the next one closes the page', () => {
    showLeaderboardPage([], socket, 'human');
    const backdrop = document.getElementById('leaderboardPageOverlay');
    const tap = () => {
      backdrop.dispatchEvent(new MouseEvent('mousedown', { bubbles: true }));
      backdrop.dispatchEvent(new MouseEvent('click', { bubbles: true }));
    };
    scopeButton().click();
    tap();
    expect(scopeButton().getAttribute('aria-expanded')).toBe('false');
    expect(document.getElementById('leaderboardPageModal')).not.toBeNull();
    tap();
    expect(document.getElementById('leaderboardPageModal')).toBeNull();
  });

  it('opened from Change: Escape goes back to Change; choosing Human games (the line hides) goes to the filter button', () => {
    showLeaderboardPage([], socket, 'bots');
    const change = scopeLine().querySelector('button');
    change.click();
    expect(document.activeElement).toBe(scopeItem('bots'));
    document.activeElement.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true, cancelable: true }));
    expect(document.activeElement).toBe(change);
    change.click();
    scopeItem('all').click();
    expect(document.activeElement).toBe(change);
    change.click();
    scopeItem('human').click();
    expect(scopeLine().hidden).toBe(true);
    expect(document.activeElement).toBe(scopeButton());
  });
});

describe('Records', () => {
  const rec = { score: 900, players: ['Cat', '🤖 Mary'] };
  const period = { highestScore: rec, lowestScore: rec, biggestWin: null, mostBags: null, leastBags: null };

  it('the filter menu in the header; a choice re-asks and swaps the body in place; bot names show as text', () => {
    openRecords({ allTime: null, thisYear: null, thisMonth: null }, 3, socket, 'human');
    const dialog = document.getElementById('leaderboardPageModal');
    expect(pageScope()).toEqual(['human']);
    pick('bots');
    vi.advanceTimersByTime(200);
    expect(socket.emitted('getRecords')).toEqual([{ scope: 'human' }, { scope: 'bots' }]); // the view's first request, then the switch
    const region = document.getElementById('recordsRegion');
    expect(region.getAttribute('aria-busy')).toBe('true');
    expect(updateRecordsPage({ allTime: period, thisYear: period, thisMonth: period }, 2, 'bots')).toBe(true);
    expect(document.getElementById('leaderboardPageModal')).toBe(dialog);
    expect(region.hasAttribute('aria-busy')).toBe(false);
    expect(region.querySelector('.records-total').textContent).toBe('2 games played');
    expect(region.querySelector('.record__sub').textContent).toBe('Cat & 🤖 Mary');
    // one game: singular (owner 2026-11-13, "1 games played")
    updateRecordsPage({ allTime: period, thisYear: period, thisMonth: period }, 1, 'bots');
    expect(region.querySelector('.records-total').textContent).toBe('1 game played');
    expect(region.querySelector('.scope-note')).toBeNull();
  });

  it('an empty Bot games view says bot games count from now on', () => {
    openRecords({ allTime: null, thisYear: null, thisMonth: null }, 0, socket, 'bots');
    expect(document.querySelector('#recordsRegion .scope-note').textContent).toBe(BOT_STATS_EMPTY_NOTE);
    pick('human');
    updateRecordsPage({ allTime: null, thisYear: null, thisMonth: null }, 0, 'human');
    expect(document.querySelector('#recordsRegion .scope-note')).toBeNull();
  });

  // owner 2026-11-14: "the total number of games played doesn't change when selecting this year or this month"
  const counts = () => [...document.querySelectorAll('#recordsRegion .records-box')].map((box) => [
    box.querySelector('.records-box__title').textContent,
    box.querySelector('.records-box__count')?.textContent ?? null,
  ]);

  it('periodGames: each box says its own period\'s count; no overall line repeating All Time', () => {
    openRecords({ allTime: period, thisYear: period, thisMonth: period }, 101, socket, 'human', { allTime: 101, thisYear: 40, thisMonth: 1 });
    expect(counts()).toEqual([['All Time', '101 games played'], ['This Year', '40 games played'], ['This Month', '1 game played']]);
    expect(document.querySelector('#recordsRegion .records-total')).toBeNull();
    // the count is the bold number, then the words
    expect(document.querySelector('#recordsRegion .records-box__count strong').textContent).toBe('101');
    // a scope switch swaps in that scope's counts
    pick('all');
    vi.advanceTimersByTime(200);
    updateRecordsPage({ allTime: period, thisYear: period, thisMonth: null }, 1234, 'all', { allTime: 1234, thisYear: 3, thisMonth: 0 });
    expect(counts()).toEqual([['All Time', `${(1234).toLocaleString()} games played`], ['This Year', '3 games played'], ['This Month', '0 games played']]);
    expect(document.querySelector('#recordsRegion .records-total')).toBeNull();
  });

  it('a reply without periodGames keeps the one all-time line and no box counts', () => {
    openRecords({ allTime: period, thisYear: period, thisMonth: period }, 7, socket, 'human');
    expect(document.querySelector('#recordsRegion .records-total').textContent).toBe('7 games played');
    expect(counts().every(([, c]) => c === null)).toBe(true);
    // a malformed periodGames is treated as absent, a bad count alone is hidden
    updateRecordsPage({ allTime: period, thisYear: period, thisMonth: period }, 7, 'human', 'nope');
    expect(document.querySelector('#recordsRegion .records-total').textContent).toBe('7 games played');
    updateRecordsPage({ allTime: period, thisYear: period, thisMonth: period }, 7, 'human', { allTime: 7, thisYear: -1, thisMonth: '2' });
    expect(counts()).toEqual([['All Time', '7 games played'], ['This Year', null], ['This Month', null]]);
    expect(document.querySelector('#recordsRegion .records-total')).toBeNull();
  });

  it('periodCounts keeps only non-negative integers', () => {
    expect(periodCounts({ allTime: 3, thisYear: 2, thisMonth: 0 })).toEqual({ allTime: 3, thisYear: 2, thisMonth: 0 });
    expect(periodCounts(undefined)).toEqual({ allTime: null, thisYear: null, thisMonth: null });
    expect(periodCounts({ allTime: 1.5, thisYear: null, thisMonth: '4' })).toEqual({ allTime: null, thisYear: null, thisMonth: null });
  });

  it('the bot-games note reads the scope\'s all-time count (periodGames.allTime, else totalGames)', () => {
    openRecords({ allTime: null, thisYear: null, thisMonth: null }, 0, socket, 'bots', { allTime: 0, thisYear: 0, thisMonth: 0 });
    expect(document.querySelector('#recordsRegion .scope-note').textContent).toBe(BOT_STATS_EMPTY_NOTE);
    updateRecordsPage({ allTime: period, thisYear: null, thisMonth: null }, 2, 'bots', { allTime: 2, thisYear: 0, thisMonth: 0 });
    expect(document.querySelector('#recordsRegion .scope-note')).toBeNull();
    updateRecordsPage({ allTime: null, thisYear: null, thisMonth: null }, undefined, 'bots', { allTime: 0, thisYear: 0, thisMonth: 0 });
    expect(document.querySelector('#recordsRegion .scope-note').textContent).toBe(BOT_STATS_EMPTY_NOTE);
  });

  it('the choice is shared: switching in Records opens the Leaderboard on the same scope', () => {
    openRecords({ allTime: null, thisYear: null, thisMonth: null }, 0, socket, 'human');
    pick('all');
    recordsRequestFailed();
    closeRecords();
    showLeaderboardPage([], socket);
    expect(pageScope()).toEqual(['all']);
  });
});

describe('the Leaderboard page\'s two views (2026-11-28)', () => {
  const rec = { score: 900, players: ['Cat', 'Dan'] };
  const period = { highestScore: rec, lowestScore: rec, biggestWin: null, mostBags: null, leastBags: null };
  const all = { allTime: period, thisYear: period, thisMonth: period };
  const region = () => document.getElementById('recordsRegion');
  const retry = () => document.getElementById('recordsRetryButton');
  const open = () => showLeaderboardPage([row('ann', 5)], socket, 'human');

  it('the tabs are the header, in place of a title (the dialog is named Stats), one row with the filter and Close', () => {
    open();
    const dialog = document.getElementById('leaderboardPageModal');
    expect(dialog.querySelector('.kit-modal__title')).toBeNull();
    expect(dialog.hasAttribute('aria-labelledby')).toBe(false);
    expect(dialog.getAttribute('aria-label')).toBe('Stats');
    const header = dialog.querySelector('.kit-modal__header');
    expect(header.querySelector('.view-tabs')).not.toBeNull();
    expect(header.querySelector('.stats-scope-btn')).not.toBeNull();
    expect(header.querySelector('.kit-modal__close').getAttribute('aria-label')).toBe('Close stats');
    // the order a keyboard meets them: Leaderboard, the filter, Close
    expect([...header.querySelectorAll('button')].filter((b) => b.tabIndex === 0).map((b) => b.dataset.tab || b.getAttribute('aria-label')))
      .toEqual(['leaderboard', 'Games counted: Human games', 'Close stats']);
    // focus starts on the tabs
    expect(document.activeElement).toBe(leaderboardTab());
    recordsTab().click();
    expect(dialog.getAttribute('aria-label')).toBe('Stats');
  });

  it('Leaderboard first; Records asks once, the first time it is chosen, with the shared scope', () => {
    open();
    const group = document.querySelector('.view-tabs');
    expect(group.getAttribute('role')).toBe('radiogroup');
    expect(group.getAttribute('aria-label')).toBe('Statistics view');
    expect([...group.children].map((b) => [b.textContent, b.getAttribute('role'), b.getAttribute('aria-checked'), b.tabIndex]))
      .toEqual([['Leaderboard', 'radio', 'true', 0], ['Records', 'radio', 'false', -1]]);
    expect(document.getElementById('recordsPanel').hidden).toBe(true);
    expect(socket.sent).toEqual([]);

    recordsTab().click();
    expect(socket.sent).toEqual([['getRecords', { scope: 'human' }]]);
    expect(document.getElementById('leaderboardPanel').hidden).toBe(true);
    expect(document.getElementById('recordsPanel').hidden).toBe(false);
    expect(region().textContent).toBe(RECORDS_LOADING);
    expect(region().getAttribute('aria-busy')).toBe('true');
    recordsTab().click(); // while it waits: no second request
    expect(socket.sent).toHaveLength(1);
    expect(updateRecordsPage(all, 7, 'human')).toBe(true);
    expect(region().querySelector('.record__value').textContent).toBe('900 pts');
    expect(region().hasAttribute('aria-busy')).toBe(false);

    leaderboardTab().click();
    recordsTab().click();
    expect(socket.sent).toHaveLength(1); // both are known
    expect(document.querySelector('.lb-player span').textContent).toBe('ann');
  });

  it('the arrow keys, Home and End move and choose, as the results tabs; the scope menu points at the view on screen', () => {
    open();
    const scope = document.querySelector('#leaderboardPageModal [role="menu"]');
    const press = (key) => document.activeElement.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true }));
    leaderboardTab().focus();
    press('ArrowRight');
    expect(document.activeElement).toBe(recordsTab());
    expect(scope.getAttribute('aria-controls')).toBe('recordsRegion');
    press('ArrowRight');
    expect(document.activeElement).toBe(leaderboardTab());
    expect(scope.getAttribute('aria-controls')).toBe('leaderboardRegion');
    press('End');
    expect(recordsTab().getAttribute('aria-checked')).toBe('true');
    press('Home');
    expect(leaderboardTab().getAttribute('aria-checked')).toBe('true');
  });

  it('a switch asks the view on screen; the other one is asked when it is chosen next', () => {
    open();
    recordsTab().click();
    updateRecordsPage(all, 7, 'human');
    socket.sent.length = 0;
    pick('bots');
    vi.advanceTimersByTime(200);
    expect(socket.sent).toEqual([['getRecords', { scope: 'bots' }]]);
    updateRecordsPage(all, 2, 'bots');
    leaderboardTab().click();
    expect(socket.sent.at(-1)).toEqual(['getLeaderboard', { scope: 'bots' }]);
    expect(document.getElementById('leaderboardRegion').getAttribute('aria-busy')).toBe('true');
    updateLeaderboardPage([row('cat', 7)], 'bots');
    expect(document.querySelector('.lb-player span').textContent).toBe('cat');
    recordsTab().click();
    expect(socket.sent).toHaveLength(2);
  });

  it('a first request that fails says so and Try again asks again, keeping the focus on the page', () => {
    open();
    recordsTab().click();
    recordsRequestFailed();
    expect(region().textContent).toContain(RECORDS_FAILED);
    expect(region().hasAttribute('aria-busy')).toBe(false);
    retry().focus();
    retry().click();
    expect(socket.emitted('getRecords')).toEqual([{ scope: 'human' }, { scope: 'human' }]);
    expect(region().contains(document.activeElement)).toBe(true);
    recordsRequestFailed();
    expect(document.activeElement).toBe(retry());
    // choosing the tab again asks too
    leaderboardTab().click();
    recordsTab().click();
    expect(socket.emitted('getRecords')).toHaveLength(3);
    updateRecordsPage(all, 7, 'human');
    expect(retry()).toBeNull();
  });

  it('a reply that never comes (a dropped connection) ends the wait; a failed switch keeps the old records', () => {
    open();
    recordsTab().click();
    vi.advanceTimersByTime(STATS_REQUEST_TIMEOUT_MS);
    expect(retry()).not.toBeNull();
    retry().click();
    updateRecordsPage(all, 7, 'human');
    pick('all');
    vi.advanceTimersByTime(200 + STATS_REQUEST_TIMEOUT_MS);
    expect(region().hasAttribute('aria-busy')).toBe(false);
    expect(region().querySelector('.record__value').textContent).toBe('900 pts');
    // the leaderboard's wait ends the same way
    leaderboardTab().click();
    expect(document.getElementById('leaderboardRegion').getAttribute('aria-busy')).toBe('true');
    vi.advanceTimersByTime(STATS_REQUEST_TIMEOUT_MS);
    expect(document.getElementById('leaderboardRegion').hasAttribute('aria-busy')).toBe(false);
  });

  it('a request the emit gate refuses (offline) does not wait', () => {
    socket.emit = vi.fn(() => false);
    open();
    recordsTab().click();
    expect(retry()).not.toBeNull();
  });

  it('records that come with the page closed open nothing', () => {
    open();
    recordsTab().click();
    removeLeaderboardPage();
    expect(updateRecordsPage(all, 7, 'human')).toBe(false);
    expect(document.querySelector('.kit-modal')).toBeNull();
  });

  it('closing puts the focus back on the Leaderboard button, through a reconnect\'s rebuild too', () => {
    showMainRoom({ onlineCount: 1 }, socket, 'Bea');
    const button = document.getElementById('mainRoomLeaderboardButton');
    button.focus();
    open();
    recordsTab().click();
    showMainRoom({ onlineCount: 2 }, socket, 'Bea');
    document.querySelector('#leaderboardPageModal .kit-modal__close').click();
    expect(document.activeElement).toBe(button);
  });
});

describe('Profile', () => {
  it('own profile: the control above the grid; a switch asks getProfile {scope} and replaces only the grid', () => {
    showProfilePage({ username: 'me', profilePic: 3, stats: { gamesPlayed: 2, wins: 1 } }, socket, 'human');
    const dialog = document.getElementById('profilePageModal');
    const hero = dialog.querySelector('.profile-hero');
    const signOut = dialog.querySelector('.profile-signout');
    expect(checkedIn(dialog)).toEqual(['human']);
    radio(dialog, 'bots').focus();
    radio(dialog, 'bots').click();
    vi.advanceTimersByTime(200);
    expect(socket.emitted('getProfile')).toEqual([{ scope: 'bots' }]);
    expect(updateProfileStats({ username: 'me', stats: { gamesPlayed: 0 } }, 'bots')).toBe(true);
    expect(document.getElementById('profilePageModal')).toBe(dialog);
    expect(dialog.querySelector('.profile-hero')).toBe(hero);
    expect(dialog.querySelector('.profile-signout')).toBe(signOut);
    expect(document.querySelector('#profileStatsRegion .scope-note').textContent).toBe(BOT_STATS_EMPTY_NOTE);
    expect(document.activeElement).toBe(radio(dialog, 'bots'));
    updateProfileStats({ username: 'me', stats: { gamesPlayed: 5, wins: 5 } }, 'bots');
    expect(document.querySelector('#profileStatsRegion .scope-note')).toBeNull();
    expect(document.querySelector('#profileStatsRegion .stat__value').textContent).toBe('5');
    // another account's profile is never written into this one
    expect(updateProfileStats({ username: 'other', stats: {} }, 'bots')).toBe(false);
  });

  it('another player: getPlayerProfile {username, scope}; the reply for that player updates in place', () => {
    showPlayerProfilePage({ username: 'ann', profilePic: 3, stats: { gamesPlayed: 4 } }, socket, { scope: 'human' });
    const dialog = document.getElementById('playerProfilePageModal');
    const block = document.getElementById('playerBlockButton');
    radio(dialog, 'all').click();
    vi.advanceTimersByTime(200);
    expect(socket.emitted('getPlayerProfile')).toEqual([{ username: 'ann', scope: 'all' }]);
    expect(document.getElementById('playerProfileStatsRegion').getAttribute('aria-busy')).toBe('true');
    expect(updatePlayerProfileStats({ username: 'bob', stats: {} }, 'all')).toBe(false);
    profileStatsRequestFailed();
    expect(document.getElementById('playerProfileStatsRegion').hasAttribute('aria-busy')).toBe(false);
    expect(updatePlayerProfileStats({ username: 'ann', stats: { gamesPlayed: 9 } }, 'all')).toBe(true);
    expect(document.getElementById('playerBlockButton')).toBe(block);
    expect(document.querySelector('#playerProfileStatsRegion .stat__value').textContent).toBe('9');
  });

  it('opens on the device\'s choice when no scope is given', () => {
    localStorage.setItem(STATS_SCOPE_KEY, 'bots');
    showPlayerProfilePage({ username: 'ann', profilePic: 3, stats: {} }, socket);
    expect(checkedIn(document)).toEqual(['bots']);
    expect(document.querySelector('#playerProfileStatsRegion .scope-note').textContent).toBe(BOT_STATS_EMPTY_NOTE);
  });
});
