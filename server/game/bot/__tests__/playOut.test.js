/**
 * The sampled play-outs of the 12- and 13-card hands (playOut.js), and the
 * worker pool that runs them for the server's bots (playOutPool.js,
 * BotController.startPlayOut / takePlayOut).
 */

const fs = require('fs');
const os = require('os');
const path = require('path');
const { makeIo } = require('../../../testUtils/gameDriver');
const { RANK_VALUES } = require('../../rules');
const cardMemory = require('../cardMemory');
const { selectOptimalCard, evaluatePlayOut, getLegalCards, estimateOwnTricks } = require('../BotStrategy');
const { SEARCH, searchCard, readPosition, sampleDeal, pickByBidFit, positionSeed, mulberry32: samplerRng } = require('../playSearch');
const { PLAY_OUT, playOutEligible, playOutValues, pickPlayOut } = require('../playOut');
const playOutPool = require('../playOutPool');
const controller = require('../BotController');
const BotPlayer = require('../BotPlayer');
const { Phase } = require('../../GamePhase');
const pacing = require('../../pacing');

const c = (rank, suit) => ({ rank, suit });

function mulberry32(seed) {
    let a = seed >>> 0;
    return () => {
        a = (a + 0x6D2B79F5) | 0;
        let t = Math.imul(a ^ (a >>> 15), 1 | a);
        t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
        return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };
}

/** The opening lead of a seeded hand, as selectOptimalCard's arguments (position 1 leads). */
function openingLead(seed, handSize = 13) {
    const rng = mulberry32(seed);
    const deck = [c('HI', 'joker'), c('LO', 'joker')];
    for (const s of ['spades', 'hearts', 'diamonds', 'clubs']) {
        for (const r of ['2', '3', '4', '5', '6', '7', '8', '9', '10', 'J', 'Q', 'K', 'A']) deck.push(c(r, s));
    }
    for (let i = deck.length - 1; i > 0; i--) {
        const j = Math.floor(rng() * (i + 1));
        [deck[i], deck[j]] = [deck[j], deck[i]];
    }
    const playerBids = ['4', '3', '3', '2'];
    return {
        deck,
        args: [
            deck.slice(0, handSize), [undefined, undefined, undefined, undefined], null, null, deck[4 * handSize], false, 1,
            cardMemory.getMemorySnapshot(cardMemory.resetCardMemory()), handSize,
            { playerBids, bids: { team1: 7, team2: 5 }, tricks: { team1: 0, team2: 0 }, team1Mult: 1, team2Mult: 1 }
        ]
    };
}

describe('which plays', () => {
    it('covers the 12- and 13-card hands until the exact search takes over', () => {
        for (const handSize of [12, 13]) {
            expect(playOutEligible(handSize, handSize)).toBe(true);
            expect(playOutEligible(SEARCH.maxCards + 1, handSize)).toBe(true);
            expect(playOutEligible(SEARCH.maxCards, handSize)).toBe(false);
        }
        expect(playOutEligible(11, 11)).toBe(false);
    });

    it('is asked for: without opts.playOut the rule card is played', () => {
        const { args } = openingLead(3);
        const trace = {};
        expect(selectOptimalCard(...args, 'mary', { trace })).toBe(trace.ruleCard);
        for (const playOut of [false, null, undefined]) {
            expect(selectOptimalCard(...args, 'mary', { playOut })).toBe(trace.ruleCard);
        }
    });

    it('evaluates nothing for a smaller hand, a lone legal card or a gap in the memory', () => {
        expect(evaluatePlayOut(...openingLead(3, 11).args)).toBeNull();
        const { args } = openingLead(3);
        const gap = args.slice();
        gap[9] = { ...args[9], tricks: { team1: 1, team2: 0 } };
        expect(evaluatePlayOut(...gap)).toBeNull();
        const forced = args.slice();
        forced[0] = args[0].map((card, i) => (i === 0 ? c('9', 'clubs') : c(card.rank, 'spades')));
        forced[2] = c('2', 'clubs');
        forced[1] = [undefined, undefined, undefined, forced[2]];
        forced[3] = 4;
        forced[4] = c('5', 'hearts');
        expect(evaluatePlayOut(...forced)).toBeNull();
    });
});

describe('the values', () => {
    it('are one row per legal card, the same every time, drawing no Math.random and changing nothing', () => {
        const random = jest.spyOn(Math, 'random');
        const { args } = openingLead(7);
        const before = JSON.stringify(args);
        const values = evaluatePlayOut(...args);
        expect(values).toHaveLength(getLegalCards(args[0], null, true, args[4], false, 1, null).length);
        for (const row of values) expect(row).toHaveLength(PLAY_OUT.samples);
        expect(evaluatePlayOut(...args)).toEqual(values);
        expect(JSON.stringify(args)).toBe(before);
        expect(random).not.toHaveBeenCalled();
        random.mockRestore();
    });

    it('depend on nothing the bot cannot see: only its own view goes in', () => {
        // The arguments hold the bot's hand, the trump card and an empty memory; no other hand exists to read
        const { deck, args } = openingLead(9);
        const text = JSON.stringify(args);
        for (const hidden of deck.slice(13, 52)) expect(text).not.toContain(JSON.stringify(hidden));
    });

    it('leave the lowest-card reads of the exact search out of the sampled deals', () => {
        // Seat 1 cashes an ace and every other seat follows with its lowest card
        const { deck, args } = openingLead(7);
        const [hand, none, , , trump, , , memory, handSize, context] = args;
        const value = (card) => RANK_VALUES[card.rank];
        const lead = hand.find(card => card.rank === 'A' && card.suit !== trump.suit);
        const after = cardMemory.resetCardMemory();
        cardMemory.recordCardPlayed(after, lead, 1, trump, 1);
        for (const seat of [2, 3, 4]) {
            const follow = deck.slice((seat - 1) * handSize, seat * handSize)
                .filter(card => card.suit === lead.suit).sort((a, b) => value(a) - value(b))[0];
            cardMemory.recordCardPlayed(after, follow, seat, trump, 1);
        }
        cardMemory.advanceTrick(after);
        const rest = hand.filter(card => card !== lead);
        const seen = cardMemory.getMemorySnapshot(after);
        expect(memory.playedCards).toHaveLength(0);
        // The hands the play-outs deal, as the rule player of each seat first sees them
        const dealt = [];
        const q = {
            hand: rest, legal: getLegalCards(rest, null, true, trump, false, 1, null), playedCards: none, leadPosition: null,
            trump, trumpBroken: false, position: 1, memory: seen, handSize, playContext: { ...context, tricks: { team1: 1, team2: 0 } },
            estimateTricks: (h) => estimateOwnTricks(h, trump, handSize),
            selectRuleCard: (h, table, leadCard, leadPosition, t, broken, seat) => {
                if (h.length === rest.length && seat !== 1) {
                    if (seat === 2) dealt.push({});
                    dealt[dealt.length - 1][seat] = h;
                }
                return null; // the first legal card
            }
        };
        expect(playOutValues(q)).toHaveLength(q.legal.length);

        /** The same deals drawn here, with or without the lowest-card reads. */
        const expected = (lowestCardInference) => {
            const pos = readPosition(rest, none, null, trump, 1, seen, handSize, true, lowestCardInference);
            expect(pos.lowest === null).toBe(!lowestCardInference);
            const rng = samplerRng(positionSeed(pos, rest, trump, 1, handSize));
            const deals = [];
            while (deals.length < PLAY_OUT.samples * PLAY_OUT.oversample) {
                const deal = sampleDeal(pos, rng);
                if (deal) deals.push(deal);
            }
            return pickByBidFit(deals, PLAY_OUT.samples, pos, q, SEARCH, rng);
        };
        expect(dealt.slice(0, PLAY_OUT.samples)).toEqual(expected(false));
        expect(expected(true)).not.toEqual(expected(false));
    });

    it('worked out ahead give the card worked out on the spot', () => {
        let replaced = 0;
        for (let seed = 1; seed <= 6; seed++) {
            const { args } = openingLead(seed);
            const trace = {};
            const ahead = selectOptimalCard(...args, 'mary', { trace, playOut: evaluatePlayOut(...args) });
            expect(ahead).toEqual(selectOptimalCard(...args, 'mary', { playOut: true }));
            expect(args[0]).toContain(ahead);
            if (ahead !== trace.ruleCard) replaced++;
        }
        expect(replaced).toBeGreaterThan(0);
    });
});

describe('the pick', () => {
    const legal = [c('2', 'clubs'), c('9', 'clubs'), c('K', 'hearts')];
    it('takes the best card that clearly beats the rule card', () => {
        expect(pickPlayOut([[0, 0, 0, 0], [5, 6, 5, 6], [9, 10, 9, 10]], legal, legal[0])).toBe(legal[2]);
    });
    it('keeps the rule card on a small or noisy edge, a tie, or values for other cards', () => {
        expect(pickPlayOut([[0, 0, 0, 0], [40, -38, 40, -38], [0, 0, 0, 0]], legal, legal[0])).toBeNull();
        expect(pickPlayOut([[0, 0], [1, 1]], legal, legal[0])).toBeNull();
        expect(pickPlayOut(null, legal, legal[0])).toBeNull();
    });
});

describe('the exact search', () => {
    it('never goes past the 8 cards a seat its masks hold, whatever maxCards says', () => {
        const { args } = openingLead(3, 9);
        const [hand, playedCards, , , trump, trumpBroken, position, memory, handSize, playContext] = args;
        const stats = {};
        const q = { hand, legal: hand, ruleCard: hand[0], playedCards, leadPosition: null, trump, trumpBroken, position, memory, handSize, playContext, stats };
        expect(searchCard({ ...q, options: { maxCards: 9, maxCardsLead: 9 } })).toBeNull();
        expect(stats.samples).toBeUndefined();
    });
});

describe('the server', () => {
    const io = {};
    let game, bot, args;

    beforeEach(() => {
        process.env.BAB_PLAY_OUT_POOL = '1';
        ({ args } = openingLead(5));
        const [hand, playedCards, leadCard, leadPosition, trump] = args;
        bot = new BotPlayer('🤖 Mary', 'mary');
        bot.assignToGame('g', 1, 1);
        bot.resetCardMemory(13, trump);
        controller.registerBot('g', bot);
        game = {
            gameId: 'g', epoch: 1, currentTurn: 1, stage: Phase.PLAYING, currentHand: 13, seatCount: 4,
            positions: { 1: bot.socketId }, playedCards, leadCard, leadPosition, trump, isTrumpBroken: false,
            playedCardsIndex: 0, cardIndex: 0, ...args[9],
            getPlayerByPosition: () => ({ socketId: bot.socketId }), getHand: () => hand, isTerminal: () => false, markTainted() {}
        };
        jest.spyOn(bot, 'getActionDelay').mockReturnValue(5);
        jest.spyOn(controller, 'buildPlayContext').mockReturnValue(args[9]);
    });

    afterEach(async () => {
        pacing.resetPacing();
        delete process.env.BAB_PLAY_OUT_POOL;
        delete process.env.BAB_PLAY_OUT_WORKERS;
        controller.cleanupGame('g');
        jest.restoreAllMocks();
        await playOutPool._shutdown();
    });

    /** Schedule the bot's play; resolves with the opts.playOut it would play on. */
    const played = () => new Promise(resolve => {
        controller.scheduleBotAction(io, game, 'play', () => resolve(controller.takePlayOut(game, bot, game.getHand())));
    });

    it('works the play out in a worker while the bot thinks: the same values as inline', async () => {
        // Seating the bot started the workers; on a slow machine they may still
        // be loading, even past a job's time (they are then replaced): ask
        // until both have answered, and think long enough for a slow answer
        expect(playOutPool._workers()).toHaveLength(2);
        let answers;
        do {
            answers = await Promise.all([1, 2].map(() => new Promise(resolve => { playOutPool.start(args, resolve); })));
        } while (answers.includes(false));
        for (const kind of Object.keys(playOutPool.failures)) playOutPool.failures[kind] = 0;
        bot.getActionDelay.mockReturnValue(1400);
        expect(await played()).toEqual(evaluatePlayOut(...args));
        expect(playOutPool.failures).toEqual({ busy: 0, died: 0, threw: 0, expired: 0, late: 0, stale: 0 });
    }, 20000);

    it('plays the rule card when the answer does not come in time', async () => {
        jest.spyOn(playOutPool, 'start').mockImplementation(() => {});
        const t0 = Date.now();
        expect(await played()).toBe(false);
        expect(Date.now() - t0).toBeGreaterThanOrEqual(450);
        expect(playOutPool.failures.late).toBe(1);
    });

    it('never uses an answer for another view', async () => {
        jest.spyOn(playOutPool, 'start').mockImplementation((a, done) => done([[1]]));
        const pending = played();
        game.playedCards = [undefined, undefined, undefined, c('2', 'clubs')];
        expect(await pending).toBe(false);
        expect(playOutPool.failures).toMatchObject({ late: 0, stale: 1 });
    });

    it('plays the rule card when the worker dies or throws', async () => {
        const pending = played();
        const { worker } = playOutPool._workers().find(w => w.jobs === 1);
        worker.terminate();
        expect(await pending).toBe(false);
        expect(playOutPool.failures.died).toBe(1);

        const answer = await new Promise(resolve => { playOutPool.start([null, [], null, null, c('2', 'clubs')], resolve); });
        expect(answer).toBe(false);
        expect(playOutPool.failures.threw).toBe(1);
    }, 20000);

    it('refuses work past the queue limit and never blocks the turn', async () => {
        const answers = [];
        for (let i = 0; i < playOutPool.MAX_PENDING + 3; i++) playOutPool.start(args, (v) => answers.push(v));
        expect(answers).toEqual([false, false, false]);
        expect(playOutPool.failures.busy).toBe(3);
        expect(playOutPool._workers()).toHaveLength(2);
    }, 20000);

    it('stops trying for a while when its workers keep dying', async () => {
        await playOutPool._shutdown();
        playOutPool._setWorkerFile('/nowhere/worker.js');
        for (let i = 0; i < playOutPool.DEATHS_IN_A_ROW; i++) {
            expect(playOutPool.enabled()).toBe(true);
            expect(await new Promise(resolve => { playOutPool.start(args, resolve); })).toBe(false);
        }
        expect(playOutPool.enabled()).toBe(false);
        expect(controller.startPlayOut(game, bot)).toBeNull();
        const now = Date.now();
        jest.spyOn(Date, 'now').mockReturnValue(now + playOutPool.COOL_DOWN_MS + 1);
        expect(playOutPool.enabled()).toBe(true);
    }, 20000);

    it('gives up on a worker that goes quiet, and starts a new one', async () => {
        const file = path.join(os.tmpdir(), `quiet-worker-${process.pid}.js`);
        fs.writeFileSync(file, "require('worker_threads').parentPort.on('message', () => {});");
        await playOutPool._shutdown();
        playOutPool._setWorkerFile(file);
        expect(await new Promise(resolve => { playOutPool.start(args, resolve); })).toBe(false);
        expect(playOutPool.failures.expired).toBe(1);
        expect(playOutPool._workers()).toHaveLength(0);
        fs.unlinkSync(file);
    }, 20000);

    it('is what the bots of a real game play on', async () => {
        jest.restoreAllMocks();
        pacing.setPacingForTests('zero');
        const { abortGame } = require('../../../socket/gameLifecycle');
        const ambient = require('../../../demo/ambientBots');
        const taken = [];
        const take = controller.takePlayOut.bind(controller);
        jest.spyOn(controller, 'takePlayOut').mockImplementation((...a) => {
            const answer = take(...a);
            taken.push(answer);
            return answer;
        });
        const decide = jest.spyOn(BotPlayer.prototype, 'decideCard');
        const stubIo = makeIo([]);
        const played = ambient.startBotGame(stubIo);
        // The first hand has 12 cards: its first five tricks are play-out plays
        while (taken.length < 20 && !played.isTerminal()) await new Promise(r => setTimeout(r, 20));
        await abortGame(stubIo, played, 'test over');
        ambient.stopAmbientActivity();
        expect(taken.filter(Array.isArray).length).toBeGreaterThan(10);
        expect(playOutPool.failures.stale).toBe(0);
        const handed = decide.mock.calls.map(call => call[8].playOut);
        expect(handed.slice(0, 20)).toEqual(taken.slice(0, 20));
    }, 60000);

    it('can be turned off, and leaves the smaller hands alone', () => {
        process.env.BAB_PLAY_OUT_WORKERS = '0';
        expect(controller.startPlayOut(game, bot)).toBeNull();
        delete process.env.BAB_PLAY_OUT_WORKERS;
        expect(controller.startPlayOut(game, bot)).not.toBeNull();
        game.currentHand = 11;
        expect(controller.startPlayOut(game, bot)).toBeNull();
    });
});
