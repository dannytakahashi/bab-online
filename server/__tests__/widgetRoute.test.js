/**
 * POST /api/widget/games (server/routes/widget.js) over real HTTP, mounted
 * with the request logger and compression as server/index.js mounts them:
 * the exact shape of contract/widget/games-v1.json from real lobbies, games
 * and tournaments, who is let in, that a read never writes the account,
 * malformed bodies, the limits, and the widget's push address.
 */

'use strict';

const crypto = require('crypto');
const express = require('express');
const http = require('http');
const Transport = require('winston-transport');
const { createMemoryDb } = require('../testUtils/memoryDb');

const mockDb = { current: null };
jest.mock('../database', () => ({
    getUsersCollection: () => mockDb.current?.users,
    getGameRecordsCollection: () => mockDb.current?.gameRecords,
    getReportsCollection: () => mockDb.current?.reports,
    getWidgetDevicesCollection: () => mockDb.current?.widgetDevices,
    whenReady: () => Promise.resolve(true),
}));

const FIXTURE = require('../../contract/widget/games-v1.json');
const gameManager = require('../game/GameManager');
const mainRoomHandlers = require('../socket/mainRoomHandlers');
const lobbyHandlers = require('../socket/lobbyHandlers');
const lobbyPrivacy = require('../socket/lobbyPrivacy');
const clientInfo = require('../socket/clientInfo');
const rateLimiter = require('../socket/rateLimiter');
const requestLogger = require('../middleware/requestLogger');
const { createCompression } = require('../middleware/compression');
const { createWidgetRouter } = require('../routes/widget');
const widgetList = require('../game/widgetList');
const widgetDevices = require('../push/widgetDevices');
const widgetPush = require('../push/widgetPush');
const { eraseAccount } = require('../admin/accountDelete');
const { hashToken, SESSION_TTL_MS, REVOKE_ALL_SESSIONS } = require('../utils/sessionTokens');
const { makeIo, makeSocket } = require('../testUtils/gameDriver');
const { startLobbyGame, toBidding } = require('../testUtils/playAgainDriver');
const { logger } = require('../utils/logger');

const HOME = '203.0.113.7';
const DAY = 24 * 60 * 60 * 1000;
const hex = (c) => c.repeat(64);

// Every log line, to check that no token is ever in one
const lines = [];
class Capture extends Transport {
    log(info, cb) { lines.push(JSON.stringify(info)); cb(); }
}
const capture = new Capture({ level: 'debug' });
let levels;
beforeAll(() => {
    levels = [logger, ...logger.transports].map((t) => [t, t.level]);
    for (const [t, l] of levels.slice(1)) t.level = l || 'error';
    for (const t of logger.transports) t.silent = true;
    logger.level = 'debug';
    logger.add(capture);
});
afterAll(() => {
    logger.remove(capture);
    for (const t of logger.transports) t.silent = false;
    for (const [t, l] of levels) t.level = l;
});

let server;
let base;
let clock;
let token;

/** An account with one live session. @returns {Promise<string>} its token */
async function account(username, fields = {}) {
    const t = crypto.randomUUID();
    await mockDb.current.users.insertOne({
        username, sessionTokens: [{ hash: hashToken(t), createdAt: new Date(clock), lastUsedAt: new Date(clock) }], ...fields
    });
    return t;
}

/** One request; `body` as is when a string. */
async function ask(body, { auth = `Bearer ${token}`, ip = HOME, headers = {} } = {}) {
    const res = await fetch(`${base}/api/widget/games`, {
        method: 'POST',
        headers: {
            'content-type': 'application/json',
            ...(auth && { authorization: auth }),
            ...(ip && { 'x-real-ip': ip, 'x-forwarded-for': ip }),
            ...headers
        },
        body: typeof body === 'string' ? body : JSON.stringify(body)
    });
    expect(res.headers.get('cache-control')).toBe('no-store');
    expect(res.headers.get('content-type')).toMatch(/^application\/json/);
    return { status: res.status, body: await res.json(), retryAfter: res.headers.get('retry-after') };
}

const BAD = { status: 400, body: { error: 'badRequest' }, retryAfter: null };
const OUT = { status: 401, body: { error: 'signedOut' }, retryAfter: null };

beforeEach(async () => {
    for (const m of ['log', 'warn']) jest.spyOn(console, m).mockImplementation(() => {});
    lines.length = 0;
    mockDb.current = createMemoryDb();
    rateLimiter._resetBuckets();
    clock = Date.now();
    token = await account('Zach');
    const app = express();
    app.use(requestLogger);
    app.use(createCompression());
    app.use(createWidgetRouter({ getUsersCollection: () => mockDb.current?.users, now: () => clock }));
    server = http.createServer(app);
    await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
    base = `http://127.0.0.1:${server.address().port}`;
});

afterEach(async () => {
    await new Promise((resolve) => { server.close(resolve); server.closeAllConnections(); });
    gameManager._resetForTests();
    jest.useRealTimers();
    jest.restoreAllMocks();
    delete process.env.AMBIENT_CHAT_USERS;
    for (const line of lines) {
        expect(line).not.toContain(token);
        expect(line).not.toMatch(/bearer/i);
    }
});

// ------------------------------------------------------------ the lists

/** Real handlers under fake timers; the lists outlive the switch back to real ones. */
function world() {
    jest.useFakeTimers();
    const log = [];
    const io = makeIo(log);
    let n = 0;
    return {
        io,
        user(name, caps = []) {
            const s = makeSocket(`w-${name}-${++n}`, log, io);
            gameManager.registerUser(s.id, name);
            clientInfo.handle(s, io, { client: 'web', version: '1', caps });
            mainRoomHandlers.joinMainRoom(s, io);
            return s;
        },
        lobby(host, data = {}) {
            mainRoomHandlers.createLobby(host, io, data);
            return gameManager.getPlayerLobby(host.id);
        },
        join: (s, lobby) => mainRoomHandlers.joinLobby(s, io, { lobbyId: lobby.id }),
        async game(humans) {
            // (the handlers' own promises settle only while timers run)
            const { game } = await startLobbyGame(io, humans);
            await toBidding(io, game, humans);
            return game;
        },
    };
}

function tournament(w, { name = 'BAB Invitational', players = 12, phase = 'round_active', round = 2 } = {}) {
    const host = w.user(`host-${name}`);
    const { tournament: t } = gameManager.createTournament(host.id, name);
    for (let i = 1; i < players; i++) t.addPlayer(`tp-${name}-${i}`, `tp${i}`, 1);
    Object.assign(t, { phase, currentRound: round });
    return t;
}

describe('the lists', () => {
    test('real lobbies, games and a tournament give exactly contract/widget/games-v1.json', async () => {
        const w = world();
        const four = ['p1', 'p2', 'p3', 'p4'].map((name) => w.user(name));
        const table = w.lobby(four[0]);
        for (const s of four.slice(1)) w.join(s, table);
        const game1 = await w.game(four);
        const two = ['q1', 'q2'].map((name) => w.user(name, ['getYourBid']));
        const solo = w.lobby(two[0], { mode: 'gyb' });
        w.join(two[1], solo);
        await lobbyHandlers.addBot(two[0], w.io);
        const game2 = await w.game(two);
        const lobby1 = w.lobby(w.user('Zach'));
        w.join(w.user('Sharon'), lobby1);
        await jest.advanceTimersByTimeAsync(1000);
        const lobby2 = w.lobby(w.user('Viki', ['getYourBid']), { name: 'Get Your Bid', mode: 'gyb' });
        const t = tournament(w);

        game1.currentHand = 7;
        game1.score = { team1: 142, team2: -40 };
        mainRoomHandlers.joinAsSpectator(w.user('Watcher'), w.io, { gameId: game1.gameId });
        game2.currentHand = 3;
        game2.gyb.scores = { 1: 12, 2: 5, 3: 0 };
        const bot = [1, 2, 3].map((pos) => game2.getPlayerByPosition(pos).username).find((n) => n.startsWith('🤖 '));
        expect(bot).toBeTruthy();
        jest.useRealTimers();

        const res = await ask({ username: 'Zach' });
        expect(res.status).toBe(200);
        expect(res.body.now).toBe(clock);
        // The draw picks the seats: this game's names by position, to the fixture's
        const seated = (game, names) => names.map((name, i) => [game.getPlayerByPosition(i + 1).username, name]);
        const as = new Map([
            [clock, FIXTURE.now],
            [lobby1.id, 'lobby-1'], [lobby2.id, 'lobby-2'], [game1.gameId, 'game-1'], [game2.gameId, 'game-2'], [t.tournamentId, 'tournament-1'],
            ...seated(game1, ['Gary', 'Danny', 'Clara', 'Matt']),
            ...seated(game2, ['Ann', 'Bob', '🤖 Mary']),
        ]);
        const renamed = JSON.parse(JSON.stringify(res.body), (key, value) => (as.has(value) ? as.get(value) : value));
        expect(renamed).toEqual(FIXTURE);
        // the keys in the fixture's order too
        expect(JSON.stringify(renamed)).toBe(JSON.stringify(FIXTURE));
    });

    test('nothing on: three empty lists', async () => {
        expect((await ask({ username: 'Zach' })).body).toEqual({ v: 1, now: clock, lobbies: [], games: [], tournaments: [] });
    });

    test('a family lobby lists all its members (bots with their mark) and room for eight; the oldest lobby is first', async () => {
        const w = world();
        const hosts = ['h1', 'h2'].map((name) => w.user(name, ['casualSpectators']));
        const first = w.lobby(hosts[0]);
        await jest.advanceTimersByTimeAsync(1000);
        const second = w.lobby(hosts[1]);
        // whatever order they are kept in
        gameManager.lobbies.delete(first.id);
        gameManager.lobbies.set(first.id, first);
        for (let i = 0; i < 4; i++) w.join(w.user(`m${i}`, ['casualSpectators']), first);
        await lobbyHandlers.addBot(hosts[1], w.io);
        jest.useRealTimers();
        const { body } = await ask({ username: 'Zach' });
        expect(body.lobbies.map((l) => [l.id, l.seats, l.capacity, l.members.length])).toEqual([[first.id, 4, 8, 5], [second.id, 4, 8, 2]]);
        expect(body.lobbies[0].members).toEqual(['h1', 'm0', 'm1', 'm2', 'm3']);
        expect(body.lobbies[1].members[1]).toMatch(/^🤖 /);
    });

    test('a private lobby, and the game it starts, are in no list', async () => {
        const w = world();
        const [host, guest] = ['h', 'g'].map((name) => w.user(name));
        const lobby = w.lobby(host);
        w.join(guest, lobby);
        lobbyPrivacy.setLobbyPrivate(host, w.io, { on: true, password: 'sesame' });
        expect(widgetList.build('Zach').lobbies).toEqual([]);
        // not even for its own members
        expect(widgetList.build('h').lobbies).toEqual([]);
        for (let i = 0; i < 2; i++) await lobbyHandlers.addBot(host, w.io);
        const game = await w.game([host, guest]);
        expect(gameManager.getGameById(game.gameId)).toBe(game);
        expect(widgetList.build('Zach').games).toEqual([]);
        jest.useRealTimers();
        const { body } = await ask({ username: 'Zach' });
        expect(body).toMatchObject({ lobbies: [], games: [] });
        expect(JSON.stringify(body)).not.toContain('sesame');
    });

    test('the demo game is only for its audience', async () => {
        const w = world();
        const host = w.user('h');
        const lobby = w.lobby(host);
        for (let i = 0; i < 3; i++) await lobbyHandlers.addBot(host, w.io);
        expect(lobby.players).toHaveLength(4);
        const game = await w.game([host]);
        game.isDemo = true;
        jest.useRealTimers();
        const reviewer = await account('Reviewer');
        process.env.AMBIENT_CHAT_USERS = 'reviewer';
        expect((await ask({ username: 'Zach' })).body.games).toEqual([]);
        expect((await ask({ username: 'Reviewer' }, { auth: `Bearer ${reviewer}` })).body.games.map((g) => g.id)).toEqual([game.gameId]);
    });

    test('Cut for a buck adds cut: true to the round_active the main room lists; a finished tournament is left out', async () => {
        const w = world();
        const cut = tournament(w, { name: 'Cutting', players: 4, phase: 'cut', round: 4 });
        tournament(w, { name: 'Over', players: 4, phase: 'complete', round: 4 });
        const open = tournament(w, { name: 'Waiting', players: 2, phase: 'lobby', round: 0 });
        expect(widgetList.build('Zach').tournaments).toEqual([
            { id: cut.tournamentId, name: 'Cutting', phase: 'round_active', round: 4, totalRounds: 4, players: 4, cut: true },
            { id: open.tournamentId, name: 'Waiting', phase: 'lobby', round: 0, totalRounds: 4, players: 2 },
        ]);
    });
});

// ------------------------------------------------------------ who is let in

describe('the session', () => {
    test('every way to be signed out is the one 401', async () => {
        await account('Merged', { mergedInto: 'Zach' });
        const held = await account('Gone', { mergedInto: '[deleted]', nameHeldUntil: new Date(clock + DAY) });
        const other = await account('Other');
        const cases = {
            'unknown name': [{ username: 'nobody' }],
            'another case of the name': [{ username: 'zach' }],
            'a wrong token': [{ username: 'Zach' }, { auth: `Bearer ${crypto.randomUUID()}` }],
            'somebody else\'s token': [{ username: 'Zach' }, { auth: `Bearer ${other}` }],
            'the token\'s hash': [{ username: 'Zach' }, { auth: `Bearer ${hashToken(token)}` }],
            'a merged account': [{ username: 'Merged' }],
            'a deleted account\'s name': [{ username: 'Gone' }, { auth: `Bearer ${held}` }],
            'no header': [{ username: 'Zach' }, { auth: null }],
            'another scheme': [{ username: 'Zach' }, { auth: `Basic ${token}` }],
            'an empty token': [{ username: 'Zach' }, { auth: 'Bearer ' }],
            'a huge token': [{ username: 'Zach' }, { auth: `Bearer ${'a'.repeat(5000)}` }],
        };
        for (const [what, args] of Object.entries(cases)) expect([what, await ask(...args)]).toEqual([what, OUT]);
        expect((await ask({ username: 'Zach' })).status).toBe(200);
    });

    test('a revoked session (sign out everywhere, a password reset) and an expired one are signed out', async () => {
        clock += SESSION_TTL_MS - 1000;
        expect((await ask({ username: 'Zach' })).status).toBe(200);
        clock += 1000;
        expect(await ask({ username: 'Zach' })).toEqual(OUT);
        token = await account('Bea');
        expect((await ask({ username: 'Bea' })).status).toBe(200);
        await mockDb.current.users.updateOne({ username: 'Bea' }, REVOKE_ALL_SESSIONS);
        expect(await ask({ username: 'Bea' })).toEqual(OUT);
    });

    test('a read never writes the account: not the last use, not a legacy plaintext token', async () => {
        const users = mockDb.current.users;
        const legacy = crypto.randomUUID();
        await users.insertOne({ username: 'Old', sessionToken: legacy });
        const before = JSON.stringify(users.all());
        const writes = ['insertOne', 'updateOne', 'updateMany', 'replaceOne', 'findOneAndUpdate', 'deleteOne', 'deleteMany', 'bulkWrite']
            .filter((m) => typeof users[m] === 'function').map((m) => jest.spyOn(users, m));
        expect(writes.length).toBeGreaterThan(5);
        clock += 10 * DAY;
        expect((await ask({ username: 'Zach' })).status).toBe(200);
        expect((await ask({ username: 'Zach', push: { token: hex('a'), platform: 'ios', environment: 'production' } })).status).toBe(200);
        expect((await ask({ username: 'Old' }, { auth: `Bearer ${legacy}` })).status).toBe(200);
        expect((await ask({ username: 'Old' })).status).toBe(401);
        for (const w of writes) expect(w).not.toHaveBeenCalled();
        expect(JSON.stringify(users.all())).toBe(before);
        expect(lines.join()).not.toContain(legacy);
    });

    test('no database, or one that fails, is 503 and no 401 (the widget keeps its list and its sign-in)', async () => {
        jest.spyOn(mockDb.current.users, 'findOne').mockRejectedValueOnce(new Error('down'));
        expect(await ask({ username: 'Zach' })).toEqual({ status: 503, body: { error: 'unavailable' }, retryAfter: null });
        mockDb.current = null;
        expect(await ask({ username: 'Zach' })).toEqual({ status: 503, body: { error: 'unavailable' }, retryAfter: null });
    });
});

// ------------------------------------------------------------ malformed

describe('a bad request', () => {
    const PUSH = { token: hex('a'), platform: 'ios', environment: 'production' };
    test.each([
        ['not JSON', '{"username": "Zach"'],
        ['nothing', ''],
        ['a string', '"Zach"'],
        ['a list', '[{"username": "Zach"}]'],
        ['null', 'null'],
        ['no username', {}],
        ['an operator as username', { username: { $ne: null } }],
        ['a list as username', { username: ['Zach'] }],
        ['a number as username', { username: 7 }],
        ['an empty username', { username: '' }],
        ['a very long username', { username: 'Z'.repeat(101) }],
        ['push that is not an object', { username: 'Zach', push: hex('a') }],
        ['an operator as push token', { username: 'Zach', push: { ...PUSH, token: { $gt: '' } } }],
        ['a push token that is not hex', { username: 'Zach', push: { ...PUSH, token: 'not hex' } }],
        ['a very long push token', { username: 'Zach', push: { ...PUSH, token: 'a'.repeat(514) } }],
        ['another platform', { username: 'Zach', push: { ...PUSH, platform: 'android' } }],
        ['an operator as platform', { username: 'Zach', push: { ...PUSH, platform: { $exists: true } } }],
        ['another environment', { username: 'Zach', push: { ...PUSH, environment: 'staging' } }],
    ])('%s: 400, and no database read', async (_what, body) => {
        const find = jest.spyOn(mockDb.current.users, 'findOne');
        expect(await ask(body)).toEqual(BAD);
        expect(find).not.toHaveBeenCalled();
        expect(mockDb.current.widgetDevices.all()).toEqual([]);
    });

    test('a body over the limit, whole or gzipped, and one that is not sent as JSON', async () => {
        expect(await ask({ username: 'Zach', pad: 'x'.repeat(3000) })).toEqual(BAD);
        const zipped = require('zlib').gzipSync(JSON.stringify({ username: 'Zach', pad: 'x'.repeat(200000) }));
        const res = await fetch(`${base}/api/widget/games`, { method: 'POST', body: zipped, headers: { 'content-type': 'application/json', 'content-encoding': 'gzip', authorization: `Bearer ${token}` } });
        expect([res.status, await res.json()]).toEqual([400, { error: 'badRequest' }]);
        expect(await ask({ username: 'Zach' }, { headers: { 'content-type': 'text/plain' } })).toEqual(BAD);
    });

    test('keys a later app may add are ignored, and push: null is none', async () => {
        expect((await ask({ username: 'Zach', families: ['small'], push: null })).status).toBe(200);
        expect((await ask({ username: 'Zach', push: { ...PUSH, os: '26.1' } })).status).toBe(200);
        expect(mockDb.current.widgetDevices.all()).toHaveLength(1);
    });
});

// ------------------------------------------------------------ limits

describe('the limits', () => {
    const drain = (name, key, leave = 0) => {
        const { burst } = rateLimiter.buckets[name];
        for (let i = 0; i < burst - leave; i++) rateLimiter.take(name, key, clock);
    };

    test('a home of ten devices with four widgets each, all woken at once every two minutes for an hour, is never refused', async () => {
        const family = [];
        for (let i = 0; i < 5; i++) family.push([`kin${i}`, await account(`kin${i}`)]);
        // two devices each, four widgets a device
        const everyone = family.flatMap((m) => Array(8).fill(m));
        const statuses = new Set();
        for (let nudge = 0; nudge < 30; nudge++) {
            const all = await Promise.all(everyone.map(([username, t]) => ask({ username }, { auth: `Bearer ${t}` })));
            for (const r of all) statuses.add(r.status);
            clock += 2 * 60 * 1000;
        }
        expect([...statuses]).toEqual([200]);
        for (const [, t] of family) expect(lines.join()).not.toContain(t);
    });

    test('per account, wherever it asks from; not charged by somebody without its session', async () => {
        const { burst, perHour } = rateLimiter.buckets.widgetAccount;
        for (let i = 0; i < 5; i++) await ask({ username: 'Zach' }, { auth: 'Bearer wrong', ip: '198.51.100.9' });
        for (let i = 0; i < burst; i++) expect((await ask({ username: 'Zach' }, { ip: `198.51.100.${10 + (i % 3)}` })).status).toBe(200);
        const over = await ask({ username: 'Zach' }, { ip: '198.51.100.20' });
        expect(over).toMatchObject({ status: 429, body: { error: 'slowDown' } });
        expect(Number(over.retryAfter)).toBeGreaterThan(0);
        // another account behind the same address is not held up
        const bea = await account('Bea');
        expect((await ask({ username: 'Bea' }, { auth: `Bearer ${bea}`, ip: '198.51.100.20' })).status).toBe(200);
        clock += 3600000 / perHour + 1;
        expect((await ask({ username: 'Zach' })).status).toBe(200);
    });

    test('per address, before the body is read; an IPv6 home by its /64', async () => {
        drain('widgetIp', HOME, 1);
        expect((await ask({ username: 'Zach' })).status).toBe(200);
        const find = jest.spyOn(mockDb.current.users, 'findOne');
        expect(await ask('not json')).toMatchObject({ status: 429, body: { error: 'slowDown' } });
        expect(find).not.toHaveBeenCalled();
        expect((await ask({ username: 'Zach' }, { ip: '203.0.113.8' })).status).toBe(200);
        drain('widgetIp', '2001:db8:1:2::/64');
        expect((await ask({ username: 'Zach' }, { ip: '2001:db8:1:2::99' })).status).toBe(429);
        expect((await ask({ username: 'Zach' }, { ip: '2001:db8:1:3::99' })).status).toBe(200);
    });

    test('failures are limited harder: over it the address is refused before any database read, and nobody else is', async () => {
        const { widgetFailedIp, widgetIp } = rateLimiter.buckets;
        expect(widgetFailedIp.burst * 5).toBeLessThan(widgetIp.burst);
        expect(widgetFailedIp.perHour * 5).toBeLessThan(widgetIp.perHour);
        const find = jest.spyOn(mockDb.current.users, 'findOne');
        for (let i = 0; i < widgetFailedIp.burst; i++) expect((await ask({ username: `guess${i}` })).status).toBe(401);
        expect(find).toHaveBeenCalledTimes(widgetFailedIp.burst);
        expect(await ask({ username: 'Zach' })).toMatchObject({ status: 429, body: { error: 'slowDown' } });
        expect(find).toHaveBeenCalledTimes(widgetFailedIp.burst);
        expect((await ask({ username: 'Zach' }, { ip: '203.0.113.8' })).status).toBe(200);
        clock += 3600000 / widgetFailedIp.perHour + 1;
        expect((await ask({ username: 'Zach' })).status).toBe(200);
    });

    test('a map full of failing addresses refuses those only: no other widget is locked out', async () => {
        const cfg = rateLimiter.buckets.widgetFailedIp;
        const saved = cfg.maxKeys;
        cfg.maxKeys = 3;
        try {
            for (let i = 0; i < 3; i++) drain('widgetFailedIp', `2001:db8:1:${i}::/64`);
            expect((await ask({ username: 'Zach' }, { ip: '2001:db8:1:1::9' })).status).toBe(429);
            expect((await ask({ username: 'Zach' })).status).toBe(200);
            // a failure there is still a 401, and takes nobody's place
            expect(await ask({ username: 'nobody' })).toEqual(OUT);
            expect([...rateLimiter.bucketState.get('widgetFailedIp').keys()]).toEqual([0, 1, 2].map((i) => `2001:db8:1:${i}::/64`));
            // room again once they have refilled
            clock += 3600000;
            expect(await ask({ username: 'nobody' })).toEqual(OUT);
            expect([...rateLimiter.bucketState.get('widgetFailedIp').keys()]).toEqual([HOME]);
        } finally {
            cfg.maxKeys = saved;
        }
    });

    test('a client cannot pick its address with X-Forwarded-For alone; without a usable one it shares the wide limit only', async () => {
        for (let i = 0; i < rateLimiter.buckets.widgetFailedIp.burst + 1; i++) {
            expect((await ask({ username: 'nobody' }, { ip: null, headers: { 'x-forwarded-for': `198.51.100.${i}` } })).status).toBe(401);
        }
        drain('widgetIp', 'unknown');
        expect((await ask({ username: 'Zach' }, { ip: null })).status).toBe(429);
        expect((await ask({ username: 'Zach' })).status).toBe(200);
    });
});

// ------------------------------------------------------------ the push address

describe('the widget\'s push address', () => {
    const rows = () => mockDb.current.widgetDevices.all();
    const push = (c, more = {}) => ({ token: hex(c), platform: 'ios', environment: 'production', ...more });

    test('stored once, in lowercase, with nothing else about the device; a second read within a day writes nothing', async () => {
        expect((await ask({ username: 'Zach', push: push('A') })).status).toBe(200);
        const at = new Date(clock);
        const [{ _id, ...row }] = rows();
        expect(row).toEqual({ username: 'Zach', platform: 'ios', token: hex('a'), environment: 'production', createdAt: at, updatedAt: at });
        const write = jest.spyOn(mockDb.current.widgetDevices, 'updateOne');
        clock += DAY - 1000;
        await ask({ username: 'Zach', push: push('a') });
        expect(write).not.toHaveBeenCalled();
        clock += 1000;
        await ask({ username: 'Zach', push: push('a') });
        expect(write).toHaveBeenCalledTimes(1);
        expect(rows()).toMatchObject([{ createdAt: at, updatedAt: new Date(clock) }]);
        expect(lines.filter((l) => l.includes('Widget device on'))).toHaveLength(1);
        expect(lines.join().toLowerCase()).not.toContain(hex('a'));
    });

    test('a signed-out request stores nothing', async () => {
        expect(await ask({ username: 'Zach', push: push('a') }, { auth: 'Bearer wrong' })).toEqual(OUT);
        expect(rows()).toEqual([]);
    });

    test('a token goes to the account that sent it last; a Debug Mac\'s is kept as such; no environment is production', async () => {
        const bea = await account('Bea');
        await ask({ username: 'Zach', push: push('a') });
        await ask({ username: 'Bea', push: push('a') }, { auth: `Bearer ${bea}` });
        await ask({ username: 'Bea', push: push('b', { platform: 'macos', environment: 'sandbox' }) }, { auth: `Bearer ${bea}` });
        await ask({ username: 'Bea', push: push('c', { environment: undefined }) }, { auth: `Bearer ${bea}` });
        expect(rows().map((r) => [r.username, r.token[0], r.platform, r.environment])).toEqual([
            ['Bea', 'a', 'ios', 'production'], ['Bea', 'b', 'macos', 'sandbox'], ['Bea', 'c', 'ios', 'production'],
        ]);
    });

    test('several widgets of one device asking at once with a new token make one row', async () => {
        const all = await Promise.all(Array.from({ length: 6 }, () => ask({ username: 'Zach', push: push('a') })));
        expect(all.map((r) => r.status)).toEqual(Array(6).fill(200));
        expect(rows()).toHaveLength(1);
    });

    test('an account keeps its 10 most recently refreshed', async () => {
        for (let i = 0; i < 12; i++) {
            clock += 1000;
            await ask({ username: 'Zach', push: { token: i.toString(16).padStart(64, '0'), platform: 'ios' } });
        }
        expect(widgetDevices.MAX_WIDGETS_PER_USER).toBe(10);
        expect(rows().map((r) => parseInt(r.token, 16)).sort((a, b) => a - b)).toEqual([2, 3, 4, 5, 6, 7, 8, 9, 10, 11]);
    });

    test('a write that fails still answers the lists', async () => {
        jest.spyOn(mockDb.current.widgetDevices, 'updateOne').mockRejectedValueOnce(new Error('down'));
        expect((await ask({ username: 'Zach', push: push('a') })).status).toBe(200);
        expect(rows()).toEqual([]);
        expect(lines.some((l) => l.includes('Widget device not saved'))).toBe(true);
    });

    test('signed out everywhere while the address is being stored: the row does not outlive it', async () => {
        const coll = mockDb.current.widgetDevices;
        const write = coll.updateOne.bind(coll);
        jest.spyOn(coll, 'updateOne').mockImplementationOnce(async (...args) => {
            // the revoke and its cleanup land just before this write
            await mockDb.current.users.updateOne({ username: 'Zach' }, REVOKE_ALL_SESSIONS);
            return write(...args);
        });
        await ask({ username: 'Zach', push: push('a') });
        expect(rows()).toEqual([]);
    });

    test('a request that lands while the player deletes the account: no row outlives the deletion', async () => {
        const db = mockDb.current;
        const write = db.gameRecords.updateMany.bind(db.gameRecords);
        let during;
        jest.spyOn(db.gameRecords, 'updateMany').mockImplementationOnce(async (...args) => {
            during = await ask({ username: 'Zach', push: push('a') });
            expect(rows()).toHaveLength(1);
            return write(...args);
        });
        const out = await eraseAccount(db, await db.users.findOne({ username: 'Zach' }), { pullBlocks: false });
        expect(during.status).toBe(200);
        expect(rows()).toEqual([]);
        expect(out.widgetDevices).toBe(1);
        expect(await ask({ username: 'Zach', push: push('a') })).toEqual(OUT);
        expect(rows()).toEqual([]);
    });

    test('the nudge hears which push address read the lists, and only after a 200', async () => {
        const read = jest.spyOn(widgetPush, 'listsRead');
        await ask({ username: 'Zach' });
        await ask({ username: 'Zach', push: push('a') }, { auth: 'Bearer wrong' });
        expect(read).not.toHaveBeenCalled();
        await ask({ username: 'Zach', push: push('A') });
        expect(read.mock.calls).toEqual([[hex('a')]]);
    });
});
