/**
 * Against a REAL mongod (CI's mongo:6 service, or a local one): startup
 * indexes, query plans, the duplicate sign-up race, projections on the real
 * driver, payload equality with the 3db87b1 handlers, and the end-of-game
 * writes' unique gameId index and replay guard.
 *
 * Uses a scratch database bab_jest_item9_<pid>_<ts> that is dropped in
 * afterAll. Never touches 'babonline' (connectDB is never called). Only runs
 * against localhost; with no reachable mongod every test returns early and
 * passes, unless REQUIRE_REAL_MONGO=1 (CI), where that fails the file so a
 * broken mongo service can't turn this suite into a silent pass.
 */

// Read before anything loads dotenv (server/database.js does)
const ENV_URI = process.env.MONGO_URI;
const REQUIRED = process.env.REQUIRE_REAL_MONGO === '1';

const { MongoClient } = require('mongodb');
const bcrypt = require('bcryptjs');

const mockHolder = { users: null, gameRecords: null, reports: null, passwordResets: null, adminAudit: null, tournamentRecords: null };
jest.mock('../database', () => {
    const actual = jest.requireActual('../database');
    return {
        ...actual,
        getDB: () => null,
        getUsersCollection: () => mockHolder.users,
        getGameRecordsCollection: () => mockHolder.gameRecords,
        getReportsCollection: () => mockHolder.reports,
        getPasswordResetsCollection: () => mockHolder.passwordResets,
        getAdminAuditCollection: () => mockHolder.adminAudit,
        getTournamentRecordsCollection: () => mockHolder.tournamentRecords,
        whenReady: async () => true
    };
});

const database = require('../database');
const { dbLogger } = require('../utils/logger');
const auth = require('../socket/authHandlers');
const profile = require('../socket/profileHandlers');

// These fixtures predate the leaderboard minimum (LEADERBOARD_MIN_GAMES):
// rank from 1 game, the board as it was; leaderboardMinGames.test.js covers 5.
beforeEach(() => profile._setLeaderboardMinGamesForTests(1));
afterEach(() => profile._setLeaderboardMinGamesForTests());
const { makeIo, makeSocket } = require('../testUtils/gameDriver');
const { makeReference } = require('../testUtils/legacyProfileReference');

function baseUri() {
    if (!ENV_URI) return 'mongodb://localhost:27017';
    // Strip the path (database name) and query
    const m = /^(mongodb:\/\/[^/?]+)/.exec(ENV_URI);
    return m ? m[1] : null;
}

function isLocal(uri) {
    return /^mongodb:\/\/(?:[^@/]*@)?(localhost|127\.0\.0\.1|\[::1\])(?::\d+)?$/.test(uri || '');
}

let client = null;
let db = null;
const dbName = `bab_jest_item9_${process.pid}_${Date.now()}`;
const PIC = 'data:image/png;base64,' + 'Q'.repeat(500 * 1024);

beforeAll(async () => {
    const base = baseUri();
    if (!isLocal(base)) {
        if (REQUIRED) throw new Error(`realMongo: REQUIRE_REAL_MONGO=1 but MONGO_URI is not a localhost mongod`);
        console.info(`realMongo: MONGO_URI is not a localhost mongod, skipping`);
        return;
    }
    try {
        client = await new MongoClient(base, { serverSelectionTimeoutMS: 1500 }).connect();
        db = client.db(dbName);
    } catch (e) {
        client = null;
        if (REQUIRED) throw new Error(`realMongo: REQUIRE_REAL_MONGO=1 but no mongod at ${base}: ${e.message}`);
        console.info('realMongo: no mongod, skipping');
    }
}, 20000);

afterAll(async () => {
    if (!client) return;
    try {
        await db.dropDatabase();
    } finally {
        await client.close();
    }
});

const now = Date.now();
/**
 * When the records fixtures were played, and the clock the records page is
 * read on (atPlayed): noon on the 15th of this month, so "seconds ago" and
 * "an hour ago" are always this month and this year, also when the suite
 * runs in a month's first hour or across its midnight.
 */
const played = (() => {
    const d = new Date(now);
    return new Date(d.getFullYear(), d.getMonth(), 15, 12).getTime();
})();
const EVERY_TIMER = ['hrtime', 'nextTick', 'performance', 'queueMicrotask', 'setImmediate', 'clearImmediate', 'setInterval', 'clearInterval', 'setTimeout', 'clearTimeout'];
/** Run `fn` with Date (only Date: timers and the driver stay real) at `played`. */
async function atPlayed(fn) {
    jest.useFakeTimers({ now: played, doNotFake: EVERY_TIMER });
    try {
        return await fn();
    } finally {
        jest.useRealTimers();
    }
}
/** getRecords (ours, or the reference's) on the fixtures' clock. */
const recordsAt = (handlers, ...args) => atPlayed(() => handlers.getRecords(...args));
async function seed() {
    for (const name of ['users', 'gameRecords', 'reports', 'tournamentRecords']) {
        await db.collection(name).drop().catch(() => {});
    }
    mockHolder.tournamentRecords = db.collection('tournamentRecords');
    mockHolder.users = db.collection('users');
    mockHolder.gameRecords = db.collection('gameRecords');
    mockHolder.reports = db.collection('reports');
    const stats = (g, w, extra = {}) => ({
        gamesPlayed: g, wins: w, losses: g - w, draws: 0, totalPoints: g * 230, totalTricksBid: g * 20,
        totalTricksTaken: g * 21, totalHands: g * 13, totalSets: g, totalSetPoints: -g * 40,
        totalFaults: g, totalHSI: g * 300, ...extra
    });
    const hash = await bcrypt.hash('pw', 4);
    await mockHolder.users.insertMany([
        { username: 'Alan', password: hash, profilePic: 3, customProfilePic: PIC, stats: stats(10, 6), blockedUsers: ['Mallory'] },
        { username: 'alan', password: hash, profilePic: 4, stats: stats(2, 1) },
        { username: 'OldAlan', mergedInto: 'Alan', mergedAt: new Date(now - 86400000) },
        { username: 'Bea', password: hash, profilePic: 5 },
        { username: 'Cy', password: hash, profilePic: 6, customProfilePic: PIC, stats: stats(4, 1) },
        { username: 'Dot', password: hash, profilePic: 7, stats: stats(0, 0) },
        { username: 'Eve', password: hash, stats: { gamesPlayed: 3, wins: 3 } }
    ]);
    const lastYear = new Date(new Date(played).getFullYear() - 1, 5, 15);
    // Natural (insertion) order is oldest first; the two 700s tie
    await mockHolder.gameRecords.insertMany([
        { gameId: 'g0', team1Score: 300, team2Score: -200, team1Players: ['Alan', 'Cy'], team2Players: ['Eve', 'alan'], completedAt: lastYear },
        { gameId: 'g1', team1Score: 120, team2Score: 90, team1Players: ['Bea', 'Cy'], team2Players: ['Alan', 'Eve'], completedAt: new Date(lastYear.getTime() + 86400000) },
        { gameId: 'g2', team1Score: 700, team2Score: 650, team1Players: ['Alan', 'Bea'], team2Players: ['Cy', 'Eve'], team1Bags: 3, team2Bags: 1, completedAt: new Date(played - 2000) },
        { gameId: 'g3', team1Score: 700, team2Score: 650, team1Players: ['alan', 'Cy'], team2Players: ['Bea', 'Eve'], team1Bags: 3, team2Bags: 1, completedAt: new Date(played - 1000) },
        { gameId: 'g4', team1Score: -50, team2Score: 210, team1Players: ['Eve', 'Cy'], team2Players: ['Alan', 'alan'], team1Bags: -1, team2Bags: 5, completedAt: new Date(played - 1500) }
    ]);
    await database.ensureIndexes(mockHolder);
}

/** Every {stage, indexName} in an explain plan (classic and SBE layouts). */
function walkPlan(node, out = []) {
    if (!node || typeof node !== 'object') return out;
    if (node.stage) out.push({ stage: node.stage, indexName: node.indexName });
    for (const key of ['winningPlan', 'queryPlan', 'inputStage', 'shards']) {
        if (Array.isArray(node[key])) node[key].forEach(n => walkPlan(n, out));
        else if (node[key]) walkPlan(node[key], out);
    }
    if (Array.isArray(node.inputStages)) node.inputStages.forEach(n => walkPlan(n, out));
    return out;
}
const planOf = (explain) => walkPlan(explain.queryPlanner || explain);
const usesIndex = (stages, index) => stages.some(s => /IXSCAN$/.test(s.stage) && (!index || !s.indexName || s.indexName === index));

let log;
let io;
let n = 0;
const sock = () => {
    const s = makeSocket(`rm-${++n}`, log, io);
    s.disconnect = () => { io.sockets.sockets.delete(s.id); }; // a sign-out closes it
    return s;
};
const last = (event) => log.filter(l => l.event === event).pop()?.data;
/**
 * The seed's All Time superlatives (2026-11-24): its records predate
 * statsDeltas, so only the account titles, from the human stats bucket as
 * the leaderboard reads it: Alan alone has 5 games (10: 30 avg HSI over 13
 * hands = 23.1, 10 sets in 130 hands = 7.7%); Cursed is his Lucky Duck value,
 * so left out.
 */
const SEED_ALL_TIME = Object.freeze([
    { id: 'luckyDuck', title: 'Lucky Duck', names: ['Alan'], detail: '23.1 avg HSI' },
    { id: 'delusionsOfGrandeur', title: 'Delusions of Grandeur', names: ['Alan'], detail: '7.7% of hands set' }
]);
/**
 * A records reply without each period's superlatives (additive
 * 2026-11-20), for comparing with the 3db87b1 reference; the seed's records
 * predate statsDeltas (they count as games, with no per-seat values), so
 * every list is empty but All Time's account titles (SEED_ALL_TIME).
 */
function withoutSuperlatives(reply, expected = {}) {
    const records = {};
    for (const [period, rec] of Object.entries(reply.records || {})) {
        if (rec === null) { records[period] = null; continue; }
        const { superlatives, ...rest } = rec;
        expect(superlatives).toEqual(expected[period] || (period === 'allTime' ? SEED_ALL_TIME : []));
        records[period] = rest;
    }
    return { ...reply, records };
}

beforeEach(async () => {
    if (!client) return;
    log = [];
    io = makeIo(log);
    profile._resetCachesForTests?.();
    await seed();
});

describe('real mongod', () => {
    test('(a) ensureIndexes builds username_1 unique, is idempotent, and the hot queries use indexes', async () => {
        if (!client) return;
        const indexes = await mockHolder.users.indexes();
        expect(indexes.find(i => i.name === 'username_1')).toMatchObject({ unique: true, key: { username: 1 } });
        // a deleted account's name hold lapses by TTL (accountDelete.js)
        expect(indexes.find(i => i.name === 'nameHeldUntil_1')).toMatchObject({ key: { nameHeldUntil: 1 }, expireAfterSeconds: 0 });
        expect((await mockHolder.gameRecords.indexes()).map(i => i.name)).toContain('completedAt_-1');
        expect((await mockHolder.reports.indexes()).map(i => i.name)).toContain('createdAt_-1');

        const warn = jest.spyOn(dbLogger, 'warn');
        await database.ensureIndexes(mockHolder);
        expect(warn).not.toHaveBeenCalled();
        expect((await mockHolder.users.indexes()).length).toBe(indexes.length);
        warn.mockRestore();

        const plans = {};
        plans.byName = planOf(await mockHolder.users.find({ username: 'Alan' }).limit(1).explain('queryPlanner'));
        plans.byNameAndGame = planOf(await mockHolder.users.find({ username: 'Alan', activeGameId: 'g' }).explain('queryPlanner'));
        const four = ['Alan', 'alan', 'Cy', 'Eve'];
        plans.inAndGame = planOf(await mockHolder.users.find({ username: { $in: four }, activeGameId: 'g' }).explain('queryPlanner'));
        const upd = await db.command({
            explain: { update: 'users', updates: [{ q: { username: { $in: four }, activeGameId: 'g' }, u: { $unset: { activeGameId: '' } }, multi: true }] },
            verbosity: 'queryPlanner'
        });
        plans.updateMany = planOf(upd);
        const search = await mockHolder.users.find(
            { username: { $regex: 'lan', $options: 'i' }, mergedInto: { $exists: false } },
            { projection: { username: 1 } }
        ).limit(20).explain('executionStats');
        plans.search = planOf(search);
        plans.records = planOf(await mockHolder.gameRecords.find({ completedAt: { $gte: new Date(now - 86400000) } }).explain('queryPlanner'));

        for (const [name, stages] of Object.entries(plans)) {
            expect({ name, indexed: usesIndex(stages) }).toEqual({ name, indexed: true });
            expect({ name, collscan: stages.some(s => s.stage === 'COLLSCAN') }).toEqual({ name, collscan: false });
        }
        expect(usesIndex(plans.search, 'username_1')).toBe(true);
        expect(usesIndex(plans.records, 'completedAt_-1')).toBe(true);
        console.info('realMongo plans', JSON.stringify({
            ...Object.fromEntries(Object.entries(plans).map(([k, v]) => [k, v.map(s => s.stage).join('>')])),
            searchKeysExamined: search.executionStats.totalKeysExamined,
            searchDocsExamined: search.executionStats.totalDocsExamined
        }));
    });

    test('(b) concurrent sign-ups for one name: exactly one account, the loser is told the name is taken', async () => {
        if (!client) return;
        const a = sock();
        const b = sock();
        await Promise.all([
            auth.signUp(a, io, { username: 'Racer', password: 'pw-long-1' }),
            auth.signUp(b, io, { username: 'Racer', password: 'pw-long-1' })
        ]);
        const replies = log.filter(l => l.event === 'signUpResponse').map(l => l.data);
        expect(replies).toHaveLength(2);
        expect(replies.filter(r => r.success)).toHaveLength(1);
        expect(replies.filter(r => !r.success)).toEqual([{ success: false, message: 'That name is taken.' }]);
        expect(await mockHolder.users.countDocuments({ username: 'Racer' })).toBe(1);

        const c = sock();
        await auth.signUp(c, io, { username: 'Racer', password: 'pw-long-1' });
        expect(last('signUpResponse')).toEqual({ success: false, message: 'That name is taken.' });

        // The case-insensitive clash check (usernameRules.findNameClash) on a real mongod
        await auth.signUp(sock(), io, { username: 'rACER', password: 'pw-long-1' });
        expect(last('signUpResponse')).toEqual({ success: false, message: 'That name is taken: "Racer" already exists, and capital letters don\'t make a different name.' });
        await auth.signUp(sock(), io, { username: 'R.cer', password: 'pw-long-1' });
        expect(last('signUpResponse')).toMatchObject({ success: true, username: 'R.cer' });
    }, 20000);

    test('(c) existing exact duplicates: warn and continue without the unique index; the other indexes still build', async () => {
        if (!client) return;
        const users = db.collection('users_dups');
        const gameRecords = db.collection('gameRecords_dups');
        const reports = db.collection('reports_dups');
        await users.insertMany([{ username: 'Twin' }, { username: 'Twin' }]);
        await gameRecords.insertOne({ completedAt: new Date() });
        await reports.insertOne({ createdAt: new Date() });
        const warn = jest.spyOn(dbLogger, 'warn').mockImplementation(() => {});
        await expect(database.ensureIndexes({ users, gameRecords, reports })).resolves.toBeDefined();
        expect(warn).toHaveBeenCalledTimes(1);
        expect(warn.mock.calls[0][0]).toMatch(/unique index on users\.username/);
        expect((await users.indexes()).map(i => i.name)).not.toContain('username_1');
        expect((await gameRecords.indexes()).map(i => i.name)).toContain('completedAt_-1');
        expect((await reports.indexes()).map(i => i.name)).toContain('createdAt_-1');
        // The non-unique fallback keeps username lookups on an index
        const fallback = database.USERNAME_FALLBACK_INDEX;
        expect((await users.indexes()).find(i => i.name === fallback)).toMatchObject({ key: { username: 1 } });
        expect(usesIndex(planOf(await users.find({ username: 'Twin' }).explain('queryPlanner')), fallback)).toBe(true);
        // Idempotent while the duplicates remain; once they are merged the
        // next boot swaps the fallback for the unique index
        await database.ensureIndexes({ users, gameRecords, reports });
        expect((await users.indexes()).map(i => i.name)).toContain(fallback);
        await users.deleteOne({ username: 'Twin' });
        warn.mockClear();
        await database.ensureIndexes({ users, gameRecords, reports });
        expect(warn).not.toHaveBeenCalled();
        warn.mockRestore();
        const names = (await users.indexes()).map(i => i.name);
        expect(names).toContain('username_1');
        expect(names).not.toContain(fallback);
    });

    test('(d) projected reads on the real driver keep every reply field; tombstones stay hidden', async () => {
        if (!client) return;
        const s = sock();
        await auth.signIn(s, io, { username: 'Alan', password: 'pw' });
        const signed = last('signInResponse');
        expect(signed).toEqual({ success: true, username: 'Alan', sessionToken: expect.any(String), blockedUsers: ['Mallory'] });

        await auth.restoreSession(sock(), io, { username: 'Alan', sessionToken: signed.sessionToken });
        expect(last('restoreSessionResponse')).toEqual({ success: true, username: 'Alan', blockedUsers: ['Mallory'] });

        const gameManager = require('../game/GameManager');
        const me = sock();
        gameManager.registerUser(me.id, 'Alan');
        // V1_REMOVALS #19 B: customProfilePic is always null on the wire (a custom
        // picture is the reply's avatarUrl(s); the avatar pipeline is off under Jest)
        await profile.getProfile(me, io);
        expect(last('profileResponse').profile).toMatchObject({ username: 'Alan', customProfilePic: null, stats: { gamesPlayed: 10, wins: 6 } });
        await profile.getPlayerProfile(me, io, { username: 'OldAlan' });
        expect(last('playerProfileResponse').profile).toMatchObject({ username: 'Alan', customProfilePic: null, stats: { gamesPlayed: 10 } });

        await profile.getLeaderboard(me, io);
        const rows = last('leaderboardResponse').leaderboard;
        expect(rows.find(r => r.username === 'Alan')).toMatchObject({ customProfilePic: null, gamesPlayed: 10, winRate: 60 });
        expect(rows.find(r => r.username === 'Cy').customProfilePic).toBeNull();
        expect(rows.map(r => r.username)).not.toContain('OldAlan');

        await profile.searchPlayers(me, io, { query: 'alan' });
        const found = last('searchPlayersResponse').players;
        expect(found.map(p => p.username).sort()).toEqual(['Alan', 'alan']);
        expect(found.find(p => p.username === 'Alan')).toEqual({ username: 'Alan', profilePic: 3, customProfilePic: null, gamesPlayed: 10, wins: 6 });
    });

    test('(e) leaderboard and search payloads deep-equal the 3db87b1 handlers on the same data', async () => {
        if (!client) return;
        // the 3db87b1 reply with the executed V1_REMOVALS entries applied: #19 B
        // (every row's customProfilePic null; no avatarUrls with the pipeline off)
        const v1 = (d) => {
            const rows = d.leaderboard ? 'leaderboard' : 'players';
            return Array.isArray(d[rows]) ? { ...d, [rows]: d[rows].map((r) => ('customProfilePic' in r ? { ...r, customProfilePic: null } : r)) } : d;
        };
        const ref = makeReference(database);
        const a = sock();
        const b = sock();
        await ref.getLeaderboard(a, io);
        await profile.getLeaderboard(b, io);
        const before = v1(log.filter(l => l.to === `self:${a.id}`).pop().data);
        const after = log.filter(l => l.to === `self:${b.id}`).pop().data;
        expect(after).toEqual(before);
        expect(JSON.stringify(after).length).toBe(JSON.stringify(before).length);
        expect(after.leaderboard.some((r) => r.username === 'Cy')).toBe(true);

        for (const query of ['al', 'ALAN', 'y', 'nobody']) {
            await ref.searchPlayers(a, io, { query });
            // the 3db87b1 reply predates #19 B (an inline customProfilePic): only
            // the reference's emit is dropped from the contract guard, ours is checked
            require('../testUtils/contractCheck').takeViolations();
            await profile.searchPlayers(b, io, { query });
            // ... plus the additive query echo (2026-11-15: web drops stale replies)
            const x = { ...v1(log.filter(l => l.to === `self:${a.id}`).pop().data), query };
            const y = log.filter(l => l.to === `self:${b.id}`).pop().data;
            expect({ query, y }).toEqual({ query, y: x });
        }
    });

    test('(f) records payload deep-equals the 3db87b1 handler, including tie-breaks per period', async () => {
        if (!client) return;
        const ref = makeReference(database);
        const a = sock();
        const b = sock();
        await recordsAt(ref, a, io);
        // the 3db87b1 reply predates periodGames: only the reference's emit is
        // dropped from the contract guard, ours is checked
        require('../testUtils/contractCheck').takeViolations();
        await recordsAt(profile, b, io);
        const before = log.filter(l => l.to === `self:${a.id}`).pop().data;
        const after = withoutSuperlatives(log.filter(l => l.to === `self:${b.id}`).pop().data);
        // the 3db87b1 reply plus periodGames (additive 2026-11-14)
        const { periodGames, ...rest } = after;
        expect(rest).toEqual(before);
        expect(after.totalGames).toBe(5);
        // g0 / g1 last year; g2-g4 seconds ago
        expect(periodGames).toEqual({ allTime: 5, thisYear: 3, thisMonth: 3 });
        // allTime walks natural order (oldest tied game wins), thisMonth the
        // completedAt_-1 index (newest tied game wins)
        expect(after.records.allTime.highestScore).toEqual({ score: 700, players: ['Alan', 'Bea'] });
        expect(after.records.thisMonth.highestScore).toEqual({ score: 700, players: ['alan', 'Cy'] });
    });

    test('(g) admin panel: its indexes, one open reset link per player, and a link used exactly once under concurrency', async () => {
        if (!client) return;
        const { createResetLink, useResetLink, INVALID_LINK } = require('../admin/passwordReset');
        const { listAudit, recordAudit } = require('../admin/audit');
        const { setAdminFlag, listAdmins } = require('../admin/adminRole');
        for (const name of ['passwordResets', 'adminAudit']) await db.collection(name).drop().catch(() => {});
        const adb = {
            users: mockHolder.users, reports: mockHolder.reports, gameRecords: mockHolder.gameRecords,
            passwordResets: db.collection('passwordResets'), adminAudit: db.collection('adminAudit')
        };
        await database.ensureIndexes(adb);
        await database.ensureIndexes(adb); // idempotent

        const idx = Object.fromEntries((await adb.passwordResets.indexes()).map(i => [i.name, i]));
        expect(idx.tokenHash_1.unique).toBe(true);
        expect(idx.username_open_unique).toMatchObject({ unique: true, partialFilterExpression: { state: 'open' } });
        expect(idx.expiresAt_1.expireAfterSeconds).toBe(7 * 24 * 60 * 60);
        expect((await adb.adminAudit.indexes()).map(i => i.name)).toContain('at_-1__id_-1');
        expect((await adb.users.indexes()).find(i => i.name === 'isAdmin_partial')).toMatchObject({ partialFilterExpression: { isAdmin: true } });

        // The database itself keeps one open link per player: a second open
        // insert for Bea is a duplicate key
        await adb.passwordResets.insertOne({ tokenHash: 'a', username: 'Bea', state: 'open' });
        await expect(adb.passwordResets.insertOne({ tokenHash: 'b', username: 'Bea', state: 'open' })).rejects.toMatchObject({ code: 11000 });
        await adb.passwordResets.insertOne({ tokenHash: 'c', username: 'Bea', state: 'used' });
        await adb.passwordResets.deleteMany({});

        // Two admins making a link for the same player at once: one open link remains
        const made = await Promise.all([createResetLink(adb, 'Bea', { by: 'A' }), createResetLink(adb, 'Bea', { by: 'B' })]);
        expect(made).toHaveLength(2);
        expect(await adb.passwordResets.countDocuments({ username: 'Bea', state: 'open' })).toBe(1);

        // Concurrent double (quintuple) use of one link: exactly one success
        const { token } = await createResetLink(adb, 'Bea');
        const hash = (pw) => bcrypt.hash(pw, 4);
        const results = await Promise.all([1, 2, 3, 4, 5].map(i => useResetLink(adb, token, `pw-long-${i}`, { hash })));
        expect(results.filter(r => r.ok)).toHaveLength(1);
        expect(results.filter(r => r === INVALID_LINK)).toHaveLength(4);
        const winner = results.find(r => r.ok);
        const bea = await adb.users.findOne({ username: 'Bea' });
        const winning = [1, 2, 3, 4, 5].map(i => `pw-long-${i}`).filter(pw => bcrypt.compareSync(pw, bea.password));
        expect(winning).toHaveLength(1);
        expect(winner.username).toBe('Bea');
        expect(bea.sessionTokens).toBeUndefined();
        const tokenDoc = await adb.passwordResets.findOne({ tokenHash: require('../utils/sessionTokens').hashToken(token) });
        expect(tokenDoc.state).toBe('used');
        // Locking the account down (set-password.js / Sign out everywhere)
        // cancels an open link on the real driver; the used one stays used,
        // and the one-open-link index lets a new link in afterwards
        const { revokeOpenResetLinks } = require('../admin/setPassword');
        const leaked = await createResetLink(adb, 'Bea');
        expect(await revokeOpenResetLinks(adb, { username: 'Bea' })).toBe(1);
        expect(await useResetLink(adb, leaked.token, 'stranger', { hash })).toBe(INVALID_LINK);
        expect(tokenDoc.state).toBe((await adb.passwordResets.findOne({ _id: tokenDoc._id })).state);
        expect(await adb.passwordResets.countDocuments({ username: 'Bea', state: 'open' })).toBe(0);
        const fresh = await createResetLink(adb, 'Bea');
        expect(fresh.revoked).toBe(0);
        expect(await adb.passwordResets.countDocuments({ username: 'Bea', state: 'open' })).toBe(1);
        // The token itself is nowhere in the database
        for (const name of ['users', 'passwordResets', 'adminAudit']) {
            expect(JSON.stringify(await db.collection(name).find({}).toArray())).not.toContain(token);
        }

        // The audit page is read newest first through its index
        for (let i = 0; i < 3; i++) await recordAudit(adb, { actor: 'Bea', action: 'searchPlayers', result: 'ok', detail: `q${i}`, now: new Date(now + i) });
        expect((await listAudit(adb, { limit: 2 })).entries.map(e => e.detail)).toEqual(['q2', 'q1']);
        const plan = planOf(await adb.adminAudit.find({}).sort({ at: -1, _id: -1 }).limit(51).explain('queryPlanner'));
        expect(usesIndex(plan, 'at_-1__id_-1')).toBe(true);
        // Paging on (at, _id): entries sharing the boundary millisecond are all reached
        const same = new Date(now - 5000);
        for (let i = 0; i < 4; i++) await recordAudit(adb, { actor: 'Bea', action: 'tie', result: 'ok', detail: `t${i}`, now: same });
        const seen = [];
        let pg = await listAudit(adb, { limit: 2, before: new Date(now) });
        seen.push(...pg.entries);
        while (pg.hasMore) {
            const lastRow = pg.entries[pg.entries.length - 1];
            pg = await listAudit(adb, { limit: 2, before: new Date(lastRow.at), beforeId: lastRow.id });
            seen.push(...pg.entries);
        }
        expect(seen.map(e => e.detail)).toEqual(['t3', 't2', 't1', 't0']);

        // The last-admin guard on the real driver
        await setAdminFlag(adb, 'Bea', true);
        await expect(setAdminFlag(adb, 'Bea', false)).rejects.toMatchObject({ code: 'last_admin' });
        expect((await listAdmins(adb)).map(a => a.username)).toEqual(['Bea']);
    }, 20000); // real mongod, concurrent bcrypt + index builds: once 5.3 s under load

    test('(h) a revoke between a restore\'s read and its write wins on the real driver: no session comes back', async () => {
        if (!client) return;
        const { REVOKE_ALL_SESSIONS, verifySession } = require('../utils/sessionTokens');
        const users = mockHolder.users;
        const tokens = [];
        const device = () => Object.assign(sock(), { disconnect() {} }); // a second sign-in kicks the first
        for (let i = 0; i < 2; i++) {
            await auth.signIn(device(), io, { username: 'Alan', password: 'pw' });
            tokens.push(last('signInResponse').sessionToken);
        }
        expect((await users.findOne({ username: 'Alan' })).sessionTokens).toHaveLength(2);
        // Sign out everywhere lands right after the restore's findOne
        users.findOne = async function (...args) {
            delete users.findOne;
            const doc = await Object.getPrototypeOf(users).findOne.apply(users, args);
            await users.updateOne({ username: 'Alan' }, REVOKE_ALL_SESSIONS);
            return doc;
        };
        await auth.restoreSession(device(), io, { username: 'Alan', sessionToken: tokens[0] });
        expect(last('restoreSessionResponse')).toEqual({ success: false, message: 'Invalid session token' });
        const alan = await users.findOne({ username: 'Alan' });
        expect(alan.sessionTokens).toBeUndefined();
        expect(alan.sessionEpoch).toBe(1);
        for (const t of tokens) expect(verifySession(alan, t)).toBeNull();
        // Afterwards sessions work again on the new epoch
        await auth.signIn(device(), io, { username: 'Alan', password: 'pw' });
        const fresh = last('signInResponse').sessionToken;
        await auth.restoreSession(device(), io, { username: 'Alan', sessionToken: fresh });
        expect(last('restoreSessionResponse')).toMatchObject({ success: true });
    });
    test('(i) panel merges on the real driver: two merges of one source at once run one at a time; the retire filter refuses an in-game or merged-elsewhere source', async () => {
        if (!client) return;
        const { planMerge, applyMerge } = require('../admin/accountMerge');
        const admin = require('../socket/adminHandlers');
        const gameManager = require('../game/GameManager');
        for (const name of ['passwordResets', 'adminAudit']) await db.collection(name).drop().catch(() => {});
        mockHolder.passwordResets = db.collection('passwordResets');
        mockHolder.adminAudit = db.collection('adminAudit');
        const users = mockHolder.users;
        const adb = { users, gameRecords: mockHolder.gameRecords, reports: mockHolder.reports, passwordResets: mockHolder.passwordResets };
        try {
            // The retire filter itself ($exists / $or on the real server)
            const toBea = await planMerge(adb, { target: 'Bea', sources: ['Dot'] });
            await users.updateOne({ username: 'Dot' }, { $set: { activeGameId: 'g-live' } });
            const partial = await applyMerge(adb, toBea);
            expect(partial).toMatchObject({ retired: [], notRetired: ['Dot'] });
            expect((await users.findOne({ username: 'Dot' })).mergedInto).toBeUndefined();
            await users.updateOne({ username: 'Dot' }, { $unset: { activeGameId: '' } });
            const toEve = await planMerge(adb, { target: 'Eve', sources: ['alan'] });
            const toAlan = await planMerge(adb, { target: 'Alan', sources: ['alan'] });
            expect((await applyMerge(adb, toEve)).retired).toEqual(['alan']);
            expect((await applyMerge(adb, toAlan)).notRetired).toEqual(['alan']); // merged elsewhere: stays Eve's
            expect((await users.findOne({ username: 'alan' })).mergedInto).toBe('Eve');

            // Two admins merging the same source into two accounts at once,
            // through the panel: one runs, the other re-plans after it and is refused
            await users.updateOne({ username: 'Dot' }, { $set: { isAdmin: true } });
            const dot = sock();
            await auth.signIn(dot, io, { username: 'Dot', password: 'pw' });
            expect(last('signInResponse')).toMatchObject({ success: true });
            let rid = 0;
            const ask = async (action, args) => {
                const requestId = `rm-req-${++rid}`;
                await admin.adminRequest(dot, io, { requestId, action, args });
                return log.filter(l => l.event === 'adminResponse' && l.data.requestId === requestId).pop().data;
            };
            const cyBefore = (await users.findOne({ username: 'Cy' })).stats;
            const beaBefore = (await users.findOne({ username: 'Bea' })).stats || {};
            const eveBefore = (await users.findOne({ username: 'Eve' })).stats;
            const pBea = await ask('planMerge', { target: 'Bea', sources: ['Cy'] });
            const pEve = await ask('planMerge', { target: 'Eve', sources: ['Cy'] });
            expect(pBea.ok && pEve.ok).toBe(true);
            const [a, b] = await Promise.all([
                ask('applyMerge', { target: 'Bea', sources: ['Cy'], planHash: pBea.planHash, confirm: 'Bea' }),
                ask('applyMerge', { target: 'Eve', sources: ['Cy'], planHash: pEve.planHash, confirm: 'Eve' })
            ]);
            // whichever reached the merge queue first runs; the other re-plans after it
            const [win, lose] = a.ok ? [a, b] : [b, a];
            const winner = win.result.target;
            const loser = winner === 'Bea' ? 'Eve' : 'Bea';
            expect(win).toMatchObject({ ok: true, result: { retired: ['Cy'], statsMerged: ['Cy'] } });
            expect(lose).toMatchObject({ ok: false, error: 'refused' });
            expect(lose.message).toMatch(new RegExp(`already merged into "${winner}"`));
            const before = { Bea: beaBefore, Eve: eveBefore };
            expect((await users.findOne({ username: winner })).stats.gamesPlayed).toBe((before[winner].gamesPlayed || 0) + cyBefore.gamesPlayed);
            expect((await users.findOne({ username: loser })).stats || {}).toEqual(before[loser]);
            expect((await users.findOne({ username: loser })).mergedFrom || []).not.toContainEqual(expect.objectContaining({ username: 'Cy' }));
            expect((await users.findOne({ username: 'Cy' })).mergedInto).toBe(winner);
            // every game record of Cy was re-pointed, none left behind
            expect(await mockHolder.gameRecords.countDocuments({ $or: [{ team1Players: 'Cy' }, { team2Players: 'Cy' }] })).toBe(0);
            expect(await mockHolder.adminAudit.countDocuments({ action: 'applyMerge' })).toBe(2);
        } finally {
            gameManager.currentUsers = [];
            mockHolder.passwordResets = null;
            mockHolder.adminAudit = null;
        }
    });

    test('(j) the Players table on the real driver: every account newest first by _id, the projection reads no secret, the cap and the true total', async () => {
        if (!client) return;
        const { listPlayers } = require('../admin/players');
        const users = mockHolder.users;
        const all = await listPlayers({ users });
        expect(all.total).toBe(7);
        // insertion order = _id order: newest (Eve) first
        expect(all.players.map(p => p.username)).toEqual(['Eve', 'Dot', 'Cy', 'Bea', 'OldAlan', 'alan', 'Alan']);
        expect(all.players.find(p => p.username === 'OldAlan')).toMatchObject({ mergedInto: 'Alan', gamesPlayed: 0 });
        expect(JSON.stringify(all)).not.toMatch(/\$2[ab]\$|data:image|Mallory/);
        const capped = await listPlayers({ users }, { limit: 3 });
        expect(capped).toMatchObject({ total: 7, limit: 3 });
        expect(capped.players.map(p => p.username)).toEqual(['Eve', 'Dot', 'Cy']);
    });

    test('(k) admin delete on the real driver: records anonymized (arrayFilters), block lists pulled, reports marked, reset links revoked, tombstones gone; a tombstone delete frees only its name; an admin or in-game account is refused', async () => {
        if (!client) return;
        const admin = require('../socket/adminHandlers');
        const gameManager = require('../game/GameManager');
        for (const name of ['passwordResets', 'adminAudit']) await db.collection(name).drop().catch(() => {});
        mockHolder.passwordResets = db.collection('passwordResets');
        mockHolder.adminAudit = db.collection('adminAudit');
        await database.ensureIndexes(mockHolder);
        const users = mockHolder.users;
        try {
            await users.updateOne({ username: 'Dot' }, { $set: { isAdmin: true } });
            await users.updateOne({ username: 'Bea' }, { $set: { blockedUsers: ['Cy', 'Mallory'] } });
            await users.insertOne({ username: 'OldCy', mergedInto: 'Cy', mergedAt: new Date() });
            await mockHolder.reports.insertMany([
                { reporter: 'Cy', reported: 'Bea', reason: 'a', createdAt: new Date() },
                { reporter: 'Eve', reported: 'Cy', reason: 'b', createdAt: new Date() }
            ]);
            const dot = sock();
            await auth.signIn(dot, io, { username: 'Dot', password: 'pw' });
            expect(last('signInResponse')).toMatchObject({ success: true });
            let rid = 0;
            const ask = async (action, args) => {
                const requestId = `rm-del-${++rid}`;
                await admin.adminRequest(dot, io, { requestId, action, args });
                return log.filter(l => l.event === 'adminResponse' && l.data.requestId === requestId).pop().data;
            };
            expect(await ask('createResetLink', { username: 'Cy' })).toMatchObject({ ok: true });
            // refusals first: an admin, and an account the database shows in a game
            await users.updateOne({ username: 'Eve' }, { $set: { isAdmin: true } });
            expect(await ask('deleteAccount', { username: 'Eve', confirm: 'Eve' })).toMatchObject({ ok: false, error: 'refused' });
            await users.updateOne({ username: 'Eve' }, { $unset: { isAdmin: '' }, $set: { activeGameId: 'g-live' } });
            expect(await ask('deleteAccount', { username: 'Eve', confirm: 'Eve' })).toMatchObject({ ok: false, error: 'refused' });
            expect(await users.findOne({ username: 'Eve' })).not.toBeNull();

            const res = await ask('deleteAccount', { username: 'Cy', confirm: 'Cy' });
            expect(res).toMatchObject({ ok: true, kind: 'account', gameRecords: 5, reports: 2, blockLists: 1, resetLinks: 1, tombstones: 1 });
            // replaceOne on the real driver: the account became its name hold, same _id
            const held = await users.findOne({ username: 'Cy' });
            expect(Object.keys(held).sort()).toEqual(['_id', 'deletedAt', 'mergedInto', 'nameHeldUntil', 'username']);
            expect(held).toMatchObject({ mergedInto: '[deleted]', nameHeldUntil: expect.any(Date) });
            // taken on the real unique index until the panel frees it
            await expect(users.insertOne({ username: 'Cy', password: 'x' })).rejects.toMatchObject({ code: 11000 });
            expect(await ask('deleteAccount', { username: 'Cy', confirm: 'Cy' })).toMatchObject({ ok: true, kind: 'tombstone', mergedInto: '[deleted]' });
            expect(await users.findOne({ username: 'Cy' })).toBeNull();
            expect(await users.findOne({ username: 'OldCy' })).toBeNull();
            expect(await mockHolder.gameRecords.countDocuments({ $or: [{ team1Players: 'Cy' }, { team2Players: 'Cy' }] })).toBe(0);
            expect((await mockHolder.gameRecords.findOne({ gameId: 'g1' })).team1Players).toEqual(['Bea', '[deleted]']);
            expect((await users.findOne({ username: 'Bea' })).blockedUsers).toEqual(['Mallory']);
            const reps = await mockHolder.reports.find({}).toArray();
            expect(reps.map(r => [r.reporter, r.reported, Boolean(r.reporterDeletedAt), Boolean(r.reportedDeletedAt)])).toEqual([
                ['Cy', 'Bea', true, false], ['Eve', 'Cy', false, true]
            ]);
            expect(await mockHolder.passwordResets.countDocuments({ username: 'Cy', state: 'open' })).toBe(0);
            expect(await mockHolder.adminAudit.countDocuments({ action: 'deleteAccount', result: 'ok' })).toBe(2); // the delete and freeing its name
            // a tombstone: only that document; its kept account is unchanged
            const alanBefore = await users.findOne({ username: 'Alan' });
            expect(await ask('deleteAccount', { username: 'OldAlan', confirm: 'OldAlan' })).toMatchObject({ ok: true, kind: 'tombstone', mergedInto: 'Alan' });
            expect(await users.findOne({ username: 'OldAlan' })).toBeNull();
            expect(await users.findOne({ username: 'Alan' })).toEqual(alanBefore);
            // both names are free on the real unique index
            await users.insertOne({ username: 'OldAlan', password: 'x' });
            await users.insertOne({ username: 'Cy', password: 'x' });
        } finally {
            gameManager.currentUsers = [];
            gameManager.deletedUsernames.clear();
            mockHolder.passwordResets = null;
            mockHolder.adminAudit = null;
        }
    });

    test('(l) admin rename on the real driver: one guarded write, the unique index refuses a taken name, records / reports / block lists / tombstones move, the redirect sits at the old name; sign-in with the old name is told the new one', async () => {
        if (!client) return;
        const admin = require('../socket/adminHandlers');
        const gameManager = require('../game/GameManager');
        const { renameUserDoc } = require('../admin/accountRename');
        for (const name of ['passwordResets', 'adminAudit']) await db.collection(name).drop().catch(() => {});
        mockHolder.passwordResets = db.collection('passwordResets');
        mockHolder.adminAudit = db.collection('adminAudit');
        await database.ensureIndexes(mockHolder);
        const users = mockHolder.users;
        try {
            // the unique index: renaming onto an existing exact name is a duplicate key, refused as taken
            const cyDoc = await users.findOne({ username: 'Cy' });
            expect(await renameUserDoc({ users }, cyDoc, 'Bea')).toEqual({ ok: false, reason: 'taken' });
            expect(await users.findOne({ _id: cyDoc._id })).toMatchObject({ username: 'Cy' });

            await users.updateOne({ username: 'Dot' }, { $set: { isAdmin: true } });
            await users.updateOne({ username: 'Bea' }, { $set: { blockedUsers: ['Cy'] } });
            await users.insertOne({ username: 'OldCy', mergedInto: 'Cy', mergedAt: new Date() });
            await mockHolder.reports.insertOne({ reporter: 'Cy', reported: 'Bea', reason: 'a', createdAt: new Date() });
            const cy = sock();
            await auth.signIn(cy, io, { username: 'Cy', password: 'pw' });
            const token = last('signInResponse').sessionToken;
            const dot = sock();
            await auth.signIn(dot, io, { username: 'Dot', password: 'pw' });
            expect(last('signInResponse')).toMatchObject({ success: true });
            let rid = 0;
            const ask = async (action, args) => {
                const requestId = `rm-ren-${++rid}`;
                await admin.adminRequest(dot, io, { requestId, action, args });
                return log.filter(l => l.event === 'adminResponse' && l.data.requestId === requestId).pop().data;
            };
            expect(await ask('renameAccount', { username: 'Cy', newName: 'alan', confirm: 'alan' })).toMatchObject({ ok: false, error: 'refused' });
            expect(await ask('renameAccount', { username: 'Cy', newName: 'oldalan', confirm: 'oldalan' })).toMatchObject({ ok: false, error: 'refused', message: expect.stringMatching(/old name of "Alan"/) });
            const res = await ask('renameAccount', { username: 'Cy', newName: 'Cyrus', confirm: 'Cyrus' });
            expect(res).toMatchObject({ ok: true, gameRecords: 5, reports: 1, otherUsersBlocks: 1, chainedTombstones: 1, revokedSessions: 1, oldNameKept: true });
            expect(log.some(l => l.to === `self:${cy.id}` && l.event === 'forceLogout')).toBe(true);
            const renamed = await users.findOne({ username: 'Cyrus' });
            expect(renamed).toMatchObject({ _id: cyDoc._id, sessionEpoch: 1 });
            expect(renamed.sessionTokens).toBeUndefined();
            expect(await users.findOne({ username: 'Cy' })).toMatchObject({ mergedInto: 'Cyrus', renamedAt: expect.any(Date) });
            expect(await users.findOne({ username: 'OldCy' })).toMatchObject({ mergedInto: 'Cyrus' });
            expect((await users.findOne({ username: 'Bea' })).blockedUsers).toEqual(['Cyrus']);
            expect(await mockHolder.gameRecords.countDocuments({ $or: [{ team1Players: 'Cy' }, { team2Players: 'Cy' }] })).toBe(0);
            expect(await mockHolder.gameRecords.countDocuments({ $or: [{ team1Players: 'Cyrus' }, { team2Players: 'Cyrus' }] })).toBe(5);
            expect(await mockHolder.reports.countDocuments({ reporter: 'Cyrus' })).toBe(1);
            // the new name only for the account's password (REN-REDIRECT-DISCLOSE)
            await auth.restoreSession(sock(), io, { username: 'Cy', sessionToken: token });
            expect(last('restoreSessionResponse')).toEqual({ success: false, message: 'Invalid session token' });
            await auth.signIn(sock(), io, { username: 'Cy', password: 'not-it' });
            expect(last('signInResponse')).toEqual({ success: false, message: 'Invalid username or password!' });
            await auth.signIn(sock(), io, { username: 'Cy', password: 'pw' });
            expect(last('signInResponse')).toEqual({ success: false, message: 'This account is now called Cyrus. Sign in as Cyrus.' });
            expect(await users.findOne({ username: 'OldCy' })).toMatchObject({ targetRenamedAt: expect.any(Date) });
            await auth.signIn(sock(), io, { username: 'Cyrus', password: 'pw' });
            expect(last('signInResponse')).toMatchObject({ success: true, username: 'Cyrus' });
            expect(await mockHolder.adminAudit.countDocuments({ action: 'renameAccount', result: 'ok' })).toBe(1);
        } finally {
            gameManager.currentUsers = [];
            mockHolder.passwordResets = null;
            mockHolder.adminAudit = null;
        }
    });
    test('(m) batch 2 review fixes on the real driver: a tombstone delete moves its mergedFrom entry ($pull + $push), the name-guarded delete, renamePending, report sides marked deleted, the sign-up case re-check', async () => {
        if (!client) return;
        const { deleteTombstone, eraseAccount } = require('../admin/accountDelete');
        const { renameUserDoc, renameEverywhere, finishRename, unfinishedRenameOf } = require('../admin/accountRename');
        const { listPlayers } = require('../admin/players');
        const passwordHash = require('../utils/passwordHash');
        const users = mockHolder.users;
        const dbs = { users, gameRecords: mockHolder.gameRecords, reports: mockHolder.reports };
        // TOMB-REMERGE
        await users.updateOne({ username: 'Bea' }, { $set: { mergedFrom: [{ username: 'OldBea', stats: { gamesPlayed: 2 }, mergedAt: new Date() }, { username: 'Other', mergedAt: new Date() }] } });
        await users.insertOne({ username: 'OldBea', mergedInto: 'Bea', mergedAt: new Date() });
        expect(await deleteTombstone(dbs, 'OldBea')).toEqual({ username: 'OldBea', mergedInto: 'Bea' });
        const bea = await users.findOne({ username: 'Bea' });
        expect(bea.mergedFrom.map(e => e.username)).toEqual(['Other']);
        expect(bea.mergedFromFreed).toEqual([expect.objectContaining({ username: 'OldBea', stats: { gamesPlayed: 2 }, nameFreedAt: expect.any(Date) })]);
        expect(await users.findOne({ username: 'OldBea' })).toBeNull();
        // SD-RACE: never delete a renamed document under its old name
        await users.insertOne({ username: 'Gus', password: 'x' });
        const gus = await users.findOne({ username: 'Gus' });
        await users.updateOne({ _id: gus._id }, { $set: { username: 'Gustav' } });
        await expect(eraseAccount(dbs, { _id: gus._id, username: 'Gus' })).rejects.toThrow(/changed/);
        expect(await users.findOne({ username: 'Gustav' })).not.toBeNull();
        // renamePending: set by the guarded write, found, listed, cleared
        await mockHolder.reports.insertOne({ reporter: 'x', reported: 'Gustav', reason: 'earlier holder', createdAt: new Date(), reportedDeletedAt: new Date() });
        await mockHolder.reports.insertOne({ reporter: 'x', reported: 'Gustav', reason: 'this one', createdAt: new Date() });
        const renamed = await renameUserDoc({ users }, { _id: gus._id, username: 'Gustav' }, 'Gaston');
        expect(renamed).toMatchObject({ ok: true });
        expect(await users.findOne({ username: 'Gaston' })).toMatchObject({ renamePending: { from: 'Gustav', at: expect.any(Date) } });
        expect(await unfinishedRenameOf(dbs, 'Gustav')).toMatchObject({ username: 'Gaston' });
        const { players } = await listPlayers(dbs);
        expect(players.find(p => p.username === 'Gaston')).toMatchObject({ renameUnfinished: 'Gustav' });
        expect(players.find(p => p.username === 'Bea')).toMatchObject({ renameUnfinished: null });
        // a second rename of it is refused by the guarded write itself
        expect(await renameUserDoc({ users }, { _id: gus._id, username: 'Gaston' }, 'Gaspard')).toEqual({ ok: false, reason: 'changed' });
        const moved = await renameEverywhere(dbs, 'Gustav', 'Gaston', { selfId: gus._id });
        expect(moved.reports).toBe(1);
        expect((await mockHolder.reports.find({ reason: { $in: ['earlier holder', 'this one'] } }).sort({ reason: 1 }).toArray()).map(r => r.reported)).toEqual(['Gustav', 'Gaston']);
        await finishRename(dbs, gus._id, 'Gustav');
        expect((await users.findOne({ username: 'Gaston' })).renamePending).toBeUndefined();
        expect(await unfinishedRenameOf(dbs, 'Gustav')).toBeNull();
        // SU-CASE: a case variant written while the sign-up hashed: the sign-up is undone
        const realHash = passwordHash.hash;
        const spy = jest.spyOn(passwordHash, 'hash').mockImplementationOnce(async (...args) => {
            await users.insertOne({ username: 'ZEDD', password: 'x' });
            return realHash.apply(passwordHash, args);
        });
        try {
            const up = sock();
            await auth.signUp(up, io, { username: 'zedd', password: 'pw-long-1' });
            expect(last('signUpResponse')).toEqual({ success: false, message: 'That name is taken.' });
        } finally {
            spy.mockRestore();
        }
        expect(await users.countDocuments({ username: { $regex: '^zedd$', $options: 'i' } })).toBe(1);
        expect(await users.findOne({ username: 'zedd' })).toBeNull();
    });
    test('(n) a deletion during an unfinished rename erases the old name too (SELFDEL-PENDING); one whose old name another account holds now leaves that account alone', async () => {
        if (!client) return;
        const { eraseAccount } = require('../admin/accountDelete');
        const users = mockHolder.users;
        const dbs = { users, gameRecords: mockHolder.gameRecords, reports: mockHolder.reports };
        const pending = (from) => ({ renamePending: { from, at: new Date() } });
        await users.insertOne({ username: 'Hugo', password: 'x', ...pending('Hu') });
        await users.insertOne({ username: 'Hu', mergedInto: 'Hugo', mergedAt: new Date(), renamedAt: new Date() });
        await users.insertOne({ username: 'HuOld', mergedInto: 'Hu', mergedAt: new Date() });
        await mockHolder.gameRecords.insertOne({ gameId: 'n1', team1Players: ['Hu', 'p'], team2Players: ['q', 'Hugo'], completedAt: new Date() });
        await mockHolder.reports.insertOne({ reporter: 'q', reported: 'Hu', reason: 'n', createdAt: new Date() });
        const hugo = await users.findOne({ username: 'Hugo' });
        const out = await eraseAccount(dbs, hugo, { pullBlocks: false });
        expect(out).toMatchObject({ oldName: 'Hu', gameRecords: 2, reports: 1, tombstones: 2 });
        // the account's own name is held; the old name and its tombstone are gone
        expect(await users.find({ username: { $in: ['Hugo', 'Hu', 'HuOld'] } }).toArray()).toEqual([expect.objectContaining({ username: 'Hugo', mergedInto: '[deleted]' })]);
        expect(await mockHolder.gameRecords.findOne({ gameId: 'n1' })).toMatchObject({ team1Players: ['[deleted]', 'p'], team2Players: ['q', '[deleted]'] });
        expect(await mockHolder.reports.findOne({ reason: 'n' })).toMatchObject({ reported: 'Hu', reportedDeletedAt: expect.any(Date) });
        // the old name belongs to a different, live account now: its data stays
        await users.insertOne({ username: 'Ivo', password: 'x', ...pending('Iv') });
        await users.insertOne({ username: 'Iv', password: 'x' });
        await mockHolder.gameRecords.insertOne({ gameId: 'n2', team1Players: ['Iv', 'p'], team2Players: ['q', 'r'], completedAt: new Date() });
        const ivo = await users.findOne({ username: 'Ivo' });
        expect(await eraseAccount(dbs, ivo, { pullBlocks: false })).toMatchObject({ oldName: null, gameRecords: 0 });
        expect(await users.findOne({ username: 'Iv' })).toMatchObject({ password: 'x' });
        expect(await mockHolder.gameRecords.findOne({ gameId: 'n2' })).toMatchObject({ team1Players: ['Iv', 'p'] });
    });

    test('(o) stats scopes on the real driver: the human records queries still use completedAt_-1 and equal the reference with bot games present; all = the reference on human data; bots read withBots only', async () => {
        if (!client) return;
        const ref = makeReference(database);
        const a = sock();
        const b = sock();
        const reply = (s, expected) => {
            const data = log.filter(l => l.to === `self:${s.id}`).pop().data;
            return s === b && data.records ? withoutSuperlatives(data, expected) : data;
        };
        // 'all' on human-only data is the reference exactly (plus the echo)
        await recordsAt(ref, a, io);
        require('../testUtils/contractCheck').takeViolations(); // the reference predates periodGames
        await recordsAt(profile, b, io, { scope: 'all' });
        const { scope, periodGames: allPeriods, ...allRest } = reply(b);
        expect(scope).toBe('all');
        expect(allRest).toEqual(reply(a));
        expect(allPeriods).toEqual({ allTime: 5, thisYear: 3, thisMonth: 3 });

        // the human thisMonth / thisYear queries keep the completedAt_-1 index
        const startOfMonth = new Date(new Date(played).getFullYear(), new Date(played).getMonth(), 1);
        const plan = planOf(await mockHolder.gameRecords.find({ withBots: { $ne: true }, completedAt: { $gte: startOfMonth } }).explain('queryPlanner'));
        expect(usesIndex(plan, 'completedAt_-1')).toBe(true);

        // bot games appear: the human reply stays the pre-bot reference
        const humanBefore = reply(a);
        await mockHolder.gameRecords.insertMany([
            { gameId: 'b1', withBots: true, team1Score: 990, team2Score: -500, team1Players: ['Cy'], team2Players: [], team1Bots: ['🤖 Mary'], team2Bots: ['🤖 Zach', '🤖 Mike'], team1Bags: 7, team2Bags: -3, completedAt: new Date(played - 500) },
            { gameId: 'b2', withBots: true, team1Score: 100, team2Score: 120, team1Players: ['Alan', 'Bea'], team2Players: ['Eve'], team1Bots: [], team2Bots: ['🤖 Sharon'], team1Bags: 0, team2Bags: 2, completedAt: new Date(played - 400) }
        ]);
        await mockHolder.users.updateOne({ username: 'Cy' }, { $inc: { 'botStats.gamesPlayed': 1, 'botStats.wins': 1 } });
        profile.invalidateRecords();
        profile.invalidateLeaderboard();
        await recordsAt(profile, b, io);
        const { periodGames: humanPeriods, ...humanRest } = reply(b);
        expect(humanRest).toEqual(humanBefore);
        expect(humanPeriods).toEqual({ allTime: 5, thisYear: 3, thisMonth: 3 });
        await recordsAt(profile, b, io, { scope: 'bots' });
        // nobody has 5 games in botStats: no account titles there
        const bots = reply(b, { allTime: [] });
        expect(bots.totalGames).toBe(2);
        expect(bots.periodGames).toEqual({ allTime: 2, thisYear: 2, thisMonth: 2 });
        expect(bots.records.thisMonth.highestScore).toEqual({ score: 990, players: ['Cy', '🤖 Mary'] });
        expect(bots.records.thisMonth.lowestScore).toEqual({ score: 100, players: ['Alan', 'Bea'] });
        await recordsAt(profile, b, io, { scope: 'all' });
        // Cy's solo game b1 has no statsDeltas (like every seed game) but
        // names its one human: with Cy's 4 older games all time, 5 games
        // and one solo game (no per-seat values from any of them). His
        // stats + botStats now sum to 5 games too: the account titles tie
        // him with Alan (the same 300 HSI and 1 set a game)
        const cyAll = [
            { id: 'luckyDuck', title: 'Lucky Duck', names: ['Alan', 'Cy'], detail: '23.1 avg HSI' },
            { id: 'botFriends', title: 'Some of my best friends are bots', names: ['Cy'], detail: '1 solo game' },
            { id: 'delusionsOfGrandeur', title: 'Delusions of Grandeur', names: ['Alan', 'Cy'], detail: '7.7% of hands set' }
        ];
        const all = reply(b, { allTime: cyAll });
        expect(all.totalGames).toBe(7);
        expect(all.periodGames).toEqual({ allTime: 7, thisYear: 5, thisMonth: 5 });

        // leaderboard: human = the reference (with V1_REMOVALS #19 B applied:
        // every row's customProfilePic null, as in (e)); bots = Cy only
        const v1 = (d) => ({ ...d, leaderboard: d.leaderboard.map((r) => ('customProfilePic' in r ? { ...r, customProfilePic: null } : r)) });
        await ref.getLeaderboard(a, io);
        await profile.getLeaderboard(b, io);
        expect(reply(b)).toEqual(v1(reply(a)));
        await profile.getLeaderboard(b, io, { scope: 'bots' });
        expect(reply(b).leaderboard.map(r => r.username)).toEqual(['Cy', 'Population']);
        await profile.getLeaderboard(b, io, { scope: 'all' });
        expect(reply(b).leaderboard.find(r => r.username === 'Cy').gamesPlayed).toBe(5);
    });

    test('(q) superlatives on the real driver: the dotted statsDeltas projection, names map and legacy rebuild, per scope; rename / merge / delete keep the names map in step', async () => {
        if (!client) return;
        const reply = (s) => log.filter(l => l.to === `self:${s.id}`).pop().data;
        const seat = (o = {}) => ({
            gamesPlayed: 1, wins: 1, losses: 0, draws: 0, totalPoints: 300, totalTricksBid: 20, totalTricksTaken: 20,
            totalHands: 13, totalSets: 1, totalSetPoints: 10, totalFaults: 0, totalHSI: 1300, ...o
        });
        const recs = [];
        for (let i = 0; i < 5; i++) {
            const legacy = i >= 3; // the last two are older records: no names map (rebuilt from the teams), no bags (the net)
            recs.push({
                gameId: `s${i}`, team1Score: 300, team2Score: 200, team1Players: ['Alan', 'Cy'], team2Players: ['Bea', 'Eve'], team1Bags: 0, team2Bags: 0,
                completedAt: new Date(played - 100 - i),
                statsDeltas: {
                    bucket: 'stats',
                    byPosition: { 1: seat(legacy ? { totalTricksTaken: 23 } : {}), 2: seat(), 3: seat({ totalHSI: 2600 }), 4: seat() },
                    ...(legacy ? {} : { bags: { 1: 3, 2: 0, 3: 0, 4: 0 }, names: { 1: 'Alan', 2: 'Bea', 3: 'Cy', 4: 'Eve' } }),
                    assist: { 2: { help: 2 } }
                }
            });
            recs.push({
                gameId: `solo${i}`, withBots: true, team1Score: 400, team2Score: 100, team1Players: ['Dot'], team2Players: [],
                team1Bots: ['🤖 Zach'], team2Bots: ['🤖 Ivy', '🤖 Mary'], team1Bags: 1, team2Bags: 0, completedAt: new Date(played - 50 - i),
                statsDeltas: { bucket: 'botStats', byPosition: { 1: seat() }, bags: { 1: 0 }, names: { 1: 'Dot' } }
            });
            // all time only: a table from last year (a Date before this year) ...
            recs.push({
                gameId: `old${i}`, team1Score: 300, team2Score: 200, team1Players: ['Gil', 'Ike'], team2Players: ['Hal', 'Jan'], team1Bags: 0, team2Bags: 0,
                completedAt: new Date(new Date(played).getFullYear() - 1, 5, 15),
                statsDeltas: { bucket: 'stats', byPosition: { 1: seat(), 2: seat(), 3: seat(), 4: seat() }, bags: { 1: 9, 2: 0, 3: 0, 4: 0 }, names: { 1: 'Gil', 2: 'Hal', 3: 'Ike', 4: 'Jan' } }
            });
            // ... and one whose completedAt is not a Date: the period finds' $gte never matches it
            recs.push({
                gameId: `str${i}`, team1Score: 300, team2Score: 200, team1Players: ['Kai', 'Max'], team2Players: ['Lou', 'Ned'], team1Bags: 0, team2Bags: 0,
                completedAt: new Date(played).toISOString(),
                statsDeltas: { bucket: 'stats', byPosition: { 1: seat(), 2: seat(), 3: seat(), 4: seat() }, names: { 1: 'Kai', 2: 'Lou', 3: 'Max', 4: 'Ned' }, assist: { 1: { help: 20 } } }
            });
        }
        await mockHolder.gameRecords.insertMany(recs);
        profile.invalidateRecords();

        const b = sock();
        await recordsAt(profile, b, io);
        const human = Object.fromEntries(reply(b).records.thisMonth.superlatives.map((x) => [x.id, x]));
        expect(Object.keys(human)).toEqual(['bagBoy', 'luckyDuck', 'cursed', 'helpFromFriends', 'delusionsOfGrandeur']);
        expect(human.bagBoy).toEqual({ id: 'bagBoy', title: 'Bag Boy', names: ['Alan'], detail: '3.0 bags a game' });
        expect(human.luckyDuck.names).toEqual(['Cy']);
        expect(human.cursed.names).toEqual(['Alan', 'Bea', 'Eve']);
        expect(human.helpFromFriends).toMatchObject({ names: ['Bea'], detail: '10 /help uses' });
        // this year is this month here; all time adds last year's Gil and the
        // string-dated Kai, exactly as the period finds' completedAt $gte
        // would (the superlatives are routed from the allTime find)
        const periodOf = (period) => Object.fromEntries(reply(b).records[period].superlatives.map((x) => [x.id, x]));
        expect(reply(b).records.thisYear.superlatives).toEqual(reply(b).records.thisMonth.superlatives);
        const all = periodOf('allTime');
        expect(all.bagBoy).toMatchObject({ names: ['Gil'], detail: '9.0 bags a game' });
        expect(all.helpFromFriends).toMatchObject({ names: ['Kai'], detail: '100 /help uses' });
        // the account titles from the users read (dotted projection, the
        // tombstone filter) on the real driver: the leaderboard's numbers
        await profile.getLeaderboard(b, io);
        const alan = reply(b).leaderboard.find((r) => r.username === 'Alan');
        expect(all.delusionsOfGrandeur).toEqual({ id: 'delusionsOfGrandeur', title: 'Delusions of Grandeur', names: ['Alan'], detail: `${alan.setRate.toFixed(1)}% of hands set` });
        expect(all.luckyDuck).toEqual({ id: 'luckyDuck', title: 'Lucky Duck', names: ['Alan'], detail: `${alan.avgHSI.toFixed(1)} avg HSI` });
        await recordsAt(profile, b, io);
        const { computeSuperlatives } = require('../utils/superlatives');
        for (const [period, filter] of [['thisYear', { completedAt: { $gte: new Date(new Date(played).getFullYear(), 0, 1) } }],
            ['thisMonth', { completedAt: { $gte: new Date(new Date(played).getFullYear(), new Date(played).getMonth(), 1) } }]]) {
            const docs = await mockHolder.gameRecords.find({ withBots: { $ne: true }, ...filter }).toArray();
            expect(reply(b).records[period].superlatives).toEqual(computeSuperlatives(docs));
        }

        await recordsAt(profile, b, io, { scope: 'bots' });
        expect(reply(b).records.thisMonth.superlatives.find((x) => x.id === 'botFriends'))
            .toEqual({ id: 'botFriends', title: 'Some of my best friends are bots', names: ['Dot'], detail: '5 solo games' });
        expect(reply(b).records.thisMonth.superlatives.flatMap((x) => x.names)).toEqual(expect.not.arrayContaining(['Alan', '🤖 Zach']));
        await recordsAt(profile, b, io, { scope: 'all' });
        expect(reply(b).records.thisMonth.superlatives.map((x) => x.id)).toEqual(['bagBoy', 'luckyDuck', 'cursed', 'botFriends', 'helpFromFriends', 'delusionsOfGrandeur']);

        // rename, merge and delete on the real driver keep the map in step
        const { renameEverywhere } = require('../admin/accountRename');
        const { eraseAccount } = require('../admin/accountDelete');
        const { planMerge, applyMerge } = require('../admin/accountMerge');
        const mapOf = async (gameId) => (await mockHolder.gameRecords.findOne({ gameId })).statsDeltas.names;
        const user = (username) => mockHolder.users.findOne({ username });
        await renameEverywhere(mockHolder, 'Cy', 'Cyd', { selfId: (await user('Cy'))._id });
        expect(await mapOf('s0')).toEqual({ 1: 'Alan', 2: 'Bea', 3: 'Cyd', 4: 'Eve' });
        expect(await mapOf('s4')).toBeUndefined();
        expect((await mockHolder.gameRecords.findOne({ gameId: 's4' })).team1Players).toEqual(['Alan', 'Cyd']);
        await eraseAccount(mockHolder, await user('Bea'));
        expect(await mapOf('s1')).toEqual({ 1: 'Alan', 2: '[deleted]', 3: 'Cyd', 4: 'Eve' });
        await applyMerge(mockHolder, await planMerge(mockHolder, { target: 'Alan', sources: ['Dot'] }));
        expect(await mapOf('solo2')).toEqual({ 1: 'Alan' });
        expect((await mockHolder.gameRecords.findOne({ gameId: 'solo2' })).team1Players).toEqual(['Alan']);
    });

    test('(p) end-of-game writes on the real driver: unique gameId index (partial, used by the lookup), a replay counts once, a duplicate falls back to a non-unique index', async () => {
        if (!client) return;
        const gi = (await mockHolder.gameRecords.indexes()).find(i => i.name === 'gameId_1');
        expect(gi).toMatchObject({ unique: true, key: { gameId: 1 }, partialFilterExpression: { gameId: { $exists: true } } });
        expect(usesIndex(planOf(await mockHolder.gameRecords.find({ gameId: 'g1' }).explain('queryPlanner')), 'gameId_1')).toBe(true);
        expect(usesIndex(planOf(await mockHolder.gameRecords.find({ statsPending: { $exists: true } }).explain('queryPlanner')), 'statsPending_partial')).toBe(true);
        await expect(mockHolder.gameRecords.insertOne({ gameId: 'g1', completedAt: new Date() })).rejects.toMatchObject({ code: 11000 });
        // records without a gameId never collide
        await mockHolder.gameRecords.insertMany([{ completedAt: new Date() }, { completedAt: new Date() }]);

        const seats = [1, 2, 3, 4].map(position => ({ position, controller: 'human', ownerUsername: ['Alan', 'Bea', 'Cy', 'Dot'][position - 1] }));
        const game = {
            gameId: 'p-real-1',
            score: { team1: 300, team2: 120 },
            seatList: () => seats,
            seat: (pos) => seats[pos - 1],
            getOriginalPlayer: (pos) => ({ username: seats[pos - 1].ownerUsername }),
            handStats: { totalHands: 13, team1Sets: 0, team2Sets: 2, team1SetPoints: 0, team2SetPoints: 60 },
            playerStats: { 1: { totalBids: 4, totalTricks: 5, setsCaused: 0, totalHSI: 90 }, 2: { totalBids: 3, totalTricks: 2, setsCaused: 1, totalHSI: 80 }, 3: { totalBids: 1, totalTricks: 1, setsCaused: 0, totalHSI: 70 }, 4: { totalBids: 5, totalTricks: 3, setsCaused: 1, totalHSI: 60 } }
        };
        const before = (await mockHolder.users.findOne({ username: 'Alan' })).stats;
        await profile.recordGameStats(game);
        await profile.recordGameStats(game); // a replay
        expect(await mockHolder.gameRecords.countDocuments({ gameId: 'p-real-1' })).toBe(1);
        const rec = await mockHolder.gameRecords.findOne({ gameId: 'p-real-1' });
        expect(rec.statsPending).toBeUndefined();
        expect(rec.statsDeltas).toMatchObject({ bucket: 'stats', byPosition: { 1: { gamesPlayed: 1, wins: 1, totalPoints: 300, totalHSI: 90 } } });
        const alan = await mockHolder.users.findOne({ username: 'Alan' });
        expect(alan.stats.gamesPlayed).toBe(before.gamesPlayed + 1);
        expect(alan.stats.totalHSI).toBe(before.totalHSI + 90);
        expect(alan.statsGames).toEqual([{ id: 'p-real-1', at: expect.any(Date) }]);
        // Bea had no stats: one game, created by the $inc
        expect((await mockHolder.users.findOne({ username: 'Bea' })).stats).toMatchObject({ gamesPlayed: 1, losses: 1, totalFaults: 1 });
        // a half-applied record (as a crash leaves it): the sweep finishes it without counting Alan twice
        await mockHolder.gameRecords.updateOne({ gameId: 'p-real-1' }, { $set: { statsPending: [{ position: 1, username: 'Alan' }] } });
        expect(await profile.resumePendingGameStats()).toEqual({ records: 1, failed: 0 });
        expect((await mockHolder.users.findOne({ username: 'Alan' })).stats.gamesPlayed).toBe(before.gamesPlayed + 1);
        expect((await mockHolder.gameRecords.findOne({ gameId: 'p-real-1' })).statsPending).toBeUndefined();
        // The guard filter on the real driver: a tombstone and a full window
        // newer than the game are not credited, a full older window is
        const stamp = (agoMs) => Array.from({ length: profile.STATS_GAMES_KEPT }, (_, i) => ({ id: `old-${i}`, at: new Date(Date.now() - agoMs) }));
        await mockHolder.users.insertOne({ username: 'AlanOld', mergedInto: 'Alan', mergedAt: new Date(), renamedAt: new Date() });
        await mockHolder.users.updateOne({ username: 'Bea' }, { $set: { statsGames: stamp(1000) } });
        await mockHolder.users.updateOne({ username: 'Cy' }, { $set: { statsGames: stamp(profile.STATS_GUARD_SKEW_MS + 60000) } });
        const cyBefore = (await mockHolder.users.findOne({ username: 'Cy' })).stats?.gamesPlayed || 0;
        await mockHolder.gameRecords.insertOne({
            gameId: 'p-real-2',
            completedAt: new Date(),
            statsDeltas: { bucket: 'stats', byPosition: { 1: { gamesPlayed: 1 }, 2: { gamesPlayed: 1 }, 3: { gamesPlayed: 1 } } },
            statsPending: [{ position: 1, username: 'AlanOld' }, { position: 2, username: 'Bea' }, { position: 3, username: 'Cy' }]
        });
        expect(await profile.resumePendingGameStats()).toEqual({ records: 1, failed: 0 });
        expect((await mockHolder.users.findOne({ username: 'AlanOld' })).stats).toBeUndefined();
        expect((await mockHolder.users.findOne({ username: 'Bea' })).stats.gamesPlayed).toBe(1);
        const cy = await mockHolder.users.findOne({ username: 'Cy' });
        expect(cy.stats.gamesPlayed).toBe(cyBefore + 1);
        expect(cy.statsGames).toHaveLength(profile.STATS_GAMES_KEPT);
        expect(cy.statsGames.at(-1).id).toBe('p-real-2');

        // A per-seat bucket (statsDeltas.bucketByPosition; nothing writes it
        // yet): the stored keys come back as strings, the marked seat goes to
        // its own bucket, the others to the whole game's
        const alanNow = await mockHolder.users.findOne({ username: 'Alan' });
        const dotBefore = (await mockHolder.users.findOne({ username: 'Dot' })).stats.gamesPlayed;
        await mockHolder.gameRecords.insertOne({
            gameId: 'p-real-3',
            completedAt: new Date(),
            statsDeltas: { bucket: 'stats', bucketByPosition: { 4: 'botStats' }, byPosition: { 1: { gamesPlayed: 1 }, 4: { gamesPlayed: 1, totalHSI: 40 } } },
            statsPending: [{ position: 1, username: 'Alan' }, { position: 4, username: 'Dot' }]
        });
        expect(await profile.resumePendingGameStats()).toEqual({ records: 1, failed: 0 });
        const alanMix = await mockHolder.users.findOne({ username: 'Alan' });
        expect(alanMix.stats.gamesPlayed).toBe(alanNow.stats.gamesPlayed + 1);
        expect(alanMix.botStats).toEqual(alanNow.botStats);
        const dot = await mockHolder.users.findOne({ username: 'Dot' });
        expect(dot.stats.gamesPlayed).toBe(dotBefore);
        expect(dot.botStats).toEqual({ gamesPlayed: 1, totalHSI: 40 });
        expect((await mockHolder.gameRecords.findOne({ gameId: 'p-real-3' })).statsPending).toBeUndefined();

        // Existing duplicate game ids: warn, non-unique fallback, retried on the next boot
        const dups = db.collection('gameRecords_gid_dups');
        await dups.insertMany([{ gameId: 'twin' }, { gameId: 'twin' }]);
        const warn = jest.spyOn(dbLogger, 'warn').mockImplementation(() => {});
        await database.ensureGameIdIndex(dups);
        expect(warn.mock.calls.map(c => c[0])).toEqual([expect.stringMatching(/unique index on gameRecords\.gameId/)]);
        const fallback = database.GAME_ID_FALLBACK_INDEX;
        expect((await dups.indexes()).map(i => i.name)).toEqual(expect.arrayContaining([fallback]));
        expect((await dups.indexes()).map(i => i.name)).not.toContain('gameId_1');
        expect(usesIndex(planOf(await dups.find({ gameId: 'twin' }).explain('queryPlanner')), fallback)).toBe(true);
        await dups.deleteOne({ gameId: 'twin' });
        warn.mockClear();
        await database.ensureGameIdIndex(dups);
        expect(warn).not.toHaveBeenCalled();
        warn.mockRestore();
        const names = (await dups.indexes()).map(i => i.name);
        expect(names).toContain('gameId_1');
        expect(names).not.toContain(fallback);
    });

    test('(r) the tournament history on the real driver: its indexes (used by the profile reads), one record per tournament (E11000), the profile fields, Lucky Buck, rename / merge / delete (arrayFilters)', async () => {
        if (!client) return;
        const coll = mockHolder.tournamentRecords;
        const names = (await coll.indexes()).map((i) => i.name);
        for (const n of ['completedAt_-1', 'players_1_completedAt_-1', 'winners_1', 'cut.winner_1', 'cut.participants_1']) expect(names).toContain(n);
        await database.ensureIndexes(mockHolder); // idempotent
        const t = (id, over) => ({
            tournamentId: id, phase: 'complete', name: `Cup ${id}`, creatorUsername: 'Alan',
            createdAt: played - 7200000, completedAt: played - 3600000 + Number(id.slice(1)), totalRounds: 2, currentRound: 2,
            finalMembers: ['Alan', 'Bea', 'Cy'], winnersFinal: () => ['Bea'], players: new Map(),
            getScoreboard: () => [{ username: 'Bea', totalScore: 400, roundScores: [200, 200] }, { username: 'Alan', totalScore: 300, roundScores: [100, 200] }, { username: 'Cy', totalScore: 10, roundScores: [5, 5] }],
            ...over
        });
        const cut = (winner) => ({ winner, participants: ['Alan', 'Bea', 'Cy'], rounds: 2 });
        expect(await profile.recordTournament(t('t1'), cut('Alan'))).toBe('recorded');
        expect(await profile.recordTournament(t('t1'), cut('Alan'))).toBe('duplicate');
        expect(await profile.recordTournament(t('t2'), cut('Alan'))).toBe('recorded');
        expect(await profile.recordTournament(t('t3'), null)).toBe('recorded');
        expect(await coll.countDocuments({})).toBe(3);
        // the profile reads use their indexes
        for (const [filter, index] of [[{ players: 'Alan' }, 'players_1_completedAt_-1'], [{ winners: 'Bea' }, 'winners_1'], [{ 'cut.winner': 'Alan' }, 'cut.winner_1'], [{ 'cut.participants': 'Alan' }, 'cut.participants_1']]) {
            expect(usesIndex(planOf(await coll.find(filter).explain()), index)).toBe(true);
        }
        expect(usesIndex(planOf(await coll.find({ players: 'Alan' }).sort({ completedAt: -1 }).limit(5).explain()), 'players_1_completedAt_-1')).toBe(true);
        const s = sock();
        await profile.getPlayerProfile(s, io, { username: 'Alan' });
        const p = last('playerProfileResponse').profile;
        expect(p.tournaments.played).toBe(3);
        expect(p.tournaments.won).toBe(0);
        expect(p.tournaments.recent.map((r) => r.id)).toEqual(['t3', 't2', 't1']);
        expect(p.tournaments.recent[1]).toMatchObject({ place: 2, won: false, winners: ['Bea'], cutWinner: 'Alan', players: 3 });
        expect(p.cutForABuck).toEqual({ wins: 2, played: 2 });
        // Lucky Buck from the dotted projection
        await mockHolder.gameRecords.insertOne({ gameId: 'gl', team1Score: 1, team2Score: 0, team1Players: ['Alan'], team2Players: ['Bea'], completedAt: new Date(played) });
        profile.invalidateRecords();
        await recordsAt(profile, s, io);
        expect(last('recordsResponse').records.thisMonth.superlatives.find((x) => x.id === 'luckyBuck'))
            .toEqual({ id: 'luckyBuck', title: 'Lucky Buck', names: ['Alan'], detail: '2 wins in 2 cuts' });
        // rename, merge, delete through arrayFilters on the real driver
        const { renameEverywhere } = require('../admin/accountRename');
        const { eraseAccount } = require('../admin/accountDelete');
        const { planMerge, applyMerge } = require('../admin/accountMerge');
        const user = (username) => mockHolder.users.findOne({ username });
        const r1 = () => coll.findOne({ _id: 't1' });
        expect((await renameEverywhere(mockHolder, 'Alan', 'Al', { selfId: (await user('Alan'))._id })).tournamentRecords).toBe(3);
        expect(await r1()).toMatchObject({
            players: ['Al', 'Bea', 'Cy'], creatorUsername: 'Al', cut: { winner: 'Al', participants: ['Al', 'Bea', 'Cy'] }
        });
        expect((await r1()).scoreboard.map((r) => r.username)).toEqual(['Bea', 'Al', 'Cy']);
        await mockHolder.users.updateOne({ username: 'Alan' }, { $set: { username: 'Al' } });
        const plan = await planMerge(mockHolder, { target: 'Bea', sources: ['Cy'] });
        expect(plan.tournamentRecords).toHaveLength(3);
        expect((await applyMerge(mockHolder, plan)).tournamentRecords).toBe(3);
        expect((await r1()).players).toEqual(['Al', 'Bea', 'Bea']);
        expect(await eraseAccount(mockHolder, await user('Bea'))).toMatchObject({ tournamentRecords: 3 });
        expect(await r1()).toMatchObject({ players: ['Al', '[deleted]', '[deleted]'], winners: ['[deleted]'], cut: { winner: 'Al', participants: ['Al', '[deleted]', '[deleted]'] } });
        expect((await r1()).scoreboard.map((r) => r.username)).toEqual(['[deleted]', 'Al', '[deleted]']);
    });

    test('(p) the one-off legacy session migration and the guarded block-list write on the real driver', async () => {
        if (!client) return;
        await seed();
        const { migrateLegacySessionTokens } = require('../admin/legacySessions');
        const { hashToken, verifySession } = require('../utils/sessionTokens');
        const users = mockHolder.users;
        await users.updateOne({ username: 'Bea' }, { $set: { sessionToken: 'legacy-device-one' } });
        await users.updateOne({ username: 'OldAlan' }, { $set: { sessionToken: 'legacy-device-two' } });
        expect(await migrateLegacySessionTokens({ users })).toMatchObject({ found: 2, accounts: 1, tombstones: 1, migrated: 0 });
        expect(await migrateLegacySessionTokens({ users }, { apply: true })).toMatchObject({ found: 2, migrated: 1, unset: 1, raced: 0 });
        const bea = await users.findOne({ username: 'Bea' });
        expect(bea.sessionToken).toBeUndefined();
        expect(bea.sessionTokens.map(e => e.hash)).toEqual([hashToken('legacy-device-one')]);
        expect(verifySession(bea, 'legacy-device-one')).not.toBeNull();
        expect((await users.findOne({ username: 'OldAlan' })).sessionToken).toBeUndefined();
        expect(await users.countDocuments({ sessionToken: { $exists: true } })).toBe(0);

        // blockUser's filter: matches below the cap, or when the name is listed already
        const { BLOCK_LIST_MAX } = require('../socket/safetyHandlers');
        await users.updateOne({ username: 'Cy' }, { $set: { blockedUsers: Array.from({ length: BLOCK_LIST_MAX }, (_, i) => `p${i}`) } });
        const guard = (name) => ({ username: 'Cy', $or: [{ [`blockedUsers.${BLOCK_LIST_MAX - 1}`]: { $exists: false } }, { blockedUsers: name }] });
        expect((await users.updateOne(guard('Bea'), { $addToSet: { blockedUsers: 'Bea' } })).matchedCount).toBe(0);
        expect((await users.updateOne(guard('p3'), { $addToSet: { blockedUsers: 'p3' } })).matchedCount).toBe(1);
        await users.updateOne({ username: 'Cy' }, { $pull: { blockedUsers: 'p0' } });
        expect((await users.updateOne(guard('Bea'), { $addToSet: { blockedUsers: 'Bea' } })).modifiedCount).toBe(1);
        expect((await users.findOne({ username: 'Cy' })).blockedUsers).toHaveLength(BLOCK_LIST_MAX);
    });

    test('Game history: the list reads each $or branch in completedAt order and merges them (no scan, no sort); the detail keeps the gameId index', async () => {
        if (!client) return;
        const gr = mockHolder.gameRecords;
        const { getGameHistory, getGameDetail, HISTORY_PAGE } = require('../socket/historyHandlers');
        const t0 = Date.parse('2026-11-01T00:00:00Z');
        const others = ['hx1', 'hx2', 'hx3', 'hx4', 'hx5', 'hx6'];
        await gr.insertMany(Array.from({ length: 900 }, (_, i) => {
            const o = [0, 1, 2, 3].map((k) => others[(i + k) % 6]);
            if (i % 9 === 0) o[(i / 9) % 4] = 'Hana';
            return { gameId: `hist${i}`, completedAt: new Date(t0 - i * 60000), team1Players: [o[0], o[2]], team2Players: [o[1], o[3]], team1Score: 1, team2Score: 2, ...(i % 2 ? {} : { plays: { v: 1, hands: [] } }) };
        }));
        // what the handlers really ask, explained
        const asked = [];
        const find = jest.spyOn(gr, 'find');
        const um = require('../game/GameManager');
        const who = jest.spyOn(um, 'getUserBySocketId').mockReturnValue({ username: 'Hana' });
        const s = { id: 'hist', emit: (ev, d) => asked.push([ev, d]) };
        await getGameHistory(s, {}, {});
        const first = asked[0][1];
        await getGameHistory(s, {}, { before: first.games[HISTORY_PAGE - 1].completedAt });
        await getGameDetail(s, {}, { gameId: 'hist0' });
        // (the driver's findOne goes through find)
        const asks = find.mock.calls.map(([f]) => f);
        const filters = asks.filter((f) => !f.gameId);
        const detailFilter = asks.find((f) => f.gameId);
        [find, who].forEach((x) => x.mockRestore());
        expect(first.games).toHaveLength(HISTORY_PAGE);
        expect(first.more).toBe(true);
        expect(filters).toHaveLength(2);
        for (const f of filters) {
            const e = await gr.find(f).sort({ completedAt: -1 }).limit(HISTORY_PAGE + 1).explain('executionStats');
            const stages = planOf(e);
            expect(stages.map((st) => st.stage)).not.toEqual(expect.arrayContaining(['COLLSCAN']));
            expect(stages.some((st) => st.stage === 'SORT')).toBe(false);
            expect(stages.some((st) => st.stage === 'SORT_MERGE')).toBe(true);
            expect(stages.filter((st) => st.stage === 'IXSCAN').map((st) => st.indexName).sort()).toEqual(['history_team1_partial', 'history_team2_partial']);
            expect(e.executionStats.totalDocsExamined).toBeLessThanOrEqual(HISTORY_PAGE + 1);
        }
        const detail = planOf(await gr.find(detailFilter).limit(1).explain('queryPlanner'));
        expect(usesIndex(detail, 'gameId_1')).toBe(true);
        expect(detail.some((st) => st.stage === 'COLLSCAN' || /^history_/.test(st.indexName || ''))).toBe(false);
        await gr.deleteMany({ gameId: /^hist/ });
    });

    test('(s) badges on the real driver: Chemistry\'s query by the stats\' bucket on the teamNPlayers multikey indexes, the backfill\'s, a concurrent guarded grant', async () => {
        if (!client) return;
        const badgeAwards = require('../socket/badgeAwards');
        const backfill = require('../admin/badgeBackfill');
        const gr = mockHolder.gameRecords;
        const names = { 1: 'Alan', 2: 'Bea', 3: 'Cy', 4: 'Dot' };
        const at = new Date('2026-10-01T00:00:00Z');
        const rec = (gameId, extra) => ({ gameId, completedAt: at, team1Score: 100, team2Score: 520, team1Players: ['Alan', 'Cy'], team2Players: ['Bea', 'Dot'], ...extra });
        await gr.insertMany([
            // the opponents won with Bea's /help: Alan and Cy still count
            rec('b-opp', { withBots: true, statsDeltas: { bucket: 'stats', byPosition: {}, names, bucketByPosition: { 2: 'botStats' } } }),
            // Cy's /help moved her seat: not for the pair
            rec('b-own', { withBots: true, statsDeltas: { bucket: 'stats', byPosition: {}, names, bucketByPosition: { 3: 'botStats' } } }),
            rec('b-bot', { withBots: true, statsDeltas: { bucket: 'botStats', byPosition: {}, names } }),
            rec('b-human', { statsDeltas: { bucket: 'stats', byPosition: {}, names } })
        ]);
        // with the seed's g0 (Alan/Cy, before statsDeltas, not withBots)
        expect(await badgeAwards.gamesTogether(gr, 'Alan', 'Cy')).toBe(3);
        expect(await badgeAwards.gamesTogether(gr, 'Bea', 'Dot')).toBe(2);
        const idx = (await gr.indexes()).map((i) => i.name);
        expect(idx).toEqual(expect.arrayContaining(['team1Players_1', 'team2Players_1']));
        // the planner uses the multikey indexes for both $or branches (no collection scan)
        const q = { $or: [{ $and: [{ team1Players: 'Alan' }, { team1Players: 'Cy' }] }, { $and: [{ team2Players: 'Alan' }, { team2Players: 'Cy' }] }] };
        const stages = planOf(await gr.find(q).explain('queryPlanner'));
        expect(stages.some((st) => st.stage === 'COLLSCAN')).toBe(false);
        expect(usesIndex(stages, 'team1Players_1')).toBe(true);
        expect(usesIndex(stages, 'team2Players_1')).toBe(true);
        const spy = jest.spyOn(gr, 'countDocuments');
        await badgeAwards.gamesTogether(gr, 'Alan', 'Cy');
        const [filter] = spy.mock.calls[0];
        spy.mockRestore();
        const real = planOf(await gr.find(filter).explain('queryPlanner'));
        expect(real.some((st) => st.stage === 'COLLSCAN')).toBe(false);
        expect(usesIndex(real, 'team1Players_1') && usesIndex(real, 'team2Players_1')).toBe(true);

        // the backfill's read: the score badges by seat
        const p = await backfill.plan(mockHolder);
        const by = (u) => p.awards.filter((a) => a.username === u).map((a) => a.id).sort();
        // Dot's seat stayed human in b-opp: 500 + 400; Bea's 500 was /help's
        expect(by('Dot')).toEqual(['five-hundred', 'four-hundred']);
        expect(by('Bea')).toEqual(['five-hundred', 'four-hundred']); // from b-human, where her seat counts

        // ten concurrent guarded grants of one badge store it once
        const res = await Promise.all(Array.from({ length: 10 }, () => badgeAwards.grant(mockHolder.users, 'Eve', ['felted'], { at })));
        expect(res.flat()).toEqual(['felted']);
        expect((await mockHolder.users.findOne({ username: 'Eve' })).badges).toHaveLength(1);
    });
});
