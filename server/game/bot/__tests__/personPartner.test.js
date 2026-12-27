/**
 * Bidding beside a person (sim/README.md "Beside a person"): a person who bid
 * before a bot partner wins fewer overtricks than a bot would, so the bot
 * counts on fewer, except against two people.
 */

const gameManager = require('../../GameManager');
const { botController, BotPlayer } = require('..');
const { calculateOptimalBid } = require('../BotStrategy');
const { PARTNER_OVER } = require('../bidModel');
const { makeIo, makeSocket, lazySeat } = require('../../../testUtils/gameDriver');

const c = (rank, suit) => ({ rank, suit });
const TRUMP = c('5', 'spades');
const HAND = [c('A', 'hearts'), c('9', 'spades'), c('4', 'clubs'), c('6', 'diamonds'), c('2', 'hearts')];

/** The partner's overtricks seat 3 counts on (the bid trace). */
function partnerOver(size, bids, gameContext, personality = 'mary', history = []) {
    const deck = ['hearts', 'clubs', 'diamonds'].flatMap(s => ['2', '3', '4', '5', '6'].map(r => c(r, s)));
    const trace = {};
    calculateOptimalBid(size === 5 ? HAND : deck.slice(0, size), TRUMP, 3, bids, size, null, gameContext, personality, history, trace);
    expect(trace.bid.path).toBe('ev');
    return trace.bid.partnerOver;
}
const context = (personPartner) => ({ teamScore: 0, oppScore: 0, currentHandSize: 5, personPartner });
const BID_FIRST = ['1', '1', undefined, undefined];

describe('what the bid counts on', () => {
    test.each([[3, 0.21], [4, 0.21], [5, 0.42], [7, 0.42], [8, 0.49], [10, 0.49], [11, 0.66], [13, 0.66]])(
        'a person who bid first, %i cards: %f', (size, over) => {
            expect(partnerOver(size, BID_FIRST, context(true))).toBe(over);
        });

    test('2 cards: people win no more than the fitted table says, so it stays', () => {
        expect(partnerOver(2, BID_FIRST, context(true))).toBe(PARTNER_OVER[2].first);
    });

    test('a bot partner, or nobody said (the ratings): the fitted table', () => {
        for (const ctx of [context(false), { teamScore: 0, oppScore: 0, currentHandSize: 5 }, null]) {
            expect(partnerOver(5, BID_FIRST, ctx)).toBe(PARTNER_OVER[5].first);
        }
    });

    test('a person who bids after us: the fitted table', () => {
        expect(partnerOver(5, [undefined, '1', undefined, undefined], context(true))).toBe(PARTNER_OVER[5].second);
    });

    test('Zach starts from it and moves toward what his partner did', () => {
        const history = [1, 1, 1].map(bid => ({ bid, tricks: bid + 1 }));
        expect(partnerOver(5, BID_FIRST, context(true), 'zach', history)).toBeCloseTo((3 + 0.42 * 3) / 6);
    });
});

describe('who counts as a person (processBotBid)', () => {
    let seq = 0;
    beforeEach(() => jest.spyOn(console, 'log').mockImplementation(() => {}));
    afterEach(() => {
        for (const id of Array.from(gameManager.games.keys())) gameManager.abortGame(id);
        jest.restoreAllMocks();
    });

    /** What a bot at `seat` is told, with bots in `botSeats` and people elsewhere. */
    function told(seat, botSeats) {
        seq++;
        const log = [];
        const io = makeIo(log);
        const ids = [1, 2, 3, 4].map(n => `pp${seq}-h${n}`);
        ids.forEach(id => { gameManager.registerUser(id, `u_${id}`); makeSocket(id, log, io); });
        const game = gameManager.createGame(ids);
        ids.forEach((id, i) => game.addPlayer(id, `u_${id}`, i + 1, 1, false));
        game.currentHand = 5;
        game.trump = TRUMP;
        game.forcePhase('BIDDING');
        const bots = {};
        for (const pos of botSeats) {
            bots[pos] = botController.createBot(`🤖 Bot${pos}`, 'mary');
            lazySeat(game, pos, bots[pos]);
        }
        game.hands[bots[seat].socketId] = HAND;
        game.currentTurn = seat;
        const spy = jest.spyOn(BotPlayer.prototype, 'decideBid').mockReturnValue('1');
        expect(botController.processBotBid(io, game, bots[seat])).toBe(true);
        return spy.mock.calls[spy.mock.calls.length - 1][4].personPartner;
    }

    test.each([
        [3, [2, 3, 4], true], // one person with three bots
        [4, [1, 3, 4], true],
        [3, [2, 3], true], // a person on each side
        [1, [1, 4], true],
        [3, [3], false], // against two people
        [3, [1, 3], false], // a bot partner
        [2, [1, 2, 4], false],
        [3, [1, 2, 3, 4], false]
    ])('seat %i, bots at %j: %s', (seat, botSeats, expected) => {
        expect(told(seat, botSeats)).toBe(expected);
    });
});
