/**
 * The lobby of a finished tournament stays open, chat included, while a
 * member is still in it (owner 2026-12-31): from 10 minutes up to 2 hours
 * after the finish (tournamentHandlers.scheduleTournamentCleanup).
 */

'use strict';

const { createMemoryDb } = require('../../testUtils/memoryDb');

const mockDb = { current: null };
jest.mock('../../database', () => ({
    getUsersCollection: () => mockDb.current.users,
    getGameRecordsCollection: () => mockDb.current.gameRecords,
    getReportsCollection: () => mockDb.current.reports,
}));

const gameManager = require('../../game/GameManager');
const tournamentHandlers = require('../tournamentHandlers');
const { joinMainRoom } = require('../mainRoomHandlers');
const { gameLogger, socketLogger, authLogger, logger } = require('../../utils/logger');
const { events } = require('../../testUtils/gameDriver');
const { kill, setupTournament } = require('../../testUtils/tournamentDriver');

const MIN = 60 * 1000;
const { RESULTS_MAX_MS, RESULTS_CLOSED_LINE } = tournamentHandlers;

beforeEach(() => {
    jest.useFakeTimers();
    mockDb.current = createMemoryDb({ users: [] });
    for (const l of [gameLogger, socketLogger, authLogger, logger]) {
        for (const level of ['error', 'warn', 'info', 'debug']) jest.spyOn(l, level).mockImplementation(() => {});
    }
});

afterEach(() => {
    for (const id of Array.from(gameManager.tournaments.keys())) gameManager.deleteTournament(id);
    tournamentHandlers._resetCleanupTimersForTests();
    jest.clearAllTimers();
    jest.useRealTimers();
    jest.restoreAllMocks();
});

async function finished(n) {
    const ctx = await setupTournament(n);
    await tournamentHandlers.finishTournament(ctx.io, ctx.t);
    expect(ctx.t.phase).toBe('complete');
    return ctx;
}
const open = (ctx) => gameManager.getTournamentById(ctx.t.tournamentId) === ctx.t;
const lines = (ctx) => events(ctx.log, 'tournamentMessage').map((l) => l.data.message);

test('open while somebody is in it, and chat works; closed at 2 hours with a line', async () => {
    const ctx = await finished(3);
    await jest.advanceTimersByTimeAsync(90 * MIN);
    expect(open(ctx)).toBe(true);
    tournamentHandlers.tournamentChat(ctx.sockets[1], ctx.io, { message: 'great games' });
    expect(lines(ctx)).toContain('great games');
    await jest.advanceTimersByTimeAsync(RESULTS_MAX_MS - 91 * MIN);
    expect(open(ctx)).toBe(true);
    expect(lines(ctx)).not.toContain(RESULTS_CLOSED_LINE);
    await jest.advanceTimersByTimeAsync(MIN);
    expect(open(ctx)).toBe(false);
    expect(lines(ctx)).toContain(RESULTS_CLOSED_LINE);
});

test('one goes to the main room and one drops: open for the last one, gone when they go too', async () => {
    const ctx = await finished(3);
    joinMainRoom(ctx.sockets[0], ctx.io);
    await kill(ctx.io, ctx.sockets[1]);
    await jest.advanceTimersByTimeAsync(30 * MIN);
    expect(open(ctx)).toBe(true);
    joinMainRoom(ctx.sockets[2], ctx.io);
    await jest.advanceTimersByTimeAsync(MIN);
    expect(open(ctx)).toBe(false);
});
