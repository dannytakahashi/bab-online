/**
 * Rotate partners in the game lobby (owner 2026-11-28; GameLobby.js): the
 * host's switch sends setRotatePartners {on}, waits for the server's list,
 * and shows `rotatePartners: true` as on; everyone else gets no switch, only
 * the note "Partners rotate each game." while it is on (2026-12-06: a player
 * found the disabled switch confusing); never in a Get Your Bid lobby or without the family keys (an older
 * server).
 */
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';
import { showGameLobby, removeGameLobby, updateLobbyPlayersList, ROTATE_LABEL, ROTATE_ON_NOTE } from './GameLobby.js';
import { lobbyScreenData, followLobbyState } from './lobbyScreenData.js';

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
const note = () => document.getElementById('lobbyRotateNote');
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
    // the label alone (owner 2026-12-02): nothing is shown under the switch for the host
    expect(section().textContent).toBe(ROTATE_LABEL);
    expect(note()).toBeNull();
    // it sits under the seats, next to the voice line
    expect(section().previousElementSibling.id).toBe('lobbyVoiceSettings');

    sw().click();
    expect(socket.emitted('setRotatePartners')).toEqual([{ on: true }]);
    expect(sw().getAttribute('aria-checked')).toBe('true');
    // pending: unavailable to assistive tech, not disabled (that would drop the focus)
    expect(sw().getAttribute('aria-disabled')).toBe('true');
    expect(sw().disabled).toBe(false);
    // a second tap while waiting sends nothing
    sw().click();
    expect(socket.emitted('setRotatePartners')).toHaveLength(1);
    // the server's list answers
    update(lobby(['me', 'ann', 'bob', 'cat'], { rotate: true }));
    expect(sw().getAttribute('aria-checked')).toBe('true');
    expect(sw().disabled).toBe(false);
    expect(sw().hasAttribute('aria-disabled')).toBe(false);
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

  it('everyone else: no switch; the note only while it is on (2026-12-06)', () => {
    showGameLobby(lobby(['ann', 'me', 'bob'], { host: 'ann', rotate: true }), socket, 'me');
    expect(sw()).toBeNull();
    expect(section().hidden).toBe(false);
    expect(note().textContent).toBe(ROTATE_ON_NOTE);
    expect(ROTATE_ON_NOTE).toBe('Partners rotate each game.');
    expect(section().querySelector('button, [role="switch"]')).toBeNull();
    // the host turns it off: nothing at all
    update(lobby(['ann', 'me', 'bob'], { host: 'ann' }), 'me');
    expect(section().hidden).toBe(true);
    expect(note()).toBeNull();
    expect(sw()).toBeNull();
    // and on again: the note again
    update(lobby(['ann', 'me', 'bob'], { host: 'ann', rotate: true }), 'me');
    expect(note().textContent).toBe(ROTATE_ON_NOTE);
    expect(socket.emitted('setRotatePartners')).toEqual([]);
    // the host role passes to me: the switch is mine now, the note gone
    update(lobby(['me', 'bob'], { host: 'me', rotate: true }));
    expect(note()).toBeNull();
    expect(sw().disabled).toBe(false);
    expect(sw().getAttribute('aria-checked')).toBe('true');
    // and back to someone else with it off: nothing
    update(lobby(['bob', 'me'], { host: 'bob' }));
    expect(section().hidden).toBe(true);
    expect(sw()).toBeNull();
  });

  it('a host who hands the role on while a tap waits: the pending timer does nothing afterwards', () => {
    showGameLobby(lobby(['me', 'ann']), socket, 'me');
    const idle = vi.getTimerCount();
    sw().click();
    expect(vi.getTimerCount()).toBe(idle + 1); // the tap's 5 s fallback
    update(lobby(['ann', 'me'], { host: 'ann', rotate: true }));
    expect(sw()).toBeNull();
    expect(vi.getTimerCount()).toBe(idle); // the hand-off cleared it
    vi.advanceTimersByTime(5000);
    expect(sw()).toBeNull();
    expect(note().textContent).toBe(ROTATE_ON_NOTE);
  });

  it('everyone else with it off from the start: nothing shown', () => {
    showGameLobby(lobby(['ann', 'me', 'bob'], { host: 'ann' }), socket, 'me');
    expect(section().hidden).toBe(true);
    expect(section().children).toHaveLength(0);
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

  it('a keyboard toggle keeps the focus on the switch while it waits and after the answer (review 2026-11-28)', () => {
    showGameLobby(lobby(['me', 'ann', 'bob', 'cat']), socket, 'me');
    sw().focus();
    expect(document.activeElement).toBe(sw());
    sw().click();
    expect(socket.emitted('setRotatePartners')).toEqual([{ on: true }]);
    expect(document.activeElement).toBe(sw());
    update(lobby(['me', 'ann', 'bob', 'cat'], { rotate: true }));
    expect(document.activeElement).toBe(sw());
    // the 5 s fallback too
    sw().click();
    vi.advanceTimersByTime(5000);
    expect(document.activeElement).toBe(sw());
    expect(sw().hasAttribute('aria-disabled')).toBe(false);
  });
});

describe('the first render of a lobby with the option on (lobbyCreated, Return to Lobby: main.js lobbyScreenData)', () => {
  it('the switch reads on for the host; a member who joins sees the note', () => {
    // what main.js hands showGameLobby from lobbyCreated / lobbyReturn
    showGameLobby(lobbyScreenData(lobby(['me', 'ann', 'bob', 'cat'], { rotate: true })), socket, 'me');
    expect(sw().getAttribute('aria-checked')).toBe('true');
    expect(sw().disabled).toBe(false);
    removeGameLobby();
    showGameLobby(lobbyScreenData(lobby(['ann', 'me'], { host: 'ann', rotate: true })), socket, 'me');
    expect(sw()).toBeNull();
    expect(note().textContent).toBe(ROTATE_ON_NOTE);
    // a host who wants it off: one tap sends off
    removeGameLobby();
    showGameLobby(lobbyScreenData(lobby(['me', 'ann'], { rotate: true })), socket, 'me');
    sw().click();
    expect(socket.emitted('setRotatePartners')).toEqual([{ on: false }]);
  });

  it('keeps every lobby-state key and leaves out a blocked sender\'s chat', () => {
    const data = { ...lobby(['me', 'ann'], { rotate: true }), reconnecting: ['ann'], expected: ['bob'], mode: 'gyb', name: 'x', messages: [{ username: 'ann', message: 'hi' }, { username: 'zed', message: 'no' }] };
    const out = lobbyScreenData(data, (u) => u === 'zed');
    for (const key of ['lobbyId', 'players', 'reconnecting', 'members', 'host', 'settings', 'capacity', 'expected', 'mode', 'rotatePartners']) {
      expect(out[key]).toEqual(data[key]);
    }
    expect(out.messages).toEqual([{ username: 'ann', message: 'hi' }]);
  });

  it('the remembered lobbyReturn follows the option while the score modal is up', () => {
    const kept = lobbyScreenData(lobby(['me', 'ann']));
    followLobbyState(kept, lobby(['me', 'ann'], { rotate: true }));
    expect(kept.rotatePartners).toBe(true);
    // an event without the family keys says nothing of it
    followLobbyState(kept, { players: kept.players });
    expect(kept.rotatePartners).toBe(true);
    // a family event without it: off
    followLobbyState(kept, lobby(['me', 'ann']));
    expect('rotatePartners' in kept).toBe(false);
    // and the others as before: absent means none
    followLobbyState(kept, { ...lobby(['me', 'ann']), expected: ['bob'] });
    expect(kept.expected).toEqual(['bob']);
    followLobbyState(kept, lobby(['me', 'ann']));
    expect('expected' in kept).toBe(false);
  });
});
