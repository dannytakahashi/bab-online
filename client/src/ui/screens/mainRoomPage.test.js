/**
 * The main room's page (owner-approved mockup, 2026-11-28): one header (New
 * Game, Leaderboard, N online, my profile), the rooms as grouped rows in
 * every state, live updates that keep focus and elements, the chat's time
 * dividers; my picture in the header.
 */
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';
import { showMainRoom, removeMainRoom, updateLobbyList, updateMainRoomOnlineCount, addMainRoomChatMessage, tournamentStatus } from './MainRoom.js';
import { chatDividerLabel, needsDivider } from './chatDividers.js';
import { removePlayerSearchPage } from './PlayerSearchPage.js';
import { rememberMyPicture, myPicture, _resetMyPictureForTests } from '../../state/myPicture.js';

const $ = (id) => document.getElementById(id);
let socket;
const room = (extra = {}) => ({ onlineCount: 7, onlineUsers: ['Zach', 'kim'], messages: [], lobbies: [], ...extra });
const show = (extra, username = 'Zach') => showMainRoom(room(extra), socket, username);
const update = (lobbies = [], games = [], tournaments = []) => updateLobbyList(lobbies, socket, games, tournaments);
const sent = (event) => socket.emit.mock.calls.filter(([e]) => e === event).map(([, d]) => d);
// (a running tournament's Spectate comes before its Join)
const mainButton = (row) => row?.querySelector('.room-row__action:not(.room-row__second)') ?? null;
const rows = () => [...document.querySelectorAll('.room-row')].map((r) => ({
  group: r.closest('.room-group').querySelector('h2').textContent,
  name: r.querySelector('.room-row__name').textContent,
  meta: r.querySelector('.room-row__meta').textContent,
  button: mainButton(r).textContent,
  disabled: mainButton(r).disabled,
}));
const rowButton = (key, value) => mainButton(document.querySelector(`.room-row[data-${key}="${value}"]`));

const lobby = (id, names, extra = {}) => ({
  id, name: `Room ${id}`, playerCount: Math.min(names.length, 4), maxPlayers: 4, players: names.slice(0, 4).map((username) => ({ username, ready: false })), createdAt: 1, ...extra,
});
const game = (extra = {}) => ({
  gameId: 'g1', currentHand: 8, spectatorCount: 0, score: { team1: 112, team2: 98 },
  players: [['ora', 1], ['max', 2], ['pat', 3], ['ned', 4]].map(([username, position]) => ({ username, position })), ...extra,
});
const tournament = (extra = {}) => ({ id: 't1', name: 'Sunday Cup', phase: 'lobby', playerCount: 6, currentRound: 0, totalRounds: 4, ...extra });

beforeEach(() => {
  _resetMyPictureForTests();
  document.body.replaceChildren();
  socket = { emit: vi.fn(() => socket), on: vi.fn(), off: vi.fn() };
});

afterEach(() => {
  removePlayerSearchPage();
  removeMainRoom();
  document.body.replaceChildren();
});

describe('the header', () => {
  it('in order: New Game, Leaderboard, N online, my profile; nothing else', () => {
    show();
    const nav = document.querySelector('#mainRoomContainer nav[aria-label="Main room"]');
    expect([...nav.querySelectorAll('button')].map((b) => b.id)).toEqual(['createGameBtn', 'mainRoomLeaderboardButton', 'mainRoomOnlineCount', 'mainRoomProfileButton']);
    expect([...nav.querySelectorAll('button')].slice(0, 3).map((b) => b.textContent)).toEqual(['New Game', 'Leaderboard', '7 online']);
    expect($('createGameBtn').classList.contains('kit-btn--primary')).toBe(true);
    expect(nav.querySelector('.online-btn__dot').getAttribute('aria-hidden')).toBe('true');
    expect($('mainRoomProfileButton').getAttribute('aria-label')).toBe('Profile, Zach');
    expect($('mainRoomProfileButton').querySelector('.profile-btn__name').textContent).toBe('Zach');
    // moved: Records (the Leaderboard page), Game History, Sound, Admin (the profile), Players (N online)
    for (const gone of ['Records', 'Game History', 'Players', 'Admin']) expect(nav.textContent).not.toContain(gone);
    expect(document.querySelector('.sound-btn')).toBeNull();
  });

  it('each control does its one thing', () => {
    show();
    $('mainRoomLeaderboardButton').click();
    expect(sent('getLeaderboard')).toEqual([{ scope: 'all' }]);
    $('mainRoomProfileButton').click();
    expect(sent('getProfile')).toEqual([{ scope: 'all' }]);
    $('mainRoomOnlineCount').click();
    expect($('playerSearchPageOverlay')).not.toBeNull();
    expect($('playerSearchOnlineHeading').textContent).toBe('Online now · 2');
    removePlayerSearchPage();
    $('createGameBtn').click();
    expect($('createGameDialog')).not.toBeNull();
  });

  it('the count follows joins and leaves, its name says what it opens', () => {
    show();
    updateMainRoomOnlineCount(1, ['Zach']);
    expect($('mainRoomOnlineCount').textContent).toBe('1 online');
    expect($('mainRoomOnlineCount').getAttribute('aria-label')).toBe('1 online, players');
    updateMainRoomOnlineCount(12345, ['Zach']);
    expect($('mainRoomOnlineCount').textContent).toBe('12345 online');
  });

  it('my picture: the initial until it is known, the picture then, and after a change', () => {
    show({}, 'zed');
    const slot = () => $('mainRoomProfileButton').querySelector('.profile-btn__avatar');
    expect(slot().textContent).toBe('Z');
    rememberMyPicture('zed', { profilePic: 5, customProfilePic: null });
    const img = slot().querySelector('img');
    expect(img.getAttribute('src')).toBe('assets/avatars/v1/profile5.webp');
    expect(img.getAttribute('alt')).toBe('');
    rememberMyPicture('zed', { customProfilePic: '/avatar/zed/1' });
    expect(slot().querySelector('img')).toBe(img);
    expect(img.getAttribute('src')).toBe('/avatar/zed/1');
    rememberMyPicture('zed', { profilePic: 9, customProfilePic: null });
    expect(img.getAttribute('src')).toBe('assets/avatars/v1/profile9.webp');
    // a later entry draws it at once; another account's is never shown
    removeMainRoom();
    show({}, 'zed');
    expect(slot().querySelector('img')).not.toBeNull();
    removeMainRoom();
    show({}, 'amy');
    expect(myPicture('amy')).toBeNull();
    expect(slot().textContent).toBe('A');
  });
});

describe('the rooms', () => {
  it('lobbies: count, names, the mode, Join / Rejoin / Full', () => {
    show();
    update([
      lobby('open', ['kim', 'hal']),
      lobby('full', ['a', 'b', 'c', 'd']),
      lobby('mine', ['a', 'b', 'c', 'Zach']),
      lobby('gyb', ['ann'], { mode: 'gyb', seats: 3, memberCount: 1, capacity: 8, memberUsernames: ['ann'] }),
      { id: 'abcdefgh', playerCount: 0, players: [] },
    ]);
    expect(rows()).toEqual([
      { group: 'Lobbies', name: 'Room open', meta: '2/4 · kim, hal', button: 'Join', disabled: false },
      { group: 'Lobbies', name: 'Room full', meta: '4/4 · a, b, c, d', button: 'Full', disabled: true },
      { group: 'Lobbies', name: 'Room mine', meta: '4/4 · a, b, c, Zach', button: 'Rejoin', disabled: false },
      { group: 'Lobbies', name: 'Room gyb', meta: '1/8 · Get Your Bid · ann', button: 'Join', disabled: false },
      { group: 'Lobbies', name: 'Lobby abcdef', meta: '0/4', button: 'Join', disabled: false },
    ]);
    rowButton('lobby-id', 'open').click();
    rowButton('lobby-id', 'full').click();
    rowButton('lobby-id', 'mine').click();
    expect(sent('joinLobby')).toEqual([{ lobbyId: 'open' }, { lobbyId: 'mine' }]);
    // the button's name says which room, starting with the visible word
    expect(rowButton('lobby-id', 'open').getAttribute('aria-label')).toBe('Join Room open');
  });

  it('games: partners together, the score in the team colours, the hand, who watches; three scores for Get Your Bid', () => {
    show();
    update([], [
      game({ spectatorCount: 2, watchers: ['hal', 'ivy'] }),
      game({ gameId: 'g2', mode: 'gyb', scores: [26, 16, 12], players: [['cat', 3], ['ann', 1], ['bob', 2]].map(([username, position]) => ({ username, position })) }),
    ]);
    expect(rows()).toEqual([
      { group: 'In Progress', name: 'ora & pat vs max & ned', meta: '112 – 98 · Hand: 8 · hal and ivy watching', button: 'Spectate', disabled: false },
      { group: 'In Progress', name: 'ann vs bob vs cat', meta: '26 – 16 – 12 · Get Your Bid · Hand: 8', button: 'Spectate', disabled: false },
    ]);
    const score = (id) => [...document.querySelectorAll(`.room-row[data-game-id="${id}"] .room-row__score span`)].map((n) => [n.className, n.textContent]);
    expect(score('g1')).toEqual([['team-a', '112'], ['team-b', '98']]);
    expect(score('g2')).toEqual([['team-a', '26'], ['team-b', '16'], ['team-c', '12']]);
    expect(document.querySelector('.room-row[data-game-id="g2"]').dataset.mode).toBe('gyb');
    rowButton('game-id', 'g2').click();
    expect(sent('joinAsSpectator')).toEqual([{ gameId: 'g2' }]);
    expect($('mainRoomLobbyList').textContent).not.toMatch(/Team 1|Team 2|Your Team|Opponents/);
  });

  it('tournaments: every phase, its players and rounds, its action', () => {
    show();
    update([], [], [
      tournament(),
      tournament({ id: 't2', playerCount: 1, totalRounds: 1 }),
      tournament({ id: 't3', phase: 'round_active', currentRound: 2 }),
      tournament({ id: 't4', phase: 'between_rounds', currentRound: 2 }),
      tournament({ id: 't5', phase: 'round_active', cut: true }),
      tournament({ id: 't6', phase: 'complete' }),
      tournament({ id: 't7', name: '', totalRounds: undefined }),
    ]);
    expect(rows().map((r) => [r.meta, r.button, r.disabled])).toEqual([
      ['6 players · Waiting to start · 4 rounds', 'Join', false],
      ['1 player · Waiting to start · 1 round', 'Join', false],
      ['6 players · Round 2 of 4 in progress', 'Join', false],
      ['6 players · Between rounds (2/4)', 'Join', false],
      ['6 players · Cut for a buck!', 'Spectate', false],
      ['6 players · Complete', 'Finished', true],
      ['6 players · Waiting to start', 'Join', false],
    ]);
    expect(rows().at(-1).name).toBe('Tournament');
    expect(tournamentStatus({ phase: 'lobby' })).toBe('Waiting to start');
    rowButton('tournament-id', 't1').click();
    rowButton('tournament-id', 't4').click();
    expect(sent('joinTournament')).toEqual([{ tournamentId: 't1', seat: true }, { tournamentId: 't4', seat: true }]);
    // a running one has both: Spectate, then Join; the cut and the lobby one button
    const buttons = (id) => [...document.querySelectorAll(`.room-row[data-tournament-id="${id}"] button`)];
    expect(['t1', 't3', 't4', 't5', 't6'].map((id) => buttons(id).map((b) => b.textContent))).toEqual([['Join'], ['Spectate', 'Join'], ['Spectate', 'Join'], ['Spectate'], ['Finished']]);
    expect(buttons('t4')[0].getAttribute('aria-label')).toBe('Spectate Sunday Cup');
    buttons('t4')[0].click();
    expect(sent('spectateTournament')).toEqual([{ tournamentId: 't4' }]);
    // the row keeps its element; the second button goes with the phase
    const [second] = buttons('t3');
    update([], [], [tournament({ id: 't3', phase: 'between_rounds', currentRound: 2 })]);
    expect(buttons('t3')[0]).toBe(second);
    update([], [], [tournament({ id: 't3', phase: 'round_active', cut: true })]);
    expect(buttons('t3').map((b) => b.textContent)).toEqual(['Spectate']);
    expect(tournamentStatus({ phase: 'starting' })).toBe('Starting');
  });

  it('only the groups with rooms; nothing at all says how to start one', () => {
    show();
    expect(document.querySelector('#mainRoomLobbyList .room-list__note').textContent).toBe('No games yet. Start one with New Game.');
    // the four suits over it, each in its four-colour deck ink class (screens.css .room-list__suits .is-<suit>)
    expect([...document.querySelectorAll('.room-list__suits span')].map((n) => [n.textContent, n.className])).toEqual([
      ['\u2660\uFE0E', 'is-spades'], ['\u2665\uFE0E', 'is-hearts'], ['\u2666\uFE0E', 'is-diamonds'], ['\u2663\uFE0E', 'is-clubs'],
    ]);
    update([lobby('a', ['kim'])], [], [tournament()]);
    expect([...document.querySelectorAll('.room-group__title')].map((n) => n.textContent)).toEqual(['Lobbies', 'Tournaments']);
    expect(document.querySelector('.room-list__empty')).toBeNull();
    update();
    expect(document.querySelector('#mainRoomLobbyList .room-list__note').textContent).toBe('No games yet. Start one with New Game.');
  });

  it('a live update keeps every row\'s element, its button\'s focus, and only changes what changed', () => {
    show();
    update([lobby('a', ['kim']), lobby('b', ['jon'])], [game()], [tournament()]);
    const list = $('mainRoomLobbyList');
    const b = rowButton('lobby-id', 'b');
    b.focus();
    const moved = vi.spyOn(b.closest('.room-row').parentNode, 'insertBefore');
    const watched = [...document.querySelectorAll('.room-row')];
    update([lobby('new', ['amy']), lobby('b', ['jon', 'ivy'])], [game({ score: { team1: 120, team2: 98 } })], [tournament({ playerCount: 7 })]);
    expect(document.activeElement).toBe(b);
    expect(moved.mock.calls.every(([node]) => !node.contains(b))).toBe(true); // the focused row is never moved
    expect(rows().map((r) => r.meta)).toEqual(['1/4 · amy', '2/4 · jon, ivy', '120 – 98 · Hand: 8', '7 players · Waiting to start · 4 rounds']);
    expect(watched.filter((n) => n.isConnected)).toHaveLength(3);
    expect($('mainRoomLobbyList')).toBe(list);
    // an unchanged update touches nothing
    const meta = document.querySelector('.room-row[data-lobby-id="b"] .room-row__meta').firstChild;
    update([lobby('new', ['amy']), lobby('b', ['jon', 'ivy'])], [game({ score: { team1: 120, team2: 98 } })], [tournament({ playerCount: 7 })]);
    expect(document.querySelector('.room-row[data-lobby-id="b"] .room-row__meta').firstChild).toBe(meta);
  });

  it('a row that becomes Full or Rejoin changes in place and acts by its new state', () => {
    show();
    update([lobby('a', ['x', 'y', 'z'])]);
    const button = rowButton('lobby-id', 'a');
    button.focus();
    update([lobby('a', ['x', 'y', 'z', 'Zach'])]);
    expect([button.textContent, button.dataset.rejoin, document.activeElement === button]).toEqual(['Rejoin', 'true', true]);
    update([lobby('a', ['x', 'y', 'z', 'w'])]);
    expect([button.textContent, button.disabled, button.dataset.rejoin]).toEqual(['Full', true, undefined]);
    expect(document.activeElement).toBe($('mainRoomLobbyList')); // never the page, never another room's button
    button.click();
    expect(sent('joinLobby')).toEqual([]);
  });

  it('the focused row gone: the list keeps the focus; focus elsewhere is left alone', () => {
    show();
    update([lobby('a', ['kim']), lobby('b', ['jon'])]);
    rowButton('lobby-id', 'a').focus();
    update([lobby('b', ['jon'])]);
    expect(document.activeElement).toBe($('mainRoomLobbyList'));
    $('mainRoomChatInput').focus();
    update([]);
    expect(document.activeElement).toBe($('mainRoomChatInput'));
  });

  it('a reconnect\'s rebuild keeps the header and the rooms where they are', () => {
    show({ lobbies: [lobby('a', ['kim'])] });
    const button = rowButton('lobby-id', 'a');
    button.focus();
    show({ onlineCount: 8, lobbies: [lobby('a', ['kim', 'hal'])], messages: [{ username: 'kim', message: 'hi', timestamp: Date.now() }] });
    expect(document.activeElement).toBe(button);
    expect(rows()[0].meta).toBe('2/4 · kim, hal');
    expect(document.querySelectorAll('.screen-chat')).toHaveLength(1);
    expect($('mainRoomChatMessages').textContent).toContain('kim: hi');
    $('mainRoomChatInput').focus(); // an empty composer keeps it too
    show();
    expect(document.activeElement).toBe($('mainRoomChatInput'));
  });
});

describe('the chat', () => {
  const at = (...a) => new Date(...a).getTime();
  const now = new Date(2026, 10, 28, 14, 30);

  it('divider labels: today, yesterday, a weekday, a date, with the year when it is another', () => {
    const time = (ts) => new Date(ts).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });
    const today = at(2026, 10, 28, 2, 11);
    const yesterday = at(2026, 10, 27, 0, 14);
    expect(chatDividerLabel(today, now)).toBe(`Today ${time(today)}`);
    expect(chatDividerLabel(at(2026, 10, 28, 14, 31), now)).toMatch(/^Today /); // a clock behind the server's
    expect(chatDividerLabel(yesterday, now)).toBe(`Yesterday ${time(yesterday)}`);
    const weekday = new Date(2026, 10, 24).toLocaleDateString([], { weekday: 'short' });
    expect(chatDividerLabel(at(2026, 10, 24, 9, 0), now).startsWith(`${weekday} `)).toBe(true);
    expect(chatDividerLabel(at(2026, 10, 3, 9, 0), now)).not.toContain('2026');
    expect(chatDividerLabel(at(2025, 10, 3, 9, 0), now)).toContain('2025');
  });

  it('a divider for the first message and after more than 15 minutes, as on iOS', () => {
    expect(needsDivider(1000, NaN)).toBe(true);
    expect(needsDivider(15 * 60000, 1)).toBe(false);
    expect(needsDivider(15 * 60000 + 2, 1)).toBe(true);
    expect(needsDivider(NaN, NaN)).toBe(false);
  });

  it('history and live lines share the dividers; a line is "name: message" to a screen reader, no time on it', () => {
    const t = Date.now() - 60 * 60000;
    show({ messages: [{ username: 'kim', message: 'anyone?', timestamp: t }, { username: 'hal', message: 'sure', timestamp: t + 1000 }] });
    expect(document.querySelector('.room-chat__title').textContent).toBe('Chat');
    const log = $('mainRoomChatMessages');
    const kinds = () => [...log.children].map((n) => n.className);
    expect(kinds()).toEqual(['chat-divider', 'chat-line', 'chat-line']);
    addMainRoomChatMessage('jon', 'gg', t + 2000);
    addMainRoomChatMessage('ivy', 'that 4B', Date.now());
    expect(kinds()).toEqual(['chat-divider', 'chat-line', 'chat-line', 'chat-line', 'chat-divider', 'chat-line']);
    expect(log.children[1].textContent).toBe('kim: anyone?');
    expect(log.children[1].querySelector('.chat-line__time')).toBeNull();
    expect(log.children[1].title).toMatch(/^\d\d\/\d\d \d\d:\d\d$/);
    expect(log.children[1].querySelector('.chat-line__name').style.getPropertyValue('--name-hue')).not.toBe('');
  });

  it('messages without a timestamp get no divider', () => {
    show({ messages: [{ username: 'kim', message: 'hi' }] });
    addMainRoomChatMessage('hal', 'hello');
    expect(document.querySelector('.chat-divider')).toBeNull();
  });

  it('"Today" becomes "Yesterday" at midnight while the room is open', () => {
    vi.useFakeTimers({ now: new Date(2026, 10, 28, 23, 58) });
    try {
      show({ messages: [{ username: 'kim', message: 'late', timestamp: Date.now() }] });
      const divider = document.querySelector('.chat-divider');
      expect(divider.textContent).toMatch(/^Today /);
      vi.advanceTimersByTime(3 * 60000);
      expect(divider.textContent).toMatch(/^Yesterday /);
      removeMainRoom();
      expect(vi.getTimerCount()).toBe(0);
    } finally {
      vi.useRealTimers();
    }
  });
});
