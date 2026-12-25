/**
 * The over-the-shoulder view at a tournament table (server/socket/
 * shoulderView.js, docs/claude/spectators.md "Over-the-shoulder view"): the
 * same as at a casual table. A real round of eight people at two tables over
 * the real handlers (every emit contract-checked), with the live emit scan
 * (testUtils/shoulderCheck.js) on: a member back from a finished table
 * watches a seat of the table still playing (its hand, the next deal's, a
 * mirrored /help answer; the seats see who watches), a player's second tab
 * gets own_seat, a member with a seat at another table is an ordinary
 * watcher, a client that never asks gets nothing new, and
 * returnToTournament, a disconnect, /leave, the game's end and the next
 * round's seating (of a member still watching a live table) end the watch.
 */

jest.setTimeout(60000);
const { createMemoryDb } = require('../../testUtils/memoryDb');

const mockDb = { current: null };
jest.mock('../../database', () => ({
    getUsersCollection: () => mockDb.current.users,
    getGameRecordsCollection: () => mockDb.current.gameRecords,
    getReportsCollection: () => mockDb.current.reports,
}));

const gameManager = require('../../game/GameManager');
const chatHandlers = require('../chatHandlers');
const gameHandlers = require('../gameHandlers');
const tournamentHandlers = require('../tournamentHandlers');
const snapshotHandlers = require('../snapshotHandlers');
const clientInfo = require('../clientInfo');
const shoulderView = require('../shoulderView');
const assistHandlers = require('../assistHandlers');
const rateLimiter = require('../rateLimiter');
const { Phase } = require('../../game/GamePhase');
const { SPECTATORS_COALESCE_MS } = require('../../game/spectatorRoster');
const { advanceUntil, setupTournament, liveTables, newUser, creatorSocket, kill } = require('../../testUtils/tournamentDriver');
const { events, mulberry32, legalBids, legalCards } = require('../../testUtils/gameDriver');
const { watchShoulders, shouldersInvariant } = require('../../testUtils/shoulderCheck');
const { gameLogger, socketLogger, authLogger, logger } = require('../../utils/logger');

const realRandom = Math.random;
const CAPS = ['avatarUrl', 'shoulderView', 'assist'];
let scan = null;
let currentIo = null;

beforeEach(() => {
    jest.useFakeTimers();
    mockDb.current = createMemoryDb({ users: [] });
    assistHandlers._resetForTests();
    process.env.BID_CLOCK = 'off'; // tests idle bid turns
    for (const l of [gameLogger, socketLogger, authLogger, logger]) {
        for (const m of ['error', 'warn', 'info', 'debug']) jest.spyOn(l, m).mockImplementation(() => {});
    }
    jest.spyOn(console, 'log').mockImplementation(() => {});
    jest.spyOn(console, 'warn').mockImplementation(() => {});
    scan = watchShoulders(() => currentIo, { ownerHsi: 'own' });
});

afterEach(() => {
    scan.stop();
    expect(scan.failures).toEqual([]);
    delete process.env.BID_CLOCK;
    for (const id of Array.from(gameManager.games.keys())) gameManager.abortGame(id);
    for (const id of Array.from(gameManager.tournaments.keys())) gameManager.deleteTournament(id);
    gameManager.spectatorGames.clear();
    tournamentHandlers._resetCleanupTimersForTests();
    jest.clearAllTimers();
    jest.useRealTimers();
    jest.restoreAllMocks();
    Math.random = realRandom;
    currentIo = null;
});
afterAll(() => rateLimiter.shutdown());

const hello = (ctx, s, caps = CAPS) => clientInfo.handle(s, ctx.io, { client: 'web', version: '1.0.0', caps });
const seatHand = (game, pos) => game.getHand(game.positions[pos]).map((c) => ({ suit: c.suit, rank: c.rank }));
const toSock = (ctx, s, event, from) => ctx.log.slice(from).filter((l) => (l.to === s.id || l.to === `self:${s.id}`) && l.event === event);
const settle = () => jest.advanceTimersByTimeAsync(SPECTATORS_COALESCE_MS + 10);
const owner = (ctx, game, pos) => ctx.io.sockets.sockets.get(game.seat(pos).ownerSocketId);

/** Eight people, one round begun: both tables dealt. */
async function round(seed) {
    Math.random = mulberry32(seed);
    const ctx = await setupTournament(8);
    currentIo = ctx.io;
    for (const s of ctx.sockets) hello(ctx, s);
    const starting = tournamentHandlers.beginTournament(ctx.sockets[0], ctx.io);
    await advanceUntil(() => liveTables(ctx.t).length === 2 && liveTables(ctx.t).every((g) => g.stage === Phase.BIDDING && !g.resume), 100, 120000);
    await starting;
    const [done, slow] = liveTables(ctx.t);
    return { ...ctx, done, slow };
}

/** The humans of `game` go /lazy: its bots play it to the end. */
async function finish(ctx, game) {
    const members = [1, 2, 3, 4].map((p) => owner(ctx, game, p));
    for (const s of members) chatHandlers.chatMessage(s, ctx.io, { message: '/lazy' });
    await advanceUntil(() => game.isTerminal(), 5000, 4000000);
    return members;
}

/** spectateTournamentGame; the full state that came back. */
async function spectate(ctx, s, game) {
    const from = ctx.log.length;
    await tournamentHandlers.spectateTournamentGame(s, ctx.io, { gameId: game.gameId });
    expect(game.isSpectator(s.id)).toBe(true);
    return toSock(ctx, s, 'spectatorJoined', from)[0].data;
}

function watch(ctx, s, game, position) {
    const from = ctx.log.length;
    shoulderView.watchHand(s, ctx.io, { gameId: game.gameId, position });
    return ctx.log.slice(from).filter((l) => l.to === `self:${s.id}`);
}

/** One legal bid or card from the seat whose turn it is. */
async function step(ctx, game) {
    const s = owner(ctx, game, game.currentTurn);
    if (game.stage === Phase.BIDDING) {
        const bids = legalBids(game);
        await gameHandlers.playerBid(s, ctx.io, { bid: bids.includes('1') ? '1' : bids[0] });
    } else if (game.stage === Phase.PLAYING) {
        await gameHandlers.playCard(s, ctx.io, { card: legalCards(game, s.id)[0] });
    }
}

test('a member back from a finished table watches a seat of the slow one: the hand, a mirrored hint, the seats see it, the next deal', async () => {
    const ctx = await round(301);
    const { done, slow } = ctx;
    const [back] = await finish(ctx, done);
    expect(slow.stage).toBe(Phase.BIDDING);
    tournamentHandlers.returnToTournament(back, ctx.io);
    const name = gameManager.getUserBySocketId(back.id).username;

    // its full state is a tournament table's, with no watch yet
    const full = await spectate(ctx, back, slow);
    expect(full.snapshot.tournament.tournamentId).toBe(ctx.t.tournamentId);
    expect(full.snapshot.viewer).not.toHaveProperty('shoulder');

    const pos = slow.currentTurn;
    await settle();
    let from = ctx.log.length;
    const [reply] = watch(ctx, back, slow, pos);
    expect([reply.event, reply.data.reason]).toEqual(['stateSnapshot', 'watchHand']);
    expect(reply.data.snapshot.viewer).toMatchObject({ role: 'spectator', position: null, canAct: false });
    expect(reply.data.snapshot.viewer.shoulder).toEqual({ position: pos, hand: seatHand(slow, pos), hsi: slow.hsiValues[pos] });

    // the table's seats see who watches which hand
    await settle();
    for (const p of [1, 2, 3, 4]) {
        const lists = toSock(ctx, owner(ctx, slow, p), 'spectatorsUpdated', from);
        expect(lists.at(-1).data.spectators).toEqual([expect.objectContaining({ username: name, shoulder: pos })]);
    }

    // a /help answer of the watched player is mirrored
    from = ctx.log.length;
    chatHandlers.chatMessage(owner(ctx, slow, pos), ctx.io, { message: '/help' });
    const mirrored = toSock(ctx, back, 'assistHint', from);
    expect(mirrored.map((l) => [l.data.kind, l.data.watched])).toEqual([['bid', pos]]);

    // switching and stopping
    const other = (pos % 4) + 1;
    expect(watch(ctx, back, slow, other)[0].data.snapshot.viewer.shoulder.position).toBe(other);
    expect(watch(ctx, back, slow, null)[0].data.snapshot.viewer).not.toHaveProperty('shoulder');
    watch(ctx, back, slow, other);

    // a requestSnapshot (a gap, a foreground probe) keeps it
    from = ctx.log.length;
    snapshotHandlers.requestSnapshot(back, ctx.io, { log: false });
    expect(toSock(ctx, back, 'stateSnapshot', from)[0].data.snapshot.viewer.shoulder.position).toBe(other);

    // the next hand's deal carries the watched seat's new hand
    const hand = slow.currentHand;
    from = ctx.log.length;
    await advanceUntilStepping(ctx, slow, () => toSock(ctx, back, 'gameStart', from).length > 0);
    expect(slow.currentHand).not.toBe(hand);
    const deal = toSock(ctx, back, 'gameStart', from)[0].data;
    expect(deal.hand).toEqual([]);
    expect(deal.shoulder).toEqual({ position: other, hand: seatHand(slow, other), hsi: slow.hsiValues[other] });

    // back to the tournament lobby: the watch is over, nothing of the table comes any more
    tournamentHandlers.returnToTournament(back, ctx.io);
    expect(slow.shoulders.size).toBe(0);
    expect(shouldersInvariant(ctx.io, slow)).toEqual([]);
    from = ctx.log.length;
    await settle();
    await step(ctx, slow);
    expect(ctx.log.slice(from).filter((l) => l.to === back.id || l.to === `self:${back.id}` ||
        (l.to === slow.roomName && (l.members || []).includes(back.id)))).toEqual([]);
    expect(toSock(ctx, owner(ctx, slow, 1), 'spectatorsUpdated', from).every((l) => l.data.spectators.length === 0)).toBe(true);
    // watching again starts plain: the client asks again
    expect((await spectate(ctx, back, slow)).snapshot.viewer).not.toHaveProperty('shoulder');
    watch(ctx, back, slow, other);

    // a reconnect: the old socket's watch goes with it; the new one is a member again and asks again
    await kill(ctx.io, back);
    expect(slow.shoulders.size).toBe(0);
    const again = newUser(ctx.io, ctx.log, name);
    hello(ctx, again);
    await tournamentHandlers.joinTournament(again, ctx.io, { tournamentId: ctx.t.tournamentId });
    expect(gameManager.getPlayerTournament(again.id)).toBe(ctx.t);
    expect((await spectate(ctx, again, slow)).snapshot.viewer).not.toHaveProperty('shoulder');
    expect(watch(ctx, again, slow, other)[0].data.snapshot.viewer.shoulder.hand).toEqual(seatHand(slow, other));
});

/** Play `game` on (bids, cards, the pauses between) until `pred`. */
async function advanceUntilStepping(ctx, game, pred) {
    for (let i = 0; i < 400 && !pred(); i++) {
        if (!game.resume) await step(ctx, game);
        await jest.advanceTimersByTimeAsync(200);
    }
    expect(pred()).toBe(true);
}

test('the own-seat rule is this table\'s: a player\'s second tab gets own_seat here, and is an ordinary watcher at the other table', async () => {
    const ctx = await round(302);
    const [here, there] = [ctx.slow, ctx.done];
    const name = here.seat(3).ownerUsername;
    const tab = newUser(ctx.io, ctx.log, name);
    hello(ctx, tab);
    await spectate(ctx, tab, here);
    const [no] = watch(ctx, tab, here, 1);
    expect([no.event, no.data.reason, no.data.ownPosition]).toEqual(['watchHandRefused', 'own_seat', 3]);
    expect(watch(ctx, tab, here, 3)[0].data.snapshot.viewer.shoulder.position).toBe(3);
    // its seat is at `here`: at the other table it may watch anybody
    await spectate(ctx, tab, there);
    expect(here.shoulders.size).toBe(0);
    for (const p of [1, 2, 3, 4]) expect(watch(ctx, tab, there, p)[0].data.snapshot.viewer.shoulder.position).toBe(p);
});

test('a client that never asks, and one without the cap, get what they got before', async () => {
    const ctx = await round(303);
    const { slow } = ctx;
    const quiet = newUser(ctx.io, ctx.log, 'st_quiet'); // the cap, but it never asks at a tournament table (shipped builds)
    hello(ctx, quiet);
    const old = newUser(ctx.io, ctx.log, 'st_old');
    hello(ctx, old, ['avatarUrl']);
    for (const s of [quiet, old]) expect((await spectate(ctx, s, slow)).snapshot.viewer).not.toHaveProperty('shoulder');
    expect(watch(ctx, old, slow, 1)).toEqual([]);
    const from = ctx.log.length;
    await advanceUntilStepping(ctx, slow, () => toSock(ctx, old, 'gameStart', from).length > 0);
    for (const s of [quiet, old]) {
        expect(toSock(ctx, s, 'gameStart', from)[0].data).not.toHaveProperty('shoulder');
        expect(toSock(ctx, s, 'assistHint', from)).toEqual([]);
        expect(toSock(ctx, s, 'spectatorsUpdated', from)).toEqual([]);
    }
});

test('/leave, the game\'s end and the next round\'s seating each end a watch', async () => {
    const ctx = await round(304);
    const { done, slow } = ctx;
    const [a, b] = await finish(ctx, done);
    for (const s of [a, b]) {
        tournamentHandlers.returnToTournament(s, ctx.io);
        await spectate(ctx, s, slow);
        watch(ctx, s, slow, 2);
    }
    expect(slow.shoulders.size).toBe(2);
    chatHandlers.chatMessage(a, ctx.io, { message: '/leave' });
    expect([...slow.shoulders.keys()]).toEqual([b.id]);
    await finish(ctx, slow);
    expect(slow.shoulders.size).toBe(0);
    await advanceUntil(() => ctx.t.phase === 'between_rounds', 1000, 60000);
    // b never went back to the lobby: it watches another tournament's table,
    // still playing when the next round seats it
    const others = await setupTournament(4, { io: ctx.io, log: ctx.log });
    for (const s of others.sockets) hello(ctx, s);
    const begun = tournamentHandlers.beginTournament(others.sockets[0], ctx.io);
    await advanceUntil(() => liveTables(others.t)[0]?.stage === Phase.BIDDING && !liveTables(others.t)[0].resume, 100, 120000);
    await begun;
    const [other] = liveTables(others.t);
    await spectate(ctx, b, other);
    expect(watch(ctx, b, other, 2)[0].data.snapshot.viewer.shoulder.hand).toEqual(seatHand(other, 2));
    for (const s of ctx.sockets) tournamentHandlers.tournamentReady(s, ctx.io);
    const next = tournamentHandlers.beginNextRound(creatorSocket(ctx), ctx.io);
    await advanceUntil(() => liveTables(ctx.t).length === 2 && liveTables(ctx.t).every((g) => g.stage === Phase.BIDDING && !g.resume), 100, 120000);
    await next;
    expect(other.isTerminal()).toBe(false);
    expect(liveTables(ctx.t).map((g) => g.gameId)).toContain(gameManager.playerGames.get(b.id));
    expect(gameManager.spectatorGames.has(b.id)).toBe(false);
    expect(other.isSpectator(b.id)).toBe(false);
    expect(other.shoulders.size).toBe(0);
    expect(shouldersInvariant(ctx.io, other)).toEqual([]);
    // nothing of the other table reaches b any more, its next deal included
    const from = ctx.log.length;
    await advanceUntilStepping(ctx, other, () => toSock(ctx, owner(ctx, other, 1), 'gameStart', from).length > 0);
    const after = ctx.log.slice(from);
    expect(after.some((l) => l.to === other.roomName)).toBe(true);
    expect(after.filter((l) => l.to === other.roomName && l.members.includes(b.id))).toEqual([]);
    expect([...toSock(ctx, b, 'gameStart', from), ...toSock(ctx, b, 'assistHint', from)]).toEqual([]);
    for (const g of liveTables(ctx.t)) {
        expect(g.shoulders.size).toBe(0);
        expect(shouldersInvariant(ctx.io, g)).toEqual([]);
    }
    expect(events(ctx.log, 'watchHandRefused')).toEqual([]);
});
