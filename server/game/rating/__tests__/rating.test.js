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
const { gradeRecord, readRecord, winChance, WIN_SPREAD, COACH_MOVES, COACH_COST } = require('../grade');
const { coachWire } = require('../coach');
const { startHand, applyMove, maryMove, isForced, withHands, RULES_ONLY } = require('../replay');
const { sampleWorlds, shownLimits, DECK } = require('../worlds');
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

    test('keeps the costliest moves of a seat, each a real choice Mary makes otherwise', () => {
        const rec = playGame(3, 2, 'sloppy:0.5', true);
        const grade = gradeRecord(rec, { samples: 6 });
        const { m } = grade.seats[2];
        expect(m.length).toBeGreaterThan(0);
        expect(m.length).toBeLessThanOrEqual(COACH_MOVES);
        expect(m.map((x) => x.c)).toEqual(m.map((x) => x.c).sort((a, b) => b - a));
        for (const { h, t, m: mary, c } of m) {
            expect(c).toBeGreaterThanOrEqual(COACH_COST);
            const row = rec.scorecard.find((r) => r.handNo === h);
            expect(t).toBeLessThanOrEqual(row.handSize);
            if (t === 0) {
                expect(rules.isValidBid(mary, [], row.handSize)).toBe(true);
                expect(mary).not.toBe(row.bids[1]);
            } else {
                // a card the seat still held, not the one it played
                const played = readRecord(rec).find((x) => x.handNo === h);
                const held = played.moves.slice(4).map((x) => x.move);
                const tricks = Array.from({ length: row.handSize }, (_, i) => held.slice(4 * i, 4 * i + 4).map(idOf));
                expect(tricks.slice(0, t).flat()).not.toContain(idOf(mary));
                expect(played.deal.hands[2].map(idOf)).toContain(idOf(mary));
            }
        }
    }, 60000);

    test('the coach\'s wire: whole wins in a hundred, the bid or the trick\'s card; nothing without a graded seat', () => {
        const m = [{ h: 1, t: 8, m: { suit: 'spades', rank: '2' }, c: 0.2312 }, { h: 13, t: 0, m: '2', c: 0.02 }];
        const rec = { rating: { seats: { 1: { w: 0, n: 1, t: 1, m }, 2: { w: 0, n: 1, t: 1 }, 3: { w: 0, n: 1, t: 1, m: [] } } } };
        expect(coachWire(rec, 1)).toEqual([
            { handNo: 1, cost: 23, trick: 8, card: { suit: 'spades', rank: '2' } }, { handNo: 13, cost: 2, bid: '2' },
        ]);
        expect([2, 3, 4].map((p) => coachWire(rec, p))).toEqual([null, [], null]);
        expect(coachWire({}, 1)).toBeNull();
    });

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

describe('what a seat may know', () => {
    const cards = (text) => text.split(' ').map((t) => {
        if (t === 'HI' || t === 'LO') return { suit: 'joker', rank: t };
        return { suit: { s: 'spades', h: 'hearts', d: 'diamonds', c: 'clubs' }[t.at(-1)], rank: t.slice(0, -1) };
    });
    const hand = (handSize, trump, hands, dealer = 4) => startHand({
        handSize, trump: cards(trump)[0], dealer, score: [0, 0],
        hands: Object.fromEntries(hands.map((h, i) => [i + 1, cards(h)])),
    });
    const play = (s, ...moves) => { for (const m of moves) applyMove(s, s.stage === 'bid' ? m : cards(m)[0]); return s; };

    test('a HI joker lead caps the trumps of the leader\'s opponents, not the partner\'s', () => {
        const t = play(hand(4, '2c', ['HI 3c Jc Qc', '9c 5c 6d 7d', '4c Ac 6h 7h', '10c 8c 2s 3s']),
            '4', '0', '0', '0', 'HI', '9c', '4c', '10c');
        const limits = shownLimits(t);
        expect([1, 2, 3, 4].map((p) => limits[p].cap)).toEqual([Infinity, 9, Infinity, 10]);
        t.turn = 3;
        const worlds = sampleWorlds(t, 40, mulberry32(2));
        expect(worlds).toHaveLength(40);
        const value = (c) => ['2', '3', '4', '5', '6', '7', '8', '9', '10', 'J', 'Q', 'K', 'A', 'LO', 'HI'].indexOf(c.rank);
        const trumps = (w, p) => w[p].filter((c) => c.suit === 'clubs' || c.suit === 'joker');
        for (const w of worlds) {
            expect(trumps(w, 2).every((c) => value(c) < 7)).toBe(true);
            expect(trumps(w, 4).every((c) => value(c) < 8)).toBe(true);
            // it led trump before trump was broken: nothing but trump
            expect(trumps(w, 1)).toHaveLength(3);
        }
    });

    test('a suit not followed is a void, and trump led once broken proves nothing', () => {
        const t = play(hand(4, '2c', ['4h 3c 4s 5s', '9c 5c 6d 7d', '6h Ac 8h 7h', '10h 8c 2s 3s']),
            '4', '0', '0', '0', '4h', '5c', '6h', '10h', '9c', '7h', '8c', '3c');
        const limits = shownLimits(t);
        expect(limits[2].voids).toEqual(new Set(['hearts']));
        expect(limits[3].voids).toEqual(new Set(['clubs']));
        expect(limits[1].voids.size).toBe(0);
    });

    test('a rainbow nobody has been told of yet does not weigh on a bid', () => {
        const mine = 'As Ks 3h 4h';
        const s = hand(4, 'Qs', [mine, '2c 3c 4c 5c', '2s 5h 6d 7c', '8c 9c 10c Jc']);
        expect(s.rainbows).toEqual([1, 0]);
        const flat = { ...s.hands, 3: cards('2d 5d 6d 7d') };
        expect(withHands(s, flat).rainbows).toEqual([0, 0]);
        play(s, '4', '0', '0', '0');
        expect(withHands(s, flat).rainbows).toEqual([1, 0]);
    });

    test('the order the cards were played in is not in the hands Mary is asked about', () => {
        const place = (c) => DECK.findIndex((d) => d.suit === c.suit && d.rank === c.rank);
        for (const { deal } of readRecord(playGame(7, 1, 'mary', true))) {
            for (const p of [1, 2, 3, 4]) {
                const places = deal.hands[p].map(place);
                expect(places).toEqual([...places].sort((a, b) => a - b));
            }
        }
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
        expect(Object.keys(row('cat')).some((k) => k.startsWith('rating'))).toBe(false);
        expect(Object.keys(row('Population')).some((k) => k.startsWith('rating'))).toBe(false);
        profileHandlers.invalidateLeaderboard();
    });
});
