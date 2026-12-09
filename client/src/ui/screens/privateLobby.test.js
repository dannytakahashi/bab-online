/**
 * Private lobbies on the web (owner 2026-12-08): the game lobby's "Make
 * lobby private" switch under "Rotate partners" with its password box
 * (GameLobby.js: setLobbyPrivate), and the main room's "Join private game"
 * button and password dialog (MainRoom.js: joinPrivateLobby, the answer
 * through joinPrivateAnswered).
 */
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';
import { showGameLobby, removeGameLobby, updateLobbyPlayersList, PRIVATE_LABEL, PRIVATE_NOTE, PRIVATE_HINTS, PRIVATE_DEBOUNCE_MS } from './GameLobby.js';
import { showMainRoom, removeMainRoom, joinPrivateAnswered, JOIN_PRIVATE_LABEL, JOIN_PRIVATE_FAILED } from './MainRoom.js';
import { lobbyScreenData, followLobbyState } from './lobbyScreenData.js';

function fakeSocket() {
  const sent = [];
  return { sent, emit: vi.fn((event, data) => sent.push([event, data])), emitted: (e) => sent.filter(([n]) => n === e).map(([, d]) => d) };
}

function lobby(names, { host = 'me', priv = false, password, mode = null } = {}) {
  const members = names.map((username) => ({ socketId: `s-${username}`, username, ready: false, playing: true }));
  return {
    lobbyId: 'L1',
    players: members.slice(0, 4).map(({ socketId, username, ready }) => ({ socketId, username, ready })),
    members, host, settings: { spectatorsCanTalk: true }, capacity: 8, messages: [],
    ...(priv ? { private: true } : {}),
    ...(password !== undefined ? { privatePassword: password } : {}),
    ...(mode ? { mode } : {}),
  };
}

const $ = (id) => document.getElementById(id);
const sw = () => $('lobbyPrivateSwitch');
const box = () => $('lobbyPrivatePassword');
const hint = () => $('lobbyPrivateHint');
const section = () => $('lobbyPrivate');
const update = (data, me = 'me') => updateLobbyPlayersList(null, data.players, me, { lobby: data });
const type = (input, value) => {
  input.value = value;
  input.dispatchEvent(new Event('input', { bubbles: true }));
};

let socket;
beforeEach(() => {
  socket = fakeSocket();
  vi.useFakeTimers();
});
afterEach(() => {
  removeGameLobby();
  removeMainRoom();
  document.body.replaceChildren();
  vi.useRealTimers();
  vi.restoreAllMocks();
});

describe('the lobby\'s "Make lobby private" switch', () => {
  it('the host: under Rotate partners, off, no password box; a tap sends on and waits for the server', () => {
    showGameLobby(lobby(['me', 'ann']), socket, 'me');
    expect(section().hidden).toBe(false);
    expect(section().previousElementSibling.id).toBe('lobbyRotatePartners');
    expect(sw().getAttribute('role')).toBe('switch');
    expect(sw().textContent).toBe(PRIVATE_LABEL);
    expect(PRIVATE_LABEL).toBe('Make lobby private');
    expect(sw().getAttribute('aria-checked')).toBe('false');
    expect(box()).toBeNull();
    expect($('lobbyStatus').textContent).not.toContain('Private');

    sw().click();
    expect(socket.emitted('setLobbyPrivate')).toEqual([{ on: true }]);
    expect(sw().classList.contains('is-pending')).toBe(true);

    update(lobby(['me', 'ann'], { priv: true, password: '' }));
    expect(sw().getAttribute('aria-checked')).toBe('true');
    expect(sw().classList.contains('is-pending')).toBe(false);
    // the password box appears next to the switch, with its line
    expect(box()).not.toBeNull();
    expect(box().previousElementSibling).toBe(sw());
    expect(box().type).toBe('text');
    expect(box().maxLength).toBe(32);
    expect(hint().textContent).toBe(PRIVATE_HINTS.none);
    expect($('lobbyStatus').textContent).toMatch(/^Private · /);
  });

  it('the password is sent as typed, debounced and trimmed; the server\'s answer sets the line', () => {
    showGameLobby(lobby(['me', 'ann'], { priv: true, password: '' }), socket, 'me');
    box().focus();
    type(box(), 'fel');
    type(box(), ' felt42 ');
    expect(socket.emitted('setLobbyPrivate')).toEqual([]);
    vi.advanceTimersByTime(PRIVATE_DEBOUNCE_MS);
    expect(socket.emitted('setLobbyPrivate')).toEqual([{ on: true, password: 'felt42' }]);

    update(lobby(['me', 'ann'], { priv: true, password: 'felt42' }));
    expect(hint().textContent).toBe(PRIVATE_HINTS.set);
    expect(hint().classList.contains('is-error')).toBe(false);
    // the box keeps what the host typed while they are in it
    expect(box().value).toBe(' felt42 ');
  });

  it('a password the server refused (taken) says so and keeps the typed text', () => {
    showGameLobby(lobby(['me', 'ann'], { priv: true, password: 'mine' }), socket, 'me');
    expect(box().value).toBe('mine');
    expect(hint().textContent).toBe(PRIVATE_HINTS.set);
    type(box(), 'felt42');
    vi.advanceTimersByTime(PRIVATE_DEBOUNCE_MS);
    update(lobby(['me', 'ann'], { priv: true, password: 'mine' }));
    expect(hint().textContent).toBe(PRIVATE_HINTS.taken);
    expect(hint().classList.contains('is-error')).toBe(true);
    expect(box().value).toBe('felt42');
  });

  it('a lobby event while typing leaves the box and its line alone', () => {
    showGameLobby(lobby(['me', 'ann'], { priv: true, password: '' }), socket, 'me');
    type(box(), 'fe');
    update(lobby(['me', 'ann', 'bob'], { priv: true, password: '' }));
    expect(box().value).toBe('fe');
    expect(hint().textContent).toBe(PRIVATE_HINTS.none);
  });

  it('turning it off removes the box; no debounced password is sent after', () => {
    showGameLobby(lobby(['me', 'ann'], { priv: true, password: 'felt42' }), socket, 'me');
    type(box(), 'other');
    sw().click();
    expect(socket.emitted('setLobbyPrivate')).toEqual([{ on: false }]);
    update(lobby(['me', 'ann']));
    expect(box()).toBeNull();
    expect(hint()).toBeNull();
    vi.advanceTimersByTime(PRIVATE_DEBOUNCE_MS * 2);
    expect(socket.emitted('setLobbyPrivate')).toEqual([{ on: false }]);
  });

  it('everyone else: nothing while public, a note and "Private" in the status while private, never the switch or the password', () => {
    showGameLobby(lobby(['ann', 'me'], { host: 'ann' }), socket, 'me');
    expect(section().hidden).toBe(true);
    update(lobby(['ann', 'me'], { host: 'ann', priv: true }));
    expect(section().hidden).toBe(false);
    expect(section().textContent).toBe(PRIVATE_NOTE);
    expect(sw()).toBeNull();
    expect(box()).toBeNull();
    expect($('lobbyStatus').textContent).toMatch(/^Private · /);
  });

  it('a Get Your Bid lobby has it too; an older server (no family keys) has none', () => {
    showGameLobby(lobby(['me', 'ann'], { mode: 'gyb' }), socket, 'me');
    expect(sw()).not.toBeNull();
    removeGameLobby();
    const old = lobby(['me', 'ann']);
    for (const key of ['members', 'host', 'settings', 'capacity']) delete old[key];
    showGameLobby(old, socket, 'me');
    expect(section().hidden).toBe(true);
  });

  it('the first payload and the remembered lobby carry the keys', () => {
    const data = lobbyScreenData(lobby(['me', 'ann'], { priv: true, password: 'felt42' }));
    expect(data).toMatchObject({ private: true, privatePassword: 'felt42' });
    // a family event without them: public again; an event without the family keys says nothing
    followLobbyState(data, { players: [], reconnecting: [] });
    expect(data.private).toBe(true);
    followLobbyState(data, lobby(['me', 'ann']));
    expect(data.private).toBeUndefined();
    expect(data.privatePassword).toBeUndefined();
  });
});

describe('the main room\'s "Join private game"', () => {
  const room = () => showMainRoom({ lobbies: [], inProgressGames: [], tournaments: [], messages: [], onlineUsers: [] }, socket, 'me');
  const dialog = () => $('joinPrivateDialog');

  it('a button under the rooms opens a password prompt; nothing is sent until Join', () => {
    room();
    const btn = $('joinPrivateBtn');
    expect(btn.textContent).toBe(JOIN_PRIVATE_LABEL);
    expect(JOIN_PRIVATE_LABEL).toBe('Join private game');
    // after the list, inside the rooms column
    expect($('mainRoomLobbyList').nextElementSibling.contains(btn)).toBe(true);
    btn.click();
    expect(dialog().querySelector('.kit-modal__title').textContent).toBe('Join private game');
    expect(document.activeElement).toBe($('joinPrivatePassword'));
    expect(socket.emitted('joinPrivateLobby')).toEqual([]);
    // an empty box sends nothing
    $('joinPrivateSubmit').click();
    expect(socket.emitted('joinPrivateLobby')).toEqual([]);
  });

  it('Join (or Enter) sends the trimmed password once; a wrong one shows the server\'s words and the dialog stays', () => {
    room();
    $('joinPrivateBtn').click();
    type($('joinPrivatePassword'), ' hunter2 ');
    dialog().querySelector('form').dispatchEvent(new Event('submit', { cancelable: true }));
    $('joinPrivateSubmit').click();
    expect(socket.emitted('joinPrivateLobby')).toEqual([{ password: 'hunter2' }]);
    expect($('joinPrivateSubmit').disabled).toBe(true);

    joinPrivateAnswered({ success: false, message: 'No private game with this password exists.' });
    expect(dialog()).not.toBeNull();
    expect($('joinPrivateError').textContent).toBe('No private game with this password exists.');
    expect($('joinPrivateError').getAttribute('role')).toBe('alert');
    expect($('joinPrivateSubmit').disabled).toBe(false);
    // typing again clears it; a refusal without words has a fallback
    type($('joinPrivatePassword'), 'felt42');
    expect($('joinPrivateError').textContent).toBe('');
    $('joinPrivateSubmit').click();
    joinPrivateAnswered({ success: false });
    expect($('joinPrivateError').textContent).toBe(JOIN_PRIVATE_FAILED);
  });

  it('an accepted join closes the dialog; Cancel sends nothing; the dialog goes with the main room', () => {
    room();
    $('joinPrivateBtn').click();
    type($('joinPrivatePassword'), 'felt42');
    $('joinPrivateSubmit').click();
    joinPrivateAnswered({ success: true });
    expect(dialog()).toBeNull();

    $('joinPrivateBtn').click();
    [...dialog().querySelectorAll('button')].find((b) => b.textContent === 'Cancel').click();
    expect(dialog()).toBeNull();
    expect(socket.emitted('joinPrivateLobby')).toEqual([{ password: 'felt42' }]);

    $('joinPrivateBtn').click();
    removeMainRoom();
    expect(dialog()).toBeNull();
    // a late answer with no dialog is ignored
    expect(() => joinPrivateAnswered({ success: false, message: 'x' })).not.toThrow();
  });
});
