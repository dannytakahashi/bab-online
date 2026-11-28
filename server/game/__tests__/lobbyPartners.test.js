/**
 * Rotate partners (game/lobbyPartners.js, owner 2026-11-28): the pairing
 * played least recently in the lobby, a normal draw with no history, a
 * reset when the four players change, ties at random through an
 * injectable rng, and nothing at all while the option is off.
 */

'use strict';

const lp = require('../lobbyPartners');
const { mulberry32 } = require('../../testUtils/gameDriver');

const [A, B, C, D, E] = ['user:Ann', 'user:Bo', 'user:Cy', 'user:Di', 'user:Ed'];
const KEYS = [A, B, C, D];
const P = (teams) => lp.pairingKey(teams);
const AB = [[A, B], [C, D]];
const AC = [[A, C], [B, D]];
const AD = [[A, D], [B, C]];

/** Play `n` games with the option `on` from `history`, recording each. */
function play(history, n, { on = true, keys = KEYS, rng = Math.random } = {}) {
    const games = [];
    let h = history;
    for (let i = 0; i < n; i++) {
        const teams = lp.planTeams({ on, history: h, keys, rng });
        games.push(teams);
        h = lp.record(h, teams || AB);
    }
    return { games, history: h };
}

describe('lobbyPartners', () => {
    test('the three pairings of four players', () => {
        const all = lp.pairingsOf([D, C, B, A]).map(P);
        expect(new Set(all).size).toBe(3);
        expect(all).toEqual([P(AB), P(AC), P(AD)]);
        expect(P([[D, C], [B, A]])).toBe(P(AB));
    });

    test('no history: a normal draw (first game, or on from the start)', () => {
        expect(lp.planTeams({ on: true, history: [], keys: KEYS })).toBeNull();
        expect(lp.planTeams({ on: true, history: undefined, keys: KEYS })).toBeNull();
    });

    test('off: always a normal draw, whatever the history', () => {
        expect(lp.planTeams({ on: false, history: [AB], keys: KEYS })).toBeNull();
        expect(lp.planTeams({ on: false, history: [AB, AC], keys: KEYS })).toBeNull();
    });

    test('turned on after game 1: game 2 new partners, game 3 the remaining pairing, then it cycles', () => {
        for (let seed = 1; seed <= 50; seed++) {
            const rng = mulberry32(seed);
            const history = lp.record([], AB); // game 1, a normal draw
            const { games } = play(history, 6, { rng });
            const seen = [P(AB), ...games.map(P)];
            // games 1-3 are the three pairings, then each repeats the one three games back
            expect(new Set(seen.slice(0, 3)).size).toBe(3);
            for (let i = 3; i < seen.length; i++) expect(seen[i]).toBe(seen[i - 3]);
            expect(games[0]).not.toBeNull();
        }
    });

    test('a full three-game cycle from the start: game 1 drawn, 2 and 3 rotate', () => {
        const rng = mulberry32(7);
        let h = [];
        expect(lp.planTeams({ on: true, history: h, keys: KEYS, rng })).toBeNull();
        h = lp.record(h, AC);
        const g2 = lp.planTeams({ on: true, history: h, keys: KEYS, rng });
        expect([P(AB), P(AD)]).toContain(P(g2));
        h = lp.record(h, g2);
        const g3 = lp.planTeams({ on: true, history: h, keys: KEYS, rng });
        expect(new Set([P(AC), P(g2), P(g3)]).size).toBe(3);
        h = lp.record(h, g3);
        expect(P(lp.planTeams({ on: true, history: h, keys: KEYS, rng }))).toBe(P(AC));
    });

    test('the least recent pairing wins, never-played counting as least recent', () => {
        // AB long ago, AD just now, AC never: AC
        expect(P(lp.planTeams({ on: true, history: [AB, AD], keys: KEYS }))).toBe(P(AC));
        // all played: the oldest (AC)
        expect(P(lp.planTeams({ on: true, history: [AC, AB, AD], keys: KEYS }))).toBe(P(AC));
        // a repeat counts by its latest game: AB, AC, AB -> AD (never), then AC (older than AB)
        expect(P(lp.planTeams({ on: true, history: [AB, AC, AB], keys: KEYS }))).toBe(P(AD));
        expect(P(lp.planTeams({ on: true, history: [AB, AC, AB, AD], keys: KEYS }))).toBe(P(AC));
    });

    test('ties are broken by the injected rng (every tied pairing reachable)', () => {
        const history = [AB];
        expect(P(lp.planTeams({ on: true, history, keys: KEYS, rng: () => 0 }))).toBe(P(AC));
        expect(P(lp.planTeams({ on: true, history, keys: KEYS, rng: () => 0.99 }))).toBe(P(AD));
        const counts = new Map();
        const rng = mulberry32(42);
        for (let i = 0; i < 2000; i++) {
            const k = P(lp.planTeams({ on: true, history, keys: KEYS, rng }));
            counts.set(k, (counts.get(k) || 0) + 1);
        }
        expect([...counts.keys()].sort()).toEqual([P(AC), P(AD)].sort());
        for (const n of counts.values()) expect(n).toBeGreaterThan(850);
        // a bad rng never breaks it
        expect(lp.planTeams({ on: true, history, keys: KEYS, rng: () => NaN })).not.toBeNull();
        expect(lp.planTeams({ on: true, history, keys: KEYS, rng: () => 1 })).not.toBeNull();
    });

    test('the key order of the table never matters', () => {
        const a = lp.planTeams({ on: true, history: [AB, AC], keys: [A, B, C, D] });
        const b = lp.planTeams({ on: true, history: [AB, AC], keys: [D, B, A, C] });
        expect(P(a)).toBe(P(b));
        expect(P(a)).toBe(P(AD));
    });

    test('a change of the player set resets the history: the next game is a normal draw', () => {
        let h = lp.record(lp.record([], AB), AC);
        // Di left, Ed joined
        const withEd = [A, B, C, E];
        expect(lp.run(h, withEd)).toEqual([]);
        expect(lp.planTeams({ on: true, history: h, keys: withEd })).toBeNull();
        // that game is recorded and forgets the old set
        h = lp.record(h, [[A, E], [B, C]]);
        expect(h).toEqual([[[A, E], [B, C]]]);
        // Di back for Ed: the set changed again, a normal draw (the old games are gone)
        expect(lp.planTeams({ on: true, history: h, keys: KEYS })).toBeNull();
        // and the Ed set's own history now rotates
        expect(lp.planTeams({ on: true, history: h, keys: withEd })).not.toBeNull();
    });

    test('a set that changed and changed back in the history only counts the latest run', () => {
        const other = [[A, E], [B, C]];
        const h = [AB, other, AC];
        expect(lp.run(h, KEYS)).toEqual([AC]);
        // AB is from before the change, so it does not count: AB and AD tie
        const picks = new Set();
        const rng = mulberry32(3);
        for (let i = 0; i < 100; i++) picks.add(P(lp.planTeams({ on: true, history: h, keys: KEYS, rng })));
        expect([...picks].sort()).toEqual([P(AB), P(AD)].sort());
    });

    test('bots count by their key', () => {
        const bot1 = 'bot:key-1';
        const bot2 = 'bot:key-2';
        const h = lp.record([], [[A, bot1], [B, C]]);
        expect(lp.planTeams({ on: true, history: h, keys: [A, B, C, bot1] })).not.toBeNull();
        // the bot removed and another added: another player
        expect(lp.planTeams({ on: true, history: h, keys: [A, B, C, bot2] })).toBeNull();
    });

    test('record keeps at most MAX_HISTORY games and ignores a malformed entry', () => {
        let h = [];
        for (let i = 0; i < 20; i++) h = lp.record(h, [AB, AC, AD][i % 3]);
        expect(h).toHaveLength(lp.MAX_HISTORY);
        expect(lp.record(h, null)).toEqual(h);
        expect(lp.record(h, [[A, A], [B, C]])).toEqual(h);
        expect(lp.normalizeHistory([AB, 'x', [[A]], AC, null])).toEqual([AB, AC]);
    });

    test('a malformed table (not four distinct keys) is a normal draw', () => {
        expect(lp.planTeams({ on: true, history: [AB], keys: [A, B, C] })).toBeNull();
        expect(lp.planTeams({ on: true, history: [AB], keys: [A, A, B, C] })).toBeNull();
    });

    test('planTeams returns fresh arrays (never the history\'s own)', () => {
        const h = [AB, AC];
        const t = lp.planTeams({ on: true, history: h, keys: KEYS });
        t[0][0] = 'x';
        expect(h).toEqual([AB, AC]);
    });

    test('userKey', () => {
        expect(lp.userKey('Ann')).toBe('user:Ann');
    });
});
