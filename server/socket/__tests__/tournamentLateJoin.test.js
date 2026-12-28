/**
 * Late arrivals at a running tournament (socket/tournamentLateJoin.js) through
 * the real handlers: joining between rounds and mid-round, the missed rounds'
 * scores, a bot's seat taken over at a live table, /join, and what stays
 * refused.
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
const chatHandlers = require('../chatHandlers');
const reconnectHandlers = require('../reconnectHandlers');
const lateJoin = require('../tournamentLateJoin');
const { teamScores } = require('../../game/missedRoundScore');
const profileHandlers = require('../profileHandlers');
const gameHandlers = require('../gameHandlers');
const clientInfo = require('../clientInfo');
const shoulderView = require('../shoulderView');
const gameCodec = require('../../game/persist/gameCodec');
const { validateSeats } = require('../../game/SeatState');
const { isFreeHelpGame } = require('../../game/assistState');
const { botController } = require('../../game/bot');
const { gameLogger, socketLogger, authLogger, logger } = require('../../utils/logger');
const { events } = require('../../testUtils/gameDriver');
const { kill, newUser, setupTournament, liveTables, creatorSocket, advanceUntil, playTournament } = require('../../testUtils/tournamentDriver');

// Whole rounds of bot play: over the default 5 s with coverage on CI
jest.setTimeout(60000);

const { LINES } = lateJoin;
let errorLogs;

beforeEach(() => {
    jest.useFakeTimers();
    process.env.BAB_FSM_CHECK = '1';
    process.env.BID_CLOCK = 'off';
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
    delete process.env.BAB_FSM_CHECK;
    delete process.env.BID_CLOCK;
    for (const id of Array.from(gameManager.games.keys())) gameManager.abortGame(id);
    for (const id of Array.from(gameManager.tournaments.keys())) gameManager.deleteTournament(id);
    jest.clearAllTimers();
    jest.useRealTimers();
    jest.restoreAllMocks();
    expect(errorLogs).toEqual([]);
});

const nameOf = (s) => gameManager.getUserBySocketId(s.id).username;
const to = (log, s, event) => log.filter((l) => [s.id, `self:${s.id}`].includes(l.to) && l.event === event).map((l) => l.data);
const linesTo = (log, s) => to(log, s, 'tournamentMessage').map((d) => d.message);
// A Join button; `rejoin` is what a client sends by itself on a reconnect
const rejoin = (ctx, s) => tournamentHandlers.joinTournament(s, ctx.io, { tournamentId: ctx.t.tournamentId });
const join = (ctx, s) => tournamentHandlers.joinTournament(s, ctx.io, { tournamentId: ctx.t.tournamentId, seat: true });
const botSeats = (g) => g.seatList().filter((s) => s.controller === 'bot');
const seatOf = (g, name) => g.seatList().find((s) => s.ownerUsername === name);
const late = (ctx, name = 'Mona') => newUser(ctx.io, ctx.log, name);

/** Begin round 1 and wait until a bid or play is open at every table. */
async function playing(ctx) {
    ctx.starting = tournamentHandlers.beginTournament(ctx.sockets[0], ctx.io);
    await advanceUntil(() => liveTables(ctx.t).length > 0 && liveTables(ctx.t).every((g) => g.acceptsTurnInput()), 100, 120000);
    await ctx.starting;
    return liveTables(ctx.t);
}

/** Every human's bot plays the round out. */
async function finishRound(ctx, sockets = ctx.sockets) {
    for (let i = 0; i < 800 && ctx.t.phase === 'round_active'; i++) {
        for (const g of liveTables(ctx.t)) {
            for (const seat of g.seatList()) {
                if (seat.controller !== 'human' || seat.presence !== 'connected') continue;
                const s = sockets.find((x) => x.id === seat.ownerSocketId);
                if (s) chatHandlers.chatMessage(s, ctx.io, { message: '/lazy' });
            }
        }
        await jest.advanceTimersByTimeAsync(5000);
    }
    expect(ctx.t.phase).not.toBe('round_active');
}

describe('mid-round, with a bot at a table', () => {
    test('the newcomer takes the bot\'s seat, opposite a person, cards and all', async () => {
        const ctx = await setupTournament(3);
        const [g] = await playing(ctx);
        const [bot] = botSeats(g);
        const hand = [...g.hands[bot.seatSocketId]];
        const oldBot = bot.bot;
        const mona = late(ctx);
        const mark = ctx.log.length;
        await join(ctx, mona);
        const log = ctx.log.slice(mark);

        const seat = seatOf(g, 'Mona');
        expect(seat).toMatchObject({ position: bot.position, controller: 'human', presence: 'connected', ownerSocketId: mona.id, bot: null, fromBot: true });
        expect(validateSeats(g)).toEqual([]);
        expect(gameManager.playerGames.get(mona.id)).toBe(g.gameId);
        expect(gameManager.playerGames.has(oldBot.socketId)).toBe(false);
        expect(botController.getBot(g.gameId, oldBot.socketId)).toBeFalsy();
        expect(g.hands[mona.id]).toEqual(hand);

        // The lobby, the assignment, then the table
        const mine = log.filter((l) => l.to === `self:${mona.id}`).map((l) => l.event);
        const order = ['tournamentJoined', 'tournamentGameAssignment', 'rejoinSuccess'].map((e) => mine.indexOf(e));
        expect(order.every((i) => i >= 0)).toBe(true);
        expect([...order].sort((a, b) => a - b)).toEqual(order);
        const carrier = to(log, mona, 'rejoinSuccess')[0];
        expect(carrier).toMatchObject({ gameId: g.gameId, isLazy: false, tournamentId: ctx.t.tournamentId });
        expect(carrier.snapshot.viewer).toMatchObject({ role: 'seat', position: bot.position });
        expect(carrier.snapshot.hand).toHaveLength(hand.length);

        // The table hears who sits there now
        expect(log.find((l) => l.to === g.roomName && l.event === 'playerActiveMode').data).toMatchObject({ position: bot.position, username: 'Mona', pic: 3 });
        expect(log.filter((l) => l.event === 'gameLogEntry').map((l) => l.data.message)).toContain(`Mona took over for ${oldBot.username}.`);

        // The round knows them: the pairings and the games list
        const entry = ctx.t.getCurrentRound().games.get(g.gameId);
        expect(entry.botCount).toBe(0);
        expect(entry.humanPlayers).toContain('Mona');
        const partner = g.seat(bot.position <= 2 ? bot.position + 2 : bot.position - 2).ownerUsername;
        expect(entry.teams.find((pair) => pair.includes('Mona'))).toContain(partner);
        expect(ctx.t.missesRound('Mona')).toBe(false);
        await jest.advanceTimersByTimeAsync(0);
        expect(mockDb.current.users.docs.find((d) => d.username === 'Mona')).toMatchObject({ activeGameId: g.gameId, activeTournamentId: ctx.t.tournamentId });
    });

    test('they play the seat: their bid counts, a drop and a rejoin keep it, and the score is theirs', async () => {
        const ctx = await setupTournament(3);
        const [g] = await playing(ctx);
        const mona = late(ctx);
        await join(ctx, mona);
        const { position } = seatOf(g, 'Mona');
        await advanceUntil(() => g.currentTurn === position && g.acceptsTurnInput() || (() => {
            const s = ctx.sockets.find((x) => x.id === g.seat(g.currentTurn)?.ownerSocketId);
            if (s && g.seat(g.currentTurn).controller === 'human') chatHandlers.chatMessage(s, ctx.io, { message: '/lazy' });
            return false;
        })(), 200, 120000);
        if (g.actionTypeForTurn() === 'bid') {
            await gameHandlers.playerBid(mona, ctx.io, { bid: '1', position });
            expect(g.playerBids[position - 1]).toBe('1');
        }
        await kill(ctx.io, mona);
        expect(g.seat(position).presence).toBe('grace');
        const back = late(ctx);
        await reconnectHandlers.rejoinGame(back, ctx.io, { gameId: g.gameId, username: 'Mona' });
        expect(g.seat(position)).toMatchObject({ controller: 'human', presence: 'connected', ownerSocketId: back.id });

        await finishRound(ctx, [...ctx.sockets, back]);
        const board = ctx.t.scoreboard;
        const partner = g.seat(position <= 2 ? position + 2 : position - 2)?.ownerUsername ?? ctx.t.rounds[0].games.get(g.gameId).teams.find((p) => p.includes('Mona')).find((n) => n !== 'Mona');
        expect(board.Mona.roundScores).toEqual(board[partner].roundScores);
        expect(board.Mona.roundDetails[0].missed).toBeUndefined();
    });

    test('the game stays a bot game for stats, history and /help', async () => {
        const ctx = await setupTournament(3);
        const [g] = await playing(ctx);
        await join(ctx, late(ctx));
        expect(botSeats(g)).toEqual([]);
        expect(isFreeHelpGame(g)).toBe(true);
        const records = [];
        const real = profileHandlers.buildGameEndRecord;
        jest.spyOn(profileHandlers, 'buildGameEndRecord').mockImplementation((...a) => { const r = real(...a); records.push(r); return r; });
        await finishRound(ctx, [...ctx.sockets, ...[...ctx.io.sockets.sockets.values()]]);
        const record = records[0] ?? mockDb.current.gameRecords.docs.find((d) => d.gameId === g.gameId);
        expect(record.statsDeltas.bucket).toBe('botStats');
        expect(record.plays).toBeUndefined();
        expect(record.botPlays).toBeTruthy();
    });

    test('a saved game keeps the mark, and one without it restores as before', async () => {
        const ctx = await setupTournament(3);
        const [g] = await playing(ctx);
        const before = gameCodec.serialize(g);
        expect(Object.values(before.state.seats).some((s) => 'fromBot' in s)).toBe(false);
        await join(ctx, late(ctx));
        const doc = JSON.parse(JSON.stringify(gameCodec.serialize(g)));
        const { position } = seatOf(g, 'Mona');
        expect(doc.state.seats[position].fromBot).toBe(true);
        const restored = gameCodec.hydrate(doc);
        const back = restored.game ?? restored;
        expect(back.seat(position)).toMatchObject({ ownerUsername: 'Mona', fromBot: true });
        expect(isFreeHelpGame(back)).toBe(true);
        back.terminate(null, 'ABORTED');
    });

    test('two late arrivals take two seats; the bot opposite a person goes first', async () => {
        const ctx = await setupTournament(1);
        const [g] = await playing(ctx);
        const me = seatOf(g, nameOf(ctx.sockets[0])).position;
        const mona = late(ctx, 'Mona');
        await join(ctx, mona);
        expect((seatOf(g, 'Mona').position - me + 4) % 4).toBe(2);
        await join(ctx, late(ctx, 'Nils'));
        await join(ctx, late(ctx, 'Olga'));
        expect(botSeats(g)).toEqual([]);
        expect(ctx.t.getCurrentRound().games.get(g.gameId).teams.flat()).toEqual(expect.arrayContaining(['Mona', 'Nils', 'Olga']));
        expect(ctx.t.getCurrentRound().games.get(g.gameId).teams.flat()).not.toContain(null);
    });

    test('on the bot\'s own turn the bot does not act any more and the newcomer does', async () => {
        const ctx = await setupTournament(3);
        const [g] = await playing(ctx);
        const { position } = botSeats(g)[0];
        await advanceUntil(() => {
            if (g.acceptsTurnInput() && g.currentTurn === position) return true;
            const seat = g.seat(g.currentTurn);
            const s = seat?.controller === 'human' && ctx.sockets.find((x) => x.id === seat.ownerSocketId);
            if (s && g.acceptsTurnInput()) chatHandlers.chatMessage(s, ctx.io, { message: '/lazy' });
            return false;
        }, 50, 120000);
        const turn = g.turnKey();
        const mona = late(ctx);
        await join(ctx, mona);
        await jest.advanceTimersByTimeAsync(20000);
        expect(g.turnKey()).toBe(turn);
        expect(g.hasTimer(`afk:${position}`)).toBe(true);
    });
});

describe('when there is no seat yet, or none at all', () => {
    test('during the round\'s announcement, countdown and draw they wait, then sit down', async () => {
        const ctx = await setupTournament(3);
        ctx.starting = tournamentHandlers.beginTournament(ctx.sockets[0], ctx.io);
        await advanceUntil(() => ctx.t.phase === 'round_active', 50, 10000);
        const mona = late(ctx);
        await join(ctx, mona);
        expect(gameManager.playerGames.has(mona.id)).toBe(false);
        await advanceUntil(() => gameManager.playerGames.has(mona.id), 200, 120000);
        await ctx.starting;
        const [g] = liveTables(ctx.t);
        expect(seatOf(g, 'Mona').fromBot).toBe(true);
    });

    test('full tables: told so, not seated, and the round gets one of its scores', async () => {
        const ctx = await setupTournament(4);
        await playing(ctx);
        const mona = late(ctx);
        await join(ctx, mona);
        expect(gameManager.playerGames.has(mona.id)).toBe(false);
        expect(linesTo(ctx.log, mona)).toContain(LINES.full);
        await finishRound(ctx);
        expect(ctx.t.getPlayerByUsername('Mona').lateThrough).toBe(1);
        expect(ctx.t.scoreboard.Mona.roundScores).toHaveLength(1);
        expect(teamScores(ctx.t.scoreboard, 1)).toContain(ctx.t.scoreboard.Mona.roundScores[0]);
        expect(ctx.t.scoreboard.Mona.roundDetails[0].missed).toBe(true);
    });
});

describe('between rounds', () => {
    test('the missed round is filled at once, they ready up and play the next one', async () => {
        const ctx = await setupTournament(4);
        await playing(ctx);
        await finishRound(ctx);
        const scores = teamScores(ctx.t.scoreboard, 1);
        const mona = late(ctx);
        await join(ctx, mona);
        const sent = to(ctx.log, mona, 'tournamentJoined')[0].scoreboard.find((r) => r.username === 'Mona').roundScores;
        expect(sent).toHaveLength(1);
        expect(scores).toContain(sent[0]);
        expect(linesTo(ctx.log, mona)).toContain(LINES.missed);
        expect(ctx.log.some((l) => l.to === ctx.t.roomName && l.event === 'tournamentMessage' && l.data.message === LINES.joined('Mona'))).toBe(true);
        expect(ctx.t.allPlayersReady()).toBe(false);
        for (const s of [...ctx.sockets, mona]) tournamentHandlers.tournamentReady(s, ctx.io);
        ctx.starting = tournamentHandlers.beginNextRound(creatorSocket(ctx), ctx.io);
        await advanceUntil(() => liveTables(ctx.t).length === 2 && liveTables(ctx.t).every((g) => g.entrants === null), 100, 120000);
        await ctx.starting;
        expect(liveTables(ctx.t).some((g) => seatOf(g, 'Mona'))).toBe(true);
    });

    test('several missed rounds each get a score of their own round', async () => {
        const ctx = await setupTournament(4);
        let mona;
        await playTournament(ctx, {
            round: async (r) => {
                if (r !== 3) return;
                mona = late(ctx);
                await join(ctx, mona);
                const mine = ctx.t.scoreboard.Mona.roundScores;
                expect(mine).toHaveLength(2);
                mine.forEach((score, i) => expect(teamScores(ctx.t.scoreboard, i + 1)).toContain(score));
                expect(ctx.t.scoreboard.Mona.totalScore).toBe(mine[0] + mine[1]);
                ctx.sockets.push(mona);
            },
        });
        expect(ctx.t.phase).toBe('complete');
        expect(ctx.t.scoreboard.Mona.roundScores).toHaveLength(4);
        expect(ctx.t.scoreboard.Mona.roundScores.every((n) => typeof n === 'number')).toBe(true);
        // Over: nobody new
        const nils = late(ctx, 'Nils');
        await join(ctx, nils);
        expect(to(ctx.log, nils, 'serverError').map((d) => d.message)).toEqual(['Tournament is not accepting players']);
    }, 30000);
});

describe('members and spectators', () => {
    test('a spectator is told about /join; typing it joins and seats them, and is never chat', async () => {
        const ctx = await setupTournament(3);
        const [g] = await playing(ctx);
        const mona = late(ctx);
        tournamentHandlers.spectateTournament(mona, ctx.io, { tournamentId: ctx.t.tournamentId });
        expect(linesTo(ctx.log, mona)).toContain(LINES.hintJoin);
        const stored = ctx.t.messages.length;
        tournamentHandlers.tournamentChat(mona, ctx.io, { message: ' /JOIN ' });
        await jest.advanceTimersByTimeAsync(10);
        expect(ctx.t.isSpectator(mona.id)).toBe(false);
        expect(seatOf(g, 'Mona')).toBeTruthy();
        expect(ctx.t.messages).toHaveLength(stored);
    });

    test('a client with the cap gets no line about /join', async () => {
        const ctx = await setupTournament(3);
        await playing(ctx);
        const mona = late(ctx);
        mona.data = { ...(mona.data || {}), client: { caps: ['lateJoin'] } };
        tournamentHandlers.spectateTournament(mona, ctx.io, { tournamentId: ctx.t.tournamentId });
        expect(linesTo(ctx.log, mona)).not.toContain(LINES.hintJoin);
    });

    test('a member who missed the start is not seated by coming back, only by asking', async () => {
        const ctx = await setupTournament(4);
        await playing(ctx);
        await finishRound(ctx);
        const [host, b, c, d] = ctx.sockets;
        const name = nameOf(d);
        await kill(ctx.io, d);
        for (const s of [host, b, c]) tournamentHandlers.tournamentReady(s, ctx.io);
        ctx.starting = tournamentHandlers.beginNextRound(creatorSocket(ctx), ctx.io);
        await advanceUntil(() => liveTables(ctx.t).length > 0 && liveTables(ctx.t).every((g) => g.acceptsTurnInput()), 100, 120000);
        await ctx.starting;
        const [g] = liveTables(ctx.t);
        const back = late(ctx, name);
        await rejoin(ctx, back);
        expect(gameManager.playerGames.has(back.id)).toBe(false);
        expect(linesTo(ctx.log, back)).toContain(LINES.hintSeat);
        await join(ctx, back);
        expect(seatOf(g, name)).toMatchObject({ ownerSocketId: back.id, fromBot: true });
        // Asking again changes nothing
        await join(ctx, back);
        expect(linesTo(ctx.log, back)).toContain(LINES.already);
    });

    test('a member who left their table for good this round gets no second seat', async () => {
        const ctx = await setupTournament(3);
        const [g] = await playing(ctx);
        const s = ctx.sockets[1];
        chatHandlers.chatMessage(s, ctx.io, { message: '/leave' });
        tournamentHandlers.returnToTournament(s, ctx.io, {});
        tournamentHandlers.tournamentChat(s, ctx.io, { message: '/join' });
        await jest.advanceTimersByTimeAsync(10);
        expect(botSeats(g)).toHaveLength(1);
        expect(linesTo(ctx.log, s)).toContain(LINES.already);
    });

    test('somebody at another table or in a lobby is still refused', async () => {
        const a = await setupTournament(3);
        const b = await setupTournament(3, { io: a.io, log: a.log });
        await playing(a);
        await join(a, b.sockets[1]);
        expect(to(a.log, b.sockets[1], 'serverError').map((d) => d.message)).toEqual(['Already in a tournament']);
        expect(events(a.log, 'rejoinSuccess')).toEqual([]);
    });
});

describe('what a reconnect, a leave or a look at the cards must not give', () => {
    /** Mona watches the tournament, then the table, then `position`'s hand. */
    function watching(ctx, g, position) {
        const mona = late(ctx);
        clientInfo.handle(mona, ctx.io, { client: 'web', version: '1', caps: ['shoulderView', 'lateJoin'] });
        tournamentHandlers.spectateTournament(mona, ctx.io, { tournamentId: ctx.t.tournamentId });
        tournamentHandlers.spectateTournamentGame(mona, ctx.io, { gameId: g.gameId });
        shoulderView.watchHand(mona, ctx.io, { gameId: g.gameId, position });
        expect(to(ctx.log, mona, 'stateSnapshot').at(-1).snapshot.viewer.shoulder.hand.length).toBeGreaterThan(0);
        return mona;
    }

    test('somebody who dropped out of the waiting lobby is a member again, with no seat until they ask', async () => {
        const ctx = await setupTournament(4);
        const d = ctx.sockets[3];
        const name = nameOf(d);
        await kill(ctx.io, d);
        const [g] = await playing(ctx);
        const back = late(ctx, name);
        await rejoin(ctx, back);
        expect(ctx.t.getPlayerByUsername(name)).toBeTruthy();
        expect(gameManager.playerGames.has(back.id)).toBe(false);
        expect(linesTo(ctx.log, back)).toContain(LINES.hintSeat);
        await join(ctx, back);
        expect(seatOf(g, name)).toMatchObject({ ownerSocketId: back.id });
    });

    test('Join by a member who had dropped asks for a seat as well', async () => {
        const ctx = await setupTournament(4);
        await playing(ctx);
        await finishRound(ctx);
        const d = ctx.sockets[3];
        const name = nameOf(d);
        await kill(ctx.io, d);
        for (const s of ctx.sockets.slice(0, 3)) tournamentHandlers.tournamentReady(s, ctx.io);
        ctx.starting = tournamentHandlers.beginNextRound(creatorSocket(ctx), ctx.io);
        await advanceUntil(() => liveTables(ctx.t).length > 0 && liveTables(ctx.t).every((g) => g.acceptsTurnInput()), 100, 120000);
        await ctx.starting;
        const back = late(ctx, name);
        await join(ctx, back);
        expect(seatOf(liveTables(ctx.t)[0], name)).toMatchObject({ ownerSocketId: back.id });
    });

    test('who has seen another seat\'s cards sits down at the next deal, not in this one', async () => {
        const ctx = await setupTournament(3);
        const [g] = await playing(ctx);
        const [bot] = botSeats(g);
        const deal = g.dealSeq;
        const mona = watching(ctx, g, (bot.position % 4) + 1);
        await join(ctx, mona);
        expect(gameManager.playerGames.has(mona.id)).toBe(false);
        expect(linesTo(ctx.log, mona)).toContain(LINES.nextHand);
        // Their watch is over, or the next deal would show them the hand again
        expect(g.shoulders.has(mona.id)).toBe(false);
        for (const s of ctx.sockets) chatHandlers.chatMessage(s, ctx.io, { message: '/lazy' });
        await advanceUntil(() => gameManager.playerGames.has(mona.id), 500, 600000);
        expect(g.dealSeq).toBe(deal + 1);
        expect(seatOf(g, 'Mona')).toMatchObject({ position: bot.position, controller: 'human' });
        expect(linesTo(ctx.log, mona).filter((l) => l === LINES.nextHand)).toHaveLength(1);
    });

    test('who has seen only the bot\'s own cards takes its seat at once', async () => {
        const ctx = await setupTournament(3);
        const [g] = await playing(ctx);
        const mona = watching(ctx, g, botSeats(g)[0].position);
        await join(ctx, mona);
        expect(seatOf(g, 'Mona')).toMatchObject({ ownerSocketId: mona.id });
    });

    test('with every card of the last hand played there is no seat to take', async () => {
        const ctx = await setupTournament(3);
        const [g] = await playing(ctx);
        expect(lateJoin.openSeats(ctx.t)).toHaveLength(1);
        const { currentHand, _stage, handStats } = g;
        Object.assign(g, { currentHand: 13, _stage: 'HAND_RESOLVING', handStats: { ...handStats, totalHands: 12 } });
        expect(lateJoin.openSeats(ctx.t)).toEqual([]);
        Object.assign(g, { _stage: 'TRICK_RESOLVING', cardIndex: 52 });
        expect(lateJoin.openSeats(ctx.t)).toEqual([]);
        Object.assign(g, { cardIndex: 48 });
        expect(lateJoin.openSeats(ctx.t)).toHaveLength(1);
        Object.assign(g, { currentHand, _stage, handStats, cardIndex: 0 });
    });

    test('leaving a losing table and joining again keeps the losing score', async () => {
        const ctx = await setupTournament(6);
        await playing(ctx);
        // A table with bots, where the leaver's partner is one
        const g = liveTables(ctx.t).find((x) => botSeats(x).length > 0);
        const mate = (s) => g.seat(s.position <= 2 ? s.position + 2 : s.position - 2);
        const mine = g.seatList().find((s) => s.controller === 'human' && mate(s).controller === 'bot');
        const s = ctx.sockets.find((x) => x.id === mine.ownerSocketId);
        const name = nameOf(s);
        g.score[mine.position % 2 ? 'team1' : 'team2'] = -5000;
        await tournamentHandlers.leaveTournament(s, ctx.io);
        await finishRound(ctx, ctx.sockets.filter((x) => x !== s));
        const row = () => ctx.t.scoreboard[name];
        expect(row().roundScores[0]).toBeLessThan(-3000);
        expect(row().roundDetails[0]).toMatchObject({ left: true });
        const again = late(ctx, name);
        await join(ctx, again);
        expect(row().roundScores).toHaveLength(1);
        expect(row().roundScores[0]).toBeLessThan(-3000);
        // It is their own score: whoever arrives late gets one of the others'
        const mona = late(ctx);
        await join(ctx, mona);
        const others = ctx.usernames.filter((u) => u !== name).map((u) => ctx.t.scoreboard[u].roundScores[0]);
        expect(others).toContain(ctx.t.scoreboard.Mona.roundScores[0]);
    });
});

describe('the newcomer\'s client and the host', () => {
    test('a watcher who joins is told they are no spectator any more, also back from the table', async () => {
        const ctx = await setupTournament(3);
        await playing(ctx);
        const mona = late(ctx);
        tournamentHandlers.spectateTournament(mona, ctx.io, { tournamentId: ctx.t.tournamentId });
        await tournamentHandlers.tournamentChat(mona, ctx.io, { message: '/join' });
        await jest.advanceTimersByTimeAsync(10);
        await finishRound(ctx, [...ctx.sockets, mona]);
        await tournamentHandlers.returnToTournament(mona, ctx.io, {});
        expect(to(ctx.log, mona, 'tournamentJoined').map((d) => d.isSpectator)).toEqual([true, false, false]);
        const watcher = late(ctx, 'Nils');
        tournamentHandlers.spectateTournament(watcher, ctx.io, { tournamentId: ctx.t.tournamentId });
        await tournamentHandlers.returnToTournament(watcher, ctx.io, {});
        expect(to(ctx.log, watcher, 'tournamentJoined').at(-1)).not.toHaveProperty('isSpectator');
    });

    test('with everybody else gone the newcomer is the host, until the host is back', async () => {
        const ctx = await setupTournament(1);
        await playing(ctx);
        const host = nameOf(ctx.sockets[0]);
        await kill(ctx.io, ctx.sockets[0]);
        expect(ctx.t.creatorUsername).toBe(host);
        const mona = late(ctx);
        await join(ctx, mona);
        expect(ctx.t.createdBy).toBe(mona.id);
        await rejoin(ctx, late(ctx, host));
        expect(ctx.t.creatorUsername).toBe(host);
    });

    test('round 1 that could not start gives whoever joined meanwhile the waiting lobby again', async () => {
        const ctx = await setupTournament(1);
        ctx.starting = tournamentHandlers.beginTournament(ctx.sockets[0], ctx.io);
        await advanceUntil(() => ctx.t.phase === 'round_active', 50, 10000);
        const mona = late(ctx);
        await join(ctx, mona);
        const watcher = late(ctx, 'Nils');
        tournamentHandlers.spectateTournament(watcher, ctx.io, { tournamentId: ctx.t.tournamentId });
        await kill(ctx.io, ctx.sockets[0]);
        await advanceUntil(() => ctx.t.phase === 'lobby', 100, 60000);
        await ctx.starting;
        expect(to(ctx.log, mona, 'tournamentJoined').at(-1)).toMatchObject({ phase: 'lobby', isSpectator: false });
        expect(to(ctx.log, watcher, 'tournamentJoined').at(-1)).toMatchObject({ phase: 'lobby', isSpectator: true });
    });
});
