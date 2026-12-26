/**
 * Tournament partner rotation (owner 2026-11-24): game/tournamentPartners.js.
 * Deterministic (seeded rng): every round plan keeps distributePlayersIntoGames's
 * table shapes, never repeats a member's last human partner when any
 * arrangement avoids it, and repeats a partnership only as often as the best
 * arrangement must (checked against an exhaustive search of every
 * arrangement for small fields, with random attendance: sit-outs, returns,
 * leaves). With everyone playing every round the round-by-round plan is as
 * good as the best whole-tournament plan (exhaustive, up to 7 members).
 */

'use strict';

const TournamentState = require('../TournamentState');
const P = require('../tournamentPartners');
const { mulberry32 } = require('../../testUtils/gameDriver');

beforeEach(() => {
    jest.spyOn(console, 'log').mockImplementation(() => {});
});

afterEach(() => {
    jest.restoreAllMocks();
});

const names = (n, tag = 'p') => Array.from({ length: n }, (_, i) => `${tag}${i}`);
const clone = (h) => ({ counts: new Map(h.counts), last: new Map(h.last), bots: new Map(h.bots) });
const teamsOfPlan = (plan) => plan.flatMap((t) => t.teams);
const pairsOfPlan = (plan) => teamsOfPlan(plan).filter(([a, b]) => a && b);
const score = ({ consecutive, repeats }) => consecutive * P.CONSECUTIVE + repeats;

/** Every arrangement of `players` for the round's shapes: its human pairs and its teams. */
function allArrangements(players) {
    const { pairs: nP, singles: nS } = P.slotsOf(P.tableShapes(players.length));
    const out = [];
    (function rec(rest, pairs, pl, sl) {
        if (rest.length === 0) {
            const paired = new Set(pairs.flat());
            out.push({ pairs: pairs.slice(), teams: [...pairs, ...players.filter((p) => !paired.has(p)).map((p) => [p, null])] });
            return;
        }
        const [p, ...r] = rest;
        if (sl > 0) rec(r, pairs, pl, sl - 1);
        if (pl > 0) {
            for (let i = 0; i < r.length; i++) {
                pairs.push([p, r[i]]);
                rec(r.filter((_, j) => j !== i), pairs, pl - 1, sl);
                pairs.pop();
            }
        }
    })(players, [], nP, nS);
    return out;
}

/** The least cost any arrangement of `players` has after `history`. */
function oracleRound(players, history) {
    let best = Infinity;
    for (const a of allArrangements(players)) best = Math.min(best, score(P.planCost(history, a.pairs)));
    return best;
}

/** The least total cost of the best whole-tournament plan for these line-ups. */
function oracleTournament(lineups) {
    const arrs = lineups.map(allArrangements);
    let best = Infinity;
    (function rec(r, h, cost) {
        if (cost >= best) return;
        if (r === lineups.length) { best = cost; return; }
        for (const a of arrs[r]) {
            const c = cost + score(P.planCost(h, a.pairs));
            if (c >= best) continue;
            const h2 = clone(h);
            P.addRound(h2, a.teams);
            rec(r + 1, h2, c);
        }
    })(0, P.emptyHistory(), 0);
    return best;
}

/** Play `lineups` round by round through planRoundTables; per-round costs. */
function playRounds(lineups, rng, onRound) {
    const history = P.emptyHistory();
    const costs = [];
    lineups.forEach((players, r) => {
        const plan = P.planRoundTables(players, history, rng);
        const c = P.planCost(history, pairsOfPlan(plan));
        if (onRound) onRound(plan, history, players, r);
        costs.push(c);
        P.addRound(history, teamsOfPlan(plan));
    });
    return costs;
}

describe('a round plan', () => {
    test('keeps the table shapes and seats every member once, for 1 to 41 members', () => {
        for (let n = 1; n <= 41; n++) {
            const players = names(n);
            const plan = P.planRoundTables(players, P.emptyHistory(), mulberry32(n));
            const shapes = TournamentState.distributePlayersIntoGames(players).map((a) => a.humans.length).sort();
            expect(plan.map((t) => t.humans.length).sort()).toEqual(shapes);
            expect(plan.flatMap((t) => t.humans).sort()).toEqual([...players].sort());
            for (const t of plan) {
                expect(t.teams).toHaveLength(2);
                for (const team of t.teams) expect(team).toHaveLength(2);
                expect(t.teams.flat().filter(Boolean).sort()).toEqual([...t.humans].sort());
                expect(t.botCount).toBe(4 - t.humans.length);
                // A 2-human table: the two face each other, each with a bot
                if (t.humans.length === 2) expect(t.teams.every(([a, b]) => !(a && b))).toBe(true);
                if (t.humans.length === 3) expect(t.teams.filter(([a, b]) => a && b)).toHaveLength(1);
                if (t.humans.length === 4) expect(t.teams.every(([a, b]) => a && b)).toBe(true);
            }
        }
        expect(P.planRoundTables([], P.emptyHistory())).toEqual([]);
    });

    test('is as good as the best arrangement, every round, with random attendance (1 to 10 members, 400 seeds)', () => {
        let rounds = 0;
        let forced = 0;
        for (let seed = 1; seed <= 400; seed++) {
            const rng = mulberry32(seed);
            const n = 1 + (seed % 10);
            const all = names(n);
            // Each member plays a round with probability 0.8 (a sit-out, a
            // drop and a return), and one may leave for good
            const leaver = rng() < 0.3 ? all[Math.floor(rng() * n)] : null;
            const lineups = [0, 1, 2, 3].map((r) => {
                const l = all.filter((u) => rng() < 0.8 && !(u === leaver && r >= 2));
                return l.length ? l : [all[0]];
            });
            playRounds(lineups, rng, (plan, history, players) => {
                rounds++;
                const got = score(P.planCost(history, pairsOfPlan(plan)));
                const best = oracleRound(players, history);
                expect(got).toBe(best);
                if (best > 0) forced++;
            });
        }
        expect(rounds).toBe(1600);
        // Some rounds had to repeat a partnership (small fields)
        expect(forced).toBeGreaterThan(0);
    });

    test('never repeats the partner of a member\'s last played round when it can avoid it', () => {
        for (let seed = 1; seed <= 300; seed++) {
            const rng = mulberry32(1000 + seed);
            const n = 1 + (seed % 10);
            const all = names(n);
            const lineups = [0, 1, 2, 3].map(() => all.filter(() => rng() < 0.75)).map((l) => (l.length ? l : [all[0]]));
            playRounds(lineups, rng, (plan, history, players) => {
                const c = P.planCost(history, pairsOfPlan(plan));
                const avoidable = oracleRound(players, history) < P.CONSECUTIVE;
                if (avoidable) expect(c.consecutive).toBe(0);
            });
        }
    });

    test('never a back-to-back the round could avoid, judged on back-to-backs alone (2 to 9 members, random attendance)', () => {
        // Independent of the planner's weighting: the plan's back-to-back count
        // must equal the least over every arrangement, so a weight too small to
        // outrank the repeats (CONSECUTIVE = 1) fails here
        let rounds = 0;
        for (let seed = 1; seed <= 3000; seed++) {
            const rng = mulberry32(seed);
            const all = names(2 + Math.floor(rng() * 8));
            const history = P.emptyHistory();
            for (let r = 0; r < 4; r++) {
                // each round's attendance drawn as the round comes (sit-outs, returns)
                const players = all.filter(() => rng() > 0.25);
                if (players.length === 0) continue;
                const plan = P.planRoundTables(players, history, rng);
                const got = P.planCost(history, pairsOfPlan(plan)).consecutive;
                const least = Math.min(...allArrangements(players).map((a) => P.planCost(history, a.pairs).consecutive));
                expect(got).toBe(least);
                rounds++;
                P.addRound(history, teamsOfPlan(plan));
            }
        }
        expect(rounds).toBeGreaterThan(10000);
    });

    test('everyone playing every round: as good as the best whole-tournament plan (1 to 7 members)', () => {
        // The least total: 3 members (one pair each round, 3 pairs over 4
        // rounds) and 4 members (one table, 3 pairings over 4 rounds) must
        // repeat; every other size never does
        const expected = { 1: 0, 2: 0, 3: 1, 4: 2, 5: 0, 6: 0, 7: 0 };
        for (let n = 1; n <= 7; n++) {
            const lineups = [0, 1, 2, 3].map(() => names(n));
            expect(oracleTournament(lineups)).toBe(expected[n]);
            for (let seed = 1; seed <= 50; seed++) {
                const costs = playRounds(lineups, mulberry32(n * 100 + seed));
                expect(costs.reduce((s, c) => s + score(c), 0)).toBe(expected[n]);
                expect(costs.every((c) => c.consecutive === 0)).toBe(true);
            }
        }
    });

    // The host picks 1 to 5 rounds (2026-11-25): the least repeats grow with
    // N only for 3 members (3 pairs) and 4 members (3 pairings); every other
    // size has none up to 5 rounds
    const LEAST_REPEATS = {
        1: [0, 0, 0, 0, 0], 2: [0, 0, 0, 0, 0], 3: [0, 0, 0, 1, 2], 4: [0, 0, 0, 2, 4],
        5: [0, 0, 0, 0, 0], 6: [0, 0, 0, 0, 0], 7: [0, 0, 0, 0, 0],
    };
    test.each([1, 2, 3, 4, 5])('%i round(s), everyone playing: as good as the best whole-tournament plan (1 to 7 members)', (rounds) => {
        for (let n = 1; n <= 7; n++) {
            const lineups = Array.from({ length: rounds }, () => names(n));
            const least = oracleTournament(lineups);
            expect(least).toBe(LEAST_REPEATS[n][rounds - 1]);
            for (let seed = 1; seed <= 30; seed++) {
                const costs = playRounds(lineups, mulberry32(rounds * 1000 + n * 100 + seed));
                expect(costs.reduce((sum, c) => sum + score(c), 0)).toBe(least);
                expect(costs.every((c) => c.consecutive === 0)).toBe(true);
            }
        }
    });

    test('5 rounds with 3 and 4 members: never the same partner two rounds in a row, repeats the least for 5', () => {
        for (const n of [3, 4]) {
            for (let seed = 1; seed <= 100; seed++) {
                const last = new Map();
                const costs = playRounds(Array.from({ length: 5 }, () => names(n)), mulberry32(7000 + n * 100 + seed), (plan) => {
                    for (const [a, b] of pairsOfPlan(plan)) {
                        expect(last.get(a)).not.toBe(b);
                        expect(last.get(b)).not.toBe(a);
                    }
                    last.clear();
                    for (const [a, b] of pairsOfPlan(plan)) { last.set(a, b); last.set(b, a); }
                });
                expect(costs.reduce((sum, c) => sum + c.repeats, 0)).toBe(LEAST_REPEATS[n][4]);
            }
        }
    });

    test('4 members: the first three rounds use the three pairings; the fourth repeats one, never round 3\'s', () => {
        for (let seed = 1; seed <= 100; seed++) {
            const rounds = [];
            playRounds([0, 1, 2, 3].map(() => names(4)), mulberry32(seed), (plan) => {
                rounds.push(pairsOfPlan(plan).map((p) => [...p].sort().join('+')).sort().join(' / '));
            });
            expect(new Set(rounds.slice(0, 3)).size).toBe(3);
            expect(rounds[3]).not.toBe(rounds[2]);
        }
    });

    test('8 to 41 members, everyone playing: no partnership ever repeats', () => {
        for (let n = 8; n <= 41; n++) {
            for (let seed = 1; seed <= 5; seed++) {
                const costs = playRounds([0, 1, 2, 3].map(() => names(n)), mulberry32(n * 7 + seed));
                expect(costs.every((c) => c.consecutive === 0 && c.repeats === 0)).toBe(true);
            }
        }
    });

    test('8 or more playing, after any history: never a repeat (random attendance, 8 to 30 members)', () => {
        for (let seed = 1; seed <= 200; seed++) {
            const rng = mulberry32(5000 + seed);
            const all = names(8 + (seed % 23));
            const lineups = [0, 1, 2, 3].map(() => {
                const l = all.filter(() => rng() < 0.85);
                return l.length >= 8 ? l : all;
            });
            const costs = playRounds(lineups, rng);
            expect(costs.every((c) => c.consecutive === 0 && c.repeats === 0)).toBe(true);
        }
    });

    test('ties are broken at random: who gets the bot partner and the pairings vary by seed', () => {
        const seen = new Set();
        const singles = new Set();
        for (let seed = 1; seed <= 60; seed++) {
            const plan = P.planRoundTables(names(5), P.emptyHistory(), mulberry32(seed));
            seen.add(pairsOfPlan(plan).map((p) => [...p].sort().join('+')).join());
            for (const t of plan) for (const [a, b] of t.teams) if (a && !b) singles.add(a);
        }
        expect(seen.size).toBeGreaterThan(5);
        expect(singles.size).toBe(5);
    });

    test('a large round stays fast (200 members, 4 rounds)', () => {
        const start = Date.now();
        playRounds([0, 1, 2, 3].map(() => names(200)), mulberry32(3));
        expect(Date.now() - start).toBeLessThan(2000);
    });
});

describe('sit-outs, returns and leaves', () => {
    test('a member who sat a round out keeps their last partner: no partnership with them on their return', () => {
        // Round 1: a+b and c+d. Round 2: a sits out. Round 3: a returns
        for (let seed = 1; seed <= 50; seed++) {
            const h = P.addRound(P.emptyHistory(), [['a', 'b'], ['c', 'd']]);
            const r2 = P.planRoundTables(['b', 'c', 'd'], h, mulberry32(seed));
            P.addRound(h, teamsOfPlan(r2));
            expect(h.last.get('a')).toBe('b');
            const r3 = P.planRoundTables(['a', 'b', 'c', 'd'], h, mulberry32(seed + 1));
            const pairs = pairsOfPlan(r3).map((p) => [...p].sort().join('+'));
            expect(pairs).not.toContain('a+b');
            expect(P.planCost(h, pairsOfPlan(r3)).consecutive).toBe(0);
        }
    });

    test('when every option repeats a last partner: never the pair who are each other\'s last partner', () => {
        // Round 1: m1+m2. Round 2: m1+m3, m0+m4 (m2 sits out). Round 3:
        // m1+m0 (m2, m3 sit out). Round 4: m0, m1, m2, m3. Every matching
        // pairs someone with their last partner, but m0+m1 is in a row for
        // BOTH (partners in round 3, both playing round 4); m1+m3 or m1+m2
        // only for m3 or m2, who sat out while m1 played with someone else
        const h = P.emptyHistory();
        P.addRound(h, [['m1', 'm2'], ['m0', null], ['m3', null], ['m4', null]]);
        P.addRound(h, [['m1', 'm3'], ['m0', 'm4']]);
        P.addRound(h, [['m1', 'm0'], ['m4', null]]);
        expect(P.pairCost(h, 'm0', 'm1')).toBeGreaterThan(P.pairCost(h, 'm1', 'm3'));
        expect(P.planCost(h, [['m0', 'm1'], ['m2', 'm3']]).consecutive).toBe(2);
        expect(P.planCost(h, [['m0', 'm2'], ['m1', 'm3']]).consecutive).toBe(1);
        for (let seed = 1; seed <= 100; seed++) {
            const plan = P.planRoundTables(['m0', 'm1', 'm2', 'm3'], h, mulberry32(seed));
            const pairs = pairsOfPlan(plan).map((p) => [...p].sort().join('+'));
            expect(pairs).not.toContain('m0+m1');
            expect(P.planCost(h, pairsOfPlan(plan))).toEqual({ consecutive: 1, repeats: 1 });
        }
    });

    test('the bot partners go around: nobody has a second while somebody present had none', () => {
        // 37: three bot partners a round (a 3-human and a 2-human table); 38: two; 39: one;
        // 9 and 13: everyone has had one before the last rounds
        for (const n of [9, 13, 37, 38, 39, 41]) {
            for (let seed = 1; seed <= 20; seed++) {
                const lineups = Array.from({ length: 5 }, () => names(n));
                const costs = playRounds(lineups, mulberry32(seed * 100 + n), (plan, history, players) => {
                    const turns = players.map((u) => history.bots.get(u) || 0);
                    const fewest = Math.min(...turns);
                    const free = turns.filter((k) => k === fewest).length;
                    const singles = teamsOfPlan(plan).filter(([a, b]) => !(a && b)).flat().filter(Boolean);
                    const again = singles.filter((u) => (history.bots.get(u) || 0) > fewest).length;
                    expect(again).toBe(Math.max(0, singles.length - free));
                });
                // and still never the same human partner twice
                for (const c of costs) expect(c).toEqual({ consecutive: 0, repeats: 0 });
            }
        }
    });

    test('a new human partner comes before a fair share of bots', () => {
        // a & b were partners, c had the bot: c with the bot again or a repeat
        // only in a field where both cannot be had
        const h = P.addRound(P.emptyHistory(), [['a', 'b'], ['c', null]]);
        P.addRound(h, [['a', 'c'], ['b', null]]);
        for (let seed = 1; seed <= 20; seed++) {
            const plan = P.planRoundTables(['a', 'b', 'c'], h, mulberry32(seed));
            // b & c is the only new pair, so a gets the bot (its first)
            expect(teamsOfPlan(plan).filter(([x, y]) => !(x && y)).flat().filter(Boolean)).toEqual(['a']);
        }
        const h2 = P.addRound(P.emptyHistory(), [['a', 'b'], ['c', null]]);
        for (let seed = 1; seed <= 20; seed++) {
            const single = teamsOfPlan(P.planRoundTables(['a', 'b', 'c'], h2, mulberry32(seed))).filter(([x, y]) => !(x && y)).flat().filter(Boolean)[0];
            expect(['a', 'b']).toContain(single); // c again would repeat a & b as well
        }
    });

    test('a bot partner leaves no last partner and never counts as a repeat', () => {
        const h = P.addRound(P.emptyHistory(), [['a', null], ['b', null]]);
        expect(h.last.get('a')).toBeNull();
        expect(h.counts.size).toBe(0);
        expect(P.pairCost(h, 'a', 'b')).toBe(0);
    });

    test('a member who left is simply not planned; the others keep their history', () => {
        const h = P.addRound(P.emptyHistory(), [['a', 'b'], ['c', 'd']]);
        P.addRound(h, [['a', 'c'], ['b', 'd']]);
        // d left: a, b, c play (one pair and one with a bot)
        for (let seed = 1; seed <= 30; seed++) {
            const plan = P.planRoundTables(['a', 'b', 'c'], h, mulberry32(seed));
            const pairs = pairsOfPlan(plan).map((p) => [...p].sort().join('+'));
            // a+c is back to back for both; b+c was never: the only cost-0 pair
            expect(pairs).toEqual(['b+c']);
        }
    });

    test('three members where every pair was partners: the one repeat avoids a back-to-back', () => {
        const h = P.emptyHistory();
        P.addRound(h, [['a', 'b'], ['c', null]]);
        P.addRound(h, [['a', 'c'], ['b', null]]);
        P.addRound(h, [['b', 'c'], ['a', null]]);
        for (let seed = 1; seed <= 30; seed++) {
            const plan = P.planRoundTables(['a', 'b', 'c'], h, mulberry32(seed));
            const pairs = pairsOfPlan(plan).map((p) => [...p].sort().join('+'));
            expect(pairs).toHaveLength(1);
            expect(pairs[0]).not.toBe('b+c');
            expect(P.planCost(h, pairsOfPlan(plan))).toEqual({ consecutive: 0, repeats: 1 });
        }
    });

    test('TournamentState.partnerHistory reads every table\'s teams in round order', () => {
        const t = new TournamentState('tid', 'T', 's-a', 'a');
        t.startRound(1);
        t.addGameToRound('g1', ['a', 'b', 'c', 'd'], 0, [['a', 'b'], ['c', 'd']]);
        t.startRound(2);
        t.addGameToRound('g2', ['a', 'c', 'b'], 1, [['a', 'c'], ['b', null]]);
        // A table recorded without teams adds nothing
        t.addGameToRound('g3', ['e', 'f'], 2);
        const h = t.partnerHistory();
        expect(h.last.get('a')).toBe('c');
        expect(h.last.get('b')).toBeNull();
        expect(h.last.get('d')).toBe('c');
        expect(h.last.has('e')).toBe(false);
        expect(h.counts.get(P.pairKey('a', 'b'))).toBe(1);
        expect(h.counts.get(P.pairKey('c', 'a'))).toBe(1);
    });
});

describe('a table that never seated adds no partnership', () => {
    const { recordTableScores } = require('../tournamentScoring');
    const { scoreGoneTable } = require('../persist/restoreTournament');

    function roundOne() {
        const t = new TournamentState('tid', 'T', 's-a', 'a');
        for (const [i, u] of ['b', 'c', 'd', 'e', 'f', 'g'].entries()) t.addPlayer(`s-${i}`, u);
        t.startRound(1);
        t.addGameToRound('g1', ['a', 'b', 'c', 'd'], 0, [['a', 'b'], ['c', 'd']]);
        t.addGameToRound('g2', ['e', 'f', 'g'], 1, [['e', 'f'], ['g', null]]);
        return t;
    }
    // A table aborted before its draw seated anyone (the countdown): the
    // entrants only, as gameLifecycle leaves it
    const unseated = (gameId, humans) => ({
        gameId,
        score: { team1: 0, team2: 0 },
        seatList: () => [],
        entrants: new Map(humans.map((u, i) => [`x${i}`, { isBot: false, username: u, presence: 'connected' }]))
    });

    test('aborted in the countdown: its planned teams are dropped; the other table\'s stay', () => {
        const t = roundOne();
        recordTableScores(t, unseated('g2', ['e', 'f', 'g']), { aborted: true });
        expect(t.rounds[0].games.get('g2').teams).toBeUndefined();
        const h = t.partnerHistory();
        expect(h.counts.has(P.pairKey('e', 'f'))).toBe(false);
        expect(h.last.has('e')).toBe(false);
        expect(h.counts.get(P.pairKey('a', 'b'))).toBe(1);
        // Scored as before: 0, aborted, no position
        expect(t.scoreboard.e.roundDetails[0]).toMatchObject({ teamScore: 0, aborted: true, position: null });
    });

    test('restored with the round in play: a pre-deal table scored as an abort adds no partnership', () => {
        const t = roundOne();
        expect(scoreGoneTable(t, 'g2')).toBe(true);
        expect(t.partnerHistory().counts.has(P.pairKey('e', 'f'))).toBe(false);
        // A table that was seated (its saved seats) keeps its teams
        const seats = [['a', 1], ['c', 2], ['b', 3], ['d', 4]].map(([username, position]) => ({ username, position }));
        expect(scoreGoneTable(t, 'g1', { tableScore: { score: { team1: 40, team2: -20 }, seats } })).toBe(true);
        expect(t.partnerHistory().counts.get(P.pairKey('a', 'b'))).toBe(1);
    });
});

describe('TournamentState pairings (shown openly, owner 2026-11-25)', () => {
    const TournamentState = require('../TournamentState');
    const make = () => {
        const t = new TournamentState('t-pairings', 'P', 's0', 'ann');
        for (const [i, u] of ['ann', 'bob', 'cat', 'dan', 'eve'].entries()) t.addPlayer(`s${i}`, u, 1);
        return t;
    };

    test('one entry per round from the saved teams; the planned round replaces or adds its entry', () => {
        const t = make();
        expect(t.pairings()).toEqual([]);
        t.startRound(1);
        const planned = { roundNumber: 1, tables: [{ gameId: null, teams: [['ann', 'bob'], ['cat', 'dan']] }, { gameId: null, teams: [['eve', null], [null, null]] }] };
        expect(t.pairings({ planned })).toEqual([planned]);
        t.addGameToRound('g1', ['ann', 'bob', 'cat', 'dan'], 0, [['ann', 'bob'], ['cat', 'dan']]);
        t.addGameToRound('g2', ['eve'], 3, [['eve', null], [null, null]]);
        expect(t.pairings()).toEqual([{ roundNumber: 1, tables: [
            { gameId: 'g1', teams: [['ann', 'bob'], ['cat', 'dan']] },
            { gameId: 'g2', teams: [['eve', null], [null, null]] },
        ] }]);
        // a table that never seated drops out, as from partnerHistory
        t.dropGameTeams('g1');
        expect(t.pairings()[0].tables.map((x) => x.gameId)).toEqual(['g2']);
        // only a 1-member table left: nothing to show
        expect(t.pairingsWire()).toBeNull();
        expect(t.pairingsField()).toEqual({});
        expect('pairings' in t.getClientState()).toBe(false);
        const p2 = { roundNumber: 2, tables: [{ gameId: null, teams: [['ann', 'cat'], ['bob', 'eve']] }] };
        t.startRound(2);
        expect(t.pairingsWire({ planned: p2 }).map((r) => r.roundNumber)).toEqual([1, 2]);
        // a rollback pops the round
        t.rounds.pop();
        expect(t.pairings().map((r) => r.roundNumber)).toEqual([1]);
    });

    test('a member missing from a round (sat out) is simply absent; the wire copies, never shares, the saved teams', () => {
        const t = make();
        t.startRound(1);
        const teams = [['ann', 'bob'], ['cat', null]];
        t.addGameToRound('g1', ['ann', 'bob', 'cat'], 1, teams);
        const wire = t.pairingsWire();
        expect(wire[0].tables[0].teams).toEqual(teams);
        wire[0].tables[0].teams[0][0] = 'x';
        expect(t.roundOfGame('g1').games.get('g1').teams[0][0]).toBe('ann');
        expect(JSON.stringify(wire)).not.toContain('dan');
    });
});
