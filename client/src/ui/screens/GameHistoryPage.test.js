/**
 * The Game history page (owner 2026-11-28): the list, one game's score
 * sheet in the owner's column order, one hand's tricks; what it asks the
 * server and when; failures; and the own profile's way in.
 */
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest';
import {
  showGameHistoryPage, updateGameHistory, updateGameDetail, gameHistoryRequestFailed, closeGameHistoryPage, isGameHistoryOpen, HISTORY_EMPTY_NOTE,
} from './GameHistoryPage.js';
import { showProfilePage, showPlayerProfilePage, removeProfilePage, removePlayerProfilePage } from './ProfilePage.js';
import { showMainRoom, removeMainRoom } from './MainRoom.js';
import { _resetStatsScopeForTests } from '../../state/statsScope.js';
import { historyGame, historyRow } from '../../testing/historyGame.js';

const makeSocket = () => ({ emit: vi.fn() });
const page = () => document.querySelector('.history-modal');
const texts = (sel, root = page()) => [...root.querySelectorAll(sel)].map((n) => n.textContent);
const rowsOf = (n, start = 0) => Array.from({ length: n }, (_, i) => historyRow({ gameId: `g${start + i}`, completedAt: 2000000 - (start + i) * 1000 }));

function memoryStorage() {
  const map = new Map();
  return { getItem: (k) => (map.has(k) ? map.get(k) : null), setItem: (k, v) => map.set(k, String(v)), removeItem: (k) => map.delete(k), clear: () => map.clear() };
}

beforeEach(() => {
  _resetStatsScopeForTests();
  vi.stubGlobal('localStorage', memoryStorage());
});

afterEach(() => {
  closeGameHistoryPage();
  removeProfilePage();
  removePlayerProfilePage();
  document.body.replaceChildren();
  vi.unstubAllGlobals();
});

/** The page open on the fixture game's score sheet. */
function openSheet(socket = makeSocket()) {
  showGameHistoryPage(socket);
  updateGameHistory({ success: true, games: [historyRow()], more: false });
  page().querySelector('.history-game').click();
  updateGameDetail({ success: true, gameId: 'g-1', game: historyGame() });
  return socket;
}

describe('the list', () => {
  it('asks for the first games when it opens and lists them newest first', () => {
    const socket = makeSocket();
    showGameHistoryPage(socket);
    expect(socket.emit).toHaveBeenCalledWith('getGameHistory', {});
    expect(page().querySelector('.history-note').textContent).toBe('Loading…');
    updateGameHistory({ success: true, games: [historyRow(), historyRow({ gameId: 'g-0', position: 1 })], more: false });
    expect(texts('.history-game__result')).toEqual(['Won', 'Lost']);
    expect(texts('.history-game__score')).toEqual(['31 – −30', '−30 – 31']);
    expect(texts('.history-game__with')).toEqual(['with dee', 'with cy']);
    expect(texts('.history-game__vs')).toEqual(['vs cy & al', 'vs bo & dee']);
    expect(page().querySelector('.history-game').getAttribute('aria-label')).toContain('Won 31 to -30, with dee against cy and al. Open game');
    expect(page().querySelector('#gameHistoryMore')).toBeNull();
  });

  it('says so when there is nothing yet', () => {
    showGameHistoryPage(makeSocket());
    updateGameHistory({ success: true, games: [], more: false });
    expect(page().querySelector('.history-note').textContent).toBe(HISTORY_EMPTY_NOTE);
    expect(page().querySelector('.history-list')).toBeNull();
  });

  it('Show more asks for the games before the last one and adds them', () => {
    const socket = makeSocket();
    showGameHistoryPage(socket);
    updateGameHistory({ success: true, games: rowsOf(20), more: true });
    const more = page().querySelector('#gameHistoryMore');
    more.focus();
    more.click();
    const before = 2000000 - 19 * 1000;
    expect(socket.emit).toHaveBeenLastCalledWith('getGameHistory', { before });
    // a second click while it loads asks nothing more
    page().querySelector('#gameHistoryMore').click();
    expect(socket.emit).toHaveBeenCalledTimes(2);
    // a page for another place in the list is dropped
    updateGameHistory({ success: true, games: rowsOf(3, 50), more: true, before: 123 });
    expect(page().querySelectorAll('.history-game')).toHaveLength(20);
    updateGameHistory({ success: true, games: rowsOf(5, 20), more: false, before });
    expect(page().querySelectorAll('.history-game')).toHaveLength(25);
    expect(page().querySelector('#gameHistoryMore')).toBeNull();
    // the reader's place: the first new row
    expect(document.activeElement.dataset.gameId).toBe('g20');
  });

  it('a failure offers Try again, which asks again', () => {
    const socket = makeSocket();
    showGameHistoryPage(socket);
    updateGameHistory({ success: false, message: 'Database error' });
    expect(page().querySelector('.history-note.is-error')).not.toBeNull();
    [...page().querySelectorAll('button')].find((b) => b.textContent === 'Try again').click();
    expect(socket.emit).toHaveBeenCalledTimes(2);
    expect(socket.emit).toHaveBeenLastCalledWith('getGameHistory', {});
    // a refused request (the rate limit) is a failure too
    gameHistoryRequestFailed('getGameHistory');
    expect(page().querySelector('.history-note.is-error')).not.toBeNull();
  });

  it('user text is text, never markup', () => {
    showGameHistoryPage(makeSocket());
    updateGameHistory({ success: true, games: [historyRow({ names: ['<b>al</b>', 'bo', '<img src=x>', 'dee'] })], more: false });
    expect(page().querySelector('.history-game img, .history-game b')).toBeNull();
    expect(texts('.history-game__vs')).toEqual(['vs <img src=x> & <b>al</b>']);
  });
});

describe('a game\'s score sheet', () => {
  it('asks for the game once and shows the owner\'s columns in order', () => {
    const socket = openSheet();
    expect(socket.emit).toHaveBeenLastCalledWith('getGameDetail', { gameId: 'g-1' });
    expect(texts('.history-sheet__groups th').filter(Boolean)).toEqual(['Your team', 'Opponents']);
    expect(texts('.history-sheet__head th')).toEqual(['Hand', 'Trump', 'Dealer', 'bo', 'dee', 'Took', 'Pts', 'cy', 'al', 'Took', 'Pts', 'Score']);
    const rows = [...page().querySelectorAll('.history-sheet__row:not(.is-redeal)')];
    expect(rows.map((tr) => [...tr.children].map((td) => td.textContent))).toEqual([
      ['2', '♠', 'al', '1', '0', '1', '+11', '1', '1', '1', '−20', '11 – −20'],
      ['1', 'HI', 'bo', '0', '0', '0', '0', '0bot', 'B', '1', '+20', '11 – 0'],
    ]);
    expect(page().querySelector('.history-title__main').textContent).toBe('Won 31 – −30');
    // back to the list and in again: no second request
    page().querySelector('.history-back').click();
    expect(document.activeElement.dataset.gameId).toBe('g-1');
    page().querySelector('.history-game').click();
    expect(socket.emit.mock.calls.filter(([e]) => e === 'getGameDetail')).toHaveLength(1);
    expect(page().querySelector('.history-sheet')).not.toBeNull();
  });

  it('colours a set red, the player at fault, a bore; greys the deal thrown away', () => {
    openSheet();
    const rows = [...page().querySelectorAll('.history-sheet__row:not(.is-redeal)')];
    expect(texts('.history-sheet__pts.is-set', rows[0])).toEqual(['−20']);
    expect(texts('.history-bid.is-fault', rows[0])).toEqual(['1']);
    expect(texts('.history-bid.is-bore', rows[1])).toEqual(['B']);
    const redeal = page().querySelector('.history-sheet__row.is-redeal');
    expect(redeal.nextElementSibling).toBe(rows[0]);
    expect([...redeal.children].map((td) => td.textContent)).toEqual(['2', '', '', '0', '0time', 'Redealt', '0', '0', '', '']);
    expect(redeal.querySelector('.history-mark').title).toBe('Out of time: the bid clock bid 0');
    expect(rows[0].querySelector('.history-sheet__open').getAttribute('aria-label')).toContain('Redealt once first. Open hand');
  });

  it('a game that is gone, and a failure with Try again', () => {
    const socket = makeSocket();
    showGameHistoryPage(socket);
    updateGameHistory({ success: true, games: [historyRow()], more: false });
    page().querySelector('.history-game').click();
    expect(page().querySelector('.history-note').textContent).toBe('Loading…');
    // another game's answer changes nothing
    updateGameDetail({ success: false, gameId: 'other', message: 'Game not found' });
    expect(page().querySelector('.history-note').textContent).toBe('Loading…');
    updateGameDetail({ success: false, gameId: 'g-1', message: 'Game not found' });
    expect(page().querySelector('.history-note.is-error').textContent).toBe('That game is no longer available.');
    [...page().querySelectorAll('button')].find((b) => b.textContent === 'Try again').click();
    expect(socket.emit.mock.calls.filter(([e]) => e === 'getGameDetail')).toHaveLength(2);
    gameHistoryRequestFailed('getGameDetail');
    expect(page().querySelector('.history-note.is-error').textContent).toBe('Could not load that game. Try again.');
    // a reply the page cannot draw is a failure, not a blank sheet
    updateGameDetail({ success: true, gameId: 'g-1', game: historyGame({ hands: [] }) });
    expect(page().querySelector('.history-sheet')).toBeNull();
    expect(page().querySelector('.history-note.is-error')).not.toBeNull();
  });
});

describe('a hand', () => {
  it('opens from its row: the dealt hands, then a row per trick with who led, who won and a bot\'s card', () => {
    openSheet();
    page().querySelector('.history-sheet__open').click();
    expect(page().querySelector('.history-title__main').textContent).toBe('Hand of 2');
    expect(page().querySelector('.history-title__sub').textContent).toContain('Dealer al · Hand 1 of 2');
    expect(texts('.history-dealt__name')).toEqual(['bo', 'dee', 'cy', 'al']);
    expect([...page().querySelectorAll('.history-dealt__cards')].map((n) => texts('.history-card', n))).toEqual([
      ['A♥', '3♣'], ['K♥', '5♣'], ['10♥', '4♣'], ['LO★', '2♥'],
    ]);
    expect(texts('.history-fault')).toEqual(['Fault: cy (bid 1, took 0)']);
    // a four-colour deck: each card carries its suit's class
    expect([...page().querySelectorAll('.history-dealt__cards')[0].querySelectorAll('.history-card')].map((n) => n.className)).toEqual(['history-card is-hearts', 'history-card is-clubs']);
    expect(page().querySelector('.history-dealt__cards .history-card.is-joker')).not.toBeNull();
    expect(texts('.history-tricks th')).toEqual(['#', 'bo', 'dee', 'cy', 'al', '']);
    const tricks = [...page().querySelectorAll('.history-tricks__row')];
    expect(tricks.map((tr) => texts('.history-card', tr))).toEqual([['A♥', 'K♥', '10♥', '2♥'], ['3♣', '5♣', '4♣', 'LO★']]);
    // trick 1: bo led and won; trick 2: bo led, al's joker won, a bot played cy's card
    expect(tricks.map((tr) => [...tr.querySelectorAll('.history-tricks__cell')].map((td) => `${td.classList.contains('is-led') ? 'L' : ''}${td.classList.contains('is-won') ? 'W' : ''}${td.querySelector('.history-mark') ? 'b' : ''}`)))
      .toEqual([['LW', '', '', ''], ['L', '', 'b', 'W']]);
    expect(texts('.history-tricks__note')).toEqual(['', 'Trump broken']);
    expect(tricks[1].querySelector('.visually-hidden').textContent).toContain('cy played the 4 of clubs (a bot played it)');
  });

  it('steps to the next and previous hand, and back to the row it came from', () => {
    openSheet();
    page().querySelector('.history-sheet__open').click();
    const nav = (dir) => page().querySelector(`[data-nav="${dir}"]`);
    expect(nav('prev').disabled).toBe(true);
    nav('next').click();
    expect(page().querySelector('.history-title__main').textContent).toBe('Hand of 1');
    expect(nav('next').disabled).toBe(true);
    // focus stays on a stepper that still works
    expect(document.activeElement).toBe(nav('prev'));
    page().querySelector('.history-back').click();
    expect(page().querySelector('.history-sheet')).not.toBeNull();
    expect(document.activeElement).toBe(page().querySelectorAll('.history-sheet__open')[1]);
  });
});

describe('the way in', () => {
  const profile = { username: 'bo', profilePic: 3, customProfilePic: null, stats: {} };

  it('the own profile has a Game history button that opens the page; another player\'s profile has none', () => {
    const socket = makeSocket();
    showProfilePage(profile, socket, 'human', []);
    const btn = document.querySelector('#profileGameHistoryButton');
    expect(btn.textContent).toBe('Game History');
    // just the button: no heading, no explanatory line (owner 2026-11-28)
    expect([...document.querySelector('#profileGameHistory').children]).toEqual([btn]);
    btn.click();
    expect(isGameHistoryOpen()).toBe(true);
    expect(socket.emit).toHaveBeenCalledWith('getGameHistory', {});
    closeGameHistoryPage();
    expect(isGameHistoryOpen()).toBe(false);
    removeProfilePage();
    showPlayerProfilePage({ ...profile, username: 'al' }, socket, { scope: 'human', badges: [], me: 'bo' });
    expect(document.querySelector('#profileGameHistoryButton')).toBeNull();
  });

  it('the main room has no Game History button: my profile, from its header, has the row (2026-11-28)', () => {
    const socket = makeSocket();
    showMainRoom({}, socket, 'bo');
    const room = document.getElementById('mainRoomContainer');
    expect(room.textContent).not.toContain('Game History');
    document.getElementById('mainRoomProfileButton').click();
    expect(socket.emit).toHaveBeenCalledWith('getProfile', expect.anything());
    showProfilePage({ ...profile, username: 'bo' }, socket);
    document.getElementById('profileGameHistoryButton').click();
    expect(isGameHistoryOpen()).toBe(true);
    expect(page().querySelector('.kit-modal__title').textContent).toBe('Game History');
    expect(socket.emit).toHaveBeenCalledWith('getGameHistory', {});
    closeGameHistoryPage();
    removeProfilePage();
    removeMainRoom();
  });

  it('replies with the page closed are ignored', () => {
    expect(() => {
      updateGameHistory({ success: true, games: [historyRow()], more: false });
      updateGameDetail({ success: true, gameId: 'g-1', game: historyGame() });
      gameHistoryRequestFailed('getGameHistory');
    }).not.toThrow();
    expect(page()).toBeNull();
  });
});
