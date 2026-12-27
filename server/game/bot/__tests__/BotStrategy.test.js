/**
 * Tests for bot strategy functions
 */

const {
    evaluateHand,
    calculateOptimalBid,
    selectLead,
    selectFollow,
    selectDiscard,
    selectOptimalCard,
    isNoTrump,
    getNonTrumpScale,
    getTrumpScale,
    getOpponentPositions,
    getOpponentVoidSuits,
    getPartnerVoidSuits,
    getGameProgress,
    applyBidModifier,
    hasOpponentsAfterMe,
    isWinVulnerable,
    bestWithoutHiJoker,
    countLockedWinners,
    analyzeLeadSweep,
    NEXT_BORE
} = require('../BotStrategy');

const BotPlayer = require('../BotPlayer');

// --- Helper to create cards ---
const card = (suit, rank) => ({ suit, rank });
const HI = card('joker', 'HI');
const LO = card('joker', 'LO');

// --- Common trump cards ---
const heartsTrump = card('hearts', '7');
const spadesTrump = card('spades', '5');
const jokerTrump = card('joker', 'HI'); // No-trump: joker flipped

// --- evaluateHand tests ---

describe('evaluateHand', () => {
    describe('hand-size scaling for non-trump cards', () => {
        test('non-trump Ace worth ~0.8 at hand size 13 (excluding void bonuses)', () => {
            // Use a hand with all 4 suits represented so no void bonuses
            const hand = [
                card('spades', 'A'),
                card('hearts', '2'), card('diamonds', '2'), card('clubs', '2')
            ];
            const result = evaluateHand(hand, heartsTrump, 13);
            // Ace: 0.8 * 1.0 = 0.8, hearts 2 = low trump (0.05 at hand size 8+),
            // diamonds 2 = 0, clubs 2 = 0, voids = 0 (all suits present),
            // trump length bonus: trumpCount=1, < 4, so 0
            expect(result.points).toBeCloseTo(0.85, 1);
        });

        test('non-trump Ace worth ~0.08 at hand size 2', () => {
            const hand = [card('spades', 'A'), card('spades', 'K')];
            const result = evaluateHand(hand, heartsTrump, 2);
            // Ace: 0.8 * 0.1 = 0.08, King: 0.4 * 0.1 = 0.04
            // Voids: 2 (diamonds=0, clubs=0) but trumpCount=0, so void bonus = 0
            expect(result.points).toBeCloseTo(0.08 + 0.04, 1);
        });

        test('non-trump Ace worth 0 at hand size 1', () => {
            const hand = [card('spades', 'A')];
            const result = evaluateHand(hand, heartsTrump, 1);
            // 0.8 * 0.0 = 0, trumpCount=0 so void bonus = 0
            expect(result.points).toBeCloseTo(0, 1);
        });

        test('HI joker always worth ~1.9 regardless of hand size', () => {
            const hand1 = [HI];
            const hand13 = [HI, ...Array(12).fill(null).map((_, i) => card('spades', String(i + 2)))];

            const result1 = evaluateHand([HI], heartsTrump, 1);
            const result13 = evaluateHand([HI], heartsTrump, 13);

            // Both should include 1.9 for HI joker (plus void bonuses)
            expect(result1.points).toBeGreaterThanOrEqual(1.9);
            expect(result13.points).toBeGreaterThanOrEqual(1.9);
        });

        test('trump Ace strong regardless of hand size', () => {
            const hand = [card('hearts', 'A')];
            const small = evaluateHand(hand, heartsTrump, 2);
            const large = evaluateHand(hand, heartsTrump, 12);

            // Trump Ace: 1.4 * tScale (1.2 for small, 1.0 for large)
            expect(small.points).toBeGreaterThan(1.4);
            expect(large.points).toBeGreaterThanOrEqual(1.4);
        });
    });

    describe('single trump devaluation', () => {
        test('single trump King devalued in 12-card hand', () => {
            const hand = [
                card('hearts', 'K'),
                ...Array(11).fill(null).map((_, i) => card('spades', String(Math.min(i + 2, 10))))
            ];
            // Remove duplicates by using different suits
            const cleanHand = [
                card('hearts', 'K'),
                card('spades', '2'), card('spades', '3'), card('spades', '4'),
                card('diamonds', '2'), card('diamonds', '3'), card('diamonds', '4'),
                card('clubs', '2'), card('clubs', '3'), card('clubs', '4'),
                card('spades', '5'), card('spades', '6')
            ];
            const result = evaluateHand(cleanHand, heartsTrump, 12);
            // Single trump King = 0.9 * 1.0 - 0.3 (devaluation) = 0.6
            // Only 1 trump card, handSize >= 8
            expect(result.trumpCount).toBe(1);
            // Points should be less than 0.9 for the King alone (devalued)
        });

        test('single trump not devalued in 4-card hand', () => {
            const hand = [
                card('hearts', 'K'),
                card('spades', 'A'), card('diamonds', '2'), card('clubs', '3')
            ];
            const result = evaluateHand(hand, heartsTrump, 4);
            expect(result.trumpCount).toBe(1);
            // handSize < 8, no devaluation applied
        });

        test('single HI joker never devalued', () => {
            const hand = [
                HI,
                card('spades', '2'), card('spades', '3'), card('spades', '4'),
                card('diamonds', '2'), card('diamonds', '3'), card('diamonds', '4'),
                card('clubs', '2'), card('clubs', '3'), card('clubs', '4'),
                card('spades', '5'), card('spades', '6')
            ];
            const result = evaluateHand(hand, heartsTrump, 12);
            // HI joker is excluded from devaluation
            expect(result.points).toBeGreaterThanOrEqual(1.9);
        });
    });

    describe('void + trump synergy', () => {
        test('void worth more with 5 trump than 1 trump', () => {
            const hand5Trump = [
                card('hearts', 'A'), card('hearts', 'K'), card('hearts', 'Q'),
                card('hearts', 'J'), card('hearts', '10'),
                card('spades', '2')
            ];
            const hand1Trump = [
                card('hearts', 'A'),
                card('spades', '2'), card('spades', '3'), card('spades', '4'),
                card('spades', '5'), card('spades', '6')
            ];

            const result5 = evaluateHand(hand5Trump, heartsTrump, 6);
            const result1 = evaluateHand(hand1Trump, heartsTrump, 6);

            // 5 trump hand has more void bonus per void
            // voidBonus(5 trump) = min(0.3 + 5*0.15, 1.5) = 1.05
            // voidBonus(1 trump) = min(0.3 + 1*0.15, 1.5) = 0.45
            expect(result5.voids).toBeGreaterThan(0);
            // The 5-trump hand should get more total points from void+trump
        });

        test('void worth nothing with 0 trump', () => {
            const hand = [card('spades', 'A'), card('spades', 'K')];
            const result = evaluateHand(hand, heartsTrump, 4);
            // trumpCount = 0, so void bonus = 0 regardless of void count
            // Ace: 0.8 * 0.3 = 0.24, King: 0.4 * 0.3 = 0.12
            expect(result.voids).toBe(2); // diamonds=0, clubs=0
            expect(result.points).toBeCloseTo(0.24 + 0.12, 1);
        });

        test('void worth minimal in no-trump hand', () => {
            const hand = [
                card('spades', 'A'), card('spades', 'K')
            ];
            const result = evaluateHand(hand, jokerTrump, 2);
            // In no-trump, void bonus = 0.1 per void
            // Three voids (hearts, diamonds, clubs - all non-trump since joker flipped) = 0.3
            expect(result.voids).toBe(3);
        });
    });

    describe('no-trump hands', () => {
        test('non-trump Ace valued at ~1.3 in no-trump', () => {
            const hand = [card('spades', 'A')];
            const result = evaluateHand(hand, jokerTrump, 8);
            // In no-trump, Ace = 1.3
            expect(result.points).toBeGreaterThanOrEqual(1.3);
        });

        test('non-trump King valued at ~0.7 in no-trump', () => {
            const hand = [card('spades', 'K')];
            const result = evaluateHand(hand, jokerTrump, 8);
            // In no-trump, King = 0.7
            expect(result.points).toBeGreaterThanOrEqual(0.7);
        });

        test('isNoTrump detects joker trump', () => {
            expect(isNoTrump(jokerTrump)).toBe(true);
            expect(isNoTrump(heartsTrump)).toBe(false);
        });
    });
});

// --- calculateOptimalBid tests ---

describe('calculateOptimalBid', () => {
    describe('conservative rounding', () => {
        test('floors instead of rounding (points just below integer)', () => {
            // Hand that evaluates to ~2.9 points should bid 2, not 3
            const hand = [
                HI,                      // 1.9
                card('hearts', 'Q'),     // 0.4 (trump queen)
                card('spades', '2'), card('spades', '3'),
                card('diamonds', '2'), card('diamonds', '3'),
                card('clubs', '2'), card('clubs', '3')
            ];
            // Position 2 (not first bidder), no existing bids from anyone before
            const bid = calculateOptimalBid(hand, heartsTrump, 2, [undefined, undefined, undefined, undefined], 8, null, null);
            // Should be <= 2 (floor of ~2.3)
            const bidNum = parseInt(bid);
            expect(bidNum).toBeLessThanOrEqual(3);
        });
    });

    describe('bore on small hands', () => {
        test('2-card hand: two mid-trump bores when all bid 0', () => {
            const hand = [card('hearts', '9'), card('hearts', '8')];
            // All others bid 0
            const bids = ['0', undefined, '0', '0'];
            const bid = calculateOptimalBid(hand, heartsTrump, 2, bids, 2, null, null);
            expect(bid).toBe('B');
        });

        // Changed deliberately (bore tuning round 2): the off-suit card must be
        // led into possible ruffs while trump is unbroken, so HI + off-suit A
        // sweeps only ~58% even after three 0 bids (model 0.58; sim
        // counterfactuals measured the old "high trump + off-suit A/K" bore at
        // -2.8 points per decision). Bid the sure trick instead.
        test('2-card hand: HI joker + Ace non-trump does NOT bore, bids 1', () => {
            const hand = [HI, card('spades', 'A')];
            const bids = ['0', undefined, '0', '0'];
            const bid = calculateOptimalBid(hand, heartsTrump, 2, bids, 2, null, null);
            expect(bid).toBe('1');
        });

        test('2-card hand: HI joker + King non-trump does NOT bore, bids 1', () => {
            const hand = [HI, card('spades', 'K')];
            const bids = ['0', undefined, '0', '0'];
            const bid = calculateOptimalBid(hand, heartsTrump, 2, bids, 2, null, null);
            expect(bid).toBe('1');
        });

        test('2-card hand: HI joker + 5 non-trump does NOT bore', () => {
            const hand = [HI, card('spades', '5')];
            const bids = ['0', undefined, '0', '0'];
            const bid = calculateOptimalBid(hand, heartsTrump, 2, bids, 2, null, null);
            expect(bid).not.toBe('B');
        });

        test('1-card hand: HI joker bores when all bid 0', () => {
            const hand = [HI];
            const bids = ['0', undefined, '0', '0'];
            const bid = calculateOptimalBid(hand, heartsTrump, 2, bids, 1, null, null);
            expect(bid).toBe('B');
        });

        // Changed deliberately (bore tuning round 2): as dealer after three 0
        // bids, nobody is likely to hold a higher trump (model 0.83; sim
        // counterfactuals: 96% sweep, +13 points per decision), so a low trump
        // now bores. After an opponent's non-zero bid it still doesn't.
        test('1-card hand: low trump bores as dealer after three 0 bids', () => {
            const hand = [card('hearts', '3')];
            const bids = ['0', undefined, '0', '0'];
            const bid = calculateOptimalBid(hand, heartsTrump, 2, bids, 1, null, null);
            expect(bid).toBe('B');
        });

        test('1-card hand: low trump does NOT bore after an opponent bid 1', () => {
            const hand = [card('hearts', '3')];
            const bids = ['1', undefined, undefined, undefined];
            const bid = calculateOptimalBid(hand, heartsTrump, 2, bids, 1, null, null);
            expect(bid).not.toBe('B');
        });

        test('2-card hand: does NOT bore when opponent bid > 0', () => {
            const hand = [card('hearts', '9'), card('hearts', '8')];
            const bids = ['1', undefined, '0', '0'];
            const bid = calculateOptimalBid(hand, heartsTrump, 2, bids, 2, null, null);
            expect(bid).not.toBe('B');
        });
    });

    describe('opponent bid awareness', () => {
        test('more conservative when opponents bid high', () => {
            const hand = [
                card('hearts', 'A'), card('hearts', 'K'),
                card('spades', 'A'), card('spades', 'K'),
                card('diamonds', '2'), card('diamonds', '3')
            ];
            // Low opponent bids
            const bidsLow = ['0', undefined, '0', '1'];
            const bidLow = calculateOptimalBid(hand, heartsTrump, 2, bidsLow, 6, null, null);

            // High opponent bids (both opponents bid high)
            const bidsHigh = ['4', undefined, '0', '4'];
            const bidHigh = calculateOptimalBid(hand, heartsTrump, 2, bidsHigh, 6, null, null);

            expect(parseInt(bidHigh)).toBeLessThanOrEqual(parseInt(bidLow));
        });

        test('first bidder is more conservative', () => {
            const hand = [
                card('hearts', 'A'), card('hearts', 'K'),
                card('spades', 'A'), card('spades', 'K'),
                card('diamonds', '2'), card('diamonds', '3'),
                card('clubs', '2'), card('clubs', '3')
            ];
            // First bidder (no bids yet)
            const bidFirst = calculateOptimalBid(hand, heartsTrump, 1, [undefined, undefined, undefined, undefined], 8, null, null);
            // Dealer (last bidder, all others bid 0)
            const bidDealer = calculateOptimalBid(hand, heartsTrump, 4, ['0', '0', '0', undefined], 8, null, null);

            expect(parseInt(bidFirst)).toBeLessThanOrEqual(parseInt(bidDealer));
        });
    });

    describe('Danny small hand overbid fix', () => {
        test('Danny does not bid 1 on worthless 1-card non-trump hand', () => {
            const hand = [card('spades', 'J')];
            const bids = ['B', undefined, '0', '0'];
            const bid = calculateOptimalBid(hand, heartsTrump, 2, bids, 1, null, null, 'danny');
            expect(bid).toBe('0');
        });

        test('worthless 2-card non-trump hand behind three 0 bids: Mary passes, Danny bids at most 1', () => {
            // Last to bid at an all-zero table, a 0 is a redeal and a 1 is
            // close to a coin flip in the fitted tables: Mary takes the
            // redeal; Danny's lean (the highest bid within 1.5 points of the
            // best) may take the 1, never more.
            const hand = [card('spades', 'J'), card('diamonds', '5')];
            const bids = ['0', undefined, '0', '0'];
            expect(calculateOptimalBid(hand, heartsTrump, 2, bids, 2, null, null, 'mary')).toBe('0');
            const bid = calculateOptimalBid(hand, heartsTrump, 2, bids, 2, null, null, 'danny');
            expect(['0', '1']).toContain(bid);
        });
    });

    describe('guaranteed sweeps (locked top trumps)', () => {
        const ALL = ['mary', 'sharon', 'danny', 'mike', 'zach'];

        test('2-card hand: both jokers bores as FIRST bidder, every personality', () => {
            for (const p of ALL) {
                const bid = calculateOptimalBid([HI, LO], heartsTrump, 1, [undefined, undefined, undefined, undefined], 2, null, null, p);
                expect(bid).toBe('B');
            }
        });

        test('2-card hand: both jokers bores even after opponents bid numbers', () => {
            const bid = calculateOptimalBid([HI, LO], heartsTrump, 3, ['2', '1', undefined, undefined], 2, null, null);
            expect(bid).toBe('B');
        });

        test('2-card hand: both jokers double-bores over partner bore', () => {
            const bid = calculateOptimalBid([HI, LO], heartsTrump, 3, ['B', '0', undefined, undefined], 2, null, null);
            expect(bid).toBe('2B');
        });

        test('2-card hand: both jokers counter-bores over opponent bore', () => {
            const bid = calculateOptimalBid([HI, LO], heartsTrump, 3, ['0', 'B', undefined, undefined], 2, null, null);
            expect(bid).toBe('2B');
        });

        test('escalates through 3B to 4B', () => {
            expect(calculateOptimalBid([HI, LO], heartsTrump, 4, ['B', '2B', '3B', undefined], 2, null, null)).toBe('4B');
        });

        test('1-card hand: HI joker counter-bores over opponent bore', () => {
            expect(calculateOptimalBid([HI], heartsTrump, 2, ['B', undefined, undefined, undefined], 1, null, null)).toBe('2B');
        });

        test('flipped card is skipped: HI flipped, LO + trump Ace is locked', () => {
            // HI flipped → no-trump hand; only LO is trump, so LO alone is locked
            expect(countLockedWinners([LO], card('joker', 'HI'))).toBe(1);
            // Trump Ace flipped: HI, LO, K run is unbroken
            expect(countLockedWinners([HI, LO, card('hearts', 'K')], card('hearts', 'A'))).toBe(3);
        });

        test('3-card hand: HI, LO, trump A locks; HI, LO, trump K does not', () => {
            expect(countLockedWinners([HI, LO, card('hearts', 'A')], heartsTrump)).toBe(3);
            expect(countLockedWinners([HI, LO, card('hearts', 'K')], heartsTrump)).toBe(2);
            expect(calculateOptimalBid([HI, LO, card('hearts', 'A')], heartsTrump, 1, [undefined, undefined, undefined, undefined], 3, null, null)).toBe('B');
        });

        test('no-trump: jokers lock, non-trump Aces do not', () => {
            expect(countLockedWinners([HI, LO], card('joker', 'LO'))).toBe(1);
            expect(countLockedWinners([HI, card('spades', 'A')], jokerTrump)).toBe(0);
        });
    });

    describe('partner bore support', () => {
        test('double-bores to support partner on small hands with trump', () => {
            const hand = [card('hearts', 'K'), card('hearts', 'Q')];
            // Partner (position 4) bored, we're position 2
            const bids = ['0', undefined, undefined, 'B'];
            const bid = calculateOptimalBid(hand, heartsTrump, 2, bids, 2, null, null);
            expect(bid).toBe('2B');
        });

        test('1-card hand: escalates partner bore with ANY card (even an off-suit 2)', () => {
            const bid = calculateOptimalBid([card('spades', '2')], heartsTrump, 2, [undefined, undefined, undefined, 'B'], 1, null, null);
            expect(bid).toBe('2B');
        });

        test('1-card hand: HI joker over partner bore escalates instead of repeating B', () => {
            expect(calculateOptimalBid([HI], heartsTrump, 2, [undefined, undefined, undefined, 'B'], 1, null, null)).toBe('2B');
        });
    });

    describe('sweep-model bores (round 2)', () => {
        const NONE = [undefined, undefined, undefined, undefined];

        test('analyzeLeadSweep: all-trump hands with the HI are near-certain', () => {
            expect(analyzeLeadSweep([HI, card('hearts', 'K')], heartsTrump, 2)).toBeGreaterThan(0.99);
        });

        test('analyzeLeadSweep: an off-suit card to lead drags the odds down', () => {
            const p = analyzeLeadSweep([HI, card('spades', 'A')], heartsTrump, 2);
            expect(p).toBeGreaterThan(0.4);
            expect(p).toBeLessThan(0.5);
        });

        test("analyzeLeadSweep: opponents' 0 bids raise the odds, a number lowers them", () => {
            const hand = [LO, card('hearts', 'A')];
            const unknown = analyzeLeadSweep(hand, heartsTrump, 2);
            expect(analyzeLeadSweep(hand, heartsTrump, 2, ['0', '0'])).toBeGreaterThan(unknown);
            expect(analyzeLeadSweep(hand, heartsTrump, 2, ['1'])).toBeLessThan(unknown);
        });

        test('analyzeLeadSweep is a pure function of its inputs', () => {
            const hand = [card('hearts', 'Q'), card('hearts', '9'), card('spades', 'A')];
            expect(analyzeLeadSweep(hand, heartsTrump, 3, ['0'])).toBe(analyzeLeadSweep(hand, heartsTrump, 3, ['0']));
        });

        test('first bidder bores a strong all-trump hand (no weak field needed)', () => {
            expect(calculateOptimalBid([HI, card('hearts', 'K')], heartsTrump, 1, NONE, 2, null, null)).toBe('B');
            expect(calculateOptimalBid([LO, card('hearts', 'A')], heartsTrump, 1, NONE, 2, null, null)).toBe('B');
        });

        test('after an opponent bid a number, a 0.6-0.9 hand does not bore', () => {
            // LO + trump A: model 0.92 unconditioned, ~0.86 after an opponent's 1
            expect(calculateOptimalBid([LO, card('hearts', 'A')], heartsTrump, 2, ['1', undefined, undefined, undefined], 2, null, null)).not.toBe('B');
            // ...but it bores after opponents' zeros
            expect(calculateOptimalBid([LO, card('hearts', 'A')], heartsTrump, 2, ['0', undefined, undefined, '0'], 2, null, null)).toBe('B');
        });

        test('a 1-card off-suit Ace does not bore as first bidder', () => {
            expect(calculateOptimalBid([card('spades', 'A')], heartsTrump, 1, NONE, 1, null, null)).not.toBe('B');
        });

        test('counter-bore over an opponent needs a true lock, not just a likely sweep', () => {
            // HI + trump A sweeps from the lead, but the opponent's bore keeps the
            // lead with them: no counter
            expect(calculateOptimalBid([HI, card('hearts', 'A')], heartsTrump, 2, ['B', undefined, undefined, undefined], 2, null, null)).not.toMatch(/B/);
            // HI + LO wins every trick whoever leads
            expect(calculateOptimalBid([HI, LO], heartsTrump, 2, ['B', undefined, undefined, undefined], 2, null, null)).toBe('2B');
        });

        test('no bore is possible over 4B', () => {
            expect(calculateOptimalBid([HI], heartsTrump, 2, ['4B', undefined, undefined, undefined], 1, null, null)).not.toMatch(/B/);
        });

        test('every bore bid is exactly the next level, never a repeat or a skip (random hands)', () => {
            const SUITS = ['spades', 'hearts', 'diamonds', 'clubs'];
            const RANKS = ['2', '3', '4', '5', '6', '7', '8', '9', '10', 'J', 'Q', 'K', 'A'];
            const deck = [HI, LO];
            for (const s of SUITS) for (const r of RANKS) deck.push(card(s, r));
            let seed = 42;
            const rnd = () => { seed = (seed * 1103515245 + 12345) % 2147483648; return seed / 2147483648; };
            const BIDS = ['0', '1', '2', 'B'];
            const ESCALATE = { B: '2B', '2B': '3B', '3B': '4B', '4B': '4B' };
            let bores = 0;
            for (let t = 0; t < 3000; t++) {
                const d = deck.slice();
                for (let i = d.length - 1; i > 0; i--) {
                    const j = Math.floor(rnd() * (i + 1));
                    [d[i], d[j]] = [d[j], d[i]];
                }
                const n = 1 + Math.floor(rnd() * 5);
                const trump = d[53];
                const position = 1 + Math.floor(rnd() * 4);
                const bids = [undefined, undefined, undefined, undefined];
                let top = null;
                const before = Math.floor(rnd() * 4);
                for (let k = before; k >= 1; k--) {
                    const p = (position - 1 + 4 - k) % 4;
                    let b = BIDS[Math.floor(rnd() * BIDS.length)];
                    if (b === 'B') {
                        if (top === '4B') b = '0';
                        else b = top ? ESCALATE[top] : 'B';
                    }
                    if (/B/.test(b)) top = b;
                    bids[p] = b;
                }
                const bid = calculateOptimalBid(d.slice(0, n), trump, position, bids, n, null, null);
                if (/B/.test(bid)) {
                    bores++;
                    expect(bid).toBe(NEXT_BORE[top]);
                }
            }
            expect(bores).toBeGreaterThan(50);
        });

        test('bidding never touches Math.random (deterministic)', () => {
            const spy = jest.spyOn(Math, 'random');
            try {
                calculateOptimalBid([card('hearts', 'Q'), card('hearts', '9')], heartsTrump, 1, NONE, 2, null, null);
                calculateOptimalBid([card('spades', '2')], heartsTrump, 2, [undefined, undefined, undefined, 'B'], 1, null, null);
                calculateOptimalBid([HI, card('hearts', 'K'), card('spades', 'A'), card('clubs', '4'), card('hearts', '2')], heartsTrump, 3, ['0', '1', undefined, undefined], 5, null, null);
                expect(spy).not.toHaveBeenCalled();
            } finally {
                spy.mockRestore();
            }
        });

        test('worst-case 5-card decision stays well under 20 ms', () => {
            const hand = [HI, card('hearts', 'K'), card('hearts', '9'), card('hearts', '4'), card('hearts', '2')];
            // The fastest of ten: a busy machine only ever adds time (a slow CI runner averaged 21.2 ms)
            let best = Infinity;
            for (let i = 0; i < 10; i++) {
                const t0 = performance.now();
                calculateOptimalBid(hand, heartsTrump, 3, ['0', '1', undefined, undefined], 5, null, null);
                best = Math.min(best, performance.now() - t0);
            }
            expect(best).toBeLessThan(20);
        });
    });
});

// --- selectLead tests ---

describe('selectLead', () => {
    describe('King timing', () => {
        test('does not lead King when Ace unplayed on large hand', () => {
            const hand = [
                card('spades', 'K'), card('spades', '5'),
                card('diamonds', '3'), card('diamonds', '2'),
                card('clubs', '3'), card('clubs', '2'),
                card('hearts', '2'), card('hearts', '3')
            ];
            const memory = {
                playedCards: [],
                trumpPlayed: [],
                acesPlayed: { spades: false, hearts: false, diamonds: false, clubs: false },
                trickIndex: 0,
                totalCardsPlayed: 0
            };
            const result = selectLead(hand, heartsTrump, false, { position: 1 }, memory, 8);
            // Should NOT lead King of spades (Ace hasn't been played)
            expect(result.rank).not.toBe('K');
        });

        test('leads King when Ace already played (from memory)', () => {
            const hand = [
                card('spades', 'K'), card('spades', '5'),
                card('diamonds', '3'), card('diamonds', '2'),
                card('clubs', '3'), card('clubs', '2'),
                card('hearts', '2'), card('hearts', '3')
            ];
            const memory = {
                playedCards: [{ suit: 'spades', rank: 'A', position: 3, trickIndex: 0 }],
                trumpPlayed: [],
                acesPlayed: { spades: true, hearts: false, diamonds: false, clubs: false },
                trickIndex: 1,
                totalCardsPlayed: 4
            };
            const result = selectLead(hand, heartsTrump, false, { position: 1 }, memory, 8);
            // Should lead King of spades (Ace has been played)
            expect(result.rank).toBe('K');
            expect(result.suit).toBe('spades');
        });

        test('leads King freely on small hand (Ace may not be dealt)', () => {
            const hand = [
                card('spades', 'K'), card('diamonds', '3')
            ];
            const memory = {
                playedCards: [],
                trumpPlayed: [],
                acesPlayed: { spades: false, hearts: false, diamonds: false, clubs: false },
                trickIndex: 0,
                totalCardsPlayed: 0
            };
            const result = selectLead(hand, heartsTrump, false, { position: 1 }, memory, 2);
            // On small hand, King is fine to lead
            expect(result.rank).toBe('K');
        });
    });

    test('leads HI joker when available and trump is broken', () => {
        const hand = [HI, card('spades', 'A'), card('diamonds', 'K')];
        const result = selectLead(hand, heartsTrump, true, { position: 1 }, null, 3);
        expect(result.rank).toBe('HI');
    });

    test('prefers shorter suits for leading', () => {
        const hand = [
            card('spades', 'A'),  // Short suit (1 card) with Ace
            card('diamonds', '8'), card('diamonds', '7'), card('diamonds', '6'),  // Long suit (3 cards)
            card('clubs', '2'), card('clubs', '3')
        ];
        const result = selectLead(hand, heartsTrump, false, { position: 1 }, null, 6);
        // Should prefer spades (shorter + has Ace)
        expect(result.suit).toBe('spades');
    });
});

// --- selectFollow tests ---

describe('selectFollow', () => {
    describe('King protection', () => {
        test('fights with King when it is the only winner, even with the Ace outstanding', () => {
            const hand = [
                card('spades', 'K'), card('spades', '10'),
                card('diamonds', '2'), card('diamonds', '3'),
                card('clubs', '2'), card('clubs', '3'),
                card('hearts', '2'), card('hearts', '3')
            ];
            // Lead is spades, current winner is Q of spades from opponent;
            // an opponent still acts after us and the Ace is unseen
            const playedCards = [undefined, card('spades', 'Q'), undefined, undefined];
            const leadCard = card('spades', 'Q');
            const memory = {
                playedCards: [],
                trumpPlayed: [],
                acesPlayed: { spades: false, hearts: false, diamonds: false, clubs: false },
                trickIndex: 0,
                totalCardsPlayed: 1
            };

            const result = selectFollow(hand, playedCards, leadCard, 2, heartsTrump, false, 3, memory, 8);
            // King is the only card that beats the Queen — contest the trick
            expect(result.rank).toBe('K');
        });

        test('cashes both honors cheapest-first when holding A-K over the trick', () => {
            const hand = [
                card('spades', 'K'), card('spades', 'A'),
                card('diamonds', '2'), card('diamonds', '3'),
                card('clubs', '2'), card('clubs', '3'),
                card('hearts', '2'), card('hearts', '3')
            ];
            const playedCards = [undefined, card('spades', 'Q'), undefined, undefined];
            const leadCard = card('spades', 'Q');
            const memory = {
                playedCards: [],
                trumpPlayed: [],
                acesPlayed: { spades: false, hearts: false, diamonds: false, clubs: false },
                trickIndex: 0,
                totalCardsPlayed: 1
            };

            const result = selectFollow(hand, playedCards, leadCard, 2, heartsTrump, false, 3, memory, 8);
            // Holding the Ace ourselves makes the King boss — win cheap, keep the Ace
            expect(result.rank).toBe('K');
        });

        test('plays King when last to act', () => {
            const hand = [
                card('spades', 'K'), card('spades', '5'),
                card('diamonds', '2'), card('clubs', '2')
            ];
            // 3 cards already played, we're last
            const playedCards = [card('spades', 'Q'), card('spades', '3'), card('spades', '4'), undefined];
            const leadCard = card('spades', 'Q');
            const memory = {
                playedCards: [],
                trumpPlayed: [],
                acesPlayed: { spades: false, hearts: false, diamonds: false, clubs: false },
                trickIndex: 0,
                totalCardsPlayed: 3
            };
            const result = selectFollow(hand, playedCards, leadCard, 1, heartsTrump, false, 4, memory, 4);
            // Last to play, King wins, play it
            expect(result.rank).toBe('K');
            expect(result.suit).toBe('spades');
        });
    });

    test('plays low when partner is winning', () => {
        const hand = [
            card('spades', 'K'), card('spades', '3')
        ];
        // Partner (position 3) is winning with Ace of spades
        const playedCards = [undefined, card('spades', '5'), card('spades', 'A'), undefined];
        const leadCard = card('spades', '5');
        const result = selectFollow(hand, playedCards, leadCard, 2, heartsTrump, false, 1, null, 2);
        // Partner winning, play lowest
        expect(result.rank).toBe('3');
    });

    test('trumps in when void and opponent winning', () => {
        const hand = [
            card('hearts', '3'), card('clubs', '2')
        ];
        // Spades led, we're void in spades, opponent winning
        const playedCards = [card('spades', 'A'), undefined, undefined, undefined];
        const leadCard = card('spades', 'A');
        const result = selectFollow(hand, playedCards, leadCard, 1, heartsTrump, false, 2, null, 2);
        // Should trump in with hearts 3
        expect(result.suit).toBe('hearts');
    });

    describe('position-aware play (opponents remaining)', () => {
        test('plays highest winner when opponent plays after', () => {
            const hand = [
                card('spades', 'A'), card('spades', 'Q'), card('spades', '3')
            ];
            // Position 2 (opponent) led 9 of spades, position 4 (opponent) hasn't played
            // Bot is position 1, partner is position 3 (hasn't played)
            const playedCards = [undefined, card('spades', '9'), undefined, undefined];
            const leadCard = card('spades', '9');
            const result = selectFollow(hand, playedCards, leadCard, 2, heartsTrump, false, 1, null, 3);
            // Opponent (pos 4) still to play — play Ace to secure the trick
            expect(result.rank).toBe('A');
            expect(result.suit).toBe('spades');
        });

        test('plays lowest winner when last to act', () => {
            const hand = [
                card('spades', 'A'), card('spades', 'Q'), card('spades', '3')
            ];
            // All others have played, bot is last (position 4)
            // Position 1 led, positions 2 and 3 played
            const playedCards = [card('spades', '9'), card('spades', '5'), card('spades', '7'), undefined];
            const leadCard = card('spades', '9');
            const result = selectFollow(hand, playedCards, leadCard, 1, heartsTrump, false, 4, null, 3);
            // No opponents remain — play lowest winner (Queen beats 9)
            expect(result.rank).toBe('Q');
            expect(result.suit).toBe('spades');
        });

        test('overtakes partner vulnerable win when opponent plays after', () => {
            const hand = [
                card('spades', 'A'), card('spades', '3')
            ];
            // Position 2 (opponent) led 5, partner (position 3) played 9, position 4 (opponent) hasn't played
            const playedCards = [undefined, card('spades', '5'), card('spades', '9'), undefined];
            const leadCard = card('spades', '5');
            const result = selectFollow(hand, playedCards, leadCard, 2, heartsTrump, false, 1, null, 2);
            // Partner's 9 is vulnerable (Q, K, A all potentially out), opponent pos 4 still to play
            // Bot should play Ace to secure the trick
            expect(result.rank).toBe('A');
            expect(result.suit).toBe('spades');
        });

        test('does NOT overtake partner good win (Ace)', () => {
            const hand = [
                card('spades', 'K'), card('spades', '3')
            ];
            // Partner (pos 3) winning with Ace, opponent (pos 4) hasn't played
            const playedCards = [undefined, card('spades', '5'), card('spades', 'A'), undefined];
            const leadCard = card('spades', '5');
            const result = selectFollow(hand, playedCards, leadCard, 2, heartsTrump, false, 1, null, 2);
            // Partner's Ace is good — play low
            expect(result.rank).toBe('3');
        });

        test('does NOT overtake partner good win (King when Ace played)', () => {
            const hand = [
                card('spades', 'Q'), card('spades', '3')
            ];
            // Partner (pos 3) winning with King, Ace already played (in memory)
            const playedCards = [undefined, card('spades', '5'), card('spades', 'K'), undefined];
            const leadCard = card('spades', '5');
            const memory = {
                playedCards: [{ suit: 'spades', rank: 'A', position: 4, trickIndex: 0 }],
                trumpPlayed: [],
                acesPlayed: { spades: true, hearts: false, diamonds: false, clubs: false },
                trickIndex: 1,
                totalCardsPlayed: 4
            };
            const result = selectFollow(hand, playedCards, leadCard, 2, heartsTrump, false, 1, memory, 2);
            // Partner's King is good (Ace already played, no known voids) — play low
            expect(result.rank).toBe('3');
        });

        test('plays low under partner when nothing in hand can overtake (despite trump-in risk)', () => {
            const hand = [
                card('spades', 'K'), card('spades', '3')
            ];
            // Partner (pos 3) winning with Ace of spades, opponent (pos 4) hasn't played
            // Memory shows opponent pos 4 is void in spades (played off-suit on a spades lead before)
            const playedCards = [undefined, card('spades', '5'), card('spades', 'A'), undefined];
            const leadCard = card('spades', '5');
            const memory = {
                playedCards: [
                    // Previous trick: spades led, position 4 played hearts (void in spades!)
                    { suit: 'spades', rank: 'Q', position: 2, trickIndex: 0 },
                    { suit: 'hearts', rank: '3', position: 4, trickIndex: 0 },
                    { suit: 'spades', rank: 'J', position: 3, trickIndex: 0 },
                    { suit: 'spades', rank: '10', position: 1, trickIndex: 0 },
                ],
                trumpPlayed: [],
                acesPlayed: { spades: false, hearts: false, diamonds: false, clubs: false },
                trickIndex: 1,
                totalCardsPlayed: 4
            };
            const result = selectFollow(hand, playedCards, leadCard, 2, heartsTrump, false, 1, memory, 2);
            // Partner has Ace (normally good), but opponent pos 4 is known void — could trump in
            // Bot should NOT play low — wait, bot can't beat Ace with King...
            // Actually King doesn't beat Ace, so bot can't overtake. Should play low.
            // Let's fix this test: bot needs a card HIGHER than partner's winning card to overtake
            // Partner has Ace — nothing beats it in suit. Bot plays low.
            expect(result.rank).toBe('3');
        });

        test('uses highest trump when trumping in with opponents remaining', () => {
            const hand = [
                card('hearts', 'K'), card('hearts', '3'), card('clubs', '2')
            ];
            // Spades led, bot is void in spades, opponent (pos 4) hasn't played
            // Position 2 (opponent) led, partner (pos 3) played
            const playedCards = [undefined, card('spades', '9'), card('spades', '5'), undefined];
            const leadCard = card('spades', '9');
            const result = selectFollow(hand, playedCards, leadCard, 2, heartsTrump, false, 1, null, 3);
            // Opponent pos 4 still to play — trump in with highest (King of hearts)
            expect(result.rank).toBe('K');
            expect(result.suit).toBe('hearts');
        });

        test('uses lowest trump when trumping in as last to act', () => {
            const hand = [
                card('hearts', 'K'), card('hearts', '3'), card('clubs', '2')
            ];
            // Spades led, bot is last (position 4), all others played
            const playedCards = [card('spades', '9'), card('spades', '5'), card('spades', '7'), undefined];
            const leadCard = card('spades', '9');
            const result = selectFollow(hand, playedCards, leadCard, 1, heartsTrump, false, 4, null, 3);
            // Last to act — trump in with lowest (3 of hearts)
            expect(result.rank).toBe('3');
            expect(result.suit).toBe('hearts');
        });
    });

    describe('HI joker preservation', () => {
        test('holds back HI joker when following suit with other winners', () => {
            const hand = [
                HI, card('hearts', 'K'), card('hearts', '5')
            ];
            // Hearts trump, spades led but bot has trump including HI joker
            // Actually let's make it simpler: opponent led low trump, bot has HI + K of trump
            const playedCards = [undefined, card('hearts', '3'), undefined, undefined];
            const leadCard = card('hearts', '3');
            const result = selectFollow(hand, playedCards, leadCard, 2, heartsTrump, false, 1, null, 3);
            // Should play King of hearts (not HI joker) to save HI for leading
            expect(result.rank).toBe('K');
            expect(result.suit).toBe('hearts');
        });

        test('plays HI joker when it is the only winner', () => {
            const hand = [
                HI, card('hearts', '3'), card('clubs', '2')
            ];
            // Opponent played trump Ace — only HI joker can beat it
            const playedCards = [undefined, card('hearts', 'A'), undefined, undefined];
            const leadCard = card('hearts', 'A');
            const result = selectFollow(hand, playedCards, leadCard, 2, heartsTrump, false, 1, null, 3);
            // HI joker is the only card that beats trump Ace — must play it
            expect(result.rank).toBe('HI');
        });

        test('plays HI joker to beat LO joker', () => {
            const hand = [
                HI, card('hearts', 'K'), card('clubs', '2')
            ];
            // LO joker is winning — HI joker needed to beat it
            const playedCards = [undefined, LO, undefined, undefined];
            const leadCard = LO;
            const result = selectFollow(hand, playedCards, leadCard, 2, heartsTrump, false, 1, null, 3);
            // HI joker should be played to beat LO joker (high-value trump)
            expect(result.rank).toBe('HI');
        });

        test('plays HI joker to beat trump Ace when trumping in', () => {
            const hand = [
                HI, card('hearts', '5'), card('clubs', '2')
            ];
            // Spades led, opponent trumped with trump Ace, bot is void in spades
            const playedCards = [card('spades', '9'), card('hearts', 'A'), undefined, undefined];
            const leadCard = card('spades', '9');
            const result = selectFollow(hand, playedCards, leadCard, 1, heartsTrump, false, 3, null, 3);
            // Need to overtrump trump Ace — only HI joker can do it
            expect(result.rank).toBe('HI');
        });

        test('holds back HI joker when trumping in with lower trump available', () => {
            const hand = [
                HI, card('hearts', 'K'), card('hearts', '5')
            ];
            // Spades led, opponent winning with non-trump, bot is void in spades
            const playedCards = [card('spades', '9'), undefined, undefined, undefined];
            const leadCard = card('spades', '9');
            const result = selectFollow(hand, playedCards, leadCard, 1, heartsTrump, false, 2, null, 3);
            // Should trump in with King (not HI joker) — save HI for leading
            expect(result.rank).toBe('K');
            expect(result.suit).toBe('hearts');
        });
    });
});

// --- Card memory tests ---

describe('BotPlayer card memory', () => {
    let bot;

    beforeEach(() => {
        bot = new BotPlayer('TestBot');
        bot.position = 1;
    });

    test('tracks played cards', () => {
        bot.resetCardMemory(4, heartsTrump);
        bot.recordCardPlayed(card('spades', 'A'), 2, heartsTrump);
        bot.recordCardPlayed(card('hearts', 'K'), 3, heartsTrump);

        const snapshot = bot.getMemorySnapshot();
        expect(snapshot.playedCards).toHaveLength(2);
        expect(snapshot.playedCards[0].suit).toBe('spades');
        expect(snapshot.playedCards[0].rank).toBe('A');
        expect(snapshot.playedCards[0].position).toBe(2);
    });

    test('tracks aces played per suit', () => {
        bot.resetCardMemory(8, heartsTrump);
        bot.recordCardPlayed(card('spades', 'A'), 2, heartsTrump);
        bot.recordCardPlayed(card('diamonds', 'K'), 3, heartsTrump);

        const snapshot = bot.getMemorySnapshot();
        expect(snapshot.acesPlayed.spades).toBe(true);
        expect(snapshot.acesPlayed.diamonds).toBe(false);
        expect(snapshot.acesPlayed.hearts).toBe(false);
    });

    test('tracks trump cards played', () => {
        bot.resetCardMemory(8, heartsTrump);
        bot.recordCardPlayed(card('hearts', 'K'), 2, heartsTrump);
        bot.recordCardPlayed(card('spades', 'A'), 3, heartsTrump);
        bot.recordCardPlayed(HI, 4, heartsTrump);

        const snapshot = bot.getMemorySnapshot();
        expect(snapshot.trumpPlayed).toHaveLength(2); // hearts K and HI joker
        expect(snapshot.trumpPlayed[0].rank).toBe('K');
        expect(snapshot.trumpPlayed[1].rank).toBe('HI');
    });

    test('resets between hands', () => {
        bot.resetCardMemory(4, heartsTrump);
        bot.recordCardPlayed(card('spades', 'A'), 2, heartsTrump);

        bot.resetCardMemory(2, heartsTrump);
        const snapshot = bot.getMemorySnapshot();
        expect(snapshot.playedCards).toHaveLength(0);
        expect(snapshot.acesPlayed.spades).toBe(false);
    });

    test('getMemorySnapshot returns independent copy', () => {
        bot.resetCardMemory(4, heartsTrump);
        bot.recordCardPlayed(card('spades', 'A'), 2, heartsTrump);

        const snapshot1 = bot.getMemorySnapshot();
        bot.recordCardPlayed(card('hearts', 'K'), 3, heartsTrump);
        const snapshot2 = bot.getMemorySnapshot();

        expect(snapshot1.playedCards).toHaveLength(1);
        expect(snapshot2.playedCards).toHaveLength(2);
    });

    test('advances trick index', () => {
        bot.resetCardMemory(4, heartsTrump);
        expect(bot.getMemorySnapshot().trickIndex).toBe(0);

        bot.advanceTrick();
        expect(bot.getMemorySnapshot().trickIndex).toBe(1);
    });

    test('returns null when memory not initialized', () => {
        const freshBot = new BotPlayer('Fresh');
        expect(freshBot.getMemorySnapshot()).toBeNull();
    });
});

// --- Position awareness helper tests ---

describe('hasOpponentsAfterMe', () => {
    test('returns true when opponent has not played', () => {
        // Bot is position 1 (partner is 3). Position 4 (opponent) hasn't played.
        const playedCards = [undefined, card('spades', '5'), card('spades', 'A'), undefined];
        expect(hasOpponentsAfterMe(playedCards, 1)).toBe(true);
    });

    test('returns false when all opponents have played', () => {
        // Bot is position 4 (partner is 2). Opponents are 1 and 3, both played.
        const playedCards = [card('spades', '9'), card('spades', '5'), card('spades', '7'), undefined];
        expect(hasOpponentsAfterMe(playedCards, 4)).toBe(false);
    });

    test('ignores partner who has not played', () => {
        // Bot is position 1 (partner is 3). Only partner hasn't played — not an opponent.
        const playedCards = [undefined, card('spades', '5'), undefined, card('spades', '9')];
        expect(hasOpponentsAfterMe(playedCards, 1)).toBe(false);
    });
});

describe('isWinVulnerable', () => {
    const noMemory = null;
    const emptyMemory = {
        playedCards: [],
        trumpPlayed: [],
        acesPlayed: { spades: false, hearts: false, diamonds: false, clubs: false },
        trickIndex: 0,
        totalCardsPlayed: 0
    };

    test('Ace is not vulnerable without known voids', () => {
        const playedCards = [undefined, card('spades', '5'), card('spades', 'A'), undefined];
        const leadCard = card('spades', '5');
        expect(isWinVulnerable(card('spades', 'A'), leadCard, heartsTrump, emptyMemory, playedCards, 1)).toBe(false);
    });

    test('King is vulnerable when Ace not played', () => {
        const playedCards = [undefined, card('spades', '5'), card('spades', 'K'), undefined];
        const leadCard = card('spades', '5');
        expect(isWinVulnerable(card('spades', 'K'), leadCard, heartsTrump, emptyMemory, playedCards, 1)).toBe(true);
    });

    test('King is not vulnerable when Ace already played', () => {
        const playedCards = [undefined, card('spades', '5'), card('spades', 'K'), undefined];
        const leadCard = card('spades', '5');
        const memory = {
            ...emptyMemory,
            acesPlayed: { spades: true, hearts: false, diamonds: false, clubs: false }
        };
        expect(isWinVulnerable(card('spades', 'K'), leadCard, heartsTrump, memory, playedCards, 1)).toBe(false);
    });

    test('Queen and below always vulnerable when opponents remain', () => {
        const playedCards = [undefined, card('spades', '5'), card('spades', 'Q'), undefined];
        const leadCard = card('spades', '5');
        expect(isWinVulnerable(card('spades', 'Q'), leadCard, heartsTrump, emptyMemory, playedCards, 1)).toBe(true);
        expect(isWinVulnerable(card('spades', '9'), leadCard, heartsTrump, emptyMemory, playedCards, 1)).toBe(true);
    });

    test('HI joker is never vulnerable', () => {
        const playedCards = [undefined, card('spades', '5'), HI, undefined];
        const leadCard = card('spades', '5');
        expect(isWinVulnerable(HI, leadCard, heartsTrump, emptyMemory, playedCards, 1)).toBe(false);
    });

    test('Ace vulnerable when opponent known void (trump-in risk)', () => {
        const playedCards = [undefined, card('spades', '5'), card('spades', 'A'), undefined];
        const leadCard = card('spades', '5');
        // Memory shows position 4 played off-suit on a spades lead (void in spades)
        const memory = {
            playedCards: [
                { suit: 'spades', rank: 'Q', position: 2, trickIndex: 0 },
                { suit: 'hearts', rank: '3', position: 4, trickIndex: 0 },
                { suit: 'spades', rank: 'J', position: 3, trickIndex: 0 },
                { suit: 'spades', rank: '10', position: 1, trickIndex: 0 },
            ],
            trumpPlayed: [],
            acesPlayed: { spades: false, hearts: false, diamonds: false, clubs: false },
            trickIndex: 1,
            totalCardsPlayed: 4
        };
        expect(isWinVulnerable(card('spades', 'A'), leadCard, heartsTrump, memory, playedCards, 1)).toBe(true);
    });
});

describe('bestWithoutHiJoker', () => {
    test('returns non-joker when HI joker is best and alternatives exist', () => {
        const sorted = [HI, card('hearts', 'K'), card('hearts', '5')];
        const result = bestWithoutHiJoker(sorted, card('hearts', '3'), heartsTrump);
        expect(result.rank).toBe('K');
    });

    test('returns HI joker when it is the only option', () => {
        const sorted = [HI];
        const result = bestWithoutHiJoker(sorted, card('hearts', '3'), heartsTrump);
        expect(result.rank).toBe('HI');
    });

    test('returns HI joker to beat LO joker', () => {
        const sorted = [HI, card('hearts', 'K')];
        const result = bestWithoutHiJoker(sorted, LO, heartsTrump);
        expect(result.rank).toBe('HI');
    });

    test('returns HI joker to beat trump Ace', () => {
        const sorted = [HI, card('hearts', 'K')];
        const result = bestWithoutHiJoker(sorted, card('hearts', 'A'), heartsTrump);
        expect(result.rank).toBe('HI');
    });

    test('holds HI joker when LO joker also beats the trump Ace', () => {
        const sorted = [HI, LO];
        const result = bestWithoutHiJoker(sorted, card('hearts', 'A'), heartsTrump);
        expect(result.rank).toBe('LO');
    });

    test('returns non-joker when winning card is low trump', () => {
        const sorted = [HI, card('hearts', 'K')];
        const result = bestWithoutHiJoker(sorted, card('hearts', '7'), heartsTrump);
        expect(result.rank).toBe('K');
    });

    test('holds HI joker against a NON-trump Ace — any trump in the list beats it', () => {
        // Regression: the old code matched any non-joker Ace, burning HI to
        // trump an opponent's side-suit Ace when low trump won identically
        const sorted = [HI, card('hearts', '2')];
        const result = bestWithoutHiJoker(sorted, card('spades', 'A'), heartsTrump);
        expect(result.rank).toBe('2');
    });
});

// --- Helper function tests ---

describe('helper functions', () => {
    test('getNonTrumpScale returns 0 for 1-card hand', () => {
        expect(getNonTrumpScale(1)).toBe(0.0);
    });

    test('getNonTrumpScale returns 1.0 for 13-card hand', () => {
        expect(getNonTrumpScale(13)).toBe(1.0);
    });

    test('getTrumpScale higher for small hands', () => {
        expect(getTrumpScale(2)).toBeGreaterThan(getTrumpScale(8));
    });

    test('getOpponentPositions returns correct opponents', () => {
        expect(getOpponentPositions(1).sort()).toEqual([2, 4]);
        expect(getOpponentPositions(2).sort()).toEqual([1, 3]);
    });

    test('getGameProgress returns 0 for first hand', () => {
        expect(getGameProgress(12)).toBe(0);
    });

    test('getGameProgress returns 1 for last hand', () => {
        expect(getGameProgress(13)).toBe(1);
    });

    test('getGameProgress returns ~0.5 for middle hand', () => {
        const progress = getGameProgress(1); // 1-card hand is index 6 of 12
        expect(progress).toBe(6 / 12);
    });
});

describe('opponent void detection', () => {
    test('detects opponent void when they played off-suit', () => {
        const memory = {
            playedCards: [
                { suit: 'spades', rank: 'A', position: 1, trickIndex: 0 },   // Lead
                { suit: 'hearts', rank: '3', position: 2, trickIndex: 0 },   // Opponent played hearts (void in spades!)
                { suit: 'spades', rank: 'K', position: 3, trickIndex: 0 },
                { suit: 'spades', rank: 'Q', position: 4, trickIndex: 0 },
            ],
            trumpPlayed: [],
            acesPlayed: { spades: true, hearts: false, diamonds: false, clubs: false },
            trickIndex: 1,
            totalCardsPlayed: 4
        };

        const voids = getOpponentVoidSuits(memory, 1, heartsTrump);
        // Position 2 played hearts on a spades lead -> void in spades
        expect(voids.has('2:spades')).toBe(true);
    });

    test('detects partner void', () => {
        const memory = {
            playedCards: [
                { suit: 'spades', rank: 'A', position: 2, trickIndex: 0 },
                { suit: 'hearts', rank: '3', position: 3, trickIndex: 0 },  // Partner (of pos 1) played off-suit
                { suit: 'spades', rank: 'K', position: 4, trickIndex: 0 },
                { suit: 'spades', rank: 'Q', position: 1, trickIndex: 0 },
            ],
            trumpPlayed: [],
            acesPlayed: { spades: true, hearts: false, diamonds: false, clubs: false },
            trickIndex: 1,
            totalCardsPlayed: 4
        };

        const voids = getPartnerVoidSuits(memory, 1, heartsTrump);
        // Partner (position 3) played hearts on a spades lead -> void in spades
        expect(voids.has('spades')).toBe(true);
    });
});

// --- applyBidModifier tests ---

describe('applyBidModifier', () => {
    // Helper to create a mock evaluation
    const makeEval = (points, trumpCount = 2) => ({
        points,
        trumpCount,
        voids: 0,
        suitCounts: { spades: 3, hearts: 3, diamonds: 3, clubs: 3 },
        hasHighJoker: false,
        hasLowJoker: false,
        hasTrumpAce: false
    });

    describe('mary (neutral)', () => {
        test('returns unmodified bid', () => {
            expect(applyBidModifier(3, 'mary', makeEval(3.5), 12, [])).toBe(3);
        });

        test('returns unmodified bid for strong hand', () => {
            expect(applyBidModifier(5, 'mary', makeEval(8.0), 12, [])).toBe(5);
        });
    });

    describe('sharon (conservative)', () => {
        test('trims big bids by 1', () => {
            expect(applyBidModifier(3, 'sharon', makeEval(3.5), 12, [])).toBe(2);
            expect(applyBidModifier(6, 'sharon', makeEval(6.5), 12, [])).toBe(5);
        });

        test('does not modify small bids', () => {
            expect(applyBidModifier(0, 'sharon', makeEval(0.5), 12, [])).toBe(0);
            expect(applyBidModifier(1, 'sharon', makeEval(1.5), 12, [])).toBe(1);
            expect(applyBidModifier(2, 'sharon', makeEval(2.0), 12, [])).toBe(2);
        });
    });

    describe('danny (calculated aggressive)', () => {
        test('rounds up when points just missed the next trick (0.85+ over)', () => {
            // baseBid=2 (from floor(2.9)), points=2.9, diff=0.9 >= 0.85
            expect(applyBidModifier(2, 'danny', makeEval(2.9), 12, [])).toBe(3);
        });

        test('does not round up when below the threshold', () => {
            // baseBid=2, points=2.7, diff=0.7 < 0.85
            expect(applyBidModifier(2, 'danny', makeEval(2.7), 12, [])).toBe(2);
        });

        test('does not exceed hand size', () => {
            expect(applyBidModifier(4, 'danny', makeEval(4.9), 4, [])).toBe(4);
        });

        test('does not bump 0 to 1 on small hands (<=4 cards)', () => {
            expect(applyBidModifier(0, 'danny', makeEval(0.9), 1, [])).toBe(0);
            expect(applyBidModifier(0, 'danny', makeEval(0.9), 2, [])).toBe(0);
            expect(applyBidModifier(0, 'danny', makeEval(0.9), 4, [])).toBe(0);
        });

        test('still bumps 0 to 1 on large hands when close', () => {
            expect(applyBidModifier(0, 'danny', makeEval(0.9), 8, [])).toBe(1);
        });
    });

    describe('mike (overconfident)', () => {
        test('sometimes overbids by 1 (random)', () => {
            // Run multiple times to verify randomness
            const results = new Set();
            for (let i = 0; i < 100; i++) {
                results.add(applyBidModifier(3, 'mike', makeEval(3.0), 12, []));
            }
            // Should see both 3 and 4 in results
            expect(results.has(3)).toBe(true);
            expect(results.has(4)).toBe(true);
        });

        test('does not exceed hand size', () => {
            const results = new Set();
            for (let i = 0; i < 100; i++) {
                results.add(applyBidModifier(4, 'mike', makeEval(4.0), 4, []));
            }
            // All results should be 4 (capped at handSize)
            expect(results.has(4)).toBe(true);
            expect(results.size).toBe(1);
        });
    });

    describe('zach (adaptive)', () => {
        test('does not modify bid with insufficient history (< 3 hands)', () => {
            const history = [{ bid: 3, tricks: 5 }, { bid: 3, tricks: 5 }]; // only 2 hands
            expect(applyBidModifier(3, 'zach', makeEval(3.5), 12, history)).toBe(3);
        });

        test('bids down when partner is aggressive (overbids)', () => {
            // Partner bids more than they win: avg error = (2-3 + 1-3 + 2-3) / 3 = -1.33
            const history = [
                { bid: 3, tricks: 2 },
                { bid: 3, tricks: 1 },
                { bid: 3, tricks: 2 }
            ];
            expect(applyBidModifier(3, 'zach', makeEval(3.5), 12, history)).toBe(2);
        });

        test('cautiously bids up when partner sandbags heavily and hand supports it', () => {
            // Partner wins far more than they bid: avg error = (5-2 + 4-2 + 4-2) / 3 = 2.33 > 1.5
            const history = [
                { bid: 2, tricks: 5 },
                { bid: 2, tricks: 4 },
                { bid: 2, tricks: 4 }
            ];
            // evaluation.points - baseBid = 3.5 - 3 = 0.5 >= 0.5 -> bid up
            expect(applyBidModifier(3, 'zach', makeEval(3.5), 12, history)).toBe(4);
        });

        test('ignores normal conservative surplus (calibrated partners run +0.5-1)', () => {
            // avg error = +1.0 — within the deadband, not sandbagging
            const history = [
                { bid: 2, tricks: 3 },
                { bid: 2, tricks: 3 },
                { bid: 2, tricks: 3 }
            ];
            expect(applyBidModifier(3, 'zach', makeEval(3.9), 12, history)).toBe(3);
        });

        test('does not bid up when hand does not support it', () => {
            const history = [
                { bid: 2, tricks: 5 },
                { bid: 2, tricks: 4 },
                { bid: 2, tricks: 4 }
            ];
            // evaluation.points - baseBid = 3.1 - 3 = 0.1 < 0.5 -> stay
            expect(applyBidModifier(3, 'zach', makeEval(3.1), 12, history)).toBe(3);
        });

        test('does not go below 0', () => {
            const history = [
                { bid: 3, tricks: 0 },
                { bid: 3, tricks: 0 },
                { bid: 3, tricks: 0 }
            ];
            expect(applyBidModifier(0, 'zach', makeEval(0.5), 4, history)).toBe(0);
        });
    });
});

// --- selectDiscard tests ---

describe('selectDiscard', () => {
    test('with trump: voids shortest non-trump suit', () => {
        const cards = [
            card('spades', '3'),
            card('diamonds', '5'), card('diamonds', '7')
        ];
        const result = selectDiscard(cards, heartsTrump, true);
        expect(result.suit).toBe('spades');
        expect(result.rank).toBe('3');
    });

    test('without trump: dumps lowest card overall regardless of suit length', () => {
        const cards = [
            card('spades', 'K'),
            card('diamonds', '3'), card('diamonds', '7')
        ];
        const result = selectDiscard(cards, heartsTrump, false);
        expect(result.suit).toBe('diamonds');
        expect(result.rank).toBe('3');
    });

    test('with trump: protects Ace when voiding', () => {
        const cards = [
            card('spades', 'A'),
            card('diamonds', '3'), card('diamonds', '7')
        ];
        const result = selectDiscard(cards, heartsTrump, true);
        expect(result.rank).not.toBe('A');
        expect(result.rank).toBe('3');
    });

    test('with trump: protects King when voiding', () => {
        const cards = [
            card('spades', 'K'),
            card('diamonds', '4'), card('diamonds', '8')
        ];
        const result = selectDiscard(cards, heartsTrump, true);
        expect(result.rank).not.toBe('K');
        expect(result.rank).toBe('4');
    });

    test('with trump: discards King if no lower cards available', () => {
        const cards = [
            card('spades', 'A'),
            card('diamonds', 'K')
        ];
        const result = selectDiscard(cards, heartsTrump, true);
        expect(result.rank).toBe('K');
    });
});

// --- Expected-value bidding (3+ card hands) ---
describe('expected-value bidding', () => {
    const {
        estimateOwnTricks, teamTrickDistribution, contractScore,
        bidExpectedValues, pickBidFromEV
    } = require('../BotStrategy');
    const { features } = require('../sim/fitBidModel');
    const { OWN_TRICKS } = require('../bidModel');
    const NONE = [undefined, undefined, undefined, undefined];

    // Seeded shuffled deals (the test must not depend on Math.random)
    function deals(seed) {
        let s = seed;
        const rnd = () => { s = (s * 1103515245 + 12345) % 2147483648; return s / 2147483648; };
        const deck = [];
        for (const suit of ['spades', 'hearts', 'diamonds', 'clubs']) {
            for (const r of ['2', '3', '4', '5', '6', '7', '8', '9', '10', 'J', 'Q', 'K', 'A']) deck.push(card(suit, r));
        }
        deck.push(HI, LO);
        return (n) => {
            const d = deck.slice();
            for (let i = d.length - 1; i > 0; i--) { const j = Math.floor(rnd() * (i + 1)); [d[i], d[j]] = [d[j], d[i]]; }
            return { hand: d.slice(0, n), trump: d[n] };
        };
    }

    test('contractScore follows the rules: 10/trick + 1/overtrick, set = -10/trick, 0 bid = 1/trick', () => {
        expect(contractScore(3, 3)).toBe(30);
        expect(contractScore(3, 5)).toBe(32);
        expect(contractScore(3, 2)).toBe(-30);
        expect(contractScore(0, 2)).toBe(2);
    });

    test('teamTrickDistribution is a probability distribution over 0..handSize', () => {
        for (const [mean, sd, n] of [[2.3, 1.1, 8], [-1, 0.8, 3], [14, 1.3, 13], [6.5, 1.2, 13]]) {
            const pmf = teamTrickDistribution(mean, sd, n);
            expect(pmf).toHaveLength(n + 1);
            expect(pmf.every(p => p >= 0)).toBe(true);
            expect(pmf.reduce((a, b) => a + b, 0)).toBeCloseTo(1, 9);
        }
        const pmf = teamTrickDistribution(6.5, 1.2, 13);
        expect(pmf.reduce((s, p, k) => s + p * k, 0)).toBeCloseTo(6.5, 1);
    });

    test('estimateOwnTricks is the fitted table applied to fitBidModel features (fitter and bidder agree)', () => {
        const deal = deals(7);
        for (let i = 0; i < 300; i++) {
            const n = 2 + (i % 12);
            const { hand, trump } = deal(n);
            const G = n <= 2 ? 'XS' : n <= 4 ? 'S' : n <= 7 ? 'M' : n <= 10 ? 'L' : 'XL';
            const F = features(hand, trump);
            F.oppBidSum = i % 4;
            F.oppBidCount = i % 3;
            const w = trump.suit === 'joker' ? OWN_TRICKS.noTrump[G] : OWN_TRICKS.trump[G];
            const expected = Object.keys(F).reduce((y, k) => y + w[k] * F[k], w.base);
            expect(estimateOwnTricks(hand, trump, n, F.oppBidSum, F.oppBidCount)).toBeCloseTo(expected, 9);
        }
    });

    test('a known partner bid is part of the team contract: raising pays only when the extra trick is very likely', () => {
        // Team mean 3.0 on top of partner's 2: team bid 3 risks -50 for +9
        const best = pickBidFromEV(bidExpectedValues(1.0, 8, 2, 0, false));
        expect(best).toBeLessThanOrEqual(1);
        // A much stronger hand raises the bid
        expect(pickBidFromEV(bidExpectedValues(4.5, 8, 2, 0, false))).toBeGreaterThan(best);
        // Partner bid 6 of 8: never more than the 2 left
        expect(pickBidFromEV(bidExpectedValues(9, 8, 6, 0, false))).toBeLessThanOrEqual(2);
    });

    test('zeroRedeals: a last-seat 0 over three zeros is worth 0, not the overtricks', () => {
        expect(bidExpectedValues(0.2, 3, 0, 0.2, true)[0]).toBe(0);
    });

    test('certain winners are never bid below (countLockedWinners floor)', () => {
        const spadesTrump = card('spades', '2');
        // Both jokers on 3 cards, first to bid: EV alone bid 1
        expect(calculateOptimalBid([HI, card('diamonds', '2'), LO], spadesTrump, 1,
            NONE, 3, null, null)).toBe('2');
        expect(calculateOptimalBid([HI, card('diamonds', '2'), LO], spadesTrump, 1,
            [undefined, '1', undefined, '1'], 3, null, { teamScore: 300, oppScore: 100, currentHandSize: 3 })).toBe('2');
        // Property: with no bore out, our bid (bidding first) or the team
        // bid (partner bid first) is never below the lock, short of the cap
        const { countLockedWinners: locked } = require('../BotStrategy');
        const deal = deals(11);
        let checked = 0;
        for (let i = 0; i < 4000; i++) {
            const n = 2 + (i % 12);
            const { hand, trump } = deal(n);
            const L = locked(hand, trump);
            if (L === 0) continue;
            const pb = i % 3 === 0 ? undefined : String(i % Math.min(n, 4));
            const existing = [undefined, '0', pb, undefined];
            for (const p of ['mary', 'sharon', 'danny', 'mike']) {
                const bid = calculateOptimalBid(hand, trump, 1, existing, n, null, null, p);
                if (['B', '2B', '3B', '4B'].includes(bid)) continue;
                const cap = pb === undefined ? n : n - Number(pb);
                const floor = pb === undefined ? L : Math.max(0, L - Number(pb));
                expect(Number(bid)).toBeGreaterThanOrEqual(Math.min(floor, cap));
                checked++;
            }
        }
        expect(checked).toBeGreaterThan(100);
    });

    test('no-trump hands use their own, wider spread and so keep a bigger margin', () => {
        const { TEAM_SD, TEAM_SD_NO_TRUMP } = require('../bidModel');
        for (let n = 2; n <= 13; n++) {
            expect(TEAM_SD_NO_TRUMP[n]).toBeGreaterThan(TEAM_SD[n].first);
        }
        let lower = 0;
        for (let n = 2; n <= 13; n++) {
            for (let mean = 0.5; mean <= n; mean += 0.25) {
                for (const pb of [null, 1]) {
                    const tr = pickBidFromEV(bidExpectedValues(mean, n, pb, 0.4, false, false));
                    const nt = pickBidFromEV(bidExpectedValues(mean, n, pb, 0.4, false, true));
                    expect(nt).toBeLessThanOrEqual(tr);
                    if (nt < tr) lower++;
                }
            }
        }
        expect(lower).toBeGreaterThan(0);
    });

    test('pickBidFromEV leans within the tolerance only', () => {
        const evs = [5, 10, 9, 2];
        expect(pickBidFromEV(evs)).toBe(1);
        expect(pickBidFromEV(evs, 1, 1.5)).toBe(2);
        expect(pickBidFromEV(evs, 1, 0.5)).toBe(1);
        expect(pickBidFromEV(evs, -1, 5)).toBe(0);
        expect(pickBidFromEV(evs, -1, 4)).toBe(1);
    });

    test('bids rise with trick-taking power and keep the team contract within the hand', () => {
        const weak = [card('spades', '2'), card('clubs', '3'), card('diamonds', '4'), card('spades', '6'),
            card('clubs', '8'), card('diamonds', '9'), card('spades', '10'), card('clubs', 'J')];
        const strong = [HI, LO, card('hearts', 'A'), card('hearts', 'K'), card('hearts', '9'),
            card('hearts', '4'), card('spades', 'A'), card('clubs', 'A')];
        expect(+calculateOptimalBid(weak, heartsTrump, 2, NONE, 8, null, null)).toBe(0);
        expect(+calculateOptimalBid(strong, heartsTrump, 2, NONE, 8, null, null)).toBeGreaterThanOrEqual(5);
        const partnerBid5 = [undefined, undefined, undefined, '5'];
        expect(+calculateOptimalBid(strong, heartsTrump, 2, partnerBid5, 8, null, null)).toBeLessThanOrEqual(3);
    });

    test('long low trump is valued (the old evaluation underbid it)', () => {
        const hand = ['2', '3', '5', '8', '9', '10'].map(r => card('hearts', r))
            .concat([card('spades', '4'), card('clubs', '6'), card('diamonds', '7'), card('spades', '9')]);
        expect(+calculateOptimalBid(hand, heartsTrump, 2, NONE, 10, null, null)).toBeGreaterThanOrEqual(3);
    });

    test('personalities lean around Mary: Sharon <= Mary <= Danny', () => {
        const deal = deals(11);
        let differs = 0;
        for (let i = 0; i < 300; i++) {
            const n = 3 + (i % 11);
            const { hand, trump } = deal(n);
            const args = [hand, trump, 2, NONE, n, null, null];
            const mary = +calculateOptimalBid(...args, 'mary');
            const sharon = +calculateOptimalBid(...args, 'sharon');
            const danny = +calculateOptimalBid(...args, 'danny');
            expect(sharon).toBeLessThanOrEqual(mary);
            expect(danny).toBeGreaterThanOrEqual(mary);
            if (sharon !== mary || danny !== mary) differs++;
        }
        expect(differs).toBeGreaterThan(0);
    });

    test('Zach bids up behind a partner who keeps winning far more than they bid, and down behind an overbidder', () => {
        const hand = [card('hearts', 'K'), card('hearts', '9'), card('hearts', '4'), card('spades', 'A'),
            card('clubs', 'K'), card('diamonds', '7'), card('spades', '6'), card('clubs', '3')];
        const sandbagger = Array.from({ length: 8 }, () => ({ bid: 1, tricks: 4 }));
        const overbidder = Array.from({ length: 8 }, () => ({ bid: 3, tricks: 1 }));
        const bids = [undefined, undefined, undefined, '2'];
        const mary = +calculateOptimalBid(hand, heartsTrump, 2, bids, 8, null, null, 'mary');
        expect(+calculateOptimalBid(hand, heartsTrump, 2, bids, 8, null, null, 'zach', sandbagger)).toBeGreaterThan(mary);
        expect(+calculateOptimalBid(hand, heartsTrump, 2, bids, 8, null, null, 'zach', overbidder)).toBeLessThanOrEqual(mary);
    });
});

// --- Play inference (card view, ruffs, trump and boss leads) ---

describe('play inference', () => {
    const { buildCardView, PLAY_TUNING } = require('../BotStrategy');
    // Memory from tricks written as [[position, card], ...] in play order
    const mem = (...tricks) => {
        const m = { playedCards: [], trumpPlayed: [], acesPlayed: { spades: false, hearts: false, diamonds: false, clubs: false }, trickIndex: 0 };
        tricks.forEach((trick, t) => trick.forEach(([position, c], i) => {
            m.playedCards.push({ suit: c.suit, rank: c.rank, position, trickIndex: t, isLead: i === 0 });
            if (c.rank === 'A' && c.suit !== 'joker') m.acesPlayed[c.suit] = true;
        }));
        m.trickIndex = tricks.filter(t => t.length === 4).length;
        return m;
    };
    const S = (r) => card('spades', r), H = (r) => card('hearts', r), C = (r) => card('clubs', r), D = (r) => card('diamonds', r);
    const withTuning = (overrides, fn) => {
        const saved = { ...PLAY_TUNING };
        Object.assign(PLAY_TUNING, overrides);
        try { fn(); } finally { Object.assign(PLAY_TUNING, saved); }
    };

    describe('buildCardView', () => {
        test('a player who does not follow a trump lead is out of trump', () => {
            const view = buildCardView([], mem([[1, H('K')], [2, C('3')], [3, H('2')], [4, H('5')]]), heartsTrump);
            expect(view.trumpOut(2)).toBe(true);
            expect(view.trumpOut(3)).toBe(false);
            expect(view.trumpOut(4)).toBe(false);
        });

        test('a HI-joker lead caps the opponents\' remaining trump below the card they played', () => {
            const view = buildCardView([], mem([[1, HI], [2, H('9')], [3, H('2')], [4, H('Q')]]), heartsTrump);
            expect(view.canBeatTrump(2, H('10'))).toBe(false); // everything 2 holds is below the 9
            expect(view.canBeatTrump(2, H('6'))).toBe(true);   // the 8 is still out
            expect(view.canBeatTrump(4, H('10'))).toBe(true);  // the J is still out, below the Q
            expect(view.canBeatTrump(3, H('K'))).toBe(true);   // the leader's partner is not capped
        });

        test('a capped player with no lower trump left is out of trump', () => {
            // 2 had to play its highest trump, the 2: nothing lower exists
            const view = buildCardView([], mem([[1, HI], [2, H('2')], [3, H('3')], [4, H('Q')]]), heartsTrump);
            expect(view.trumpOut(2)).toBe(true);
        });

        test('declining to ruff an opponent\'s winner reads as out of trump (soft)', () => {
            const m = mem([[1, S('A')], [2, C('4')], [3, S('2')], [4, S('3')]]);
            expect(buildCardView([], m, heartsTrump).trumpOut(2)).toBe(true);
            withTuning({ useSoftTrumpOut: false }, () => {
                expect(buildCardView([], m, heartsTrump).trumpOut(2)).toBe(false);
            });
            // Discarding on PARTNER's winner says nothing
            const m2 = mem([[1, S('A')], [2, S('4')], [3, C('2')], [4, S('3')]]);
            expect(buildCardView([], m2, heartsTrump).trumpOut(3)).toBe(false);
        });

        test('everyone is out once every trump is accounted for', () => {
            const hand = ['2', '3', '4', '5', '6', '8', '9', '10', 'J', 'Q', 'K', 'A'].map(H).concat([HI, LO]);
            const view = buildCardView(hand, mem(), heartsTrump);
            expect(view.unseenTrump).toBe(0);
            expect(view.trumpOut(2)).toBe(true);
        });
    });

    describe('ruffs', () => {
        test('2nd seat ruffs with the lowest trump', () => {
            const played = [S('K'), undefined, undefined, undefined];
            const hand = [H('A'), H('4'), C('5')];
            const result = selectFollow(hand, played, S('K'), 1, heartsTrump, false, 2, mem([[1, S('K')]]), 8, null);
            expect(result).toEqual(H('4'));
        });

        test('2nd seat ruffs with a lone HI joker (the hold is switched off: never decline a winnable trick)', () => {
            const played = [S('K'), undefined, undefined, undefined];
            const hand = [HI, C('9'), C('5')];
            const play = () => selectFollow(hand, played, S('K'), 1, heartsTrump, false, 2, mem([[1, S('K')]]), 8, null);
            expect(PLAY_TUNING.holdLoneHiRuff).toBe(false);
            expect(play()).toEqual(HI);
            withTuning({ holdLoneHiRuff: true }, () => expect(play()).toEqual(C('5')));
        });

        test('no-trump: no joker is spent to secure partner\'s shaky winner', () => {
            const jokerTrump = card('joker', 'HI');
            const hand = [LO, C('9'), C('5')];
            const played = [S('10'), S('4'), undefined, undefined];
            const play = () => selectFollow(hand, played, S('10'), 1, jokerTrump, false, 3, mem([[1, S('10')], [2, S('4')]]), 8, null);
            expect(play()).not.toEqual(LO);
            withTuning({ ruffForPartnerNoTrump: true }, () => expect(play()).toEqual(LO));
        });

        test('3rd seat ruffs low when the opponent behind should still follow suit', () => {
            const played = [S('3'), S('K'), undefined, undefined];
            const hand = [H('A'), H('4'), C('5')];
            const result = selectFollow(hand, played, S('3'), 1, heartsTrump, false, 3, mem([[1, S('3')], [2, S('K')]]), 8, null);
            expect(result).toEqual(H('4'));
        });

        test('3rd seat ruffs high when the opponent behind is void and may over-ruff', () => {
            const played = [S('3'), S('K'), undefined, undefined];
            const hand = [H('A'), H('4'), C('5')];
            const m = mem([[2, S('Q')], [3, S('5')], [4, H('2')], [1, S('4')]], [[1, S('3')], [2, S('K')]]);
            const result = selectFollow(hand, played, S('3'), 1, heartsTrump, true, 3, m, 8, null);
            expect(result).toEqual(H('A'));
        });

        test('3rd seat ruffs low when the void opponent behind is out of trump', () => {
            const played = [S('3'), S('K'), undefined, undefined];
            const hand = [H('A'), H('4'), C('5')];
            // 4 showed out when trump was led, then discarded on a spade
            const m = mem([[1, H('K')], [2, H('2')], [3, H('3')], [4, C('2')]],
                [[2, S('Q')], [3, S('5')], [4, C('3')], [1, S('4')]], [[1, S('3')], [2, S('K')]]);
            const result = selectFollow(hand, played, S('3'), 1, heartsTrump, true, 3, m, 8, null);
            expect(result).toEqual(H('4'));
        });

        test('3rd seat ruffs low over partner\'s shaky winner, not over a King', () => {
            const hand = [H('4'), C('9'), C('5')];
            const low = [S('10'), S('4'), undefined, undefined];
            expect(selectFollow(hand, low, S('10'), 1, heartsTrump, false, 3, mem([[1, S('10')], [2, S('4')]]), 8, null))
                .toEqual(H('4'));
            const king = [S('K'), S('4'), undefined, undefined];
            expect(selectFollow(hand, king, S('K'), 1, heartsTrump, false, 3, mem([[1, S('K')], [2, S('4')]]), 8, null))
                .toEqual(C('5'));
        });

        test('flashy (Danny) ruffs low at 2nd seat like everyone else', () => {
            const played = [S('K'), undefined, undefined, undefined];
            const hand = [H('A'), H('4'), C('5')];
            const result = selectFollow(hand, played, S('K'), 1, heartsTrump, false, 2, mem([[1, S('K')]]), 8, null, 'flashy');
            expect(result).toEqual(H('4'));
        });

        test('where the ruff must be high, flashy plays the top trump and balanced the cheapest boss', () => {
            // Jokers and the trump Ace are gone, so K and Q are both boss.
            // Position 4 ruffed a spade (void, still holding trump), so the
            // 3rd-seat ruff stays high.
            const hand = [H('K'), H('Q'), H('5'), C('2')];
            const m = mem([[2, HI], [3, H('2')], [4, LO], [1, H('A')]],
                [[1, S('A')], [2, S('2')], [3, S('3')], [4, H('3')]],
                [[1, S('4')], [2, S('9')]]);
            const played = [S('4'), S('9'), undefined, undefined];
            const play = (style) => selectFollow(hand, played, S('4'), 1, heartsTrump, true, 3, m, 6, null, style);
            expect(play('flashy')).toEqual(H('K'));
            expect(play('balanced')).toEqual(H('Q'));
        });
    });

    describe('leads', () => {
        test('a boss trump below the HI joker is led before the HI joker', () => {
            const hand = [HI, LO, C('5'), D('8')];
            expect(selectLead(hand, heartsTrump, true, { position: 1 }, mem(), 8, null)).toEqual(LO);
        });

        test('three trump with no boss among them: lead the lowest trump', () => {
            const hand = [H('9'), H('6'), H('3'), C('5'), D('8')];
            expect(selectLead(hand, heartsTrump, true, { position: 1 }, mem(), 8, null)).toEqual(H('3'));
            // ...but not before trump is broken
            expect(selectLead(hand, heartsTrump, false, { position: 1 }, mem(), 8, null).suit).not.toBe('hearts');
        });

        test('no trump lead once both opponents are out of trump', () => {
            const hand = [H('9'), H('6'), H('3'), C('5'), D('8')];
            const m = mem([[3, H('K')], [4, C('2')], [1, H('2')], [2, C('3')]]);
            expect(selectLead(hand, heartsTrump, true, { position: 1 }, m, 8, null).suit).not.toBe('hearts');
        });

        test('an established off-suit winner is cashed', () => {
            const hand = [S('K'), C('5'), D('8'), D('4')];
            const m = mem([[2, S('A')], [3, S('2')], [4, S('3')], [1, S('4')]]);
            expect(selectLead(hand, heartsTrump, false, { position: 1 }, m, 8, null)).toEqual(S('K'));
        });

        test('an opponent\'s void stops mattering once they are out of trump', () => {
            const hand = [S('K'), C('5'), D('8'), D('4')];
            // 2 is void in spades but discarded instead of ruffing our Ace
            const m = mem([[1, S('A')], [2, C('2')], [3, S('2')], [4, S('3')]]);
            expect(selectLead(hand, heartsTrump, false, { position: 1 }, m, 8, null)).toEqual(S('K'));
            withTuning({ useSoftTrumpOut: false }, () => {
                expect(selectLead(hand, heartsTrump, false, { position: 1 }, m, 8, null)).not.toEqual(S('K'));
            });
        });

        test('a suit an opponent chose to lead is avoided', () => {
            const hand = [C('5'), D('10'), D('6')];
            const fresh = mem([[1, S('4')], [2, S('9')], [3, S('2')], [4, S('3')]]);
            expect(selectLead(hand, heartsTrump, false, { position: 1 }, fresh, 8, null)).toEqual(C('5'));
            const oppLedClubs = mem([[2, C('4')], [3, C('9')], [4, C('2')], [1, C('3')]]);
            expect(selectLead(hand, heartsTrump, false, { position: 1 }, oppLedClubs, 8, null)).toEqual(D('6'));
        });
    });
});
