/**
 * Snapshot v2 delivery (contract/README.md "Snapshot v2").
 *
 * The v2 snapshot travels as a NEW field on payloads current clients
 * already handle (rejoinSuccess, restorePlayerState, actionRejected, the
 * spectator full state) and as the reply to the new requestSnapshot event
 * (stateSnapshot). Old clients ignore both. The viewer is always the
 * receiving socket. No snapshot carries a picture inline (V1_REMOVALS #19 C):
 * seat customPic is always null, a custom picture travels as avatarUrl.
 * Since V1_REMOVALS #9 the v1 payloads carry only the snapshot plus the few
 * v1 keys a client still reads (carrierFor).
 */

'use strict';

const gameManager = require('../game/GameManager');
const avatarWire = require('../avatar/avatarWire');
const pointerResolve = require('./pointerResolve');
const shoulderView = require('./shoulderView');
const clientInfo = require('./clientInfo');

/** Tournament context of a game for the snapshot, or null. */
function tournamentInfo(gameId) {
    const tid = gameManager.tournamentGames.get(gameId);
    const t = tid ? gameManager.getTournamentById(tid) : null;
    if (!t) return null;
    return {
        tournamentId: tid,
        name: t.name,
        roundNumber: t.roundOfGame(gameId)?.roundNumber ?? null,
        totalRounds: t.totalRounds,
    };
}

/**
 * Display name of a bot entrant before it draws (entrant records hold no
 * bot names; the BotController does, and playerDrew shows exactly this).
 */
function botNameFor(gameId) {
    const { botController } = require('../game/bot'); // lazy: avoids a require cycle
    return (socketId) => botController.getBot(gameId, socketId)?.username ?? null;
}

/**
 * The v2 snapshot of `game` as socket `sid` sees it. With `opts.socket`
 * (the receiving socket object) a socket with the clientHello cap
 * shoulderView also gets the over-the-shoulder keys (shoulderView.js):
 * viewer.shoulder while it watches a hand, and `shoulder` on the
 * `watching` entries; every other socket's snapshot is unchanged.
 */
function snapshotFor(game, sid, opts = {}) {
    const { socket = null, ...rest } = opts;
    const capable = !!socket && clientInfo.hasCap(socket, shoulderView.CAP);
    const watched = capable ? shoulderView.watchedPosition(game, socket) : null;
    return game.getSnapshotV2(sid, {
        tournament: tournamentInfo(game.gameId),
        botName: botNameFor(game.gameId),
        avatarResolve: (pic, username) => avatarWire.seatResolve(game, pic, username),
        ...(capable && { shoulders: game.shoulderByUsername() }),
        ...(watched && { shoulder: shoulderView.shoulderPayload(game, watched, sid) }),
        ...rest,
    });
}

/**
 * The `gyb` key a Get Your Bid table adds beside every snapshot it sends
 * (GameState.gybWire: the mode marker, scores, the Forbidden Bid, this
 * deal's tricks), to spread into the carrier; {} at any other table.
 */
function gybExtra(game) {
    const gyb = game && typeof game.gybWire === 'function' ? game.gybWire() : null;
    return gyb ? { gyb } : {};
}

/** players[] of a snapshot carrier: {position, username, pic} per seat (no socket ids: V1_REMOVALS #14). */
function carrierPlayers(game) {
    const players = [];
    for (let pos = 1; pos <= 4; pos++) {
        const player = game.getPlayerByPosition(pos);
        if (player) {
            players.push({
                position: pos,
                username: player.username,
                pic: player.pic
            });
        }
    }
    return players;
}

/**
 * A snapshot carrier (rejoinSuccess, restorePlayerState, the spectator full
 * state) for `socket`: the v2 snapshot plus only the v1 keys a client still
 * reads (V1_REMOVALS #9, 2026-11-12). Until then each carried the whole
 * legacy getClientState (22 keys) or spectator state (16 + 4 aliases).
 *   - players[] {position, username, pic}: iOS 1.2.0 reads pic
 *     (WirePayloads.RejoinEnvelope.hints); since V1_REMOVALS #19 A it is a
 *     stock number or null, a custom picture only its URL in avatarUrls.
 *     Its socketId (a voice glow fallback after the username match) went
 *     with V1_REMOVALS #14. Web lets it win for names and pictures
 *     (tableSync.applyTableSnapshot).
 *   - avatarUrls (when there is a URL; every socket since #19 F): iOS 1.2.0
 *     hints.
 *   - gameId; isLazy (rejoinSuccess); trump (spectator full state): what a
 *     web page from before #233 (2026-11-12) routes on (onRejoinSuccess
 *     data.gameId / data.isLazy, onSpectatorJoined data.players &&
 *     data.trump), so a tab left open across the deploy still rejoins and
 *     spectates. Current web and iOS 1.2.0 take them from the snapshot.
 *   - tournamentId (rejoinSuccess): web and iOS 1.2.0 (passed in `extra`).
 * `extra` keys go between those and the snapshot, which is last. The
 * snapshot's log leaves out chat from the socket's blocked users
 * (hideChatFrom).
 */
function carrierFor(game, socket, extra = {}) {
    const base = avatarWire.wireClientState(game, { gameId: game.gameId, players: carrierPlayers(game) });
    return {
        ...base,
        ...extra,
        ...gybExtra(game),
        snapshot: snapshotFor(game, socket.id, { hideChatFrom: hideChatFrom(socket), socket })
    };
}

/**
 * The usernames whose chat a snapshot log sent to `socket` leaves out: its
 * block list (socket.data.blockedUsers, a Set loaded at sign-in, restore,
 * sign-up and rejoinGame's token check, kept by blockUser / unblockUser).
 * null when none is loaded.
 */
function hideChatFrom(socket) {
    const blocked = socket?.data?.blockedUsers;
    return blocked instanceof Set && blocked.size > 0 ? blocked : null;
}

/** getClientState's isLazy for seat socket `sid` (the rejoinSuccess value). */
function wireIsLazy(game, sid) {
    const position = game.seatBySocket(sid);
    return position ? game.wireLazy(position) : false;
}

/**
 * A pure spectator just joined `game` (joinAsSpectator,
 * spectateTournamentGame): spectatorJoined split in two (V1_REMOVALS #8).
 *   1. The notice {username, spectatorCount} to the room EXCEPT the joiner
 *      (sequenced, socket.to(room)).
 *   2. The joiner's own full state + v2 snapshot (socket.emit), built after
 *      the notice, so snapshot.seq already counts it and the joiner's next
 *      room event is snapshot.seq + 1 (no gap, no resync).
 * Until then the notice went to the whole room after the full state, so
 * the joiner also logged "<itself> joined as a spectator" (ctr-17). Both
 * clients take a payload with a snapshot (or players + trump) as the full
 * state and anything else as the notice, so neither needs a change.
 * `notice` false skips step 1 (a family lobby's extras, who watch from the
 * start: one "X joined as a spectator" line per extra would only repeat the
 * lobby; the spectator badge lists them).
 */
function sendSpectatorJoin(game, socket, username, { notice = true } = {}) {
    if (notice) {
        game.broadcastExcept(socket, 'spectatorJoined', {
            username,
            spectatorCount: game.getSpectators().length
        });
    }
    socket.emit('spectatorJoined', carrierFor(game, socket, { trump: game.trump }));
}

/** The game a socket belongs to: mapped (seat owner, entrant) or spectating. */
function gameOf(socketId) {
    const game = gameManager.getPlayerGame(socketId);
    if (game) return game;
    const gameId = gameManager.spectatorGames.get(socketId);
    const spectated = gameId ? gameManager.getGameById(gameId) : null;
    return spectated && spectated.isSpectator(socketId) ? spectated : null;
}

/**
 * requestSnapshot {requestId?, customPics?, log?} -> stateSnapshot
 * {snapshot, requestId?, reason?}. A v2 client sends it on a seq gap
 * (README R2) or whenever it wants to redraw from the truth. customPics is
 * still accepted and ignored (V1_REMOVALS #19 C: no inline seat picture;
 * web on main and iOS 1.2.0 send customPics: false).
 */
function requestSnapshot(socket, io, data) {
    const req = data && typeof data === 'object' ? data : {};
    const game = gameOf(socket.id);
    // LIVE_PERSIST=on (deploy survival PR 5, the plan's 2.6): a socket in no
    // game may be mid-restore (its sign-in or rejoin in flight, or its
    // game pending on another instance / adoptable here). Every iOS build
    // reads not_in_game as "your game ended", so that reply waits (at most
    // 8 s) and then tells the truth: a snapshot if the rejoin seated it
    if (!game && pointerResolve.active()) {
        pointerResolve.deferSnapshot(socket, {
            seated: () => {
                const g = gameOf(socket.id);
                return Boolean(g && !g.isTerminal());
            },
            userOf: () => gameManager.getUserBySocketId(socket.id),
            answer: () => answerSnapshot(socket, req, gameOf(socket.id))
        }).catch(() => {
            if (pointerResolve.isLive(socket)) answerSnapshot(socket, req, gameOf(socket.id));
        });
        return;
    }
    answerSnapshot(socket, req, game);
}

/** The stateSnapshot reply for `game` (null or ended: not_in_game). */
function answerSnapshot(socket, req, game) {
    const reply = {
        snapshot: game && !game.isTerminal()
            ? snapshotFor(game, socket.id, { log: req.log !== false, hideChatFrom: hideChatFrom(socket), socket })
            : null,
    };
    if (reply.snapshot) Object.assign(reply, gybExtra(game));
    if (req.requestId !== undefined) reply.requestId = req.requestId;
    if (!reply.snapshot) reply.reason = 'not_in_game';
    socket.emit('stateSnapshot', reply);
}

module.exports = {
    tournamentInfo,
    botNameFor,
    snapshotFor,
    gybExtra,
    carrierFor,
    hideChatFrom,
    wireIsLazy,
    sendSpectatorJoin,
    requestSnapshot
};
