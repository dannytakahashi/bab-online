/**
 * The tournament host who drops gets the role back on their return (owner
 * 2026-12-25), through the real handlers with stub sockets: someone covers
 * meanwhile. In the lobby, between rounds and at a table; also when whoever
 * covers drops or leaves. Not after leaving, nor after an idle hand-off.
 */

const { createMemoryDb } = require('../../testUtils/memoryDb');

const mockDb = { current: null };
jest.mock('../../database', () => ({
    getUsersCollection: () => mockDb.current.users,
    getGameRecordsCollection: () => mockDb.current.gameRecords,
    getReportsCollection: () => mockDb.current.reports,
}));

const gameManager = require('../../game/GameManager');
const tournamentHandlers = require('../tournamentHandlers');
const reconnectHandlers = require('../reconnectHandlers');
const liveness = require('../tournamentLiveness');
const { Phase } = require('../../game/GamePhase');
const { gameLogger, socketLogger, authLogger, logger } = require('../../utils/logger');
const { events } = require('../../testUtils/gameDriver');
const { kill, newUser, setupTournament, liveTables, creatorSocket, advanceUntil } = require('../../testUtils/tournamentDriver');

beforeEach(() => {
    jest.useFakeTimers();
    mockDb.current = createMemoryDb({ users: [] });
    for (const l of [gameLogger, socketLogger, authLogger, logger]) {
        for (const m of ['error', 'info', 'debug', 'warn']) jest.spyOn(l, m).mockImplementation(() => {});
    }
    jest.spyOn(console, 'log').mockImplementation(() => {});
    jest.spyOn(console, 'error').mockImplementation(() => {});
});

afterEach(() => {
    for (const id of Array.from(gameManager.games.keys())) gameManager.abortGame(id);
    for (const id of Array.from(gameManager.tournaments.keys())) gameManager.deleteTournament(id);
    jest.clearAllTimers();
    jest.useRealTimers();
    jest.restoreAllMocks();
});

/** What the room was told about the host, in order (null: nothing about it). */
const hostNews = (ctx) => events(ctx.log, 'tournamentPlayerLeft').map((l) => l.data.newCreator);

/** `username` on a new socket, joining the tournament as the clients do after a sign-in. */
async function rejoin(ctx, username) {
    const s = newUser(ctx.io, ctx.log, username);
    await tournamentHandlers.joinTournament(s, ctx.io, { tournamentId: ctx.t.tournamentId });
    return s;
}

function betweenRounds(ctx) {
    ctx.t.startRound(1);
    ctx.t.completeRound();
    expect(ctx.t.phase).toBe('between_rounds');
}

describe.each([
    ['in the lobby', () => {}],
    ['between rounds', betweenRounds],
])('%s', (_label, enter) => {
    test('the host drops, the next member covers, the host returns and has the role again; the room is told each time', async () => {
        const ctx = await setupTournament(3);
        enter(ctx);
        const [host, cover] = ctx.usernames;
        await kill(ctx.io, ctx.sockets[0]);
        expect(ctx.t.creatorUsername).toBe(cover);
        const s = await rejoin(ctx, host);
        expect(ctx.t.creatorUsername).toBe(host);
        expect(ctx.t.createdBy).toBe(s.id);
        expect(ctx.t.hostAway).toBeNull();
        expect(hostNews(ctx)).toEqual([cover, host]);
        const last = events(ctx.log, 'tournamentPlayerLeft').pop();
        expect(last.to).toBe(ctx.t.roomName);
        expect(last.data).not.toHaveProperty('username'); // nobody left
        expect(last.data.players.filter((p) => p.isCreator).map((p) => p.username)).toEqual([host]);
        // The returning host's own state already names them
        expect(events(ctx.log, 'tournamentJoined').pop().data.creatorUsername).toBe(host);
        // The controls follow: whoever covered is refused
        await tournamentHandlers.cancelTournament(ctx.sockets[1], ctx.io);
        expect(gameManager.getTournamentById(ctx.t.tournamentId)).toBe(ctx.t);
        await tournamentHandlers.cancelTournament(s, ctx.io);
        expect(gameManager.getTournamentById(ctx.t.tournamentId)).toBeNull();
    });

    test('whoever covers drops too: the first host still gets it; the cover does not', async () => {
        const ctx = await setupTournament(4);
        enter(ctx);
        const [host, cover, third] = ctx.usernames;
        await kill(ctx.io, ctx.sockets[0]);
        await kill(ctx.io, ctx.sockets[1]);
        expect(ctx.t.creatorUsername).toBe(third);
        await rejoin(ctx, cover);
        expect(ctx.t.creatorUsername).toBe(third);
        await rejoin(ctx, host);
        expect(ctx.t.creatorUsername).toBe(host);
    });

    test('whoever covers leaves: the same', async () => {
        const ctx = await setupTournament(4);
        enter(ctx);
        await kill(ctx.io, ctx.sockets[0]);
        await tournamentHandlers.leaveTournament(ctx.sockets[1], ctx.io);
        expect(ctx.t.creatorUsername).toBe(ctx.usernames[2]);
        await rejoin(ctx, ctx.usernames[0]);
        expect(ctx.t.creatorUsername).toBe(ctx.usernames[0]);
    });

    test('another member dropping and returning moves nothing', async () => {
        const ctx = await setupTournament(3);
        enter(ctx);
        await kill(ctx.io, ctx.sockets[2]);
        await rejoin(ctx, ctx.usernames[2]);
        expect(ctx.t.creatorUsername).toBe(ctx.usernames[0]);
        expect(hostNews(ctx)).toEqual([null]);
    });

    test('a host the idle rule replaced stays a member after a drop', async () => {
        const ctx = await setupTournament(3);
        enter(ctx);
        for (const s of ctx.sockets.slice(1)) tournamentHandlers.tournamentReady(s, ctx.io);
        tournamentHandlers.tournamentUnready(ctx.sockets[0], ctx.io);
        await jest.advanceTimersByTimeAsync(liveness.HOST_IDLE_MS + 1);
        expect(ctx.t.creatorUsername).toBe(ctx.usernames[1]);
        await kill(ctx.io, ctx.sockets[0]);
        await rejoin(ctx, ctx.usernames[0]);
        expect(ctx.t.creatorUsername).toBe(ctx.usernames[1]);
    });
});

test('a host who LEFT the lobby and joins again is a plain member', async () => {
    const ctx = await setupTournament(3);
    await tournamentHandlers.leaveTournament(ctx.sockets[0], ctx.io);
    await tournamentHandlers.joinTournament(ctx.sockets[0], ctx.io, { tournamentId: ctx.t.tournamentId });
    expect(ctx.t.getPlayerByUsername(ctx.usernames[0])).not.toBeNull();
    expect(ctx.t.creatorUsername).toBe(ctx.usernames[1]);
});

test('at a table: the host drops mid-round and rejoins their seat; host again', async () => {
    const ctx = await setupTournament(4);
    const starting = tournamentHandlers.beginTournament(creatorSocket(ctx), ctx.io);
    await advanceUntil(() => liveTables(ctx.t).length > 0 && liveTables(ctx.t).every((g) => g.stage === Phase.BIDDING), 100, 120000);
    await starting;
    const [g] = liveTables(ctx.t);
    const [host, cover] = ctx.usernames;
    await kill(ctx.io, ctx.sockets[0]);
    expect(ctx.t.creatorUsername).toBe(cover);
    const s = newUser(ctx.io, ctx.log, host);
    await reconnectHandlers.rejoinGame(s, ctx.io, { gameId: g.gameId, username: host });
    expect(ctx.t.createdBy).toBe(s.id);
    expect(hostNews(ctx)).toEqual([cover, host]);
});

test('everyone drops at once: the first one back covers, announced; the host takes over on their return (returnToTournament too)', async () => {
    const ctx = await setupTournament(3);
    ctx.t.startRound(1);
    ctx.t.addGameToRound('g-running', ctx.usernames, 1); // a running game keeps the tournament
    for (const s of [...ctx.sockets].reverse()) await kill(ctx.io, s);
    expect(ctx.t.creatorUsername).toBe(ctx.usernames[0]);
    await rejoin(ctx, ctx.usernames[2]);
    expect(ctx.t.creatorUsername).toBe(ctx.usernames[2]);
    const s = newUser(ctx.io, ctx.log, ctx.usernames[0]);
    tournamentHandlers.returnToTournament(s, ctx.io, {});
    expect(ctx.t.createdBy).toBe(s.id);
    expect(hostNews(ctx).slice(-2)).toEqual([ctx.usernames[2], ctx.usernames[0]]);
});
