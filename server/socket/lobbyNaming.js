/**
 * Renaming a lobby (owner 2026-12-08; the web only): the host of a game
 * lobby (renameLobby) or of a tournament still in its lobby phase
 * (renameTournament) gives it a new name, profanity-filtered like the name
 * typed at creation.
 *
 * Game lobby: `lobby.name` changes and `lobby.renamed` is set, after which
 * every capable copy of the lobby's events carries the additive `renamedTo`
 * (GameManager.lobbyExtrasWire; a lobby never renamed is byte-identical).
 * Every member gets the plain playerReadyUpdate (ready flags kept), and
 * the main room its lists (a private lobby is in none). Play again carries
 * the name as it always did (lobbyOrigin.name).
 *
 * Tournament: `t.name` changes; the room gets tournamentSettingsUpdated
 * {totalRounds, by, name} (name is additive: a client that ignores it
 * keeps the old title until its next tournamentJoined) and a system line.
 */

const gameManager = require('../game/GameManager');
const { emitError } = require('./serverError');
const { socketLogger } = require('../utils/logger');
const { filterProfanity } = require('../utils/profanityFilter');

const MAX_NAME = 50;
const NOT_IN_LOBBY = 'Not in a lobby';
const NOT_HOST = 'Only the host can rename the lobby';
const EMPTY = 'The name cannot be empty';
const NOT_IN_TOURNAMENT = 'Not in a tournament';
const NOT_TOURNAMENT_HOST = 'Only the host can rename the tournament';
const TOURNAMENT_BEGUN = 'The name can only change before the tournament begins';

/** The name as kept: trimmed, cut to MAX_NAME, filtered; '' when nothing is left. */
function clean(name) {
    if (typeof name !== 'string') return '';
    const trimmed = name.trim().slice(0, MAX_NAME);
    return trimmed ? filterProfanity(trimmed) : '';
}

function renameLobby(socket, io, data) {
    const playAgain = require('./playAgain');
    const { sendLobbyState } = require('./lobbyHandlers');
    const { emitLobbiesUpdated } = require('./gameLifecycle');
    const lobby = gameManager.getPlayerLobby(socket.id);
    if (!lobby) {
        emitError(socket, { message: NOT_IN_LOBBY }, 'renameLobby');
        return;
    }
    // (play again: a lobby act; the others' "Still on the results" goes
    // with the list below, or with announceSettled when there is none)
    const settled = playAgain.settle(socket.id);
    const user = gameManager.getUserBySocketId(socket.id);
    const refuse = (message) => {
        emitError(socket, { message }, 'renameLobby');
        playAgain.announceSettled(io, settled, socket.id);
    };
    if (!user || gameManager.lobbyHost(lobby) !== user.username) return refuse(NOT_HOST);
    const name = clean(data?.name);
    if (!name) return refuse(EMPTY);
    if (name === lobby.name) {
        lobby.renamed = true;
        sendLobbyState(io, lobby, { onlyTo: socket.id });
        playAgain.announceSettled(io, settled, socket.id);
        return;
    }
    lobby.name = name;
    lobby.renamed = true;
    socketLogger.info('Lobby renamed', { lobbyId: lobby.id });
    sendLobbyState(io, lobby);
    emitLobbiesUpdated(io);
}

function renameTournament(socket, io, data) {
    const { emitLobbiesUpdated } = require('./gameLifecycle');
    const tournament = gameManager.getPlayerTournament(socket.id);
    if (!tournament) return emitError(socket, { message: NOT_IN_TOURNAMENT }, 'renameTournament');
    if (tournament.createdBy !== socket.id) return emitError(socket, { message: NOT_TOURNAMENT_HOST }, 'renameTournament');
    if (tournament.phase !== 'lobby') return emitError(socket, { message: TOURNAMENT_BEGUN }, 'renameTournament');
    const name = clean(data?.name);
    if (!name) return emitError(socket, { message: EMPTY }, 'renameTournament');
    if (name === tournament.name) return undefined;
    tournament.name = name;
    tournament._changed?.();
    const by = tournament.players.get(socket.id)?.username ?? null;
    socketLogger.info('Tournament renamed', { tournamentId: tournament.tournamentId });
    tournament.broadcast(io, 'tournamentSettingsUpdated', { totalRounds: tournament.totalRounds, by, name });
    tournament.broadcast(io, 'tournamentMessage', require('./tournamentLiveness').systemLine(`${by} renamed the tournament to "${name}".`));
    emitLobbiesUpdated(io);
    return undefined;
}

module.exports = {
    MAX_NAME, NOT_IN_LOBBY, NOT_HOST, EMPTY, NOT_IN_TOURNAMENT, NOT_TOURNAMENT_HOST, TOURNAMENT_BEGUN,
    clean, renameLobby, renameTournament
};
