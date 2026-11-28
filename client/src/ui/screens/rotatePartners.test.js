/**
 * Rotate partners in the game lobby (owner 2026-11-28; GameLobby.js): the
 * host's switch sends setRotatePartners {on}, waits for the server's list,
 * and shows `rotatePartners: true` as on; everyone else sees it read-only;
 * never in a Get Your Bid lobby or without the family keys (an older
 * server).
 */
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';
import { showGameLobby, removeGameLobby, updateLobbyPlayersList, ROTATE_LABEL, ROTATE_HINT, ROTATE_HINT_READONLY } from './GameLobby.js';

function fakeSocket() {
  const sent = [];
  return { sent, emit: vi.fn((event, data) => sent.push([event, data])), emitted: (e) => sent.filter(([n]) => n === e).map(([, d]) => d) };
}

function lobby(names, { host = 'me', rotate = false, mode = null } = {}) {
  const members = names.map((username) => ({ socketId: `s-${username}`, username, ready: false, playing: true }));
  return {
    lobbyId: 'L1',
    players: members.slice(0, 4).map(({ socketId, username, ready }) => ({ socketId, username, ready })),
    members, host, settings: { spectatorsCanTalk: true }, capacity: 8, messages: [],
    ...(rotate ? { rotatePartners: true } : {}),
    ...(mode ? { mode } : {}),
  };
}

const sw = () => document.getElementById('lobbyRotateSwitch');
const section = () => document.getElementById('lobbyRotatePartners');
const update = (data, me = 'me') => updateLobbyPlayersList(null, data.players, me, { lobby: data });

let socket;
beforeEach(() => {
  socket = fakeSocket();
  vi.useFakeTimers();
});
afterEach(() => {
  removeGameLobby();
  document.body.replaceChildren();
  vi.useRealTimers();
  vi.restoreAllMocks();
});

describe('the lobby\'s Rotate partners switch', () => {
  it('the host: off by default, a labelled switch near the lobby options; a tap sends on, waits, then shows the server\'s answer', () => {
    showGameLobby(lobby(['me', 'ann', 'bob', 'cat']), socket, 'me');
    expect(section().hidden).toBe(false);
    expect(section().getAttribute('role')).toBe('group');
    expect(sw().getAttribute('role')).toBe('switch');
    expect(sw().textContent).toBe(ROTATE_LABEL);
    expect(sw().getAttribute('aria-checked')).toBe('false');
    expect(sw().disabled).toBe(false);
    expect(document.getElementById(sw().getAttribute('aria-describedby')).textContent).toBe(ROTATE_HINT);
    // it sits under the seats, next to the voice line
    expect(section().previousElementSibling.id).toBe('lobbyVoiceSettings');

    sw().click();
    expect(socket.emitted('setRotatePartners')).toEqual([{ on: true }]);
    expect(sw().getAttribute('aria-checked')).toBe('true');
    expect(sw().disabled).toBe(true);
    // a second tap while waiting sends nothing
    sw().click();
    expect(socket.emitted('setRotatePartners')).toHaveLength(1);
    // the server's list answers
    update(lobby(['me', 'ann', 'bob', 'cat'], { rotate: true }));
    expect(sw().getAttribute('aria-checked')).toBe('true');
    expect(sw().disabled).toBe(false);
    // and off again
    sw().click();
    expect(socket.emitted('setRotatePartners')).toEqual([{ on: true }, { on: false }]);
    update(lobby(['me', 'ann', 'bob', 'cat']));
    expect(sw().getAttribute('aria-checked')).toBe('false');
  });

  it('a refusal (no list comes back): the switch goes back to the lobby\'s state after 5 s', () => {
    showGameLobby(lobby(['me', 'ann']), socket, 'me');
    sw().click();
    expect(sw().getAttribute('aria-checked')).toBe('true');
    vi.advanceTimersByTime(5000);
    expect(sw().getAttribute('aria-checked')).toBe('false');
    expect(sw().disabled).toBe(false);
  });

  it('everyone else: the state, read-only, saying the host picks', () => {
    showGameLobby(lobby(['ann', 'me', 'bob'], { host: 'ann', rotate: true }), socket, 'me');
    expect(sw().getAttribute('aria-checked')).toBe('true');
    expect(sw().disabled).toBe(true);
    expect(sw().classList.contains('is-readonly')).toBe(true);
    expect(sw().title).toBe('Only the host can change this');
    expect(document.getElementById('lobbyRotateHint').textContent).toBe(ROTATE_HINT_READONLY);
    sw().click();
    expect(socket.emitted('setRotatePartners')).toEqual([]);
    // the host role passes to me: the switch is mine now
    update(lobby(['me', 'bob'], { host: 'me', rotate: true }));
    expect(sw().disabled).toBe(false);
    expect(sw().classList.contains('is-readonly')).toBe(false);
    expect(document.getElementById('lobbyRotateHint').textContent).toBe(ROTATE_HINT);
  });

  it('never in a Get Your Bid lobby, nor from a server without the family keys', () => {
    showGameLobby(lobby(['me', 'ann', 'bob'], { mode: 'gyb' }), socket, 'me');
    expect(section().hidden).toBe(true);
    expect(sw()).toBeNull();
    removeGameLobby();
    showGameLobby({ lobbyId: 'L2', players: [{ socketId: 's-me', username: 'me', ready: false }], messages: [] }, socket, 'me');
    expect(section().hidden).toBe(true);
  });

  it('never names a team by number', () => {
    showGameLobby(lobby(['me', 'ann', 'bob', 'cat'], { rotate: true }), socket, 'me');
    expect(section().textContent).not.toMatch(/Team [12]|T[12]\b|Your Team|Opponents/);
  });
});
