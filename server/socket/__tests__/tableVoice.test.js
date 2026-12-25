/**
 * Voice at a tournament's table (server/voice/tableVoice.js,
 * docs/claude/voice.md "Tournament table voice"), through real tournaments on
 * the real handlers (stub io / sockets, fake timers, the in-memory DB) and a
 * fake Cloudflare:
 *   - an SFU table: every owner and any number of watching members in one
 *     room; every way in and out, with the order out / carrier / roster /
 *     voiceSettings; the score screen after the game
 *   - a table with a player who needs the mesh, or with the SFU off: the
 *     mesh, watchers up to 8 people, no new event while no member watches
 *   - an SFU table such a player comes to: one switch
 *   - always (afterEach): a socket without the cap sfuTables never got an SFU
 *     payload of a table, and nobody is live in two rooms
 * A deploy: server/__tests__/tableVoiceRestore.test.js. The room itself
 * (tokens, payload keys, stats): sfuTableHost.test.js.
 */

jest.setTimeout(30000);
const { createMemoryDb } = require('../../testUtils/memoryDb');

const mockDb = { current: null };
jest.mock('../../database', () => ({
    getUsersCollection: () => mockDb.current.users,
    getGameRecordsCollection: () => mockDb.current.gameRecords,
    getReportsCollection: () => mockDb.current.reports,
}));

const gameManager = require('../../game/GameManager');
const tournamentHandlers = require('../tournamentHandlers');
const reconnectHandlers = require('../reconnectHandlers');
const mainRoomHandlers = require('../mainRoomHandlers');
const chatHandlers = require('../chatHandlers');
const gameLifecycle = require('../gameLifecycle');
const seatLifecycle = require('../seatLifecycle');
const sessionIdentity = require('../sessionIdentity');
const safety = require('../safetyHandlers');
const voice = require('../voiceHandlers');
const sfu = require('../sfuHandlers');
const gameVoice = require('../../voice/gameVoice');
const tableVoice = require('../../voice/tableVoice');
const sameRoom = require('../../voice/sameRoom');
const sfuConfig = require('../../voice/sfu/config');
const sfuRoom = require('../../voice/sfu/sfuRoom');
const cf = require('../../voice/sfu/cloudflareClient');
const { rateLimiter } = require('../errorHandler');
const { Phase } = require('../../game/GamePhase');
const { gameLogger, socketLogger, authLogger, logger } = require('../../utils/logger');
const { newIo, kill, newUser, liveTables, advanceUntil } = require('../../testUtils/tournamentDriver');
const { createFakeCloudflare } = require('../../testUtils/fakeCloudflare');

const SHIPPED = ['avatarUrl', 'casualSpectators', 'playAgain', 'assist', 'tutorial', 'tournamentVoice', 'tournamentVoiceStatus', 'cutForABuck', 'sfuVoice'];
const KINDS = {
    sfu: { client: 'web', caps: [...SHIPPED, 'sfuTables'] },
    shipped: { client: 'ios', build: '106', caps: SHIPPED },
    // an old web tab: no voice at a tournament table at all
    silent: { client: 'web', caps: ['avatarUrl', 'casualSpectators'] },
};
const OFFER = { type: 'offer', sdp: ['v=0', 'o=- 1 2 IN IP4 127.0.0.1', 's=-', 't=0 0', 'm=audio 9 UDP/TLS/RTP/SAVPF 111', 'a=mid:0', 'a=sendonly', ''].join('\r\n') };
const GRACE_MS = 38000;
const ENV_KEYS = ['VOICE_SFU', 'VOICE_SFU_TABLES', 'CF_SFU_APP_ID', 'CF_SFU_APP_SECRET', 'CF_SFU_API_BASE', 'VOICE_SFU_GRACE_MS', 'VOICE_SFU_ROOM_MAX', 'BID_CLOCK'];

let fake;
let savedEnv;
let logs;
let made = 0;
let req = 0;
let ctxs;
let capable; // every socket id that ever said sfuTables

function setEnv(env) {
    for (const k of ENV_KEYS) delete process.env[k];
    Object.assign(process.env, { BID_CLOCK: 'off' }, env);
}

beforeEach(() => {
    jest.useFakeTimers();
    mockDb.current = createMemoryDb({ users: [] });
    savedEnv = Object.fromEntries(ENV_KEYS.map((k) => [k, process.env[k]]));
    fake = createFakeCloudflare();
    cf._setFetchForTests(fake.fetch);
    setEnv(fake.env());
    sfuConfig._resetWarningsForTests();
    ctxs = [];
    capable = new Set();
    logs = [];
    for (const l of [gameLogger, socketLogger, authLogger, logger]) {
        for (const m of ['error', 'warn', 'info', 'debug']) jest.spyOn(l, m).mockImplementation((msg, meta) => logs.push({ level: m, msg, meta }));
    }
    for (const m of ['log', 'warn']) jest.spyOn(console, m).mockImplementation(() => {});
});

afterEach(() => {
    try {
        for (const ctx of ctxs) {
            const wrong = ctx.log.filter((l) => /^sfu(Roster|Member)$/.test(l.event) && l.data.gameId && !capable.has(to(l)));
            expect(wrong).toEqual([]);
            oneRoomEach(ctx);
        }
        expect(logs.filter((l) => l.level === 'error')).toEqual([]);
    } finally {
        for (const id of Array.from(gameManager.games.keys())) gameManager.abortGame(id);
        for (const id of Array.from(gameManager.tournaments.keys())) gameManager.deleteTournament(id);
        gameManager.spectatorGames.clear();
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
    }
});

// ==================== the driver ====================

const to = (l) => (typeof l.to === 'string' ? l.to.replace(/^self:/, '') : l.to);
const CARRIERS = new Set(['rejoinSuccess', 'restorePlayerState', 'spectatorJoined', 'tournamentJoined', 'mainRoomJoined', 'leftGame', 'tournamentLeft']);

/** What `s` got after `mark` that matters here, in order; positionUpdate and gameEnd from the room. */
function flow(ctx, mark, s) {
    const out = [];
    for (const l of ctx.log.slice(mark)) {
        if (l.event === 'positionUpdate' && l.members?.includes(s.id)) out.push('positionUpdate');
        if (to(l) !== s.id) continue;
        if (CARRIERS.has(l.event)) out.push(l.event);
        else if (l.event === 'sfuRoster') out.push(`${l.data.gameId ? 'table' : 'lobby'}:${l.data.status}`);
        else if (l.event === 'voiceSettings') out.push(`settings:${l.data.role}`);
        else if (/^voicePeer/.test(l.event)) out.push(l.event);
    }
    return out;
}
const without = (list, ...drop) => list.filter((x) => !drop.includes(x));
const sentTo = (ctx, mark, event, s) => ctx.log.slice(mark).filter((l) => l.event === event && (!s || to(l) === s.id)).map((l) => l.data);
const meshSince = (ctx, mark) => ctx.log.slice(mark).filter((l) => l.event === 'voicePeerList' || l.event === 'voicePeerJoined');
/** The pairs announced after `mark`, each checked to be told both ways. */
function pairs(ctx, mark) {
    const listed = [];
    const joined = [];
    for (const l of ctx.log.slice(mark)) {
        if (l.event === 'voicePeerList') for (const p of l.data.peers) listed.push([to(l), p.socketId].sort().join('|'));
        if (l.event === 'voicePeerJoined') joined.push([to(l), l.data.socketId].sort().join('|'));
    }
    expect([...listed].sort()).toEqual([...joined].sort());
    return listed.sort();
}
const pair = (a, b) => [a.id, b.id].sort().join('|');

function setKind(s, kind) {
    const k = KINDS[kind];
    s.data.client = { client: k.client, version: '1', build: k.build ?? null, caps: k.caps };
    if (kind === 'sfu') capable.add(s.id);
}

function member(ctx, name, kind = 'sfu') {
    const s = newUser(ctx.io, ctx.log, name);
    setKind(s, kind);
    voice.rememberBlockList(s, []);
    s.username = name;
    s.data.username = name;
    return s;
}

async function tournament(n, kind = 'sfu') {
    const ctx = newIo();
    ctxs.push(ctx);
    const tag = `v${++made}`;
    ctx.sockets = Array.from({ length: n }, (_, i) => member(ctx, `p${i}_${tag}`, kind));
    tournamentHandlers.createTournament(ctx.sockets[0], ctx.io);
    ctx.t = gameManager.getPlayerTournament(ctx.sockets[0].id);
    for (const s of ctx.sockets.slice(1)) await tournamentHandlers.joinTournament(s, ctx.io, { tournamentId: ctx.t.tournamentId });
    return ctx;
}

const sockOf = (ctx, sid) => ctx.io.sockets.sockets.get(sid);
const ownersOf = (ctx, game) => game.seatList().filter((s) => s.ownerSocketId).map((s) => sockOf(ctx, s.ownerSocketId));
const entrantsOf = (ctx, game) => [...game.entrants.values()].filter((e) => !e.isBot).map((e) => sockOf(ctx, e.socketId));

/** Ready, begin the next round, run until its tables wait in the draw. */
async function toDraw(ctx) {
    const next = ctx.t.phase !== 'lobby';
    for (const s of ctx.sockets) if (gameManager.getPlayerTournament(s.id) === ctx.t) tournamentHandlers.tournamentReady(s, ctx.io);
    const host = sockOf(ctx, ctx.t.createdBy);
    ctx.starting = next ? tournamentHandlers.beginNextRound(host, ctx.io) : tournamentHandlers.beginTournament(host, ctx.io);
    await advanceUntil(() => liveTables(ctx.t).length > 0 && liveTables(ctx.t).every((g) => g.stage === Phase.DRAWING), 50, 60000);
    return liveTables(ctx.t);
}

async function toBidding(ctx) {
    await advanceUntil(() => liveTables(ctx.t).every((g) => [Phase.BIDDING, Phase.PLAYING].includes(g.stage)), 100, 120000);
    await ctx.starting;
}

/** Round 1 with `n` people, seated and dealt; `prepare(tables)` runs during the draw. */
async function round(n, { kind = 'sfu', prepare = null } = {}) {
    const ctx = await tournament(n, kind);
    const tables = await toDraw(ctx);
    if (prepare) prepare(ctx, tables);
    await toBidding(ctx);
    ctx.tables = tables;
    return ctx;
}

/**
 * Round 1 with `n` people of which the first `live` tables play on (`table`:
 * the first, with its `owners`) and every other one was aborted: its people
 * (`free`) are back in the tournament lobby.
 */
async function withFree(n = 8, { live = 1, ...opts } = {}) {
    const ctx = await round(n, opts);
    const [table] = ctx.tables;
    const others = ctx.tables.slice(live);
    ctx.table = table;
    ctx.owners = ownersOf(ctx, table);
    ctx.free = [];
    for (const g of others) {
        const people = ownersOf(ctx, g);
        await gameLifecycle.abortGame(ctx.io, g, 'test');
        for (const s of people) tournamentHandlers.returnToTournament(s, ctx.io);
        ctx.free.push(...people);
    }
    return ctx;
}

const watch = (ctx, s, game = ctx.table) => tournamentHandlers.spectateTournamentGame(s, ctx.io, { gameId: game.gameId });
const watchAgain = (ctx, s, game = ctx.table) => mainRoomHandlers.joinAsSpectator(s, ctx.io, { gameId: game.gameId });
const chat = (ctx, s, message) => chatHandlers.chatMessage(s, ctx.io, { message });
const rejoin = (ctx, s, game) => reconnectHandlers.rejoinGame(s, ctx.io, { gameId: game.gameId, username: s.username });
const host = (ctx, game = ctx.table) => ctx.t.voiceTables.get(game.gameId);
const entries = (h) => [...(h?.voiceRoom.sfu?.entries.values() || [])];
const names = (h) => entries(h).map((e) => e.username).sort();
const sorted = (sockets) => sockets.map((s) => s.username).sort();
const entryOf = (h, s) => h.voiceRoom.sfu.entries.get(s.username);

function oneRoomEach(ctx) {
    const seen = new Map();
    for (const room of [ctx.t, ...ctx.t.voiceTables.values()]) {
        for (const e of entries(room)) {
            const where = room.gameId ?? 'lobby';
            if (e.socketId && seen.has(e.username)) throw new Error(`${e.username} is in ${seen.get(e.username)} and ${where}`);
            if (e.socketId) seen.set(e.username, where);
        }
    }
}

async function ask(ctx, socket, event, data = {}) {
    const requestId = `r${++req}`;
    await sfu[event](socket, ctx.io, { requestId, ...data });
    const replies = sentTo(ctx, 0, 'sfuReply', socket).filter((r) => r.requestId === requestId);
    expect(replies).toHaveLength(1);
    return replies[0];
}

/** A session with the mic pushed and announced. */
async function speak(ctx, s) {
    const r = await ask(ctx, s, 'sfuSession');
    expect(r.ok).toBe(true);
    expect((await ask(ctx, s, 'sfuPush', { sessionId: r.sessionId, offer: OFFER, mid: '0', trackName: 'mic' })).ok).toBe(true);
    await jest.advanceTimersByTimeAsync(0);
    return r;
}

/** `old`'s user on a new socket of the same browser. */
function again(ctx, old, kind = 'sfu') {
    const s = member(ctx, old.username, kind);
    ctx.sockets.push(s);
    return s;
}

function relays(ctx, a, b) {
    const mark = ctx.log.length;
    voice.voiceOffer(a, ctx.io, { targetSocketId: b.id, offer: OFFER });
    return sentTo(ctx, mark, 'voiceOffer', b).length === 1;
}

// ==================== an SFU table ====================

describe('an SFU table: the players', () => {
    test('seating: out of the lobby room, positionUpdate, the table\'s roster, voiceSettings; no mesh event; each table its own room', async () => {
        const ctx = await tournament(8);
        const mark = ctx.log.length;
        const tables = await toDraw(ctx);
        // no table voice during the draw
        expect(ctx.t.voiceTables.size).toBe(0);
        expect(sentTo(ctx, mark, 'sfuRoster').every((r) => !r.gameId)).toBe(true);
        await toBidding(ctx);
        expect(tables).toHaveLength(2);
        for (const g of tables) {
            const owners = ownersOf(ctx, g);
            expect(names(host(ctx, g))).toEqual(sorted(owners));
            for (const s of owners) {
                const got = flow(ctx, mark, s);
                expect(got.slice(0, 4)).toEqual(['lobby:out', 'positionUpdate', 'table:admitted', 'settings:player']);
                expect(gameVoice.voiceRoomOf(s.id)).toBe(`sfu:${ctx.t.tournamentId}/${g.gameId}`);
                for (const r of sentTo(ctx, mark, 'sfuRoster', s).slice(1)) expect(r.gameId).toBe(g.gameId);
            }
        }
        expect(meshSince(ctx, mark)).toEqual([]);
        expect(sentTo(ctx, mark, 'voiceSettings')[0]).toEqual({ gameId: expect.any(String), host: null, spectatorsCanTalk: true, role: 'player', canTalk: true, canChange: false });
    });

    test('a one-human table is an SFU room too (a watcher makes company)', async () => {
        const ctx = await round(1);
        expect(host(ctx, ctx.tables[0]).mode).toBe('sfu');
        expect(names(host(ctx, ctx.tables[0]))).toEqual(sorted(ctx.sockets));
    });

    test('an old web tab with no table voice does not hold the table back, and gets nothing', async () => {
        const ctx = await round(4, { prepare: (c) => setKind(c.sockets[1], 'silent') });
        const [table] = ctx.tables;
        expect(host(ctx, table).mode).toBe('sfu');
        expect(names(host(ctx, table))).toEqual(sorted(ctx.sockets.filter((s) => s !== ctx.sockets[1])));
    });

    test('a drop and a reconnect: reconnecting, then rejoinSuccess, the roster, the same session resumed; never a mesh list', async () => {
        const ctx = await round(4);
        const [table] = ctx.tables;
        const [a, b] = ctx.sockets;
        const s = await speak(ctx, a);
        let mark = ctx.log.length;
        await kill(ctx.io, a);
        expect(sentTo(ctx, mark, 'sfuMember', b).map((m) => [m.gameId, m.event, m.member.username])).toEqual([[table.gameId, 'reconnecting', a.username]]);
        const back = again(ctx, a);
        mark = ctx.log.length;
        await rejoin(ctx, back, table);
        expect(flow(ctx, mark, back).slice(0, 3)).toEqual(['rejoinSuccess', 'table:admitted', 'settings:player']);
        expect(await ask(ctx, back, 'sfuResume', { sessionId: s.sessionId, sessionToken: s.sessionToken, trackName: 'mic', mid: '0' })).toMatchObject({ ok: true });
        expect(sentTo(ctx, mark, 'sfuMember', b).map((m) => m.event)).toEqual(['resumed']);
        expect(meshSince(ctx, mark)).toEqual([]);
        // the grace that was running does nothing now
        await jest.advanceTimersByTimeAsync(GRACE_MS + 1000);
        expect(entryOf(host(ctx, table), back).sessionId).toBe(s.sessionId);
    });

    test('back during the draw: nothing until the seating, then in', async () => {
        const ctx = await tournament(4);
        const [table] = await toDraw(ctx);
        const [a] = ctx.sockets;
        await kill(ctx.io, a);
        const back = again(ctx, a);
        const mark = ctx.log.length;
        await rejoin(ctx, back, table);
        expect(flow(ctx, mark, back)).toEqual(['rejoinSuccess']);
        await toBidding(ctx);
        expect(flow(ctx, mark, back).slice(0, 4)).toEqual(['rejoinSuccess', 'positionUpdate', 'table:admitted', 'settings:player']);
    });

    test('back during the seating\'s reveal hold: nothing before positionUpdate', async () => {
        const ctx = await tournament(4);
        const [table] = await toDraw(ctx);
        const [a] = ctx.sockets;
        await kill(ctx.io, a);
        await advanceUntil(() => table.entrants === null, 10, 120000);
        const back = again(ctx, a);
        const mark = ctx.log.length;
        await rejoin(ctx, back, table);
        await toBidding(ctx);
        expect(flow(ctx, mark, back).slice(0, 4)).toEqual(['rejoinSuccess', 'positionUpdate', 'table:admitted', 'settings:player']);
    });

    test('/lazy keeps the place; a rejoin onto the bot-played seat is a watching owner; /active keeps the session', async () => {
        const ctx = await round(4);
        const [table] = ctx.tables;
        const [a, b] = ctx.sockets;
        chat(ctx, a, '/lazy');
        expect(names(host(ctx, table))).toEqual(sorted(ctx.sockets));
        // a second tab of the same person takes the seat's place: the older one is out
        const tab = again(ctx, a);
        let mark = ctx.log.length;
        await rejoin(ctx, tab, table);
        expect(flow(ctx, mark, tab).slice(0, 3)).toEqual(['rejoinSuccess', 'table:admitted', 'settings:spectator']);
        expect(flow(ctx, mark, a)).toEqual(['table:out']);
        expect(names(host(ctx, table))).toEqual(sorted(ctx.sockets.slice(0, 4)));
        const s = await speak(ctx, tab);
        mark = ctx.log.length;
        chat(ctx, tab, '/active');
        expect(flow(ctx, mark, tab).slice(0, 3)).toEqual(['restorePlayerState', 'table:admitted', 'settings:player']);
        expect(sentTo(ctx, mark, 'sfuRoster', tab)[0].self).toEqual({ sessionId: s.sessionId, trackName: 'mic', state: 'live' });
        expect(sentTo(ctx, mark, 'sfuMember', b)).toEqual([]);
        expect(meshSince(ctx, 0)).toEqual([]);
        expect(sentTo(ctx, 0, 'voicePeerLeft')).toEqual([]);
    });

    test('/leave: out, then leftGame; the others hear it left; a leaver of the tournament is out as well', async () => {
        const ctx = await round(4);
        const [table] = ctx.tables;
        const [a, b, c] = ctx.sockets;
        let mark = ctx.log.length;
        chat(ctx, b, '/leave');
        expect(without(flow(ctx, mark, b), 'mainRoomJoined')).toEqual(['table:out', 'leftGame']);
        expect(sentTo(ctx, mark, 'sfuMember', a).map((m) => [m.event, m.member.username])).toEqual([['left', b.username]]);
        mark = ctx.log.length;
        await tournamentHandlers.leaveTournament(c, ctx.io);
        expect(flow(ctx, mark, c)).toEqual(['table:out', 'tournamentLeft', 'mainRoomJoined']);
        expect(names(host(ctx, table))).toHaveLength(2);
        expect(gameVoice.voiceRoomOf(c.id)).toBeNull();
    });

    test('resigned while away: the place goes with the grace', async () => {
        const ctx = await round(4);
        const [table] = ctx.tables;
        const [a, b] = ctx.sockets;
        await speak(ctx, a);
        const pos = table.seatByOwnerSocket(a.id);
        await kill(ctx.io, a);
        await jest.advanceTimersByTimeAsync(GRACE_MS - 5000);
        expect(names(host(ctx, table))).toContain(a.username);
        const mark = ctx.log.length;
        await jest.advanceTimersByTimeAsync(6000);
        expect(names(host(ctx, table))).not.toContain(a.username);
        expect(sentTo(ctx, mark, 'sfuMember', b).map((m) => m.event)).toEqual(['left']);
        await advanceUntil(() => table.resignablePositions().includes(pos), 1000, 60000);
        seatLifecycle.resignSeat(ctx.io, table, pos);
        expect(names(host(ctx, table))).toHaveLength(3);
    });

    test('a block at the table parts the pair; two at one table share a voice context, also after the game', async () => {
        const ctx = await round(4);
        const [table] = ctx.tables;
        const [a, b] = ctx.sockets;
        let mark = ctx.log.length;
        await safety.blockUser(a, ctx.io, { username: b.username });
        expect(sentTo(ctx, mark, 'sfuMember').map((m) => [m.gameId, m.event])).toEqual([[table.gameId, 'left'], [table.gameId, 'left']]);
        expect(sentTo(ctx, mark, 'voicePeerLeft')).toEqual([]);
        mark = ctx.log.length;
        expect(relays(ctx, a, ctx.sockets[2])).toBe(false);
        const room = gameVoice.voiceRoomOf(a.id);
        const tour = `tour:${ctx.t.tournamentId}`;
        expect(sameRoom.contextOfRoom(room)).toBe(tour);
        gameManager.endGame(table.gameId, ctx.io);
        expect(gameVoice.voiceRoomOf(a.id)).toBe(room);
        expect(sameRoom.contextOfRoom(room)).toBe(tour);
        expect(sameRoom.contextOfRoom(`sfu:${ctx.t.tournamentId}`)).toBe(tour);
    });
});

/** A table of four whose first owner watches a bot play the seat, on a new socket with the mic open (`tab`). */
async function withWatchingOwner() {
    const ctx = await round(4);
    ctx.table = ctx.tables[0];
    const [a, ...rest] = ctx.sockets;
    chat(ctx, a, '/lazy');
    await kill(ctx.io, a);
    const tab = again(ctx, a);
    await rejoin(ctx, tab, ctx.table);
    expect(ctx.table.seat(ctx.table.seatByOwnerSocket(tab.id)).ownerView).toBe('watch');
    return { ctx, tab, rest, talk: await speak(ctx, tab) };
}

describe('an SFU table: an owner watching a bot play the seat', () => {
    test('drops: reconnecting, back on the same session; gone for good after the grace, and the finished table goes with the others', async () => {
        const { ctx, tab, rest, talk } = await withWatchingOwner();
        const h = host(ctx);
        let mark = ctx.log.length;
        await kill(ctx.io, tab);
        for (const s of rest) expect(sentTo(ctx, mark, 'sfuMember', s).map((m) => [m.event, m.member.username])).toEqual([['reconnecting', tab.username]]);
        const back = again(ctx, tab);
        await rejoin(ctx, back, ctx.table);
        expect(await ask(ctx, back, 'sfuResume', { sessionId: talk.sessionId, sessionToken: talk.sessionToken, trackName: 'mic', mid: '0' })).toMatchObject({ ok: true });
        await kill(ctx.io, back);
        mark = ctx.log.length;
        await jest.advanceTimersByTimeAsync(GRACE_MS + 1000);
        expect(sentTo(ctx, mark, 'sfuMember', rest[0]).map((m) => m.event)).toEqual(['left']);
        expect(names(h)).toEqual(sorted(rest));
        gameManager.endGame(ctx.table.gameId, ctx.io);
        for (const s of rest) tournamentHandlers.returnToTournament(s, ctx.io);
        expect(ctx.t.voiceTables.size).toBe(0);
    });

    test('the socket changes account: out at once, and it can hear nobody there', async () => {
        const { ctx, tab, rest } = await withWatchingOwner();
        const talk = await speak(ctx, rest[0]);
        const mark = ctx.log.length;
        await sessionIdentity.releaseIdentity(ctx.io, tab, `other${made}`);
        gameManager.registerUser(tab.id, `other${made}`);
        expect(flow(ctx, mark, tab)).toContain('table:out');
        expect(gameVoice.voiceRoomOf(tab.id)).toBeNull();
        expect(await ask(ctx, tab, 'sfuSession')).toMatchObject({ ok: false, error: { code: 'not_in_room' } });
        expect(await ask(ctx, tab, 'sfuPull', { sessionId: talk.sessionId, tracks: [{ sessionId: talk.sessionId, trackName: 'mic' }] })).toMatchObject({ ok: false });
        expect(names(host(ctx))).toEqual(sorted(rest));
    });

    test('a newer tab goes to their own bot-played seat with Watch: the tab parked in the lobby is out of that room', async () => {
        const ctx = await round(4);
        ctx.table = ctx.tables[0];
        const [a] = ctx.sockets;
        chat(ctx, a, '/lazy');
        await kill(ctx.io, a);
        const parked = again(ctx, a);
        await tournamentHandlers.joinTournament(parked, ctx.io, { tournamentId: ctx.t.tournamentId });
        expect(names(ctx.t)).toEqual([a.username]);
        const tab = again(ctx, a);
        gameManager.currentUsers = gameManager.currentUsers.filter((u) => u.socketId !== parked.id);
        sessionIdentity.confirmSupersede(ctx.io, parked, tab);
        const mark = ctx.log.length;
        watchAgain(ctx, tab);
        expect(flow(ctx, mark, tab)).toEqual(['rejoinSuccess', 'table:admitted', 'settings:spectator']);
        expect(flow(ctx, mark, parked)).toEqual(['lobby:out']);
        expect(names(ctx.t)).toEqual([]);
        expect(names(host(ctx))).toContain(a.username);
    });

    test('the table moves to the mesh: told role none (as one who comes there watching), so no mic looks live; /active is a player\'s voice again', async () => {
        const { ctx, tab, rest } = await withWatchingOwner();
        await kill(ctx.io, rest[0]);
        const old = again(ctx, rest[0], 'shipped');
        let mark = ctx.log.length;
        await rejoin(ctx, old, ctx.table);
        expect(host(ctx).mode).toBe('mesh');
        expect(flow(ctx, mark, tab)).toEqual(['table:out', 'settings:none']);
        await kill(ctx.io, tab);
        const back = again(ctx, tab);
        mark = ctx.log.length;
        await rejoin(ctx, back, ctx.table);
        expect(flow(ctx, mark, back)).toEqual(['rejoinSuccess', 'settings:none']);
        mark = ctx.log.length;
        chat(ctx, back, '/active');
        expect(flow(ctx, mark, back)).toEqual(['restorePlayerState', 'voicePeerList', 'settings:player']);
        // a client without the caps hears nothing of it, as before
        chat(ctx, old, '/lazy');
        await kill(ctx.io, old);
        const again2 = again(ctx, old, 'shipped');
        mark = ctx.log.length;
        await rejoin(ctx, again2, ctx.table);
        expect(flow(ctx, mark, again2)).toEqual(['rejoinSuccess']);
    });
});

describe('an SFU table: the watchers', () => {
    test('from the lobby: lobby out, spectatorJoined, the table\'s roster, voiceSettings; heard by all; pressed twice: the same session', async () => {
        const ctx = await withFree();
        const [w, stay] = ctx.free;
        // two rooms at once: a lobby talker and a table talker
        const lobbySession = await speak(ctx, w);
        const [o] = ctx.owners;
        await speak(ctx, o);
        expect(sentTo(ctx, 0, 'sfuMember', stay).every((m) => m.member.username !== o.username || !m.gameId)).toBe(true);
        let mark = ctx.log.length;
        watch(ctx, w);
        expect(flow(ctx, mark, w)).toEqual(['lobby:out', 'spectatorJoined', 'table:admitted', 'settings:spectator']);
        const roster = sentTo(ctx, mark, 'sfuRoster', w)[1];
        expect(roster.members.map((m) => m.username).sort()).toEqual(sorted(ctx.owners));
        expect(roster.members.find((m) => m.username === o.username).trackName).toBe('mic');
        expect(await ask(ctx, w, 'sfuResume', { sessionId: lobbySession.sessionId, sessionToken: lobbySession.sessionToken, trackName: null, mid: null }))
            .toMatchObject({ ok: false, error: { code: 'bad_token' } });
        const s = await speak(ctx, w);
        for (const p of ctx.owners) {
            expect(sentTo(ctx, mark, 'sfuMember', p).filter((m) => m.member.username === w.username).map((m) => m.event)).toEqual(['joined', 'session', 'published']);
        }
        mark = ctx.log.length;
        watch(ctx, w);
        expect(flow(ctx, mark, w)).toEqual(['spectatorJoined', 'table:admitted', 'settings:spectator']);
        expect(sentTo(ctx, mark, 'sfuRoster', w)[0].self.sessionId).toBe(s.sessionId);
        expect(sentTo(ctx, mark, 'sfuMember')).toEqual([]);
        expect(gameVoice.voiceRoomOf(w.id)).toBe(`sfu:${ctx.t.tournamentId}/${ctx.table.gameId}`);
    });

    test('no limit: eight watchers beside four players', async () => {
        const ctx = await withFree(12);
        expect(ctx.free).toHaveLength(8);
        for (const w of ctx.free) watch(ctx, w);
        expect(names(host(ctx))).toEqual(sorted(ctx.sockets));
        expect(sentTo(ctx, 0, 'voiceSettings').map((s) => s.role)).not.toContain('none');
    });

    test('a reload or a drop: reconnecting, then admitted by username', async () => {
        const ctx = await withFree();
        const [w] = ctx.free;
        watch(ctx, w);
        const s = await speak(ctx, w);
        await kill(ctx.io, w);
        expect(sfuRoom.stateOf(entryOf(host(ctx), w))).toBe('reconnecting');
        const back = again(ctx, w);
        const mark = ctx.log.length;
        watchAgain(ctx, back);
        expect(flow(ctx, mark, back)).toEqual(['spectatorJoined', 'table:admitted', 'settings:spectator']);
        expect(sentTo(ctx, mark, 'sfuRoster', back)[0].self).toMatchObject({ sessionId: s.sessionId, state: 'reconnecting' });
    });

    test('a watcher back from a reload is the tournament\'s member again: not "reconnecting", and the next round seats them', async () => {
        const ctx = await withFree();
        const [w] = ctx.free;
        watch(ctx, w);
        await kill(ctx.io, w);
        expect(ctx.t.getPlayerByUsername(w.username).connected).toBe(false);
        const back = again(ctx, w);
        const mark = ctx.log.length;
        watchAgain(ctx, back);
        expect(ctx.t.getPlayerByUsername(w.username)).toMatchObject({ socketId: back.id, connected: true });
        expect(gameManager.playerTournaments.get(back.id)).toBe(ctx.t.tournamentId);
        const told = sentTo(ctx, mark, 'tournamentPlayerJoined');
        expect(told.at(-1).players.find((p) => p.username === w.username).connected).toBe(true);
        // another tab of theirs that watches too takes nothing from this one
        const tab = again(ctx, w);
        watchAgain(ctx, tab);
        expect(ctx.t.getPlayerByUsername(w.username).socketId).toBe(back.id);
        // the slow table ends; the next round has a seat for them, still watching its score screen
        await gameLifecycle.abortGame(ctx.io, ctx.table, 'test');
        for (const s of ctx.owners) tournamentHandlers.returnToTournament(s, ctx.io);
        ctx.sockets = ctx.sockets.map((s) => (s === w ? back : s));
        const tables = await toDraw(ctx);
        expect(tables.flatMap((g) => entrantsOf(ctx, g)).map((s) => s.username)).toContain(w.username);
        await toBidding(ctx);
    });

    test('a phone\'s cut connection still open here (superseded): the watcher\'s new socket takes the membership, and the old one closing changes nothing', async () => {
        const ctx = await withFree();
        const [w] = ctx.free;
        watch(ctx, w);
        const back = again(ctx, w);
        w.data.superseded = { by: back.id };
        watchAgain(ctx, back);
        expect(ctx.t.getPlayerByUsername(w.username).socketId).toBe(back.id);
        await kill(ctx.io, w);
        expect(ctx.t.getPlayerByUsername(w.username)).toMatchObject({ socketId: back.id, connected: true });
        expect(sfuRoom.stateOf(entryOf(host(ctx), back))).toBe('live');
    });

    test('a dropped watcher back in the lobby (iPhone): the table\'s place goes at once', async () => {
        const ctx = await withFree();
        const [w] = ctx.free;
        watch(ctx, w);
        await speak(ctx, w);
        await kill(ctx.io, w);
        const back = again(ctx, w);
        const mark = ctx.log.length;
        await tournamentHandlers.joinTournament(back, ctx.io, { tournamentId: ctx.t.tournamentId });
        expect(flow(ctx, mark, back)).toEqual(['tournamentJoined', 'lobby:admitted']);
        expect(names(host(ctx))).toEqual(sorted(ctx.owners));
        expect(names(ctx.t)).toContain(w.username);
    });

    test('refused: an outsider, a former member, a member of another tournament, a player\'s own second tab, a client without the cap', async () => {
        const ctx = await withFree();
        const [former, shipped] = ctx.free;
        const outsider = member(ctx, `out${made}`);
        const guest = member(ctx, `guest${made}`);
        tournamentHandlers.createTournament(guest, ctx.io);
        await tournamentHandlers.leaveTournament(former, ctx.io);
        setKind(shipped, 'shipped');
        const mark = ctx.log.length;
        for (const s of [outsider, former, guest, shipped]) {
            const m = ctx.log.length;
            watch(ctx, s);
            expect(without(flow(ctx, m, s), 'lobby:out')).toEqual(['spectatorJoined']);
            expect(gameVoice.voiceRoomOf(s.id)).toBeNull();
        }
        // a player's other tab, a pure spectator of its own table
        const tab = again(ctx, ctx.owners[0]);
        gameManager.addSpectator(ctx.io, ctx.table, tab.id, tab.username, null);
        expect(gameVoice.admitVoiceSpectator(ctx.io, ctx.table, tab.id)).toBe(false);
        // a seated socket
        expect(gameVoice.admitVoiceSpectator(ctx.io, ctx.table, ctx.owners[0].id)).toBe(false);
        expect(names(host(ctx))).toEqual(sorted(ctx.owners));
        expect(sentTo(ctx, mark, 'voiceSettings')).toEqual([]);
    });

    test('watching the draw: nothing until the seating, then admitted after the players', async () => {
        const ctx = await tournament(5);
        const [w] = ctx.sockets.slice(4);
        // away as the round begins, so without a seat; back while the tables draw
        await kill(ctx.io, w);
        expect(ctx.t.players.size).toBe(4);
        ctx.t.addPlayer('sitting-out', w.username, null);
        ctx.t.markPlayerDisconnected('sitting-out');
        const [table] = await toDraw(ctx);
        const back = again(ctx, w);
        await tournamentHandlers.joinTournament(back, ctx.io, { tournamentId: ctx.t.tournamentId });
        const mark = ctx.log.length;
        watch(ctx, back, table);
        expect(flow(ctx, mark, back)).toEqual(['lobby:out', 'spectatorJoined']);
        await toBidding(ctx);
        expect(flow(ctx, mark, back)).toEqual(['lobby:out', 'spectatorJoined', 'positionUpdate', 'table:admitted', 'settings:spectator']);
        expect(names(host(ctx, table))).toHaveLength(5);
    });

    test('stops watching: the lobby, /leave and the main room are all out', async () => {
        const ctx = await withFree();
        const [a, b, c] = ctx.free;
        for (const s of [a, b, c]) watch(ctx, s);
        let mark = ctx.log.length;
        tournamentHandlers.returnToTournament(a, ctx.io);
        expect(flow(ctx, mark, a)).toEqual(['table:out', 'tournamentJoined', 'lobby:admitted']);
        mark = ctx.log.length;
        chat(ctx, b, '/leave');
        expect(flow(ctx, mark, b)[0]).toBe('table:out');
        mark = ctx.log.length;
        mainRoomHandlers.joinMainRoom(c, ctx.io);
        expect(flow(ctx, mark, c)).toEqual(['table:out', 'mainRoomJoined']);
        expect(names(host(ctx))).toEqual(sorted(ctx.owners));
    });

    test('watches another table: out of the first before the second\'s state; a failed Watch keeps the first', async () => {
        const ctx = await withFree(12, { live: 2 });
        const [w] = ctx.free;
        const other = ctx.tables[1];
        const before = host(ctx);
        watch(ctx, w);
        let mark = ctx.log.length;
        watchAgain(ctx, w, { gameId: 'nope' });
        expect(flow(ctx, mark, w)).toEqual([]);
        expect(names(before)).toContain(w.username);
        mark = ctx.log.length;
        watch(ctx, w, other);
        expect(flow(ctx, mark, w)).toEqual(['table:out', 'spectatorJoined', 'table:admitted', 'settings:spectator']);
        expect(sentTo(ctx, mark, 'sfuRoster', w).map((r) => r.gameId)).toEqual([ctx.table.gameId, other.gameId]);
        expect(names(before)).toEqual(sorted(ctx.owners));
    });

    test('a watcher takes a seat back (/active on their own bot-played seat): the same place and session', async () => {
        const ctx = await round(4);
        const [table] = ctx.tables;
        const [a, b] = ctx.sockets;
        chat(ctx, a, '/lazy');
        const pos = table.seatByOwnerSocket(a.id);
        await kill(ctx.io, a);
        // back in the tournament lobby, then Watch: a pure spectator of the own table
        const back = again(ctx, a);
        await tournamentHandlers.joinTournament(back, ctx.io, { tournamentId: ctx.t.tournamentId });
        watch(ctx, back, table);
        expect(table.isSpectator(back.id)).toBe(true);
        const s = await speak(ctx, back);
        const mark = ctx.log.length;
        chat(ctx, back, '/active');
        expect(table.seat(pos).controller).toBe('human');
        expect(flow(ctx, mark, back)).toEqual(['restorePlayerState', 'table:admitted', 'settings:player']);
        expect(sentTo(ctx, mark, 'sfuRoster', back)[0].self.sessionId).toBe(s.sessionId);
        expect(sentTo(ctx, mark, 'sfuMember', b)).toEqual([]);
        expect(table.voiceSpectators.size).toBe(0);
    });

    test('leaves the tournament from another tab while watching: out, and no seat change puts them back', async () => {
        const ctx = await withFree();
        const [w] = ctx.free;
        watch(ctx, w);
        const tab = again(ctx, w);
        gameManager.reattachTournamentPlayer(tab.id, w.username, ctx.t.tournamentId);
        const mark = ctx.log.length;
        await tournamentHandlers.leaveTournament(tab, ctx.io);
        expect(flow(ctx, mark, w)).toEqual(['table:out']);
        chat(ctx, ctx.owners[0], '/leave');
        // even a row left behind is no way in
        ctx.table.voiceSpectators.set(w.id, { username: w.username, order: 99 });
        gameVoice.refreshVoice(ctx.io, ctx.table);
        expect(names(host(ctx))).toEqual(sorted(ctx.owners.slice(1)));
        expect(ctx.table.voiceSpectators.size).toBe(0);
    });

    test('a seat whose owner is no longer a member of the tournament gives no place', async () => {
        const ctx = await withFree();
        const [a] = ctx.owners;
        ctx.t.players.delete(a.id);
        gameVoice.refreshVoice(ctx.io, ctx.table);
        expect(names(host(ctx))).toEqual(sorted(ctx.owners.slice(1)));
    });

    test('a socket with a membership elsewhere is not admitted (set by hand: the lobby itself refuses a member)', async () => {
        const ctx = await withFree();
        const tab = again(ctx, ctx.free[0]);
        gameManager.addSpectator(ctx.io, ctx.table, tab.id, tab.username, null);
        gameManager.playerLobbies.set(tab.id, 'elsewhere');
        expect(gameVoice.admitVoiceSpectator(ctx.io, ctx.table, tab.id)).toBe(false);
        gameManager.playerLobbies.delete(tab.id);
        expect(gameVoice.admitVoiceSpectator(ctx.io, ctx.table, tab.id)).toBe(true);
    });

    test('away from one table\'s voice, then back at their own seat at another: one room', async () => {
        const ctx = await withFree(12, { live: 2 });
        const mine = ctx.tables[1];
        const [p] = ownersOf(ctx, mine);
        chat(ctx, p, '/lazy');
        await kill(ctx.io, p);
        const tab = again(ctx, p);
        await tournamentHandlers.joinTournament(tab, ctx.io, { tournamentId: ctx.t.tournamentId });
        watch(ctx, tab);
        await speak(ctx, tab);
        await kill(ctx.io, tab);
        expect(sfuRoom.stateOf(entryOf(host(ctx), tab))).toBe('reconnecting');
        const back = again(ctx, p);
        await rejoin(ctx, back, mine);
        expect(names(host(ctx, mine))).toContain(p.username);
        expect(names(host(ctx))).toEqual(sorted(ctx.owners));
    });

    test('a second tab signs in: the watching tab is out', async () => {
        const ctx = await withFree();
        const [w] = ctx.free;
        watch(ctx, w);
        const tab = again(ctx, w);
        const mark = ctx.log.length;
        gameManager.currentUsers = gameManager.currentUsers.filter((u) => u.socketId !== w.id);
        expect(sessionIdentity.confirmSupersede(ctx.io, w, tab)).toBe('superseded');
        expect(flow(ctx, mark, w)).toEqual(['table:out']);
        watchAgain(ctx, tab);
        expect(entryOf(host(ctx), tab).socketId).toBe(tab.id);
    });

    test('a tab parked in the tournament lobby is out of its room once a newer tab watches', async () => {
        const ctx = await withFree();
        const [w] = ctx.free;
        await speak(ctx, w);
        const tab = again(ctx, w);
        gameManager.currentUsers = gameManager.currentUsers.filter((u) => u.socketId !== w.id);
        sessionIdentity.confirmSupersede(ctx.io, w, tab);
        expect(names(ctx.t)).toContain(w.username);
        const mark = ctx.log.length;
        watchAgain(ctx, tab);
        expect(flow(ctx, mark, w)).toEqual(['lobby:out']);
        expect(flow(ctx, mark, tab)).toEqual(['spectatorJoined', 'table:admitted', 'settings:spectator']);
        expect(names(ctx.t)).not.toContain(w.username);
    });

    test('back in the lobby on another tab (joinTournament): out of the table before the new tab\'s tournamentJoined', async () => {
        const ctx = await withFree();
        const [w] = ctx.free;
        watch(ctx, w);
        const tab = again(ctx, w);
        const mark = ctx.log.length;
        await tournamentHandlers.joinTournament(tab, ctx.io, { tournamentId: ctx.t.tournamentId });
        const both = ctx.log.slice(mark).filter((l) => (to(l) === w.id || to(l) === tab.id) && ['sfuRoster', 'tournamentJoined'].includes(l.event))
            .map((l) => (l.event === 'sfuRoster' ? `${l.data.gameId ? 'table' : 'lobby'}:${l.data.status}` : l.event));
        expect(both).toEqual(['table:out', 'tournamentJoined', 'lobby:admitted']);
    });

    test('a tab parked at its seat while its user is in the lobby on a newer one: no seat change puts it back', async () => {
        const ctx = await round(4);
        ctx.table = ctx.tables[0];
        const [a, b, ...rest] = ctx.sockets;
        const tab = again(ctx, a);
        gameManager.currentUsers = gameManager.currentUsers.filter((u) => u.socketId !== a.id);
        sessionIdentity.confirmSupersede(ctx.io, a, tab);
        await tournamentHandlers.joinTournament(tab, ctx.io, { tournamentId: ctx.t.tournamentId });
        expect(names(ctx.t)).toEqual([a.username]);
        await kill(ctx.io, b);
        expect(names(host(ctx))).toEqual(sorted(rest));
        // back at the seat on the newer tab: the table again, out of the lobby first
        const mark = ctx.log.length;
        await rejoin(ctx, tab, ctx.table);
        expect(flow(ctx, mark, tab).slice(0, 4)).toEqual(['lobby:out', 'rejoinSuccess', 'table:admitted', 'settings:player']);
        expect(names(ctx.t)).toEqual([]);
        expect(names(host(ctx))).toEqual(sorted([a, ...rest]));
    });

    test('the tournament is gone from memory (handed off): a request against its table is refused, nobody is told', async () => {
        const ctx = await withFree();
        const [o] = ctx.owners;
        const mark = ctx.log.length;
        gameManager.deleteTournament(ctx.t.tournamentId);
        expect(tableVoice.hostOf(o.id)).not.toBeNull();
        expect(await ask(ctx, o, 'sfuSession')).toMatchObject({ ok: false, error: { code: 'not_in_room' } });
        expect(sentTo(ctx, mark, 'sfuRoster')).toEqual([]);
    });

    test('the tournament is cancelled: everyone out, nothing kept', async () => {
        const ctx = await withFree();
        const [w] = ctx.free;
        watch(ctx, w);
        await speak(ctx, w);
        const mark = ctx.log.length;
        await tournamentHandlers.cancelTournament(sockOf(ctx, ctx.t.createdBy), ctx.io);
        for (const s of [...ctx.owners, w]) expect(flow(ctx, mark, s)[0]).toBe('table:out');
        expect(sentTo(ctx, mark, 'sfuMember')).toEqual([]);
        expect(ctx.t.voiceTables.size).toBe(0);
        expect(tableVoice.hostOf(w.id)).toBeNull();
        await jest.advanceTimersByTimeAsync(0);
        expect(gameVoice.voiceRoomOf(w.id)).toBeNull();
    });
});

// ==================== the score screen ====================

describe('the score screen', () => {
    test('a game played to its end: the room goes on, pulls work, each leaves by the lobby, the last one closes it', async () => {
        const ctx = await withFree();
        const [w] = ctx.free;
        watch(ctx, w);
        const [a, b] = ctx.owners;
        const h = host(ctx);
        const talk = await speak(ctx, a);
        for (const s of ctx.owners) chat(ctx, s, '/lazy');
        await advanceUntil(() => ctx.table.isTerminal(), 5000, 4000000);
        expect(gameManager.games.has(ctx.table.gameId)).toBe(false);
        expect(h).toMatchObject({ over: true, game: null });
        expect(names(h)).toEqual(sorted([...ctx.owners, w]));
        expect(gameVoice.voiceRoomOf(w.id)).toBe(`sfu:${ctx.t.tournamentId}/${ctx.table.gameId}`);
        const sw = await ask(ctx, w, 'sfuSession');
        expect((await ask(ctx, w, 'sfuPull', { sessionId: sw.sessionId, tracks: [{ sessionId: talk.sessionId, trackName: 'mic' }] })).tracks[0]).toMatchObject({ errorCode: null });

        const mark = ctx.log.length;
        tournamentHandlers.returnToTournament(a, ctx.io);
        expect(flow(ctx, mark, a)).toEqual(['table:out', 'tournamentJoined', 'lobby:admitted']);
        expect(sentTo(ctx, mark, 'sfuMember', b).map((m) => [m.gameId, m.event])).toEqual([[ctx.table.gameId, 'left']]);
        await tournamentHandlers.leaveTournament(b, ctx.io);
        expect(names(h)).toHaveLength(3);
        for (const s of [w, ...ctx.owners.slice(2)]) tournamentHandlers.returnToTournament(s, ctx.io);
        expect(ctx.t.voiceTables.size).toBe(0);
        expect(sentTo(ctx, 0, 'voicePeerLeft')).toEqual([]);
    });

    test('a drop keeps its place for the grace; back in the lobby it goes at once; the host goes with the last', async () => {
        const ctx = await round(2);
        const [table] = ctx.tables;
        const [a, b] = ctx.sockets;
        await speak(ctx, a);
        await speak(ctx, b);
        gameManager.endGame(table.gameId, ctx.io);
        const h = host(ctx, table);
        await kill(ctx.io, a);
        expect(sfuRoom.stateOf(entryOf(h, a))).toBe('reconnecting');
        const back = again(ctx, a);
        await tournamentHandlers.joinTournament(back, ctx.io, { tournamentId: ctx.t.tournamentId });
        expect(names(h)).toEqual([b.username]);
        await kill(ctx.io, b);
        expect(host(ctx, table)).toBe(h);
        await jest.advanceTimersByTimeAsync(GRACE_MS + 1000);
        expect(ctx.t.voiceTables.size).toBe(0);
    });

    test('a parked tab on it is out; someone away in it who watches the next table is in one room only', async () => {
        const ctx = await round(8);
        const [one, two] = ctx.tables;
        const [a, b] = ownersOf(ctx, one);
        await speak(ctx, a);
        await speak(ctx, b);
        gameManager.endGame(one.gameId, ctx.io);
        const h = host(ctx, one);
        const tab = again(ctx, a);
        let mark = ctx.log.length;
        gameManager.currentUsers = gameManager.currentUsers.filter((u) => u.socketId !== a.id);
        expect(sessionIdentity.confirmSupersede(ctx.io, a, tab)).toBe('superseded');
        expect(flow(ctx, mark, a)).toEqual(['table:out']);
        await kill(ctx.io, b);
        const back = again(ctx, b);
        mark = ctx.log.length;
        watchAgain(ctx, back, two);
        expect(flow(ctx, mark, back)).toEqual(['spectatorJoined', 'table:admitted', 'settings:spectator']);
        expect(names(h)).not.toContain(b.username);
        expect(names(host(ctx, two))).toContain(b.username);
        // straight from the score screen to the other table
        const c = sockOf(ctx, [...h.voiceRoom.members.keys()][0]);
        mark = ctx.log.length;
        watch(ctx, c, two);
        expect(flow(ctx, mark, c)).toEqual(['table:out', 'spectatorJoined', 'table:admitted', 'settings:spectator']);
    });

    test('the next round seats someone still on it: out, then the new table', async () => {
        const ctx = await round(4);
        const [one] = ctx.tables;
        const [a] = ctx.sockets;
        await gameLifecycle.abortGame(ctx.io, one, 'test');
        expect(ctx.t.phase).toBe('between_rounds');
        for (const s of ctx.sockets.slice(1)) tournamentHandlers.returnToTournament(s, ctx.io);
        const mark = ctx.log.length;
        const [two] = await toDraw(ctx);
        expect(flow(ctx, mark, a)).toEqual(['table:out']);
        expect([...ctx.t.voiceTables.keys()]).toEqual([]);
        await toBidding(ctx);
        expect(names(host(ctx, two))).toEqual(sorted(ctx.sockets));
        expect(flow(ctx, mark, a).slice(0, 4)).toEqual(['table:out', 'positionUpdate', 'table:admitted', 'settings:player']);
    });

    test('the results window ends, or everyone disconnects: no room is left', async () => {
        const ctx = await round(2);
        const [table] = ctx.tables;
        gameManager.endGame(table.gameId, ctx.io);
        tournamentHandlers.scheduleTournamentCleanup(ctx.io, ctx.t.tournamentId, 1000);
        const mark = ctx.log.length;
        await jest.advanceTimersByTimeAsync(2000);
        expect(flow(ctx, mark, ctx.sockets[0])).toEqual(['table:out']);
        expect(ctx.t.voiceTables.size).toBe(0);
        expect(tableVoice.hostOf(ctx.sockets[0].id)).toBeNull();

        const gone = await round(2);
        await speak(gone, gone.sockets[0]);
        await gameLifecycle.abortGame(gone.io, gone.tables[0], 'test');
        for (const s of gone.sockets) await kill(gone.io, s);
        expect(gameManager.tournaments.has(gone.t.tournamentId)).toBe(false);
        expect(gone.t.voiceTables.size).toBe(0);
    });
});

// ==================== the mesh ====================

const shippedAt = (i) => ({ prepare: (ctx, tables) => setKind(entrantsOf(ctx, tables[0])[i], 'shipped') });

describe('a mesh table', () => {
    test('a shipped player there: each pair once after positionUpdate, no voiceSettings, no roster; an outsider or a shipped member watching changes nothing', async () => {
        const ctx = await withFree(8, shippedAt(0));
        expect(host(ctx).mode).toBe('mesh');
        const at = ctx.log.findIndex((l) => l.event === 'positionUpdate' && l.to === ctx.table.roomName);
        const mine = new Set(ctx.owners.map((s) => s.id));
        const table = { log: ctx.log.slice(at).filter((l) => mine.has(to(l))) };
        expect(pairs(table, 0)).toHaveLength(6);
        expect(sentTo(ctx, at, 'sfuRoster').some((r) => r.gameId === ctx.table.gameId)).toBe(false);
        const mark = ctx.log.length;
        watch(ctx, member(ctx, `out${made}`));
        setKind(ctx.free[0], 'shipped');
        watch(ctx, ctx.free[0]);
        expect(meshSince(ctx, mark)).toEqual([]);
        // a drop and a reconnect there are as before too
        const [a, ...rest] = ctx.owners;
        await kill(ctx.io, a);
        const back = again(ctx, a, 'shipped');
        const m2 = ctx.log.length;
        await rejoin(ctx, back, ctx.table);
        expect(flow(ctx, m2, back)).toEqual(['rejoinSuccess', 'voicePeerList']);
        expect(pairs(ctx, m2)).toEqual(rest.map((s) => pair(s, back)).sort());
        expect(sentTo(ctx, at, 'voiceSettings').filter((s) => s.gameId === ctx.table.gameId)).toEqual([]);
    });

    test('a member watches: the players get voiceSettings before they hear of the peer; offers relay both ways; a player without table voice is left out', async () => {
        const ctx = await withFree(8, { prepare: (c, tables) => { const e = entrantsOf(c, tables[0]); setKind(e[0], 'shipped'); setKind(e[1], 'silent'); } });
        const [w, w2] = ctx.free;
        const silent = ctx.owners.find((s) => s.data.client.caps === KINDS.silent.caps);
        const players = ctx.owners.filter((s) => s !== silent);
        const mark = ctx.log.length;
        watch(ctx, w);
        expect(flow(ctx, mark, w)).toEqual(['lobby:out', 'spectatorJoined', 'settings:spectator', 'voicePeerList']);
        for (const p of players) {
            expect(flow(ctx, mark, p)).toEqual(['settings:player', 'voicePeerJoined']);
            expect(relays(ctx, w, p)).toBe(true);
            expect(relays(ctx, p, w)).toBe(true);
        }
        expect(flow(ctx, mark, silent)).toEqual([]);
        expect(gameVoice.voiceRoomOf(w.id)).toBe(`game:${ctx.table.gameId}`);
        let m = ctx.log.length;
        watch(ctx, w2);
        expect(sentTo(ctx, m, 'voicePeerList', w2)[0].peers.map((p) => p.socketId).sort()).toEqual([...players, w].map((s) => s.id).sort());
        // a player back at the seat is listed the watchers too
        const p = players.find((s) => s.data.client.caps === KINDS.sfu.caps);
        await kill(ctx.io, p);
        const back = again(ctx, p);
        m = ctx.log.length;
        await rejoin(ctx, back, ctx.table);
        expect(pairs(ctx, m)).toEqual([...players.filter((s) => s !== p), w, w2].map((s) => pair(s, back)).sort());
        // ... and one without table voice nobody
        await kill(ctx.io, silent);
        const quiet = again(ctx, silent, 'silent');
        m = ctx.log.length;
        await rejoin(ctx, quiet, ctx.table);
        expect(meshSince(ctx, m)).toEqual([]);
        // the watcher goes: its calls end, both rows stay consistent
        m = ctx.log.length;
        tournamentHandlers.returnToTournament(w, ctx.io);
        expect(sentTo(ctx, m, 'voicePeerLeft', w2)).toEqual([{ socketId: w.id }]);
        expect(relays(ctx, w, back)).toBe(false);
    });

    test('setSpectatorsCanTalk is answered only where voiceSettings were sent', async () => {
        const ctx = await withFree(8, shippedAt(0));
        const [p] = ctx.owners;
        let mark = ctx.log.length;
        voice.setSpectatorsCanTalk(p, ctx.io, { spectatorsCanTalk: false });
        expect(ctx.log.slice(mark)).toEqual([]);
        watch(ctx, ctx.free[0]);
        mark = ctx.log.length;
        voice.setSpectatorsCanTalk(p, ctx.io, { spectatorsCanTalk: false });
        expect(sentTo(ctx, mark, 'voiceSettings', p)).toEqual([expect.objectContaining({ spectatorsCanTalk: true, role: 'player', canChange: false })]);
    });

    test('a watching player takes the seat back: the calls end both ways, then one new list', async () => {
        const ctx = await round(4, shippedAt(0));
        const [table] = ctx.tables;
        const a = ownersOf(ctx, table).find((s) => s.data.client.caps === KINDS.sfu.caps);
        chat(ctx, a, '/lazy');
        await kill(ctx.io, a);
        const back = again(ctx, a);
        await tournamentHandlers.joinTournament(back, ctx.io, { tournamentId: ctx.t.tournamentId });
        watch(ctx, back, table);
        expect(table.voiceSpectators.has(back.id)).toBe(true);
        const mark = ctx.log.length;
        chat(ctx, back, '/active');
        expect(flow(ctx, mark, back)).toEqual(['voicePeerLeft', 'voicePeerLeft', 'voicePeerLeft', 'restorePlayerState', 'voicePeerList', 'settings:player']);
        expect(pairs(ctx, mark)).toHaveLength(3);
    });

    test.each([
        ['VOICE_SFU=off', 'mesh', { VOICE_SFU: 'off' }],
        ['VOICE_SFU_TABLES=off', 'sfu', { VOICE_SFU_TABLES: 'off' }],
        ['no Cloudflare app', 'mesh', { CF_SFU_APP_ID: '' }],
    ])('%s: tables of new clients are a mesh with watchers; the lobby room is %s', async (_, lobby, env) => {
        setEnv(fake.env(env));
        const ctx = await withFree();
        expect(ctx.t.voiceRoom.mode).toBe(lobby);
        expect(host(ctx).mode).toBe('mesh');
        const mark = ctx.log.length;
        watch(ctx, ctx.free[0]);
        expect(pairs(ctx, mark)).toHaveLength(4);
        expect(sentTo(ctx, 0, 'sfuRoster').some((r) => r.gameId)).toBe(false);
        const h = host(ctx);
        gameManager.endGame(ctx.table.gameId, ctx.io);
        expect(h.over).toBe(true);
        expect(ctx.t.voiceTables.size).toBe(0);
    });

    test('VOICE_SFU_TABLES: on unless off, and only with the SFU on', () => {
        expect(sfuConfig.tablesEnabled(fake.env())).toBe(true);
        expect(sfuConfig.tablesEnabled(fake.env({ VOICE_SFU_TABLES: 'on' }))).toBe(true);
        expect(sfuConfig.tablesEnabled(fake.env({ VOICE_SFU_TABLES: ' OFF ' }))).toBe(false);
        expect(sfuConfig.sfuEnabled(fake.env({ VOICE_SFU_TABLES: 'off' }))).toBe(true);
        expect(sfuConfig.tablesEnabled({ VOICE_SFU: 'off' })).toBe(false);
    });
});

// ==================== the switch ====================

test('a shipped player comes to an SFU table: one out each, each pair once, watchers up to 8 people, never back', async () => {
    const ctx = await withFree(12);
    const watchers = ctx.free.slice(0, 5);
    for (const w of watchers) watch(ctx, w);
    const [a, ...rest] = ctx.owners;
    await speak(ctx, rest[0]);
    await kill(ctx.io, a);
    const back = again(ctx, a, 'shipped');
    const mark = ctx.log.length;
    await rejoin(ctx, back, ctx.table);
    const kept = watchers.slice(0, 4);
    const ninth = watchers[4];
    for (const s of [...rest, ...watchers]) expect(sentTo(ctx, mark, 'sfuRoster', s).map((r) => r.status)).toEqual(['out']);
    expect(flow(ctx, mark, back)[0]).toBe('rejoinSuccess');
    const all = [back, ...rest, ...kept];
    const expected = [];
    for (let i = 0; i < all.length; i++) for (let j = 0; j < i; j++) expected.push(pair(all[i], all[j]));
    expect(pairs(ctx, mark)).toEqual(expected.sort());
    expect(sentTo(ctx, mark, 'voiceSettings', ninth).map((s) => s.role)).toEqual(['none']);
    for (const s of [...rest, ...kept]) expect(flow(ctx, mark, s)[0]).toBe('table:out');
    expect(host(ctx).mode).toBe('mesh');
    expect(sfuRoom.memberOf(rest[0].id)).toBeNull();
    // the shipped player goes for good: the table stays a mesh
    chat(ctx, back, '/leave');
    gameVoice.refreshVoice(ctx.io, ctx.table);
    expect(host(ctx).mode).toBe('mesh');
    expect(sentTo(ctx, mark, 'sfuRoster').every((r) => r.status === 'out' || !r.gameId)).toBe(true);
    // a place is free for the ninth now
    const m2 = ctx.log.length;
    watch(ctx, ninth);
    expect(sentTo(ctx, m2, 'voiceSettings', ninth)[0].role).toBe('spectator');
});

// ==================== an error in it ====================

test('an error in a table\'s voice never stops the game: the hand is dealt, a drop gets its grace, the game retires', async () => {
    const sync = sfuRoom.sync;
    const spy = jest.spyOn(sfuRoom, 'sync').mockImplementation((io, t, opts) => {
        if (t.kind === 'table') throw new Error('scripted');
        return sync(io, t, opts);
    });
    const release = jest.spyOn(sfuRoom, 'releaseOver').mockImplementation(() => { throw new Error('scripted'); });
    const ctx = await round(4);
    const [table] = ctx.tables;
    expect(table.stage).toBe(Phase.BIDDING);
    const [a] = ctx.sockets;
    const pos = table.seatByOwnerSocket(a.id);
    await kill(ctx.io, a);
    expect(table.seat(pos).presence).toBe('grace');
    expect(gameManager.getUserBySocketId(a.id)).toBeFalsy();
    gameManager.endGame(table.gameId, ctx.io);
    expect(gameManager.games.has(table.gameId)).toBe(false);
    const errors = logs.filter((l) => l.level === 'error');
    expect(new Set(errors.map((l) => l.msg))).toEqual(new Set(['Voice: a tournament table\'s voice failed']));
    expect(errors.map((l) => l.meta.step)).toEqual(expect.arrayContaining(['refresh', 'gameOver']));
    logs = logs.filter((l) => l.level !== 'error');
    spy.mockRestore();
    release.mockRestore();
});
