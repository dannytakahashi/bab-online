/**
 * The live persist store against a REAL mongod (CI's mongo:6 service, or a
 * local one; deploy survival PR 4): the startup indexes and TTL options of
 * liveGames / liveTournaments / serverInstances, the unique gameId probe,
 * a fenced update's matchedCount 0 on the real driver, E11000 on a
 * re-sent insert, the BSON round trip of a played game (hydrate reads it
 * back), the doc size with a full log, write latency, and the tombstone
 * recorded once under a racing replay (the real unique index).
 *
 * Uses a scratch database bab_jest_persist_<pid>_<ts>, dropped in afterAll.
 * Never touches 'babonline' (connectDB is never called). Localhost only;
 * with no reachable mongod every test returns early and passes, unless
 * REQUIRE_REAL_MONGO=1 (CI), where that fails the file.
 */

// Read before anything loads dotenv (server/database.js does)
const ENV_URI = process.env.MONGO_URI;
const REQUIRED = process.env.REQUIRE_REAL_MONGO === '1';

const { MongoClient, BSON } = require('mongodb');

const mockHolder = { current: null };
jest.mock('../../../database', () => {
    const actual = jest.requireActual('../../../database');
    const coll = (name) => () => mockHolder.current?.[name] ?? null;
    return {
        ...actual,
        getDB: () => null,
        getUsersCollection: coll('users'),
        getGameRecordsCollection: coll('gameRecords'),
        getReportsCollection: coll('reports'),
        getLiveGamesCollection: coll('liveGames'),
        getLiveTournamentsCollection: coll('liveTournaments'),
        getServerInstancesCollection: coll('serverInstances'),
        whenReady: async () => true,
    };
});

const database = jest.requireActual('../../../database');
const h = require('../../../testUtils/persistHarness');
const kit = require('../../../testUtils/liveStoreKit');
const { makeIo, mulberry32 } = require('../../../testUtils/gameDriver');
const gameManager = require('../../GameManager');
const { botController } = require('../../bot');
const { Phase } = require('../../GamePhase');
const gameCodec = require('../gameCodec');
const liveStore = require('../liveStore');
const profileHandlers = require('../../../socket/profileHandlers');
const chatHandlers = require('../../../socket/chatHandlers');
const { inFlightCount } = require('../../../utils/shutdown');
const { gameLogger, socketLogger, authLogger, logger, dbLogger } = require('../../../utils/logger');

function baseUri() {
    if (!ENV_URI) return null;
    const m = /^(mongodb:\/\/[^/?]+)/.exec(ENV_URI);
    return m ? m[1] : null;
}

function isLocal(uri) {
    return /^mongodb:\/\/(?:[^@/]*@)?(localhost|127\.0\.0\.1|\[::1\])(?::\d+)?$/.test(uri || '');
}

let client = null;
let rawDb = null;
const dbName = `bab_jest_persist_${process.pid}_${Date.now()}`;
const NAMES = ['users', 'gameRecords', 'reports', 'liveGames', 'liveTournaments', 'serverInstances'];

beforeAll(async () => {
    const base = baseUri();
    if (!isLocal(base)) {
        if (REQUIRED) throw new Error('liveStore.realMongo: REQUIRE_REAL_MONGO=1 but MONGO_URI is not a localhost mongod');
        console.info('liveStore.realMongo: MONGO_URI is not a localhost mongod, skipping');
        return;
    }
    expect(dbName).not.toBe('babonline');
    try {
        client = await new MongoClient(base, { serverSelectionTimeoutMS: 1500 }).connect();
        rawDb = client.db(dbName);
    } catch (e) {
        client = null;
        if (REQUIRED) throw new Error(`liveStore.realMongo: REQUIRE_REAL_MONGO=1 but no mongod at ${base}: ${e.message}`);
        console.info('liveStore.realMongo: no mongod, skipping');
    }
}, 20000);

afterAll(async () => {
    if (!client) return;
    try {
        await rawDb.dropDatabase();
    } finally {
        await client.close();
    }
});

let realRandom;
let io;
let log;

beforeEach(async () => {
    realRandom = Math.random;
    Math.random = mulberry32(19);
    for (const l of [gameLogger, socketLogger, authLogger, logger, dbLogger]) {
        for (const m of ['error', 'info', 'debug', 'warn']) jest.spyOn(l, m).mockImplementation(() => {});
    }
    jest.spyOn(console, 'log').mockImplementation(() => {});
    log = [];
    io = makeIo(log);
    if (!client) return;
    for (const name of NAMES) await rawDb.collection(name).drop().catch(() => {});
    mockHolder.current = Object.fromEntries(NAMES.map((n) => [n, rawDb.collection(n)]));
    // The memoryDb-shaped helpers the kit uses to seed users
    mockHolder.current.users.docs = [];
    mockHolder.current.users._insert = () => {};
    await database.ensureIndexes({ ...mockHolder.current, passwordResets: undefined, adminAudit: undefined });
});

afterEach(() => {
    liveStore._resetForTests();
    for (const id of Array.from(gameManager.games.keys())) gameManager.abortGame(id);
    gameManager._resetForTests();
    botController._resetForTests();
    profileHandlers._resetStatsWritesForTests();
    jest.useRealTimers();
    jest.restoreAllMocks();
    Math.random = realRandom;
});

// A ceiling for a starved machine (beforeEach alone builds every index);
// nothing here waits for a time, only for conditions
jest.setTimeout(60000);

const coll = (name) => mockHolder.current[name];
// Real I/O needs real wall-clock time, not just an event-loop turn: under
// load (CI runs this file in two full Jest runs) a mongod reply can take
// longer than a burst of fake-time steps. This is the environment's own
// setTimeout and Date, captured before any test fakes them.
const realSetTimeout = setTimeout;
const RealDate = Date;
const ioTurn = () => new Promise((r) => realSetTimeout(r, 1));
/**
 * Wait until `pred()` (sync or async) holds, stepping the fake clock by
 * `step` ms between looks when one is on. The limit is real time, below
 * the test's own, so a condition that never comes fails by name (and the
 * loop ends with its test).
 */
async function until(what, pred, { step = 0, limitMs = 40000 } = {}) {
    const end = RealDate.now() + limitMs;
    while (!(await pred())) {
        if (RealDate.now() > end) throw new Error(`liveStore.realMongo: ${what}: not within ${limitMs} ms`);
        if (h.fakeTimersOn()) await jest.advanceTimersByTimeAsync(step);
        await ioTurn();
    }
}
const settle = (store) => until('the store settles', () => store.pending() === 0);
const savedDoc = (id) => coll('liveGames').findOne({ _id: id });

/**
 * A real table (bots, plus `humans`) dealt on fake game timers (real
 * immediates and I/O for the driver), then back on real timers unless
 * `keepFake`.
 */
async function dealt(store, humans = [], { keepFake = false } = {}) {
    jest.useFakeTimers({ doNotFake: ['setImmediate', 'nextTick', 'queueMicrotask'] });
    const ctx = await kit.startGame(io, log, { humans, yieldIo: ioTurn });
    await settle(store);
    if (!keepFake) jest.useRealTimers();
    return ctx;
}

test('indexes: owner, released, the expireAt TTL (0 s), member lookup, the instance TTL (1 day); the unique gameId probe', async () => {
    if (!client) return;
    const keysOf = async (name) => (await coll(name).indexes()).map((i) => ({ key: i.key, ...(i.expireAfterSeconds !== undefined && { ttl: i.expireAfterSeconds }) }));
    expect(await keysOf('liveGames')).toEqual(expect.arrayContaining([
        { key: { released: 1 } }, { key: { owner: 1 } }, { key: { expireAt: 1 }, ttl: 0 },
    ]));
    expect(await keysOf('liveTournaments')).toEqual(expect.arrayContaining([
        { key: { released: 1 } }, { key: { owner: 1 } }, { key: { expireAt: 1 }, ttl: 0 }, { key: { 'state.players.username': 1 } },
    ]));
    expect(await keysOf('serverInstances')).toEqual(expect.arrayContaining([{ key: { beatAt: 1 }, ttl: 86400 }]));
    await expect(database.probeGameIdIndex(coll('gameRecords'))).resolves.toBe(true);
    await coll('gameRecords').dropIndex('gameId_1');
    await coll('gameRecords').createIndex({ gameId: 1 }, { name: 'gameId_nonunique' });
    await expect(database.probeGameIdIndex(coll('gameRecords'))).resolves.toBe(false);
});

test('a played game: insert, then updates; the BSON round trip equals serialize(game) and hydrates; a full log stays under 64 KB; latency', async () => {
    if (!client) return;
    const store = kit.installStore(mockHolder, { getIo: () => io });
    const { game } = await dealt(store);
    const t0 = Date.now();
    const latencies = [];
    const updateOne = coll('liveGames').updateOne.bind(coll('liveGames'));
    jest.spyOn(coll('liveGames'), 'updateOne').mockImplementation(async (...args) => {
        const s = Date.now();
        try {
            return await updateOne(...args);
        } finally {
            latencies.push(Date.now() - s);
        }
    });
    for (let i = 0; i < 520; i++) {
        // Game-sized lines (a bid, a trick, a score)
        game.addLogEntry(`🤖 Mary bids ${i % 13}`, (i % 4) + 1, 'bid');
        if (i % 20 === 0) await settle(store);
    }
    await settle(store);
    const doc = await savedDoc(game.gameId);
    expect(kit.comparable(doc)).toEqual(kit.comparable(gameCodec.serialize(game)));
    expect(doc.log).toHaveLength(500);
    expect(doc.expireAt).toBeInstanceOf(Date);
    expect(doc.expireAt.getTime() - doc.createdAt.getTime()).toBe(24 * 3600000);
    const size = BSON.calculateObjectSize(doc);
    expect(size).toBeLessThan(64 * 1024);
    // hydrate reads the stored doc back (the codec's own fields)
    const { game: back } = gameCodec.hydrate({ v: doc.v, gameId: doc._id, stage: doc.stage, tournamentId: doc.tournamentId, state: doc.state, log: doc.log, logTotal: doc.logTotal, bots: doc.bots });
    expect(back.validateGameState().errors).toEqual([]);
    back._cancelAllTimers();
    latencies.sort((a, b) => a - b);
    const p50 = latencies[Math.floor(latencies.length / 2)] ?? 0;
    const p99 = latencies[Math.floor(latencies.length * 0.99)] ?? 0;
    console.info(`liveStore.realMongo: ${latencies.length} updates, p50 ${p50} ms, p99 ${p99} ms, doc ${size} B, ${Date.now() - t0} ms total`);
    // The median: of these few dozen samples the p99 is the slowest one, so
    // a single pause of the runner would decide it
    expect(p50).toBeLessThan(250);
});

test('the real driver: a fenced update matches 0 and a re-sent insert is E11000 (what the store branches on); another owner fences the store', async () => {
    if (!client) return;
    // fenceOnLoss: PR 5's 'on' (write mode stops persisting instead: liveStore.test)
    const store = kit.installStore(mockHolder, { getIo: () => io, fenceOnLoss: true });
    const { game, sockets } = await dealt(store, ['Hal']);
    const res = await coll('liveGames').updateOne({ _id: game.gameId, owner: 'boot-Z', released: false }, { $set: { x: 1 } });
    expect(res.matchedCount).toBe(0);
    const err = await coll('liveGames').insertOne({ _id: game.gameId }).catch((e) => e);
    expect(err.code).toBe(11000);

    await coll('liveGames').updateOne({ _id: game.gameId }, { $set: { owner: 'boot-B' } });
    game.addLogEntry('after the takeover', null, 'system');
    await settle(store);
    expect(game.frozen).toBe(true);
    expect(sockets[0].conn.close).toHaveBeenCalledTimes(1);
    expect(await savedDoc(game.gameId)).toMatchObject({ owner: 'boot-B' });
});

// replyMs: the record insert's acknowledgement is held back that long after
// mongod has applied it (a busy runner), so the record is readable while the
// store still rightly keeps the tombstone
test.each([0, 150])('the tombstone on the real unique index: a racing replay records it once (insert reply held %i ms)', async (replyMs) => {
    if (!client) return;
    const store = kit.installStore(mockHolder, { getIo: () => io });
    const insertRecord = coll('gameRecords').insertOne.bind(coll('gameRecords'));
    let acked = false;
    jest.spyOn(coll('gameRecords'), 'insertOne').mockImplementation(async (...args) => {
        const res = await insertRecord(...args);
        if (replyMs) await new Promise((r) => realSetTimeout(r, replyMs));
        acked = true;
        return res;
    });
    await coll('users').insertOne({ username: 'Hal', profilePic: 3 });
    const { game, sockets } = await dealt(store, ['Hal'], { keepFake: true });
    await chatHandlers.chatMessage(sockets[0], io, { message: '/lazy' });
    for (let i = 0; i < 3 * 3600 && !game.isTerminal(); i++) {
        await jest.advanceTimersByTimeAsync(1000);
        await ioTurn();
    }
    expect(game.stage).toBe(Phase.ENDED);
    await until('the game record is stored', async () => (await coll('gameRecords').countDocuments({ gameId: game.gameId })) > 0, { step: 10 });
    // Until the insert is acknowledged the tombstone must stay
    if (replyMs) {
        const held = await savedDoc(game.gameId);
        if (!acked) expect(held).toMatchObject({ kind: 'ended' });
    }
    // A record that can be read is not yet an insert this process saw
    // acknowledged: the tombstone's delete is queued by the acknowledgement,
    // so an idle store before it proves nothing. gameEnd's claim and stats
    // are one tracked write; once it settles the delete is queued (recordAcked)
    await until('the end-of-game writes finish', () => inFlightCount() === 0);
    await settle(store);
    jest.useRealTimers();
    expect(acked).toBe(true);
    expect(await coll('gameRecords').countDocuments({ gameId: game.gameId })).toBe(1);
    expect(await savedDoc(game.gameId)).toBeNull();
    const record = await coll('gameRecords').findOne({ gameId: game.gameId });
    const { _id, ...replayed } = record;
    profileHandlers._resetStatsWritesForTests();
    await Promise.all([
        profileHandlers.recordGameStats({ gameId: game.gameId }, { record: { ...replayed } }),
        (profileHandlers._resetStatsWritesForTests(), profileHandlers.recordGameStats({ gameId: game.gameId }, { record: { ...replayed } })),
    ]);
    expect(await coll('gameRecords').countDocuments({ gameId: game.gameId })).toBe(1);
    expect((await coll('users').findOne({ username: 'Hal' })).botStats.gamesPlayed).toBe(1);
});

test('the instance doc: insert, a beat that upserts after a lost doc, TTL field beatAt is a Date', async () => {
    if (!client) return;
    const store = kit.installStore(mockHolder, { getIo: () => io, deploymentId: 'dep-real' });
    await store.start({ io });
    expect(await coll('serverInstances').findOne({ _id: 'boot-A' })).toMatchObject({ mode: 'write', deploymentId: 'dep-real', beatSeq: 0 });
    await coll('serverInstances').deleteMany({});
    // The next beat (3 s); on a starved machine one may already have run
    // before the delete, so the first one back is at least number 1
    let doc = null;
    await until('a beat upserts the instance doc', async () => (doc = await coll('serverInstances').findOne({ _id: 'boot-A' })) !== null);
    expect(doc).toMatchObject({ mode: 'write', shuttingDown: false });
    expect(doc.beatSeq).toBeGreaterThanOrEqual(1);
    expect(doc.beatAt).toBeInstanceOf(Date);
    const out = await store.shutdown();
    expect(out.timedOut).toBe(false);
    expect((await coll('serverInstances').findOne({ _id: 'boot-A' })).shuttingDown).toBe(true);
});

test('PR 6: two adopters racing on one released tournament (real liveTournaments): exactly one wins it and its table, once', async () => {
    if (!client) return;
    const at = new Date();
    await coll('users').insertOne({ username: 'Hal', profilePic: 3 });
    await coll('liveTournaments').insertOne({
        _id: 't-race', v: 1, kind: 'live', owner: 'boot-dead', ownerMode: 'on', released: true, releasedAt: at, releaseKind: 'handoff',
        rev: 5, createdAt: at, updatedAt: at, expireAt: new Date(at.getTime() + 86400000), adoptAttempts: 0, adoptedBy: null, adoptedAt: null,
        phase: 'round_active', state: { players: [{ username: 'Hal', pic: null }], messages: [] }
    });
    await coll('liveGames').insertOne({
        _id: 'g-race', v: gameCodec.CODEC_V, kind: 'live', owner: 'boot-dead', ownerMode: 'on', released: true, releasedAt: at, releaseKind: 'handoff',
        rev: 3, createdAt: at, updatedAt: at, expireAt: new Date(at.getTime() + 86400000), adoptAttempts: 0, adoptedBy: null, adoptedAt: null,
        stage: 'BIDDING', tournamentId: 't-race', state: { seats: {} }, log: [], logTotal: 0, bots: []
    });
    const adopt = require('../adopt');
    const wins = [];
    const make = (me) => {
        const here = new Map();
        return adopt.createAdopter({
            bootId: me,
            monoNow: () => performance.now(),
            logger: { info: () => {}, warn: () => {}, error: () => {}, debug: () => {} },
            collections: () => mockHolder.current,
            trackAdopted: () => {},
            trackAdoptedTournament: (t) => wins.push(['tournament', me, t.tournamentId]),
            findTournament: (tid) => here.get(tid) || null,
            adoptTournament: (io2, doc) => {
                const t = { tournamentId: doc.tournamentId, roundOfGame: () => ({ completedGames: new Set() }) };
                here.set(doc.tournamentId, t);
                return { tournament: t, tableScores: {} };
            },
            normalizeRound: async () => 'none',
            adoptGame: (io2, doc) => {
                wins.push(['game', me, doc.gameId]);
                return { gameId: doc.gameId };
            },
            clearPointer: async () => {},
            clearTournamentPointer: async () => {}
        });
    };
    const [a, b] = [make('boot-X'), make('boot-Y')];
    // Both boot sweeps at once (start() runs the first pass; stop() ends the cadence)
    a.start();
    b.start();
    await Promise.all([a.whenBootSwept(), b.whenBootSwept()]);
    a.stop();
    b.stop();
    const t = await coll('liveTournaments').findOne({ _id: 't-race' });
    const g = await coll('liveGames').findOne({ _id: 'g-race' });
    expect(wins.filter((w) => w[0] === 'tournament')).toHaveLength(1);
    const winner = wins.find((w) => w[0] === 'tournament')[1];
    expect(t).toMatchObject({ owner: winner, released: false, rev: 6, adoptedBy: winner });
    expect(wins.filter((w) => w[0] === 'game')).toEqual([['game', winner, 'g-race']]);
    expect(g).toMatchObject({ owner: winner, rev: 4 });
});
