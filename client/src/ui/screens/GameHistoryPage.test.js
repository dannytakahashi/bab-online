/**
 * The Game history page (owner 2026-11-28): the list, one game's scorecard,
 * one hand's tricks; what it asks the
 * server and when; failures; and the own profile's way in.
 */
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest';
import {
  showGameHistoryPage, updateGameHistory, updateGameDetail, gameHistoryRequestFailed, closeGameHistoryPage, isGameHistoryOpen, HISTORY_EMPTY_NOTE, COACH_INTRO, COACH_EMPTY, COACH_PRIVATE,
} from './GameHistoryPage.js';
import { showProfilePage, showPlayerProfilePage, removeProfilePage, removePlayerProfilePage } from './ProfilePage.js';
import { showMainRoom, removeMainRoom } from './MainRoom.js';
import { _resetStatsScopeForTests } from '../../state/statsScope.js';
import { historyCoach, historyGame, historyRow } from '../../testing/historyGame.js';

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
function openSheet(socket = makeSocket(), over = {}) {
  showGameHistoryPage(socket);
  updateGameHistory({ success: true, games: [historyRow()], more: false });
  page().querySelector('.history-game').click();
  updateGameDetail({ success: true, gameId: 'g-1', game: historyGame(over) });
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
    expect(page().querySelector('.history-game').getAttribute('aria-label')).toContain('Won 31 to minus 30, with dee against cy and al. Open game');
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
    const again = [...page().querySelectorAll('button')].find((b) => b.textContent === 'Try again');
    again.focus();
    again.click();
    expect(socket.emit).toHaveBeenCalledTimes(2);
    expect(socket.emit).toHaveBeenLastCalledWith('getGameHistory', {});
    // the button is gone while it loads: the focus stays in the page
    expect(document.activeElement).toBe(page());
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

describe('a game\'s scorecard', () => {
  const PAIRS = { 1: ['al & cy', 'bo & dee'], 2: ['bo & dee', 'cy & al'], 3: ['cy & al', 'dee & bo'], 4: ['dee & bo', 'al & cy'] };
  // seats 1 and 3 blue, 2 and 4 coral, whoever looks
  const LETTERS = { 1: ['a', 'b'], 2: ['b', 'a'], 3: ['a', 'b'], 4: ['b', 'a'] };

  it('asks for the game once and shows the results screen\'s scorecard', () => {
    const socket = openSheet();
    expect(socket.emit).toHaveBeenLastCalledWith('getGameDetail', { gameId: 'g-1' });
    expect(texts('.scorecard__head th')).toEqual(['Hand', 'Dealer', 'bo', 'dee', 'cy', 'al', 'Score', 'Score']);
    const rows = [...page().querySelectorAll('.scorecard__row:not(.is-redeal)')];
    expect(rows.map((tr) => [...tr.children].map((td) => td.textContent))).toEqual([
      ['2♠', 'al', '1→1', '0→0', '1→0', '1→1', '+1111', '−20-20'],
      ['1HI', 'bo', '0→0', '0→0', '0→0bot', 'B→1', '011', '+200'],
    ]);
    expect(texts('.scorecard__cell.is-fault', rows[0])).toEqual(['1→0']);
    expect(texts('.scorecard__cell.is-bore', rows[1])).toEqual(['B→1']);
    expect(page().querySelector('.history-title__main').textContent).toBe('Won 31 – −30');
    // back to the list and in again: no second request
    page().querySelector('.history-back').click();
    expect(document.activeElement.dataset.gameId).toBe('g-1');
    page().querySelector('.history-game').click();
    expect(socket.emit.mock.calls.filter(([e]) => e === 'getGameDetail')).toHaveLength(1);
    expect(page().querySelector('.scorecard')).not.toBeNull();
  });

  it.each([1, 2, 3, 4])('names the pairs by their players from seat %i, never by a team label, on every view', (position) => {
    showGameHistoryPage(makeSocket());
    const all = [];
    const grab = () => all.push(page().outerHTML);
    updateGameHistory({ success: true, games: [historyRow({ position })], more: false });
    grab();
    expect([...page().querySelectorAll('.history-game .history-score')].map((n) => n.className)).toEqual(LETTERS[position].map((l) => `history-score is-team-${l}`));
    page().querySelector('.history-game').click();
    updateGameDetail({ success: true, gameId: 'g-1', game: historyGame({ position }) });
    grab();
    expect(texts('.scorecard__player')).toEqual(PAIRS[position].flatMap((p) => p.split(' & ')));
    expect([...page().querySelectorAll('.scorecard__player')].map((n) => n.className.match(/is-team-(\w)/)[1])).toEqual(LETTERS[position].flatMap((l) => [l, l]));
    expect(texts('.scorecard__pairname')).toEqual(PAIRS[position]);
    expect([...page().querySelectorAll('.history-title__main .history-score')].map((n) => n.className)).toEqual(LETTERS[position].map((l) => `history-score is-team-${l}`));
    page().querySelector('.scorecard__open').click();
    grab();
    expect(all.join('\n')).not.toMatch(/your team|my team|opponents?\b|team [12]\b|\bT[12]\b/i);
  });

  it('shows the game\'s notes below the scorecard, read-only, with the legend; none when the game has none', () => {
    openSheet();
    expect(page().querySelector('.game-notes')).toBeNull();
    closeGameHistoryPage();

    showGameHistoryPage(makeSocket());
    updateGameHistory({ success: true, games: [historyRow()], more: false });
    page().querySelector('.history-game').click();
    const game = historyGame();
    updateGameDetail({ success: true, gameId: 'g-1', game: { ...game, notes: [{ position: 2, text: 'nice 4B', at: 1 }, { position: 4, text: 'gg', at: 2 }] } });
    const notes = page().querySelector('.game-notes');
    expect(notes).not.toBeNull();
    expect(page().querySelector('.scorecard').compareDocumentPosition(notes) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
    expect(texts('.game-notes__text')).toEqual(['nice 4B', 'gg']);
    expect(texts('.game-notes__name')).toEqual(game.names);
    expect(notes.querySelector('input')).toBeNull();
  });

  it('a hand\'s button says its sentence and opens it; the row does too; a deal thrown away opens nothing', () => {
    openSheet();
    const rows = () => [...page().querySelectorAll('.scorecard__row:not(.is-redeal)')];
    const btn = rows()[0].querySelector('button.scorecard__open');
    expect(btn.type).toBe('button');
    expect(btn.getAttribute('aria-label')).toBe('Hand 2, spades. Dealer al. bo bid 1, took 1. dee bid 0, took 0. cy bid 1, took 0, at fault. al bid 1, took 1. bo and dee 11, plus 11. cy and al minus 20, minus 20. Redealt once first. Open hand');
    const redeal = page().querySelector('.scorecard__row.is-redeal');
    expect(redeal.nextElementSibling).toBe(rows()[0]);
    expect([...redeal.children].map((td) => td.textContent)).toEqual(['2', '', '0', '0time', '0', '0', 'Redealt']);
    expect(redeal.getAttribute('aria-hidden')).toBe('true');
    expect(redeal.querySelector('.history-mark').title).toBe('Out of time: the bid clock bid 0');
    redeal.click();
    expect(page().querySelector('.history-view--hand')).toBeNull();
    rows()[1].click();
    expect(page().querySelector('.history-title__main').textContent).toBe('Hand of 1');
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
    expect(page().querySelector('.scorecard')).toBeNull();
    expect(page().querySelector('.history-note.is-error')).not.toBeNull();
  });
});

describe('a hand', () => {
  it('opens from its row: the dealt hands, then a row per trick with who led, who won and a bot\'s card', () => {
    openSheet();
    page().querySelector('.scorecard__open').click();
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
    page().querySelector('.scorecard__open').click();
    const nav = (dir) => page().querySelector(`[data-nav="${dir}"]`);
    expect(nav('prev').disabled).toBe(true);
    nav('next').click();
    expect(page().querySelector('.history-title__main').textContent).toBe('Hand of 1');
    expect(nav('next').disabled).toBe(true);
    // focus stays on a stepper that still works
    expect(document.activeElement).toBe(nav('prev'));
    page().querySelector('.history-back').click();
    expect(page().querySelector('.scorecard')).not.toBeNull();
    expect(document.activeElement).toBe(page().querySelectorAll('.scorecard__open')[1]);
  });
});

describe('the coach', () => {
  const coach = () => page().querySelector('.history-coach');
  const open = (over) => openSheet(makeSocket(), over);

  it('lists the costliest moves between the scorecard and the notes', () => {
    open({ coach: historyCoach(), notes: [{ position: 2, text: 'gg', at: 1 }] });
    const following = (a, b) => !!(a.compareDocumentPosition(b) & Node.DOCUMENT_POSITION_FOLLOWING);
    expect(following(page().querySelector('.history-legend'), coach())).toBe(true);
    expect(following(coach(), page().querySelector('.game-notes'))).toBe(true);
    expect(coach().querySelector('h3').textContent).toBe('Coach');
    expect(texts('.history-coach__text')).toEqual([COACH_INTRO]);
    expect(texts('.history-coach__private')).toEqual([COACH_PRIVATE]);
    expect(texts('.history-coach__where')).toEqual(['Hand of 2 · Trick 2', 'Hand of 1 · Bid', 'Hand of 2 · Bid']);
    expect(texts('.history-coach__sentence')).toEqual(['You led 3♣.', 'The Mary bot leads A♥.', 'You bid 0.', 'The Mary bot bids 2B.', 'You bid 1.', 'The Mary bot bids 0.']);
    expect(texts('.history-coach__cost')).toEqual(['−23%', '−9%', '−4%']);
    const row = coach().querySelector('button.history-coach__row');
    expect(row.type).toBe('button');
    expect(row.getAttribute('aria-label')).toBe('Hand of 2, trick 2. You led the 3 of clubs. The Mary bot leads the ace of hearts. It lowered your team\'s chance to win by 23 percent. Open hand');
    expect([...row.children].every((n) => n.getAttribute('aria-hidden') === 'true')).toBe(true);
  });

  it('a row opens its hand and Back returns to it; after a step to another hand, to that hand\'s row', () => {
    open({ coach: historyCoach() });
    const rows = () => page().querySelectorAll('button.history-coach__row');
    rows()[1].click();
    expect(page().querySelector('.history-title__main').textContent).toBe('Hand of 1');
    page().querySelector('.history-back').click();
    expect(document.activeElement).toBe(rows()[1]);
    rows()[1].click();
    page().querySelector('[data-nav="prev"]').click();
    page().querySelector('.history-back').click();
    expect(document.activeElement).toBe(page().querySelectorAll('.scorecard__open')[0]);
  });

  it('a hand shows its own moves above the tricks, read-only, without the intro', () => {
    open({ coach: historyCoach().slice(0, 1) });
    page().querySelector('.scorecard__open').click();
    expect(texts('.history-coach__where')).toEqual(['Hand of 2 · Trick 2']);
    expect(coach().querySelector('button')).toBeNull();
    expect(coach().querySelector('.history-coach__text')).toBeNull();
    expect(coach().querySelector('.visually-hidden').textContent).toContain('You led the 3 of clubs.');
    expect(coach().compareDocumentPosition(page().querySelector('.history-tricks')) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
    page().querySelector('[data-nav="next"]').click();
    expect(coach()).toBeNull();
  });

  it('says so when nothing cost much, and shows nothing without the key', () => {
    open({ coach: [] });
    expect(texts('.history-coach__text')).toEqual([COACH_EMPTY]);
    expect(texts('.history-coach__private')).toEqual([COACH_PRIVATE]);
    expect(coach().querySelector('ul, button')).toBeNull();
    closeGameHistoryPage();
    open();
    expect(coach()).toBeNull();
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
