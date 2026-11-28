/**
 * Rotate partners (owner 2026-11-28): the regular lobby's host option and
 * its pairing history, wired to the lobby, the draw and play again. The
 * rule itself is the pure game/lobbyPartners.js.
 *
 * The lobby (GameManager lobby object):
 *   - rotatePartners: true while the host has it on (absent / false: off,
 *     the default). Only in a base-game lobby (never Get Your Bid, which has
 *     no teams; tournaments have no lobby and plan their own partners).
 *   - partnerHistory: the teams of the games played from this lobby, by
 *     player key (lobbyPartners), oldest first; kept while the option is
 *     off too.
 *   - botKeys: Map bot socket id -> the bot's stable key. A lobby bot keeps
 *     its key across play again (its socket id is new each time), so a bot
 *     counts as the same player game after game; a bot removed and another
 *     added is another player.
 * The history travels with the game (game.lobbyOrigin.rotation: on,
 * history, botKeys; saved by the game codec) and comes back in the lobby
 * play again reopens. Lobbies themselves are never saved, so a deploy
 * during the lobby loses it with the lobby, as it loses the chat.
 *
 * At the start (GameManager.startGameFromLobby -> planTable): with the
 * option on, a 4-seat table and a history for these four players, the
 * table gets planned teams (GameState.drawTeams, as a tournament table
 * does: the draw is honest and decides only the seats and who deals first,
 * rules.seatPlannedTeams) and game.drawRotate, so startDraw carries
 * `teams` + `rotate: true` and the room gets "Partners rotate: ...".
 * Compatibility: only when every human at the table announced the
 * clientHello cap tournamentPairings (every iOS build the upgrade gate lets
 * in, 41 and later, and the web since 2026-11-25): such a client shows the
 * planned teams in the draw. Otherwise (a cached web tab from before then,
 * whose draw would say "The two highest cards are partners") the game is an
 * ordinary draw, logged ('Rotate partners skipped'). The seating is the
 * server's either way (teamsAnnounced / positionUpdate), so no client ever
 * plays with the wrong partner.
 *
 * At the draw's end (gameHandlers.handleDrawComplete -> recordGame): the
 * teams just seated join the history (a game of other players starts it
 * again: lobbyPartners.record). server/CLAUDE.md, Lobby seats ("Rotate
 * partners").
 */

'use strict';

const gameManager = require('../game/GameManager');
const lobbyPartners = require('../game/lobbyPartners');
const { isGyb, seatsOf } = require('../game/gameMode');
const { PAIRINGS_CAP } = require('../game/tournamentPartners');
const clientInfo = require('./clientInfo');
const { socketLogger } = require('../utils/logger');
const { emitError } = require('./serverError');

const NOT_HOST = 'Only the host can change the partners option';
const NOT_HERE = 'Rotate partners is only for a regular game';

/** Is the option offered in this lobby (a base game of four)? */
function available(lobby) {
    return !!lobby && !isGyb(lobby) && seatsOf(lobby) === 4;
}

/** Is it on? */
function isOn(lobby) {
    return available(lobby) && lobby.rotatePartners === true;
}

/** A lobby bot's stable key (its first socket id unless play again carried one). */
function botKey(lobby, botSocketId) {
    return lobby?.botKeys?.get(botSocketId) || botSocketId;
}

/** A lobby row's player key. */
function keyOfRow(lobby, row) {
    return row.isBot ? botKey(lobby, row.socketId) : lobbyPartners.userKey(row.username);
}

/**
 * What game.lobbyOrigin keeps (playAgain.originOf): the option, the
 * history and the keys of the bots at the table (by their socket id, which
 * the game keeps for a lobby bot).
 */
function originRotation(lobby, onTable = null) {
    const botKeys = new Map();
    for (const p of lobby.players) {
        if (!p.isBot || (onTable && !onTable.has(p.socketId))) continue;
        botKeys.set(p.socketId, botKey(lobby, p.socketId));
    }
    return {
        on: lobby.rotatePartners === true,
        history: lobbyPartners.normalizeHistory(lobby.partnerHistory),
        botKeys,
    };
}

/**
 * The reopened lobby's option and history (playAgain.openLobby), with
 * `botIds` mapping each bot's old socket id to its new one.
 */
function reopen(lobby, origin, botIds = new Map()) {
    const r = origin?.rotation;
    if (!r) return;
    if (r.on === true && available(lobby)) lobby.rotatePartners = true;
    const history = lobbyPartners.normalizeHistory(r.history);
    if (history.length > 0) lobby.partnerHistory = history;
    for (const [oldId, newId] of botIds) {
        const key = r.botKeys?.get(oldId);
        if (!key) continue;
        if (!lobby.botKeys) lobby.botKeys = new Map();
        lobby.botKeys.set(newId, key);
    }
}

/**
 * GameManager.startGameFromLobby, once the game exists: plan its teams when
 * the option rotates them (see the header). `table` is the lobby rows at
 * the table, in entrant order. Never throws (a failure is a normal draw).
 * @returns {boolean} the table got planned teams
 */
function planTable(io, game, lobby, table, { rng = Math.random } = {}) {
    try {
        if (!isOn(lobby) || !Array.isArray(table) || table.length !== 4 || game.seatCount !== 4) return false;
        const keys = table.map((row) => keyOfRow(lobby, row));
        const teams = lobbyPartners.planTeams({ on: true, history: lobby.partnerHistory, keys, rng });
        if (!teams) return false;
        const legacy = table.filter((row) => !row.isBot && !clientInfo.socketHasCap(io, row.socketId, PAIRINGS_CAP));
        if (legacy.length > 0) {
            socketLogger.info('Rotate partners skipped', { gameId: game.gameId, legacyHumans: legacy.length });
            return false;
        }
        const socketOf = new Map(table.map((row, i) => [keys[i], row.socketId]));
        game.drawTeams = teams.map((t) => t.map((k) => socketOf.get(k)));
        game.drawRotate = true;
        return true;
    } catch (err) {
        socketLogger.error('Rotate partners plan failed', { gameId: game?.gameId, error: err.message });
        return false;
    }
}

/**
 * gameHandlers.handleDrawComplete, once the seats are known: this game's
 * teams join its lobby history (lobbyOrigin.rotation). `positions` is
 * GameState.drawPositions() (draw order), `entrants` the entrant records.
 */
function recordGame(game, positions, entrants) {
    const r = game?.lobbyOrigin?.rotation;
    if (!r || isGyb(game) || game.seatCount !== 4 || !Array.isArray(positions) || positions.length !== 4) return;
    try {
        const keyAt = {};
        game.drawIDs.forEach((sid, i) => {
            const e = entrants?.get(sid);
            const isBot = e ? e.isBot : gameManager.isBot(sid);
            keyAt[positions[i]] = isBot ? (r.botKeys?.get(sid) || sid) : lobbyPartners.userKey(e?.username || 'Player');
        });
        const teams = [[keyAt[1], keyAt[3]], [keyAt[2], keyAt[4]]];
        r.history = lobbyPartners.record(r.history, teams);
    } catch (err) {
        socketLogger.error('Rotate partners record failed', { gameId: game.gameId, error: err.message });
    }
}

/**
 * c2s setRotatePartners {on} (Joi + rate limit in the wrapper): the lobby
 * host turns the option on or off. Accepted: a playerReadyUpdate to every
 * member (the plain variant; `rotatePartners: true` on the capable copies
 * while it is on). The same value again: the list to the sender only.
 * Refused with
 * serverError: not in a lobby, not the host, a Get Your Bid lobby.
 * Ready flags are kept. It counts as acting in the lobby (play again).
 */
function setRotatePartners(socket, io, data) {
    const playAgain = require('./playAgain');
    const { sendLobbyState } = require('./lobbyHandlers');
    const lobby = gameManager.getPlayerLobby(socket.id);
    if (!lobby) {
        emitError(socket, { message: 'Not in a lobby' }, 'setRotatePartners');
        return;
    }
    const settled = playAgain.settle(socket.id);
    const user = gameManager.getUserBySocketId(socket.id);
    const refuse = (message) => {
        emitError(socket, { message }, 'setRotatePartners');
        playAgain.announceSettled(io, settled, socket.id);
    };
    if (!available(lobby)) return refuse(NOT_HERE);
    if (!user || gameManager.lobbyHost(lobby) !== user.username) return refuse(NOT_HOST);
    const on = data?.on === true;
    if (on === isOn(lobby)) {
        sendLobbyState(io, lobby, { onlyTo: socket.id });
        playAgain.announceSettled(io, settled, socket.id);
        return;
    }
    if (on) lobby.rotatePartners = true;
    else delete lobby.rotatePartners;
    socketLogger.info('Rotate partners set', { lobbyId: lobby.id, on });
    sendLobbyState(io, lobby);
}

module.exports = {
    NOT_HOST,
    NOT_HERE,
    available,
    isOn,
    botKey,
    keyOfRow,
    originRotation,
    reopen,
    planTable,
    recordGame,
    setRotatePartners,
};
