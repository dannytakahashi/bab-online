/**
 * A tournament table's voice on the page (main.js "Tournament voice";
 * docs/claude/voice.md "Tournament voice" and "SFU voice, web"): its players
 * and the tournament members watching it, on a Cloudflare SFU room (an
 * sfuRoster with the table's gameId) or on the mesh:
 *   - a player: the roster at seating (before gameStart names the game) is
 *     the table's, and its members are the company
 *   - a member watching from the tournament lobby: voice from voiceSettings,
 *     the mic button, no voice alone (the rings: table/shoulderViewTournament.test.js)
 *   - the switch from the SFU to the mesh keeps voice running; voice full
 *   - the score screen: the room goes on; the lobby's roster there (a
 *     reconnect) ends it; Return to Tournament; the next round over it
 *   - reconnects and a lazy watcher: one voice start, never two
 * One page load; every test signs in afresh. The voice manager is the
 * page's fake (testing/fakePage.js: createFakeSfu for its SFU room); the
 * same page on the real one: tournamentTableMute.test.js.
 */
import { describe, it, expect, beforeAll, beforeEach, afterEach, vi } from 'vitest';
import { loadPage, tick, mainRoomPayload, tournamentPayload, seatDeal, spectatorState, clientState } from '../testing/fakePage.js';
import { VOICE_ALONE_GRACE_MS } from '../voice/voiceCompany.js';
import { clientHello } from '../utils/avatar.js';
import { clearToasts } from '../ui/kit/index.js';

vi.mock('../vendor.js', () => ({}));
vi.mock('../socket/createSocket.js', () => ({ createSocket: () => globalThis.__fakeSocket }));
vi.mock('../voice/VoiceChatManager.js', () => ({ getVoiceChatManager: () => globalThis.__fakeVoice }));

let page;
let socket;
let sfu;
let socketCount = 1;
const nextSocketId = () => `sock-${++socketCount}`;
const settle = async () => { for (let i = 0; i < 30; i++) await Promise.resolve(); };
const muteButton = () => document.getElementById('voice-mute-btn');
const pill = () => document.getElementById('spectating-indicator')?.textContent || '';

beforeAll(async () => {
  page = await loadPage({ connected: false });
  socket = page.socket;
  sfu = page.voice.sfu;
});

beforeEach(async () => {
  socket.fire('forceLogout');
  await tick();
  socket.reconnect(nextSocketId());
  socket.fire('signInResponse', { success: true, username: 'me', sessionToken: 'tok-me', blockedUsers: [] });
  socket.fire('mainRoomJoined', mainRoomPayload());
  expect(page.session.screen).toBe('mainRoom');
  clearToasts();
  quiet();
});

afterEach(() => {
  vi.useRealTimers();
});

function quiet() {
  socket.clearEmits();
  for (const fn of ['shutdown', 'initialize', 'connectToPeer', 'closeMeshCalls']) page.voice[fn].mockClear();
  for (const fn of ['enterRoom', 'exitRoom', 'onMeshEvent']) sfu[fn].mockClear();
}

const row = (username) => ({ username, sessionId: null, trackName: null, state: 'live' });
const roster = (names, { gameId = null, status = 'admitted', rev = 1 } = {}) => ({
  tournamentId: 't1', ...(gameId ? { gameId } : {}), bootId: 'boot1', rev, status, cap: 100, graceMs: 38000,
  self: status === 'admitted' ? { sessionId: null, trackName: null, state: 'live' } : null,
  members: names.map(row),
});
const member = (event, username, { gameId = null, rev = 2 } = {}) => ({
  tournamentId: 't1', ...(gameId ? { gameId } : {}), bootId: 'boot1', rev, event, member: row(username),
});
const settings = (gameId, role = 'spectator') => ({ gameId, host: null, spectatorsCanTalk: true, role, canTalk: role !== 'none', canChange: false });

/** The tournament lobby and its own SFU room. */
async function lobby(names = ['bob']) {
  socket.fire('tournamentJoined', { ...tournamentPayload({ creator: 'me' }), players: ['me', ...names].map((username) => ({ username, socketId: `s-${username}`, ready: false, connected: true })) });
  socket.fire('sfuRoster', roster(names));
  await settle();
  expect(page.session.screen).toBe('tournamentLobby');
}

/** The round's table for me, in the server's order: out of the lobby room, assignment, draw, seating, the table's voice events, the deal. */
async function seatAt(names, { gameId = 'g7', voice = () => {}, from = 'lobby' } = {}) {
  if (from === 'lobby') socket.fire('sfuRoster', roster([], { status: 'out', rev: 5 }));
  socket.fire('tournamentGameAssignment', { gameId, tournamentId: 't1', roundNumber: 1 });
  socket.fire('allPlayersReady', { gameId });
  socket.fire('startDraw', { start: true });
  expect(page.session.screen).toBe('table');
  socket.fire('positionUpdate', {
    gameId, positions: [1, 2, 3, 4], pics: [1, 2, 3, 4],
    sockets: names.map((n) => (n === 'me' ? socket.id : n.startsWith('🤖') ? `bot:${n}` : `s-${n}`)),
    usernames: names.map((username) => ({ username })), isBot: names.map((n) => n.startsWith('🤖')),
  });
  voice();
  socket.fire('createUI', {});
  await settle();
  // the deal names the game to GameState only now
  socket.fire('gameStart', seatDeal({ gameId }));
  await settle();
}

/** Watch a table from the tournament lobby, in the server's order. */
async function watch(gameId, { sfuNames = null, role = 'spectator' } = {}) {
  socket.fire('sfuRoster', roster([], { status: 'out', rev: 6 }));
  socket.fire('spectatorJoined', spectatorState({ gameId }));
  if (sfuNames) socket.fire('sfuRoster', roster(sfuNames, { gameId }));
  if (role) socket.fire('voiceSettings', settings(gameId, role));
  await settle();
  expect(page.session.role).toBe('spectator');
}

const gameEnd = async () => {
  socket.fire('gameEnd', { score: { team1: 300, team2: 120 }, playerStats: {}, tournamentId: 't1' });
  await settle();
  expect(page.session.screen).toBe('gameEnd');
};
const clickReturn = async () => {
  document.querySelector('#finalScoreOverlay .kit-modal__actions button').click();
  await settle();
  expect(page.session.screen).toBe('tournamentLobby');
};

describe('a player at a tournament table on the SFU', () => {
  it('this bundle says sfuTables, always with sfuVoice', () => {
    for (const capable of [true, false]) {
      expect(clientHello('1.0.0', 'b', capable).caps).toEqual(expect.arrayContaining(['sfuVoice', 'sfuTables']));
    }
  });

  it('the lobby\'s voice ends, the table\'s roster at seating (before gameStart) is used, voice runs without a mesh call', async () => {
    await lobby();
    expect(page.voice.initialize).toHaveBeenCalledTimes(1);
    await seatAt(['me', 'bob', '🤖 Mary', '🤖 Pat'], { voice: () => {
      socket.fire('sfuRoster', roster(['bob'], { gameId: 'g7' }));
      expect(page.gameState.gameId).toBeNull();
      expect(sfu.mode).toBe('sfu');
    } });
    expect(sfu.place).toBe('table');
    expect(page.voice.initialize).toHaveBeenCalledTimes(2);
    expect(page.voice.connectToPeer).not.toHaveBeenCalled();
    expect(muteButton()).not.toBeNull();
  });

  it('the roster is the company: a table-mate with no voice is none (stops after the grace), a watcher who joins is', async () => {
    vi.useFakeTimers();
    await lobby();
    await seatAt(['me', 'bob', '🤖 Mary', '🤖 Pat'], { voice: () => socket.fire('sfuRoster', roster([], { gameId: 'g7' })) });
    await vi.advanceTimersByTimeAsync(VOICE_ALONE_GRACE_MS + 100);
    expect(page.voice.active).toBe(false);
    expect(muteButton()).toBeNull();
    socket.fire('sfuMember', member('joined', 'zed', { gameId: 'g7' }));
    await settle();
    expect(page.voice.active).toBe(true);
    expect(muteButton()).not.toBeNull();
    // another room's news is not this table's
    socket.fire('sfuMember', member('left', 'zed', { rev: 9 }));
    expect(sfu.hasCompany()).toBe(true);
  });

  it('a roster of another table is not used', async () => {
    await lobby();
    await seatAt(['me', '🤖 Mary', '🤖 Pat', '🤖 Ned'], { voice: () => socket.fire('sfuRoster', roster(['bob'], { gameId: 'g9' })) });
    expect(sfu.mode).toBe(null);
    expect(page.voice.active).toBe(false);
  });

  it('a shipped app comes to the table: "out", then the mesh lists; voice goes on, now with mesh calls', async () => {
    vi.useFakeTimers();
    await lobby();
    await seatAt(['me', 'bob', 'cat', '🤖 Pat'], { voice: () => socket.fire('sfuRoster', roster(['bob'], { gameId: 'g7' })) });
    quiet();
    socket.fire('sfuRoster', roster([], { gameId: 'g7', status: 'out', rev: 3 }));
    socket.fire('voicePeerList', { peers: [{ socketId: 's-bob', username: 'bob' }, { socketId: 's-cat', username: 'cat' }] });
    await vi.advanceTimersByTimeAsync(VOICE_ALONE_GRACE_MS + 100);
    expect(sfu.mode).toBe('mesh');
    expect(page.voice.connectToPeer.mock.calls).toEqual([['s-bob', 'bob'], ['s-cat', 'cat']]);
    expect(page.voice.shutdown).not.toHaveBeenCalled();
    expect(page.voice.active).toBe(true);
  });

  it('a reconnect at the table: the place and the room are kept for the roster after rejoinSuccess, voice never stops', async () => {
    await lobby();
    await seatAt(['me', 'bob', '🤖 Mary', '🤖 Pat'], { voice: () => socket.fire('sfuRoster', roster(['bob'], { gameId: 'g7' })) });
    quiet();
    socket.reconnect(nextSocketId());
    socket.fire('restoreSessionResponse', { success: true, username: 'me', blockedUsers: [], activeGameId: 'g7', activeTournamentId: 't1' });
    socket.fire('rejoinSuccess', clientState({ gameId: 'g7', names: ['me', 'bob', '🤖 Mary', '🤖 Pat'], tournamentId: 't1' }));
    expect(sfu.enterRoom).not.toHaveBeenCalled();
    expect(sfu.mode).toBe('sfu');
    expect(sfu.awaitRoster).toHaveBeenCalled();
    socket.fire('sfuRoster', roster(['bob'], { gameId: 'g7', rev: 4 }));
    socket.fire('voiceSettings', settings('g7', 'player'));
    await settle();
    expect(sfu.members().map((m) => m.username)).toEqual(['bob']);
    expect(page.voice.shutdown).not.toHaveBeenCalled();
    expect(page.voice.initialize).not.toHaveBeenCalled();
  });

  it('a watching owner (a bot plays the seat) back on a new page: rejoinSuccess and voiceSettings start voice once', async () => {
    socket.fire('rejoinSuccess', clientState({ gameId: 'g7', isLazy: true, tournamentId: 't1' }));
    socket.fire('sfuRoster', roster(['bob'], { gameId: 'g7' }));
    socket.fire('voiceSettings', settings('g7'));
    await settle();
    expect(page.session.role).toBe('lazy');
    expect(page.voice.initialize).toHaveBeenCalledTimes(1);
    // /active: the same voice goes on
    socket.fire('restorePlayerState', clientState({ gameId: 'g7', tournamentId: 't1' }));
    socket.fire('sfuRoster', roster(['bob'], { gameId: 'g7', rev: 2 }));
    socket.fire('voiceSettings', settings('g7', 'player'));
    await settle();
    expect(page.session.role).toBe('player');
    expect(page.voice.initialize).toHaveBeenCalledTimes(1);
    expect(page.voice.shutdown).not.toHaveBeenCalled();
  });

  it('a watching owner whose table moves to the mesh (role none): voice and the mic button go at once, nothing says "full"; /active starts them again', async () => {
    socket.fire('rejoinSuccess', clientState({ gameId: 'g7', isLazy: true, names: ['me', 'bob', '🤖 Mary', '🤖 Pat'], tournamentId: 't1' }));
    socket.fire('sfuRoster', roster(['bob'], { gameId: 'g7' }));
    socket.fire('voiceSettings', settings('g7'));
    await settle();
    expect(muteButton()).not.toBeNull();
    quiet();
    socket.fire('sfuRoster', roster([], { gameId: 'g7', status: 'out', rev: 3 }));
    socket.fire('voiceSettings', settings('g7', 'none'));
    await settle();
    expect(page.voice.active).toBe(false);
    expect(muteButton()).toBeNull();
    expect(document.querySelector('.kit-toast')).toBeNull();
    expect(pill()).not.toMatch(/full/);
    // back on a new socket, still watching: none again, though bob sits there
    socket.reconnect(nextSocketId());
    socket.fire('restoreSessionResponse', { success: true, username: 'me', blockedUsers: [], activeGameId: 'g7', activeTournamentId: 't1' });
    sfu.exitRoom(); // the real one: AWAIT_ROSTER_MS with no roster
    socket.fire('rejoinSuccess', clientState({ gameId: 'g7', isLazy: true, names: ['me', 'bob', '🤖 Mary', '🤖 Pat'], tournamentId: 't1' }));
    socket.fire('voiceSettings', settings('g7', 'none'));
    await settle();
    expect(page.voice.active).toBe(false);
    quiet();
    socket.fire('restorePlayerState', clientState({ gameId: 'g7', names: ['me', 'bob', '🤖 Mary', '🤖 Pat'], tournamentId: 't1' }));
    socket.fire('voicePeerList', { peers: [{ socketId: 's-bob', username: 'bob' }] });
    socket.fire('voiceSettings', settings('g7', 'player'));
    await settle();
    expect(page.voice.active).toBe(true);
    expect(page.voice.initialize).toHaveBeenCalledTimes(1);
    expect(muteButton()).not.toBeNull();
  });
});

describe('a tournament member watching a table', () => {
  it('on the SFU: voice starts once from voiceSettings, muted, with the mic button and no "listening only"; a watch pressed again keeps it', async () => {
    await lobby();
    quiet();
    await watch('g2', { sfuNames: ['ann', 'zed'] });
    expect(sfu.place).toBe('table');
    expect(page.voice.shutdown).toHaveBeenCalled(); // the lobby's
    expect(page.voice.initialize).toHaveBeenCalledTimes(1);
    expect(page.voice.connectToPeer).not.toHaveBeenCalled();
    expect(muteButton()).not.toBeNull();
    expect(muteButton().getAttribute('aria-label')).toMatch(/Unmute/);
    expect(document.getElementById('voice-device-btn')).not.toBeNull();
    quiet();
    socket.fire('spectatorJoined', spectatorState({ gameId: 'g2' }));
    socket.fire('sfuRoster', roster(['ann', 'zed'], { gameId: 'g2', rev: 3 }));
    socket.fire('voiceSettings', settings('g2'));
    await settle();
    expect(page.voice.initialize).not.toHaveBeenCalled();
    expect(page.voice.shutdown).not.toHaveBeenCalled();
    expect(sfu.enterRoom).not.toHaveBeenCalled();
  });

  it('no voice alone: at a table of bots nothing starts until another member is listed', async () => {
    await lobby();
    quiet();
    await watch('g2', { sfuNames: [] });
    expect(page.voice.initialize).not.toHaveBeenCalled();
    socket.fire('sfuMember', member('joined', 'zed', { gameId: 'g2' }));
    await settle();
    expect(page.voice.initialize).toHaveBeenCalledTimes(1);
  });

  it('no voice event (an old server, or an app that needs the mesh and no room): nothing starts', async () => {
    await lobby();
    quiet();
    await watch('g2', { role: null });
    expect(page.voice.initialize).not.toHaveBeenCalled();
    expect(muteButton()).toBeNull();
  });

  it('at a mesh table: voice from voiceSettings and the calls; the ninth person is told voice is full', async () => {
    await lobby();
    quiet();
    await watch('g2');
    socket.fire('voicePeerList', { peers: [{ socketId: 's-ann', username: 'ann' }] });
    await settle();
    expect(page.voice.initialize).toHaveBeenCalledTimes(1);
    expect(page.voice.connectToPeer.mock.calls).toEqual([['s-ann', 'ann']]);
    socket.fire('voiceSettings', settings('g2', 'none'));
    await settle();
    expect(page.voice.active).toBe(false);
    expect(muteButton()).toBeNull();
    expect(pill()).toMatch(/Voice is full \(8 people\)$/);
  });

  it('/leave: the table\'s room is left, the lobby\'s voice starts; a late voiceSettings of that table changes nothing', async () => {
    await lobby();
    await watch('g2', { sfuNames: ['ann'] });
    quiet();
    socket.fire('sfuRoster', roster([], { gameId: 'g2', status: 'out', rev: 3 }));
    socket.fire('leftGame');
    expect(page.session.screen).toBe('tournamentLobby');
    expect(sfu.place).toBe('lobby');
    socket.fire('voiceSettings', settings('g2', 'none'));
    expect(document.querySelector('.kit-toast')).toBeNull();
    socket.fire('tournamentJoined', tournamentPayload());
    socket.fire('sfuRoster', roster(['bob'], { rev: 7 }));
    await settle();
    expect(page.voice.initialize).toHaveBeenCalledTimes(1);
    expect(sfu.members().map((m) => m.username)).toEqual(['bob']);
    expect(document.querySelector('#tournamentLobbyContainer #lobbyVoiceSlot').contains(muteButton())).toBe(true);
  });

  it('another table straight from this one: a room each', async () => {
    await lobby();
    await watch('g2', { sfuNames: ['ann'] });
    quiet();
    socket.fire('sfuRoster', roster([], { gameId: 'g2', status: 'out', rev: 3 }));
    socket.fire('spectatorJoined', spectatorState({ gameId: 'g3' }));
    expect(sfu.exitRoom).toHaveBeenCalled();
    expect(sfu.place).toBe('table');
    socket.fire('sfuRoster', roster(['eve'], { gameId: 'g3' }));
    socket.fire('voiceSettings', settings('g3'));
    await settle();
    expect(page.voice.shutdown).toHaveBeenCalled();
    expect(page.voice.initialize).toHaveBeenCalledTimes(1);
    expect(sfu.members().map((m) => m.username)).toEqual(['eve']);
  });
});

describe('the score screen', () => {
  const table = async (from = 'lobby', gameId = 'g7') => seatAt(['me', 'bob', '🤖 Mary', '🤖 Pat'], { gameId, from, voice: () => socket.fire('sfuRoster', roster(['bob', 'zed'], { gameId })) });

  it('the table\'s room goes on (its rosters and members too) until Return to Tournament', async () => {
    await lobby();
    await table();
    quiet();
    await gameEnd();
    expect(page.voice.active).toBe(true);
    socket.fire('sfuMember', member('left', 'zed', { gameId: 'g7' }));
    expect(sfu.members().map((m) => m.username)).toEqual(['bob']);
    socket.fire('sfuRoster', roster(['bob', 'cat'], { gameId: 'g7', rev: 4 }));
    expect(sfu.members().map((m) => m.username)).toEqual(['bob', 'cat']);
    expect(page.voice.shutdown).not.toHaveBeenCalled();
    await clickReturn();
    expect(page.voice.shutdown).toHaveBeenCalledTimes(1);
    // the server's answer to it: out of the table's room, then the lobby's
    socket.fire('sfuRoster', roster([], { gameId: 'g7', status: 'out', rev: 5 }));
    socket.fire('tournamentJoined', tournamentPayload({ phase: 'round_active' }));
    socket.fire('sfuRoster', roster(['dan'], { rev: 8 }));
    await settle();
    expect(page.voice.initialize).toHaveBeenCalledTimes(1);
    expect(sfu.members().map((m) => m.username)).toEqual(['dan']);
  });

  it('a reconnect there: the lobby\'s roster ends the table\'s voice (no mic button, no lobby voice behind the results); Return starts the lobby\'s', async () => {
    await lobby();
    await table();
    await gameEnd();
    quiet();
    socket.reconnect(nextSocketId());
    socket.fire('restoreSessionResponse', { success: true, username: 'me', blockedUsers: [], activeTournamentId: 't1' });
    expect(page.voice.active).toBe(true); // nothing yet: the media goes on
    socket.fire('tournamentJoined', tournamentPayload({ phase: 'round_active' }));
    socket.fire('sfuRoster', roster(['bob'], { rev: 9 }));
    await settle();
    expect(page.session.screen).toBe('gameEnd');
    expect(page.voice.active).toBe(false);
    expect(muteButton()).toBeNull();
    expect(sfu.place).toBe(null);
    expect(page.voice.initialize).not.toHaveBeenCalled();
    socket.fire('sfuMember', member('joined', 'cat', { rev: 10 }));
    await settle();
    expect(page.voice.initialize).not.toHaveBeenCalled();
    await clickReturn();
    socket.fire('tournamentJoined', tournamentPayload({ phase: 'round_active' }));
    socket.fire('sfuRoster', roster(['bob', 'cat'], { rev: 11 }));
    await settle();
    expect(page.voice.initialize).toHaveBeenCalledTimes(1);
  });

  it('the next round over a player\'s score screen: the new table\'s roster is used', async () => {
    await lobby();
    await table();
    await gameEnd();
    socket.fire('sfuRoster', roster([], { gameId: 'g7', status: 'out', rev: 6 }));
    await table('score', 'g8');
    expect(sfu.mode).toBe('sfu');
    expect(sfu.gameId).toBe('g8');
    expect(page.voice.active).toBe(true);
  });

  it('the next round over a watcher\'s score screen: seated, and the new table\'s roster is used', async () => {
    await lobby();
    await watch('g2', { sfuNames: ['ann'] });
    await gameEnd();
    expect(page.voice.active).toBe(true);
    socket.fire('sfuRoster', roster([], { gameId: 'g2', status: 'out', rev: 6 }));
    await table('score', 'g8');
    expect(page.session.role).toBe('player');
    expect(sfu.gameId).toBe('g8');
    expect(page.voice.active).toBe(true);
  });

  it('a mesh table with one human and a watcher: the watcher is still company there', async () => {
    vi.useFakeTimers();
    await lobby();
    await seatAt(['me', '🤖 Mary', '🤖 Pat', '🤖 Ned']);
    expect(page.voice.active).toBe(false);
    socket.fire('spectatorsUpdated', { gameId: 'g7', spectators: [{ username: 'zed', pic: 2 }], count: 1 });
    socket.fire('voiceSettings', settings('g7', 'player'));
    socket.fire('voicePeerJoined', { socketId: 's-zed', username: 'zed' });
    await settle();
    expect(page.voice.active).toBe(true);
    await gameEnd();
    await vi.advanceTimersByTimeAsync(VOICE_ALONE_GRACE_MS + 100);
    expect(page.voice.active).toBe(true);
  });
});
