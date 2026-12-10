/**
 * Chat socket event handlers (in-game chat, the /lazy /active /leave /help
 * slash commands and the ?help keyword).
 *
 * The sender's role decides what a message may do:
 *   owner      the socket in a seat's ownerSocketId (human at the seat, or the
 *              owner of a lazy / resigned seat watching it, in 'seat' or
 *              'watch' view)
 *   entrant    a mapped socket before seats exist (countdown, draw)
 *   spectator  a pure spectator (gameManager.spectatorGames), incl. a stale
 *              shadow demoted when a newer socket took the seat
 * Anything else that is mapped (a bot or stale socket) is ignored.
 *
 * /help and the exact line ?help (a compatibility path: no client past the
 * upgrade gate sends it) go to assistHandlers for every role and are never chat: a seat
 * owner gets a suggestion, a spectator or entrant a private line. So does
 * /tutorial (on, off, keep; no ?tutorial keyword: a typed "?tutorial" is
 * plain chat): a seat owner turns the tutorial on or off, a spectator or
 * entrant gets its private line.
 */

const gameManager = require('../game/GameManager');
const { socketLogger } = require('../utils/logger');
const { Controller, Presence } = require('../game/SeatState');
const seatLifecycle = require('./seatLifecycle');
const { serverErrorOf } = require('./serverError');
const { deletedSince } = require('../admin/accountDelete');
const assistHandlers = require('./assistHandlers');

/** @returns {{game, role, pos}|null} */
function resolveSender(socketId) {
    const game = gameManager.getPlayerGame(socketId);
    if (game) {
        const pos = game.seatByOwnerSocket(socketId);
        if (pos) return { game, role: 'owner', pos };
        if (game.entrant(socketId)) return { game, role: 'entrant', pos: null };
        return null;
    }
    const gameId = gameManager.spectatorGames.get(socketId);
    const spectated = gameId ? gameManager.getGameById(gameId) : null;
    if (spectated && spectated.isSpectator(socketId)) return { game: spectated, role: 'spectator', pos: null };
    return null;
}

function sendError(io, game, socket, message) {
    // serverError {code: rejected, message, handler} (server/socket/serverError.js)
    game.sendToPlayer(io, socket.id, 'serverError', serverErrorOf({ message }, 'chatMessage'));
}

/** The seat commands a suspended table holds to its thaw (seatLifecycle.holdForThaw). */
const SEAT_COMMANDS = new Set(['/lazy', '/active', '/leave']);

/**
 * A suspended table: the seat command waits for the thaw
 * (seatLifecycle.holdForThaw), then runs through this handler again if the
 * socket is still the same sender (this game, role and seat); a socket that
 * is not (it left, dropped or was demoted meanwhile) has it dropped, except
 * an owner's /leave from a socket that dropped: it still leaves the seat
 * (seatLifecycle.leaveSeatOf).
 * `acts`: it would change the seat now, so the sender is told it will
 * happen at the resume; one the handler would refuse ("Not in lazy mode.")
 * gets that refusal at the thaw instead.
 * @returns {boolean} true if held
 */
function heldWhilePaused(socket, io, game, role, pos, message, acts) {
    // An owner's /leave outlives its socket (seatLifecycle.leaveSeatOf): it
    // was acknowledged, so the seat still goes at the thaw if the sender
    // closed the tab meanwhile
    const leave = role === 'owner' && message.trim().toLowerCase() === '/leave';
    const username = leave ? game.seat(pos).ownerUsername : null;
    const sid = socket.id;
    return seatLifecycle.holdForThaw(game, socket, 'chatMessage', () => {
        const now = resolveSender(socket.id);
        if (!now || now.game !== game || now.role !== role || now.pos !== pos) return;
        if (role === 'owner') ownerCommand(socket, io, game, pos, message);
        else spectatorCommand(socket, io, game, message);
    }, { ack: acts, whenGone: leave ? () => { seatLifecycle.leaveSeatOf(io, game, pos, username, sid); } : null });
}

/** Slash commands from a seat owner. */
function ownerCommand(socket, io, game, pos, message) {
    const command = message.trim().toLowerCase();
    const seat = game.seat(pos);
    if (game.isSuspended && SEAT_COMMANDS.has(command)) {
        const acts = command === '/leave' || command === (seat.controller === Controller.HUMAN ? '/lazy' : '/active');
        if (heldWhilePaused(socket, io, game, 'owner', pos, message, acts)) return;
    }

    // /help: a suggestion at a human seat; at a bot-controlled one (either
    // view) the line "A bot is playing your seat. Type /active first."
    if (assistHandlers.isHelpCommand(command)) {
        assistHandlers.help(socket, io, game, pos);
        return;
    }
    // /tutorial [on|off|keep]: the same guards as /help
    if (assistHandlers.isTutorialCommand(command)) {
        assistHandlers.tutorialCommand(socket, io, game, pos, command);
        return;
    }

    if (seat.controller === Controller.HUMAN) {
        if (command === '/lazy') {
            seatLifecycle.goLazy(io, game, pos);
        } else if (command === '/active') {
            sendError(io, game, socket, 'Not in lazy mode.');
        } else if (command === '/leave') {
            seatLifecycle.leaveSeat(io, game, pos, socket);
        } else {
            sendError(io, game, socket, `Unknown command: ${message.trim().split(' ')[0]}`);
        }
        return;
    }

    // Bot-controlled seat (lazy, or resigned and rejoined)
    if (command === '/active') {
        seatLifecycle.goActive(io, game, pos, socket);
    } else if (command === '/leave') {
        seatLifecycle.leaveSeat(io, game, pos, socket);
    } else if (seat.ownerView === 'seat') {
        if (command === '/lazy') {
            sendError(io, game, socket, 'Already in lazy mode. Use /active to take back control.');
        } else {
            sendError(io, game, socket, `Unknown command: ${message.trim().split(' ')[0]}`);
        }
    }
    // Watch view: /lazy and unknown commands are ignored (spectator-shaped client)
}

/** The lines a seat owner in the spectator role gets when /active (or /help) can't act from here. */
const RECORDED_SEAT_LINES = Object.freeze({
    left: 'You left this game. You can keep watching or type /leave.',
    elsewhere: 'Your seat is controlled from another connection. Reconnect to take it back.',
    reconnect: 'Reconnect to take your seat back.'
});

/**
 * The seat of the user this spectator socket was recorded as (server-side,
 * at joinAsSpectator or when a newer socket demoted it), or null for an
 * ordinary spectator (no recorded user, a socket signed in as someone else,
 * an account deleted since the game began: accountDelete.deletedSince).
 * `state` is 'reclaim' when /active takes the seat back (bot-controlled, no
 * owner socket attached), otherwise the RECORDED_SEAT_LINES key saying why not.
 * @returns {{username: string, pos: number, seat: Object, state: string}|null}
 */
function recordedSeat(socket, game) {
    const username = game.spectators.get(socket.id)?.username;
    const authed = gameManager.getUserBySocketId(socket.id);
    if (!username || (authed && authed.username !== username)) return null;
    const pos = deletedSince(username, game.createdAt) ? null : game.seatByUsername(username);
    const seat = pos ? game.seat(pos) : null;
    if (!seat) return null;
    let state;
    if (seat.controller !== Controller.HUMAN && seat.presence === Presence.AWAY) state = 'reclaim';
    else if (seat.presence === Presence.GONE) state = 'left';
    else if (seat.ownerSocketId) state = 'elsewhere'; // a stale shadow socket
    else state = 'reconnect'; // human seat in grace/resignable with no socket attached
    return { username, pos, seat, state };
}

/**
 * /help or ?help from a game socket (resolveSender's `sender`). A spectator
 * whose recorded user owns a seat here is told why it can't ask from this
 * socket (a bot holds the seat: /active first) rather than "players only".
 */
function helpRequest(socket, io, sender, { tutorial = null } = {}) {
    let spectatorLine = null;
    if (sender.role === 'spectator') {
        const owned = recordedSeat(socket, sender.game);
        if (owned) spectatorLine = owned.state === 'reclaim' ? assistHandlers.TEXT.botSeat : RECORDED_SEAT_LINES[owned.state];
    }
    assistHandlers.request(socket, io, sender, { spectatorLine, tutorial });
}

/**
 * A spectator: /leave stops spectating. /active takes back the seat of the
 * user this spectator was recorded as (recordedSeat) if that seat is
 * bot-controlled with no owner socket attached; otherwise the owner is told
 * why not. /help gets its private line (helpRequest). Everything else is
 * ignored.
 */
function spectatorCommand(socket, io, game, message) {
    const command = message.trim().toLowerCase();
    if (assistHandlers.isHelpCommand(command)) {
        helpRequest(socket, io, { game, role: 'spectator', pos: null });
        return;
    }
    if (assistHandlers.isTutorialCommand(command)) {
        helpRequest(socket, io, { game, role: 'spectator', pos: null }, { tutorial: command });
        return;
    }
    if (command === '/leave') {
        gameManager.leaveSpectating(io, socket.id);
        // leftGame only: both clients go back to the main room on it (the
        // s2c joinMainRoom no client listened to is gone: V1_REMOVALS #4)
        socket.emit('leftGame');
        return;
    }
    if (command !== '/active') return;
    const owned = recordedSeat(socket, game);
    if (!owned) return; // an ordinary spectator
    if (owned.state === 'reclaim' && heldWhilePaused(socket, io, game, 'spectator', null, message, true)) return;
    if (owned.state === 'reclaim') {
        seatLifecycle.reclaimSeat(io, game, owned.pos, socket, owned.username);
    } else {
        sendError(io, game, socket, RECORDED_SEAT_LINES[owned.state]);
    }
}

/**
 * Leave during the draw phase, before positions exist. Mirrors the
 * disconnect-during-draw handling: auto-draw a card for the leaver so the
 * phase can complete, mark the entrant 'left' (handleDrawComplete seats a
 * bot for it), and send them out.
 */
function handleDrawPhaseLeave(socket, io, game, { notify = true } = {}) {
    // Idempotent: a second leave from the same socket changes nothing
    const entrant = game.entrant(socket.id);
    if (!entrant || entrant.presence === 'left') return;

    const user = gameManager.getUserBySocketId(socket.id);
    const username = entrant.username || user?.username || 'Player';

    // No-op if they already drew (or the draw is no longer open)
    const { autoDraw } = require('./gameHandlers');
    const drewNow = autoDraw(io, game, socket.id, username);

    game.markEntrantLeft(socket.id);

    const msg = `${username} left during card draw.`;
    game.addLogEntry(msg, null, 'system');
    game.broadcast(io, 'gameLogEntry', { message: msg, type: 'system' });

    game.leaveRoom(io, socket.id);
    if (gameManager.playerGames.get(socket.id) === game.gameId) gameManager.playerGames.delete(socket.id);
    // Its voice peers drop the call now (private voicePeerLeft)
    require('../voice/gameVoice').playerLeftVoice(io, game, socket.id);
    const owner = entrant.username || user?.username;
    if (owner) gameManager.clearActiveGame(owner, game.gameId);
    if (notify) socket.emit('leftGame');

    socketLogger.info('Player left during draw phase', { gameId: game.gameId, username });

    // Only when this leave supplied the 4th card: if the leaver had already
    // drawn, the 4th draw has already started handleDrawComplete
    if (drewNow && game.drawIndex === game.seatCount) {
        const { handleDrawComplete } = require('./gameHandlers');
        handleDrawComplete(io, game).catch(err =>
            socketLogger.error('handleDrawComplete failed', { gameId: game.gameId, error: err.message, stack: err.stack })
        );
    }
}

function chatMessage(socket, io, data) {
    const sender = resolveSender(socket.id);
    if (!sender) {
        socketLogger.debug('Chat rejected: not in a game', { socketId: socket.id });
        return;
    }
    const { game, role, pos } = sender;
    const isCommand = data.message.startsWith('/');

    // ?help (the exact line, a compatibility path). Before the profanity
    // filter and the log: never broadcast, never stored as chat
    if (!isCommand && assistHandlers.isHelpKeyword(data.message)) {
        helpRequest(socket, io, sender);
        return;
    }

    if (role === 'spectator') {
        if (isCommand) {
            spectatorCommand(socket, io, game, data.message);
            return;
        }
    } else if (role === 'entrant') {
        // Before seats exist only /leave does anything (and /help says when it will)
        const command = data.message.trim().toLowerCase();
        if (isCommand && command === '/leave') {
            handleDrawPhaseLeave(socket, io, game);
        } else if (isCommand && assistHandlers.isHelpCommand(command)) {
            helpRequest(socket, io, sender);
        } else if (isCommand && assistHandlers.isTutorialCommand(command)) {
            helpRequest(socket, io, sender, { tutorial: command });
        } else {
            socketLogger.debug('Chat rejected: no position', { socketId: socket.id });
        }
        return;
    } else if (isCommand) {
        ownerCommand(socket, io, game, pos, data.message);
        return;
    }

    // Plain chat. A seat-view owner speaks from the seat; a watching owner
    // and spectators speak as spectators.
    let position = null;
    let username;
    let isSpectator = true;
    if (role === 'spectator') {
        username = game.spectators.get(socket.id)?.username || 'Spectator';
    } else {
        const seat = game.seat(pos);
        if (seat.controller === Controller.HUMAN || seat.ownerView === 'seat') {
            position = pos;
            isSpectator = false;
            // The sender is the human, also while their bot plays the seat
            // (clients match it against block lists and their own name)
            username = seat.ownerUsername;
        } else {
            username = seat.ownerUsername;
        }
    }

    const { filterProfanity } = require('../utils/profanityFilter');
    const cleanMessage = filterProfanity(data.message);

    // Add to game log for reconnection persistence. `from` is the sender
    // the broadcast names, so a snapshot can leave the line out for a
    // viewer who blocked them, as the clients hide the live message
    game.addLogEntry(`${username}: ${cleanMessage}`, position, 'chat', { from: username });

    // Broadcast to players in the same game only. Both clients label
    // spectator chat from isSpectator (the `type` copy only iOS 1.0.0 read
    // is gone: V1_REMOVALS #12)
    game.broadcast(io, 'chatMessage', {
        position,
        message: cleanMessage,
        username,
        isSpectator
    });
}

module.exports = {
    chatMessage,
    handleDrawPhaseLeave
};
