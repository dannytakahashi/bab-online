/**
 * Private lobbies (owner 2026-12-08; the web only).
 *
 * The lobby host's "Make lobby private" switch hides the lobby from the main
 * room's list, and the game it starts from In Progress, for as long as
 * either lives. People get in with the password the host typed, through the
 * main room's "Join private game": into the lobby, or, once its game runs,
 * as a spectator of that game.
 *
 * On the lobby (never on the wire as such):
 *   - private: true while the host has it on (absent: an ordinary lobby)
 *   - password: the host's password, trimmed, 1..32 characters; absent
 *     until one is typed (a private lobby without one takes nobody new)
 *
 * On a game the lobby started: game.lobbyOrigin.privacy {password} (null
 * for an ordinary lobby; playAgain.originOf -> origin), saved by the game
 * codec, so the game stays hidden across a deploy and the lobby it reopens
 * at its end is private again, with the same password (reopen).
 *
 * Wire (additive, the capable copies of the lobby events only, as every
 * family key; GameManager.lobbyExtrasWire / lobbyWire): `private: true`
 * while on, and for the host's own copy `privatePassword` (the password in
 * effect, '' for none). c2s setLobbyPrivate {on, password?} (host only) and
 * joinPrivateLobby {password} -> s2c joinPrivateLobbyResponse.
 *
 * Passwords are unique among the live private lobbies and games (owner:
 * "it should refuse duplicate passwords"), compared exactly (case counts).
 * A taken one is refused without an error event: the host gets the lobby
 * list back with the password still in effect, and the web says "taken"
 * from the difference.
 *
 * Who still reaches a private lobby or game without the password: its own
 * people. A member re-entering (a reload, a held seat, a play-again hold or
 * reservation: GameManager.joinSpecificLobby), a seat owner, a member of
 * the lobby that started the game, and a spectator the password let in
 * (guests, kept per game for a reload). Everyone else gets the same answer
 * as for an id that does not exist.
 *
 * Never log a password.
 */

const gameManager = require('../game/GameManager');
const { socketLogger } = require('../utils/logger');
const { emitError } = require('./serverError');

const NOT_HOST = 'Only the host can make the lobby private';
const NOT_IN_LOBBY = 'Not in a lobby';
const NO_SUCH_GAME = 'No private game with this password exists.';
const MAX_PASSWORD = 32;

/** game -> Set<username> the password let in to watch (a reload re-spectates). */
const guests = new WeakMap();

/** A password as kept and compared: trimmed, at most 32 characters; '' for none. */
function normalize(password) {
    return typeof password === 'string' ? password.trim().slice(0, MAX_PASSWORD) : '';
}

function isPrivate(lobby) {
    return lobby?.private === true;
}

/** The private-lobby record a game carries, or null (an ordinary game). */
function privacyOf(game) {
    const p = game?.lobbyOrigin?.privacy;
    return p && typeof p === 'object' ? p : null;
}

function isPrivateGame(game) {
    return privacyOf(game) !== null;
}

/** lobbyOrigin.privacy for a game `lobby` starts (playAgain.originOf). */
function origin(lobby) {
    return isPrivate(lobby) ? { password: lobby.password || null } : null;
}

/** The lobby a private game reopens at its end is private again (playAgain.openLobby). */
function reopen(lobby, from) {
    const p = from?.privacy;
    if (!p || typeof p !== 'object') return;
    lobby.private = true;
    if (typeof p.password === 'string' && p.password) lobby.password = p.password;
}

/** The live private lobby or game `password` opens, or null. */
function findByPassword(password, { exceptLobby = null } = {}) {
    if (!password) return null;
    for (const lobby of gameManager.lobbies.values()) {
        if (lobby !== exceptLobby && isPrivate(lobby) && lobby.password === password) return { lobby };
    }
    for (const game of gameManager.games.values()) {
        if (game.isTerminal?.()) continue;
        if (privacyOf(game)?.password === password) return { game };
    }
    return null;
}

/** May `username` watch (or come back to) the private `game` without its password? */
function mayWatch(game, username) {
    if (!isPrivateGame(game)) return true;
    if (!username) return false;
    if (game.seatByUsername?.(username)) return true;
    const from = game.lobbyOrigin;
    if (from.extras?.has?.(username) || from.order?.includes?.(username)) return true;
    return guests.get(game)?.has(username) === true;
}

function noteGuest(game, username) {
    if (!guests.has(game)) guests.set(game, new Set());
    guests.get(game).add(username);
}

/** The host's own extra lobby keys for member socket `to` (GameManager.lobbyWire, lobbyReturn). */
function hostWire(lobby, to) {
    if (!isPrivate(lobby) || to == null) return {};
    const row = lobby.players.find((p) => p.socketId === to);
    if (!row || row.isBot || gameManager.lobbyHost(lobby) !== row.username) return {};
    return { privatePassword: lobby.password || '' };
}

/**
 * c2s setLobbyPrivate {on, password?} (Joi + rate limit in the wrapper): the
 * lobby host makes the lobby private or public again, and sets its password
 * (`password` absent: the one in effect is kept). A change goes to every
 * member (the plain playerReadyUpdate) and the main room's list; no change,
 * or a password another private lobby or game uses, sends the list to the
 * sender only, with the password in effect. Ready flags are kept. It counts
 * as acting in the lobby (play again).
 */
function setLobbyPrivate(socket, io, data) {
    const playAgain = require('./playAgain');
    const { sendLobbyState } = require('./lobbyHandlers');
    const { emitLobbiesUpdated } = require('./gameLifecycle');
    const lobby = gameManager.getPlayerLobby(socket.id);
    if (!lobby) {
        emitError(socket, { message: NOT_IN_LOBBY }, 'setLobbyPrivate');
        return;
    }
    const settled = playAgain.settle(socket.id);
    const user = gameManager.getUserBySocketId(socket.id);
    if (!user || gameManager.lobbyHost(lobby) !== user.username) {
        emitError(socket, { message: NOT_HOST }, 'setLobbyPrivate');
        playAgain.announceSettled(io, settled, socket.id);
        return;
    }
    const on = data?.on === true;
    const was = isPrivate(lobby);
    let changed = on !== was;
    let taken = false;
    if (!on) {
        delete lobby.private;
        delete lobby.password;
    } else {
        lobby.private = true;
        if (typeof data.password === 'string') {
            const password = normalize(data.password);
            if (password && findByPassword(password, { exceptLobby: lobby })) taken = true;
            else if ((lobby.password || '') !== password) {
                if (password) lobby.password = password;
                else delete lobby.password;
                changed = true;
            }
        }
    }
    if (!changed) {
        sendLobbyState(io, lobby, { onlyTo: socket.id });
        playAgain.announceSettled(io, settled, socket.id);
        if (taken) socketLogger.info('Private lobby: password taken', { lobbyId: lobby.id });
        return;
    }
    socketLogger.info('Lobby privacy set', { lobbyId: lobby.id, private: on, hasPassword: Boolean(lobby.password) });
    sendLobbyState(io, lobby);
    if (on !== was) emitLobbiesUpdated(io);
}

/**
 * c2s joinPrivateLobby {password}: into the private lobby with that
 * password (the joinLobby flow: lobbyCreated), or, when its game is running,
 * to watch that game (the joinAsSpectator flow). Always answered with
 * joinPrivateLobbyResponse {success, message?}; nothing matching: "No
 * private game with this password exists."
 */
function joinPrivateLobby(socket, io, data) {
    const { joinLobby, joinAsSpectator } = require('./mainRoomHandlers');
    const reply = (success, message) => socket.emit('joinPrivateLobbyResponse', message ? { success, message } : { success });
    const user = gameManager.getUserBySocketId(socket.id);
    if (!user) return reply(false, 'User not found');
    const found = findByPassword(normalize(data?.password));
    if (!found) {
        socketLogger.info('Private join: no match', { socketId: socket.id });
        return reply(false, NO_SUCH_GAME);
    }
    if (found.lobby) {
        const refused = joinLobby(socket, io, { lobbyId: found.lobby.id }, { viaPassword: true });
        return refused ? reply(false, refused) : reply(true);
    }
    const game = found.game;
    noteGuest(game, user.username);
    joinAsSpectator(socket, io, { gameId: game.gameId });
    const inGame = gameManager.spectatorGames?.get(socket.id) === game.gameId || gameManager.playerGames?.get(socket.id) === game.gameId;
    // (a refusal was told by joinAsSpectator's own serverError)
    return reply(inGame);
}

module.exports = {
    NOT_HOST,
    NOT_IN_LOBBY,
    NO_SUCH_GAME,
    MAX_PASSWORD,
    normalize,
    isPrivate,
    isPrivateGame,
    origin,
    reopen,
    findByPassword,
    mayWatch,
    hostWire,
    setLobbyPrivate,
    joinPrivateLobby,
};
