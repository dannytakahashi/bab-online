/**
 * Life Raft (owner 2026-12-04) on the real handlers: a seat short of its
 * own bid on a team that was not set, because the partner took extra
 * tricks, 3 times in one game. Each hand is rigged: seat 1 holds the top
 * trumps and takes every trick, so with bids 1 / 0 / 1 / 0 team 1 makes 2
 * with 4 tricks and seat 3 (bid 1, took 0) is carried; team 2 bid 0 and
 * made it. Bids and cards go through gameHandlers.playerBid / playCard
 * (GameState.applyBid / applyPlay mark them human or not) and the hand is
 * scored by scoreClassicHand (badges.noteHandScored).
 */

const { createMemoryDb } = require('../../testUtils/memoryDb');

const mockDb = { current: null };
jest.mock('../../database', () => ({
    getUsersCollection: () => mockDb.current.users,
    getGameRecordsCollection: () => mockDb.current.gameRecords,
    getReportsCollection: () => mockDb.current.reports
}));

const gameManager = require('../../game/GameManager');
const gameHandlers = require('../gameHandlers');
const chatHandlers = require('../chatHandlers');
const badges = require('../../game/badges');
const codec = require('../../game/persist/gameCodec');
const { buildGameEndRecord } = require('../profileHandlers');
const { Phase } = require('../../game/GamePhase');
const { makeIo, makeSocket, events, legalCards } = require('../../testUtils/gameDriver');
const { gameLogger, socketLogger, authLogger, logger } = require('../../utils/logger');

const C = (rank, suit) => ({ rank, suit });
const TOP = [C('HI', 'joker'), C('LO', 'joker'), C('A', 'spades'), C('K', 'spades')];
const SUIT = (suit) => ['A', 'K', 'Q', 'J'].map((r) => C(r, suit));
const CARRIED = { 1: '1', 2: '0', 3: '1', 4: '0' };
let seq = 0;

beforeEach(() => {
    jest.useFakeTimers();
    delete process.env.AFK_TIMEOUT_MS;
    process.env.BID_CLOCK = 'off';
    mockDb.current = createMemoryDb({ users: [] });
    for (const l of [gameLogger, socketLogger, authLogger, logger]) {
        for (const m of ['info', 'debug', 'warn']) jest.spyOn(l, m).mockImplementation(() => {});
    }
    jest.spyOn(console, 'log').mockImplementation(() => {});
});

afterEach(() => {
    delete process.env.BID_CLOCK;
    for (const id of Array.from(gameManager.games.keys())) gameManager.abortGame(id);
    jest.clearAllTimers();
    jest.useRealTimers();
    jest.restoreAllMocks();
});

/** The rigged 4-card deal, seat 1 to bid and lead. */
function rig(t) {
    t.game.currentHand = 4;
    t.game.dealer = 4;
    const dealt = [TOP, SUIT('hearts'), SUIT('diamonds'), SUIT('clubs')];
    // by each seat's seat socket (a lazy seat's is its bot's)
    dealt.forEach((cards, i) => t.game.setHand(t.game.positions[i + 1], cards.map((c) => ({ ...c }))));
    t.game.trump = C('3', 'spades');
    t.game.bidder = 1;
    t.game.currentTurn = 1;
    t.game.forcePhase('BIDDING');
    t.game.playerBids = [];
}

/** Four human seats (four live sockets) on the rigged deal. */
function setup() {
    seq++;
    const log = [];
    const io = makeIo(log);
    const ids = [1, 2, 3, 4].map((n) => `pgb${seq}-h${n}`);
    const names = ids.map((_id, i) => `pg${seq}_${i + 1}`);
    ids.forEach((id, i) => {
        gameManager.registerUser(id, names[i]);
        mockDb.current.users._insert({ username: names[i], profilePic: i + 1 });
    });
    const sockets = ids.map((id) => makeSocket(id, log, io));
    const game = gameManager.createGame(ids);
    ids.forEach((id, i) => game.addPlayer(id, names[i], i + 1, i + 1, false));
    sockets.forEach((s) => s.join(game.roomName));
    game.entrants = null;
    game.dealSeq = 1;
    const t = { log, io, game, ids, names, sockets };
    rig(t);
    return t;
}

const chat = (t, pos, message) => chatHandlers.chatMessage(t.sockets[pos - 1], t.io, { message });
const seatOf = (t) => t.sockets.find((s) => s.id === t.game.positions[t.game.currentTurn]);

/**
 * Humans bid `bids[pos]` and play their first legal card, bots act on
 * their timers, until the hand is scored; `onPlay(pos)` runs before a
 * human seat's first card. Then waits for the next deal and rigs it.
 */
async function playHand(t, bids = CARRIED, { onPlay = () => {} } = {}) {
    const from = t.log.length;
    const played = new Set();
    for (let guard = 0; guard < 300 && events(t.log.slice(from), 'handComplete').length === 0; guard++) {
        const pos = t.game.currentTurn;
        const human = t.game.seat(pos)?.controller === 'human';
        if (human && t.game.stage === Phase.BIDDING && t.game.playerBids[pos - 1] == null) {
            await gameHandlers.playerBid(seatOf(t), t.io, { bid: bids[pos] });
        } else if (human && t.game.stage === Phase.PLAYING && !t.game.playedCards[pos - 1]) {
            if (!played.has(pos)) {
                played.add(pos);
                onPlay(pos);
                if (t.game.seat(pos).controller !== 'human') continue;
            }
            const socket = seatOf(t);
            await gameHandlers.playCard(socket, t.io, { card: legalCards(t.game, socket.id)[0] });
        } else {
            await jest.advanceTimersByTimeAsync(500);
        }
    }
    const hc = events(t.log.slice(from), 'handComplete')[0]?.data;
    if (!hc) throw new Error(`no handComplete: ${t.game.stage} turn ${t.game.currentTurn} bids ${JSON.stringify(t.game.playerBids)} seats ${t.game.seatList().map((x) => x.controller)}`);
    const deals = t.game.dealSeq;
    for (let guard = 0; guard < 100 && !(t.game.stage === Phase.BIDDING && t.game.dealSeq !== deals); guard++) {
        await jest.advanceTimersByTimeAsync(500);
    }
    expect(t.game.stage).toBe(Phase.BIDDING);
    rig(t);
    return hc;
}

const earned = (t) => badges.gameBadges(t.game);

test('3 carried hands earn it for the carried seat only; its record carries it', async () => {
    const t = setup();
    const hc = await playHand(t);
    // the rigged hand: seat 1 took all 4, team 1 made 2, nobody set, no fault line
    expect(t.game.scorecard[0]).toMatchObject({ bids: ['1', '0', '1', '0'], took: [4, 0, 0, 0], set: [false, false], faults: [] });
    expect(hc.score.team1 - hc.team1OldScore).toBe(22);
    expect(t.game.badgeTrack.byPos[3].cr).toBe(1);

    await playHand(t);
    expect(t.game.badgeTrack.byPos[3].cr).toBe(2);
    expect(earned(t)[3]).not.toContain('life-raft');

    await playHand(t);
    expect([1, 2, 3, 4].map((p) => t.game.badgeTrack.byPos[p].cr)).toEqual([0, 0, 3, 0]);
    expect(earned(t)[3]).toContain('life-raft');
    for (const pos of [1, 2, 4]) expect(earned(t)[pos]).not.toContain('life-raft');
    // the record of a human game names it for seat 3 (the stats chain awards it from there)
    const record = buildGameEndRecord(t.game);
    expect(record.statsDeltas.bucket).toBe('stats');
    expect(record.statsDeltas.badges[3]).toContain('life-raft');
});

test('a set team does not count: the same shortfall is a fault line instead', async () => {
    const t = setup();
    // seat 2 holds the top trumps and takes every trick: team 1 (bids 1 + 1) is set, seat 3 at fault
    for (let i = 0; i < 3; i++) {
        t.game.setHand(t.ids[0], [C('2', 'hearts'), C('3', 'hearts'), C('4', 'hearts'), C('5', 'hearts')]);
        t.game.setHand(t.ids[1], TOP.map((c) => ({ ...c })));
        const hc = await playHand(t, { 1: '1', 2: '1', 3: '1', 4: '0' });
        expect(hc.scorecardRow.set).toEqual([true, false]);
        expect(hc.scorecardRow.faults).toEqual([1, 3]);
    }
    expect(t.game.badgeTrack.byPos[3].cr).toBe(0);
    expect(t.game.badgeTrack.byPos[1].cr).toBe(0);
    expect(earned(t)[3]).not.toContain('life-raft');
});

test('a hand the lazy bot played for the seat does not count; the human\'s next ones do', async () => {
    const t = setup();
    await playHand(t);
    // hand 2: seat 3 bids itself, then goes /lazy before its card: the bot plays it
    await playHand(t, CARRIED, { onPlay: (pos) => { if (pos === 3) chat(t, 3, '/lazy'); } });
    expect(t.game.seat(3).controller).toBe('lazyBot');
    expect(t.game.badgeTrack.byPos[3].cr).toBe(1);
    // a lazy bot's own bid does not count either
    await playHand(t, { 1: '1', 2: '0', 4: '0' });
    expect(t.game.badgeTrack.byPos[3].cr).toBe(1);
    chat(t, 3, '/active');
    expect(t.game.seat(3).controller).toBe('human');
    await playHand(t);
    expect(t.game.badgeTrack.byPos[3].cr).toBe(2);
    expect(earned(t)[3]).not.toContain('life-raft');
    await playHand(t);
    expect(earned(t)[3]).toContain('life-raft');
});

test('the count survives a codec round trip (deploy survival)', async () => {
    const t = setup();
    await playHand(t);
    await playHand(t);
    const doc = JSON.parse(JSON.stringify(codec.serialize(t.game, { tournamentId: null, getBot: () => null })));
    const restored = codec.hydrate(doc).game;
    expect(restored.badgeTrack.byPos[3]).toMatchObject({ hh: 1, cr: 2 });
});

test('a bot game earns nothing (the leaderboard\'s rule)', async () => {
    const t = setup();
    for (let i = 0; i < 3; i++) await playHand(t);
    expect(earned(t)[3]).toContain('life-raft');
    // the same game with a native bot seat goes to the bot stats: no badge on the record
    const seat2 = t.game.seat(2);
    jest.spyOn(t.game, 'seatList').mockReturnValue(t.game.seatList().map((s) => (s === seat2 ? { ...s, controller: 'bot', ownerUsername: null } : s)));
    const record = buildGameEndRecord(t.game);
    expect(record.statsDeltas.bucket).toBe('botStats');
    expect(record.statsDeltas).not.toHaveProperty('badges');
});
