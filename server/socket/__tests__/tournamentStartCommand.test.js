/**
 * The host's /start in the tournament chat (tournamentHandlers.startCommand):
 * round 1 begins with the host and the ready members, so that one member who
 * never taps Ready cannot hold the tournament up.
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
const { gameLogger, socketLogger, authLogger, logger } = require('../../utils/logger');
const { events } = require('../../testUtils/gameDriver');
const { setupTournament, liveTables, advanceUntil } = require('../../testUtils/tournamentDriver');

let errorLogs;

beforeEach(() => {
    jest.useFakeTimers();
    mockDb.current = createMemoryDb({ users: [] });
    errorLogs = [];
    for (const l of [gameLogger, socketLogger, authLogger, logger]) {
        jest.spyOn(l, 'error').mockImplementation((msg, meta) => { errorLogs.push({ msg, meta }); });
        for (const level of ['warn', 'info', 'debug']) jest.spyOn(l, level).mockImplementation(() => {});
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
    expect(errorLogs).toEqual([]);
});

const say = (ctx, s, message) => tournamentHandlers.tournamentChat(s, ctx.io, { message });
const unready = (ctx, s) => tournamentHandlers.tournamentUnready(s, ctx.io);
const told = (ctx, s) => ctx.log.filter((l) => [s.id, `self:${s.id}`].includes(l.to) && l.event === 'tournamentMessage').map((l) => l.data.message);
const roomLines = (ctx) => events(ctx.log, 'tournamentMessage').filter((l) => l.to === ctx.t.roomName).map((l) => l.data.message);
const seated = (ctx) => liveTables(ctx.t).flatMap((g) => g.seatList()).map((s) => s.ownerUsername).filter(Boolean).sort();
const started = (ctx) => advanceUntil(() => liveTables(ctx.t).length > 0 && liveTables(ctx.t).every((g) => g.acceptsTurnInput()), 100, 120000);

test('round 1 begins with the host and the ready members; the one not ready stays in and sits out', async () => {
    const ctx = await setupTournament(6);
    const [host, , , , , idle] = ctx.sockets;
    unready(ctx, idle);
    unready(ctx, host); // the command is the host's ready
    // the button still waits for everyone
    await tournamentHandlers.beginTournament(host, ctx.io);
    expect(ctx.t.phase).toBe('lobby');

    say(ctx, host, ' /START ');
    await started(ctx);
    expect(ctx.t.phase).toBe('round_active');
    expect(ctx.t.currentRound).toBe(1);
    expect(seated(ctx)).toEqual(ctx.usernames.slice(0, 5).sort());
    expect(ctx.t.getPlayerByUsername(ctx.usernames[5])).toBeTruthy();
    expect(roomLines(ctx)).toContain(`${ctx.usernames[0]} started without waiting for ${ctx.usernames[5]}.`);
    expect(roomLines(ctx).some((l) => /\/start/i.test(l))).toBe(false); // never chat
});

test('with everyone ready it is a plain begin, with no line', async () => {
    const ctx = await setupTournament(4);
    say(ctx, ctx.sockets[0], '/start');
    await started(ctx);
    expect(seated(ctx)).toEqual([...ctx.usernames].sort());
    expect(roomLines(ctx).some((l) => /without waiting/.test(l))).toBe(false);
});

test('twice in a row starts one round', async () => {
    const ctx = await setupTournament(4);
    say(ctx, ctx.sockets[0], '/start');
    say(ctx, ctx.sockets[0], '/start');
    await started(ctx);
    expect(liveTables(ctx.t)).toHaveLength(1);
    expect(events(ctx.log, 'tournamentRoundStart')).toHaveLength(1);
});

test('refused, privately: not the host, nobody else ready, after round 1 began', async () => {
    const ctx = await setupTournament(4);
    const [host, guest] = ctx.sockets;
    say(ctx, guest, '/start');
    expect(told(ctx, guest)).toContain('Only the host can use /start.');
    for (const s of ctx.sockets.slice(1)) unready(ctx, s);
    say(ctx, host, '/start');
    expect(told(ctx, host)).toContain('Nobody else is ready yet.');
    await jest.advanceTimersByTimeAsync(3000);
    expect(ctx.t.phase).toBe('lobby');

    tournamentHandlers.tournamentReady(guest, ctx.io);
    say(ctx, host, '/start');
    await started(ctx);
    say(ctx, host, '/start');
    expect(told(ctx, host)).toContain('/start is for the first round. Use the Begin button for the next ones.');
});
