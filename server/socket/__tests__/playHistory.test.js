/**
 * The play history (owner 2026-11-28, the hand history viewer):
 * game/playHistory.js (the tracker and its compact record) and
 * socket/historyHandlers.js (getGameHistory / getGameDetail).
 *
 *   1. the pure module: cards, tricks, marks, redeals, what is refused
 *   2. a whole four-human game on the real handlers: every trick of every
 *      hand is in the record, each seat's cards are the cards it was
 *      dealt, the winners are the rules' winners, a /lazy stretch is
 *      marked and ends with /active, an all-zero redeal keeps its bids
 *   3. the requests: a player of the game reads it, anyone else finds
 *      nothing; paging; a game without plays is not listed
 */

const { createMemoryDb, enableSort } = require('../../testUtils/memoryDb');

const mockDb = { current: null };
jest.mock('../../database', () => ({
    getUsersCollection: () => mockDb.current.users,
    getGameRecordsCollection: () => mockDb.current.gameRecords,
    getReportsCollection: () => mockDb.current.reports,
    whenReady: () => Promise.resolve(true),
}));

const gameManager = require('../../game/GameManager');
const gameHandlers = require('../gameHandlers');
const chatHandlers = require('../chatHandlers');
const historyHandlers = require('../historyHandlers');
const playHistory = require('../../game/playHistory');
const rules = require('../../game/rules');
const botController = require('../../game/bot/BotController');
const { buildGameEndRecord } = require('../profileHandlers');
const { validate } = require('../validators');
const { Phase } = require('../../game/GamePhase');
const { makeIo, makeSocket, legalCards } = require('../../testUtils/gameDriver');
const { gameLogger, socketLogger, authLogger, logger } = require('../../utils/logger');

const C = (rank, suit) => ({ rank, suit });
let seq = 0;

beforeEach(() => {
    jest.useFakeTimers();
    enableSort(true);
    mockDb.current = createMemoryDb({ users: [] });
    for (const m of ['log', 'warn']) jest.spyOn(console, m).mockImplementation(() => {});
    for (const l of [gameLogger, socketLogger, authLogger, logger]) {
        for (const m of ['info', 'debug', 'warn']) jest.spyOn(l, m).mockImplementation(() => {});
    }
});

afterEach(() => {
    for (const id of Array.from(gameManager.games.keys())) gameManager.abortGame(id);
    gameManager.currentUsers = [];
    enableSort(false);
    jest.clearAllTimers();
    jest.useRealTimers();
    jest.restoreAllMocks();
});

// ------------------------------------------------------------ 1. the module

describe('the tracker', () => {
    const deck = () => {
        const out = [C('HI', 'joker'), C('LO', 'joker')];
        for (const suit of ['spades', 'hearts', 'diamonds', 'clubs']) {
            for (const rank of ['2', '3', '4', '5', '6', '7', '8', '9', '10', 'J', 'Q', 'K', 'A']) out.push(C(rank, suit));
        }
        return out;
    };

    test('every card of the deck has its own two characters and reads back', () => {
        const codes = deck().map(playHistory.encodeCard);
        expect(new Set(codes).size).toBe(54);
        for (const code of codes) expect(code).toHaveLength(2);
        expect(codes.map(playHistory.decodeCard)).toEqual(deck());
        for (const bad of [null, {}, C('1', 'spades'), C('A', 'stars'), C('MID', 'joker')]) expect(playHistory.encodeCard(bad)).toBeNull();
    });

    test('a hand: tricks by position, who did not play their own card, bid marks, the redeals before it', () => {
        const t = playHistory.newTrack();
        // a deal thrown away: seat 3's zero was the bid clock's
        playHistory.noteBid(t, 1, true);
        playHistory.noteBid(t, 3, true, { auto: true });
        playHistory.noteRedeal(t, ['0', '0', '0', '0']);
        // the deal that was played: a bot bid for seat 2
        playHistory.noteBid(t, 1, true);
        playHistory.noteBid(t, 2, false);
        playHistory.notePlay(t, 1, true);
        playHistory.notePlay(t, 2, false);
        playHistory.notePlay(t, 3, true);
        playHistory.notePlay(t, 4, true);
        playHistory.noteTrick(t, { lead: 3, winner: 4, cards: [C('2', 'hearts'), C('10', 'hearts'), C('K', 'hearts'), C('HI', 'joker')] });
        playHistory.notePlay(t, 4, false);
        playHistory.noteTrick(t, { lead: 4, winner: 1, cards: [C('A', 'clubs'), C('3', 'clubs'), C('4', 'clubs'), C('5', 'clubs')] });
        playHistory.noteHand(t, 6);
        expect(t.hands).toEqual([{ n: 6, t: '342HTHKHXH2' + '41AC3C4C5C8', bm: { 2: 'b' }, rd: [{ b: ['0', '0', '0', '0'], bm: { 3: 't' } }] }]);
        expect(t.cur).toEqual({ tricks: [], bm: {}, pm: {}, rd: [], hb: {}, hc: {}, h: '' });
        expect(playHistory.decodePlays({ v: 1, hands: t.hands })).toEqual([{
            handNo: 6,
            tricks: [
                { lead: 3, winner: 4, cards: [C('2', 'hearts'), C('10', 'hearts'), C('K', 'hearts'), C('HI', 'joker')], auto: [2] },
                { lead: 4, winner: 1, cards: [C('A', 'clubs'), C('3', 'clubs'), C('4', 'clubs'), C('5', 'clubs')], auto: [4] },
            ],
            botBids: [2],
            timeoutBids: [],
            redeals: [{ bids: ['0', '0', '0', '0'], botBids: [], timeoutBids: [3] }],
        }]);
    });

    test('a saved tracker reads back as itself; anything malformed is no tracker', () => {
        const t = playHistory.newTrack();
        playHistory.noteBid(t, 2, false);
        playHistory.notePlay(t, 3, false);
        playHistory.noteTrick(t, { lead: 1, winner: 1, cards: [C('A', 'spades'), C('2', 'spades'), C('3', 'spades'), C('4', 'spades')] });
        playHistory.notePlay(t, 1, false);
        expect(playHistory.normalizeTrack(JSON.parse(JSON.stringify(t)))).toEqual(t);
        for (const bad of [null, undefined, [], {}, { v: 2, hands: [], cur: {} }, { v: 1, hands: [{ n: 1, t: 'nonsense' }], cur: { tricks: [] } },
            { v: 1, hands: [], cur: { tricks: ['11ASASASAS'] } }]) {
            expect(playHistory.normalizeTrack(bad)).toBeNull();
        }
        expect(playHistory.decodePlays(null)).toBeNull();
        expect(playHistory.decodePlays({ v: 2, hands: [] })).toBeNull();
        expect(playHistory.decodePlays({ v: 1, hands: [{ n: 1, t: 'x' }] })).toBeNull();
    });

    test('moves made with help: a digit for the bids and one a trick, whole or not claimed', () => {
        const t = playHistory.newTrack();
        // the deal thrown away takes its marks with it
        playHistory.noteBid(t, 1, true, { helped: true });
        playHistory.noteRedeal(t, ['0', '0', '0', '0']);
        playHistory.noteBid(t, 1, true);
        playHistory.noteBid(t, 3, true, { helped: true });
        // never a bot's move, nor the bid clock's
        playHistory.noteBid(t, 2, false, { helped: true });
        playHistory.noteBid(t, 4, true, { auto: true, helped: true });
        const trick = (lead, suit) => playHistory.noteTrick(t, { lead, winner: lead, cards: ['A', '2', '3', '4'].map((x) => C(x, suit)) });
        trick(1, 'spades');
        playHistory.notePlay(t, 1, true, { helped: true });
        playHistory.notePlay(t, 2, false, { helped: true });
        playHistory.notePlay(t, 4, true, { helped: true });
        trick(1, 'clubs');
        const mid = JSON.parse(JSON.stringify(t));
        expect(playHistory.normalizeTrack(mid)).toEqual(t);
        playHistory.noteHand(t, 6);
        expect(t.hands[0].h).toBe('409');
        // the wire shape never has them
        const wire = playHistory.decodePlays({ v: 1, hands: t.hands })[0];
        expect(wire.helpedBids).toBeUndefined();
        expect(wire.tricks.some((x) => 'helped' in x)).toBe(false);
        const read = playHistory.decodePlays({ v: 1, hands: t.hands }, { help: true })[0];
        expect(read.helpedBids).toEqual([3]);
        expect(read.tricks.map((x) => x.helped)).toEqual([[], [1, 4]]);

        // saved by a release that drops the marks: the game no longer claims them
        for (const k of ['hb', 'hc', 'h']) delete mid.cur[k];
        delete mid.help;
        const back = playHistory.normalizeTrack(mid);
        expect(back.help).toBeUndefined();
        playHistory.notePlay(back, 1, true, { helped: true });
        playHistory.noteTrick(back, { lead: 1, winner: 1, cards: ['A', '2', '3', '4'].map((x) => C(x, 'hearts')) });
        playHistory.noteHand(back, 6);
        expect(back.hands[0].h).toBe('0001');
    });

    test('every hook is a no-op without a tracker (a game restored from a doc without one)', () => {
        expect(() => {
            playHistory.noteBid(null, 1, true);
            playHistory.notePlay(null, 1, true);
            playHistory.noteRedeal(null, []);
            playHistory.noteTrick(null, {});
            playHistory.noteHand(null, 1);
        }).not.toThrow();
        expect(playHistory.recordPlays({ playHistory: null })).toBeNull();
    });
});

// ------------------------------------------------------ 2. a whole game

const TOP_TRUMP = ['HI', 'LO', 'A', 'K', 'Q', 'J', '10', '9', '8', '7', '6', '5', '4']
    .map((r) => (r === 'HI' || r === 'LO' ? C(r, 'joker') : C(r, 'spades')));
const SUIT = (suit) => ['A', 'K', 'Q', 'J', '10', '9', '8', '7', '6', '5', '4', '3', '2'].map((r) => C(r, suit));
const FIRST_DEAL = [TOP_TRUMP, SUIT('hearts'), SUIT('diamonds'), SUIT('clubs')].map((h) => h.slice(0, 12));

/** Four human seats in BIDDING on the first hand (12 cards), seat 1 holding the top trumps. */
function table(tag = 'h', { bots = [] } = {}) {
    seq++;
    const log = [];
    const io = makeIo(log);
    const made = new Map(bots.map((pos) => [pos, botController.createBot(`🤖 ${seq}${pos}`, 'mary')]));
    const ids = [1, 2, 3, 4].map((n) => made.get(n)?.socketId || `ph${seq}-${tag}${n}`);
    const names = ids.map((_id, i) => made.get(i + 1)?.username || `${tag}${seq}_${i + 1}`);
    ids.forEach((id, i) => {
        if (made.has(i + 1)) return;
        gameManager.registerUser(id, names[i]);
        mockDb.current.users._insert({ username: names[i], profilePic: i + 1 });
    });
    const sockets = ids.map((id) => makeSocket(id, log, io));
    const game = gameManager.createGame(ids);
    ids.forEach((id, i) => game.addPlayer(id, names[i], i + 1, i + 1, made.has(i + 1)));
    for (const [pos, bot] of made) {
        bot.position = pos;
        botController.registerBot(game.gameId, bot);
    }
    sockets.forEach((s) => s.join(game.roomName));
    game.entrants = null;
    game.currentHand = 12;
    game.dealer = 4;
    ids.forEach((id, i) => game.setHand(id, FIRST_DEAL[i].map((c) => ({ ...c }))));
    game.trump = C('3', 'spades');
    game.bidder = 1;
    game.dealSeq = 1;
    game.currentTurn = 1;
    game.forcePhase('BIDDING');
    game.playerBids = [];
    return { log, io, game, ids, names, sockets };
}

const chat = (t, pos, message) => chatHandlers.chatMessage(t.sockets[pos - 1], t.io, { message });

/**
 * Play the game to its end: every human seat on turn bids `bidFor(t)` and
 * plays its first legal card, bots and holds run on the timers.
 * `each(t)` runs before every step.
 */
async function playToEnd(t, { bidFor = () => '1', each = () => {} } = {}) {
    for (let guard = 0; guard < 20000 && !t.game.isTerminal(); guard++) {
        each(t);
        const pos = t.game.currentTurn;
        const seat = t.game.seat(pos);
        const socket = t.sockets[pos - 1];
        const human = seat?.controller === 'human';
        if (human && t.game.stage === Phase.BIDDING && t.game.playerBids[pos - 1] == null) {
            await gameHandlers.playerBid(socket, t.io, { bid: bidFor(t, pos) });
        } else if (human && t.game.stage === Phase.PLAYING && !t.game.playedCards[pos - 1]) {
            await gameHandlers.playCard(socket, t.io, { card: legalCards(t.game, t.game.positions[pos])[0] });
        } else {
            await jest.advanceTimersByTimeAsync(500);
        }
    }
    expect(t.game.stage).toBe(Phase.ENDED);
    // the record and the stats are written in the background
    await jest.advanceTimersByTimeAsync(2000);
}

const recordOf = (t) => mockDb.current.gameRecords.docs.find((d) => d.gameId === t.game.gameId);
const cardKey = (c) => `${c.rank}:${c.suit}`;

/** A reply to `socket` (the stub's own emits are logged as self:<id>). */
const replies = (t, socket, event) => t.log.filter((l) => (l.to === socket.id || l.to === `self:${socket.id}`) && l.event === event).map((l) => l.data);

describe('a whole four-human game', () => {
    test('the record holds every trick; a /lazy stretch and an all-zero redeal are marked', async () => {
        const t = table();
        let lazied = false;
        let back = false;
        let zeroDeal = false;
        await playToEnd(t, {
            // the third hand's first deal is thrown away: everybody bids 0 once
            bidFor: (tt) => {
                if (tt.game.scorecard.length === 2 && !zeroDeal) {
                    if (tt.game.playerBids.filter((b) => b != null).length === 3) zeroDeal = true;
                    return '0';
                }
                return '1';
            },
            each: (tt) => {
                // seat 2 goes /lazy for the second hand and comes back for the third
                if (!lazied && tt.game.scorecard.length === 1 && tt.game.stage === Phase.BIDDING) { lazied = true; chat(tt, 2, '/lazy'); }
                if (lazied && !back && tt.game.scorecard.length === 2 && tt.game.stage === Phase.BIDDING) { back = true; chat(tt, 2, '/active'); }
            },
        });
        expect(lazied && back && zeroDeal).toBe(true);

        const rec = recordOf(t);
        expect(rec).toBeTruthy();
        // a lazy bot never makes it a bot game
        expect(rec.withBots).toBeUndefined();
        expect(rec.plays.v).toBe(1);
        expect(rec.scorecard).toHaveLength(13);
        // about a kilobyte for the whole game
        expect(JSON.stringify(rec.plays).length).toBeLessThan(1600);

        const hands = playHistory.decodePlays(rec.plays);
        expect(hands.map((h) => h.handNo)).toEqual(rec.scorecard.map((r) => r.handNo));
        expect(hands.map((h) => h.tricks.length)).toEqual([...rules.HAND_PROGRESSION]);
        hands.forEach((h, i) => {
            const row = rec.scorecard[i];
            const took = [0, 0, 0, 0];
            const seen = new Set();
            let lead = null;
            for (const trick of h.tricks) {
                // the rules' winner, and the winner leads the next trick
                expect(trick.winner).toBe(rules.determineWinner(trick.cards, trick.lead, row.trump, 4));
                if (lead !== null) expect(trick.lead).toBe(lead);
                lead = trick.winner;
                took[trick.winner - 1]++;
                for (const c of trick.cards) seen.add(cardKey(c));
            }
            expect(took).toEqual(row.took);
            // no card twice in a hand
            expect(seen.size).toBe(row.handSize * 4);
        });

        // the first hand: each seat's cards are exactly the cards it was dealt
        for (let pos = 1; pos <= 4; pos++) {
            const played = hands[0].tricks.map((tr) => cardKey(tr.cards[pos - 1])).sort();
            expect(played).toEqual(FIRST_DEAL[pos - 1].map(cardKey).sort());
        }

        // the second hand was the bot's at seat 2, and only that hand, only that seat
        expect(hands[1].botBids).toEqual([2]);
        for (const trick of hands[1].tricks) expect(trick.auto).toEqual([2]);
        hands.forEach((h, i) => {
            if (i === 1) return;
            expect(h.botBids).toEqual([]);
            expect(h.timeoutBids).toEqual([]);
            for (const trick of h.tricks) expect(trick.auto).toEqual([]);
        });

        // the third hand's thrown-away deal
        expect(hands[2].redeals).toEqual([{ bids: ['0', '0', '0', '0'], botBids: [], timeoutBids: [] }]);
        hands.forEach((h, i) => { if (i !== 2) expect(h.redeals).toEqual([]); });
    }, 120000);

    test('no history for a game with a native bot seat, Get Your Bid, or a tracker that missed a hand', async () => {
        const t = table('n');
        await playToEnd(t);
        expect(buildGameEndRecord(t.game).plays).toEqual(recordOf(t).plays);

        const controller = t.game.seats[3].controller;
        t.game.seats[3].controller = 'bot';
        expect(playHistory.recordPlays(t.game)).toBeNull();
        // kept apart, for grading play: no list, detail or note reads it
        const botDoc = buildGameEndRecord(t.game);
        expect(botDoc.plays).toBeUndefined();
        expect(botDoc.botPlays).toEqual(recordOf(t).plays);
        expect(recordOf(t).botPlays).toBeUndefined();
        mockDb.current.gameRecords._insert({ ...recordOf(t), _id: 'bots', gameId: 'bots', plays: undefined, botPlays: botDoc.botPlays });
        delete mockDb.current.gameRecords.docs.find((d) => d.gameId === 'bots').plays;
        await historyHandlers.getGameHistory(t.sockets[0], t.io, {});
        expect(replies(t, t.sockets[0], 'gameHistoryResponse').at(-1).games.map((g) => g.gameId)).toEqual([t.game.gameId]);
        await historyHandlers.getGameDetail(t.sockets[0], t.io, { gameId: 'bots' });
        expect(replies(t, t.sockets[0], 'gameDetailResponse').at(-1)).toMatchObject({ success: false, message: 'Game not found' });
        t.game.seats[3].controller = controller;

        // a seat a resign bot finished is still four people at the start
        t.game.seats[3].controller = 'resignBot';
        expect(playHistory.recordPlays(t.game)).not.toBeNull();
        t.game.seats[3].controller = controller;

        const saved = JSON.parse(JSON.stringify(t.game.playHistory));
        t.game.playHistory.hands.pop();
        expect(playHistory.recordPlays(t.game)).toBeNull();
        t.game.playHistory = JSON.parse(JSON.stringify(saved));
        t.game.playHistory.hands[4].t = t.game.playHistory.hands[4].t.slice(11);
        expect(playHistory.recordPlays(t.game)).toBeNull();
        t.game.playHistory = null;
        expect(playHistory.recordPlays(t.game)).toBeNull();
        t.game.playHistory = saved;
        expect(playHistory.recordPlays(t.game)).not.toBeNull();
    }, 120000);

    test('a move made after /help for that very turn, or with the tutorial on, is marked', async () => {
        const t = table('s');
        await chat(t, 1, '/help');
        expect(t.game.assist[1].help).toBe(1);
        // somebody else's record says nothing about this seat
        Object.assign(t.game.assist[2], { user: 'someone else', tutorial: true });
        Object.assign(t.game.assist[3], { user: t.names[2], tutorial: true });
        for (const pos of [1, 2, 3]) {
            t.game.currentTurn = pos;
            expect(t.game.applyBid(pos, '1').ok).toBe(true);
        }
        expect(t.game.playHistory.cur.hb).toEqual({ 1: 1, 3: 1 });
        // asked on an earlier turn: the card is the player's own
        t.game.forcePhase('PLAYING');
        t.game.currentTurn = 1;
        const card = legalCards(t.game, t.ids[0])[0];
        expect(t.game.applyPlay(1, card).ok).toBe(true);
        expect(t.game.playHistory.cur.hc).toEqual({});
    });

    test('a real game of one person and three native bots keeps its cards as botPlays', async () => {
        const t = table('b', { bots: [2, 3, 4] });
        await playToEnd(t);
        const rec = recordOf(t);
        expect(rec.withBots).toBe(true);
        expect(rec.plays).toBeUndefined();
        const hands = playHistory.decodePlays(rec.botPlays, { help: true });
        expect(rec.botPlays.help).toBe(1);
        expect(hands.map((h) => h.tricks.length)).toEqual([...rules.HAND_PROGRESSION]);
        for (const h of hands) {
            expect(h.botBids).toEqual([2, 3, 4]);
            for (const trick of h.tricks) expect(trick.auto).toEqual([2, 3, 4]);
        }
    }, 120000);

    test('the bid clock\'s timeout bid is marked as the clock\'s, not the player\'s', () => {
        const t = table('c');
        expect(t.game.applyBid(1, '0', { auto: true })).toEqual({ ok: true, bid: '0' });
        expect(t.game.playHistory.cur.bm).toEqual({ 1: 't' });
    });
});

// ----------------------------------------------------------- 3. requests

describe('getGameHistory / getGameDetail', () => {
    test('a player of the game lists it and reads every trick; a stranger finds nothing', async () => {
        const t = table('q');
        await playToEnd(t);
        const rec = recordOf(t);
        const me = t.sockets[2];

        await historyHandlers.getGameHistory(me, t.io, {});
        const [list] = replies(t, me, 'gameHistoryResponse');
        expect(list).toEqual({
            success: true,
            more: false,
            games: [{
                gameId: t.game.gameId,
                completedAt: rec.completedAt.getTime(),
                names: t.names,
                position: 3,
                scores: [rec.team1Score, rec.team2Score],
            }],
        });

        await historyHandlers.getGameDetail(me, t.io, { gameId: t.game.gameId });
        const [detail] = replies(t, me, 'gameDetailResponse');
        expect(detail.success).toBe(true);
        expect(detail.gameId).toBe(t.game.gameId);
        expect(detail.game).toMatchObject({ gameId: t.game.gameId, names: t.names, position: 3 });
        expect(detail.game.scorecard).toEqual(rec.scorecard);
        expect(detail.game.hands).toEqual(playHistory.decodePlays(rec.plays));
        expect(detail.game.hands).toHaveLength(13);

        // the coach: once graded, each player gets their own costly moves and nobody else's
        expect(detail.game).not.toHaveProperty('coach');
        const costly = (h) => [{ h, t: 0, m: '1', c: 0.05 }];
        recordOf(t).rating = { v: 2, seats: { 1: { w: 0, n: 1, t: 1, m: costly(1) }, 3: { w: 0, n: 1, t: 1, m: costly(3) } } };
        const coachOf = async (socket) => {
            await historyHandlers.getGameDetail(socket, t.io, { gameId: t.game.gameId });
            return replies(t, socket, 'gameDetailResponse').at(-1).game.coach;
        };
        expect(await coachOf(me)).toEqual([{ handNo: 3, cost: 5, bid: '1' }]);
        expect(await coachOf(t.sockets[0])).toEqual([{ handNo: 1, cost: 5, bid: '1' }]);
        expect(await coachOf(t.sockets[1])).toBeUndefined();

        // someone who was not in it
        const stranger = makeSocket(`ph${seq}-stranger`, t.log, t.io);
        gameManager.registerUser(stranger.id, `stranger${seq}`);
        await historyHandlers.getGameHistory(stranger, t.io, {});
        expect(replies(t, stranger, 'gameHistoryResponse')).toEqual([{ success: true, games: [], more: false }]);
        await historyHandlers.getGameDetail(stranger, t.io, { gameId: t.game.gameId });
        await historyHandlers.getGameDetail(stranger, t.io, { gameId: 'no-such-game' });
        expect(replies(t, stranger, 'gameDetailResponse')).toEqual([
            { success: false, gameId: t.game.gameId, message: 'Game not found' },
            { success: false, gameId: 'no-such-game', message: 'Game not found' },
        ]);

        // a socket that is not signed in
        const anon = makeSocket(`ph${seq}-anon`, t.log, t.io);
        await historyHandlers.getGameHistory(anon, t.io, {});
        await historyHandlers.getGameDetail(anon, t.io, { gameId: t.game.gameId });
        expect(replies(t, anon, 'gameHistoryResponse')).toEqual([{ success: false, message: 'User not found' }]);
        expect(replies(t, anon, 'gameDetailResponse')).toEqual([{ success: false, gameId: t.game.gameId, message: 'User not found' }]);
    }, 120000);

    test('newest first, 20 a page, `before` pages back; a record without plays is not listed', async () => {
        seq++;
        const log = [];
        const io = makeIo(log);
        const me = makeSocket(`ph${seq}-me`, log, io);
        gameManager.registerUser(me.id, 'pat');
        const plays = { v: 1, hands: [{ n: 1, t: '11AS2S3S4S0' }] };
        const row = { handNo: 1, handSize: 1, trump: C('3', 'hearts'), dealer: 4, bids: ['1', '0', '0', '0'], took: [1, 0, 0, 0], points: [10, 0], scores: [10, 0], faults: [], set: [false, false] };
        const base = Date.UTC(2026, 10, 1);
        for (let i = 0; i < 25; i++) {
            mockDb.current.gameRecords._insert({
                gameId: `g${i}`, completedAt: new Date(base + i * 60000), team1Score: i, team2Score: -i,
                team1Players: i % 2 ? ['pat', 'kim'] : ['lee', 'kim'], team2Players: i % 2 ? ['lee', 'ray'] : ['pat', 'ray'],
                scorecard: [row], plays,
            });
        }
        // an older record (before the history) and somebody else's game
        mockDb.current.gameRecords._insert({ gameId: 'old', completedAt: new Date(base + 99 * 60000), team1Score: 1, team2Score: 2, team1Players: ['pat', 'kim'], team2Players: ['lee', 'ray'] });
        mockDb.current.gameRecords._insert({ gameId: 'theirs', completedAt: new Date(base + 98 * 60000), team1Score: 1, team2Score: 2, team1Players: ['ann', 'kim'], team2Players: ['lee', 'ray'], scorecard: [row], plays });

        await historyHandlers.getGameHistory(me, io, validate('getGameHistory', {}));
        const first = log.filter((l) => l.event === 'gameHistoryResponse').pop().data;
        expect(first.games.map((g) => g.gameId)).toEqual(Array.from({ length: 20 }, (_, i) => `g${24 - i}`));
        expect(first.more).toBe(true);
        expect(first.before).toBeUndefined();
        // seats by the team lists (no statsDeltas.names here): team1 sits at 1 and 3
        expect(first.games[0]).toMatchObject({ gameId: 'g24', names: ['lee', 'pat', 'kim', 'ray'], position: 2, scores: [24, -24] });
        expect(first.games[1]).toMatchObject({ gameId: 'g23', names: ['pat', 'lee', 'kim', 'ray'], position: 1 });

        const before = first.games[19].completedAt;
        await historyHandlers.getGameHistory(me, io, validate('getGameHistory', { before }));
        const second = log.filter((l) => l.event === 'gameHistoryResponse').pop().data;
        expect(second.games.map((g) => g.gameId)).toEqual(['g4', 'g3', 'g2', 'g1', 'g0']);
        expect(second.more).toBe(false);
        expect(second.before).toBe(before);

        await historyHandlers.getGameDetail(me, io, validate('getGameDetail', { gameId: 'old' }));
        await historyHandlers.getGameDetail(me, io, validate('getGameDetail', { gameId: 'theirs' }));
        expect(log.filter((l) => l.event === 'gameDetailResponse').map((l) => l.data.message)).toEqual(['Game not found', 'Game not found']);

        expect(() => validate('getGameHistory', { before: 'x' })).toThrow();
        expect(() => validate('getGameDetail', {})).toThrow();
        expect(validate('getGameHistory', undefined)).toEqual({});
    });
});
