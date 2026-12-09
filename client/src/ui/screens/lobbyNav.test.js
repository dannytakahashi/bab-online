/**
 * The lobbies' header (owner 2026-12-08): the main room's Leaderboard,
 * "N online" and profile buttons in the game lobby and the tournament
 * lobby (ui/components/LobbyNav.js), the online list a lobby asks for
 * (watchOnline / onlineList), and the host's rename pencil and dialog
 * (renameLobby / renameTournament).
 */
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';
import { showGameLobby, removeGameLobby, updateLobbyPlayersList } from './GameLobby.js';
import { showTournamentLobby, removeTournamentLobby, setTournamentName, setTournamentPhase, updateTournamentPlayers } from './TournamentLobby.js';
import { setLobbyOnline, _resetLobbyNavForTests, RENAME_MAX } from '../components/LobbyNav.js';
import { removePlayerSearchPage } from './PlayerSearchPage.js';
import { lobbyScreenData, followLobbyState } from './lobbyScreenData.js';

function fakeSocket() {
  const sent = [];
  return { sent, emit: vi.fn((event, data) => sent.push([event, data])), on: vi.fn(), off: vi.fn(), emitted: (e) => sent.filter(([n]) => n === e).map(([, d]) => d) };
}

function lobby(names, { host = 'me', name = "me's Game" } = {}) {
  const members = names.map((username) => ({ socketId: `s-${username}`, username, ready: false, playing: true }));
  return {
    lobbyId: 'L1', name,
    players: members.slice(0, 4).map(({ socketId, username, ready }) => ({ socketId, username, ready })),
    members, host, settings: { spectatorsCanTalk: true }, capacity: 8, messages: [],
  };
}

const tournament = (over = {}) => ({
  tournamentId: 'T1', name: "me's Tournament", phase: 'lobby', currentRound: 0, totalRounds: 4, creatorUsername: 'me',
  players: [{ username: 'me', ready: false, isCreator: true }, { username: 'ann', ready: false, isCreator: false }],
  scoreboard: [], messages: [], activeGames: [], ...over,
});

const $ = (id) => document.getElementById(id);
const nav = () => $('lobbyNav');
const q = (sel) => nav().querySelector(sel);
const update = (data, me = 'me') => updateLobbyPlayersList(null, data.players, me, { lobby: data });
const flush = () => Promise.resolve();

let socket;
beforeEach(() => {
  socket = fakeSocket();
  _resetLobbyNavForTests();
});
afterEach(() => {
  removePlayerSearchPage();
  removeGameLobby();
  removeTournamentLobby();
  document.body.replaceChildren();
  vi.restoreAllMocks();
});

describe('the game lobby\'s header', () => {
  it('ends with voice, then Leaderboard, the online count and my profile; no New Game', async () => {
    showGameLobby(lobby(['me', 'ann']), socket, 'me');
    await flush();
    const end = document.querySelector('#gameLobbyContainer .lobby-header-end');
    expect([...end.children].map((c) => c.id)).toEqual(['lobbyVoiceSlot', 'lobbyNav']);
    expect(nav().getAttribute('aria-label')).toBe('Pages');
    expect([...nav().children].map((b) => b.className.match(/lobby-nav__\w+/)[0])).toEqual(['lobby-nav__leaderboard', 'lobby-nav__online', 'lobby-nav__profile']);
    expect(q('.lobby-nav__leaderboard').textContent).toBe('Leaderboard');
    expect(q('.profile-btn__name').textContent).toBe('me');
    expect(q('.lobby-nav__profile').getAttribute('aria-label')).toBe('Profile, me');
    expect(q('.profile-btn__initial').textContent).toBe('M');
    expect(nav().textContent).not.toMatch(/New Game/);
  });

  it('the buttons ask for the pages the main room opens, and nothing leaves the lobby', async () => {
    showGameLobby(lobby(['me', 'ann']), socket, 'me');
    await flush();
    q('.lobby-nav__leaderboard').click();
    q('.lobby-nav__profile').click();
    expect(socket.emitted('getLeaderboard')).toHaveLength(1);
    expect(socket.emitted('getProfile')).toHaveLength(1);
    expect(socket.emitted('leaveLobby')).toEqual([]);
    expect($('gameLobbyContainer')).not.toBeNull();
  });

  it('asks for the online list at every draw (a reconnect draws the lobby again) and stops when the lobby goes', async () => {
    showGameLobby(lobby(['me', 'ann']), socket, 'me');
    showGameLobby(lobby(['me', 'ann', 'bo']), socket, 'me');
    expect(socket.emitted('watchOnline')).toEqual([{ on: true }, { on: true }]);
    expect(document.querySelectorAll('#lobbyNav')).toHaveLength(1);
    removeGameLobby();
    expect(socket.emitted('watchOnline').pop()).toEqual({ on: false });
    // gone already: nothing more
    removeGameLobby();
    expect(socket.emitted('watchOnline')).toHaveLength(3);
  });

  it('the online button: "Players" until a list comes, then the count; it opens the Players page with that list', async () => {
    showGameLobby(lobby(['me', 'ann']), socket, 'me');
    await flush();
    expect(q('.online-btn__text').textContent).toBe('Players');
    setLobbyOnline(3, ['me', 'ann', 'zed']);
    expect(q('.online-btn__text').textContent).toBe('3 online');
    expect(q('.lobby-nav__online').getAttribute('aria-label')).toBe('3 online, players');
    q('.lobby-nav__online').click();
    const page = document.querySelector('[role="dialog"]');
    expect(page).not.toBeNull();
    expect(page.textContent).toMatch(/zed/);
    // a later list reaches the open page
    setLobbyOnline(4, ['me', 'ann', 'zed', 'quinn']);
    expect(q('.online-btn__text').textContent).toBe('4 online');
    expect(document.querySelector('[role="dialog"]').textContent).toMatch(/quinn/);
    expect($('gameLobbyContainer')).not.toBeNull();
  });
});

describe('renaming the game lobby', () => {
  it('the host has a pencil by the name; its dialog sends renameLobby with the trimmed name', () => {
    showGameLobby(lobby(['me', 'ann']), socket, 'me');
    const pencil = $('lobbyRenameBtn');
    expect(pencil.hidden).toBe(false);
    expect(pencil.getAttribute('aria-label')).toBe('Rename');
    expect(pencil.previousElementSibling.id).toBe('lobbyTitle');
    pencil.click();
    const input = $('renameInput');
    expect(input.value).toBe("me's Game");
    expect(input.maxLength).toBe(RENAME_MAX);
    input.value = '  Friday night ';
    input.dispatchEvent(new Event('input', { bubbles: true }));
    $('renameSave').click();
    expect(socket.emitted('renameLobby')).toEqual([{ name: 'Friday night' }]);
    expect($('renameDialog')).toBeNull();
    // the title waits for the server
    expect($('lobbyTitle').textContent).toBe("me's Game");
  });

  it('an empty name cannot be saved; the same name and Cancel send nothing', () => {
    showGameLobby(lobby(['me', 'ann']), socket, 'me');
    $('lobbyRenameBtn').click();
    const input = $('renameInput');
    input.value = '   ';
    input.dispatchEvent(new Event('input', { bubbles: true }));
    expect($('renameSave').disabled).toBe(true);
    input.value = "me's Game";
    input.dispatchEvent(new Event('input', { bubbles: true }));
    $('renameSave').click();
    expect($('renameDialog')).toBeNull();
    $('lobbyRenameBtn').click();
    [...document.querySelectorAll('#renameDialog button')].find((b) => b.textContent === 'Cancel').click();
    expect($('renameDialog')).toBeNull();
    expect(socket.emitted('renameLobby')).toEqual([]);
  });

  it('a lobby event with the new name retitles the header for everyone; only the host has the pencil', () => {
    showGameLobby(lobby(['me', 'ann'], { host: 'ann' }), socket, 'me');
    expect($('lobbyRenameBtn').hidden).toBe(true);
    update({ ...lobby(['me', 'ann'], { host: 'ann' }), renamedTo: 'Friday night' });
    expect($('lobbyTitle').textContent).toBe('Friday night');
    expect($('lobbyTitle').title).toBe('Friday night');
    // an event without it keeps the name
    const plain = lobby(['me', 'ann'], { host: 'ann' });
    update(plain);
    expect($('lobbyTitle').textContent).toBe('Friday night');
    // the host role lands on me: the pencil shows
    update({ ...plain, host: 'me' });
    expect($('lobbyRenameBtn').hidden).toBe(false);
  });

  it('the remembered lobby (play again, the first payload) keeps a rename', () => {
    expect(lobbyScreenData({ ...lobby(['me']), renamedTo: 'Cup' }).renamedTo).toBe('Cup');
    const kept = lobbyScreenData(lobby(['me']));
    followLobbyState(kept, { ...lobby(['me']), renamedTo: 'Renamed' });
    followLobbyState(kept, lobby(['me']));
    expect(kept.renamedTo).toBe('Renamed');
    // and the lobby drawn from it shows the new name
    showGameLobby(kept, socket, 'me');
    expect($('lobbyTitle').textContent).toBe('Renamed');
  });
});

describe('the tournament lobby\'s header', () => {
  it('has the same three buttons after voice, and asks for the online list', async () => {
    showTournamentLobby(tournament(), socket, 'me');
    await flush();
    const end = document.querySelector('#tournamentLobbyContainer .tournament-header-end');
    expect([...end.children].map((c) => c.id).slice(0, 2)).toEqual(['lobbyVoiceSlot', 'lobbyNav']);
    expect(q('.lobby-nav__leaderboard').textContent).toBe('Leaderboard');
    expect(q('.profile-btn__name').textContent).toBe('me');
    expect(socket.emitted('watchOnline')[0]).toEqual({ on: true });
    q('.lobby-nav__leaderboard').click();
    expect(socket.emitted('getLeaderboard')).toHaveLength(1);
    removeTournamentLobby();
    expect(socket.emitted('watchOnline').pop()).toEqual({ on: false });
  });

  it('the host renames in the lobby phase; the title follows tournamentSettingsUpdated.name', () => {
    showTournamentLobby(tournament(), socket, 'me');
    const pencil = $('tournamentRenameBtn');
    expect(pencil.previousElementSibling.id).toBe('tournamentTitle');
    pencil.click();
    const input = $('renameInput');
    expect(input.value).toBe("me's Tournament");
    input.value = 'Friday Cup';
    input.dispatchEvent(new Event('input', { bubbles: true }));
    $('renameSave').click();
    expect(socket.emitted('renameTournament')).toEqual([{ name: 'Friday Cup' }]);
    setTournamentName('Friday Cup');
    expect($('tournamentTitle').textContent).toBe('Friday Cup');
    // (an event without a name, the rounds picker's, changes nothing)
    setTournamentName(undefined);
    expect($('tournamentTitle').textContent).toBe('Friday Cup');
  });

  it('no pencil for a member, a spectator, or once the tournament has begun', () => {
    showTournamentLobby(tournament({ creatorUsername: 'ann', players: [{ username: 'me', ready: false, isCreator: false }, { username: 'ann', ready: false, isCreator: true }] }), socket, 'me');
    expect($('tournamentRenameBtn')).toBeNull();
    // promoted: it appears
    updateTournamentPlayers([{ username: 'me', ready: false, isCreator: true }, { username: 'ann', ready: false, isCreator: false }], 'me', 'me');
    expect($('tournamentRenameBtn')).not.toBeNull();
    $('tournamentRenameBtn').click();
    expect($('renameDialog')).not.toBeNull();
    // begun: gone, and its open dialog with it
    setTournamentPhase('round_active');
    expect($('tournamentRenameBtn')).toBeNull();
    expect($('renameDialog')).toBeNull();
    showTournamentLobby(tournament({ isSpectator: true }), socket, 'me');
    expect($('tournamentRenameBtn')).toBeNull();
  });
});
