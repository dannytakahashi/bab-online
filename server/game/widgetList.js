/**
 * What the Home Screen / Lock Screen / desktop widget shows: the open
 * lobbies, the games in progress and the running tournaments, as
 * POST /api/widget/games answers them (routes/widget.js; the shape is
 * contract/widget/games-v1.json, additive only, readers ignore unknown
 * keys). Built from the main room's own lists (GameManager.getAllLobbies /
 * getInProgressGames / getAllTournaments), so the widget and the main room
 * agree: a private lobby and its game are in neither, and the ambient demo
 * game is only for its audience (utils/ambientChatUsers.js).
 *
 * signature() is the cheap summary of what makes a widget out of date
 * (server/push/widgetPush.js): lobby ids and member counts, listed games
 * that are not the demo game, tournaments with their phase and round; never
 * scores, watchers or names.
 *
 * Pure reads: no emit, no RNG, nothing written.
 */

'use strict';

const gameManager = require('./GameManager');
const { MODE, CLASSIC_SEATS } = require('./gameMode');

const WIDGET_V = 1;
/** Seats per side of a team table, by position. */
const TEAM_SEATS = [[1, 3], [2, 4]];

function lobbyEntry(l) {
    return {
        id: l.id,
        name: l.name,
        seats: l.seats ?? CLASSIC_SEATS,
        capacity: l.capacity,
        ...(l.mode === MODE.GYB && { mode: MODE.GYB }),
        members: l.memberUsernames
    };
}

function gameEntry(g) {
    const nameAt = (pos) => g.players.find((p) => p.position === pos)?.username;
    const names = (seats) => seats.map(nameAt).filter((n) => typeof n === 'string');
    const gyb = g.mode === MODE.GYB;
    const sides = gyb
        ? g.scores.map((score, i) => ({ names: names([i + 1]), score }))
        : TEAM_SEATS.map((seats, i) => ({ names: names(seats), score: i === 0 ? g.score.team1 : g.score.team2 }));
    return {
        id: g.gameId,
        // the hand's size, the number the main room's row shows as "Hand N"
        hand: g.currentHand,
        // people, not sockets (the names the main room's row lists)
        watching: g.watchers.length,
        ...(gyb && { mode: MODE.GYB }),
        sides
    };
}

function tournamentEntry(t) {
    return {
        id: t.id,
        name: t.name,
        phase: t.phase,
        round: t.currentRound,
        totalRounds: t.totalRounds,
        players: t.playerCount,
        ...(t.cut && { cut: true })
    };
}

/** The tournaments still running (a finished one lingers in the list for its results window). */
const runningTournaments = () => gameManager.getAllTournaments().filter((t) => t.phase !== 'complete');

/** The answer for `username` (contract/widget/games-v1.json). */
function build(username, now = Date.now()) {
    const lobbies = gameManager.getAllLobbies({ wide: true, gyb: true })
        .sort((a, b) => a.createdAt - b.createdAt);
    return {
        v: WIDGET_V,
        now,
        lobbies: lobbies.map(lobbyEntry),
        games: gameManager.getInProgressGames(username, { gyb: true }).map(gameEntry),
        tournaments: runningTournaments().map(tournamentEntry)
    };
}

/** One string that changes when a widget should read the lists again. */
function signature() {
    const games = [];
    for (const [id, game] of gameManager.games) {
        if (!game.isDemo && gameManager.isListedGame(id)) games.push(id);
    }
    return JSON.stringify([
        gameManager.getAllLobbies({ wide: true, gyb: true }).map((l) => [l.id, l.memberCount]),
        games,
        runningTournaments().map((t) => [t.id, t.phase, t.currentRound, t.cut === true])
    ]);
}

module.exports = { build, signature, WIDGET_V };
