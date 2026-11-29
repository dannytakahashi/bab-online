// @vitest-environment jsdom
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';
import { showGameLobby, updateLobbyPlayersList, addLobbyChatMessage, removeGameLobby } from './GameLobby.js';
import { updateLobbyCards } from './lobbyRows.js';

const $ = (id) => document.getElementById(id);
const rowOf = (name) => document.querySelector(`#lobbyPlayersList .player-row[data-username="${name}"]`);
const lobby = (names, { ready = [], bots = [], host = names[0], mode, playing = names.slice(0, 4), ...more } = {}) => {
  const members = names.map((username) => ({ socketId: `s-${username}`, username, ready: ready.includes(username), playing: playing.includes(username), ...(bots.includes(username) ? { isBot: true } : {}) }));
  return { lobbyId: 'L1', name: 'Family night', players: members.slice(0, 4), members, host, settings: { spectatorsCanTalk: true }, capacity: 8, messages: [], mode, ...more };
};
const update = (data) => updateLobbyPlayersList(null, data.players, 'me', { lobby: data });

let socket;
let refuse;
beforeEach(() => {
  vi.useFakeTimers();
  refuse = false;
  socket = { emit: vi.fn(() => (refuse ? false : undefined)) };
});
afterEach(() => {
  removeGameLobby();
  document.body.replaceChildren();
  vi.useRealTimers();
});
const sent = (event) => socket.emit.mock.calls.filter(([e]) => e === event).length;
const four = ['me', 'ann', 'bob', 'cat'];

describe('the game lobby', () => {
  it('header: Leave, the lobby\'s name over its status, the voice slot', () => {
    showGameLobby(lobby(four, { ready: ['ann'] }), socket, 'me');
    expect(document.querySelector('#gameLobbyContainer .screen-title').textContent).toBe('Family night');
    expect($('lobbyStatus').textContent).toBe('Ready 1/4');
    expect($('lobbyVoiceSlot').closest('.screen-header')).not.toBeNull();
    $('lobbyLeaveBtn').click();
    expect(sent('leaveLobby')).toBe(1);
  });

  it('rows: mine marked, Host, the bot\'s name and remove, Add Bot last; nothing under the main button', () => {
    showGameLobby(lobby(['me', 'ann', 'Robo'], { bots: ['Robo'] }), socket, 'me');
    expect($('lobbyPlayersTitle').textContent).toBe('Players · 3');
    expect(rowOf('me').classList.contains('is-me')).toBe(true);
    expect(rowOf('me').textContent).toContain('(you)');
    expect(rowOf('me').querySelector('.player-row__host').textContent).toBe('Host');
    expect(rowOf('ann').querySelector('.player-row__host')).toBeNull();
    expect(rowOf('Robo').querySelector('.is-bot')).not.toBeNull();
    const remove = rowOf('Robo').querySelector('.seat-remove');
    expect(remove.getAttribute('aria-label')).toBe('Remove Robo');
    remove.click();
    expect(socket.emit).toHaveBeenCalledWith('removeBot', { botSocketId: 's-Robo' });
    expect($('lobbyMemberRows').lastElementChild.contains($('lobbyAddBotBtn'))).toBe(true);
    expect($('gameLobbyContainer').querySelector('.screen-main').lastElementChild.lastElementChild).toBe($('lobbyReadyBtn'));
  });

  it('my mark toggles ready exactly as the button does; the others\' are status only', () => {
    showGameLobby(lobby(four), socket, 'me');
    expect(document.querySelectorAll('button.ready-mark')).toHaveLength(1);
    const mark = $('lobbyMyReady');
    expect([mark.getAttribute('aria-label'), mark.getAttribute('aria-pressed')]).toEqual(['Not ready', 'false']);
    mark.focus();
    mark.click();
    expect(sent('playerReady')).toBe(1);
    expect($('lobbyMyReady')).toBe(mark);
    expect(document.activeElement).toBe(mark);
    expect([mark.getAttribute('aria-label'), mark.getAttribute('aria-pressed')]).toEqual(['Ready', 'true']);
    expect($('lobbyReadyBtn').textContent).toBe('Unready');
    expect($('lobbyCaption').textContent).toBe('Waiting for 3 players to ready up');
    expect($('lobbyStatus').textContent).toBe('Ready 1/4');
    $('lobbyReadyBtn').click();
    expect(sent('playerUnready')).toBe(1);
    expect(mark.getAttribute('aria-pressed')).toBe('false');
  });

  it('no mark button where Ready is not offered (too few, or the table full); offline changes nothing', () => {
    showGameLobby(lobby(['me', 'ann']), socket, 'me');
    expect($('lobbyMyReady')).toBeNull();
    const others = ['ann', 'bob', 'cat', 'dan'];
    update(lobby([...others, 'me'], { ready: others, playing: others }));
    expect($('lobbyMyReady')).toBeNull();
    expect($('lobbyReadyBtn').disabled).toBe(true);
    expect($('lobbyCaption').textContent).toMatch(/you will watch this game/);
    update(lobby(four));
    refuse = true;
    $('lobbyMyReady').click();
    expect($('lobbyReadyBtn').textContent).toBe('Ready');
  });

  it('an update keeps the rows, the focus and the order', () => {
    showGameLobby(lobby(four), socket, 'me');
    const ann = rowOf('ann');
    $('lobbyMyReady').focus();
    update(lobby(['me', 'ann', 'bob'], { ready: ['ann'] }));
    update(lobby(['me', 'ann', 'bob', 'dan'], { ready: ['ann'] }));
    expect(rowOf('ann')).toBe(ann);
    expect(ann.querySelector('.ready-mark.is-ready')).not.toBeNull();
    expect([...document.querySelectorAll('#lobbyMemberRows .player-row')].map((r) => r.dataset.username)).toEqual(['me', 'ann', 'bob', 'dan']);
  });

  it('pictures: the people\'s are asked for once, never a bot\'s', () => {
    showGameLobby(lobby(['me', 'ann', 'Robo'], { bots: ['Robo'] }), socket, 'me');
    vi.advanceTimersByTime(2000);
    update(lobby(['me', 'ann', 'Robo'], { bots: ['Robo'], ready: ['ann'] }));
    vi.advanceTimersByTime(2000);
    expect(socket.emit.mock.calls.filter(([e]) => e === 'playerCards')).toEqual([['playerCards', { usernames: ['me', 'ann'] }]]);
    updateLobbyCards([{ username: 'ann', profilePic: 11 }]);
    expect(rowOf('ann').querySelector('.player-row__avatar img')).not.toBeNull();
  });

  it('the chat has the main room\'s dividers', () => {
    showGameLobby(lobby(four, { messages: [{ username: 'ann', message: 'hi', timestamp: Date.now() }] }), socket, 'me');
    addLobbyChatMessage('bob', 'hello', Date.now() + 60 * 1000);
    expect(document.querySelectorAll('#lobbyChatArea .chat-divider')).toHaveLength(1);
    addLobbyChatMessage('bob', 'later', Date.now() + 3600 * 1000);
    expect(document.querySelectorAll('#lobbyChatArea .chat-divider')).toHaveLength(2);
  });
});
