/**
 * The skill rating: the formula (ratings.js), the grader (grade.js,
 * replay.js, worlds.js) on bot games, and the background queue
 * (ratingQueue.js) with its worker.
 */

const fs = require('fs');
const os = require('os');
const path = require('path');
const { createMemoryDb, enableSort } = require('../../../testUtils/memoryDb');

const mockDb = { current: null };
jest.mock('../../../database', () => ({
    ...jest.requireActual('../../../database'),
    getUsersCollection: () => mockDb.current.users,
    getGameRecordsCollection: () => mockDb.current.gameRecords,
}));

const { ratePlayers, RATED_GAMES } = require('../ratings');
const { gradeRecord, readRecord, winChance, WIN_SPREAD } = require('../grade');
const { startHand, applyMove, maryMove, isForced, RULES_ONLY } = require('../replay');
const { sampleWorlds, DECK } = require('../worlds');
const { playGame } = require('../sim/ratingCheck');
const { RATING_V } = require('../version');
const queue = require('../ratingQueue');
const { mulberry32 } = require('../../bot/playSearch');
const rules = require('../../rules');
const { gameLogger } = require('../../../utils/logger');
const profileHandlers = require('../../../socket/profileHandlers');

const idOf = (c) => `${c.suit}${c.rank}`;

describe('the formula', () => {
    const game = (w, { n = 100, t = 100, name = 'ann' } = {}) => ({
        rating: { v: 1, seats: { 2: { w, n, t } } }, statsDeltas: { names: { 1: 'x', 2: name, 3: 'y', 4: 'z' } },
    });
    const many = (count, ...args) => Array.from({ length: count }, () => game(...args));

    test('playing exactly as Mary does is 1500; five chances in a hundred a game are 35 points', () => {
        expect(ratePlayers(many(30, 0)).get('ann')).toMatchObject({ games: 30, rating: 1500 });
        expect(ratePlayers(many(30, -0.05)).get('ann').rating).toBe(1465);
        expect(ratePlayers(many(30, 0.05)).get('ann').rating).toBe(1535);
    });

    test('no rating before 30 whole games; a half-played game is half a game and its grade is not diluted', () => {
        expect(RATED_GAMES).toBe(30);
        expect(ratePlayers(many(29, 0)).get('ann')).toEqual({ games: 29 });
        expect(ratePlayers(many(59, 0, { n: 50 })).get('ann')).toEqual({ games: 29 });
        expect(ratePlayers(many(60, -0.025, { n: 50 })).get('ann')).toMatchObject({ games: 30, rating: 1465 });
        // a third of a game, ninety times over
        expect(ratePlayers(many(90, 0, { n: 1, t: 3 })).get('ann').games).toBe(30);
    });

    test('the error shrinks with games', () => {
        const at = (n) => ratePlayers(many(n, -0.05)).get('ann').error;
        expect(at(30)).toBeGreaterThan(at(120));
        expect(at(30)).toBeLessThan(60);
    });

    test('names come from the seat, else the team lists; a deleted player and an empty grade are nobody', () => {
        const old = { rating: { v: 1, seats: { 3: { w: 0, n: 1, t: 1 } } }, team1Players: ['a', 'b'], team2Players: ['c', 'd'] };
        const out = ratePlayers([old, game(0, { name: '[deleted]' }), { rating: { v: 1, seats: {} } }, {}]);
        expect([...out.keys()]).toEqual(['b']);
    });

    test('a hopeless record stays a number', () => {
        expect(Number.isFinite(ratePlayers(many(30, -3)).get('ann').rating)).toBe(true);
    });
});

describe('the chance to win', () => {
    test('even at 0, the same for both teams, surer with fewer hands to come', () => {
        for (const n of rules.HAND_PROGRESSION) {
            expect(WIN_SPREAD[n]).toBeGreaterThan(0);
            expect(winChance(0, n)).toBeCloseTo(0.5, 6);
            expect(winChance(37, n) + winChance(-37, n)).toBeCloseTo(1, 6);
        }
        const at50 = rules.HAND_PROGRESSION.map((n) => winChance(50, n));
        expect([...at50].sort((a, b) => a - b)).toEqual(at50);
        // one spread ahead: the normal curve's 84.13%
        expect(winChance(WIN_SPREAD[12], 12)).toBeCloseTo(0.8413, 3);
    });
});

describe('the grader', () => {
    test('a Mary grades about zero, a careless player well below; twice gives the same grade', () => {
        const sloppy = playGame(3, 2, 'sloppy:0.5', true);
        const grade = gradeRecord(sloppy, { samples: 6 });
        expect(grade.v).toBe(RATING_V);
        // only the seat's own moves: the other three are marked as a bot's
        expect(Object.keys(grade.seats)).toEqual(['2']);
        const { n, t, w } = grade.seats[2];
        expect(n).toBe(t);
        expect(t).toBe(13 + rules.HAND_PROGRESSION.reduce((a, b) => a + b, 0));
        expect(w).toBeLessThan(-0.1);
        expect(gradeRecord(sloppy, { samples: 6 })).toEqual(grade);
        const mary = gradeRecord(playGame(3, 2, 'mary', true), { samples: 6 }).seats[2].w;
        expect(mary).toBeGreaterThan(w);
        expect(Math.abs(mary)).toBeLessThan(0.15);
    }, 60000);

    test('moves made with help, by a bot or by the clock count for nothing', () => {
        const rec = playGame(5, 1, 'sloppy:0.5', true);
        rec.plays.hands[0].h = `1${'1'.repeat(12)}`; // the whole first hand with help
        rec.plays.hands[1].bm[1] = 't';
        const { n, t } = gradeRecord(rec, { samples: 2 }).seats[1];
        expect(t - n).toBe(13 + 1);
    }, 60000);

    test('a game from before the marks: a seat with more than the free help is left out whole', () => {
        const rec = playGame(5, 1, 'mary', true);
        delete rec.plays.help;
        expect(gradeRecord({ ...rec, statsDeltas: { assist: { 1: { help: 3 } } } }, { samples: 2 }).seats[1]).toBeDefined();
        expect(gradeRecord({ ...rec, statsDeltas: { assist: { 1: { help: 4 } } } }, { samples: 2 }).seats).toEqual({});
        expect(gradeRecord({ ...rec, statsDeltas: { assist: { 1: { help: 0, tutorial: true } } } }, { samples: 2 }).seats).toEqual({});
    }, 60000);

    test('a record that does not replay has no grade', () => {
        const rec = playGame(5, 1, 'mary', true);
        expect(gradeRecord({ gameId: 'x' })).toBeNull();
        expect(gradeRecord({ ...rec, scorecard: [] })).toBeNull();
        const wrong = structuredClone(rec);
        wrong.scorecard[0].points[0] += 10;
        expect(gradeRecord(wrong, { samples: 1 })).toBeNull();
    }, 60000);

    test('it never looks at the cards the seat could not see', () => {
        const [{ deal, moves }] = readRecord(playGame(7, 1, 'mary', true));
        const s = startHand(deal);
        for (const { move } of moves.slice(0, 4 + 17)) applyMove(s, move);
        const me = s.turn;
        const others = [1, 2, 3, 4].filter((p) => p !== me);
        const worlds = sampleWorlds(s, 12, mulberry32(1));
        expect(worlds).toHaveLength(12);
        const seen = new Set([...s.hands[me], ...s.memory.playedCards, s.trump].map(idOf));
        for (const w of worlds) {
            expect(w[me]).toBe(s.hands[me]);
            const dealt = others.flatMap((p) => w[p].map(idOf));
            for (const p of others) expect(w[p]).toHaveLength(s.hands[p].length);
            expect(new Set(dealt).size).toBe(dealt.length);
            expect(dealt.some((id) => seen.has(id))).toBe(false);
        }
        // the same deals whatever the others really hold
        const swapped = { ...s, hands: { ...s.hands } };
        const pool = DECK.filter((c) => !seen.has(idOf(c)));
        for (const p of others) swapped.hands[p] = pool.splice(0, s.hands[p].length);
        expect(sampleWorlds(swapped, 12, mulberry32(1))).toEqual(worlds);
        expect(isForced(s)).toBe(false);
        expect(maryMove(swapped, RULES_ONLY)).toEqual(maryMove(s, RULES_ONLY));
    });
});

describe('the queue', () => {
    let rec;
    beforeAll(() => { rec = { ...playGame(9, 1, 'mary', true), leads: undefined }; });
    beforeEach(() => {
        process.env.BAB_RATING = 'on';
        enableSort(true);
        mockDb.current = createMemoryDb({ users: [] });
        for (const m of ['info', 'warn']) jest.spyOn(gameLogger, m).mockImplementation(() => {});
        jest.spyOn(profileHandlers, 'invalidateLeaderboard');
    });
    afterEach(async () => {
        await queue._idle();
        queue._setWorkerFile();
        delete process.env.BAB_RATING;
        enableSort(false);
        jest.restoreAllMocks();
    });
    const insert = (over) => mockDb.current.gameRecords._insert({ ...rec, completedAt: new Date(), ...over });
    const stored = (gameId) => mockDb.current.gameRecords.docs.find((d) => d.gameId === gameId)?.rating;
    const workerFile = (body) => {
        const file = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'rating-')), 'w.js');
        fs.writeFileSync(file, `const { parentPort } = require('worker_threads'); parentPort.on('message', (rec) => { ${body} });`);
        queue._setWorkerFile(file);
    };

    test('grades what is waiting in the real worker, and only that', async () => {
        const { plays, ...bare } = rec;
        insert({ gameId: 'bots', plays: undefined, botPlays: plays });
        delete mockDb.current.gameRecords.docs.find((d) => d.gameId === 'bots').plays;
        insert({ gameId: 'done', rating: { v: RATING_V, seats: { 1: { w: 9, n: 1, t: 1 } } } });
        insert({ gameId: 'broken', scorecard: [] });
        mockDb.current.gameRecords._insert({ ...bare, gameId: 'cardless', completedAt: new Date() });
        queue.poke();
        await queue._idle();
        expect(stored('bots')).toEqual(gradeRecord({ ...rec, gameId: 'bots' }));
        expect(stored('done').seats[1].w).toBe(9);
        expect(stored('broken')).toEqual({ v: RATING_V, seats: {} });
        expect(stored('cardless')).toBeUndefined();
        expect(profileHandlers.invalidateLeaderboard).toHaveBeenCalledTimes(2);
    }, 120000);

    test('an older yardstick is graded again, and a game recorded meanwhile is picked up', async () => {
        workerFile('parentPort.postMessage({ rating: { v: 1, seats: {} } });');
        insert({ gameId: 'old', rating: { v: RATING_V - 1, seats: {} } });
        queue.poke();
        insert({ gameId: 'new' });
        queue.poke();
        await queue._idle();
        expect(stored('old')).toEqual({ v: 1, seats: {} });
        expect(stored('new')).toEqual({ v: 1, seats: {} });
    });

    test('a worker that dies or throws costs that game only, once', async () => {
        workerFile(`if (rec.gameId === 'dies') process.exit(3);
            parentPort.postMessage(rec.gameId === 'throws' ? { err: 'no' } : { rating: { v: 1, seats: {} } });`);
        for (const gameId of ['dies', 'throws', 'fine']) insert({ gameId });
        queue.poke();
        await queue._idle();
        queue.poke();
        await queue._idle();
        expect(stored('fine')).toEqual({ v: 1, seats: {} });
        expect(stored('dies')).toBeUndefined();
        expect(stored('throws')).toBeUndefined();
        expect(gameLogger.warn).toHaveBeenCalledTimes(2);
    });

    test('off with BAB_RATING=off, and under Jest by default', () => {
        process.env.BAB_RATING = 'off';
        expect(queue.enabled()).toBe(false);
        delete process.env.BAB_RATING;
        expect(queue.enabled()).toBe(false);
    });
});

describe('the leaderboard', () => {
    test('a row carries the games so far, then the rating; the Population row neither', async () => {
        const stats = { gamesPlayed: 40, wins: 20 };
        mockDb.current = createMemoryDb({ users: ['ann', 'bob', 'cat'].map((username) => ({ username, profilePic: 1, stats })) });
        for (let i = 0; i < 31; i++) {
            mockDb.current.gameRecords._insert({
                gameId: `g${i}`, rating: { v: 1, seats: { 1: { w: -0.05, n: 10, t: 10 }, ...(i < 4 ? { 2: { w: 0, n: 10, t: 10 } } : {}) } },
                statsDeltas: { names: { 1: 'ann', 2: 'bob' } },
            });
        }
        profileHandlers.invalidateLeaderboard();
        const sent = [];
        await profileHandlers.getLeaderboard({ id: 'rating-test', emit: (event, data) => sent.push(data) }, null, {});
        const row = (name) => sent[0].leaderboard.find((r) => r.username === name);
        expect(row('ann')).toMatchObject({ ratingGames: 31, rating: 1465, ratingError: expect.any(Number) });
        expect(row('bob').ratingGames).toBe(4);
        expect(row('bob').rating).toBeUndefined();
        expect(row('cat').ratingGames).toBe(0);
        expect(Object.keys(row('Population')).some((k) => k.startsWith('rating'))).toBe(false);
        profileHandlers.invalidateLeaderboard();
    });
});
