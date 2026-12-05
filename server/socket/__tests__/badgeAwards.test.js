/**
 * Badges, end to end on the server (socket/badgeAwards.js, the record
 * builder and the stats chain in profileHandlers, admin/badgeBackfill.js):
 * a finished game's record carries each human seat's badges, the stats
 * chain awards them once (and the lifetime ones the new totals reach),
 * tells each player who is online and shows badges, and a profile reply
 * lists only what that player earned. Bot games and assisted wins earn
 * nothing. Every emit is checked against the socket contract.
 */

const { createMemoryDb } = require('../../testUtils/memoryDb');

const mockDb = { current: null };
jest.mock('../../database', () => ({
    getUsersCollection: () => mockDb.current.users,
    getGameRecordsCollection: () => mockDb.current.gameRecords,
    getReportsCollection: () => mockDb.current.reports
}));

const gameManager = require('../../game/GameManager');
const profile = require('../profileHandlers');
const badgeAwards = require('../badgeAwards');
const badges = require('../../game/badges');
const backfill = require('../../admin/badgeBackfill');
const { planMerge, applyMerge } = require('../../admin/accountMerge');
const shutdownMod = require('../../utils/shutdown');
const rateLimiter = require('../rateLimiter');
const { defaultAssist } = require('../../game/assistState');
const { makeIo, makeSocket } = require('../../testUtils/gameDriver');
const { authLogger, logger, gameLogger, socketLogger } = require('../../utils/logger');

const HUMANS = { 1: 'Ann', 2: 'Ben', 3: 'Cat', 4: 'Dan' };
const users = () => mockDb.current.users;
const records = () => mockDb.current.gameRecords;
const userDoc = (name) => users().docs.find((d) => d.username === name);
const badgeIds = (name) => (userDoc(name)?.badges || []).map((b) => b.id);

let log;
let io;
let gameNo = 0;

/**
 * A finished game: Ann/Cat (team 1) against Ben/Dan. `track` edits the
 * badge tracker, `bots` seats native bots, `help` sets counted /help uses.
 */
function finishedGame({ score = { team1: 250, team2: 150 }, bots = [], help = {}, track = () => {}, tricks = [5, 5, 5, 5], sets = [1, 1] } = {}) {
    const seats = [1, 2, 3, 4].map((pos) => (bots.includes(pos)
        ? { position: pos, controller: 'bot', ownerUsername: null }
        : { position: pos, controller: 'human', ownerUsername: HUMANS[pos] }));
    const assist = defaultAssist();
    for (const [pos, n] of Object.entries(help)) Object.assign(assist[pos], { user: HUMANS[pos], help: n, lastHelpKey: `k${n}` });
    const badgeTrack = badges.newTrack();
    track(badgeTrack);
    return {
        gameId: `g-${++gameNo}`,
        score,
        assist,
        badgeTrack,
        seatList: () => seats,
        seat: (pos) => seats[pos - 1],
        getOriginalPlayer: (pos) => ({ username: bots.includes(pos) ? `🤖 Bot${pos}` : HUMANS[pos] }),
        handStats: { totalHands: 13, team1Sets: sets[0], team2Sets: sets[1], team1SetPoints: 20, team2SetPoints: 20 },
        playerStats: Object.fromEntries(tricks.map((t, i) => [i + 1, { totalBids: 5, totalTricks: t, setsCaused: 0, totalHSI: 300 }]))
    };
}

/** A signed-in player's live socket, with or without the cap. */
function online(username, { cap = true } = {}) {
    const socket = makeSocket(`sock-${username}`, log, io);
    socket.data.client = { client: 'web', version: '1', build: null, caps: cap ? ['badges'] : [] };
    gameManager.registerUser(socket.id, username);
    return socket;
}
const awardedTo = (socket) => log.filter((l) => l.to === `self:${socket.id}` && l.event === 'badgesAwarded').map((l) => l.data);

beforeEach(() => {
    log = [];
    io = makeIo(log);
    badgeAwards.setIo(io);
    gameManager.deletedUsernames.clear();
    gameManager.currentUsers = [];
    shutdownMod._resetShutdownStateForTests();
    profile._resetCachesForTests();
    profile._setStatsRetryDelaysForTests([1, 1, 1, 1, 1]);
    mockDb.current = createMemoryDb({ users: Object.values(HUMANS).map((username) => ({ username })) });
    for (const l of [authLogger, logger, gameLogger, socketLogger]) {
        for (const m of ['info', 'debug', 'warn', 'error']) jest.spyOn(l, m).mockImplementation(() => {});
    }
});

afterEach(() => {
    gameManager.currentUsers = [];
    jest.restoreAllMocks();
    profile._setStatsRetryDelaysForTests();
    shutdownMod._resetShutdownStateForTests();
});
afterAll(() => rateLimiter.shutdown());

describe('the record', () => {
    test('each human seat\'s badges and over-trumped count, by position', () => {
        const r = profile.buildGameEndRecord(finishedGame({
            score: { team1: 510, team2: -30 },
            track: (t) => { t.byPos[2].ot = 3; t.byPos[1].bigBid = 1; }
        }));
        expect(r.statsDeltas.badges).toEqual({
            1: ['five-hundred', 'four-hundred', 'go-big-or-go-home'],
            2: ['felted'],
            3: ['five-hundred', 'four-hundred'],
            4: ['felted']
        });
        expect(r.statsDeltas.overtrumped).toEqual({ 2: 3 });
    });

    test('a game that earned nothing carries neither key', () => {
        const r = profile.buildGameEndRecord(finishedGame());
        expect(r.statsDeltas).not.toHaveProperty('badges');
        expect(r.statsDeltas).not.toHaveProperty('overtrumped');
    });

    test('a bot game earns nothing (the leaderboard\'s rule)', () => {
        const r = profile.buildGameEndRecord(finishedGame({ score: { team1: 510, team2: -30 }, bots: [4], track: (t) => { t.byPos[1].ot = 9; } }));
        expect(r.statsDeltas.bucket).toBe('botStats');
        expect(r.statsDeltas).not.toHaveProperty('badges');
        expect(r.statsDeltas).not.toHaveProperty('overtrumped');
    });

    test('a seat /help moved to the bot stats earns nothing; the other seats still do', () => {
        const r = profile.buildGameEndRecord(finishedGame({ score: { team1: 510, team2: 100 }, help: { 1: 4 }, track: (t) => { t.byPos[1].ot = 2; t.byPos[3].ot = 1; } }));
        expect(r.statsDeltas.bucketByPosition).toEqual({ 1: 'botStats' });
        expect(r.statsDeltas.badges).toEqual({ 3: ['five-hundred', 'four-hundred'] });
        expect(r.statsDeltas.overtrumped).toEqual({ 3: 1 });
    });
});

describe('Graduate in any bucket (owner 2026-11-28)', () => {
    /** Seat 1 kept the tutorial on through every move (Ann). */
    const tutorialSeat = (t) => {
        badges.noteBid(t, 1, true, { key: 'k', tutorial: true, bid: '1' });
        t.byPos[1].ot = 4;
        t.byPos[1].bigBid = 1;
    };
    const withTutorial = (g) => {
        Object.assign(g.assist[1], { user: 'Ann', tutorial: true, tutorialEver: true });
        return g;
    };

    test('a bot game: Graduate only, nothing else, no over-trumps', () => {
        const r = profile.buildGameEndRecord(withTutorial(finishedGame({ score: { team1: 510, team2: -30 }, bots: [2, 4], track: tutorialSeat })));
        expect(r.statsDeltas.bucket).toBe('botStats');
        expect(r.statsDeltas.badges).toEqual({ 1: ['graduate'] });
        expect(r.statsDeltas).not.toHaveProperty('overtrumped');
    });

    test('a human game the tutorial seat won (moved to the bot stats): Graduate only for it; the others keep theirs', () => {
        const r = profile.buildGameEndRecord(withTutorial(finishedGame({ score: { team1: 510, team2: -30 }, track: tutorialSeat })));
        expect(r.statsDeltas.bucketByPosition).toEqual({ 1: 'botStats' });
        expect(r.statsDeltas.badges).toEqual({ 1: ['graduate'], 2: ['felted'], 3: ['five-hundred', 'four-hundred'], 4: ['felted'] });
        expect(r.statsDeltas).not.toHaveProperty('overtrumped');
    });

    test('a human game the tutorial seat lost: everything it earned, Graduate included', () => {
        const r = profile.buildGameEndRecord(withTutorial(finishedGame({ score: { team1: -30, team2: 200 }, track: tutorialSeat })));
        expect(r.statsDeltas.bucketByPosition).toBeUndefined();
        // (one human bid noted and no fault: a faultless game too)
        expect(r.statsDeltas.badges[1]).toEqual(['felted', 'go-big-or-go-home', 'graduate']);
        expect(r.statsDeltas.faultless).toEqual({ 1: 1 });
        expect(r.statsDeltas.overtrumped).toEqual({ 1: 4 });
    });

    test('the award: a bot-bucket seat gets its Graduate and never a lifetime badge or another badge on its record', async () => {
        await users().updateOne({ username: 'Ann' }, { $set: { stats: { gamesPlayed: 120 }, botStats: { gamesPlayed: 5 }, badgeProgress: { overtrumped: 80, helpTaken: 9, helpIgnored: 9, faultless: 9 } } });
        const socket = online('Ann');
        const record = {
            gameId: 'g-grad',
            completedAt: new Date('2026-11-28T10:00:00Z'),
            statsDeltas: { bucket: 'botStats', byPosition: {}, names: { 1: 'Ann', 3: 'Cat' }, badges: { 1: ['felted', 'graduate'], 3: ['five-hundred'] } }
        };
        const out = await badgeAwards.awardRecord(record, { users: users(), gameRecords: records() });
        expect(out).toEqual({ awards: [{ username: 'Ann', badges: ['graduate'] }], failed: [] });
        expect(badgeIds('Ann')).toEqual(['graduate']);
        expect(badgeIds('Cat')).toEqual([]);
        badgeAwards.notify(out.awards, record.gameId);
        expect(awardedTo(socket)).toEqual([{ gameId: 'g-grad', badges: [{ id: 'graduate', name: 'Graduate', description: 'Finished a game with the tutorial on.' }] }]);
        // a replay awards nothing
        expect(await badgeAwards.awardRecord(record, { users: users(), gameRecords: records() })).toEqual({ awards: [], failed: [] });
    });

    test('the whole chain for a bot game: the stats go to botStats and Graduate is awarded once', async () => {
        const game = withTutorial(finishedGame({ bots: [2, 4], track: tutorialSeat }));
        await profile.recordGameStats(game);
        expect(userDoc('Ann').botStats.gamesPlayed).toBe(1);
        expect(badgeIds('Ann')).toEqual(['graduate']);
        expect(records().docs.find((d) => d.gameId === game.gameId).statsPending).toBeUndefined();
        await profile.recordGameStats(game);
        expect(badgeIds('Ann')).toEqual(['graduate']);
    });
});

describe('the award', () => {
    test('a game end awards each seat once, tells who is online with the cap, and a replay awards nothing', async () => {
        const ann = online('Ann');
        const ben = online('Ben', { cap: false });
        const game = finishedGame({ score: { team1: 510, team2: -30 } });
        await profile.recordGameStats(game);

        expect(badgeIds('Ann')).toEqual(['five-hundred', 'four-hundred']);
        expect(badgeIds('Cat')).toEqual(['five-hundred', 'four-hundred']);
        expect(badgeIds('Ben')).toEqual(['felted']);
        expect(userDoc('Ann').badges[0]).toMatchObject({ id: 'five-hundred', gameId: game.gameId });
        expect(userDoc('Ann').badges[0].at).toBeInstanceOf(Date);
        // Ann is told; Ben's client does not show badges; Cat and Dan are offline
        expect(awardedTo(ann)).toEqual([{
            gameId: game.gameId,
            badges: [
                { id: 'five-hundred', name: '500', description: 'Scored 500 points in a game.' },
                { id: 'four-hundred', name: '400', description: 'Scored 400 points in a game.' }
            ]
        }]);
        expect(awardedTo(ben)).toEqual([]);
        expect(log.filter((l) => l.event === 'badgesAwarded')).toHaveLength(1);

        // The same record again (a replay / the pending-stats resume)
        const stored = records().docs.find((d) => d.gameId === game.gameId);
        expect(await badgeAwards.awardForRecord(stored, { users: users(), gameRecords: records() })).toEqual([]);
        expect(badgeIds('Ann')).toEqual(['five-hundred', 'four-hundred']);
    });

    test('a badge already held is not awarded or announced again', async () => {
        const ann = online('Ann');
        await profile.recordGameStats(finishedGame({ score: { team1: 420, team2: 100 } }));
        await profile.recordGameStats(finishedGame({ score: { team1: 520, team2: 100 } }));
        expect(badgeIds('Ann')).toEqual(['four-hundred', 'five-hundred']);
        expect(awardedTo(ann).map((d) => d.badges.map((b) => b.id))).toEqual([['four-hundred'], ['five-hundred']]);
    });

    test('a bot game awards nothing and counts no over-trump', async () => {
        const ann = online('Ann');
        await profile.recordGameStats(finishedGame({ score: { team1: 510, team2: -30 }, bots: [2, 4], track: (t) => { t.byPos[1].ot = 60; } }));
        expect(badgeIds('Ann')).toEqual([]);
        expect(userDoc('Ann').badgeProgress).toBeUndefined();
        expect(awardedTo(ann)).toEqual([]);
    });

    test('Child Labor: the over-trumped count adds up across human games to 50', async () => {
        await profile.recordGameStats(finishedGame({ track: (t) => { t.byPos[1].ot = 30; } }));
        expect(userDoc('Ann').badgeProgress).toEqual({ overtrumped: 30 });
        expect(badgeIds('Ann')).toEqual([]);
        await profile.recordGameStats(finishedGame({ track: (t) => { t.byPos[1].ot = 19; } }));
        expect(badgeIds('Ann')).toEqual([]);
        await profile.recordGameStats(finishedGame({ track: (t) => { t.byPos[1].ot = 1; } }));
        expect(userDoc('Ann').badgeProgress).toEqual({ overtrumped: 50 });
        expect(badgeIds('Ann')).toEqual(['child-labor']);
        expect(badgeIds('Cat')).toEqual([]);
    });

    test('Century: the 100th human game', async () => {
        await users().updateOne({ username: 'Ann' }, { $set: { stats: { gamesPlayed: 98 } } });
        await profile.recordGameStats(finishedGame());
        expect(badgeIds('Ann')).toEqual([]);
        await profile.recordGameStats(finishedGame());
        expect(userDoc('Ann').stats.gamesPlayed).toBe(100);
        expect(badgeIds('Ann')).toEqual(['century']);
        expect(badgeIds('Ben')).toEqual([]);
    });

    test('Chemistry: the 20th human game with the same partner (bot games and other partners do not count)', async () => {
        const base = { completedAt: new Date('2026-10-01T00:00:00Z'), team1Score: 100, team2Score: 90 };
        for (let i = 0; i < 18; i++) await records().insertOne({ ...base, gameId: `old-${i}`, team1Players: ['Ann', 'Cat'], team2Players: ['Ben', 'Zed'] });
        await records().insertOne({ ...base, gameId: 'old-bots', withBots: true, team1Players: ['Ann', 'Cat'], team2Players: ['Ben'] });
        await records().insertOne({ ...base, gameId: 'old-split', team1Players: ['Ann', 'Ben'], team2Players: ['Cat', 'Dan'] });
        await profile.recordGameStats(finishedGame());
        expect(badgeIds('Ann')).toEqual([]);
        await profile.recordGameStats(finishedGame());
        expect(badgeIds('Ann')).toEqual(['chemistry']);
        expect(badgeIds('Cat')).toEqual(['chemistry']);
        expect(badgeIds('Ben')).toEqual([]);
        expect(await badgeAwards.gamesTogether(records(), 'Ann', 'Cat')).toBe(20);
        expect(await badgeAwards.gamesTogether(records(), 'Ben', 'Dan')).toBe(2);
    });

    test('a merged-away account and a deleted name are never awarded', async () => {
        await users().updateOne({ username: 'Ben' }, { $set: { mergedInto: 'Ann' } });
        const record = { gameId: 'g-x', statsDeltas: { bucket: 'stats', byPosition: {}, names: { 2: 'Ben', 4: '[deleted]' }, badges: { 2: ['felted'], 4: ['felted'] } } };
        expect(await badgeAwards.awardForRecord(record, { users: users(), gameRecords: records() })).toEqual([]);
        expect(badgeIds('Ben')).toEqual([]);
    });
});

describe('durability: a badge earned in a game is never lost', () => {
    /** users.updateOne that throws for a badge $push while `fail(update)` says so. */
    function failBadgeWrites(fail) {
        const coll = users();
        const orig = coll.updateOne.bind(coll);
        const calls = { badge: 0, failed: 0 };
        coll.updateOne = async (filter, update, opts) => {
            if (update?.$push?.badges) {
                calls.badge++;
                if (fail(filter, calls)) {
                    calls.failed++;
                    throw new Error('transient');
                }
            }
            return orig(filter, update, opts);
        };
        return { calls, restore: () => { coll.updateOne = orig; } };
    }
    const stored = (gameId) => records().docs.find((d) => d.gameId === gameId);

    test('a one-time failure of a badge write is retried like the stats', async () => {
        const ann = online('Ann');
        let once = true;
        const inject = failBadgeWrites((filter) => {
            if (filter.username !== 'Ann' || !once) return false;
            once = false;
            return true;
        });
        const game = finishedGame({ score: { team1: 510, team2: 150 } });
        await profile.recordGameStats(game);
        expect(inject.calls.failed).toBe(1);
        expect(badgeIds('Ann')).toEqual(['five-hundred', 'four-hundred']);
        expect(badgeIds('Cat')).toEqual(['five-hundred', 'four-hundred']);
        expect(awardedTo(ann).map((d) => d.badges.map((b) => b.id))).toEqual([['five-hundred', 'four-hundred']]);
        expect(stored(game.gameId).statsPending).toBeUndefined();
        expect(userDoc('Ann').stats.gamesPlayed).toBe(1);
    });

    test('one badge that keeps failing: the others go in, the player stays pending and the boot sweep finishes it', async () => {
        const inject = failBadgeWrites((filter) => filter.username === 'Ann' && filter['badges.id'].$ne === 'four-hundred');
        const game = finishedGame({ score: { team1: 510, team2: 150 } });
        await profile.recordGameStats(game);
        // retried to the end (1 + 5 retries), then given up for this run
        expect(inject.calls.failed).toBe(6);
        // the per-badge catch kept Ann's other badge, Cat got both
        expect(badgeIds('Ann')).toEqual(['five-hundred']);
        expect(badgeIds('Cat')).toEqual(['five-hundred', 'four-hundred']);
        expect(stored(game.gameId).statsPending).toEqual([{ position: 1, username: 'Ann' }]);

        // the next boot: the database answers again
        inject.restore();
        expect(await profile.resumePendingGameStats()).toEqual({ records: 1, failed: 0 });
        expect(badgeIds('Ann')).toEqual(['five-hundred', 'four-hundred']);
        expect(stored(game.gameId).statsPending).toBeUndefined();
        // the stats guard kept the re-run from counting twice
        expect(userDoc('Ann').stats.gamesPlayed).toBe(1);
        expect(await profile.resumePendingGameStats()).toEqual({ records: 0, failed: 0 });
    });

    test('a crash after the stats and before the award: the record is still pending, the boot sweep awards once', async () => {
        // the process "dies" inside the award: it never returns
        const hang = jest.spyOn(badgeAwards, 'awardAndNotify').mockImplementation(() => new Promise(() => {}));
        const game = finishedGame({ score: { team1: 510, team2: 150 } });
        profile.recordGameStats(game);
        for (let i = 0; i < 50 && hang.mock.calls.length === 0; i++) await new Promise((r) => setImmediate(r));
        expect(hang).toHaveBeenCalledTimes(1);
        // at the award the stats are in and the record is NOT marked yet
        expect(userDoc('Ann').stats.gamesPlayed).toBe(1);
        expect(stored(game.gameId).statsPending).toHaveLength(4);
        expect(badgeIds('Ann')).toEqual([]);

        // the next process
        hang.mockRestore();
        profile._resetCachesForTests();
        expect(await profile.resumePendingGameStats()).toEqual({ records: 1, failed: 0 });
        for (const name of ['Ann', 'Cat']) expect(badgeIds(name)).toEqual(['five-hundred', 'four-hundred']);
        expect(stored(game.gameId).statsPending).toBeUndefined();
        expect(userDoc('Ann').stats.gamesPlayed).toBe(1);
    });

    test('an award that cannot run at all keeps every player pending', async () => {
        // awardAndNotify's own catch (the award threw outside a player's)
        jest.spyOn(badgeAwards, 'awardAndNotify').mockResolvedValueOnce({ awards: [], failed: null });
        const game = finishedGame({ score: { team1: 510, team2: 150 } });
        await profile.recordGameStats(game);
        expect(stored(game.gameId).statsPending).toHaveLength(4);
        expect(await profile.resumePendingGameStats()).toEqual({ records: 1, failed: 0 });
        expect(badgeIds('Ann')).toEqual(['five-hundred', 'four-hundred']);
    });
});

describe('Chemistry counts a game when both partners\' seats are human-bucket', () => {
    const base = { completedAt: new Date('2026-10-01T00:00:00Z'), team1Score: 100, team2Score: 300 };
    const sd = (extra = {}) => ({ statsDeltas: { bucket: 'stats', byPosition: {}, names: { 1: 'Ann', 2: 'Ben', 3: 'Cat', 4: 'Dan' }, ...extra } });

    test('an opponent\'s /help win keeps it; a partner /help moved, a bot game or an old withBots record does not', async () => {
        // the opponents (Ben/Dan) won with Ben's /help: Ann and Cat still played a human game together
        await records().insertOne({ ...base, gameId: 'opp-help', withBots: true, assistedTeams: [2], team1Players: ['Ann', 'Cat'], team2Players: ['Ben', 'Dan'], ...sd({ bucketByPosition: { 2: 'botStats' } }) });
        // Cat won with /help: her seat went to botStats, so not for the pair
        await records().insertOne({ ...base, gameId: 'own-help', withBots: true, assistedTeams: [1], team1Players: ['Ann', 'Cat'], team2Players: ['Ben', 'Dan'], ...sd({ bucketByPosition: { 3: 'botStats' } }) });
        await records().insertOne({ ...base, gameId: 'bot-game', withBots: true, team1Players: ['Ann', 'Cat'], team2Players: ['Ben'], ...sd({ bucket: 'botStats' }) });
        await records().insertOne({ ...base, gameId: 'old-bots', withBots: true, team1Players: ['Ann', 'Cat'], team2Players: ['Ben'] });
        await records().insertOne({ ...base, gameId: 'old-human', team1Players: ['Ann', 'Cat'], team2Players: ['Ben', 'Dan'] });
        expect(await badgeAwards.gamesTogether(records(), 'Ann', 'Cat')).toBe(2);
        // the assisted winners' own pair counts nothing from those two games
        expect(await badgeAwards.gamesTogether(records(), 'Ben', 'Dan')).toBe(2);
    });

    test('the 20th game together can be one the opponents won with /help', async () => {
        for (let i = 0; i < 19; i++) await records().insertOne({ ...base, gameId: `h-${i}`, team1Players: ['Ann', 'Cat'], team2Players: ['Ben', 'Dan'], ...sd() });
        const game = finishedGame({ score: { team1: 100, team2: 300 }, help: { 2: 4 } });
        const record = profile.buildGameEndRecord(game);
        expect(record.withBots).toBe(true);
        expect(record.statsDeltas.bucketByPosition).toEqual({ 2: 'botStats' });
        await profile.recordGameStats(game);
        expect(badgeIds('Ann')).toEqual(['chemistry']);
        expect(badgeIds('Cat')).toEqual(['chemistry']);
        expect(badgeIds('Ben')).toEqual([]);
    });
});

describe('the toast lists one game\'s badges in the profile\'s (catalog) order', () => {
    test('whatever order the record and the lifetime checks give them', async () => {
        const ann = online('Ann');
        await users().updateOne({ username: 'Ann' }, { $set: { stats: { gamesPlayed: 99 } } });
        // the record lists them out of catalog order; Century (lifetime) comes before go-big-or-go-home in the catalog
        const record = { gameId: 'g-order', completedAt: new Date(), statsDeltas: { bucket: 'stats', byPosition: {}, names: { 1: 'Ann' }, badges: { 1: ['hammer-time', 'felted', 'go-big-or-go-home', 'five-hundred', 'four-hundred'] } } };
        await users().updateOne({ username: 'Ann' }, { $set: { 'stats.gamesPlayed': 100 } });
        await badgeAwards.awardAndNotify(record, { users: users(), gameRecords: records() });
        const order = badges.BADGE_IDS;
        const sent = awardedTo(ann)[0].badges.map((b) => b.id);
        expect(sent).toEqual(['five-hundred', 'four-hundred', 'felted', 'century', 'go-big-or-go-home', 'hammer-time']);
        expect([...sent].sort((a, b) => order.indexOf(a) - order.indexOf(b))).toEqual(sent);
        // the profile (same `at`) lists them the same way
        expect(badges.publicBadges(userDoc('Ann').badges).map((b) => b.id)).toEqual(sent);
    });
});

describe('the profile', () => {
    const reply = (socket, event) => log.filter((l) => l.to === `self:${socket.id}` && l.event === event).pop()?.data;

    test('badges on the own and on a player\'s profile, only for a client with the cap, only the earned ones', async () => {
        await users().updateOne({ username: 'Ann' }, { $set: { badges: [{ id: 'felted', at: new Date('2026-11-20T10:00:00Z'), gameId: 'g' }] } });
        const ann = online('Ann');
        await profile.getProfile(ann, io, {});
        expect(reply(ann, 'profileResponse').badges).toEqual([
            { id: 'felted', name: 'Felted', description: 'Ended a game with a negative score.', at: '2026-11-20T10:00:00.000Z' }
        ]);
        const cat = online('Cat');
        await profile.getPlayerProfile(cat, io, { username: 'Ann' });
        expect(reply(cat, 'playerProfileResponse').badges.map((b) => b.id)).toEqual(['felted']);
        await profile.getPlayerProfile(cat, io, { username: 'Ben' });
        expect(reply(cat, 'playerProfileResponse').badges).toEqual([]);

        const legacy = online('Dan', { cap: false });
        await profile.getPlayerProfile(legacy, io, { username: 'Ann' });
        expect(reply(legacy, 'playerProfileResponse')).not.toHaveProperty('badges');
    });
});

describe('the backfill (admin/badgeBackfill.js)', () => {
    const rec = (gameId, completedAt, t1, s1, t2, s2, extra = {}) => ({ gameId, completedAt: new Date(completedAt), team1Players: t1, team1Score: s1, team2Players: t2, team2Score: s2, ...extra });

    test('500, 400 and Felted from the human records, dated by the first game; Century from the stats; nothing twice', async () => {
        await records().insertOne(rec('a', '2026-10-02T00:00:00Z', ['Ann', 'Cat'], 430, ['Ben', 'Dan'], -40));
        await records().insertOne(rec('b', '2026-10-01T00:00:00Z', ['Ann', 'Ben'], 505, ['Cat', 'Dan'], 120));
        await records().insertOne(rec('bots', '2026-09-01T00:00:00Z', ['Dan'], 900, ['Cat'], -500, { withBots: true }));
        await records().insertOne(rec('gone', '2026-09-02T00:00:00Z', ['[deleted]', 'Zed'], 600, ['Cat', 'Dan'], 50));
        await users().updateOne({ username: 'Dan' }, { $set: { stats: { gamesPlayed: 100 } } });
        await users().updateOne({ username: 'Ann' }, { $set: { badges: [{ id: 'four-hundred', at: new Date('2026-01-01T00:00:00Z') }] } });

        const p = await backfill.plan({ users: users(), gameRecords: records() }, { now: new Date('2026-11-25T00:00:00Z') });
        expect(p.records).toBe(3);
        expect(p.skipped).toEqual(['Zed']);
        expect(p.awards.map((a) => `${a.username}:${a.id}`)).toEqual([
            'Ann:five-hundred', 'Ben:felted', 'Ben:five-hundred', 'Ben:four-hundred', 'Cat:four-hundred', 'Dan:century', 'Dan:felted'
        ]);
        // dated by the first game that earned it
        expect(p.awards.find((a) => a.username === 'Ben' && a.id === 'four-hundred')).toMatchObject({ gameId: 'b', at: new Date('2026-10-01T00:00:00Z') });
        // a read-only plan writes nothing
        expect(badgeIds('Ben')).toEqual([]);

        expect(await backfill.apply({ users: users() }, p.awards)).toEqual({ awarded: 7, already: 0, counted: 0 });
        expect(badgeIds('Ann')).toEqual(['four-hundred', 'five-hundred']);
        expect(userDoc('Ann').badges[0].at).toEqual(new Date('2026-01-01T00:00:00Z'));
        expect(badgeIds('Dan').sort()).toEqual(['century', 'felted']);
        // again: nothing left to plan, and applying the old plan gives nothing twice
        expect((await backfill.plan({ users: users(), gameRecords: records() })).awards).toEqual([]);
        expect(await backfill.apply({ users: users() }, p.awards)).toEqual({ awarded: 0, already: 7, counted: 0 });
    });

    test('Chemistry from 20 recorded human games with the same partner', async () => {
        for (let i = 0; i < 20; i++) await records().insertOne(rec(`c-${i}`, `2026-10-${String(i + 1).padStart(2, '0')}T00:00:00Z`, ['Ann', 'Cat'], 100, ['Ben', 'Dan'], 90));
        await records().insertOne(rec('c-swap', '2026-11-01T00:00:00Z', ['Ann', 'Ben'], 100, ['Cat', 'Dan'], 90));
        const p = await backfill.plan({ users: users(), gameRecords: records() });
        expect(p.awards.map((a) => `${a.username}:${a.id}`)).toEqual(['Ann:chemistry', 'Ben:chemistry', 'Cat:chemistry', 'Dan:chemistry']);
        expect(p.awards[0]).toMatchObject({ gameId: 'c-19' });
    });
});

describe('the backfill by the stats\' bucket', () => {
    const rec = (gameId, t1, s1, t2, s2, extra = {}) => ({ gameId, completedAt: new Date('2026-10-01T00:00:00Z'), team1Players: t1, team1Score: s1, team2Players: t2, team2Score: s2, ...extra });
    const sd = (extra = {}) => ({ statsDeltas: { bucket: 'stats', byPosition: {}, names: { 1: 'Ann', 2: 'Ben', 3: 'Cat', 4: 'Dan' }, ...extra } });

    test('an opponent\'s /help win still counts for the other team (score badges and Chemistry); a moved seat and a bot game do not', async () => {
        // Ben won with /help (his seat botStats): Ann and Cat are Felted and played together
        for (let i = 0; i < 20; i++) {
            await records().insertOne(rec(`o-${i}`, ['Ann', 'Cat'], i === 0 ? -20 : 100, ['Ben', 'Dan'], 520, { withBots: true, assistedTeams: [2], ...sd({ bucketByPosition: { 2: 'botStats' } }) }));
        }
        await records().insertOne(rec('bots', ['Ann', 'Cat'], 900, ['Ben'], 10, { withBots: true, ...sd({ bucket: 'botStats' }) }));
        const p = await backfill.plan({ users: users(), gameRecords: records() });
        expect(p.records).toBe(20);
        expect(p.awards.map((a) => `${a.username}:${a.id}`)).toEqual([
            'Ann:chemistry', 'Ann:felted', 'Cat:chemistry', 'Cat:felted',
            // Dan's seat stayed human (his partner Ben was the one moved): his 500s count, Ben's do not; no Chemistry for them
            'Dan:five-hundred', 'Dan:four-hundred'
        ]);
    });
});

describe('Life Raft (owner 2026-12-04)', () => {
    const carried = (pos, n) => (t) => { t.byPos[pos].cr = n; };
    const ids = (socket) => awardedTo(socket).flatMap((d) => d.badges.map((b) => b.id));

    test('a human game with 3 carried hands awards it once, privately, to that player only', async () => {
        const cat = online('Cat');
        const ann = online('Ann');
        await profile.recordGameStats(finishedGame({ track: carried(3, 3) }));
        expect(badgeIds('Cat')).toEqual(['life-raft']);
        expect(ids(cat)).toEqual(['life-raft']);
        expect(badgeIds('Ann')).toEqual([]);
        expect(ids(ann)).toEqual([]);
        // a second game never awards it twice
        await profile.recordGameStats(finishedGame({ track: carried(3, 4) }));
        expect(badgeIds('Cat')).toEqual(['life-raft']);
        expect(ids(cat)).toEqual(['life-raft']);
    });

    test('2 carried hands in a game are not enough, and games never add up', async () => {
        await profile.recordGameStats(finishedGame({ track: carried(3, 2) }));
        await profile.recordGameStats(finishedGame({ track: carried(3, 2) }));
        expect(badgeIds('Cat')).toEqual([]);
        expect(userDoc('Cat').badgeProgress || {}).toEqual({});
    });

    test('a bot game earns nothing; a seat /help moved to the bot stats earns nothing', async () => {
        const r = profile.buildGameEndRecord(finishedGame({ bots: [2], track: carried(3, 5) }));
        expect(r.statsDeltas.bucket).toBe('botStats');
        expect(r.statsDeltas).not.toHaveProperty('badges');
        const moved = profile.buildGameEndRecord(finishedGame({ help: { 3: 4 }, track: (t) => { t.byPos[3].cr = 3; t.byPos[2].cr = 3; } }));
        expect(moved.statsDeltas.bucketByPosition).toEqual({ 3: 'botStats' });
        expect(moved.statsDeltas.badges).toEqual({ 2: ['life-raft'] });
        await profile.recordGameStats(finishedGame({ bots: [2], track: carried(3, 5) }));
        expect(badgeIds('Cat')).toEqual([]);
    });

    describe('the backfill, from the scorecard and the play history (games since 2026-11-28)', () => {
        const playHistory = require('../../game/playHistory');
        const CARDS = { 1: { suit: 'spades', rank: 'A' }, 2: { suit: 'hearts', rank: '2' }, 3: { suit: 'diamonds', rank: '3' }, 4: { suit: 'clubs', rank: '4' } };
        // a 4-card hand: Ann (1) bid 1 took 2, Cat (3) bid 2 took 1: team 1 made 3 of 3, Cat carried
        const ROW = (handNo) => ({ handNo, handSize: 4, bids: ['1', '0', '2', '0'], took: [2, 1, 1, 0], points: [31, 1], scores: [0, 0], faults: [], set: [false, false] });
        const WINNERS = [1, 1, 2, 3];
        /** A stored record whose hands are ROW; `bot` marks a seat's bid ('b') or a card ('c') a bot made in hand `botHand`. */
        function record(gameId, { hands = 3, bot = null, botHand = 1, sd = {} } = {}) {
            const track = playHistory.newTrack();
            const scorecard = [];
            for (let n = 1; n <= hands; n++) {
                for (const p of [1, 2, 3, 4]) playHistory.noteBid(track, p, !(bot?.kind === 'b' && bot.pos === p && n === botHand));
                for (const [i, winner] of WINNERS.entries()) {
                    for (const p of [1, 2, 3, 4]) playHistory.notePlay(track, p, !(bot?.kind === 'c' && bot.pos === p && n === botHand && i === 2));
                    playHistory.noteTrick(track, { lead: 1, winner, cards: [1, 2, 3, 4].map((p) => CARDS[p]) });
                }
                playHistory.noteHand(track, n);
                scorecard.push(ROW(n));
            }
            return {
                gameId, completedAt: new Date('2026-12-01T00:00:00Z'), team1Players: ['Ann', 'Cat'], team1Score: 100, team2Players: ['Ben', 'Dan'], team2Score: 50,
                scorecard, plays: { v: 1, hands: track.hands },
                statsDeltas: { bucket: 'stats', byPosition: {}, names: { 1: 'Ann', 2: 'Ben', 3: 'Cat', 4: 'Dan' }, ...sd }
            };
        }
        const plan = async () => (await backfill.plan({ users: users(), gameRecords: records() })).awards.filter((a) => a.id === 'life-raft');

        test('3 carried hands in one recorded game: the carried player, dated by that game; read-only until applied, never twice', async () => {
            expect(backfill.lifeRaftSeats(record('x'))).toEqual([3]);
            await records().insertOne(record('p-1'));
            const awards = await plan();
            expect(awards).toEqual([{ username: 'Cat', id: 'life-raft', at: new Date('2026-12-01T00:00:00Z'), gameId: 'p-1' }]);
            expect(badgeIds('Cat')).toEqual([]);
            expect(await backfill.apply({ users: users() }, awards)).toEqual({ awarded: 1, already: 0, counted: 0 });
            expect(badgeIds('Cat')).toEqual(['life-raft']);
            expect(await plan()).toEqual([]);
        });

        test('2 hands, a bot\'s bid or card in one of the 3, a seat in the bot bucket, a bot game, a record without the history: none', async () => {
            await records().insertOne(record('two', { hands: 2 }));
            await records().insertOne(record('bid', { bot: { kind: 'b', pos: 3 }, botHand: 2 }));
            await records().insertOne(record('card', { bot: { kind: 'c', pos: 3 }, botHand: 3 }));
            await records().insertOne(record('moved', { sd: { bucketByPosition: { 3: 'botStats' } } }));
            await records().insertOne(record('bots', { sd: { bucket: 'botStats' } }));
            const bare = record('bare');
            delete bare.plays;
            await records().insertOne(bare);
            const lost = record('lost');
            lost.plays.hands = lost.plays.hands.slice(0, 2);
            await records().insertOne(lost);
            expect(await plan()).toEqual([]);
            // a partner's bot card does not take it from the carried seat
            await records().insertOne(record('partner', { bot: { kind: 'c', pos: 1 } }));
            expect((await plan()).map((a) => `${a.username}:${a.gameId}`)).toEqual(['Cat:partner']);
        });
    });
});

describe('Teacher\'s Pet, Contrarian, Faultless: 5 in all (owner 2026-11-28)', () => {
    const ids = (socket) => awardedTo(socket).flatMap((d) => d.badges.map((b) => b.id));
    const help = (pet, contra = 0) => (t) => Object.assign(t.byPos[1], { pet, contra });
    const move = (t) => badges.noteBid(t, 1, true, { key: 'k', bid: '1' });

    test('4 is not enough, the 5th across games is; taken and ignored are counted apart', async () => {
        const ann = online('Ann');
        await profile.recordGameStats(finishedGame({ track: help(3, 1) }));
        await profile.recordGameStats(finishedGame({ track: help(1, 3) }));
        expect(userDoc('Ann').badgeProgress).toEqual({ helpTaken: 4, helpIgnored: 4 });
        expect(badgeIds('Ann')).toEqual([]);
        expect(ids(ann)).toEqual([]);
        await profile.recordGameStats(finishedGame({ track: help(1, 0) }));
        expect(badgeIds('Ann')).toEqual(['teachers-pet']);
        await profile.recordGameStats(finishedGame({ track: help(0, 1) }));
        expect(badgeIds('Ann')).toEqual(['teachers-pet', 'contrarian']);
        // past 5: not again
        await profile.recordGameStats(finishedGame({ track: help(6, 6) }));
        expect(ids(ann)).toEqual(['teachers-pet', 'contrarian']);
        expect(badgeIds('Ben')).toEqual([]);
        // the private notice and the profile carry the badge, never a count
        expect(JSON.stringify(log)).not.toMatch(/helpTaken|helpIgnored|badgeProgress/);
    });

    test('5 in one game', async () => {
        await profile.recordGameStats(finishedGame({ track: help(5, 4) }));
        expect(badgeIds('Ann')).toEqual(['teachers-pet']);
        expect(userDoc('Ann').badges[0]).toMatchObject({ id: 'teachers-pet', gameId: `g-${gameNo}` });
    });

    test('Faultless: the 5th faultless game; a game with a fault does not count', async () => {
        const ann = online('Ann');
        for (let i = 0; i < 4; i++) await profile.recordGameStats(finishedGame({ track: move }));
        const fault = finishedGame({ track: move });
        fault.playerStats[1].setsCaused = 1;
        await profile.recordGameStats(fault);
        expect(userDoc('Ann').badgeProgress).toEqual({ faultless: 4 });
        expect(badgeIds('Ann')).toEqual([]);
        await profile.recordGameStats(finishedGame({ track: move }));
        expect(badgeIds('Ann')).toEqual(['faultless']);
        expect(ids(ann)).toEqual(['faultless']);
    });

    test('a retry or a replay of the record never counts twice', async () => {
        const game = finishedGame({ track: (t) => { help(4)(t); move(t); } });
        // the write lands and its reply is lost: the chain's retry finds the guard
        const real = users().updateOne.bind(users());
        let lost = false;
        const spy = jest.spyOn(users(), 'updateOne').mockImplementation(async (filter, update, ...rest) => {
            const res = await real(filter, update, ...rest);
            if (!lost && filter.username === 'Ann' && update.$inc) {
                lost = true;
                throw new Error('reply lost');
            }
            return res;
        });
        await profile.recordGameStats(game);
        spy.mockRestore();
        expect(lost).toBe(true);
        expect(userDoc('Ann').badgeProgress).toEqual({ helpTaken: 4, faultless: 1 });
        // the same game again, and its record still pending at a boot
        await profile.recordGameStats(game);
        await records().updateOne({ gameId: game.gameId }, { $set: { statsPending: [{ username: 'Ann', position: 1 }] } });
        await profile.resumePendingGameStats();
        expect(userDoc('Ann').badgeProgress).toEqual({ helpTaken: 4, faultless: 1 });
        expect(badgeIds('Ann')).toEqual([]);
    });

    test('a game with a native bot seat counts nothing, won or lost, with /help or the tutorial', async () => {
        const track = (t) => { help(5, 5)(t); move(t); t.byPos[1].ot = 3; };
        await profile.recordGameStats(finishedGame({ bots: [2], track }));
        await profile.recordGameStats(finishedGame({ bots: [2], help: { 1: 4 }, track }));
        await profile.recordGameStats(finishedGame({ bots: [2], help: { 1: 4 }, score: { team1: 100, team2: 200 }, track }));
        expect(userDoc('Ann').botStats.gamesPlayed).toBe(3);
        expect(userDoc('Ann').badgeProgress).toBeUndefined();
        expect(badgeIds('Ann')).toEqual([]);
        for (const rec of records().docs) for (const key of ['helpTaken', 'helpIgnored', 'faultless']) expect(rec.statsDeltas).not.toHaveProperty(key);
    });

    test('a won human game with 4 counted helps (stats to botStats) counts and awards the /help badges only (owner 2026-11-29)', async () => {
        const ann = online('Ann');
        // at every other lifetime threshold already: none may come from this game
        await users().updateOne({ username: 'Ann' }, { $set: { stats: { gamesPlayed: 100 }, badgeProgress: { overtrumped: 50, faultless: 5, helpTaken: 1 } } });
        const track = (t) => { help(3, 4)(t); move(t); t.byPos[1].ot = 2; };
        const game = finishedGame({ help: { 1: 4 }, track });
        await profile.recordGameStats(game);
        expect(userDoc('Ann').botStats.gamesPlayed).toBe(1);
        expect(userDoc('Ann').stats.gamesPlayed).toBe(100);
        expect(userDoc('Ann').badgeProgress).toEqual({ overtrumped: 50, faultless: 5, helpTaken: 4, helpIgnored: 4 });
        expect(badgeIds('Ann')).toEqual([]);
        const sd = records().docs.find((d) => d.gameId === game.gameId).statsDeltas;
        expect(sd).toMatchObject({ bucket: 'stats', bucketByPosition: { 1: 'botStats' }, helpTaken: { 1: 3 }, helpIgnored: { 1: 4 } });
        expect(sd).not.toHaveProperty('overtrumped');
        expect(sd).not.toHaveProperty('faultless');
        // the 5th taken, in the same kind of game: only Teacher's Pet
        const fifth = finishedGame({ help: { 1: 4 }, track: (t) => { help(1)(t); move(t); } });
        await profile.recordGameStats(fifth);
        expect(badgeIds('Ann')).toEqual(['teachers-pet']);
        expect(ids(ann)).toEqual(['teachers-pet']);
        // a replay and a boot sweep of the same record: once
        await profile.recordGameStats(fifth);
        await records().updateOne({ gameId: fifth.gameId }, { $set: { statsPending: [{ username: 'Ann', position: 1 }] } });
        await profile.resumePendingGameStats();
        expect(userDoc('Ann').badgeProgress).toMatchObject({ helpTaken: 5, helpIgnored: 4 });
        expect(userDoc('Ann').botStats.gamesPlayed).toBe(2);
        expect(ids(ann)).toEqual(['teachers-pet']);
    });

    test('a lost human game with 4 helps (stats to the human bucket) and a won tutorial game both count', async () => {
        await profile.recordGameStats(finishedGame({ help: { 1: 4 }, score: { team1: 100, team2: 200 }, track: help(2, 1) }));
        expect(userDoc('Ann').stats.gamesPlayed).toBe(1);
        const game = finishedGame({ track: help(3, 1) });
        Object.assign(game.assist[1], { user: 'Ann', tutorial: true, tutorialEver: true });
        await profile.recordGameStats(game);
        expect(userDoc('Ann').botStats.gamesPlayed).toBe(1);
        expect(userDoc('Ann').badgeProgress).toEqual({ helpTaken: 5, helpIgnored: 2 });
        expect(badgeIds('Ann')).toEqual(['teachers-pet']);
    });

    test('the release before\'s pending record (a moved seat, no counts) settles: stats once, no badge', async () => {
        const game = finishedGame({ help: { 1: 4 }, track: help(3) });
        const record = profile.buildGameEndRecord(game);
        delete record.statsDeltas.helpTaken;
        await users().updateOne({ username: 'Ann' }, { $set: { badgeProgress: { helpTaken: 5 } } });
        await records().insertOne(record);
        await profile.resumePendingGameStats();
        expect(userDoc('Ann').botStats.gamesPlayed).toBe(1);
        expect(userDoc('Ann').badgeProgress).toEqual({ helpTaken: 5 });
        expect(badgeIds('Ann')).toEqual([]);
        expect(records().docs.find((d) => d.gameId === game.gameId).statsPending).toBeUndefined();
    });

    test('a holder from the once-is-enough rule keeps it and is not awarded again; the release before\'s pending record still awards', async () => {
        const at = new Date('2026-11-28T01:00:00Z');
        await users().updateOne({ username: 'Ann' }, { $set: { badges: [{ id: 'faultless', at, gameId: 'old' }] } });
        const ann = online('Ann');
        for (let i = 0; i < 6; i++) await profile.recordGameStats(finishedGame({ track: move }));
        expect(userDoc('Ann').badges).toEqual([{ id: 'faultless', at, gameId: 'old' }]);
        expect(ids(ann)).toEqual([]);
        const old = { gameId: 'g-old', completedAt: at, statsDeltas: { bucket: 'stats', byPosition: {}, names: { 2: 'Ben' }, badges: { 2: ['contrarian'] } } };
        expect(await badgeAwards.awardForRecord(old, { users: users(), gameRecords: records() })).toEqual([{ username: 'Ben', badges: ['contrarian'] }]);
    });
});

describe('an account merge', () => {
    test('the kept account gets the source\'s badges it lacks and its over-trumped count', async () => {
        const db = mockDb.current;
        await users().updateOne({ username: 'Ann' }, { $set: {
            stats: { gamesPlayed: 3 }, badgeProgress: { overtrumped: 10, helpTaken: 3, faultless: 4 },
            badges: [{ id: 'felted', at: new Date('2026-11-01T00:00:00Z') }]
        } });
        await users().updateOne({ username: 'Ben' }, { $set: {
            stats: { gamesPlayed: 2 }, badgeProgress: { overtrumped: 7, helpTaken: 2, helpIgnored: 4 },
            badges: [{ id: 'felted', at: new Date('2026-10-01T00:00:00Z') }, { id: 'exact-tie', at: new Date('2026-10-02T00:00:00Z'), gameId: 'g-9' }]
        } });
        const plan = await planMerge(db, { target: 'Ann', sources: ['Ben'] });
        expect(plan.errors).toEqual([]);
        await applyMerge(db, plan);
        expect(badgeIds('Ann')).toEqual(['felted', 'exact-tie']);
        expect(userDoc('Ann').badges[0].at).toEqual(new Date('2026-11-01T00:00:00Z'));
        expect(userDoc('Ann').badgeProgress).toEqual({ overtrumped: 17, helpTaken: 5, helpIgnored: 4, faultless: 4 });
        expect(userDoc('Ben').badges).toBeUndefined();
        expect(userDoc('Ben').badgeProgress).toBeUndefined();
        // a second run adds nothing; the merged 5 is awarded at the next human game
        await applyMerge(db, plan);
        expect(userDoc('Ann').badgeProgress.helpTaken).toBe(5);
        await profile.recordGameStats(finishedGame());
        expect(badgeIds('Ann')).toEqual(['felted', 'exact-tie', 'teachers-pet']);
    });
});

describe('Table for One (owner 2026-12-05): 100 solo games with three bots', () => {
    /** Ann alone with three native bots (a solo table or lobby Add Bot). */
    const soloGame = (opts = {}) => finishedGame({ bots: [2, 3, 4], ...opts });

    test('the record: the solo player\'s count in the bot bucket; never a game with another human', () => {
        const r = profile.buildGameEndRecord(soloGame({ score: { team1: 520, team2: -40 }, track: (t) => { t.byPos[1].ot = 9; } }));
        expect(r.statsDeltas.bucket).toBe('botStats');
        expect(r.statsDeltas.soloGames).toEqual({ 1: 1 });
        // still a bot game for everything else
        expect(r.statsDeltas).not.toHaveProperty('badges');
        expect(r.statsDeltas).not.toHaveProperty('overtrumped');
        expect(r).toMatchObject({ withBots: true, team1Players: ['Ann'], team2Players: [], team1Bots: ['🤖 Bot3'], team2Bots: ['🤖 Bot2', '🤖 Bot4'] });
        expect(badges.soloRecordName(r)).toBe('Ann');
        // two humans and two bots, four humans
        expect(profile.buildGameEndRecord(finishedGame({ bots: [2, 4] })).statsDeltas).not.toHaveProperty('soloGames');
        expect(profile.buildGameEndRecord(finishedGame()).statsDeltas).not.toHaveProperty('soloGames');
        // a second human whose seat a resign bot finished (or a draw-phase leaver)
        const resigned = soloGame({ bots: [2, 4] });
        resigned.seat(3).controller = 'resignBot';
        expect(profile.buildGameEndRecord(resigned).statsDeltas).not.toHaveProperty('soloGames');
        // the player's own seat lazy at the end: still their solo game
        const lazy = soloGame();
        lazy.seat(1).controller = 'lazyBot';
        expect(profile.buildGameEndRecord(lazy).statsDeltas.soloGames).toEqual({ 1: 1 });
    });

    test('a solo tutorial game counts it and earns Graduate', () => {
        const g = soloGame({ track: (t) => badges.noteBid(t, 1, true, { key: 'k', tutorial: true, bid: '1' }) });
        Object.assign(g.assist[1], { user: 'Ann', tutorial: true, tutorialEver: true });
        const r = profile.buildGameEndRecord(g);
        expect(r.statsDeltas.badges).toEqual({ 1: ['graduate'] });
        expect(r.statsDeltas.soloGames).toEqual({ 1: 1 });
    });

    test('the whole chain: counted once per game, the 100th awards it once with its toast', async () => {
        const ann = online('Ann');
        const first = soloGame();
        await profile.recordGameStats(first);
        expect(userDoc('Ann').badgeProgress).toEqual({ soloGames: 1 });
        expect(userDoc('Ann').botStats.gamesPlayed).toBe(1);
        // a replay of the same record counts nothing (the stats guard)
        await profile.recordGameStats(first);
        expect(userDoc('Ann').badgeProgress).toEqual({ soloGames: 1 });
        // a game with another human does not count
        await profile.recordGameStats(finishedGame({ bots: [2, 4] }));
        expect(userDoc('Ann').badgeProgress).toEqual({ soloGames: 1 });

        await users().updateOne({ username: 'Ann' }, { $set: { 'badgeProgress.soloGames': 98 } });
        await profile.recordGameStats(soloGame());
        expect(badgeIds('Ann')).toEqual([]);
        expect(awardedTo(ann)).toEqual([]);
        const hundredth = soloGame();
        await profile.recordGameStats(hundredth);
        expect(userDoc('Ann').badgeProgress.soloGames).toBe(100);
        expect(badgeIds('Ann')).toEqual(['table-for-one']);
        expect(userDoc('Ann').badges[0].gameId).toBe(hundredth.gameId);
        expect(awardedTo(ann)).toEqual([{ gameId: hundredth.gameId, badges: [{ id: 'table-for-one', name: 'Table for One', description: 'Played 100 solo games against three bots.' }] }]);
        expect(records().docs.find((d) => d.gameId === hundredth.gameId).statsPending).toBeUndefined();
        // the 101st awards nothing again
        await profile.recordGameStats(soloGame());
        expect(badgeIds('Ann')).toEqual(['table-for-one']);
        expect(awardedTo(ann)).toHaveLength(1);
        // nobody else was counted or awarded
        for (const name of ['Ben', 'Cat', 'Dan']) expect(userDoc(name).badgeProgress?.soloGames).toBeUndefined();
    });

    test('a total reached elsewhere (a merge, the backfill) is awarded at the next game, human or solo', async () => {
        await users().updateOne({ username: 'Ann' }, { $set: { badgeProgress: { soloGames: 140 } } });
        await profile.recordGameStats(finishedGame());
        expect(badgeIds('Ann')).toEqual(['table-for-one']);
        await users().updateOne({ username: 'Ben' }, { $set: { badgeProgress: { soloGames: 100 } } });
        await profile.recordGameStats(finishedGame({ bots: [1, 3, 4] }));
        expect(badgeIds('Ben')).toEqual(['table-for-one']);
        // a bot game with two humans gives the bot bucket nothing else
        await users().updateOne({ username: 'Cat' }, { $set: { badgeProgress: { soloGames: 100 } } });
        await profile.recordGameStats(finishedGame({ bots: [2, 4] }));
        expect(badgeIds('Cat')).toEqual([]);
    });

    test('an account merge adds the source\'s solo games', async () => {
        const db = mockDb.current;
        await users().updateOne({ username: 'Ann' }, { $set: { botStats: { gamesPlayed: 60 }, badgeProgress: { soloGames: 60 } } });
        await users().updateOne({ username: 'Ben' }, { $set: { botStats: { gamesPlayed: 39 }, badgeProgress: { soloGames: 39 } } });
        const plan = await planMerge(db, { target: 'Ann', sources: ['Ben'] });
        expect(plan.errors).toEqual([]);
        await applyMerge(db, plan);
        expect(userDoc('Ann').badgeProgress).toEqual({ soloGames: 99 });
        await profile.recordGameStats(soloGame());
        expect(badgeIds('Ann')).toEqual(['table-for-one']);
    });

    describe('the backfill, from the bot-game records (since 2026-11-13)', () => {
        let n = 0;
        const soloRec = (name, at, extra = {}) => ({
            gameId: `s-${++n}`, completedAt: new Date(at), withBots: true, team1Score: 100, team2Score: 50,
            team1Players: [name], team2Players: [], team1Bots: ['🤖 Mary'], team2Bots: ['🤖 Mike', '🤖 Zach'], ...extra
        });
        const day = (i) => new Date(Date.UTC(2026, 10, 13) + i * 3600 * 1000).toISOString();
        const db = () => ({ users: users(), gameRecords: records() });

        test('counts each player\'s solo games, raises the count, awards the 100th; nothing twice', async () => {
            for (let i = 0; i < 101; i++) await records().insertOne(soloRec('Ann', day(i)));
            for (let i = 0; i < 7; i++) await records().insertOne(soloRec('Ben', day(i)));
            // not solo: two humans, a deleted player, a human game
            await records().insertOne({ ...soloRec('Cat', day(1)), team2Players: ['Dan'], team2Bots: ['🤖 Zach'] });
            await records().insertOne(soloRec('[deleted]', day(2)));
            await records().insertOne({ gameId: 'h', completedAt: new Date(day(3)), team1Players: ['Cat', 'Ann'], team2Players: ['Ben', 'Dan'], team1Score: 1, team2Score: 0 });
            // Ben's count already passed by the live path; Dan has none
            await users().updateOne({ username: 'Ben' }, { $set: { badgeProgress: { soloGames: 9 } } });

            const p = await backfill.plan(db());
            expect(p.soloRecords).toBe(108);
            expect(p.progress).toEqual([{ username: 'Ann', soloGames: 101, before: 0 }]);
            expect(p.awards.map((a) => `${a.username}:${a.id}`)).toEqual(['Ann:table-for-one']);
            const hundredth = records().docs.filter((d) => d.team1Players[0] === 'Ann' && d.withBots)[99];
            expect(p.awards[0]).toMatchObject({ gameId: hundredth.gameId, at: hundredth.completedAt });
            // read-only
            expect(userDoc('Ann').badgeProgress).toBeUndefined();

            expect(await backfill.apply({ users: users() }, p.awards, p.progress)).toEqual({ awarded: 1, already: 0, counted: 1 });
            expect(userDoc('Ann').badgeProgress).toEqual({ soloGames: 101 });
            expect(userDoc('Ann').badges).toEqual([{ id: 'table-for-one', at: hundredth.completedAt, gameId: hundredth.gameId, backfilled: true }]);
            expect(userDoc('Ben').badgeProgress).toEqual({ soloGames: 9 });
            // again: nothing to plan; the old plan writes nothing and never lowers a count
            const again = await backfill.plan(db());
            expect(again.progress).toEqual([]);
            expect(again.awards).toEqual([]);
            await users().updateOne({ username: 'Ann' }, { $inc: { 'badgeProgress.soloGames': 3 } });
            expect(await backfill.apply({ users: users() }, p.awards, p.progress)).toEqual({ awarded: 0, already: 1, counted: 0 });
            expect(userDoc('Ann').badgeProgress.soloGames).toBe(104);
            // the next live solo game neither counts the backfilled games twice nor awards again
            await profile.recordGameStats(soloGame());
            expect(userDoc('Ann').badgeProgress.soloGames).toBe(105);
            expect(badgeIds('Ann')).toEqual(['table-for-one']);
        });

        test('a record still pending for its player that carries its count is left to the live path', async () => {
            await records().insertOne(soloRec('Ann', day(0)));
            await records().insertOne(soloRec('Ann', day(1), { statsDeltas: { soloGames: { 1: 1 } }, statsPending: [{ position: 1, username: 'Ann' }] }));
            // the release before's pending record (no count of its own) is counted here
            await records().insertOne(soloRec('Ann', day(2), { statsPending: [{ position: 1, username: 'Ann' }] }));
            const p = await backfill.plan(db());
            expect(p.progress).toEqual([{ username: 'Ann', soloGames: 2, before: 0 }]);
        });

        test('a name with no account now is listed as skipped', async () => {
            await records().insertOne(soloRec('Zed', day(0)));
            const p = await backfill.plan(db());
            expect(p.progress).toEqual([]);
            expect(p.skipped).toEqual(['Zed']);
        });
    });
});
