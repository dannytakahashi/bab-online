/**
 * Voice at a tournament's table (docs/claude/voice.md, "Tournament table
 * voice"): which transport the table uses, who is in its room, and who is
 * told what. A casual game's voice is gameVoice.js's, the tournament lobby's
 * tournamentVoice.js's.
 *
 * A table has one host, made when its seating is announced (`open`) or, after
 * a deploy, when the first person is back, held in its tournament's
 * `t.voiceTables` (Map gameId -> host, never saved):
 *   {kind: 'table', tournamentId, gameId, t, game, mode, over, order, lastIo,
 *    told, voiceRoom: {mode, order, members, sfu}}
 *   game      the live game, null once `over`
 *   mode      'sfu': its own Cloudflare room (sfu/sfuRoom.js, which takes the
 *             host where it takes a tournament). 'mesh': peer to peer, as
 *             tournamentVoice.announceTable and seatLifecycle announce it. A
 *             table is an SFU room unless a connected owner at its seat needs
 *             the mesh (its app starts voice at a tournament table but did
 *             not send both `sfuVoice` and `sfuTables`) or
 *             config.tablesEnabled() is false. It may go from the SFU to the
 *             mesh once, when such an owner comes (`toMesh`), never back
 *   over      the game is gone. The room goes on for the people on the score
 *             screen, its members as they were, until each goes somewhere
 *             else; sfuRoom takes the host out with its last member
 *   told      the sockets that got a voiceSettings here
 *   voiceRoom.members  sid -> {username, order, sfu: true}
 *
 * Membership is derived, never tracked: `refresh` rebuilds it from the seats
 * (every connected owner, one who watches a bot play its seat included) and
 * `game.voiceSpectators` (the tournament's members watching the table,
 * admitted by `admitWatcher`), one row per username, an owner first. Call it
 * after anything that changes either. A seat's owner on a parked socket
 * (sessionIdentity: a newer tab has the session) has no place in an SFU room:
 * its person is wherever the newer tab is. No watcher limit in an SFU room but
 * config.roomMax(); a mesh table holds MAX_VOICE_PEOPLE in all.
 *
 * Only a socket with both caps gets anything of a table's SFU room. A mesh
 * table without a voice watcher sends exactly what it did before there were
 * watchers: no voiceSettings (`sendSettings`); only an owner watching a bot
 * play the seat, who has no voice at a mesh, is told role none, on a client
 * with both caps (`tellNoPlace`).
 *
 * Voice never stops a game: what the seats, the draw and a retire call here
 * is `contained` (a throw is logged and the caller goes on).
 *
 * On a move the order is always: `out` of the old room, the carrier
 * (rejoinSuccess / restorePlayerState / spectatorJoined, or positionUpdate),
 * the new room's roster, voiceSettings.
 */

'use strict';

const gameManager = require('../game/GameManager');
const clientInfo = require('../socket/clientInfo');
const { Controller, Presence } = require('../game/SeatState');
const config = require('./sfu/config');
const { socketLogger } = require('../utils/logger');

const SFU_CAP = 'sfuVoice';
const TABLES_CAP = 'sfuTables';

// lazy: the voice modules require each other
const gameVoice = () => require('./gameVoice');
const tournamentVoice = () => require('./tournamentVoice');
const sfuRoom = () => require('./sfu/sfuRoom');

// sid -> the host whose room it is in (one at most)
const sidIndex = new Map();

/** `host`'s members changed: the index follows. */
function reindex(host) {
    for (const [sid, h] of sidIndex) if (h === host) sidIndex.delete(sid);
    for (const sid of host.voiceRoom.members.keys()) sidIndex.set(sid, host);
}

/** The host whose room `sid` is in, or null. */
const hostOf = (sid) => sidIndex.get(sid) ?? null;

/** Every SFU host of the registered tournaments. */
function hosts() {
    const all = [];
    for (const t of gameManager.tournaments.values()) {
        if (t.retired || !t.voiceTables) continue;
        for (const host of t.voiceTables.values()) if (host.voiceRoom.mode === 'sfu') all.push(host);
    }
    return all;
}

/** `game`'s tournament while it is registered, else null. */
function tournamentOf(game) {
    const t = game?.tournamentId ? gameManager.tournaments.get(game.tournamentId) : null;
    return t && !t.retired ? t : null;
}

const hostOfGame = (game) => tournamentOf(game)?.voiceTables?.get(game.gameId) ?? null;

/** Is `host` still held by its registered tournament? */
const registered = (host) => !host.t.retired && gameManager.tournaments.get(host.tournamentId) === host.t &&
    host.t.voiceTables.get(host.gameId) === host;

/** Is `host`'s game still played? (Terminal but not retired yet counts as over.) */
const inPlay = (host) => registered(host) && !!host.game && !host.game.isTerminal();

/** A table that has voice: in play, seated, and its seating announced. */
const seated = (game) => !!game?.tournamentId && !game.isTerminal() && !game.entrants && !tournamentVoice().seatingHeld(game);

/** Can `sid` be in a table's SFU room? */
const capable = (io, sid) => clientInfo.socketHasCap(io, sid, SFU_CAP) && clientInfo.socketHasCap(io, sid, TABLES_CAP);

/**
 * The connected owners who are still members of `t`, in seat order:
 * [{socketId, username, atSeat, parked}]. atSeat false: watching a bot play
 * the seat (ownerView 'watch'), a member of an SFU room only. parked: a newer
 * tab has the session (not while that sign-in is still being checked).
 */
function owners(io, game, t) {
    const parked = (sid) => {
        const superseded = io?.sockets?.sockets?.get(sid)?.data?.superseded;
        return !!superseded && !superseded.pending;
    };
    return game.seatList()
        .filter((s) => s.presence === Presence.CONNECTED && s.ownerSocketId && s.ownerUsername && t.getPlayerByUsername(s.ownerUsername))
        .map((s) => ({
            socketId: s.ownerSocketId,
            username: s.ownerUsername,
            atSeat: s.controller === Controller.HUMAN || s.ownerView === 'seat',
            parked: parked(s.ownerSocketId),
        }));
}

/** Does an owner at its seat have table voice only over the mesh? */
const meshNeeded = (io, list) => list.some((o) => o.atSeat && tournamentVoice().tableCapable(io, o.socketId) && !capable(io, o.socketId));

/** `game`'s host, made if missing; null when the table has no voice (yet) or its tournament is not registered. */
function ensureHost(io, game) {
    const t = tournamentOf(game);
    if (!t || !seated(game)) return null;
    t.voiceTables ??= new Map();
    let host = t.voiceTables.get(game.gameId);
    if (!host) {
        if (!io) return null;
        const mode = config.tablesEnabled() && !meshNeeded(io, owners(io, game, t)) ? 'sfu' : 'mesh';
        host = {
            kind: 'table', tournamentId: t.tournamentId, gameId: game.gameId, t, game, mode, over: false,
            order: 0, lastIo: io, told: new Set(),
            voiceRoom: { mode, order: 0, members: new Map(), sfu: null },
        };
        t.voiceTables.set(game.gameId, host);
        socketLogger.info('Voice: tournament table opened', { tournamentId: t.tournamentId, gameId: game.gameId, mode });
    }
    if (io) host.lastIo = io;
    game.voiceSpectators ??= new Map();
    return host;
}

/**
 * The table's seating (gameHandlers.handleDrawComplete, right after
 * positionUpdate): its owners are connected, then the members who watched
 * the draw are admitted, in the order they came.
 */
function open(io, game) {
    tournamentVoice().releaseSeating(game);
    const host = ensureHost(io, game);
    if (!host || host.mode === 'mesh') tournamentVoice().announceTable(io, game);
    if (!host) return;
    if (host.mode === 'sfu') gameVoice().refreshVoice(io, game);
    for (const sid of [...game.spectators.keys()]) admitWatcher(io, game, sid);
}

/**
 * Bring the table's room in line with its seats and voice watchers.
 * `carrierTo`: a socket that was just sent a carrier; it always gets a roster
 * after it, also when its place in the room did not change.
 * @returns {'none'|'mesh'|'sfu'|'switched'} none: no voice at this table now;
 *   mesh: the caller announces its pairs; switched: it became a mesh just
 *   now and every pair is announced
 */
function refresh(io, game, { carrierTo = null } = {}) {
    if (!seated(game)) return 'none';
    const t = tournamentOf(game);
    if (!t) return 'mesh';
    const host = ensureHost(io, game);
    if (!host) return 'none';
    io = host.lastIo;
    for (const [sid, e] of [...game.voiceSpectators]) {
        if (!t.getPlayerByUsername(e.username)) gameVoice().removeVoiceSpectator(io, game, sid, { sync: false });
    }
    if (host.mode === 'mesh') {
        if (carrierTo !== null) tellNoPlace(io, host, carrierTo);
        return 'mesh';
    }
    const list = owners(io, game, t);
    if (meshNeeded(io, list)) {
        toMesh(io, host);
        return 'switched';
    }
    const { members } = host.voiceRoom;
    const already = carrierTo !== null && members.has(carrierTo);
    members.clear();
    const names = new Set();
    for (const { socketId, username } of [...list.filter((o) => !o.parked), ...gameVoice().spectatorsInOrder(game)]) {
        if (names.has(username) || !capable(io, socketId)) continue;
        names.add(username);
        members.set(socketId, { username, order: members.size, sfu: true });
    }
    // One room per person: whoever is back here leaves the tournament's other
    // tables, and its lobby (a tab parked on that screen)
    if (members.has(carrierTo)) {
        const { username } = members.get(carrierTo);
        leaveOtherRooms(io, t, username, game.gameId);
        tournamentVoice().leaveUser(io, t, username);
    }
    sfuRoom().sync(io, host);
    reindex(host);
    if (already) sfuRoom().relist(io, host, carrierTo);
    return 'sfu';
}

/**
 * Admit `sid`, a pure spectator of `game` (it was just sent spectatorJoined),
 * to the table's voice: only a member of this very tournament, on a client
 * with both caps, that belongs nowhere else. A watcher of the draw is left
 * for `open`.
 * @returns {boolean} admitted
 */
function admitWatcher(io, game, sid) {
    const t = tournamentOf(game);
    if (!t || game.isTerminal() || !game.isSpectator(sid) || !capable(io, sid)) return false;
    const activity = gameManager.activityOf(sid);
    if (activity && !(activity.kind === 'tournament' && activity.id === game.tournamentId && !activity.gameId)) return false;
    const username = game.spectators.get(sid)?.username ?? gameManager.getUserBySocketId(sid)?.username ?? null;
    if (!username || !t.getPlayerByUsername(username)) return false;
    const host = ensureHost(io, game);
    if (!host) return false;
    // Their own seat's socket is in the room already (another tab): one person, one place
    if (owners(io, game, t).some((o) => o.username === username && (host.mode === 'sfu' ? !o.parked : o.atSeat))) return false;
    leaveOtherRooms(io, t, username, game.gameId);
    // A tab parked on the lobby screen would keep the person in that room too
    tournamentVoice().leaveUser(io, t, username);
    const watchers = game.voiceSpectators;
    for (const [other, e] of [...watchers]) {
        if (other !== sid && e.username === username) gameVoice().removeVoiceSpectator(io, game, other, { sync: false });
    }
    if (host.mode === 'sfu') {
        if (!watchers.has(sid)) watchers.set(sid, { username, order: ++host.order, fromLobby: false });
        gameVoice().refreshVoice(io, game, { carrierTo: sid });
        return watchers.has(sid);
    }
    if (watchers.has(sid)) {
        tell(io, host, sid);
        return true;
    }
    if (gameVoice().humanSeatsOrEntrants(game) + watchers.size >= gameVoice().MAX_VOICE_PEOPLE) {
        socketLogger.info('Voice: watcher not admitted, voice is full', { tournamentId: host.tournamentId, gameId: game.gameId, socketId: sid });
        tell(io, host, sid);
        return false;
    }
    watchers.set(sid, { username, order: ++host.order, fromLobby: false });
    // The players learn that watchers count as company before they hear of this one
    gameVoice().refreshVoice(io, game);
    gameVoice().announceSpectator(io, game, sid, username);
    socketLogger.info('Voice: watcher admitted', { tournamentId: host.tournamentId, gameId: game.gameId, socketId: sid });
    return true;
}

/**
 * An owner who needs the mesh came to an SFU table: everyone is out of the
 * SFU room, each pair of owners is announced once, and the voice watchers
 * are admitted again in their order (past MAX_VOICE_PEOPLE: role none).
 */
function toMesh(io, host) {
    const { game } = host;
    const watchers = gameVoice().spectatorsInOrder(game);
    game.voiceSpectators.clear();
    host.voiceRoom.members.clear();
    sfuRoom().sync(io, host, { closing: true });
    host.mode = host.voiceRoom.mode = 'mesh';
    reindex(host);
    socketLogger.info('Voice: tournament table moved to the mesh', { tournamentId: host.tournamentId, gameId: host.gameId, watchers: watchers.length });
    tournamentVoice().announceTable(io, game);
    tellNoPlace(io, host);
    for (const { socketId } of watchers) admitWatcher(io, game, socketId);
}

/**
 * voiceSettings role none to the owners who watch a bot play their seat at a
 * mesh table (`only`: that socket alone, which was just sent its carrier):
 * nobody there hears them until /active, so their microphone must not look
 * live. Only to a client with both caps; the others hear nothing, as before.
 */
function tellNoPlace(io, host, only = null) {
    for (const o of owners(io, host.game, host.t)) {
        if (!o.atSeat && (only === null || o.socketId === only) && capable(io, o.socketId)) tell(io, host, o.socketId);
    }
}

/** `sid` leaves the room of `host`, whose game is over: a dropped member keeps its session for the grace. */
function leaveScoreScreen(io, host, sid) {
    host.voiceRoom.members.delete(sid);
    // A tournament gone from memory (deleted, handed off) tells nobody anything
    if (registered(host)) sfuRoom().sync(io || host.lastIo, host);
    reindex(host);
}

/**
 * `sid` goes somewhere else: out of a finished table's room, and out of the
 * voice of a live table it watches. An owner at a live table is left alone
 * (the seat decides). `exceptGame`: it goes to watch that game, so a watch
 * of a live table ends in GameManager.leaveSpectating, once the new one is
 * accepted.
 */
function leaveSocket(io, sid, { exceptGame = null } = {}) {
    const host = hostOf(sid);
    if (host && !inPlay(host)) {
        if (host.gameId === exceptGame) return false;
        leaveScoreScreen(io, host, sid);
        return true;
    }
    if (exceptGame !== null) return false;
    const watched = gameManager.games.get(gameManager.spectatorGames.get(sid));
    return !!watched?.tournamentId && gameVoice().removeVoiceSpectator(io, watched, sid);
}

/** A voice watcher's row is gone from an SFU table's `game` (gameVoice.removeVoiceSpectator): out of the room. */
function watcherLeft(io, game, sid) {
    const host = hostOfGame(game);
    if (inPlay(host)) gameVoice().refreshVoice(io, game);
    else leaveScoreScreen(io, host, sid);
}

/**
 * `username` is in no table room of `t` but `keepGameId`'s from now on,
 * whichever socket holds the place and also while it is away in its grace.
 */
function leaveOtherRooms(io, t, username, keepGameId = null) {
    if (!t?.voiceTables || !username) return;
    for (const host of [...t.voiceTables.values()]) {
        if (host.gameId === keepGameId) continue;
        for (const [sid, e] of [...(host.game?.voiceSpectators || [])]) {
            if (e.username === username) gameVoice().removeVoiceSpectator(io || host.lastIo, host.game, sid, { sync: false });
        }
        if (host.mode !== 'sfu') continue;
        sfuRoom().expel(io || host.lastIo, host, username);
        reindex(host);
    }
}

/** `game` is retired (GameManager._retire): its SFU room stays for the score screen, a mesh needs no host. */
function gameOver(game) {
    const host = hostOfGame(game);
    if (!host) return;
    host.over = true;
    host.game = null;
    if (host.mode === 'sfu') sfuRoom().releaseOver(host);
    else host.t.voiceTables.delete(host.gameId);
}

/** The tournament is gone (cancelled, deleted, cleaned up): everyone is out of every table's room. */
function closeAll(io, t) {
    const close = contained('close', (host) => {
        host.game?.voiceSpectators?.clear();
        host.voiceRoom.members.clear();
        reindex(host);
        if (host.mode === 'sfu') sfuRoom().sync(io || host.lastIo, host, { closing: true });
    });
    for (const host of [...(t?.voiceTables?.values() || [])]) close(host);
    t?.voiceTables?.clear();
}

/** `sfu:<tournamentId>/<gameId>` for a member of a table's SFU room, else null. */
function roomOf(sid) {
    const host = hostOf(sid);
    return host && registered(host) && sfuRoom().isMember(host, sid) ? `sfu:${sfuRoom().roomKey(host)}` : null;
}

/** Is `game`'s voice an SFU room? */
const isSfuTable = (game) => hostOfGame(game)?.mode === 'sfu';

/** The io `game`'s table last saw. */
const ioOf = (game) => hostOfGame(game)?.lastIo ?? null;

/** Did `sid` ever get a voiceSettings at this table? */
const wasTold = (game, sid) => !!hostOfGame(game)?.told.has(sid);

/** The voiceSettings payload for `sid` (every field as in a casual game: gameVoice.settingsFor), or null. */
function settingsFor(game, sid) {
    const host = hostOfGame(game);
    if (!host) return null;
    let role = 'none';
    if (host.mode === 'mesh' || host.voiceRoom.members.has(sid)) {
        if (gameVoice().gameVoiceMembers(game).some((m) => m.socketId === sid)) role = 'player';
        else if (host.mode === 'sfu' || game.voiceSpectators.has(sid)) role = 'spectator';
    }
    return { gameId: game.gameId, host: null, spectatorsCanTalk: true, role, canTalk: role !== 'none', canChange: false };
}

function tell(io, host, sid) {
    if (gameVoice().sendVoiceSettings(io, host.game, sid)) host.told.add(sid);
}

/**
 * voiceSettings after a change. An SFU room: every member. A mesh: with a
 * voice watcher, the watchers and the players with voice here; without one
 * only a player who got one before (it left an SFU room, or the last watcher
 * went), so a table nobody watches in voice sends none.
 */
function sendSettings(io, game) {
    const host = hostOfGame(game);
    if (!host || !seated(game)) return;
    io = io || host.lastIo;
    let targets;
    if (host.mode === 'sfu') {
        targets = [...host.voiceRoom.members.keys()];
    } else {
        const players = gameVoice().gameVoiceMembers(game).map((m) => m.socketId);
        const watchers = [...game.voiceSpectators.keys()];
        targets = watchers.length > 0
            ? [...players.filter((sid) => tournamentVoice().tableCapable(io, sid)), ...watchers]
            : players.filter((sid) => host.told.has(sid));
    }
    for (const sid of targets) tell(io, host, sid);
}

/**
 * `fn` for the game code that calls it: an error in a table's voice is logged
 * and answers `fallback`, never thrown into a deal, a drop or a retire.
 */
function contained(step, fn, fallback = undefined) {
    return (...args) => {
        try {
            return fn(...args);
        } catch (error) {
            socketLogger.error('Voice: a tournament table\'s voice failed', { step, error: error.message, stack: error.stack });
            return fallback;
        }
    };
}

module.exports = {
    TABLES_CAP,
    ensureHost,
    open: contained('open', open),
    refresh: contained('refresh', refresh, 'none'),
    admitWatcher: contained('admitWatcher', admitWatcher, false),
    toMesh,
    leaveSocket: contained('leaveSocket', leaveSocket, false),
    watcherLeft: contained('watcherLeft', watcherLeft),
    leaveOtherRooms: contained('leaveOtherRooms', leaveOtherRooms),
    gameOver: contained('gameOver', gameOver),
    closeAll,
    reindex,
    hostOf,
    hosts,
    roomOf,
    isSfuTable,
    ioOf,
    wasTold,
    settingsFor,
    sendSettings: contained('sendSettings', sendSettings),
};
