/**
 * Late arrivals at a running tournament (owner 2026-12-26): somebody new may
 * join until its rounds are over (TournamentState.acceptsPlayers). Each round
 * they missed gets a random score of that round, the best and worst fifth
 * left out (scoreRoundsBefore, game/missedRoundScore.js), and
 * while a round is played they take a bot's seat over at one of its tables,
 * when there is one: `takeSeat`, then seatLifecycle.takeBotSeat. The seat's
 * team score is theirs.
 *
 * Who gets a seat:
 *   - whoever asks for one: joinTournament {seat: true} (the clients' Join
 *     and Take a Bot's Seat buttons) or the chat line /join, somebody new
 *     and a member at no table of this round (dropped or not ready when it
 *     began) alike.
 *   - never by a plain joinTournament: every client sends it by itself when
 *     it reconnects with the tournament's lobby on screen, and a phone that
 *     wakes up in a pocket must not replace a bot that plays. Somebody who
 *     dropped out of the waiting lobby is a member again by it, no more.
 * Never somebody who has or had a seat in this round (missesRound), and not
 * at a table where they have seen another seat's cards of this deal
 * (shoulderView.sawOtherHand): from the next deal on.
 *
 * A client without the clientHello cap `lateJoin` has no button for either;
 * it is told about /join in a private system line (`hint`).
 */

'use strict';

const gameManager = require('../game/GameManager');
const { Phase } = require('../game/GamePhase');
const { Controller } = require('../game/SeatState');
const { HAND_PROGRESSION } = require('../game/rules');
const restoreGame = require('../game/persist/restoreGame');
const { socketLogger } = require('../utils/logger');
const clientInfo = require('./clientInfo');
const shoulderView = require('./shoulderView');

/** A table before its deal has no seat to take yet: look again this much later. */
const RETRY_MS = 1000;
const COMMAND = '/join';

const LINES = Object.freeze({
    joined: (name) => `${name} joined the tournament.`,
    missed: 'Each round you missed gets a random score from that round, leaving out the highest and lowest.',
    full: 'Every seat is taken this round. You play from the next round.',
    nextHand: 'You have seen cards at that table, so you take the bot\'s seat when the next hand is dealt.',
    fullLast: 'Every seat is taken, and this is the last round.',
    hintJoin: 'Want to play? Type /join here to join the tournament.',
    hintSeat: 'A bot is playing at one of the tables. Type /join here to take its seat.',
    already: 'You are already in this tournament.',
    over: 'This tournament is not taking new players any more.',
});

// Stages with cards on the table, or about to be: a seat can change hands
const SEATABLE = new Set([Phase.DEALING, Phase.BIDDING, Phase.REDEAL, Phase.PLAYING, Phase.TRICK_RESOLVING, Phase.HAND_RESOLVING]);

const isCommand = (message) => typeof message === 'string' && message.trim().toLowerCase() === COMMAND;

/** A private system line (never stored). */
function tell(socket, line) {
    socket.emit('tournamentMessage', require('./tournamentLiveness').systemLine(line));
}

/** The current round's live tables. */
function tables(t) {
    const round = t.phase === 'round_active' ? t.getCurrentRound() : null;
    if (!round) return [];
    return [...round.games.keys()]
        .filter((id) => gameManager.tournamentGames.get(id) === t.tournamentId)
        .map((id) => gameManager.getGameById(id))
        .filter((g) => g && !g.isTerminal());
}

const handsLeft = (game) => HAND_PROGRESSION.length - (game.handStats?.totalHands ?? 0);

const lastHand = (game) => game.currentHand === HAND_PROGRESSION[HAND_PROGRESSION.length - 1];

/** Is every card played? The last hand's closing pause, scored after it (totalHands follows then). */
const playedOut = (game) => handsLeft(game) < 1 || (lastHand(game) &&
    (game.stage === Phase.HAND_RESOLVING ||
     (game.stage === Phase.TRICK_RESOLVING && game.cardIndex >= game.currentHand * game.seatCount)));

/** Can a seat at `game` change hands now? */
const ready = (game) => SEATABLE.has(game.stage) && !game.isSuspended && !game.frozen && !restoreGame.isGated(game);

/**
 * The bots' seats to take now, best first: opposite a person before opposite
 * another bot, then the table with the most hands left. For `username`: no
 * seat where they have seen another seat's cards of this deal.
 * @returns {Array<{game: GameState, pos: number, partner: string|null}>}
 */
function openSeats(t, username = null) {
    const out = [];
    for (const game of tables(t)) {
        if (!ready(game) || playedOut(game)) continue;
        for (const s of game.seatList()) {
            if (s.controller !== Controller.BOT || shoulderView.sawOtherHand(game, username, s.position)) continue;
            out.push({ game, pos: s.position, partner: game.seat(s.position <= 2 ? s.position + 2 : s.position - 2)?.ownerUsername ?? null });
        }
    }
    return out.sort((a, b) => (b.partner !== null) - (a.partner !== null) || handsLeft(b.game) - handsLeft(a.game));
}

/** The tables with a bot's seat `username` may take only from the next deal on. */
function seenTables(t, username) {
    return tables(t).filter((g) => ready(g) && !lastHand(g) &&
        g.seatList().some((s) => s.controller === Controller.BOT && shoulderView.sawOtherHand(g, username, s.position)));
}

/** Is a seat possible in a moment: the round is starting, or a table has not dealt yet? */
function soon(t) {
    if (t.phase === 'starting') return true;
    if (t.phase !== 'round_active') return false;
    // The round is announced and its tables come next
    if (t.getCurrentRound().games.size === 0) return true;
    return tables(t).some((g) => !ready(g) && !playedOut(g));
}

/**
 * The round's tables as they are now, to the tournament's room: once they
 * exist (the lobby lists them to whoever is not at one: spectators, a member
 * sitting the round out) and when a bot's seat changes hands.
 */
function sendGames(io, t) {
    t.broadcast(io, 'tournamentGames', { activeGames: t.getActiveGames(), ...t.pairingsField() });
}

/** Round start: every table exists. */
function tablesSet(io, t) {
    sendGames(io, t);
    for (const [socketId, member] of t.players) {
        const socket = member.connected !== false ? io.sockets.sockets.get(socketId) : null;
        if (socket) hint(t, socket, member.username);
    }
}

/**
 * Seat member `username` of `t` for a bot, now or as soon as the round's
 * tables are dealt; told when there is no seat to take.
 */
async function takeSeat(io, t, username) {
    const { getUserProfilePic } = require('./profileHandlers');
    const pic = await getUserProfilePic(username);
    look(io, t, username, pic);
}

/**
 * One look for a seat (synchronous, so nobody else can take it in between).
 * `told`: the line about the next hand is out.
 */
function look(io, t, username, pic, told = false) {
    if (t.retired || t.frozen || gameManager.getTournamentById(t.tournamentId) !== t) return;
    const member = t.getPlayerByUsername(username);
    const socket = member && member.connected !== false ? io.sockets.sockets.get(member.socketId) : null;
    // Gone meanwhile, or seated by the round's own start
    if (!socket || gameManager.playerGames.has(socket.id)) return;
    if (t.phase !== 'starting' && !t.missesRound(username)) return;
    const [open] = openSeats(t, username);
    if (open) {
        seat(io, t, socket, username, pic, open);
        return;
    }
    const seen = seenTables(t, username);
    if (seen.length > 0) {
        if (!told) tell(socket, LINES.nextHand);
        // Still watching a hand there: the next deal would show them it again
        for (const game of seen) {
            if (game.shoulders.has(socket.id)) shoulderView.watchHand(socket, io, { gameId: game.gameId, position: null });
        }
    }
    if (seen.length > 0 || soon(t)) {
        t.setTimer(`lateSeat:${username}`, RETRY_MS, () => look(io, t, username, pic, told || seen.length > 0));
        return;
    }
    tell(socket, t.currentRound >= t.totalRounds ? LINES.fullLast : LINES.full);
}

function seat(io, t, socket, username, pic, { game, pos, partner }) {
    const avatarStore = require('../avatar/avatarStore');
    if (avatarStore.available() && typeof pic === 'string' && pic.startsWith('data:image')) {
        (game.avatarVersions ??= new Map()).set(username, avatarStore.versionOf(pic));
    }
    // As at a round's start: the clients set the table's tournament from it
    socket.emit('tournamentGameAssignment', { gameId: game.gameId, tournamentId: t.tournamentId, roundNumber: t.currentRound });
    // The entry first: the table's voice and the carrier read who is where
    t.seatTaken(game.gameId, username, partner);
    sendGames(io, t);
    require('./seatLifecycle').takeBotSeat(io, game, pos, socket, { username, pic });
    // After it: a table that ended during the write cleared the pointer first
    gameManager.setActiveGame(username, game.gameId).then(() => {
        if (game.isTerminal()) return gameManager.clearActiveGame(username, game.gameId);
        return undefined;
    }).catch((err) => socketLogger.error('Late seat: active game write failed', { gameId: game.gameId, error: err.message }));
}

/**
 * Somebody new is in the running tournament `t` (joinTournament, after the
 * roster went out): the chat says so, their account points at it, and with
 * `wantsSeat` they take a bot's seat if there is one.
 */
function arrived(io, t, socket, username, wantsSeat) {
    const { systemLine } = require('./tournamentLiveness');
    t.broadcast(io, 'tournamentMessage', systemLine(LINES.joined(username)));
    if (t.scoreboard[username]?.roundScores.length > 0) tell(socket, LINES.missed);
    // Written for the first members when the tournament began (beginTournament)
    gameManager.setActiveTournament(username, t.tournamentId);
    if (t.phase === 'between_rounds') return Promise.resolve();
    if (!wantsSeat) {
        hint(t, socket, username);
        return Promise.resolve();
    }
    return takeSeat(io, t, username);
}

/** A member of `t` asks for a seat in this round (joinTournament {seat: true}, /join). */
function ask(io, t, socket, username) {
    if (!t.missesRound(username) || gameManager.playerGames.has(socket.id)) {
        tell(socket, LINES.already);
        return Promise.resolve();
    }
    return takeSeat(io, t, username);
}

/** Tell a client without the cap what it can type, when there is something to do. */
function hint(t, socket, username) {
    if (clientInfo.hasCap(socket, 'lateJoin') || !t.acceptsPlayers() || t.phase === 'lobby') return;
    if (!t.getPlayerByUsername(username)) tell(socket, LINES.hintJoin);
    else if (t.missesRound(username) && t.getActiveGames().some((g) => g.status === 'active' && g.botCount > 0)) tell(socket, LINES.hintSeat);
}

/**
 * The tournament chat line /join: never chat. A spectator joins, a member at
 * no table asks for a seat.
 */
function command(io, t, socket, username) {
    if (t.getPlayerByUsername(username)) return ask(io, t, socket, username);
    if (!t.acceptsPlayers()) {
        tell(socket, LINES.over);
        return Promise.resolve();
    }
    return require('./tournamentHandlers').joinTournament(socket, io, { tournamentId: t.tournamentId, seat: true });
}

module.exports = { RETRY_MS, LINES, isCommand, openSeats, arrived, ask, hint, command, tablesSet };
