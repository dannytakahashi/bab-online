/**
 * playSearch: the exact solver against a plain rules.js minimax, and the
 * search's guard rails (scope, incomplete memory, determinism, never losing
 * a winnable trick as last to play).
 */

const rules = require('../../rules');
const { Solver, searchCard, readPosition, sampleDeal, pickByBidFit, teamScore, SEARCH } = require('../playSearch');
const { selectOptimalCard, getLegalCards, estimateOwnTricks } = require('../BotStrategy');

const SUITS = ['spades', 'hearts', 'diamonds', 'clubs'];
const RANKS = ['2', '3', '4', '5', '6', '7', '8', '9', '10', 'J', 'Q', 'K', 'A'];

function mulberry32(seed) {
    let a = seed >>> 0;
    return function next() {
        a = (a + 0x6D2B79F5) | 0;
        let t = Math.imul(a ^ (a >>> 15), 1 | a);
        t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
        return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };
}

const card = (suit, rank) => ({ suit, rank });
const isTrump = (c, trump) => c.suit === 'joker' || c.suit === trump.suit;
const code = (c) => (c.suit === 'joker' ? 4 : SUITS.indexOf(c.suit)) * 17 + rules.RANK_VALUES[c.rank];

function fullDeck() {
    const d = [];
    for (const s of SUITS) for (const r of RANKS) d.push(card(s, r));
    d.push(card('joker', 'HI'), card('joker', 'LO'));
    return d;
}

function shuffle(d, rng) {
    for (let i = d.length - 1; i > 0; i--) {
        const j = Math.floor(rng() * (i + 1));
        [d[i], d[j]] = [d[j], d[i]];
    }
    return d;
}

/** Tricks the side of `me` takes with every hand visible: plain minimax over rules.js. */
function minimax(hands, played, lead, tb, trump, me) {
    const n = played.filter(Boolean).length;
    if (n === 4) {
        const w = rules.determineWinner(played, lead, trump);
        const won = (w & 1) === (me & 1) ? 1 : 0;
        if (hands[1].length + hands[2].length + hands[3].length + hands[4].length === 0) return won;
        return won + minimax(hands, [undefined, undefined, undefined, undefined], w, tb, trump, me);
    }
    const pos = ((lead - 1 + n) % 4) + 1;
    const hand = hands[pos];
    const leadCard = played[lead - 1];
    const maxing = (pos & 1) === (me & 1);
    let best = maxing ? -1 : 99;
    for (const c of hand) {
        const rest = hand.filter(x => x !== c);
        if (!rules.isLegalMove(c, rest, leadCard || c, n === 0, trump, tb, pos, lead)) continue;
        const h2 = hands.slice();
        h2[pos] = rest;
        const p2 = played.slice();
        p2[pos - 1] = c;
        const v = minimax(h2, p2, lead, tb || isTrump(c, trump), trump, me);
        if (maxing ? v > best : v < best) best = v;
    }
    return best;
}

describe('Solver', () => {
    test('matches a rules.js minimax on random deals, mid-trick roots and no-trump included', () => {
        const rng = mulberry32(20261114);
        const solver = new Solver();
        let checks = 0;
        let noTrumpDeals = 0;
        let hiDeals = 0;
        for (let t = 0; t < 700; t++) {
            const hs = 2 + Math.floor(rng() * 3);
            let d = fullDeck();
            // A short deck most of the time, so suits and trump interact
            if (rng() < 0.7) {
                const keep = SUITS.slice(0, 2 + Math.floor(rng() * 3));
                d = d.filter(c => c.suit === 'joker' || (keep.includes(c.suit) && RANKS.indexOf(c.rank) >= 6));
            }
            shuffle(d, rng);
            if (d.length < 4 * hs + 1) continue;
            const hands = [null];
            for (let p = 1; p <= 4; p++) hands[p] = d.slice((p - 1) * hs, p * hs);
            const trump = d[4 * hs];
            if (trump.suit === 'joker') noTrumpDeals++;
            if ([1, 2, 3, 4].some(p => hands[p].some(c => c.rank === 'HI'))) hiDeals++;

            const lead = 1 + Math.floor(rng() * 4);
            let tb = rng() < 0.5;
            const k = Math.floor(rng() * 4);
            const played = [undefined, undefined, undefined, undefined];
            const table = [];
            for (let i = 0; i < k; i++) {
                const pos = ((lead - 1 + i) % 4) + 1;
                const hand = hands[pos];
                const legal = hand.filter(c => rules.isLegalMove(c, hand.filter(x => x !== c), played[lead - 1] || c, i === 0, trump, tb, pos, lead));
                const c = legal[Math.floor(rng() * legal.length)];
                hands[pos] = hand.filter(x => x !== c);
                played[pos - 1] = c;
                table.push({ card: c, owner: pos, onTable: true });
                if (isTrump(c, trump)) tb = true;
            }
            const me = ((lead - 1 + k) % 4) + 1;
            const myHand = hands[me];
            const legal = myHand.filter(c => rules.isLegalMove(c, myHand.filter(x => x !== c), played[lead - 1] || c, k === 0, trump, tb, me, lead));

            const live = [];
            for (let p = 1; p <= 4; p++) for (const c of hands[p]) live.push({ card: c, owner: p });
            for (const x of table) live.push(x);
            solver.load(live, trump.suit === 'joker' ? 4 : SUITS.indexOf(trump.suit), me);
            solver.nodes = 0;
            solver.nodeLimit = Infinity;
            let handsMask = 0;
            for (let p = 1; p <= 4; p++) handsMask |= solver.handMask[p];
            solver.setTable(table.map(x => solver.index.get(code(x.card))));
            let guess = Math.floor(rng() * (myHand.length + 1));
            for (const c of legal) {
                const h2 = hands.slice();
                h2[me] = myHand.filter(x => x !== c);
                const p2 = played.slice();
                p2[me - 1] = c;
                const want = minimax(h2, p2, lead, tb || isTrump(c, trump), trump, me);
                guess = solver.valueAfter(handsMask, lead, tb, me, c, guess, myHand.length);
                expect(guess).toBe(want);
                checks++;
            }
        }
        expect(checks).toBeGreaterThan(1000);
        expect(noTrumpDeals).toBeGreaterThan(10);
        expect(hiDeals).toBeGreaterThan(100);
    });

    test('stops at its node limit', () => {
        const rng = mulberry32(3);
        const d = shuffle(fullDeck(), rng);
        const live = [];
        for (let p = 1; p <= 4; p++) for (const c of d.slice((p - 1) * 7, p * 7)) live.push({ card: c, owner: p });
        const solver = new Solver();
        solver.load(live, 0, 1);
        solver.nodes = 0;
        solver.nodeLimit = 50;
        solver.setTable([]);
        let handsMask = 0;
        for (let p = 1; p <= 4; p++) handsMask |= solver.handMask[p];
        const lead = d.slice(0, 7).find(c => !isTrump(c, { suit: 'spades' })) || d[0];
        expect(() => solver.valueAfter(handsMask, 1, true, 1, lead, 3, 7)).toThrow();
        expect(solver.nodes).toBeLessThanOrEqual(51);
    });
});

/** Play a hand out with selectOptimalCard in every seat, calling `onDecision` for each play. */
function playHand(rng, hs, onDecision) {
    const d = shuffle(fullDeck(), rng);
    const hands = [null];
    for (let p = 1; p <= 4; p++) hands[p] = d.slice((p - 1) * hs, p * hs);
    const trump = d[4 * hs];
    const memory = { playedCards: [], trumpPlayed: [], acesPlayed: {}, trickIndex: 0, totalCardsPlayed: 0 };
    const tricks = { team1: 0, team2: 0 };
    const bid = Math.floor(hs / 3);
    const ctx = () => ({
        playerBids: [String(bid), '1', '0', '0'],
        bids: { team1: bid, team2: 1 },
        tricks: { ...tricks },
        team1Mult: 1,
        team2Mult: 1
    });
    let lead = 1 + Math.floor(rng() * 4);
    let tb = false;
    for (let t = 0; t < hs; t++) {
        const played = [undefined, undefined, undefined, undefined];
        let leadCard = null;
        for (let i = 0; i < 4; i++) {
            const pos = ((lead - 1 + i) % 4) + 1;
            const hand = hands[pos];
            const legal = getLegalCards(hand, leadCard, i === 0, trump, tb, pos, lead);
            const snapshot = { ...memory, playedCards: memory.playedCards.slice() };
            const chosen = selectOptimalCard(hand, played, leadCard, i === 0 ? null : lead, trump, tb, pos, snapshot, hs, ctx(), 'mary');
            onDecision({ hand, legal, chosen, played: played.slice(), lead, leadCard, i, pos, trump, tb, memory: snapshot, hs, ctx: ctx() });
            expect(legal).toContain(chosen);
            hands[pos] = hand.filter(c => c !== chosen);
            played[pos - 1] = chosen;
            if (i === 0) leadCard = chosen;
            if (isTrump(chosen, trump)) tb = true;
            memory.playedCards.push({ suit: chosen.suit, rank: chosen.rank, position: pos, trickIndex: memory.trickIndex, isLead: pos === lead });
        }
        const w = rules.determineWinner(played, lead, trump);
        tricks[w % 2 === 1 ? 'team1' : 'team2']++;
        memory.trickIndex++;
        lead = w;
    }
}

describe('searchCard', () => {
    test('whole hands: every play is legal, and the last seat never loses a trick it could win', () => {
        const rng = mulberry32(77);
        let lastSeatLosses = 0;
        let searched = 0;
        for (let g = 0; g < 30; g++) {
            const hs = [3, 4, 5, 6, 7, 9][g % 6];
            playHand(rng, hs, (s) => {
                if (s.hand.length <= SEARCH.maxCards && s.legal.length > 1) searched++;
                if (s.i !== 3) return;
                const after = s.played.slice();
                after[s.pos - 1] = s.chosen;
                const winner = rules.determineWinner(after, s.lead, s.trump);
                if ((winner & 1) === (s.pos & 1)) return;
                lastSeatLosses++;
                for (const c of s.legal) {
                    const alt = s.played.slice();
                    alt[s.pos - 1] = c;
                    expect(rules.determineWinner(alt, s.lead, s.trump)).not.toBe(s.pos);
                }
            });
        }
        expect(searched).toBeGreaterThan(150);
        expect(lastSeatLosses).toBeGreaterThan(10);
    });

    test('the same position always gives the same card, and Math.random is never used', () => {
        const rng = mulberry32(5);
        const seen = [];
        playHand(rng, 6, (s) => seen.push(s));
        const spy = jest.spyOn(Math, 'random').mockImplementation(() => { throw new Error('Math.random used'); });
        try {
            let compared = 0;
            for (const s of seen) {
                if (s.legal.length < 2) continue;
                const q = {
                    hand: s.hand, legal: s.legal, ruleCard: s.legal[0], playedCards: s.played, leadPosition: s.i === 0 ? null : s.lead,
                    trump: s.trump, trumpBroken: s.tb, position: s.pos, memory: s.memory, handSize: s.hs, playContext: s.ctx
                };
                const a = searchCard(q);
                const b = searchCard(q);
                expect(b).toBe(a);
                compared++;
            }
            expect(compared).toBeGreaterThan(5);
        } finally {
            spy.mockRestore();
        }
    });

    test('keeps out when the memory does not cover the hand (a bot seated mid-hand)', () => {
        const rng = mulberry32(9);
        const seen = [];
        playHand(rng, 6, (s) => seen.push(s));
        const late = seen.find(s => s.hand.length === 3 && s.legal.length > 1);
        expect(late).toBeDefined();
        const q = {
            hand: late.hand, legal: late.legal, ruleCard: late.legal[0], playedCards: late.played, leadPosition: late.i === 0 ? null : late.lead,
            trump: late.trump, trumpBroken: late.tb, position: late.pos, handSize: late.hs, playContext: late.ctx
        };
        const stats = {};
        searchCard({ ...q, memory: late.memory, stats });
        expect(stats.samples).toBeGreaterThanOrEqual(SEARCH.minSamples);
        // No memory, a memory missing one trick, and a memory without lead flags
        expect(searchCard({ ...q, memory: null })).toBeNull();
        const short = { ...late.memory, playedCards: late.memory.playedCards.slice(4) };
        expect(searchCard({ ...q, memory: short })).toBeNull();
        const unflagged = { ...late.memory, playedCards: late.memory.playedCards.map(e => ({ ...e, isLead: undefined })) };
        expect(searchCard({ ...q, memory: unflagged })).toBeNull();
    });

    test('out of scope: big hands and forced plays return null', () => {
        const hand = fullDeck().filter(c => c.suit === 'hearts').slice(0, SEARCH.maxCards + 1);
        const base = {
            playedCards: [undefined, undefined, undefined, undefined], leadPosition: null, trump: card('spades', '2'),
            trumpBroken: false, position: 1, memory: { playedCards: [], trickIndex: 0 }, playContext: null
        };
        expect(searchCard({ ...base, hand, legal: hand, ruleCard: hand[0], handSize: hand.length })).toBeNull();
        const two = hand.slice(0, 2);
        expect(searchCard({ ...base, hand: two, legal: [two[0]], ruleCard: two[0], handSize: 2 })).toBeNull();
    });

    test('sampled deals respect shown voids and the cap a HI-joker lead puts on an opponent', () => {
        // Hearts trump. Trick 0: seat 1 led the HI joker, seat 2 (an opponent)
        // followed with the 9 of hearts, so it holds no higher trump; seat 3
        // followed low, seat 4 threw a club, so it has no trump at all.
        const trump = card('hearts', '2');
        const memory = {
            trickIndex: 1,
            playedCards: [
                { suit: 'joker', rank: 'HI', position: 1, trickIndex: 0, isLead: true },
                { suit: 'hearts', rank: '9', position: 2, trickIndex: 0, isLead: false },
                { suit: 'hearts', rank: '3', position: 3, trickIndex: 0, isLead: false },
                { suit: 'clubs', rank: '4', position: 4, trickIndex: 0, isLead: false }
            ]
        };
        const hand = [card('spades', 'A'), card('spades', '5'), card('diamonds', 'K')];
        const pos = readPosition(hand, [undefined, undefined, undefined, undefined], null, trump, 1, memory, 4);
        expect(pos).not.toBeNull();
        const rng = mulberry32(1);
        for (let i = 0; i < 200; i++) {
            const deal = sampleDeal(pos, rng);
            if (!deal) continue;
            expect(deal[2].every(c => !isTrump(c, trump) || rules.RANK_VALUES[c.rank] < rules.RANK_VALUES['9'])).toBe(true);
            expect(deal[4].every(c => !isTrump(c, trump))).toBe(true);
            expect(deal[2]).toHaveLength(3);
            expect(deal[3]).toHaveLength(3);
            expect(deal[4]).toHaveLength(3);
            const all = [...deal[2], ...deal[3], ...deal[4]].map(code);
            expect(new Set(all).size).toBe(9);
            for (const c of [...hand, trump, ...memory.playedCards]) expect(all).not.toContain(code(c));
        }
    });

    test('bid fit: sampled hands lean toward what their owners bid', () => {
        // 4-card hand, hearts trump, nothing played. Seat 2 bid 3, seat 4 bid 0:
        // the deals kept should give seat 2 clearly more trick-taking power.
        const trump = card('hearts', '2');
        const hand = [card('spades', '7'), card('spades', '5'), card('diamonds', '6'), card('clubs', '4')];
        const pos = readPosition(hand, [undefined, undefined, undefined, undefined], null, trump, 1, { playedCards: [], trickIndex: 0 }, 4);
        const rng = mulberry32(11);
        const deals = [];
        while (deals.length < 300) {
            const d = sampleDeal(pos, rng);
            if (d) deals.push(d);
        }
        const q = {
            playContext: { playerBids: ['0', '3', '1', '0'] },
            estimateTricks: (h) => estimateOwnTricks(h, trump, 4)
        };
        const kept = pickByBidFit(deals, 60, pos, q, SEARCH, rng);
        expect(kept).toHaveLength(60);
        const mean = (list, seat) => list.reduce((sum, d) => sum + q.estimateTricks(d[seat]), 0) / list.length;
        expect(mean(kept, 2)).toBeGreaterThan(mean(deals, 2) + 0.5);
        expect(mean(kept, 4)).toBeLessThan(mean(deals, 4));
        expect(mean(kept, 2)).toBeGreaterThan(mean(kept, 4) + 1);
        // No bids to go by (or only bores): the first deals are kept as drawn
        expect(pickByBidFit(deals, 60, pos, { ...q, playContext: { playerBids: ['0', 'B', '2B', '3B'] } }, SEARCH, rng)).toEqual(deals.slice(0, 60));
    });

    test('last seat: a player who closed a trick the other side won holds nothing that would have won it', () => {
        // Hearts trump. Trick 0: seat 1 led the K of spades and it held; seat 4,
        // last to play, followed with the 5, so it has no spade above the K.
        // Trick 1: seat 1 led the Q of clubs, seat 2 followed, seat 3 threw a
        // diamond, and seat 4 threw a diamond instead of trumping: no trump.
        const trump = card('hearts', '2');
        const memory = {
            trickIndex: 2,
            playedCards: [
                { suit: 'spades', rank: 'K', position: 1, trickIndex: 0, isLead: true },
                { suit: 'spades', rank: '3', position: 2, trickIndex: 0, isLead: false },
                { suit: 'spades', rank: '4', position: 3, trickIndex: 0, isLead: false },
                { suit: 'spades', rank: '5', position: 4, trickIndex: 0, isLead: false },
                { suit: 'clubs', rank: 'Q', position: 1, trickIndex: 1, isLead: true },
                { suit: 'clubs', rank: '6', position: 2, trickIndex: 1, isLead: false },
                { suit: 'diamonds', rank: '3', position: 3, trickIndex: 1, isLead: false },
                { suit: 'diamonds', rank: '4', position: 4, trickIndex: 1, isLead: false }
            ]
        };
        const hand = [card('spades', '9'), card('diamonds', 'K'), card('clubs', '9')];
        const none = [undefined, undefined, undefined, undefined];
        const rng = mulberry32(2);
        const sample = (pos) => {
            const out = [];
            while (out.length < 200) {
                const d = sampleDeal(pos, rng);
                if (d) out.push(d);
            }
            return out;
        };
        const on = sample(readPosition(hand, none, null, trump, 1, memory, 5));
        expect(on.every(d => d[4].every(c => !isTrump(c, trump) && !(c.suit === 'spades' && c.rank === 'A')))).toBe(true);
        // Seat 2 was not last: it may still hold the ace of spades or a trump
        expect(on.some(d => d[2].some(c => isTrump(c, trump)))).toBe(true);
        // Seat 3 threw off on its partner's winning trick: no inference beyond the club void
        expect(on.some(d => d[3].some(c => isTrump(c, trump)))).toBe(true);
        expect(on.every(d => d[3].every(c => c.suit !== 'clubs'))).toBe(true);
        const off = sample(readPosition(hand, none, null, trump, 1, memory, 5, false));
        expect(off.some(d => d[4].some(c => isTrump(c, trump)))).toBe(true);
    });

    /** Up to `n` sampled deals in at most 4n draws: never loops on a dead position. */
    const boundedSample = (pos, rng, n) => {
        const out = [];
        for (let i = 0; i < 4 * n && out.length < n; i++) {
            const d = sampleDeal(pos, rng);
            if (d) out.push(d);
        }
        return out;
    };

    test('last seat: a player who declines a ruff and ruffs later is read as holding trump again', () => {
        // Hearts trump, 5-card hand. Trick 0: seat 1 led the K of spades and it
        // held; seat 4, last, threw a diamond instead of ruffing (no trump, as
        // read). Trick 1: seat 1 led the Q of spades and seat 4 ruffed with the
        // 5 of hearts, so it did hold trump: the read is lifted. Seat 4 then
        // led the 8 of clubs and seat 1 (the bot) is to play.
        const trump = card('hearts', '2');
        const trick0 = [
            { suit: 'spades', rank: 'K', position: 1, trickIndex: 0, isLead: true },
            { suit: 'spades', rank: '3', position: 2, trickIndex: 0, isLead: false },
            { suit: 'spades', rank: '4', position: 3, trickIndex: 0, isLead: false },
            { suit: 'diamonds', rank: '4', position: 4, trickIndex: 0, isLead: false }
        ];
        const trick1 = (seat4) => [
            { suit: 'spades', rank: 'Q', position: 1, trickIndex: 1, isLead: true },
            { suit: 'spades', rank: '6', position: 2, trickIndex: 1, isLead: false },
            { suit: 'spades', rank: '7', position: 3, trickIndex: 1, isLead: false },
            { ...seat4, position: 4, trickIndex: 1, isLead: false }
        ];
        const ruffed = { trickIndex: 2, playedCards: [...trick0, ...trick1(card('hearts', '5'))] };
        const declinedTwice = { trickIndex: 2, playedCards: [...trick0, ...trick1(card('diamonds', '5'))] };
        const hand = [card('clubs', 'K'), card('clubs', '3'), card('hearts', '9')];
        const table = [undefined, undefined, undefined, card('clubs', '8')];
        const rng = mulberry32(3);

        const lifted = readPosition(hand, table, 4, trump, 1, ruffed, 5);
        expect(lifted).not.toBeNull();
        expect(lifted.loose).toBeNull(); // no read left on anyone
        const seat4 = lifted.others.find(o => o.pos === 4);
        expect(seat4.need).toBe(2);
        expect(lifted.unseen.filter(c => isTrump(c, trump)).every(c => seat4.allowed.has(code(c)))).toBe(true);
        const deals = boundedSample(lifted, rng, 200);
        expect(deals).toHaveLength(200);
        expect(deals.some(d => d[4].some(c => isTrump(c, trump)))).toBe(true);
        // Still void in spades: that one is a rule, not a read
        expect(deals.every(d => d[4].every(c => c.suit !== 'spades'))).toBe(true);

        // Declining twice keeps the read: no trump for seat 4
        const kept = readPosition(hand, table, 4, trump, 1, declinedTwice, 5);
        expect(boundedSample(kept, rng, 200).every(d => d[4].every(c => !isTrump(c, trump)))).toBe(true);

        // The search runs on the lifted read and plays a legal card
        const legal = getLegalCards(hand, table[3], false, trump, true, 1, 4);
        expect(legal).toHaveLength(2);
        const ctx = { playerBids: ['2', '1', '1', '1'], bids: { team1: 3, team2: 2 }, tricks: { team1: 1, team2: 1 }, team1Mult: 1, team2Mult: 1 };
        const stats = {};
        const q = { hand, legal, ruleCard: legal[0], playedCards: table, leadPosition: 4, trump, trumpBroken: true, position: 1, memory: ruffed, handSize: 5, playContext: ctx, stats };
        const found = searchCard(q);
        expect(stats.samples).toBeGreaterThanOrEqual(SEARCH.minSamples);
        if (found !== null) expect(legal).toContain(found);
        const chosen = selectOptimalCard(hand, table, table[3], 4, trump, true, 1, ruffed, 5, ctx, 'mary');
        expect(legal).toContain(chosen);
    });

    test('last seat: reads that leave a hand too few cards are dropped, not a reason to give up', () => {
        // Hearts trump, 7-card hand, the bot (seat 1) holds the top five
        // diamonds. Seat 4 showed out of spades and clubs, each time throwing a
        // diamond instead of ruffing; seats 2 and 3 threw diamonds too. Read
        // literally seat 4 holds only diamonds, and just two are left for its
        // five cards: the reads must be wrong, so the search deals from the
        // rules alone (any trump for seat 4) instead of returning nothing.
        const trump = card('hearts', '2');
        const memory = {
            trickIndex: 2,
            playedCards: [
                { suit: 'spades', rank: 'A', position: 1, trickIndex: 0, isLead: true },
                { suit: 'diamonds', rank: '5', position: 2, trickIndex: 0, isLead: false },
                { suit: 'diamonds', rank: '6', position: 3, trickIndex: 0, isLead: false },
                { suit: 'diamonds', rank: '2', position: 4, trickIndex: 0, isLead: false },
                { suit: 'clubs', rank: 'A', position: 1, trickIndex: 1, isLead: true },
                { suit: 'diamonds', rank: '7', position: 2, trickIndex: 1, isLead: false },
                { suit: 'diamonds', rank: '8', position: 3, trickIndex: 1, isLead: false },
                { suit: 'diamonds', rank: '3', position: 4, trickIndex: 1, isLead: false }
            ]
        };
        const hand = ['A', 'K', 'Q', 'J', '10'].map(r => card('diamonds', r));
        const none = [undefined, undefined, undefined, undefined];
        const pos = readPosition(hand, none, null, trump, 1, memory, 7);
        expect(pos).not.toBeNull();
        expect(pos.loose).toBeNull();
        const deals = boundedSample(pos, mulberry32(4), 100);
        expect(deals.length).toBeGreaterThanOrEqual(SEARCH.minSamples);
        expect(deals.every(d => d[4].length === 5 && d[4].every(c => c.suit !== 'spades' && c.suit !== 'clubs'))).toBe(true);
        expect(deals.some(d => d[4].some(c => isTrump(c, trump)))).toBe(true);
        const ctx = { playerBids: ['3', '1', '1', '1'], bids: { team1: 4, team2: 2 }, tricks: { team1: 2, team2: 0 }, team1Mult: 1, team2Mult: 1 };
        const stats = {};
        const found = searchCard({ hand, legal: hand, ruleCard: hand[4], playedCards: none, leadPosition: null, trump, trumpBroken: false, position: 1, memory, handSize: 7, playContext: ctx, stats });
        expect(stats.samples).toBeGreaterThanOrEqual(SEARCH.minSamples);
        if (found !== null) expect(hand).toContain(found);
    });

    describe('lowest-card reads', () => {
        const none = [undefined, undefined, undefined, undefined];
        const trump = card('hearts', '2');

        /** '10S', 'KH', 'XH' (HI joker), 'XL' (LO joker) */
        const parse = (t) => t[0] === 'X'
            ? card('joker', t === 'XH' ? 'HI' : 'LO')
            : card({ S: 'spades', H: 'hearts', D: 'diamonds', C: 'clubs' }[t.slice(-1)], t.slice(0, -1));
        const cards = (text) => text.split(' ').map(parse);

        /** Tricks as [who led, 'four cards in play order']. */
        const remember = (...tricks) => ({
            trickIndex: tricks.length,
            playedCards: tricks.flatMap(([lead, text], trickIndex) => cards(text).map((c, i) => (
                { ...c, position: ((lead - 1 + i) % 4) + 1, trickIndex, isLead: i === 0 }
            )))
        });

        /** Seat 1 (the bot) to lead after these tricks, lowest-card reads on. */
        const readAfter = (handText, ...tricks) => {
            const hand = cards(handText);
            const pos = readPosition(hand, none, null, trump, 1, remember(...tricks), hand.length + tricks.length, true, true);
            expect(pos).not.toBeNull();
            return pos;
        };

        /** Which of these cards may the hand of `seat` hold in this list of hands? */
        const mayHold = (list, seat, text) => text.split(' ').filter(t => list.find(o => o.pos === seat).allowed.has(code(parse(t)))).join(' ');

        test('floor: a player who follows without taking the trick holds nothing lower in the suit', () => {
            const pos = readAfter('4D 5D 6D', [1, 'KS 7S 5S 9S']);
            expect(mayHold(pos.lowest, 2, '3S 6S 8S')).toBe('8S');
            expect(mayHold(pos.lowest, 3, '3S 4S 6S 8S')).toBe('6S 8S'); // partner's too
            expect(mayHold(pos.lowest, 4, '3S 8S 10S')).toBe('10S');
            // Other suits stay open, and the plain lists know nothing of it
            expect(mayHold(pos.lowest, 2, '2C 3H 3D')).toBe('2C 3H 3D');
            expect(mayHold(pos.others, 2, '3S 6S 8S')).toBe('3S 6S 8S');
        });

        test('no floor for a card that takes the trick, a ruff or a discard', () => {
            const pos = readAfter('4D 5D', [4, '9S 3S 10S JS'], [1, 'QC AC 6H 8D'], [1, 'JC 4C 7D 2S']);
            expect(mayHold(pos.lowest, 2, '4S 5S KS')).toBe('4S 5S KS'); // the 10 took over the trick
            expect(mayHold(pos.lowest, 3, '4S QS 3H 3D')).toBe('4S QS 3H 3D'); // so did the jack; then a ruff, then a discard
            expect(mayHold(pos.lowest, 4, '4S 3D')).toBe('4S 3D'); // led the 9, then discarded
            expect(mayHold(pos.lowest, 2, '3C 5C')).toBe('5C'); // the one losing follow
        });

        test('ceiling: from the 3rd seat on, nothing above an opponent\'s winning card', () => {
            // The bot's king wins: seat 2 plays third, seat 3 last
            const third = readAfter('4D 5D 6D', [4, '10S KS 7S 4S']);
            expect(mayHold(third.lowest, 2, '6S 8S QS AS')).toBe('8S QS');
            expect(mayHold(third.others, 2, 'AS')).toBe('AS');
            // Under partner's winner there is only the floor
            expect(mayHold(third.lowest, 3, '3S 8S AS')).toBe('8S AS');
            // A 2nd seat may duck: only the floor
            const second = readAfter('4D 5D 6D', [1, 'KS 7S 5S 4S']);
            expect(mayHold(second.lowest, 2, '6S 8S AS')).toBe('8S AS');
        });

        test('of two ceilings in a suit the lower one stands', () => {
            // Seat 2 loses under the bot's 10, later under the bot's king
            const pos = readAfter('4D 5D', [4, '9S 10S 3S 4S'], [1, 'KC 2C 3C AC'], [4, 'JS KS 5S 6S']);
            expect(mayHold(pos.lowest, 2, '7S 8S QS AS')).toBe('7S 8S');
        });

        test('the last-seat reads hold in the same deals', () => {
            // Seat 4 closes a trick the bot wins with a club: no trump
            const pos = readAfter('4D 5D 6D', [1, 'KS 7S 5S 3C']);
            expect(mayHold(pos.lowest, 4, '3H 8H XL 3D')).toBe('3D');
            expect(mayHold(pos.lowest, 2, '3S 8S')).toBe('8S');
        });

        test('last-seat reads that leave a hand too few cards are dropped, the lowest-card reads stay', () => {
            // Seat 4 has only trump left; its 4 under seat 3's 5 would deny it every other one
            const pos = readAfter('9C 10C', [1, 'KS AS 4S 3C'], [2, 'AC 5C 3D 4C'], [2, '7D 8D 3H 9D'], [4, '6H AH 7H 8H'], [1, 'QD JD 5H 4H']);
            expect(mayHold(pos.lowest, 4, '9H 10H')).toBe('9H 10H');
            expect(mayHold(pos.lowest, 2, '10D KD')).toBe('KD');
            expect(mayHold(pos.others, 2, '10D KD')).toBe('10D KD');
        });

        test('no ceiling when a ruff is winning: the suit could not have won', () => {
            const pos = readAfter('4D 5D 6D', [4, '10S 5H 7S 4S']);
            expect(mayHold(pos.lowest, 2, '6S 8S AS')).toBe('8S AS');
        });

        test('a king under the ace is a void', () => {
            const pos = readAfter('4D 5D 6D', [4, '10S AS KS 4S']);
            expect(mayHold(pos.lowest, 2, '2S 3S 5S 9S JS QS')).toBe('');
        });

        test('trump is read like any suit', () => {
            const pos = readAfter('4D 5D 6D', [4, '8H XL 5H 6H']);
            expect(mayHold(pos.lowest, 2, '3H 4H 7H AH XH')).toBe('7H AH');
            expect(mayHold(pos.lowest, 3, '3H 7H XH')).toBe('7H XH');
        });

        test('a HI-joker lead forces its opponents\' highest trump: no floor for them, one for the partner', () => {
            const pos = readAfter('4D 5D 6D', [1, 'XH 9H 6H 7H']);
            expect(mayHold(pos.lowest, 2, '3H 5H 8H 10H')).toBe('3H 5H 8H');
            expect(mayHold(pos.lowest, 4, '3H 5H 8H')).toBe('3H 5H');
            expect(mayHold(pos.lowest, 3, '3H 5H 8H XL')).toBe('8H XL');
        });

        test('the cards on the table are read too', () => {
            const hand = cards('4D 5D 6D');
            const pos = readPosition(hand, [undefined, card('spades', 'K'), card('spades', '7'), card('spades', '9')], 2, trump, 1, remember(), 3, true, true);
            expect(mayHold(pos.lowest, 3, '6S 8S AS')).toBe('8S AS');
            expect(mayHold(pos.lowest, 4, '8S 10S AS')).toBe('10S AS');
        });

        test('a player who shows a card outside its window is not read again this hand', () => {
            const pos = readAfter('4D 5D', [1, 'KS 9S 5S 3S'], [1, 'QS 6S 7S 8S'], [1, 'KC 9C 5C 3C']);
            expect(mayHold(pos.lowest, 2, '4S 10S AS 2C 6C AC')).toBe('4S 10S AS 2C 6C AC');
            // The others still are
            expect(mayHold(pos.lowest, 3, '4S 10S 4C 6C')).toBe('10S 6C');
            // Above the ceiling counts as well: seat 2 had the ace after all
            const above = readAfter('4D 5D 6D', [4, '10S KS 7S 4S'], [1, 'QS AS 8S 9S']);
            expect(mayHold(above.lowest, 2, '3S 5S JS')).toBe('3S 5S JS');
        });

        test('nine sampled deals in ten honour the reads, the rest ignore them', () => {
            const pos = readAfter('4D 5D 6D', [1, 'KS 9S 8S 3S']);
            const broken = (p) => {
                const rng = mulberry32(5);
                let n = 0;
                for (let i = 0; i < 6000; i++) {
                    if (sampleDeal(p, rng)[2].some(c => c.suit === 'spades' && rules.RANK_VALUES[c.rank] < 9)) n++;
                }
                return n;
            };
            const plain = broken({ ...pos, lowest: null });
            expect(plain).toBeGreaterThan(1000);
            expect(broken(pos) / plain).toBeGreaterThan(0.07);
            expect(broken(pos) / plain).toBeLessThan(0.13);
        });

        test('a draw the reads dead-end is dealt without them', () => {
            const pos = readAfter('4D 5D 6D', [1, 'KS 9S 8S 3S']);
            const dead = { ...pos, lowest: pos.lowest.map(o => ({ ...o, allowed: new Set() })) };
            expect(sampleDeal({ ...dead, others: dead.lowest }, () => 0.5)).toBeNull();
            const rng = mulberry32(6);
            for (let i = 0; i < 100; i++) expect(sampleDeal(dead, rng)).not.toBeNull();
        });

        test('reads that leave a hand too few cards are dropped: the search deals as without them', () => {
            // Seat 4 is void in three suits and played the queen of diamonds
            // under the ace, but two more diamonds must be in its hand and only
            // the king is above the queen
            const tricks = [[1, 'AS 3S 4S 5D'], [1, 'AC 3C 4C 6D'], [1, 'AH 3H 4H 7D'], [1, 'AD 2D 3D QD']];
            const pos = readAfter('KS 9C', ...tricks);
            expect(pos.lowest).toBeNull();
            const hand = cards('KS 9C');
            const search = (lowestCardInference) => {
                const stats = { detail: true };
                const found = searchCard({
                    hand, legal: hand, ruleCard: hand[1], playedCards: none, leadPosition: null, trump, trumpBroken: true, position: 1,
                    memory: remember(...tricks), handSize: 6, options: { lowestCardInference }, stats,
                    playContext: { playerBids: ['3', '1', '1', '0'], bids: { team1: 4, team2: 1 }, tricks: { team1: 4, team2: 0 }, team1Mult: 1, team2Mult: 1 }
                });
                return { found, stats };
            };
            expect(search(true).stats.samples).toBeGreaterThanOrEqual(SEARCH.minSamples);
            expect(search(true)).toEqual(search(false));
        });

        test('with nothing to read, or the setting off, deals are what they were', () => {
            expect(readAfter('4D 5D 6D').lowest).toBeNull();
            const hand = cards('4D 5D 6D');
            const memory = remember([1, 'KS 9S 8S 3S']);
            // Off is the default of readPosition: the play-outs' sampler
            expect(readPosition(hand, none, null, trump, 1, memory, 4).lowest).toBeNull();
            const totals = (options) => {
                const stats = { detail: true };
                searchCard({
                    hand: cards('4D QS 6D'), legal: cards('4D QS 6D'), ruleCard: card('diamonds', '4'), playedCards: none, leadPosition: null,
                    trump, trumpBroken: false, position: 1, memory, handSize: 4, options, stats,
                    playContext: { playerBids: ['1', '1', '1', '1'], bids: { team1: 2, team2: 2 }, tricks: { team1: 1, team2: 0 }, team1Mult: 1, team2Mult: 1 }
                });
                return stats.totals;
            };
            // On is the default of the search
            expect(SEARCH.lowestCardInference).toBe(true);
            expect(totals()).toEqual(totals({ lowestCardInference: true }));
            expect(totals()).not.toEqual(totals({ lowestCardInference: false }));
        });
    });

    test('teamScore follows the rules', () => {
        expect(teamScore(3, 1, 3)).toBe(30);
        expect(teamScore(3, 1, 5)).toBe(32);
        expect(teamScore(3, 1, 2)).toBe(-30);
        expect(teamScore(12, 2, 12)).toBe(240);
        expect(teamScore(12, 2, 11)).toBe(-240);
        expect(teamScore(0, 1, 2)).toBe(2);
    });
});
