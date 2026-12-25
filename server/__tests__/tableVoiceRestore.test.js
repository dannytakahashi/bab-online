/**
 * Voice at a tournament's table across a deploy (server/voice/tableVoice.js;
 * docs/claude/voice.md "Tournament table voice"), LIVE_PERSIST=on through
 * deployKit: the real store, SIGTERM handoff and adoption. The hosts are not
 * saved: the successor opens a table's voice at the first return.
 *   - all new apps: an SFU room again, sessions resumed with their tokens,
 *     each roster after its carrier, never a mesh event, nothing revoked at
 *     Cloudflare by the old process
 *   - all shipped apps, one of them missing: the others are paired at once
 *   - mixed, a new app back first: one switch to the mesh
 */

jest.setTimeout(30000);
const mockDb = { current: null };
jest.mock('../database', () => require('../testUtils/persistHarness').databaseMock(mockDb));

const h = require('../testUtils/persistHarness');
const { createDeploy } = require('../testUtils/deployKit');
const { makeSocket, mulberry32 } = require('../testUtils/gameDriver');
const { setupTournament, liveTables, advanceUntil, kill } = require('../testUtils/tournamentDriver');
const { createFakeCloudflare } = require('../testUtils/fakeCloudflare');
const gameManager = require('../game/GameManager');
const { botController } = require('../game/bot');
const { Phase } = require('../game/GamePhase');
const liveStore = require('../game/persist/liveStore');
const restoreTournament = require('../game/persist/restoreTournament');
const { abortGame } = require('../socket/gameLifecycle');
const shutdown = require('../utils/shutdown');
const profileHandlers = require('../socket/profileHandlers');
const tournamentHandlers = require('../socket/tournamentHandlers');
const reconnectHandlers = require('../socket/reconnectHandlers');
const mainRoomHandlers = require('../socket/mainRoomHandlers');
const voice = require('../socket/voiceHandlers');
const sfu = require('../socket/sfuHandlers');
const cf = require('../voice/sfu/cloudflareClient');
const sfuRoom = require('../voice/sfu/sfuRoom');
const loggers = require('../utils/logger');

const SIGNALS = ['SIGTERM', 'SIGINT', 'uncaughtException', 'unhandledRejection'];
const LOGGERS = ['gameLogger', 'socketLogger', 'authLogger', 'logger', 'dbLogger'];
const SHIPPED = ['avatarUrl', 'casualSpectators', 'playAgain', 'assist', 'tutorial', 'tournamentVoice', 'cutForABuck', 'sfuVoice'];
const NEW = [...SHIPPED, 'sfuTables'];
const OFFER = { type: 'offer', sdp: ['v=0', 'o=- 1 2 IN IP4 127.0.0.1', 's=-', 't=0 0', 'm=audio 9 UDP/TLS/RTP/SAVPF 111', 'a=mid:0', 'a=sendonly', ''].join('\r\n') };
let realRandom;
let listenersBefore;
let savedEnv;
let deploy;
let fake;
let n = 0;
let req = 0;

beforeEach(() => {
    realRandom = Math.random;
    Math.random = mulberry32(67);
    listenersBefore = Object.fromEntries(SIGNALS.map((s) => [s, process.listeners(s)]));
    savedEnv = { ...process.env };
    jest.useFakeTimers();
    mockDb.current = h.liveDb();
    fake = createFakeCloudflare();
    cf._setFetchForTests(fake.fetch);
    delete process.env.VOICE_SFU_TABLES;
    Object.assign(process.env, fake.env(), { BID_CLOCK: 'off' });
    for (const name of LOGGERS) {
        for (const m of ['error', 'info', 'debug', 'warn']) jest.spyOn(loggers[name], m).mockImplementation(() => {});
    }
    for (const m of ['log', 'error', 'warn']) jest.spyOn(console, m).mockImplementation(() => {});
    deploy = null;
});

afterEach(() => {
    deploy?.close();
    for (const s of SIGNALS) {
        for (const fn of process.listeners(s)) if (!listenersBefore[s].includes(fn)) process.removeListener(s, fn);
    }
    liveStore._resetForTests();
    profileHandlers._resetStatsWritesForTests();
    shutdown._resetShutdownStateForTests({ abandonRetries: true });
    for (const id of Array.from(gameManager.games.keys())) gameManager.abortGame(id);
    for (const id of Array.from(gameManager.tournaments.keys())) gameManager.deleteTournament(id);
    gameManager._resetForTests();
    botController._resetForTests();
    tournamentHandlers._resetCleanupTimersForTests();
    sfuRoom._resetForTests();
    cf._setFetchForTests(null);
    process.env = savedEnv;
    jest.clearAllTimers();
    jest.useRealTimers();
    jest.restoreAllMocks();
    Math.random = realRandom;
});

const to = (l) => String(l.to).replace(/^self:/, '');
const sent = (inst, event, s) => inst.log.filter((l) => l.event === event && (!s || to(l) === s.id)).map((l) => l.data);
const VOICE = /^(rejoinSuccess|spectatorJoined|sfuRoster|voicePeerList|voiceSettings)$/;
const flow = (inst, s) => inst.log.filter((l) => VOICE.test(l.event) && to(l) === s.id).map((l) => (l.event === 'sfuRoster' ? `roster:${l.data.status}` : l.event));

function hello(s, caps) {
    s.data.client = { client: 'web', version: '1', build: null, caps };
    voice.rememberBlockList(s, []);
}

async function ask(inst, s, event, data = {}) {
    const requestId = `r${++req}`;
    await sfu[event](s, inst.io, { requestId, ...data });
    return sent(inst, 'sfuReply', s).find((r) => r.requestId === requestId);
}

/** Four people at one table of round 1 on A; the i-th of `caps` is the i-th one's. */
async function table(caps) {
    deploy = createDeploy({ holder: mockDb, db: mockDb.current });
    const A = await deploy.boot();
    const ctx = await setupTournament(4, { io: A.io, log: A.log });
    ctx.sockets.forEach((s, i) => hello(s, caps[i]));
    const starting = tournamentHandlers.beginTournament(ctx.sockets[0], A.io);
    await advanceUntil(() => liveTables(ctx.t).some((g) => g.entrants === null && g.stage === Phase.BIDDING), 100, 120000);
    await starting;
    const [game] = liveTables(ctx.t);
    return { A, ...ctx, gameId: game.gameId, tid: ctx.t.tournamentId };
}

async function restart(ctx) {
    await h.flushStore(ctx.A.store);
    const B = await deploy.restart({ kind: 'handoff' });
    expect(gameManager.getTournamentById(ctx.tid).voiceTables.size).toBe(0);
    return B;
}

function socketFor(inst, username, caps) {
    const s = makeSocket(`${username}-r${++n}`, inst.log, inst.io);
    gameManager.registerUser(s.id, username);
    hello(s, caps);
    return s;
}

async function back(ctx, B, i, caps) {
    const username = ctx.usernames[i];
    const s = socketFor(B, username, caps);
    await reconnectHandlers.rejoinGame(s, B.io, { gameId: ctx.gameId, username });
    return s;
}

const hostOf = (ctx) => gameManager.getTournamentById(ctx.tid).voiceTables.get(ctx.gameId);

test('all new apps: an SFU room again, each session resumed with its token, no mesh event, nothing closed at Cloudflare', async () => {
    const ctx = await table([NEW, NEW, NEW, NEW]);
    expect(hostOf(ctx).mode).toBe('sfu');
    const sessions = [];
    for (const s of ctx.sockets) {
        const r = await ask(ctx.A, s, 'sfuSession');
        await ask(ctx.A, s, 'sfuPush', { sessionId: r.sessionId, offer: OFFER, mid: '0', trackName: 'mic' });
        sessions.push(r);
    }
    await jest.advanceTimersByTimeAsync(0);
    const B = await restart(ctx);
    expect(fake.callsOf('close')).toEqual([]);
    const sockets = [];
    for (let i = 0; i < 4; i++) {
        const s = await back(ctx, B, i, NEW);
        sockets.push(s);
        expect(flow(B, s).slice(0, 3)).toEqual(['rejoinSuccess', 'roster:admitted', 'voiceSettings']);
        expect(await ask(B, s, 'sfuResume', { sessionId: sessions[i].sessionId, sessionToken: sessions[i].sessionToken, trackName: 'mic', mid: '0' })).toMatchObject({ ok: true });
    }
    expect(hostOf(ctx).mode).toBe('sfu');
    expect(sent(B, 'sfuRoster', sockets[3])[0].members.map((m) => m.trackName)).toEqual(['mic', 'mic', 'mic']);
    expect([...sent(B, 'voicePeerList'), ...sent(B, 'voicePeerJoined')]).toEqual([]);
    await jest.advanceTimersByTimeAsync(60000);
    expect(fake.callsOf('close')).toEqual([]);
});

test('all shipped apps, one missing: the others are paired as they come, with no wait and no voiceSettings', async () => {
    const ctx = await table([SHIPPED, SHIPPED, SHIPPED, SHIPPED]);
    const B = await restart(ctx);
    const sockets = [];
    for (let i = 0; i < 3; i++) {
        const s = await back(ctx, B, i, SHIPPED);
        expect(sent(B, 'voicePeerList', s).map((l) => l.peers.length)).toEqual(i === 0 ? [] : [i]);
        expect(sent(B, 'voicePeerList', s).flatMap((l) => l.peers.map((p) => p.socketId)).sort()).toEqual(sockets.map((x) => x.id).sort());
        sockets.push(s);
    }
    expect(hostOf(ctx).mode).toBe('mesh');
    expect([...sent(B, 'sfuRoster'), ...sent(B, 'voiceSettings')]).toEqual([]);
});

test('mixed, a new app back first: an SFU room, one switch when a shipped one is back, each pair once', async () => {
    const ctx = await table([NEW, NEW, SHIPPED, SHIPPED]);
    expect(hostOf(ctx).mode).toBe('mesh');
    const B = await restart(ctx);
    const sockets = [];
    for (let i = 0; i < 4; i++) sockets.push(await back(ctx, B, i, i < 2 ? NEW : SHIPPED));
    expect(sockets.map((s) => sent(B, 'sfuRoster', s).map((r) => r.status))).toEqual([['admitted', 'out'], ['admitted', 'out'], [], []]);
    const pairs = B.log.filter((l) => l.event === 'voicePeerList').flatMap((l) => l.data.peers.map((p) => [to(l), p.socketId].sort().join('|')));
    expect(pairs).toHaveLength(6);
    expect(new Set(pairs).size).toBe(6);
    expect(hostOf(ctx).mode).toBe('mesh');
});

test('a watcher back before any player opens the room; the players come to it', async () => {
    const ctx = await table([NEW, NEW, NEW, NEW]);
    const B = await restart(ctx);
    const t = gameManager.getTournamentById(ctx.tid);
    t.addPlayer('restored:w', 'Watcher', null);
    t.markPlayerDisconnected('restored:w');
    const w = socketFor(B, 'Watcher', NEW);
    mainRoomHandlers.joinAsSpectator(w, B.io, { gameId: ctx.gameId });
    await jest.advanceTimersByTimeAsync(0);
    expect(flow(B, w)).toEqual(['spectatorJoined', 'roster:admitted', 'voiceSettings']);
    const s = await back(ctx, B, 0, NEW);
    expect(sent(B, 'sfuRoster', s)[0].members.map((m) => m.username)).toEqual(['Watcher']);
});

test('nobody stays after the restore: the tournament torn down at the end of its window closes the score screen\'s room', async () => {
    const ctx = await table([NEW, NEW, NEW, NEW]);
    const B = await restart(ctx);
    const t = gameManager.getTournamentById(ctx.tid);
    const s = await back(ctx, B, 0, NEW);
    await ask(B, s, 'sfuSession');
    await abortGame(B.io, gameManager.getGameById(ctx.gameId), 'test');
    await jest.advanceTimersByTimeAsync(restoreTournament.RESTORE_ABANDON_MS - 10000);
    expect(hostOf(ctx)).toMatchObject({ over: true });
    await kill(B.io, s);
    expect(hostOf(ctx).voiceRoom.sfu.entries.size).toBe(1);
    await jest.advanceTimersByTimeAsync(11000);
    expect(gameManager.getTournamentById(ctx.tid)).toBeNull();
    expect(t.voiceTables.size).toBe(0);
});
