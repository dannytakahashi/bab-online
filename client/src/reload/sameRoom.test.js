/**
 * Same room on the page (docs/claude/voice.md "Same room"; main.js, Same
 * room; voice/sameRoom.js): a voice room's people changing asks
 * getVoiceSameRoom (debounced), the panel's button shows once the server
 * answered, a mark applies at once (the voice manager turns that person
 * down), the note's Undo removes only that edge, the hint shows once (held
 * until voice runs), a server restart re-marks the old group with
 * restore: true, an unanswered ask hides the button, and sign-out forgets
 * it all. One page load; every test signs in afresh.
 */
import { describe, it, expect, beforeAll, beforeEach, afterEach, vi } from 'vitest';
import { loadPage, tick, mainRoomPayload } from '../testing/fakePage.js';

vi.mock('../vendor.js', () => ({}));
vi.mock('../socket/createSocket.js', () => ({ createSocket: () => globalThis.__fakeSocket }));
vi.mock('../voice/VoiceChatManager.js', () => ({ getVoiceChatManager: () => globalThis.__fakeVoice }));

let page;
let socket;
let ui;
let kit;
let socketCount = 1;
const nextSocketId = () => `sock-${++socketCount}`;

beforeAll(async () => {
  page = await loadPage({ connected: false });
  socket = page.socket;
  ui = await import('../ui/components/VoiceChatUI.js');
  kit = await import('../ui/kit/index.js');
});

async function signIn(name) {
  socket.fire('forceLogout');
  await tick();
  socket.reconnect(nextSocketId());
  socket.fire('signInResponse', { success: true, username: name, sessionToken: `tok-${name}`, blockedUsers: [] });
  socket.fire('mainRoomJoined', mainRoomPayload());
  expect(page.session.screen).toBe('mainRoom');
  socket.clearEmits();
}

const settle = async () => { for (let i = 0; i < 20; i++) await Promise.resolve(); };

function lobby(names) {
  const members = names.map((username) => ({ socketId: username === 'me' ? socket.id : `s-${username}`, username, ready: false, playing: true }));
  return {
    lobbyId: 'L1', name: 'Family', messages: [],
    players: members.slice(0, 4).map(({ socketId, username, ready }) => ({ socketId, username, ready })),
    members, host: 'me', settings: { spectatorsCanTalk: true }, capacity: 8,
  };
}

/** In a lobby with ann (voice running), the panel open on ann's row. */
async function inLobbyWithAnn() {
  socket.fire('lobbyCreated', lobby(['me', 'ann']));
  await vi.waitFor(() => expect(page.voice.active).toBe(true));
  page.voice.getPeers = vi.fn(() => [{ socketId: 's-ann', username: 'ann' }]);
  page.voice.peers.set('s-ann', { username: 'ann' });
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] });
  socket.fire('voicePeerList', { peers: [{ socketId: 's-ann', username: 'ann' }] });
  ui.showVoiceOverlay({ byClick: true });
}

const annButton = () => [...document.querySelectorAll('#voice-overlay-players .voice-row__same-room')][0];
const notice = () => document.querySelector('.same-room-notice');
const noticeButton = (label) => [...(notice()?.querySelectorAll('button') || [])].find((b) => b.textContent === label);
const turnedDown = (u) => !!page.voice.sameRoom?.(u);
const STATE = (extra = {}) => ({ bootId: 'b1', group: [], peers: [{ username: 'ann', capable: true }], ...extra });

beforeEach(async () => {
  await signIn('me');
  kit.clearToasts();
});

afterEach(() => {
  ui.removeVoiceOverlay();
  socket.fire('leftLobby');
  vi.useRealTimers();
  page.voice.peers.clear();
});

describe('the ask and the button', () => {
  it('a voicePeerList asks once 500 ms later; the button shows only after the answer', async () => {
    await inLobbyWithAnn();
    socket.fire('voicePeerJoined', { socketId: 's-ann', username: 'ann' });
    expect(socket.emitted('getVoiceSameRoom')).toEqual([]);
    vi.advanceTimersByTime(500);
    expect(socket.emitted('getVoiceSameRoom')).toEqual([{}]);
    expect(annButton().hidden).toBe(true);
    socket.fire('voiceSameRoom', STATE());
    expect(annButton().hidden).toBe(false);
    expect(annButton().getAttribute('aria-label')).toBe('Same room as ann');
  });

  it('a click marks ann at once (turned down, pressed, tagged); the ack keeps it; a second click unmarks', async () => {
    await inLobbyWithAnn();
    socket.fire('voiceSameRoom', STATE());
    annButton().click();
    expect(socket.emitted('setVoiceSameRoom')).toEqual([{ username: 'ann', on: true }]);
    expect(turnedDown('ann')).toBe(true);
    expect(annButton().getAttribute('aria-pressed')).toBe('true');
    expect(document.querySelector('#voice-overlay-players .voice-row.is-same-room .voice-row__tags').textContent).toBe('Same room');
    socket.fire('voiceSameRoom', STATE({ group: ['ann'], ack: { username: 'ann', on: true } }));
    vi.advanceTimersByTime(5000);
    expect(turnedDown('ann')).toBe(true);
    annButton().click();
    expect(socket.emitted('setVoiceSameRoom').at(-1)).toEqual({ username: 'ann', on: false });
    expect(turnedDown('ann')).toBe(false);
  });

  it('refused: the toast, and ann plays again', async () => {
    await inLobbyWithAnn();
    socket.fire('voiceSameRoom', STATE());
    annButton().click();
    socket.fire('voiceSameRoom', STATE({ ack: { username: 'ann', on: true }, refused: true }));
    expect(turnedDown('ann')).toBe(false);
    expect(document.body.textContent).toContain("Same room isn't available for ann right now.");
  });

  it('an old app: the row says so and a toast says it once', async () => {
    await inLobbyWithAnn();
    socket.fire('voiceSameRoom', STATE({ peers: [{ username: 'ann', capable: false }] }));
    annButton().click();
    const line = document.querySelector('#voice-overlay-players .voice-row__old-client');
    expect(line.hidden).toBe(false);
    expect(line.textContent).toBe("Ask ann to mute you. Their app can't do this yet.");
    const toasts = () => [...document.querySelectorAll('.kit-toast')].filter((t) => t.textContent.includes('Ask ann to mute you')).length;
    expect(toasts()).toBe(1);
    socket.fire('voiceSameRoom', STATE({ group: ['ann'], peers: [{ username: 'ann', capable: false }], ack: { username: 'ann', on: true } }));
    expect(toasts()).toBe(1);
  });

  it('no answer in 5 s (SAME_ROOM=off, an older server): nothing applies, no button', async () => {
    await inLobbyWithAnn();
    socket.fire('voiceSameRoom', STATE({ group: ['ann'] }));
    expect(turnedDown('ann')).toBe(true);
    socket.fire('voicePeerJoined', { socketId: 's-bob', username: 'bob' });
    vi.advanceTimersByTime(500 + 5000);
    expect(turnedDown('ann')).toBe(false);
    expect(annButton().hidden).toBe(true);
  });
});

describe('the note and its Undo', () => {
  it('"ann marked you as in the same room." [Undo] sends the link removal; it never takes focus', async () => {
    await inLobbyWithAnn();
    const focused = document.activeElement;
    socket.fire('voiceSameRoom', STATE({ group: ['ann'], change: { by: 'ann', on: true } }));
    expect(turnedDown('ann')).toBe(true);
    expect(notice().textContent).toContain('ann marked you as in the same room.');
    expect(document.querySelector('.same-room-notice-region').getAttribute('aria-live')).toBe('polite');
    expect(document.activeElement).toBe(focused);
    noticeButton('Undo').click();
    expect(socket.emitted('setVoiceSameRoom')).toEqual([{ username: 'ann', on: false, link: true }]);
    expect(turnedDown('ann')).toBe(false);
    expect(notice()).toBeNull();
  });

  it('a removal is a plain toast; the note hides after 10 s', async () => {
    await inLobbyWithAnn();
    socket.fire('voiceSameRoom', STATE({ group: ['ann'], change: { by: 'ann', on: true } }));
    vi.advanceTimersByTime(10000);
    expect(notice()).toBeNull();
    socket.fire('voiceSameRoom', STATE({ group: [], change: { by: 'ann', on: false } }));
    expect(notice()).toBeNull();
    expect(document.body.textContent).toContain('ann turned off Same room with you.');
  });
});

describe('the hint', () => {
  it('shown once per person; [Same room] marks; a second hint for ann never shows', async () => {
    await inLobbyWithAnn();
    socket.fire('voiceSameRoom', STATE());
    socket.fire('voiceSameRoomHint', { username: 'ann' });
    expect(notice().textContent).toContain("You and ann look like you're on the same Wi-Fi. Sitting together?");
    noticeButton('Same room').click();
    expect(socket.emitted('setVoiceSameRoom')).toEqual([{ username: 'ann', on: true }]);
    socket.fire('voiceSameRoomHint', { username: 'ann' });
    expect(notice()).toBeNull();
  });

  it('[No thanks] and the 30 s timeout decline; held while voice is off, dropped when voice stops', async () => {
    await inLobbyWithAnn();
    socket.fire('voiceSameRoom', STATE());
    socket.fire('voiceSameRoomHint', { username: 'ann' });
    noticeButton('No thanks').click();
    expect(socket.emitted('setVoiceSameRoom')).toEqual([]);
    socket.fire('voiceSameRoomHint', { username: 'bob' });
    vi.advanceTimersByTime(30000);
    expect(notice()).toBeNull();
    socket.fire('voiceSameRoomHint', { username: 'bob' });
    expect(notice()).toBeNull();
    // voice not running: held, then dropped with the room
    socket.fire('leftLobby');
    socket.fire('voiceSameRoomHint', { username: 'cat' });
    expect(notice()).toBeNull();
  });
});

describe('a server restart and sign-out', () => {
  it('a new bootId: the old group stays applied and is marked again with restore: true', async () => {
    await inLobbyWithAnn();
    socket.fire('voiceSameRoom', STATE({ group: ['ann'] }));
    socket.fire('voiceSameRoom', STATE({ bootId: 'b2', group: [] }));
    expect(socket.emitted('setVoiceSameRoom')).toEqual([{ username: 'ann', on: true, restore: true }]);
    expect(turnedDown('ann')).toBe(true);
    socket.fire('voiceSameRoom', STATE({ bootId: 'b2', group: ['ann'], ack: { username: 'ann', on: true } }));
    expect(turnedDown('ann')).toBe(true);
    expect(notice()).toBeNull();
  });

  it('kept through a voice stop; gone at sign-out', async () => {
    await inLobbyWithAnn();
    socket.fire('voiceSameRoom', STATE({ group: ['ann'] }));
    socket.fire('leftLobby');
    expect(page.voice.active).toBe(false);
    expect(turnedDown('ann')).toBe(true);
    vi.useRealTimers();
    socket.fire('forceLogout');
    await tick();
    expect(turnedDown('ann')).toBe(false);
  });
});
