/**
 * Cloudflare SFU voice, the server (PR 1; server/voice/sfu/,
 * server/socket/sfuHandlers.js, docs/claude/voice.md "SFU voice (server)"),
 * through real tournaments on the handlers (stub io / sockets, fake timers,
 * the in-memory DB) and a fake Cloudflare (server/testUtils/fakeCloudflare.js):
 *   - the flag: off = today's mesh room exactly (cap 20); on without the app
 *     configured = the mesh at most 8; on = an SFU room, decided at its first
 *     entry and kept while anyone is in it
 *   - the mesh is never in an SFU room: no voicePeerList / Joined / Left or
 *     tournamentVoiceStatus there, mesh signals refused, an old client (no
 *     sfuVoice) gets no voice, only one private line saying how to get it
 *   - the roster: sfuRoster on entry, sfuMember joined / session / published
 *     / unpublished / reconnecting / resumed / left, the bootId, the grace
 *     (38 s) and its expiry, resume with the session token (also after a
 *     restart), the line past the ceiling, cancel
 *   - the relayed API: session, push, pull (per-track errors with HTTP 200),
 *     renegotiate, close, ICE restart (the spike's form), resume, leave; 410,
 *     timeouts, the serial queue (order, superseded, busy), every refusal
 *     (requestId, limit, Joi, membership, someone else's session, cross-room
 *     pulls, blocked pairs, a block mid-call and its force close)
 *   - nothing logged carries the secret, a token or an SDP
 */

const { createMemoryDb } = require('../../testUtils/memoryDb');

const mockDb = { current: null };
jest.mock('../../database', () => ({
    getUsersCollection: () => mockDb.current.users,
    getGameRecordsCollection: () => mockDb.current.gameRecords,
    getReportsCollection: () => mockDb.current.reports,
}));

const gameManager = require('../../game/GameManager');
const tournamentHandlers = require('../tournamentHandlers');
const mainRoomHandlers = require('../mainRoomHandlers');
const voice = require('../voiceHandlers');
const safety = require('../safetyHandlers');
const sfu = require('../sfuHandlers');
const gameVoice = require('../../voice/gameVoice');
const tournamentVoice = require('../../voice/tournamentVoice');
const sfuRoom = require('../../voice/sfu/sfuRoom');
const sfuConfig = require('../../voice/sfu/config');
const cf = require('../../voice/sfu/cloudflareClient');
const sessionToken = require('../../voice/sfu/sessionToken');
const { createSessionQueues } = require('../../voice/sfu/sessionQueue');
const { bootId } = require('../../utils/instanceId');
const { rateLimiter } = require('../errorHandler');
const { gameLogger, socketLogger, authLogger, logger } = require('../../utils/logger');
const { newIo, kill, newUser, liveTables, advanceUntil } = require('../../testUtils/tournamentDriver');
const { Phase } = require('../../game/GamePhase');
const { createFakeCloudflare } = require('../../testUtils/fakeCloudflare');

const WEB = ['avatarUrl', 'casualSpectators', 'playAgain', 'assist', 'tutorial', 'shoulderView', 'tournamentVoice', 'tournamentVoiceStatus', 'cutForABuck'];
const KINDS = {
    sfu: { client: 'web', caps: [...WEB, 'sfuVoice'] },
    web: { client: 'web', caps: WEB }, // a web tab from before sfuVoice
    ios: { client: 'ios', caps: WEB }, // iOS 1.2.7 (41) to 1.2.8 (57), upgrade-gated since MIN_IOS_BUILD 58 (UPGRADE_GATE=off lets them in)
    android: { client: 'android', caps: WEB }, // the Android app (PR #490): no sfuVoice in any build
    other: { client: 'desktop', caps: WEB },
    constructor: { client: 'constructor', caps: WEB }, // a client name an object lookup could trip on
};
const MESH = new Set(['voicePeerList', 'voicePeerJoined', 'voicePeerLeft', 'tournamentVoiceStatus']);
const OFFER = { type: 'offer', sdp: ['v=0', 'o=- 1 2 IN IP4 127.0.0.1', 's=-', 't=0 0', 'm=audio 9 UDP/TLS/RTP/SAVPF 111', 'a=mid:0', 'a=sendonly', ''].join('\r\n') };
const ANSWER = { type: 'answer', sdp: ['v=0', 'o=- 3 4 IN IP4 127.0.0.1', 's=-', 't=0 0', ''].join('\r\n') };
const ENV_KEYS = ['VOICE_SFU', 'CF_SFU_APP_ID', 'CF_SFU_APP_SECRET', 'CF_SFU_API_BASE', 'VOICE_SFU_ROOM_MAX', 'VOICE_SFU_GRACE_MS', 'VOICE_SFU_TIMEOUT_MS', 'TOURNAMENT_VOICE_MAX'];

let fake;
let savedEnv;
let logs;
let seq = 0;
let made = 0;
let req = 0;

function setEnv(env) {
    for (const k of ENV_KEYS) delete process.env[k];
    Object.assign(process.env, env);
}

beforeEach(() => {
    seq++;
    jest.useFakeTimers();
    mockDb.current = createMemoryDb({ users: [] });
    savedEnv = Object.fromEntries(ENV_KEYS.map((k) => [k, process.env[k]]));
    fake = createFakeCloudflare();
    cf._setFetchForTests(fake.fetch);
    setEnv(fake.env());
    sfuConfig._resetWarningsForTests();
    logs = [];
    for (const l of [gameLogger, socketLogger, authLogger, logger]) {
        for (const m of ['error', 'warn', 'info', 'debug']) jest.spyOn(l, m).mockImplementation((msg, meta) => logs.push({ level: m, msg, meta }));
    }
    jest.spyOn(console, 'log').mockImplementation(() => {});
    jest.spyOn(console, 'warn').mockImplementation(() => {});
});

afterEach(() => {
    for (const id of Array.from(gameManager.games.keys())) gameManager.abortGame(id);
    for (const id of Array.from(gameManager.tournaments.keys())) gameManager.deleteTournament(id);
    tournamentHandlers._resetCleanupTimersForTests();
    sfuRoom._resetForTests();
    rateLimiter.clearAll?.();
    cf._setFetchForTests(null);
    for (const [k, v] of Object.entries(savedEnv)) {
        if (v === undefined) delete process.env[k];
        else process.env[k] = v;
    }
    jest.clearAllTimers();
    jest.useRealTimers();
    jest.restoreAllMocks();
});

function member(ctx, name, kind = 'sfu', blocked = []) {
    const s = newUser(ctx.io, ctx.log, name);
    s.data.client = { client: KINDS[kind].client, version: '1', build: null, caps: KINDS[kind].caps };
    voice.rememberBlockList(s, blocked);
    s.username = name;
    return s;
}

/** A tournament made by kinds[0], joined by the rest; blocks: index -> indexes it blocked. */
async function tournament(kinds, { io = null, blocks = {} } = {}) {
    const ctx = io ? { ...io } : newIo();
    const tag = `s${seq}x${++made}`;
    const names = kinds.map((k, i) => `p${i}_${tag}`);
    const sockets = kinds.map((k, i) => member(ctx, names[i], k, (blocks[i] || []).map((j) => names[j])));
    tournamentHandlers.createTournament(sockets[0], ctx.io);
    const t = gameManager.getPlayerTournament(sockets[0].id);
    for (const s of sockets.slice(1)) await tournamentHandlers.joinTournament(s, ctx.io, { tournamentId: t.tournamentId });
    return { ...ctx, t, sockets };
}

const to = (l) => (typeof l.to === 'string' ? l.to.replace(/^self:/, '') : l.to);
const since = (ctx, mark, event) => ctx.log.slice(mark).filter((l) => l.event === event);
const rostersTo = (ctx, mark, sid) => since(ctx, mark, 'sfuRoster').filter((l) => to(l) === sid).map((l) => l.data);
const membersTo = (ctx, mark, sid) => since(ctx, mark, 'sfuMember').filter((l) => to(l) === sid).map((l) => l.data);
const meshSince = (ctx, mark) => ctx.log.slice(mark).filter((l) => MESH.has(l.event));

/** Send `event` from `socket` and return its sfuReply. */
async function ask(ctx, socket, event, data = {}) {
    const requestId = `r${++req}`;
    const mark = ctx.log.length;
    await sfu[event](socket, ctx.io, { requestId, ...data });
    const replies = ctx.log.slice(mark).filter((l) => l.event === 'sfuReply' && l.data.requestId === requestId);
    expect(replies).toHaveLength(1);
    expect(to(replies[0])).toBe(socket.id);
    return replies[0].data;
}

/** A session for `s`; with `publish`, its mic pushed too. */
async function joinVoice(ctx, s, { publish = false } = {}) {
    const r = await ask(ctx, s, 'sfuSession');
    expect(r).toMatchObject({ op: 'session', ok: true });
    if (publish) {
        const p = await ask(ctx, s, 'sfuPush', { sessionId: r.sessionId, offer: OFFER, mid: '0', trackName: 'mic' });
        expect(p).toMatchObject({ op: 'push', ok: true, answer: { type: 'answer' } });
        // the GET that answers once the publisher is connected, then `published`
        await jest.advanceTimersByTimeAsync(0);
        expect(announced(sfuRoom.wire(entryOf(ctx, s)))).toBe(!fake.connecting);
    }
    return r;
}

const entryOf = (ctx, s) => ctx.t.voiceRoom.sfu.entries.get(s.username);
const announced = (w) => w.trackName === 'mic';
const getsOf = (sid) => fake.calls.filter((c) => c.op === 'get' && c.sessionId === sid);

// ==================== the flag ====================

describe('the flag', () => {
    test('off: the tournament room is today\'s mesh (lists, cap 20); no SFU event; SFU requests answered not_in_room', async () => {
        setEnv({ CF_SFU_APP_ID: fake.appId, CF_SFU_APP_SECRET: fake.secret });
        const ctx = await tournament(['sfu', 'sfu', 'web']);
        const [a, b, c] = ctx.sockets;
        expect(ctx.t.voiceRoom.mode).toBe('mesh');
        expect(tournamentVoice.meshMax()).toBe(20);
        const lists = since(ctx, 0, 'voicePeerList').map((l) => [to(l), l.data.peers.map((p) => p.socketId)]);
        expect(lists).toEqual([[b.id, [a.id]], [c.id, [a.id, b.id]]]);
        expect(since(ctx, 0, 'sfuRoster')).toEqual([]);
        expect(since(ctx, 0, 'sfuMember')).toEqual([]);
        expect(gameVoice.voiceRoomOf(a.id)).toBe(`tournament:${ctx.t.tournamentId}`);
        const r = await ask(ctx, a, 'sfuSession');
        expect(r).toMatchObject({ ok: false, op: 'session', error: { code: 'not_in_room', retryable: false } });
        expect(fake.calls).toEqual([]);
    });

    test('off with TOURNAMENT_VOICE_MAX: unchanged (the env still sets the mesh cap)', async () => {
        setEnv({ TOURNAMENT_VOICE_MAX: '12' });
        expect(tournamentVoice.meshMax()).toBe(12);
        setEnv({ VOICE_SFU: 'off', TOURNAMENT_VOICE_MAX: '20' });
        expect(tournamentVoice.meshMax()).toBe(20);
        setEnv({ VOICE_SFU: 'bogus' });
        expect(sfuConfig.mode()).toBe('off');
        expect(tournamentVoice.meshMax()).toBe(20);
    });

    test('on without the Cloudflare app: the room stays a mesh, at most 8 ("keep 8 as the direct limit"), one warning', async () => {
        setEnv({ VOICE_SFU: 'tournament' });
        expect(tournamentVoice.meshMax()).toBe(8);
        const ctx = await tournament(Array(9).fill('sfu'));
        expect(ctx.t.voiceRoom.mode).toBe('mesh');
        expect(tournamentVoice.admitted(ctx.t)).toHaveLength(8);
        const ninth = ctx.sockets[8];
        expect(since(ctx, 0, 'tournamentVoiceStatus').filter((l) => to(l) === ninth.id).map((l) => l.data)).toEqual([{ admitted: false, cap: 8 }]);
        expect(logs.filter((l) => l.level === 'warn' && /CF_SFU_APP_ID/.test(l.msg))).toHaveLength(1);
        // a lower TOURNAMENT_VOICE_MAX still wins
        setEnv({ VOICE_SFU: 'tournament', TOURNAMENT_VOICE_MAX: '4' });
        expect(tournamentVoice.meshMax()).toBe(4);
    });

    test('on: an SFU room, fixed while anyone is in it; an empty room takes the flag again', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        expect(ctx.t.voiceRoom.mode).toBe('sfu');
        setEnv({});
        const c = member(ctx, `late_${seq}`);
        await tournamentHandlers.joinTournament(c, ctx.io, { tournamentId: ctx.t.tournamentId });
        expect(ctx.t.voiceRoom.mode).toBe('sfu');
        expect(sfuRoom.isMember(ctx.t, c.id)).toBe(true);
        // everyone leaves the room (seated at tables, say): the next entry takes the flag (off: a mesh room)
        const all = [...ctx.sockets, c];
        tournamentVoice.leave(ctx.io, ctx.t, all.map((s) => s.id));
        expect(ctx.t.voiceRoom.members.size).toBe(0);
        expect(ctx.t.voiceRoom.sfu.entries.size).toBe(0);
        const mark = ctx.log.length;
        for (const s of all) tournamentVoice.enter(ctx.io, ctx.t, s.id);
        expect(ctx.t.voiceRoom.mode).toBe('mesh');
        expect(since(ctx, mark, 'voicePeerList')).toHaveLength(2);
        expect(since(ctx, mark, 'sfuRoster')).toEqual([]);
    });

    test('config: clamps and defaults', () => {
        expect(sfuConfig.roomMax({})).toBe(100);
        expect(sfuConfig.roomMax({ VOICE_SFU_ROOM_MAX: '1' })).toBe(2);
        // no fixed small cap: the env may go far past the default
        expect(sfuConfig.roomMax({ VOICE_SFU_ROOM_MAX: '9999' })).toBe(9999);
        expect(sfuConfig.roomMax({ VOICE_SFU_ROOM_MAX: '9999999' })).toBe(sfuConfig.ROOM_MAX_MAX);
        expect(sfuConfig.roomMax({ VOICE_SFU_ROOM_MAX: 'x' })).toBe(100);
        expect(sfuConfig.graceMs({})).toBe(38000);
        expect(sfuConfig.graceMs({ VOICE_SFU_GRACE_MS: '1' })).toBe(5000);
        expect(sfuConfig.timeoutMs({})).toBe(8000);
        expect(sfuConfig.sessionTimeoutMs({})).toBe(3000);
        expect(sfuConfig.sessionTimeoutMs({ VOICE_SFU_TIMEOUT_MS: '2000' })).toBe(2000);
        expect(sfuConfig.appConfig({ CF_SFU_APP_ID: 'bad id!', CF_SFU_APP_SECRET: 'x' })).toBeNull();
        // the fake base is ignored in production
        expect(sfuConfig.appConfig({ CF_SFU_APP_ID: 'a', CF_SFU_APP_SECRET: 'x', CF_SFU_API_BASE: 'http://x.invalid', NODE_ENV: 'production' }).base).toBe('https://rtc.live.cloudflare.com');
    });
});

// ==================== the mesh is never in an SFU room ====================

describe('the mesh is never in an SFU room', () => {
    test('join, relist, leave, disconnect, the main room and cancel send no mesh event; mesh signals are refused; TURN is still a voice peer\'s', async () => {
        const ctx = await tournament(['sfu', 'sfu', 'web', 'sfu']);
        const [a, b, old, d] = ctx.sockets;
        await tournamentHandlers.joinTournament(b, ctx.io, { tournamentId: ctx.t.tournamentId }); // a relist
        mainRoomHandlers.joinMainRoom(d, ctx.io);
        await kill(ctx.io, old);
        const e = member(ctx, `e_${seq}`);
        await tournamentHandlers.joinTournament(e, ctx.io, { tournamentId: ctx.t.tournamentId });
        expect(meshSince(ctx, 0)).toEqual([]);
        // mesh relays between two SFU members: refused ('sfu_room')
        const mark = ctx.log.length;
        voice.voiceOffer(a, ctx.io, { targetSocketId: b.id, offer: OFFER });
        expect(since(ctx, mark, 'voiceOffer')).toEqual([]);
        expect(logs.some((l) => l.msg === 'Voice signal dropped' && l.meta.reason === 'sfu_room')).toBe(true);
        expect(gameVoice.voiceRoomOf(a.id)).toBe(`sfu:${ctx.t.tournamentId}`);
        await tournamentHandlers.cancelTournament(a, ctx.io);
        expect(meshSince(ctx, 0)).toEqual([]);
    });

    test('a round seats the members: out of the SFU room (out / left), and their table is a mesh while they lack sfuTables (tableVoice.test.js has the rest)', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a, b] = ctx.sockets;
        await joinVoice(ctx, a, { publish: true });
        const mark = ctx.log.length;
        for (const s of ctx.sockets) tournamentHandlers.tournamentReady(s, ctx.io);
        const starting = tournamentHandlers.beginTournament(a, ctx.io);
        await advanceUntil(() => liveTables(ctx.t).length > 0 && liveTables(ctx.t).every((g) => [Phase.BIDDING, Phase.PLAYING].includes(g.stage)), 100, 120000);
        await starting;
        expect(rostersTo(ctx, mark, a.id).map((r) => r.status)).toEqual(['out']);
        expect(rostersTo(ctx, mark, b.id).map((r) => r.status)).toEqual(['out']);
        expect(ctx.t.voiceRoom.sfu.entries.size).toBe(0);
        // the table: the mesh, one pair from the later seat
        const lists = since(ctx, mark, 'voicePeerList');
        expect(lists).toHaveLength(1);
        expect(gameVoice.voiceRoomOf(a.id)).toBe(`game:${liveTables(ctx.t)[0].gameId}`);
    });

    test('an old client (no sfuVoice) in an SFU room gets no voice at all: no roster, no mesh peers, no SFU requests', async () => {
        const ctx = await tournament(['sfu', 'web', 'sfu']);
        const [a, old, c] = ctx.sockets;
        expect(ctx.log.filter((l) => to(l) === old.id && /^(sfu|voice)/.test(l.event))).toEqual([]);
        expect(gameVoice.voiceRoomOf(old.id)).toBeNull();
        expect(await ask(ctx, old, 'sfuSession')).toMatchObject({ ok: false, error: { code: 'not_in_room' } });
        // the SFU members never see it either
        for (const s of [a, c]) {
            for (const r of rostersTo(ctx, 0, s.id)) expect(r.members.map((m) => m.username)).not.toContain(old.username);
        }
    });
});

// ==================== old clients are told once ====================

describe('an old client in an SFU room is told once how to get voice (PR 4)', () => {
    const LINES = {
        ios: 'Update BAB Online in the App Store to use voice in this tournament lobby.',
        web: 'Reload this page to use voice in this tournament lobby.',
        android: 'Update BAB Online in Google Play to use voice in this tournament lobby.',
        other: 'Update the app to use voice in this tournament lobby.',
        constructor: 'Update the app to use voice in this tournament lobby.',
    };
    const ALL = new Set(Object.values(LINES));

    // The Android app keeps the line as its lobby's banner, and knows it by these words
    test.each(Object.keys(LINES))('%s: its line has the words "voice in this tournament lobby"', (kind) => {
        expect(LINES[kind]).toMatch(/\bvoice in this tournament lobby\b/i);
    });

    /** Every note since `mark`: [target, line] (the stub io logs a socket or a room). */
    const notes = (ctx, mark = 0) => ctx.log.slice(mark)
        .filter((l) => l.event === 'tournamentMessage' && ALL.has(l.data.message))
        .map((l) => [to(l), l.data.message]);
    const join = (ctx, s) => tournamentHandlers.joinTournament(s, ctx.io, { tournamentId: ctx.t.tournamentId });
    /** The same user on a new socket (a reload, a reconnect). */
    function again(ctx, old, kind) {
        const s = newUser(ctx.io, ctx.log, old.username);
        s.data.client = { client: KINDS[kind].client, version: '1', build: null, caps: KINDS[kind].caps };
        voice.rememberBlockList(s, []);
        s.username = old.username;
        return s;
    }

    test.each(['ios', 'web', 'android', 'other', 'constructor'])('%s: its line, privately, as a system line, after its tournamentJoined, never stored', async (kind) => {
        const ctx = await tournament(['sfu', kind, 'sfu']);
        const old = ctx.sockets[1];
        expect(ctx.t.voiceRoom.mode).toBe('sfu');
        expect(notes(ctx)).toEqual([[old.id, LINES[kind]]]);
        const sent = ctx.log.filter((l) => l.event === 'tournamentMessage' && l.data.message === LINES[kind]);
        expect(sent[0].data).toEqual({ username: 'System', message: LINES[kind], isSpectator: false, timestamp: expect.any(Number), system: true, type: 'system' });
        const mine = ctx.log.filter((l) => to(l) === old.id).map((l) => l.event);
        expect(mine.indexOf('tournamentMessage')).toBeGreaterThan(mine.indexOf('tournamentJoined'));
        expect(mine.indexOf('tournamentJoined')).toBeGreaterThanOrEqual(0);
        expect(JSON.stringify(ctx.t.messages)).not.toContain(LINES[kind]);
        expect(JSON.stringify(ctx.t.getClientState())).not.toContain(LINES[kind]);
    });

    test('the creator too (the room is SFU from its first member), after tournamentCreated', async () => {
        const ctx = await tournament(['ios']);
        expect(notes(ctx)).toEqual([[ctx.sockets[0].id, LINES.ios]]);
        const mine = ctx.log.filter((l) => to(l) === ctx.sockets[0].id).map((l) => l.event);
        expect(mine.indexOf('tournamentMessage')).toBeGreaterThan(mine.indexOf('tournamentCreated'));
        expect(mine.indexOf('tournamentCreated')).toBeGreaterThanOrEqual(0);
    });

    test('once per user: a relist, a return, a reconnect on a new socket, the room emptied and leaving + rejoining do not repeat it; another user is told', async () => {
        const ctx = await tournament(['sfu', 'ios']);
        let old = ctx.sockets[1];
        expect(notes(ctx)).toHaveLength(1);
        const mark = ctx.log.length;
        await join(ctx, old); // a relist
        tournamentHandlers.returnToTournament(old, ctx.io);
        const before = old;
        await kill(ctx.io, old);
        old = again(ctx, before, 'ios');
        await join(ctx, old); // a reconnect: a new socket of the same user
        expect(ctx.t.voiceRoom.members.has(old.id)).toBe(true);
        // everyone out (a round's tables) and back
        tournamentVoice.leave(ctx.io, ctx.t, [ctx.sockets[0].id, old.id]);
        for (const s of [old, ctx.sockets[0]]) tournamentVoice.enter(ctx.io, ctx.t, s.id);
        expect(ctx.t.voiceRoom.mode).toBe('sfu');
        // out of the tournament and in again
        await tournamentHandlers.leaveTournament(old, ctx.io);
        expect(ctx.t.voiceRoom.members.has(old.id)).toBe(false);
        await join(ctx, old);
        expect(ctx.t.voiceRoom.members.has(old.id)).toBe(true);
        expect(notes(ctx, mark)).toEqual([]);
        const late = member(ctx, `late_${seq}`, 'web');
        await join(ctx, late);
        expect(notes(ctx, mark)).toEqual([[late.id, LINES.web]]);
        // another tournament tells the same user again
        await tournamentHandlers.leaveTournament(late, ctx.io);
        const other = await tournament(['sfu'], { io: ctx });
        const mark2 = ctx.log.length;
        await tournamentHandlers.joinTournament(late, ctx.io, { tournamentId: other.t.tournamentId });
        expect(notes(ctx, mark2)).toEqual([[late.id, LINES.web]]);
    });

    test('the user back with the cap (reloaded, updated) is told nothing and gets voice', async () => {
        const ctx = await tournament(['sfu', 'web']);
        const old = ctx.sockets[1];
        await kill(ctx.io, old);
        const s = again(ctx, old, 'sfu');
        const mark = ctx.log.length;
        await join(ctx, s);
        expect(notes(ctx, mark)).toEqual([]);
        expect(rostersTo(ctx, mark, s.id)[0]).toMatchObject({ status: 'admitted' });
    });

    test('never to a client with the cap (also one waiting past the ceiling), a spectator, or a socket that enters no voice room', async () => {
        setEnv({ ...fake.env(), VOICE_SFU_ROOM_MAX: '2' });
        const ctx = await tournament(['sfu', 'sfu', 'sfu']);
        const watcher = member(ctx, `w_${seq}`, 'ios');
        tournamentHandlers.spectateTournament(watcher, ctx.io, { tournamentId: ctx.t.tournamentId });
        const mute = member(ctx, `m_${seq}`, 'ios');
        mute.data.client.caps = WEB.filter((c) => c !== 'tournamentVoice');
        await join(ctx, mute);
        expect(ctx.t.players.has(mute.id)).toBe(true);
        expect(notes(ctx)).toEqual([]);
    });

    test('never in a mesh room: the flag off (app configured or not), or on without the app', async () => {
        for (const env of [{}, { CF_SFU_APP_ID: fake.appId, CF_SFU_APP_SECRET: fake.secret }, { VOICE_SFU: 'off' }, { VOICE_SFU: 'tournament' }]) {
            setEnv(env);
            const ctx = await tournament(['ios', 'web', 'other', 'sfu']);
            expect(ctx.t.voiceRoom.mode).toBe('mesh');
            await join(ctx, ctx.sockets[1]);
            expect(notes(ctx)).toEqual([]);
        }
    });

    test('a mesh room stays silent when the flag turns on under it; the user is told once it is an SFU room', async () => {
        setEnv({});
        const ctx = await tournament(['ios', 'sfu']);
        setEnv(fake.env());
        await join(ctx, ctx.sockets[0]); // a relist
        // a newcomer enters the live mesh room (it has voice there), whatever the flag says now
        const late = member(ctx, `late_${seq}`, 'web');
        await join(ctx, late);
        expect(ctx.t.voiceRoom.mode).toBe('mesh');
        expect(ctx.t.voiceRoom.members.has(late.id)).toBe(true);
        expect(notes(ctx)).toEqual([]);
        const all = [...ctx.sockets, late];
        tournamentVoice.leave(ctx.io, ctx.t, all.map((s) => s.id));
        for (const s of all) tournamentVoice.enter(ctx.io, ctx.t, s.id);
        expect(ctx.t.voiceRoom.mode).toBe('sfu');
        expect(notes(ctx)).toEqual([[ctx.sockets[0].id, LINES.ios], [late.id, LINES.web]]);
    });

    test('a live SFU room still tells a newcomer when the flag turns off under it (the room stays SFU: no voice for it)', async () => {
        const ctx = await tournament(['sfu']);
        setEnv({});
        const late = member(ctx, `late_${seq}`, 'ios');
        await join(ctx, late);
        expect(ctx.t.voiceRoom.mode).toBe('sfu');
        expect(ctx.t.voiceRoom.members.has(late.id)).toBe(true);
        expect(notes(ctx)).toEqual([[late.id, LINES.ios]]);
    });

    test('a user first in with the cap, later on an old client, is told then (once)', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const first = ctx.sockets[1];
        expect(notes(ctx)).toEqual([]);
        await kill(ctx.io, first);
        let old = again(ctx, first, 'ios');
        await join(ctx, old);
        expect(notes(ctx)).toEqual([[old.id, LINES.ios]]);
        const mark = ctx.log.length;
        await kill(ctx.io, old);
        old = again(ctx, old, 'ios');
        await join(ctx, old);
        expect(ctx.t.voiceRoom.members.has(old.id)).toBe(true);
        expect(notes(ctx, mark)).toEqual([]);
    });

    test('a seated round (bots at the table) tells nobody else', async () => {
        const ctx = await tournament(['sfu', 'ios']);
        const mark = ctx.log.length;
        for (const s of ctx.sockets) tournamentHandlers.tournamentReady(s, ctx.io);
        const starting = tournamentHandlers.beginTournament(ctx.sockets[0], ctx.io);
        await advanceUntil(() => liveTables(ctx.t).length > 0 && liveTables(ctx.t).every((g) => [Phase.BIDDING, Phase.PLAYING].includes(g.stage)), 100, 120000);
        await starting;
        expect(notes(ctx, mark)).toEqual([]);
    });
});

// ==================== the roster ====================

describe('the roster', () => {
    test('entry: sfuRoster to the newcomer (bootId, cap, grace, self, the others), sfuMember joined to the rest', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a, b] = ctx.sockets;
        const [ra] = rostersTo(ctx, 0, a.id);
        expect(ra).toMatchObject({ tournamentId: ctx.t.tournamentId, bootId, status: 'admitted', cap: 100, graceMs: 38000, self: { sessionId: null, trackName: null, state: 'live' }, members: [] });
        const [rb] = rostersTo(ctx, 0, b.id);
        expect(rb.members).toEqual([{ username: a.username, sessionId: null, trackName: null, state: 'live' }]);
        expect(membersTo(ctx, 0, a.id)).toEqual([expect.objectContaining({ bootId, event: 'joined', member: { username: b.username, sessionId: null, trackName: null, state: 'live' } })]);
        // rev grows
        expect(membersTo(ctx, 0, a.id)[0].rev).toBeGreaterThan(ra.rev);
    });

    // The web ignores the roster of a reconnect on a round's score screen
    // (SfuTransport.onRoster off the lobby screen): the way back must send it
    test('returnToTournament by a member already in the room sends it the whole roster again', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a, b] = ctx.sockets;
        await joinVoice(ctx, a, { publish: true });
        const mark = ctx.log.length;
        tournamentHandlers.returnToTournament(b, ctx.io);
        expect(since(ctx, mark, 'tournamentJoined').map(to)).toEqual([b.id]);
        expect(rostersTo(ctx, mark, b.id)).toEqual([expect.objectContaining({
            status: 'admitted', members: [expect.objectContaining({ username: a.username, trackName: 'mic', state: 'live' })],
        })]);
        // nobody else hears of it
        expect(membersTo(ctx, mark, a.id)).toEqual([]);
    });

    test('session and published reach the others; pull answers the tracks and the SFU offer; renegotiate', async () => {
        const ctx = await tournament(['sfu', 'sfu', 'sfu']);
        const [a, b, c] = ctx.sockets;
        let mark = ctx.log.length;
        const sa = await joinVoice(ctx, a, { publish: true });
        expect(membersTo(ctx, mark, b.id).map((m) => [m.event, m.member.sessionId, m.member.trackName])).toEqual([['session', sa.sessionId, null], ['published', sa.sessionId, 'mic']]);
        expect(sessionToken.verify({ tournamentId: ctx.t.tournamentId, username: a.username, sessionId: sa.sessionId, token: sa.sessionToken })).toBe(true);
        const sb = await joinVoice(ctx, b);
        mark = ctx.log.length;
        const pull = await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [{ sessionId: sa.sessionId, trackName: 'mic' }] });
        expect(pull).toMatchObject({ op: 'pull', ok: true, sessionId: sb.sessionId, requiresImmediateRenegotiation: true, offer: { type: 'offer' } });
        expect(pull.tracks).toEqual([{ username: a.username, sessionId: sa.sessionId, trackName: 'mic', mid: '0', errorCode: null, errorDescription: null }]);
        expect(await ask(ctx, b, 'sfuRenegotiate', { sessionId: sb.sessionId, answer: ANSWER })).toEqual({ requestId: expect.any(String), op: 'renegotiate', ok: true, sessionId: sb.sessionId });
        // pulls change nothing for the others
        expect(membersTo(ctx, mark, c.id)).toEqual([]);
        // the Cloudflare calls: the secret only in the header, remote tracks for the pull
        const pullCall = fake.callsOf('pull')[0];
        expect(pullCall.auth).toBe(`Bearer ${fake.secret}`);
        expect(pullCall.body).toEqual({ tracks: [{ location: 'remote', sessionId: sa.sessionId, trackName: 'mic' }] });
        expect(fake.callsOf('push')[0].body).toEqual({ sessionDescription: OFFER, tracks: [{ location: 'local', mid: '0', trackName: 'mic' }] });
        expect(entryOf(ctx, b).pulls.get('0')).toEqual({ sessionId: sa.sessionId, trackName: 'mic', username: a.username });
        // c entering now sees a's track in its roster
        const late = member(ctx, `late_${seq}`);
        mark = ctx.log.length;
        await tournamentHandlers.joinTournament(late, ctx.io, { tournamentId: ctx.t.tournamentId });
        const [rl] = rostersTo(ctx, mark, late.id);
        expect(rl.members.find((m) => m.username === a.username)).toEqual({ username: a.username, sessionId: sa.sessionId, trackName: 'mic', state: 'live' });
    });

    test('per-track errors with HTTP 200 (empty_track_error, not_found_track_error) are passed on with the offer', async () => {
        const ctx = await tournament(['sfu', 'sfu', 'sfu']);
        const [a, b, c] = ctx.sockets;
        const sa = await joinVoice(ctx, a, { publish: true });
        const sc = await joinVoice(ctx, c, { publish: true });
        const sb = await joinVoice(ctx, b);
        fake.sessions.get(sa.sessionId).empty.add('mic');
        // c's session is gone at Cloudflare (its own 410 not seen yet): its track is not found
        fake.sessions.get(sc.sessionId).tracks.clear();
        const pull = await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [{ sessionId: sa.sessionId, trackName: 'mic' }, { sessionId: sc.sessionId, trackName: 'mic' }] });
        expect(pull.ok).toBe(true);
        expect(pull.offer).toMatchObject({ type: 'offer' });
        expect(pull.tracks.map((t) => [t.username, t.mid, t.errorCode])).toEqual([[a.username, null, 'empty_track_error'], [c.username, null, 'not_found_track_error']]);
        expect(entryOf(ctx, b).pulls.size).toBe(0);
    });

    test('close: a pull leaves the record; my own track unpublishes; force needs no offer, negotiated does', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a, b] = ctx.sockets;
        const sa = await joinVoice(ctx, a, { publish: true });
        const sb = await joinVoice(ctx, b, { publish: true });
        await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [{ sessionId: sa.sessionId, trackName: 'mic' }] });
        const pulledMid = [...entryOf(ctx, b).pulls.keys()][0];
        expect(await ask(ctx, b, 'sfuClose', { sessionId: sb.sessionId, mids: [pulledMid] })).toMatchObject({ ok: false, error: { code: 'invalid' } });
        const neg = await ask(ctx, b, 'sfuClose', { sessionId: sb.sessionId, mids: [pulledMid], offer: OFFER });
        expect(neg).toMatchObject({ op: 'close', ok: true, answer: { type: 'answer' }, tracks: [{ mid: pulledMid, errorCode: null }] });
        expect(entryOf(ctx, b).pulls.size).toBe(0);
        const mark = ctx.log.length;
        const own = await ask(ctx, b, 'sfuClose', { sessionId: sb.sessionId, mids: ['0'], force: true });
        expect(own).toMatchObject({ op: 'close', ok: true, answer: null });
        expect(fake.callsOf('close').at(-1).body).toEqual({ tracks: [{ mid: '0' }], force: true });
        expect(membersTo(ctx, mark, a.id).map((m) => [m.event, m.member.trackName])).toEqual([['unpublished', null]]);
        // published again later (the first unmute after a re-join)
        expect(await ask(ctx, b, 'sfuPush', { sessionId: sb.sessionId, offer: OFFER, mid: '0', trackName: 'mic' })).toMatchObject({ ok: true });
    });

    test('ICE restart: no_local_track before the first push; after it, tracks/new with the offer re-declaring my track', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a] = ctx.sockets;
        const sa = await joinVoice(ctx, a);
        expect(await ask(ctx, a, 'sfuIceRestart', { sessionId: sa.sessionId, offer: OFFER })).toMatchObject({ ok: false, error: { code: 'no_local_track', retryable: false } });
        expect(fake.calls.filter((c) => c.op === 'iceRestart')).toEqual([]);
        await ask(ctx, a, 'sfuPush', { sessionId: sa.sessionId, offer: OFFER, mid: '0', trackName: 'mic' });
        const r = await ask(ctx, a, 'sfuIceRestart', { sessionId: sa.sessionId, offer: OFFER });
        expect(r).toMatchObject({ op: 'iceRestart', ok: true, answer: { type: 'answer' }, tracks: [{ mid: '0', trackName: 'mic', errorCode: null }] });
        expect(fake.callsOf('iceRestart')[0].body).toEqual({ sessionDescription: OFFER, tracks: [{ location: 'local', mid: '0', trackName: 'mic' }] });
        // one track per session: another mid or name is refused
        expect(await ask(ctx, a, 'sfuPush', { sessionId: sa.sessionId, offer: OFFER, mid: '1', trackName: 'mic2' })).toMatchObject({ ok: false, error: { code: 'already_published' } });
    });

    test('leave: the others hear my session end at once; idempotent', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a, b] = ctx.sockets;
        const sa = await joinVoice(ctx, a, { publish: true });
        const mark = ctx.log.length;
        expect(await ask(ctx, a, 'sfuLeave', { sessionId: sa.sessionId })).toEqual({ requestId: expect.any(String), op: 'leave', ok: true });
        expect(membersTo(ctx, mark, b.id).map((m) => [m.event, m.member.sessionId])).toEqual([['session', null]]);
        expect(await ask(ctx, a, 'sfuLeave', {})).toMatchObject({ ok: true });
        expect(await ask(ctx, a, 'sfuPush', { sessionId: sa.sessionId, offer: OFFER, mid: '0', trackName: 'mic' })).toMatchObject({ ok: false, error: { code: 'not_your_session' } });
    });

    test('a drop: reconnecting for the grace; back on a new socket and resumed with the token: resumed, nobody re-pulls', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a, b] = ctx.sockets;
        // begin, so a disconnect keeps the membership (reattach by username)
        ctx.t.phase = 'between_rounds';
        const sa = await joinVoice(ctx, a, { publish: true });
        let mark = ctx.log.length;
        await kill(ctx.io, a);
        expect(membersTo(ctx, mark, b.id).map((m) => [m.event, m.member.state, m.member.sessionId])).toEqual([['reconnecting', 'reconnecting', sa.sessionId]]);
        await jest.advanceTimersByTimeAsync(20000);
        const a2 = member(ctx, a.username);
        mark = ctx.log.length;
        await tournamentHandlers.joinTournament(a2, ctx.io, { tournamentId: ctx.t.tournamentId });
        const [ra] = rostersTo(ctx, mark, a2.id);
        expect(ra.self).toEqual({ sessionId: sa.sessionId, trackName: 'mic', state: 'reconnecting' });
        // still reconnecting (a new socket that has not resumed): nothing new for b
        expect(membersTo(ctx, mark, b.id)).toEqual([]);
        // ops on the session before the resume: not yet mine on this socket
        expect(await ask(ctx, a2, 'sfuIceRestart', { sessionId: sa.sessionId, offer: OFFER })).toMatchObject({ ok: false, error: { code: 'not_your_session' } });
        expect(await ask(ctx, a2, 'sfuResume', { sessionId: sa.sessionId, sessionToken: 'b'.repeat(43), trackName: 'mic', mid: '0' })).toMatchObject({ ok: false, error: { code: 'bad_token' } });
        expect(await ask(ctx, a2, 'sfuResume', { sessionId: sa.sessionId, sessionToken: sa.sessionToken, trackName: 'mic', mid: null })).toMatchObject({ ok: false, error: { code: 'invalid' } });
        mark = ctx.log.length;
        expect(await ask(ctx, a2, 'sfuResume', { sessionId: sa.sessionId, sessionToken: sa.sessionToken, trackName: 'mic', mid: '0' })).toMatchObject({ op: 'resume', ok: true });
        expect(membersTo(ctx, mark, b.id).map((m) => [m.event, m.member])).toEqual([['resumed', { username: a.username, sessionId: sa.sessionId, trackName: 'mic', state: 'live' }]]);
        // the grace timer is gone: nothing at 38 s
        mark = ctx.log.length;
        await jest.advanceTimersByTimeAsync(30000);
        expect(membersTo(ctx, mark, b.id)).toEqual([]);
        expect(await ask(ctx, a2, 'sfuIceRestart', { sessionId: sa.sessionId, offer: OFFER })).toMatchObject({ ok: true });
    });

    test('grace expiry: a member who never comes back is left after 38 s (not before)', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a, b] = ctx.sockets;
        await joinVoice(ctx, a, { publish: true });
        const mark = ctx.log.length;
        await kill(ctx.io, a);
        await jest.advanceTimersByTimeAsync(37000);
        expect(membersTo(ctx, mark, b.id).map((m) => m.event)).toEqual(['reconnecting']);
        await jest.advanceTimersByTimeAsync(1500);
        expect(membersTo(ctx, mark, b.id).map((m) => m.event)).toEqual(['reconnecting', 'left']);
        expect(entryOf(ctx, a)).toBeUndefined();
    });

    test('grace expiry while back on a new socket without resuming: the session is cleared (session null), the member stays', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a, b] = ctx.sockets;
        ctx.t.phase = 'between_rounds';
        await joinVoice(ctx, a, { publish: true });
        await kill(ctx.io, a);
        const a2 = member(ctx, a.username);
        await tournamentHandlers.joinTournament(a2, ctx.io, { tournamentId: ctx.t.tournamentId });
        const mark = ctx.log.length;
        await jest.advanceTimersByTimeAsync(39000);
        expect(membersTo(ctx, mark, b.id).map((m) => [m.event, m.member.sessionId, m.member.state])).toEqual([['session', null, 'live']]);
        // a member without a session that drops is just gone (nothing to keep)
        const m2 = ctx.log.length;
        await kill(ctx.io, a2);
        expect(membersTo(ctx, m2, b.id).map((m) => m.event)).toEqual(['left']);
    });

    test('a server restart (new bootId, empty roster): the member re-registers its SAME session with the token', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a, b] = ctx.sockets;
        const sa = await joinVoice(ctx, a, { publish: true });
        const sb = await joinVoice(ctx, b);
        await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [{ sessionId: sa.sessionId, trackName: 'mic' }] });
        // a deploy: the new process knows nothing of the room (voiceRoom is
        // never saved; the tournament is adopted) and the members enter it
        // again with their next tournamentJoined
        ctx.t.voiceRoom = { order: 0, members: new Map() };
        const mark = ctx.log.length;
        for (const s of [a, b]) tournamentVoice.enter(ctx.io, ctx.t, s.id);
        expect(rostersTo(ctx, mark, a.id)[0].bootId).toBe(bootId);
        expect(rostersTo(ctx, mark, a.id)[0].self).toEqual({ sessionId: null, trackName: null, state: 'live' });
        expect(await ask(ctx, a, 'sfuResume', { sessionId: sa.sessionId, sessionToken: sa.sessionToken, trackName: 'mic', mid: '0' })).toMatchObject({ ok: true });
        expect(await ask(ctx, b, 'sfuResume', { sessionId: sb.sessionId, sessionToken: sb.sessionToken, trackName: null, mid: null, pulls: [{ mid: '0', sessionId: sa.sessionId, trackName: 'mic' }] })).toMatchObject({ ok: true });
        expect(membersTo(ctx, mark, b.id).filter((m) => m.member.username === a.username).at(-1).member).toEqual({ username: a.username, sessionId: sa.sessionId, trackName: 'mic', state: 'live' });
        expect(entryOf(ctx, b).pulls.get('0')).toEqual({ sessionId: sa.sessionId, trackName: 'mic', username: a.username });
        // another member's session with my name: refused
        expect(await ask(ctx, b, 'sfuResume', { sessionId: sa.sessionId, sessionToken: sa.sessionToken, trackName: null, mid: null })).toMatchObject({ ok: false, error: { code: 'bad_token' } });
    });

    test('the line past the ceiling (VOICE_SFU_ROOM_MAX): sfuRoster waiting, then admitted when one leaves; only SFU members count', async () => {
        process.env.VOICE_SFU_ROOM_MAX = '2';
        const ctx = await tournament(['sfu', 'web', 'sfu', 'sfu']);
        const [a, , c, d] = ctx.sockets;
        expect(rostersTo(ctx, 0, c.id).map((r) => r.status)).toEqual(['admitted']);
        expect(rostersTo(ctx, 0, d.id)).toEqual([expect.objectContaining({ status: 'waiting', cap: 2, self: null, members: [] })]);
        expect(await ask(ctx, d, 'sfuSession')).toMatchObject({ ok: false, error: { code: 'not_in_room' } });
        const mark = ctx.log.length;
        await tournamentHandlers.leaveTournament(a, ctx.io);
        expect(rostersTo(ctx, mark, d.id).map((r) => r.status)).toEqual(['admitted']);
        expect(membersTo(ctx, mark, c.id).map((m) => [m.event, m.member.username])).toEqual([['left', a.username], ['joined', d.username]]);
        expect(meshSince(ctx, 0)).toEqual([]);
    });

    test('leaving to a table, the main room, cancel: out to the leaver, left to the rest; cancel keeps nobody reconnecting', async () => {
        const ctx = await tournament(['sfu', 'sfu', 'sfu']);
        const [a, b, c] = ctx.sockets;
        await joinVoice(ctx, b, { publish: true });
        let mark = ctx.log.length;
        mainRoomHandlers.joinMainRoom(c, ctx.io);
        expect(rostersTo(ctx, mark, c.id).map((r) => r.status)).toEqual(['out']);
        expect(membersTo(ctx, mark, a.id).map((m) => m.event)).toEqual(['left']);
        mark = ctx.log.length;
        await tournamentHandlers.cancelTournament(a, ctx.io);
        expect(rostersTo(ctx, mark, a.id).map((r) => r.status)).toEqual(['out']);
        expect(rostersTo(ctx, mark, b.id).map((r) => r.status)).toEqual(['out']);
        expect(since(ctx, mark, 'sfuMember')).toEqual([]);
        expect(ctx.t.voiceRoom.sfu.entries.size).toBe(0);
        expect(logs.some((l) => l.msg === 'Voice SFU: room stats' && l.meta.why === 'closed' && l.meta.calls === 3)).toBe(true);
    });
});

// ==================== refusals ====================

describe('refusals', () => {
    test('no requestId: dropped silently; invalid payload: invalid; never serverError', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a] = ctx.sockets;
        const mark = ctx.log.length;
        await sfu.sfuSession(a, ctx.io, {});
        await sfu.sfuSession(a, ctx.io, null);
        await sfu.sfuPull(a, ctx.io, { requestId: 'x'.repeat(65), sessionId: 'abc', tracks: [] });
        expect(ctx.log.slice(mark)).toEqual([]);
        expect(await ask(ctx, a, 'sfuPull', { sessionId: 'abc', tracks: [] })).toMatchObject({ ok: false, op: 'pull', sessionId: 'abc', error: { code: 'invalid', retryable: false } });
        expect(since(ctx, 0, 'serverError')).toEqual([]);
    });

    test('rate limits: sfuSession 12 a minute, the rest 300 per 10 s together; rate_limited with retryAfterMs', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a] = ctx.sockets;
        for (let i = 0; i < 12; i++) expect((await ask(ctx, a, 'sfuSession')).ok).toBe(true);
        expect(await ask(ctx, a, 'sfuSession')).toMatchObject({ ok: false, error: { code: 'rate_limited', retryable: true, retryAfterMs: 1000 } });
        expect(fake.callsOf('sessions/new')).toHaveLength(12);
        for (let i = 0; i < 300; i++) await sfu.sfuLeave(a, ctx.io, { requestId: `l${i}` });
        expect(await ask(ctx, a, 'sfuLeave')).toMatchObject({ ok: false, error: { code: 'rate_limited' } });
        expect(rateLimiter.limits.sfuCall).toEqual({ max: 300, windowMs: 10000 });
    });

    test('not a member: not signed in, a spectator, another tournament\'s; someone else\'s session: not_your_session', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a, b] = ctx.sockets;
        const sa = await joinVoice(ctx, a, { publish: true });
        const sb = await joinVoice(ctx, b);
        expect(await ask(ctx, b, 'sfuPush', { sessionId: sa.sessionId, offer: OFFER, mid: '0', trackName: 'mic' })).toMatchObject({ ok: false, error: { code: 'not_your_session' } });
        expect(await ask(ctx, b, 'sfuClose', { sessionId: sa.sessionId, mids: ['0'], force: true })).toMatchObject({ ok: false, error: { code: 'not_your_session' } });
        expect(await ask(ctx, b, 'sfuLeave', { sessionId: sa.sessionId })).toMatchObject({ ok: true });
        expect(entryOf(ctx, a).sessionId).toBe(sa.sessionId);
        const stranger = newUser(ctx.io, ctx.log, `x_${seq}`);
        stranger.data.client = KINDS.sfu;
        expect(await ask(ctx, stranger, 'sfuSession')).toMatchObject({ ok: false, error: { code: 'not_in_room' } });
        // another tournament's member cannot pull this one's tracks
        const other = await tournament(['sfu', 'sfu'], { io: { io: ctx.io, log: ctx.log } });
        const so = await joinVoice({ ...ctx, t: other.t }, other.sockets[0]);
        const before = fake.callsOf('pull').length;
        const pull = await ask(ctx, other.sockets[0], 'sfuPull', { sessionId: so.sessionId, tracks: [{ sessionId: sa.sessionId, trackName: 'mic' }] });
        expect(pull).toMatchObject({ ok: true, offer: null, requiresImmediateRenegotiation: false, tracks: [{ sessionId: sa.sessionId, trackName: 'mic', mid: null, errorCode: 'not_in_room', username: null }] });
        expect(fake.callsOf('pull')).toHaveLength(before);
        // my own track, an unpublished one, a duplicate: refused per track
        const own = await ask(ctx, a, 'sfuPull', { sessionId: sa.sessionId, tracks: [{ sessionId: sa.sessionId, trackName: 'mic' }, { sessionId: sb.sessionId, trackName: 'mic' }] });
        expect(own.tracks.map((t) => t.errorCode)).toEqual(['own_track', 'not_in_room']);
        const dup = await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [{ sessionId: sa.sessionId, trackName: 'mic' }, { sessionId: sa.sessionId, trackName: 'mic' }] });
        expect(dup.tracks.map((t) => t.errorCode)).toEqual([null, 'duplicate']);
        // a track the session already pulls, asked again in later asks (Cloudflare would open it every time): duplicate, no call
        const pullsBefore = fake.callsOf('pull').length;
        for (let i = 0; i < 5; i++) {
            const again = await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [{ sessionId: sa.sessionId, trackName: 'mic' }] });
            expect(again.tracks).toEqual([expect.objectContaining({ mid: null, errorCode: 'duplicate', errorDescription: 'already pulled as mid 0' })]);
        }
        expect(fake.callsOf('pull')).toHaveLength(pullsBefore);
        expect([...fake.sessions.get(sb.sessionId).tracks.values()].filter((t) => t.location === 'remote')).toHaveLength(1);
        // two asks in flight for one track: the second is a duplicate too
        entryOf(ctx, b).pulls.clear();
        const [p1, p2] = await Promise.all([1, 2].map(() => ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [{ sessionId: sa.sessionId, trackName: 'mic' }] })));
        expect([p1.tracks[0].errorCode, p2.tracks[0].errorCode]).toEqual([null, 'duplicate']);
        expect(p2.tracks[0].errorDescription).toBe('a pull of it is in progress');
        expect(entryOf(ctx, b).pending.size).toBe(0);
        // the backstop: open pulls per session at most the room's ceiling
        process.env.VOICE_SFU_ROOM_MAX = '2';
        entryOf(ctx, b).pulls = new Map([['7', { sessionId: 'f'.repeat(64), trackName: 'x', username: null }], ['8', { sessionId: 'e'.repeat(64), trackName: 'x', username: null }]]);
        expect((await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [{ sessionId: sa.sessionId, trackName: 'mic' }] })).tracks[0].errorCode).toBe('too_many_pulls');
    });

    test('a blocked pair: never in each other\'s roster, pulls refused; a block mid-call: left both ways, force close 5 s later', async () => {
        // c blocked a
        const ctx = await tournament(['sfu', 'sfu', 'sfu'], { blocks: { 2: [0] } });
        const [a, b, c] = ctx.sockets;
        expect(rostersTo(ctx, 0, c.id)[0].members.map((m) => m.username)).toEqual([b.username]);
        const sa = await joinVoice(ctx, a, { publish: true });
        const sb = await joinVoice(ctx, b, { publish: true });
        const sc = await joinVoice(ctx, c);
        expect(membersTo(ctx, 0, c.id).some((m) => m.member.username === a.username)).toBe(false);
        expect((await ask(ctx, c, 'sfuPull', { sessionId: sc.sessionId, tracks: [{ sessionId: sa.sessionId, trackName: 'mic' }] })).tracks[0].errorCode).toBe('blocked');
        // a and b pull each other, then b blocks a
        await ask(ctx, a, 'sfuPull', { sessionId: sa.sessionId, tracks: [{ sessionId: sb.sessionId, trackName: 'mic' }] });
        await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [{ sessionId: sa.sessionId, trackName: 'mic' }] });
        const mark = ctx.log.length;
        await safety.blockUser(b, ctx.io, { username: a.username });
        expect(membersTo(ctx, mark, a.id).map((m) => [m.event, m.member.username])).toEqual([['left', b.username]]);
        expect(membersTo(ctx, mark, b.id).map((m) => [m.event, m.member.username])).toEqual([['left', a.username]]);
        expect(meshSince(ctx, mark)).toEqual([]);
        // b closes its own pull (a well-behaved client); a does not
        const bMid = [...entryOf(ctx, b).pulls.keys()][0];
        await ask(ctx, b, 'sfuClose', { sessionId: sb.sessionId, mids: [bMid], force: true });
        const closesBefore = fake.callsOf('close').length;
        await jest.advanceTimersByTimeAsync(sfuRoom.BLOCK_ENFORCE_MS + 10);
        const forced = fake.callsOf('close').slice(closesBefore);
        expect(forced).toEqual([expect.objectContaining({ sessionId: sa.sessionId, body: { tracks: [{ mid: expect.any(String) }], force: true } })]);
        expect(entryOf(ctx, a).pulls.size).toBe(0);
        // and no new pull between them
        expect((await ask(ctx, a, 'sfuPull', { sessionId: sa.sessionId, tracks: [{ sessionId: sb.sessionId, trackName: 'mic' }] })).tracks[0].errorCode).toBe('blocked');
    });
});

// ==================== revocation and blocks (review of #433) ====================

/** The mids `sid` pulls at the fake Cloudflare. */
const remoteMidsAt = (sid) => [...(fake.sessions.get(sid)?.tracks.entries() || [])].filter(([, t]) => t.location === 'remote').map(([m]) => m);
/** Force closes on `sid` since call index `from`. */
const forcedOn = (sid, from = 0) => fake.calls.slice(from).filter((c) => c.op === 'close' && c.sessionId === sid && c.body.force === true);
/** Let queued server work (GET + close) run. */
async function settle() {
    for (let i = 0; i < 8; i++) await jest.advanceTimersByTimeAsync(0);
}
const pullOf = (sx) => ({ sessionId: sx.sessionId, trackName: 'mic' });

describe('revocation: the server closes what a member may no longer hear', () => {
    test.each(['the main room', 'leaveTournament', 'cancel', 'seated at a table'])('leaving (%s): tracks/close force on the leaver\'s session at Cloudflare', async (how) => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a, b] = ctx.sockets;
        const sa = await joinVoice(ctx, a, { publish: true });
        const sb = await joinVoice(ctx, b);
        await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [pullOf(sa)] });
        expect(remoteMidsAt(sb.sessionId)).toEqual(['0']);
        const from = fake.calls.length;
        if (how === 'the main room') mainRoomHandlers.joinMainRoom(b, ctx.io);
        else if (how === 'leaveTournament') await tournamentHandlers.leaveTournament(b, ctx.io);
        else if (how === 'cancel') await tournamentHandlers.cancelTournament(a, ctx.io);
        else {
            for (const s of ctx.sockets) tournamentHandlers.tournamentReady(s, ctx.io);
            const starting = tournamentHandlers.beginTournament(a, ctx.io);
            await advanceUntil(() => liveTables(ctx.t).length > 0 && liveTables(ctx.t).every((g) => [Phase.BIDDING, Phase.PLAYING].includes(g.stage)), 100, 120000);
            await starting;
        }
        await settle();
        // listed by GET sessions/{sid}, not from the record
        expect(fake.calls.slice(from).some((c) => c.op === 'get' && c.sessionId === sb.sessionId)).toBe(true);
        expect(forcedOn(sb.sessionId, from)).toEqual([expect.objectContaining({ body: { tracks: [{ mid: '0' }], force: true } })]);
        expect(remoteMidsAt(sb.sessionId)).toEqual([]);
        expect(logs.some((l) => l.msg === 'Voice SFU: pulls revoked' && l.meta.why === 'left' && l.meta.tracks === 1 && l.meta.ok)).toBe(true);
    });

    test('a replaced session, sfuLeave, a grace that ran out: the old session\'s pulls closed; resuming it answers session_gone', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a, b] = ctx.sockets;
        ctx.t.phase = 'between_rounds';
        const sa = await joinVoice(ctx, a, { publish: true });
        const s1 = await joinVoice(ctx, b);
        await ask(ctx, b, 'sfuPull', { sessionId: s1.sessionId, tracks: [pullOf(sa)] });
        // a new session: the first one's pull goes (a modified client could keep listening on it)
        const s2 = await joinVoice(ctx, b);
        await settle();
        expect(remoteMidsAt(s1.sessionId)).toEqual([]);
        expect(await ask(ctx, b, 'sfuResume', { sessionId: s1.sessionId, sessionToken: s1.sessionToken, trackName: null, mid: null })).toMatchObject({ ok: false, error: { code: 'session_gone' } });
        expect(entryOf(ctx, b).sessionId).toBe(s2.sessionId);
        // sfuLeave
        await ask(ctx, b, 'sfuPull', { sessionId: s2.sessionId, tracks: [pullOf(sa)] });
        expect(await ask(ctx, b, 'sfuLeave', { sessionId: s2.sessionId })).toMatchObject({ ok: true });
        await settle();
        expect(remoteMidsAt(s2.sessionId)).toEqual([]);
        // a drop past the grace: the room forgets the session, so it is closed too
        const s3 = await joinVoice(ctx, b);
        await ask(ctx, b, 'sfuPull', { sessionId: s3.sessionId, tracks: [pullOf(sa)] });
        const from = fake.calls.length;
        await kill(ctx.io, b);
        await jest.advanceTimersByTimeAsync(30000);
        expect(forcedOn(s3.sessionId, from)).toEqual([]);
        await jest.advanceTimersByTimeAsync(9000);
        await settle();
        expect(forcedOn(s3.sessionId, from)).toHaveLength(1);
        expect(remoteMidsAt(s3.sessionId)).toEqual([]);
        // a 410'd session is not called again
        const before = fake.calls.length;
        fake.goneSession(sa.sessionId);
        await ask(ctx, a, 'sfuRenegotiate', { sessionId: sa.sessionId, answer: ANSWER });
        await settle();
        expect(fake.calls.slice(before).map((c) => c.op)).toEqual(['renegotiate']);
    });

    test('a pull Cloudflare answers after its asker left the room is closed by force (nobody records it)', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a, b] = ctx.sockets;
        const sa = await joinVoice(ctx, a, { publish: true });
        const sb = await joinVoice(ctx, b);
        const real = fake.fetch;
        let release = null;
        cf._setFetchForTests(async (url, init) => {
            const body = init.body ? JSON.parse(init.body) : null;
            if (body?.tracks?.[0]?.location === 'remote') await new Promise((r) => { release = r; });
            return real(url, init);
        });
        const pending = ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [pullOf(sa)] });
        await jest.advanceTimersByTimeAsync(0);
        expect(release).not.toBeNull();
        mainRoomHandlers.joinMainRoom(b, ctx.io);
        release();
        expect(await pending).toMatchObject({ ok: false, error: { code: 'superseded' } });
        await settle();
        expect(remoteMidsAt(sb.sessionId)).toEqual([]);
        cf._setFetchForTests(real);
    });

    test('a pull answered after its asker\'s socket dropped (the session kept for the grace) is closed; the session stays', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a, b] = ctx.sockets;
        ctx.t.phase = 'between_rounds';
        const sa = await joinVoice(ctx, a, { publish: true });
        const sb = await joinVoice(ctx, b);
        const real = fake.fetch;
        let release = null;
        cf._setFetchForTests(async (url, init) => {
            const body = init.body ? JSON.parse(init.body) : null;
            if (body?.tracks?.[0]?.location === 'remote') await new Promise((r) => { release = r; });
            return real(url, init);
        });
        const pending = ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [pullOf(sa)] });
        await jest.advanceTimersByTimeAsync(0);
        await kill(ctx.io, b);
        release();
        expect(await pending).toMatchObject({ ok: false, error: { code: 'superseded' } });
        await settle();
        cf._setFetchForTests(real);
        expect(remoteMidsAt(sb.sessionId)).toEqual([]);
        expect(entryOf(ctx, b).sessionId).toBe(sb.sessionId);
        expect(logs.some((l) => l.msg === 'Voice SFU: late pulls closed' && l.meta.tracks === 1)).toBe(true);
    });
});

describe('blocks fail closed and reach a member who is away', () => {
    test('B blocked A and dropped (reconnecting, no socket): A never sees B\'s record and cannot pull B', async () => {
        const ctx = await tournament(['sfu', 'sfu'], { blocks: { 1: [0] } });
        const [a, b] = ctx.sockets;
        ctx.t.phase = 'between_rounds';
        const sb = await joinVoice(ctx, b, { publish: true });
        const sa = await joinVoice(ctx, a);
        const mark = ctx.log.length;
        await kill(ctx.io, b);
        expect(entryOf(ctx, b).socketId).toBeNull();
        expect(membersTo(ctx, mark, a.id)).toEqual([]);
        expect((await ask(ctx, a, 'sfuPull', { sessionId: sa.sessionId, tracks: [pullOf(sb)] })).tracks[0].errorCode).toBe('blocked');
        // a's lobby screen drawn again: still not listed
        const m2 = ctx.log.length;
        tournamentVoice.enter(ctx.io, ctx.t, a.id);
        expect(rostersTo(ctx, m2, a.id)[0].members).toEqual([]);
    });

    test('a member whose block list is unknown is kept apart (fail closed) until it is loaded, then both hear joined', async () => {
        const ctx = await tournament(['sfu']);
        const [a] = ctx.sockets;
        const b = member(ctx, `late_${seq}`);
        delete b.data.blockedUsers;
        const mark = ctx.log.length;
        await tournamentHandlers.joinTournament(b, ctx.io, { tournamentId: ctx.t.tournamentId });
        expect(rostersTo(ctx, mark, b.id)[0].members).toEqual([]);
        await settle();
        expect(membersTo(ctx, mark, a.id).map((m) => [m.event, m.member.username])).toEqual([['joined', b.username]]);
        expect(membersTo(ctx, mark, b.id).map((m) => [m.event, m.member.username])).toEqual([['joined', a.username]]);
    });

    test('a block of a member away in its grace: left to the blocker, and both pulls closed by force 5 s later', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a, b] = ctx.sockets;
        ctx.t.phase = 'between_rounds';
        const sa = await joinVoice(ctx, a, { publish: true });
        const sb = await joinVoice(ctx, b, { publish: true });
        await ask(ctx, a, 'sfuPull', { sessionId: sa.sessionId, tracks: [pullOf(sb)] });
        await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [pullOf(sa)] });
        await kill(ctx.io, b);
        const mark = ctx.log.length;
        await safety.blockUser(a, ctx.io, { username: b.username });
        expect(membersTo(ctx, mark, a.id).map((m) => [m.event, m.member.username])).toEqual([['left', b.username]]);
        await jest.advanceTimersByTimeAsync(sfuRoom.BLOCK_ENFORCE_MS + 10);
        await settle();
        expect(remoteMidsAt(sa.sessionId)).toEqual([]);
        expect(remoteMidsAt(sb.sessionId)).toEqual([]);
        // back on a new socket and resumed with its old pull of a: closed again at once
        const b2 = member(ctx, b.username);
        await tournamentHandlers.joinTournament(b2, ctx.io, { tournamentId: ctx.t.tournamentId });
        fake.sessions.get(sb.sessionId).tracks.set('5', { location: 'remote', trackName: 'mic', sessionId: sa.sessionId });
        expect(await ask(ctx, b2, 'sfuResume', { sessionId: sb.sessionId, sessionToken: sb.sessionToken, trackName: 'mic', mid: '0', pulls: [{ mid: '5', sessionId: sa.sessionId, trackName: 'mic' }] })).toMatchObject({ ok: true });
        await settle();
        expect(remoteMidsAt(sb.sessionId)).toEqual([]);
        expect(entryOf(ctx, b2).pulls.size).toBe(0);
        // an unblock: each gets the other's record again
        const m2 = ctx.log.length;
        await safety.unblockUser(a, ctx.io, { username: b.username });
        expect(membersTo(ctx, m2, a.id).map((m) => [m.event, m.member.username])).toEqual([['joined', b.username]]);
        expect(membersTo(ctx, m2, b2.id).map((m) => [m.event, m.member.username])).toEqual([['joined', a.username]]);
    });

    test('after a restart, a pull re-registered before its publisher resumed is still closed by a block (live A10)', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a, b] = ctx.sockets;
        const sa = await joinVoice(ctx, a, { publish: true });
        const sb = await joinVoice(ctx, b, { publish: true });
        const pa = await ask(ctx, a, 'sfuPull', { sessionId: sa.sessionId, tracks: [pullOf(sb)] });
        const pb = await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [pullOf(sa)] });
        ctx.t.voiceRoom = { order: 0, members: new Map() };
        for (const s of [a, b]) tournamentVoice.enter(ctx.io, ctx.t, s.id);
        // b first: a has no session here yet, so b's pull names nobody
        expect(await ask(ctx, b, 'sfuResume', { sessionId: sb.sessionId, sessionToken: sb.sessionToken, trackName: 'mic', mid: '0', pulls: [{ mid: pb.tracks[0].mid, ...pullOf(sa) }] })).toMatchObject({ ok: true });
        expect(entryOf(ctx, b).pulls.get(pb.tracks[0].mid).username).toBeNull();
        expect(await ask(ctx, a, 'sfuResume', { sessionId: sa.sessionId, sessionToken: sa.sessionToken, trackName: 'mic', mid: '0', pulls: [{ mid: pa.tracks[0].mid, ...pullOf(sb) }] })).toMatchObject({ ok: true });
        await safety.blockUser(b, ctx.io, { username: a.username });
        await jest.advanceTimersByTimeAsync(sfuRoom.BLOCK_ENFORCE_MS + 10);
        await settle();
        expect(remoteMidsAt(sa.sessionId)).toEqual([]);
        expect(remoteMidsAt(sb.sessionId)).toEqual([]);
    });

    test.each([['the publisher blocks', 0], ['the subscriber blocks', 1]])('after a restart, a block made before the publisher resumed is enforced when it does (%s)', async (_, blocker) => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a, b] = ctx.sockets;
        const sa = await joinVoice(ctx, a, { publish: true });
        const sb = await joinVoice(ctx, b, { publish: true });
        const pb = await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [pullOf(sa)] });
        ctx.t.voiceRoom = { order: 0, members: new Map() };
        for (const s of [a, b]) tournamentVoice.enter(ctx.io, ctx.t, s.id);
        // b resumes with its pull of a; a is back in the room but has not resumed
        expect(await ask(ctx, b, 'sfuResume', { sessionId: sb.sessionId, sessionToken: sb.sessionToken, trackName: 'mic', mid: '0', pulls: [{ mid: pb.tracks[0].mid, ...pullOf(sa) }] })).toMatchObject({ ok: true });
        const [by, of] = blocker === 0 ? [a, b] : [b, a];
        await safety.blockUser(by, ctx.io, { username: of.username });
        await jest.advanceTimersByTimeAsync(sfuRoom.BLOCK_ENFORCE_MS + 10);
        await settle();
        // nothing of a's session is known yet, so nothing could be closed
        expect(remoteMidsAt(sb.sessionId)).toEqual([pb.tracks[0].mid]);
        expect(await ask(ctx, a, 'sfuResume', { sessionId: sa.sessionId, sessionToken: sa.sessionToken, trackName: 'mic', mid: '0', pulls: [] })).toMatchObject({ ok: true });
        await settle();
        expect(remoteMidsAt(sb.sessionId)).toEqual([]);
    });

    test('after a restart, an honest resume with no block closes nothing', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a, b] = ctx.sockets;
        const sa = await joinVoice(ctx, a, { publish: true });
        const sb = await joinVoice(ctx, b, { publish: true });
        const pb = await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [pullOf(sa)] });
        ctx.t.voiceRoom = { order: 0, members: new Map() };
        for (const s of [a, b]) tournamentVoice.enter(ctx.io, ctx.t, s.id);
        expect(await ask(ctx, b, 'sfuResume', { sessionId: sb.sessionId, sessionToken: sb.sessionToken, trackName: 'mic', mid: '0', pulls: [{ mid: pb.tracks[0].mid, ...pullOf(sa) }] })).toMatchObject({ ok: true });
        await ask(ctx, a, 'sfuResume', { sessionId: sa.sessionId, sessionToken: sa.sessionToken, trackName: 'mic', mid: '0', pulls: [] });
        await jest.advanceTimersByTimeAsync(sfuRoom.BLOCK_ENFORCE_MS + 10);
        await settle();
        expect(remoteMidsAt(sb.sessionId)).toEqual([pb.tracks[0].mid]);
    });
});

// ==================== Cloudflare failures and the queue ====================

describe('Cloudflare failures and the queue', () => {
    test('410 on my session: session_gone (not retryable), my session cleared, the room told, queued work answered session_gone', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a, b] = ctx.sockets;
        const sa = await joinVoice(ctx, a, { publish: true });
        fake.goneSession(sa.sessionId);
        const mark = ctx.log.length;
        const p1 = ask(ctx, a, 'sfuIceRestart', { sessionId: sa.sessionId, offer: OFFER });
        const p2 = ask(ctx, a, 'sfuRenegotiate', { sessionId: sa.sessionId, answer: ANSWER });
        const [r1, r2] = await Promise.all([p1, p2]);
        expect(r1).toMatchObject({ ok: false, error: { code: 'session_gone', retryable: false, status: 410, cfCode: 'session_error' } });
        expect(r2).toMatchObject({ ok: false, error: { code: 'session_gone' } });
        // only one call reached Cloudflare: the second never ran on the dead session
        expect(fake.calls.filter((c) => c.sessionId === sa.sessionId && ['iceRestart', 'renegotiate'].includes(c.op))).toHaveLength(1);
        expect(membersTo(ctx, mark, b.id).map((m) => [m.event, m.member.sessionId, m.member.trackName])).toEqual([['session', null, null]]);
        expect(entryOf(ctx, a).sessionId).toBeNull();
        // a new session works at once
        const again = await joinVoice(ctx, a, { publish: true });
        expect(again.sessionId).not.toBe(sa.sessionId);
    });

    test('a timeout: timeout (retryable, retryAfterMs) after VOICE_SFU_TIMEOUT_MS; other errors keep Cloudflare\'s status and code', async () => {
        process.env.VOICE_SFU_TIMEOUT_MS = '2000';
        const ctx = await tournament(['sfu', 'sfu']);
        const [a] = ctx.sockets;
        fake.fail = (op) => (op === 'sessions/new' ? 'hang' : null);
        const pending = ask(ctx, a, 'sfuSession');
        await jest.advanceTimersByTimeAsync(2100);
        expect(await pending).toMatchObject({ ok: false, error: { code: 'timeout', retryable: true, retryAfterMs: 1000 } });
        fake.fail = (op) => (op === 'sessions/new' ? { status: 503, json: { errorCode: 'unavailable' } } : null);
        expect(await ask(ctx, a, 'sfuSession')).toMatchObject({ ok: false, error: { code: 'cloudflare_error', retryable: true, status: 503, cfCode: 'unavailable' } });
        fake.fail = (op) => (op === 'sessions/new' ? { status: 400, json: { errorCode: 'invalid_request' } } : null);
        expect(await ask(ctx, a, 'sfuSession')).toMatchObject({ ok: false, error: { code: 'cloudflare_error', retryable: false, status: 400 } });
        fake.fail = null;
        // wrong secret: Cloudflare's 401, never the secret in a log
        process.env.CF_SFU_APP_SECRET = 'not-the-fake-secret';
        expect(await ask(ctx, a, 'sfuSession')).toMatchObject({ ok: false, error: { code: 'cloudflare_error', status: 401 } });
        expect(logs.some((l) => l.msg === 'Voice SFU: Cloudflare call failed' && l.meta.op === 'sessions/new' && l.meta.code === 'timeout')).toBe(true);
    });

    test('a new session that never answers is given up after 3 s, any other call after 8 s', async () => {
        delete process.env.VOICE_SFU_TIMEOUT_MS;
        fake.fail = () => 'hang';
        const settled = [];
        const session = cf.newSession().then((r) => { settled.push('session'); return r; });
        const closed = cf.close('s1', ['0'], { force: true }).then((r) => { settled.push('close'); return r; });
        await jest.advanceTimersByTimeAsync(2900);
        expect(settled).toEqual([]);
        await jest.advanceTimersByTimeAsync(200);
        expect(settled).toEqual(['session']);
        await jest.advanceTimersByTimeAsync(5000);
        expect(settled).toEqual(['session', 'close']);
        expect((await session).error.code).toBe('timeout');
        expect((await closed).error.code).toBe('timeout');
    });

    test('one serial queue per session: calls never overlap and keep their order; a new session supersedes the old one\'s queued work', async () => {
        const ctx = await tournament(['sfu', 'sfu', 'sfu']);
        const [a, b, c] = ctx.sockets;
        const sa = await joinVoice(ctx, a, { publish: true });
        const sc = await joinVoice(ctx, c, { publish: true });
        const sb = await joinVoice(ctx, b);
        // hold Cloudflare's answers until released
        const order = [];
        let open = 0;
        let maxOpen = 0;
        const gates = [];
        const real = fake.fetch;
        cf._setFetchForTests(async (url, init) => {
            open++;
            maxOpen = Math.max(maxOpen, open);
            const body = init.body ? JSON.parse(init.body) : null;
            order.push(body?.tracks?.[0]?.sessionId ?? body?.sessionDescription?.type ?? 'x');
            await new Promise((r) => gates.push(r));
            open--;
            return real(url, init);
        });
        const p1 = ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [{ sessionId: sa.sessionId, trackName: 'mic' }] });
        const p2 = ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [{ sessionId: sc.sessionId, trackName: 'mic' }] });
        const p3 = ask(ctx, b, 'sfuRenegotiate', { sessionId: sb.sessionId, answer: ANSWER });
        await jest.advanceTimersByTimeAsync(0);
        expect(gates).toHaveLength(1);
        gates.shift()();
        await jest.advanceTimersByTimeAsync(0);
        expect(gates).toHaveLength(1);
        // b replaces its session while p2 runs: p3 (queued) is superseded and never called
        cf._setFetchForTests(real);
        const fresh = await ask(ctx, b, 'sfuSession');
        expect(fresh.ok).toBe(true);
        gates.shift()();
        const [r1, r2, r3] = await Promise.all([p1, p2, p3]);
        expect(maxOpen).toBe(1);
        expect(order).toEqual([sa.sessionId, sc.sessionId]);
        expect(r1).toMatchObject({ ok: true });
        // p2 ran, but its session is no longer b's: superseded (nothing recorded for the old session)
        expect(r2).toMatchObject({ ok: false, error: { code: 'superseded' } });
        expect(r3).toMatchObject({ ok: false, error: { code: 'superseded' } });
        expect(entryOf(ctx, b).sessionId).toBe(fresh.sessionId);
        expect(entryOf(ctx, b).pulls.size).toBe(0);
    });

    test('the queue: busy past its depth; drop answers every job not started', async () => {
        const q = createSessionQueues({ maxDepth: 2 });
        let release;
        const first = q.run('k', () => new Promise((r) => { release = r; }));
        const second = q.run('k', async () => 'two');
        expect(await q.run('k', async () => 'three')).toEqual({ dropped: 'busy' });
        expect(q.depth('k')).toBe(2);
        expect(q.drop('k', 'superseded')).toBe(1);
        expect(await second).toEqual({ dropped: 'superseded' });
        release('one');
        expect(await first).toBe('one');
        expect(await q.run('k', async () => { throw new Error('boom'); })).toMatchObject({ dropped: 'error' });
        await jest.advanceTimersByTimeAsync(0);
        expect(q.size()).toBe(0);
    });

    test('a request not started within 3 s answers busy and never reaches Cloudflare (a client gives up at ~12 s)', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a] = ctx.sockets;
        const sa = await joinVoice(ctx, a, { publish: true });
        fake.fail = (op) => (op === 'renegotiate' ? 'hang' : null);
        const first = ask(ctx, a, 'sfuRenegotiate', { sessionId: sa.sessionId, answer: ANSWER });
        const second = ask(ctx, a, 'sfuRenegotiate', { sessionId: sa.sessionId, answer: ANSWER });
        let secondAt = null;
        second.then(() => { secondAt = Date.now(); });
        const t0 = Date.now();
        await jest.advanceTimersByTimeAsync(3010);
        expect(secondAt - t0).toBeGreaterThanOrEqual(3000);
        expect(await second).toMatchObject({ ok: false, error: { code: 'busy', retryable: true, retryAfterMs: 500 } });
        await jest.advanceTimersByTimeAsync(5100);
        expect(await first).toMatchObject({ ok: false, error: { code: 'timeout' } });
        await settle();
        expect(fake.callsOf('renegotiate')).toHaveLength(1);
        // the server's own work has no deadline and survives a drop
        const q = createSessionQueues({ waitMs: 50 });
        let release;
        const running = q.run('k', () => new Promise((r) => { release = r; }));
        const internal = q.run('k', async () => 'mine', { internal: true });
        const client = q.run('k', async () => 'theirs');
        q.drop('k', 'superseded');
        await jest.advanceTimersByTimeAsync(100);
        release('one');
        expect(await Promise.all([running, internal, client])).toEqual(['one', 'mine', { dropped: 'superseded' }]);
    });

    test('every SFU room logs its stats line at a shutdown', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        await joinVoice(ctx, ctx.sockets[0]);
        sfuRoom.logAllStats('shutdown');
        expect(logs.some((l) => l.msg === 'Voice SFU: room stats' && l.meta.why === 'shutdown' && l.meta.tournamentId === ctx.t.tournamentId)).toBe(true);
    });

    test('nothing logged carries the secret, a session token or an SDP', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a, b] = ctx.sockets;
        const sa = await joinVoice(ctx, a, { publish: true });
        const sb = await joinVoice(ctx, b);
        await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [{ sessionId: sa.sessionId, trackName: 'mic' }] });
        await ask(ctx, b, 'sfuRenegotiate', { sessionId: sb.sessionId, answer: ANSWER });
        fake.goneSession(sb.sessionId);
        await ask(ctx, b, 'sfuRenegotiate', { sessionId: sb.sessionId, answer: ANSWER });
        await ask(ctx, a, 'sfuResume', { sessionId: sa.sessionId, sessionToken: 'z'.repeat(43), trackName: 'mic', mid: '0' });
        await tournamentHandlers.cancelTournament(a, ctx.io);
        const text = JSON.stringify(logs);
        expect(logs.length).toBeGreaterThan(5);
        expect(text).not.toContain(fake.secret);
        expect(text).not.toContain(sa.sessionToken);
        expect(text).not.toContain('v=0');
        expect(text).not.toContain('z'.repeat(43));
    });
});

// ==================== review of #434 ====================

describe('review of #434', () => {
    test('a member who leaves with a call in flight and rejoins: the old call\'s late 410 never clears the NEW session', async () => {
        const ctx = await tournament(['sfu', 'sfu', 'sfu']);
        const [a, b, x] = ctx.sockets;
        const sa = await joinVoice(ctx, a, { publish: true });
        const sx = await joinVoice(ctx, x, { publish: true });
        const pull = await ask(ctx, x, 'sfuPull', { sessionId: sx.sessionId, tracks: [pullOf(sa)] });
        expect(pull.ok).toBe(true);
        // x's close of a's pull is in flight (Cloudflare waits ~5 s on a dead transport, then 410)
        const real = fake.fetch;
        let release = null;
        cf._setFetchForTests(async (url, init) => {
            if (init.method === 'PUT' && url.includes(`/sessions/${sx.sessionId}/tracks/close`) && !release) {
                await new Promise((r) => { release = r; });
                fake.goneSession(sx.sessionId);
            }
            return real(url, init);
        });
        const closing = ask(ctx, x, 'sfuClose', { sessionId: sx.sessionId, mids: [pull.tracks[0].mid], force: true });
        await jest.advanceTimersByTimeAsync(0);
        expect(release).not.toBeNull();
        // x leaves and rejoins at once, with a new session it publishes on
        await tournamentHandlers.leaveTournament(x, ctx.io);
        await tournamentHandlers.joinTournament(x, ctx.io, { tournamentId: ctx.t.tournamentId });
        const sx2 = await joinVoice(ctx, x, { publish: true });
        const mark = ctx.log.length;
        release();
        expect(await closing).toMatchObject({ ok: false });
        await settle();
        cf._setFetchForTests(real);
        // nobody heard x's session end: the room keeps the new one
        for (const s of [a, b]) expect(membersTo(ctx, mark, s.id).filter((m) => m.member.username === x.username)).toEqual([]);
        expect(entryOf(ctx, x)).toMatchObject({ sessionId: sx2.sessionId, trackName: 'mic' });
        const late = await ask(ctx, b, 'sfuSession');
        const pb = await ask(ctx, b, 'sfuPull', { sessionId: late.sessionId, tracks: [pullOf(sx2)] });
        expect(pb.tracks[0]).toMatchObject({ username: x.username, errorCode: null });
    });

    test('a removed record owns nothing: its session, track and mid are cleared', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [, b] = ctx.sockets;
        await joinVoice(ctx, b, { publish: true });
        const old = entryOf(ctx, b);
        await tournamentHandlers.leaveTournament(b, ctx.io);
        expect(old).toMatchObject({ sessionId: null, sessionSocket: null, trackName: null, localMid: null });
    });

    test('a published track Cloudflare lost: a pull\'s not_found > 5 s after the push ends the publisher\'s session; it is told to make a new one', async () => {
        const ctx = await tournament(['sfu', 'sfu', 'sfu']);
        const [a, b, c] = ctx.sockets;
        const sa = await joinVoice(ctx, a, { publish: true });
        const sb = await joinVoice(ctx, b);
        const sc = await joinVoice(ctx, c);
        // a's push answered and a sends media, yet Cloudflare never lists its track
        fake.sessions.get(sa.sessionId).tracks.clear();
        // within the first 5 s a not_found is a publisher still coming up: no look
        let r = await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [pullOf(sa)] });
        expect(r.tracks[0].errorCode).toBe('not_found_track_error');
        await settle();
        expect(getsOf(sa.sessionId)).toHaveLength(1); // the publish's own, below too
        jest.advanceTimersByTime(sfuRoom.TRACK_CHECK_AFTER_MS + 100);
        const mark = ctx.log.length;
        r = await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [pullOf(sa)] });
        // a second listener at the same moment: one look only
        await ask(ctx, c, 'sfuPull', { sessionId: sc.sessionId, tracks: [pullOf(sa)] });
        await settle();
        expect(logs.filter((l) => l.msg === 'Voice SFU: published track checked')).toHaveLength(1);
        // the look, then the revocation's own GET of the ended session (its pulls closed)
        expect(getsOf(sa.sessionId)).toHaveLength(1 + 2);
        // the room hears a's session end; a gets its roster with no session, the same bootId
        for (const s of [b, c]) expect(membersTo(ctx, mark, s.id).map((m) => [m.event, m.member.username, m.member.sessionId])).toEqual([['session', a.username, null]]);
        const [ra] = rostersTo(ctx, mark, a.id);
        expect(ra).toMatchObject({ status: 'admitted', bootId, self: { sessionId: null, trackName: null } });
        expect(entryOf(ctx, a).sessionId).toBeNull();
        expect(sfuRoom.wasEnded(ctx.t, sa.sessionId)).toBe(true);
        expect(logs.some((l) => l.msg === 'Voice SFU: published track lost, session ended' && l.meta.username === a.username && l.meta.status === 'missing')).toBe(true);
        // a publishes again on a new session: pullable
        const sa2 = await joinVoice(ctx, a, { publish: true });
        expect((await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [pullOf(sa2)] })).tracks[0]).toMatchObject({ errorCode: null, username: a.username });
    });

    test('a not_found while Cloudflare still lists the track as active (seen live): the first strike ends nothing, the second 5 s later ends the session', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a, b] = ctx.sockets;
        const sa = await joinVoice(ctx, a, { publish: true });
        const sb = await joinVoice(ctx, b);
        jest.advanceTimersByTime(sfuRoom.TRACK_CHECK_AFTER_MS + 100);
        // Cloudflare answers not_found for the pull, but its GET lists the track active
        fake.fail = (op) => (op === 'pull' ? { status: 200, json: { requiresImmediateRenegotiation: false, tracks: [{ sessionId: sa.sessionId, trackName: 'mic', mid: '', errorCode: 'not_found_track_error', errorDescription: 'Track not found on remote peer' }] } } : null);
        const mark = ctx.log.length;
        await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [pullOf(sa)] });
        await settle();
        // a retry 1 s later: no second look within 5 s
        jest.advanceTimersByTime(1000);
        await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [pullOf(sa)] });
        await settle();
        expect(getsOf(sa.sessionId)).toHaveLength(1 + 1);
        expect(entryOf(ctx, a).sessionId).toBe(sa.sessionId);
        expect(membersTo(ctx, mark, b.id)).toEqual([]);
        expect(logs.some((l) => l.msg === 'Voice SFU: published track checked' && l.meta.lost === false && l.meta.status === 'active' && l.meta.strikes === 1)).toBe(true);
        // still not found 5 s on: the second strike ends it although the GET says active
        jest.advanceTimersByTime(sfuRoom.TRACK_CHECK_EVERY_MS);
        await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [pullOf(sa)] });
        await settle();
        fake.fail = null;
        expect(entryOf(ctx, a).sessionId).toBeNull();
        expect(membersTo(ctx, mark, b.id).map((m) => [m.event, m.member.sessionId])).toEqual([['session', null]]);
        expect(rostersTo(ctx, mark, a.id).at(-1)).toMatchObject({ status: 'admitted', bootId, self: { sessionId: null } });
        expect(logs.some((l) => l.msg === 'Voice SFU: published track lost, session ended' && l.meta.status === 'active' && l.meta.strikes === 2)).toBe(true);
    });

    test('a pull that works between two not_founds clears the strike (strikes count in a row)', async () => {
        const ctx = await tournament(['sfu', 'sfu', 'sfu']);
        const [a, b, c] = ctx.sockets;
        const sa = await joinVoice(ctx, a, { publish: true });
        const sb = await joinVoice(ctx, b);
        const sc = await joinVoice(ctx, c);
        jest.advanceTimersByTime(sfuRoom.TRACK_CHECK_AFTER_MS + 100);
        const notFound = (op) => (op === 'pull' ? { status: 200, json: { requiresImmediateRenegotiation: false, tracks: [{ sessionId: sa.sessionId, trackName: 'mic', mid: '', errorCode: 'not_found_track_error', errorDescription: 'Track not found on remote peer' }] } } : null);
        fake.fail = notFound;
        await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [pullOf(sa)] });
        await settle();
        fake.fail = null;
        expect((await ask(ctx, c, 'sfuPull', { sessionId: sc.sessionId, tracks: [pullOf(sa)] })).tracks[0].errorCode).toBeNull();
        jest.advanceTimersByTime(sfuRoom.TRACK_CHECK_EVERY_MS);
        fake.fail = notFound;
        await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [pullOf(sa)] });
        await settle();
        fake.fail = null;
        expect(entryOf(ctx, a).sessionId).toBe(sa.sessionId);
    });

    test('a new session of the publisher starts its strikes again', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a, b] = ctx.sockets;
        const sa = await joinVoice(ctx, a, { publish: true });
        const sb = await joinVoice(ctx, b);
        jest.advanceTimersByTime(sfuRoom.TRACK_CHECK_AFTER_MS + 100);
        const notFound = (sid) => (op) => (op === 'pull' ? { status: 200, json: { requiresImmediateRenegotiation: false, tracks: [{ sessionId: sid, trackName: 'mic', mid: '', errorCode: 'not_found_track_error', errorDescription: 'Track not found on remote peer' }] } } : null);
        fake.fail = notFound(sa.sessionId);
        await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [pullOf(sa)] });
        await settle();
        fake.fail = null;
        // a makes a new session itself (say, a 410 elsewhere): one strike on it ends nothing
        const sa2 = await joinVoice(ctx, a, { publish: true });
        jest.advanceTimersByTime(sfuRoom.TRACK_CHECK_AFTER_MS + 100);
        fake.fail = notFound(sa2.sessionId);
        await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [pullOf(sa2)] });
        await settle();
        fake.fail = null;
        expect(entryOf(ctx, a).sessionId).toBe(sa2.sessionId);
    });

    test('a not_found of a track that is not the member\'s current one (an old session) checks nothing', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a, b] = ctx.sockets;
        const sb = await joinVoice(ctx, b);
        jest.advanceTimersByTime(sfuRoom.TRACK_CHECK_AFTER_MS + 100);
        const r = await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [{ sessionId: 'f'.repeat(32), trackName: 'mic' }] });
        expect(r.tracks[0].errorCode).toBe('not_in_room');
        await settle();
        expect(fake.calls.filter((x) => x.op === 'get')).toHaveLength(0);
        expect(a).toBeTruthy();
    });
});

// ==================== a track is announced once its publisher is connected ====================

describe('a published track is held until its publisher is connected (Cloudflare loses a track pulled before that)', () => {
    const PUSH = (s) => ({ sessionId: s.sessionId, offer: OFFER, mid: '0', trackName: 'mic' });
    const events = (ctx, mark, s, who) => membersTo(ctx, mark, s.id).filter((m) => m.member.username === who.username).map((m) => [m.event, m.member.trackName]);
    const flush = () => jest.advanceTimersByTimeAsync(0);

    test('held: the push is answered at once, nobody is told of the track or may pull it; connected: published, and the pull works', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a, b] = ctx.sockets;
        const sb = await joinVoice(ctx, b);
        fake.connecting = true;
        const sa = await joinVoice(ctx, a);
        const mark = ctx.log.length;
        expect(await ask(ctx, a, 'sfuPush', PUSH(sa))).toMatchObject({ ok: true, answer: { type: 'answer' } });
        await jest.advanceTimersByTimeAsync(3000);
        expect(events(ctx, mark, b, a)).toEqual([]);
        // a member entering meanwhile: no track in its roster; a's own roster has it
        const late = member(ctx, `late_${seq}`);
        await tournamentHandlers.joinTournament(late, ctx.io, { tournamentId: ctx.t.tournamentId });
        expect(rostersTo(ctx, mark, late.id)[0].members.find((m) => m.username === a.username)).toMatchObject({ sessionId: sa.sessionId, trackName: null });
        expect(sfuRoom.rosterFor(ctx.io, ctx.t, entryOf(ctx, a), 'admitted').self).toMatchObject({ trackName: 'mic' });
        // a client that guesses the name reaches Cloudflare with nothing (and loses no track)
        const early = await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [pullOf(sa)] });
        expect(early.tracks[0]).toMatchObject({ errorCode: 'not_in_room', mid: null });
        expect(fake.callsOf('pull')).toEqual([]);
        // a's next call does not wait for it
        expect(await ask(ctx, a, 'sfuRenegotiate', { sessionId: sa.sessionId, answer: ANSWER })).toMatchObject({ ok: true });
        fake.connect(sa.sessionId);
        await flush();
        for (const s of [b, late]) expect(events(ctx, mark, s, a)).toEqual([['published', 'mic']]);
        // asked at HOLD_ASKS_MS, then never again
        expect(getsOf(sa.sessionId)).toHaveLength(sfuRoom.HOLD_ASKS_MS.length);
        expect((await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [pullOf(sa)] })).tracks[0]).toMatchObject({ errorCode: null, username: a.username });
        // the track-lost check counts from the announcement
        expect(entryOf(ctx, a).publishedAt).toBe(Date.now());
    });

    test.each([
        ['a 5xx', { status: 503, json: { errorCode: 'unavailable' } }, 900],
        ['a 410', { status: 410, json: { errorCode: 'session_error' } }, 900],
        ['no answer', 'hang', 900 + 8000],
    ])('every ask fails (%s): announced all the same, the session kept', async (_, fault, waitMs) => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a, b] = ctx.sockets;
        const sa = await joinVoice(ctx, a);
        fake.fail = (op) => (op === 'get' ? fault : null);
        const mark = ctx.log.length;
        await ask(ctx, a, 'sfuPush', PUSH(sa));
        await jest.advanceTimersByTimeAsync(waitMs - 100);
        expect(events(ctx, mark, b, a)).toEqual([]);
        await jest.advanceTimersByTimeAsync(200);
        expect(events(ctx, mark, b, a)).toEqual([['published', 'mic']]);
        expect(entryOf(ctx, a)).toMatchObject({ sessionId: sa.sessionId, trackName: 'mic' });
    });

    test('one ask hangs, a later one answers: announced then; one that fails is followed by the next', async () => {
        const ctx = await tournament(['sfu', 'sfu', 'sfu']);
        const [a, b, c] = ctx.sockets;
        let n = 0;
        fake.fail = (op) => (op === 'get' && n++ === 0 ? 'hang' : null);
        const sa = await joinVoice(ctx, a);
        const mark = ctx.log.length;
        await ask(ctx, a, 'sfuPush', PUSH(sa));
        await jest.advanceTimersByTimeAsync(sfuRoom.HOLD_ASKS_MS[1] - 10);
        expect(events(ctx, mark, c, a)).toEqual([]);
        await jest.advanceTimersByTimeAsync(20);
        expect(events(ctx, mark, c, a)).toEqual([['published', 'mic']]);
        n = 0;
        fake.fail = (op) => (op === 'get' && n++ === 0 ? { status: 503, json: {} } : null);
        const sb = await joinVoice(ctx, b);
        await ask(ctx, b, 'sfuPush', PUSH(sb));
        await flush();
        expect(events(ctx, mark, c, b)).toEqual([['session', null]]);
        await jest.advanceTimersByTimeAsync(sfuRoom.HOLD_ASKS_MS[1] + 10);
        expect(events(ctx, mark, c, b)).toEqual([['session', null], ['published', 'mic']]);
        // an answered track is asked about no more
        await jest.advanceTimersByTimeAsync(20000);
        expect(getsOf(sa.sessionId)).toHaveLength(2);
        expect(getsOf(sb.sessionId)).toHaveLength(2);
        expect(events(ctx, mark, c, a)).toEqual([['published', 'mic']]);
    });

    test('the same push again: while held the one hold goes on; once announced it is announced again', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a, b] = ctx.sockets;
        fake.connecting = true;
        const sa = await joinVoice(ctx, a);
        const mark = ctx.log.length;
        await ask(ctx, a, 'sfuPush', PUSH(sa));
        await ask(ctx, a, 'sfuPush', PUSH(sa));
        await flush();
        expect(events(ctx, mark, b, a)).toEqual([]);
        expect(getsOf(sa.sessionId)).toHaveLength(1);
        fake.connect(sa.sessionId);
        await flush();
        expect(events(ctx, mark, b, a)).toEqual([['published', 'mic']]);
        await ask(ctx, a, 'sfuPush', PUSH(sa));
        expect(events(ctx, mark, b, a)).toEqual([['published', 'mic'], ['published', 'mic']]);
        expect(getsOf(sa.sessionId)).toHaveLength(1);
    });

    test('replaced, closed or left while held: the late answer announces nothing', async () => {
        const ctx = await tournament(['sfu', 'sfu', 'sfu', 'sfu']);
        const [a, b, c, d] = ctx.sockets;
        fake.connecting = true;
        const sa = await joinVoice(ctx, a);
        const sb = await joinVoice(ctx, b);
        const sc = await joinVoice(ctx, c);
        for (const [s, r] of [[a, sa], [b, sb], [c, sc]]) await ask(ctx, s, 'sfuPush', PUSH(r));
        // a: a new session (its own push held too); b: closes its track; c: leaves the room
        const sa2 = await joinVoice(ctx, a);
        await ask(ctx, a, 'sfuPush', PUSH(sa2));
        await ask(ctx, b, 'sfuClose', { sessionId: sb.sessionId, mids: ['0'], force: true });
        await tournamentHandlers.leaveTournament(c, ctx.io);
        const mark = ctx.log.length;
        for (const r of [sa, sb, sc]) fake.connect(r.sessionId);
        await flush();
        for (const who of [a, b, c]) expect(events(ctx, mark, d, who)).toEqual([]);
        fake.connect(sa2.sessionId);
        await flush();
        expect(membersTo(ctx, mark, d.id).map((m) => [m.event, m.member.username, m.member.sessionId])).toEqual([['published', a.username, sa2.sessionId]]);
        // b's track again on its (now connected) session
        await ask(ctx, b, 'sfuPush', { ...PUSH(sb), mid: '1' });
        await flush();
        expect(events(ctx, mark, d, b)).toEqual([['published', 'mic']]);
    });

    /** A room between rounds (a disconnect keeps the membership), `a`'s push held. */
    async function heldRoom(n) {
        const ctx = await tournament(Array(n).fill('sfu'));
        ctx.t.phase = 'between_rounds';
        const [a] = ctx.sockets;
        fake.connecting = true;
        const sa = await joinVoice(ctx, a);
        await ask(ctx, a, 'sfuPush', PUSH(sa));
        return { ctx, sa };
    }

    /** `s`'s user on a new socket, back in the lobby. */
    async function comeBack(ctx, s) {
        const s2 = member(ctx, s.username);
        await tournamentHandlers.joinTournament(s2, ctx.io, { tournamentId: ctx.t.tournamentId });
        return s2;
    }
    const RESUME = (s, trackName = 'mic', mid = '0') => ({ sessionId: s.sessionId, sessionToken: s.sessionToken, trackName, mid });
    const records = (ctx, mark, s, who) => membersTo(ctx, mark, s.id).filter((m) => m.member.username === who.username).map((m) => [m.event, m.member.trackName, m.member.state]);

    test('the publisher drops while held: no track in any record, resumed on a new socket still held (no pull of it), then announced once', async () => {
        const { ctx, sa } = await heldRoom(3);
        const [a, b, c] = ctx.sockets;
        const sb = await joinVoice(ctx, b);
        const mark = ctx.log.length;
        await kill(ctx.io, a);
        expect(entryOf(ctx, a)).toMatchObject({ socketId: null, sessionId: sa.sessionId, trackName: 'mic' });
        const a2 = await comeBack(ctx, a);
        expect(rostersTo(ctx, mark, a2.id)[0].self).toEqual({ sessionId: sa.sessionId, trackName: 'mic', state: 'reconnecting' });
        expect(await ask(ctx, a2, 'sfuResume', RESUME(sa))).toMatchObject({ ok: true });
        await jest.advanceTimersByTimeAsync(2000);
        for (const s of [b, c]) expect(records(ctx, mark, s, a)).toEqual([['reconnecting', null, 'reconnecting'], ['resumed', null, 'live']]);
        expect((await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [pullOf(sa)] })).tracks[0]).toMatchObject({ errorCode: 'not_in_room' });
        expect(fake.callsOf('pull')).toEqual([]);
        const m2 = ctx.log.length;
        fake.connect(sa.sessionId);
        fake.connect(sb.sessionId);
        await flush();
        for (const s of [b, c]) expect(records(ctx, m2, s, a)).toEqual([['published', 'mic', 'live']]);
        expect((await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [pullOf(sa)] })).tracks[0]).toMatchObject({ errorCode: null });
    });

    test('announced while its publisher is away (no socket): published, reconnecting; a listener away too has it in its next roster; then resumed', async () => {
        const { ctx, sa } = await heldRoom(3);
        const [a, b, c] = ctx.sockets;
        await joinVoice(ctx, c);
        const mark = ctx.log.length;
        await kill(ctx.io, a);
        await kill(ctx.io, c);
        fake.connect(sa.sessionId);
        await flush();
        expect(records(ctx, mark, b, a)).toEqual([['reconnecting', null, 'reconnecting'], ['published', 'mic', 'reconnecting']]);
        expect(records(ctx, mark, c, a).filter((r) => r[0] === 'published')).toEqual([]);
        const c2 = await comeBack(ctx, c);
        expect(rostersTo(ctx, mark, c2.id)[0].members.find((m) => m.username === a.username)).toEqual({ username: a.username, sessionId: sa.sessionId, trackName: 'mic', state: 'reconnecting' });
        const a2 = await comeBack(ctx, a);
        const m2 = ctx.log.length;
        expect(await ask(ctx, a2, 'sfuResume', RESUME(sa))).toMatchObject({ ok: true });
        for (const s of [b, c2]) expect(records(ctx, m2, s, a)).toEqual([['resumed', 'mic', 'live']]);
    });

    test('the grace runs out while held: the late answer announces nothing', async () => {
        setEnv(fake.env({ VOICE_SFU_GRACE_MS: '5000' })); // under an ask's 8 s
        const { ctx, sa } = await heldRoom(2);
        const [a, b] = ctx.sockets;
        const mark = ctx.log.length;
        await kill(ctx.io, a);
        await jest.advanceTimersByTimeAsync(5500);
        fake.connect(sa.sessionId);
        await flush();
        expect(records(ctx, mark, b, a).map((r) => r[0])).toEqual(['reconnecting', 'left']);
    });

    test('the push\'s reply was lost in the drop: resumed with no track, pushed again: a new hold, announced when connected', async () => {
        const { ctx, sa } = await heldRoom(2);
        const [a, b] = ctx.sockets;
        const mark = ctx.log.length;
        await kill(ctx.io, a);
        const a2 = await comeBack(ctx, a);
        expect(await ask(ctx, a2, 'sfuResume', RESUME(sa, null, null))).toMatchObject({ ok: true });
        // closed for now: the first hold's later asks are not made
        const asked = getsOf(sa.sessionId).length;
        await jest.advanceTimersByTimeAsync(2000);
        expect(getsOf(sa.sessionId)).toHaveLength(asked);
        expect(await ask(ctx, a2, 'sfuPush', PUSH(sa))).toMatchObject({ ok: true });
        await jest.advanceTimersByTimeAsync(2000);
        expect(records(ctx, mark, b, a).filter((r) => r[1])).toEqual([]);
        fake.connect(sa.sessionId);
        await flush();
        expect(records(ctx, mark, b, a).filter((r) => r[1])).toEqual([['published', 'mic', 'live']]);
        expect(records(ctx, mark, b, a).at(-1)).toEqual(['published', 'mic', 'live']);
    });

    test('resume of ANOTHER session while held (made before a restart): its track is listed and pullable at once; the old hold is asked about no more and announces nothing', async () => {
        const ctx = await tournament(['sfu', 'sfu']);
        const [a, b] = ctx.sockets;
        const s1 = await joinVoice(ctx, a, { publish: true });
        // a deploy (as in "a server restart"): this process never ended s1
        ctx.t.voiceRoom = { order: 0, members: new Map() };
        for (const s of [a, b]) tournamentVoice.enter(ctx.io, ctx.t, s.id);
        const sb = await joinVoice(ctx, b);
        fake.connecting = true;
        const s2 = await joinVoice(ctx, a);
        await ask(ctx, a, 'sfuPush', PUSH(s2));
        const mark = ctx.log.length;
        expect(await ask(ctx, a, 'sfuResume', RESUME(s1))).toMatchObject({ ok: true });
        expect(membersTo(ctx, mark, b.id).map((m) => [m.event, m.member])).toEqual([['session', { username: a.username, sessionId: s1.sessionId, trackName: 'mic', state: 'live' }]]);
        expect((await ask(ctx, b, 'sfuPull', { sessionId: sb.sessionId, tracks: [pullOf(s1)] })).tracks[0]).toMatchObject({ errorCode: null, username: a.username });
        // s2: the hold's first ask and its end's own GET (its pulls revoked), never asked again
        await flush();
        const asked = getsOf(s2.sessionId).length;
        await jest.advanceTimersByTimeAsync(2000);
        expect(getsOf(s2.sessionId)).toHaveLength(asked);
        fake.connect(s2.sessionId);
        await flush();
        expect(membersTo(ctx, mark, b.id).map((m) => m.event)).toEqual(['session']);
    });

    test('resume of the held session with ANOTHER track: that one is listed (a hold is of one track)', async () => {
        const { ctx, sa } = await heldRoom(2);
        const [a, b] = ctx.sockets;
        const mark = ctx.log.length;
        expect(await ask(ctx, a, 'sfuResume', RESUME(sa, 'mic2', '1'))).toMatchObject({ ok: true });
        expect(records(ctx, mark, b, a)).toEqual([['session', 'mic2', 'live']]);
        fake.connect(sa.sessionId);
        await flush();
        expect(records(ctx, mark, b, a)).toEqual([['session', 'mic2', 'live']]);
    });

    test('the tournament deleted while held: the late answer announces nothing', async () => {
        const { ctx, sa } = await heldRoom(2);
        const mark = ctx.log.length;
        gameManager.deleteTournament(ctx.t.tournamentId);
        fake.connect(sa.sessionId);
        await flush();
        expect(since(ctx, mark, 'sfuMember')).toEqual([]);
    });
});
