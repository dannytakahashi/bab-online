/**
 * Tournament voice (owner 2026-11-24: "in a tournament nobody had voice,
 * even with two humans at the same table"; docs/claude/voice.md,
 * "Tournament voice"). Two kinds of voice room, both whole-room, no voice
 * alone (the clients' rule), and neither has casualVoice (gameVoice.js):
 *
 *   1. A round's table. tableVoice.js decides its transport and its
 *      watchers and holds its room; this module announces the players of a
 *      table on the mesh: game:<id>, the seat owners (gameVoice.voiceRoomOf
 *      maps them already; offers relayed there before this module too).
 *      What was missing was the announcement: `announceTable` gives each
 *      connected human owner, at seating (right after positionUpdate), the
 *      owners before it in seat order (voicePeerList; it offers) and each
 *      of those a voicePeerJoined (the playAgain.voiceAtReturn pattern: one
 *      offer per pair, from the later one; shipped iOS ignores
 *      voicePeerJoined). Only table-capable sockets (`tableCapable`).
 *   2. The tournament room: tournament:<id>, the members on the tournament
 *      lobby screen (the lobby phase, between rounds, sitting a round out,
 *      back from a finished table while the others play). The membership is
 *      the record `tournament.voiceRoom` (socket-keyed, never saved:
 *      tournamentCodec DERIVED), entered when the server sends the member
 *      tournamentCreated / tournamentJoined (create, join, a reattach by
 *      username, returnToTournament) and left on everything that takes the
 *      socket off that screen: seated at a round's table, leaveTournament, a
 *      disconnect, joinMainRoom / a lobby / spectating, the tournament
 *      cancelled or cleaned up. Only sockets that sent the clientHello cap
 *      `tournamentVoice` enter (shipped iOS 1.2.5 (39) and older never start
 *      voice on their tournament lobby screen, so a web peer would offer to
 *      one and wait; cached web tabs from before it neither).
 *
 * Every change of the room goes through `change`: who was admitted before
 * and after, then voicePeerLeft (private, both ways) for every pair that
 * no longer shares the room, and for each newcomer, in entry order, a
 * voicePeerList of the admitted members before it (it offers) and a
 * voicePeerJoined to each of them. A member whose client entered the lobby
 * screen again (tournamentJoined while in the record) is listed again
 * (`relist`): its session may be new; a client skips a peer it is
 * connected to already.
 *
 * At most `maxRoom()` are admitted, the first to enter: env
 * TOURNAMENT_VOICE_MAX, read at call time, clamped to 2..20, default 20, the
 * ceiling (owner 2026-11-25: straight to 20 on the peer-to-peer mesh once
 * iOS 1.2.7 (41) is the floor; measured locally, 20 peers, 190/190 pairs,
 * 0% loss; the env can still lower it). The signaling rate limits
 * (rateLimiter.js) and the web's audio pool are sized for it, 19 calls each. A tournament
 * has no size limit, so the rest wait in the record, unannounced, and the
 * next in line is admitted (listed) when an admitted member leaves. A
 * waiting member whose client sent the clientHello cap
 * tournamentVoiceStatus is told so (private tournamentVoiceStatus
 * {admitted: false, cap}: "Voice is full (N people)"), and told again
 * ({admitted: true, cap}) when it is admitted.
 *
 * SFU rooms (VOICE_SFU=tournament, owner 2026-11-26; server/voice/sfu/,
 * docs/claude/voice.md "SFU voice (server)"): a room whose first member
 * enters while the flag is on and the Cloudflare app is configured is an
 * SFU room for as long as it has anyone in it (`t.voiceRoom.mode`; decided
 * again only when it is empty, so no live room ever switches transport). In
 * an SFU room the membership above is unchanged (enter / leave / relist /
 * close and every caller), but nothing of the mesh is sent: no
 * voicePeerList / voicePeerJoined / voicePeerLeft and no
 * tournamentVoiceStatus, ever. `change` hands the new membership to
 * sfu/sfuRoom.js, which admits the members with the cap `sfuVoice` (up to
 * its own safety ceiling, VOICE_SFU_ROOM_MAX, default 100) and keeps their
 * Cloudflare sessions; a member without the cap gets no voice there, and is
 * told once, privately, how to get it (`noteOldClient`). The
 * mesh's own cap with the flag on is 8 ("keep 8 as the direct limit":
 * `meshMax`); with the flag off it is TOURNAMENT_VOICE_MAX as before.
 */

'use strict';

const gameManager = require('../game/GameManager');
const clientInfo = require('../socket/clientInfo');
const { socketLogger } = require('../utils/logger');

const CAP = 'tournamentVoice';
const TABLE_CAP = 'casualSpectators';
// iOS's muted start (VoiceChatManager isSelfMuted = true) arrived in 1.2.3 (18);
// `assist` is sent from 1.2.3 (19)
const MUTED_START_CAP = 'assist';
const MUTED_START_IOS_BUILD = 18;
// The over-cap notice (tournamentVoiceStatus) goes only to a client that renders it
const STATUS_CAP = 'tournamentVoiceStatus';
const MAX_ROOM_DEFAULT = 20;
const MAX_ROOM_MIN = 2;
const MAX_ROOM_MAX = 20;

/**
 * The most members admitted to a tournament's voice room: env
 * TOURNAMENT_VOICE_MAX (a whole number; clamped to 2..20), else 20. Read at
 * call time, so a test or a restart with a new value needs no reload.
 */
function maxRoom(env = process.env) {
    const raw = env?.TOURNAMENT_VOICE_MAX;
    if (typeof raw !== 'string' || !/^\s*\d+\s*$/.test(raw)) return MAX_ROOM_DEFAULT;
    return Math.min(MAX_ROOM_MAX, Math.max(MAX_ROOM_MIN, Number.parseInt(raw, 10)));
}

// What a member without the cap sfuVoice is told in an SFU room (noteOldClient).
// Every line keeps the words "voice in this tournament lobby" (any case): the
// Android app knows the line by its text, to keep it as the lobby's banner
const UPDATE_LINES = {
    ios: 'Update BAB Online in the App Store to use voice in this tournament lobby.',
    web: 'Reload this page to use voice in this tournament lobby.',
    // Every build on Google Play sends sfuVoice, so only a test build gets this
    android: 'Update BAB Online in Google Play to use voice in this tournament lobby.',
};
const UPDATE_LINE_OTHER = 'Update the app to use voice in this tournament lobby.';

const lazyGameVoice = () => require('./gameVoice');
const tableVoice = () => require('./tableVoice');
const lazyLiveness = () => require('../socket/tournamentLiveness');
const sfuConfig = require('./sfu/config');
const sfuRoom = require('./sfu/sfuRoom');

/**
 * The most members admitted to a peer-to-peer tournament room: maxRoom(),
 * and with VOICE_SFU on at most 8 (owner 2026-11-26: "keep 8 as the direct
 * limit"; with the flag on a tournament room is an SFU room unless the app
 * is not configured, so this bounds that fallback). Flag off: unchanged.
 */
function meshMax(env = process.env) {
    const cap = maxRoom(env);
    return sfuConfig.flagOn(env) ? Math.min(cap, sfuConfig.MESH_MAX_WITH_SFU) : cap;
}

/** Is `t`'s voice room an SFU room (decided at its first entry)? */
const isSfu = (t) => t?.voiceRoom?.mode === 'sfu';

/** An empty room takes the transport the flag says now (VOICE_SFU read at call time). */
function settleMode(t) {
    const room = record(t);
    const empty = room.members.size === 0 && !(room.sfu && room.sfu.entries.size > 0);
    if (!room.mode || empty) room.mode = sfuConfig.sfuEnabled() ? 'sfu' : 'mesh';
    return room.mode;
}

/**
 * May `sid` be announced at a tournament table? The cap tournamentVoice
 * (this web bundle on, iOS from its next build), or an iOS build that starts
 * voice there MUTED: casualSpectators from a client that is not the web,
 * plus the cap `assist` (iOS 1.2.3 (19) and later, incl. the shipped 1.2.5
 * (39)) or an iOS build number of 18 or more (1.2.3 (18), the first with the
 * voice defaults: mic muted to start, no voice while the only human). Those
 * builds start voice at a tournament table on their own (GameContainerView,
 * once positionUpdate shows another human) and clear buffered peers and
 * offers on teardown, which was the old stale-socket worry (C10). iOS 1.2.2
 * (12) to 1.2.3 (17) send the same three caps (avatarUrl, casualSpectators,
 * playAgain) but start voice at every seat with the mic LIVE (the App
 * Store's 1.2.2 (13) among them; TestFlight's "1.2.3 (17)" is build 16's
 * code): announced, they would talk to the whole table, opponents included,
 * before anyone chose to (owner: starting muted). A web bundle without
 * tournamentVoice (a tab cached from before 2026-11-24) never starts voice
 * there: listed, it would buffer the peers forever, and an offer to it would
 * end as "voice unavailable" on the other side.
 */
function tableCapable(io, sid) {
    if (!sid || typeof sid !== 'string' || sid.startsWith('bot:')) return false;
    const socket = io?.sockets?.sockets?.get(sid);
    if (!socket) return false;
    if (clientInfo.hasCap(socket, CAP)) return true;
    const client = socket.data?.client;
    if (!client || client.client === 'web' || !clientInfo.hasCap(socket, TABLE_CAP)) return false;
    if (clientInfo.hasCap(socket, MUTED_START_CAP)) return true;
    return client.client === 'ios' && iosBuild(socket) >= MUTED_START_IOS_BUILD;
}

/** The iOS build number the socket reported (clientHello's build, else the User-Agent's: appBuild, which an Android app never sets), or NaN. */
function iosBuild(socket) {
    const hello = Number.parseInt(socket.data?.client?.build, 10);
    if (Number.isFinite(hello)) return hello;
    const ua = Number(socket.data?.appBuild);
    return Number.isFinite(ua) ? ua : NaN;
}

/**
 * Table voice at seating (gameHandlers.handleDrawComplete, right after
 * positionUpdate): the table's connected human owners at their seats, in
 * seat order; h_i gets voicePeerList of h_0..h_{i-1} and each of those a
 * voicePeerJoined{h_i}. A pair a loaded block list excludes is left out.
 * Why at seating and not at the assignment: both clients learn the other
 * human (their no-voice-alone company) only from positionUpdate, and a list
 * sent before the table's startDraw would reach a web page still on the
 * tournament lobby, whose room session the startDraw tears down with every
 * buffered peer, so the call would never be made.
 * @returns {number} pairs announced
 */
function announceTable(io, game) {
    if (!io || !game?.tournamentId || game.isTerminal?.()) return 0;
    const { gameVoiceMembers, blockedPair } = lazyGameVoice();
    const humans = gameVoiceMembers(game).filter((m) => tableCapable(io, m.socketId));
    let pairs = 0;
    for (let i = 1; i < humans.length; i++) {
        const me = humans[i];
        const earlier = humans.slice(0, i).filter((e) => !blockedPair(io, me.socketId, me.username, e.socketId, e.username));
        if (earlier.length === 0) continue;
        io.to(me.socketId).emit('voicePeerList', { peers: earlier.map((e) => ({ socketId: e.socketId, username: e.username })) });
        for (const e of earlier) io.to(e.socketId).emit('voicePeerJoined', { socketId: me.socketId, username: me.username });
        pairs += earlier.length;
    }
    if (pairs > 0) socketLogger.info('Voice: tournament table announced', { gameId: game.gameId, humans: humans.length, pairs });
    return pairs;
}

/*
 * A tournament table between its seats' creation and its seating's
 * positionUpdate (gameHandlers.handleDrawComplete's reveal hold): an owner
 * back at its seat then (seatLifecycle.announceOwnerVoice) is listed to
 * nobody, since announceTable lists every connected owner a moment later;
 * listed both then, a pair whose rejoiner sits earlier would get a
 * voicePeerList each way and both sides would offer (shipped iOS answers a
 * crossing offer by closing its own call). Never saved: a restored table is
 * past its seating.
 */
const seatingPending = new WeakSet();

/** The reveal hold is over: the table's owners may be connected. */
function releaseSeating(game) {
    seatingPending.delete(game);
}

/** handleDrawComplete, the seats made and the reveal hold begun (a tournament table only). */
function holdSeating(game) {
    if (game?.tournamentId) seatingPending.add(game);
}

/** Is `game` in its reveal hold (its owners not announced yet)? */
function seatingHeld(game) {
    return !!game && seatingPending.has(game);
}

// ==================== the tournament room ====================

function record(t) {
    if (!t.voiceRoom) t.voiceRoom = { order: 0, members: new Map() };
    return t.voiceRoom;
}

/** Still the registered, live tournament (a cancelled or cleaned-up one has no room). */
function registered(t) {
    return !!t && !t.retired && gameManager.tournaments.get(t.tournamentId) === t;
}

/** The admitted mesh members, in entry order: [{socketId, username}] (at most meshMax()). */
function admitted(t, cap = meshMax()) {
    if (!t?.voiceRoom) return [];
    return [...t.voiceRoom.members.entries()]
        .sort((a, b) => a[1].order - b[1].order)
        .slice(0, cap)
        .map(([socketId, e]) => ({ socketId, username: e.username }));
}

/** The members waiting in line (in the record, past the cap), as a Set of socket ids. */
function waitingIds(t, admittedList) {
    if (!t?.voiceRoom) return new Set();
    const ids = new Set(admittedList.map((p) => p.socketId));
    return new Set([...t.voiceRoom.members.keys()].filter((sid) => !ids.has(sid)));
}

/** The private over-cap notice, only to a socket with the cap tournamentVoiceStatus. */
function sendStatus(io, sid, admittedNow, cap) {
    if (!clientInfo.socketHasCap(io, sid, STATUS_CAP)) return;
    io.to(sid).emit('tournamentVoiceStatus', { admitted: admittedNow, cap });
}

/**
 * Apply `mutate(members)` to the room, then tell the sockets: every pair
 * that was admitted together and no longer is gets voicePeerLeft both ways
 * (a disconnected socket's copy goes nowhere); every newly admitted member,
 * in entry order, voicePeerList of the admitted ones before it, and each of
 * those voicePeerJoined.
 */
function change(io, t, mutate, opts = {}) {
    if (isSfu(t)) {
        // An SFU room: the roster is sfuRoom's, and no mesh event is ever sent
        mutate(record(t).members);
        sfuRoom.sync(io, t, opts);
        return;
    }
    const cap = meshMax();
    const before = admitted(t, cap);
    const waitingBefore = waitingIds(t, before);
    mutate(record(t).members);
    const after = admitted(t, cap);
    if (!io) return;
    // The over-cap notice: a member that now waits in line and did not
    // before (a newcomer past the cap), and one that waited and is in now
    const waitingAfter = waitingIds(t, after);
    for (const sid of waitingAfter) if (!waitingBefore.has(sid)) sendStatus(io, sid, false, cap);
    for (const p of after) if (waitingBefore.has(p.socketId)) sendStatus(io, p.socketId, true, cap);
    if (waitingAfter.size > waitingBefore.size) {
        socketLogger.info('Voice: tournament room full', { tournamentId: t.tournamentId, cap, waiting: waitingAfter.size });
    }
    const afterIds = new Set(after.map((p) => p.socketId));
    const beforeIds = new Set(before.map((p) => p.socketId));
    const told = new Set();
    for (const gone of before.filter((p) => !afterIds.has(p.socketId))) {
        for (const other of before) {
            if (other.socketId === gone.socketId) continue;
            const key = [gone.socketId, other.socketId].sort().join('|');
            if (told.has(key)) continue;
            told.add(key);
            io.to(other.socketId).emit('voicePeerLeft', { socketId: gone.socketId });
            io.to(gone.socketId).emit('voicePeerLeft', { socketId: other.socketId });
        }
    }
    const { blockedPair } = lazyGameVoice();
    const present = before.filter((p) => afterIds.has(p.socketId));
    for (const me of after.filter((p) => !beforeIds.has(p.socketId))) {
        const listed = present.filter((p) => !blockedPair(io, me.socketId, me.username, p.socketId, p.username));
        if (listed.length > 0) {
            io.to(me.socketId).emit('voicePeerList', { peers: listed });
            for (const p of listed) io.to(p.socketId).emit('voicePeerJoined', { socketId: me.socketId, username: me.username });
        }
        present.push(me);
    }
}

/** Is `sid` where the tournament room is: a member of `t`, connected, in no lobby or game, not spectating? */
function onLobbyScreen(io, t, sid) {
    if (gameManager.playerTournaments.get(sid) !== t.tournamentId) return false;
    if (gameManager.playerGames.has(sid) || gameManager.playerLobbies.has(sid) || gameManager.spectatorGames.has(sid)) return false;
    const player = t.players.get(sid);
    return !!player && player.connected !== false && !!io?.sockets?.sockets?.get(sid);
}

/**
 * A member without the cap sfuVoice entered `t`'s SFU room, where it gets no
 * voice: one private system line says what to do (a web tab from before the
 * cap: a reload; iOS 41 to 57, upgrade-gated since MIN_IOS_BUILD 58: the App
 * Store; Android: not there yet; anything else: an update).
 * Once per user per tournament per process (`voiceRoom.updateNoted`, by
 * username, never saved), so a reconnect, a return or a relist does not
 * repeat it. Like cutForABuck.legacyLines it is never stored: the shared
 * history (t.messages, sent whole on every tournamentJoined) neither holds
 * nor doubles it.
 */
function noteOldClient(io, t, sid, username) {
    const room = record(t);
    if (!room.updateNoted) room.updateNoted = new Set();
    if (room.updateNoted.has(username)) return;
    room.updateNoted.add(username);
    const client = io.sockets.sockets.get(sid)?.data?.client?.client;
    const line = Object.hasOwn(UPDATE_LINES, client) ? UPDATE_LINES[client] : UPDATE_LINE_OTHER;
    io.to(sid).emit('tournamentMessage', lazyLiveness().systemLine(line));
}

/**
 * The member `sid` was just sent tournamentCreated / tournamentJoined (it
 * shows the tournament lobby): it enters the room (or, already in it, is
 * listed again). Nothing for a socket without the cap, outside the lobby
 * screen, or in a complete tournament for a socket without the cap
 * cutForABuck (its results window takes no new voice there: those clients
 * show a results overlay, not a room). Any older entry
 * of the same user (a reattach on a new socket while the old one is still
 * half-open) goes, and the new socket takes its place in line.
 */
function enter(io, t, sid) {
    if (!io || !registered(t)) return false;
    if (!clientInfo.socketHasCap(io, sid, CAP) || !onLobbyScreen(io, t, sid)) return false;
    // The complete phase (Cut for a buck, 2026-11-25): a client with the cap
    // cutForABuck shows the final results in the lobby, with its mic; one
    // without it shows its results overlay, never a room
    if (t.phase === 'complete' && !clientInfo.socketHasCap(io, sid, 'cutForABuck')) return false;
    const username = t.players.get(sid)?.username ?? gameManager.getUserBySocketId(sid)?.username ?? null;
    if (!username) return false;
    // Out of every table's room: a finished table's score screen, a watched table, a seat left behind
    tableVoice().leaveOtherRooms(io, t, username);
    // Another room this socket was in (a finished tournament's) goes first
    leaveSocket(io, sid, { except: t });
    const room = record(t);
    if (room.members.has(sid)) {
        relist(io, t, sid);
        if (isSfu(t)) return true;
        // its lobby screen was drawn again: say where it stands again (a
        // client keeps the note across a redraw, so an admitted one clears it)
        const cap = meshMax();
        sendStatus(io, sid, admitted(t, cap).some((p) => p.socketId === sid), cap);
        return true;
    }
    settleMode(t);
    // sfuVoice: the client can join an SFU room (only such members get voice there)
    const sfu = clientInfo.socketHasCap(io, sid, sfuRoom.CAP);
    change(io, t, (members) => {
        // A newer socket of the same user keeps that entry's place in line
        let order = null;
        for (const [other, e] of [...members]) {
            if (e.username !== username) continue;
            order = order === null ? e.order : Math.min(order, e.order);
            members.delete(other);
        }
        members.set(sid, { username, order: order ?? ++room.order, sfu });
    });
    if (isSfu(t)) {
        socketLogger.info('Voice: tournament room entered', { tournamentId: t.tournamentId, socketId: sid, sfu: true, sfuVoice: sfu, members: room.members.size });
        if (!sfu) noteOldClient(io, t, sid, username);
        return true;
    }
    const inVoice = admitted(t).some((p) => p.socketId === sid);
    // Admitted at once: say so, so a note carried over from an earlier
    // socket (a reconnect, a deploy handoff rebuilding the room in a new
    // order) clears; a newcomer past the cap already got {admitted: false}
    if (inVoice) sendStatus(io, sid, true, meshMax());
    socketLogger.info('Voice: tournament room entered', { tournamentId: t.tournamentId, socketId: sid, admitted: inVoice, members: room.members.size });
    return true;
}

/** `sid` (already admitted) is listed again: voicePeerList of every other admitted member, voicePeerJoined to each. */
function relist(io, t, sid) {
    if (isSfu(t)) return sfuRoom.relist(io, t, sid);
    const all = admitted(t);
    const me = all.find((p) => p.socketId === sid);
    if (!me) return;
    const { blockedPair } = lazyGameVoice();
    const listed = all.filter((p) => p.socketId !== sid && !blockedPair(io, sid, me.username, p.socketId, p.username));
    if (listed.length === 0) return;
    io.to(sid).emit('voicePeerList', { peers: listed });
    for (const p of listed) io.to(p.socketId).emit('voicePeerJoined', { socketId: sid, username: me.username });
}

/** `sids` leave `t`'s room (seated at a round's table, a leave, a disconnect). */
function leave(io, t, sids) {
    const list = [].concat(sids).filter(Boolean);
    if (!t?.voiceRoom || !list.some((sid) => t.voiceRoom.members.has(sid))) return false;
    change(io, t, (members) => {
        for (const sid of list) members.delete(sid);
    });
    return true;
}

/**
 * `username`'s tournament membership moved to the socket `keepSid` (a rejoin
 * at its table on another tab: seatLifecycle.reattachTournament): any other
 * socket of that user still in `t`'s room no longer belongs to `t` and
 * leaves it (voicePeerLeft both ways; it held a place and every newcomer
 * would list it, and an offer to it is refused not_peers).
 * `members`: also a socket that still belongs to `t` (a tab parked on the
 * lobby screen while its user watches a table from a newer one).
 */
function leaveUser(io, t, username, keepSid, { members = false } = {}) {
    if (!t?.voiceRoom || !username) return false;
    const stale = [...t.voiceRoom.members.entries()]
        .filter(([sid, e]) => sid !== keepSid && e.username === username &&
            (members || gameManager.playerTournaments.get(sid) !== t.tournamentId))
        .map(([sid]) => sid);
    return stale.length > 0 && leave(io, t, stale);
}

/**
 * `sid` leaves whatever tournament room holds it (but `except`), a table's
 * included (tableVoice.leaveSocket; `exceptGame`: it goes to watch that table).
 */
function leaveSocket(io, sid, { except = null, exceptGame = null } = {}) {
    let left = false;
    for (const t of gameManager.tournaments.values()) {
        if (t === except || !t.voiceRoom?.members.has(sid)) continue;
        left = leave(io, t, sid) || left;
    }
    return tableVoice().leaveSocket(io, sid, { exceptGame }) || left;
}

/** Everyone leaves, the tables' rooms too (cancel, the results window's end). */
function closeRoom(io, t) {
    tableVoice().closeAll(io, t);
    if (!t?.voiceRoom) return;
    const sfuLeft = isSfu(t) && t.voiceRoom.sfu && t.voiceRoom.sfu.entries.size > 0;
    if (t.voiceRoom.members.size === 0 && !sfuLeft) return;
    change(io, t, (members) => members.clear(), { closing: true });
}

/**
 * The voice room `sid` is in through a tournament, or null: an admitted
 * member of a registered tournament it still belongs to, on the lobby
 * screen (gameVoice.voiceRoomOf asks this last, after lobby / game /
 * voice spectator).
 */
function roomOf(sid) {
    const tid = gameManager.playerTournaments.get(sid);
    if (tid === undefined) return null;
    const t = gameManager.tournaments.get(tid);
    if (!registered(t) || !t.voiceRoom?.members.has(sid)) return null;
    if (gameManager.playerGames.has(sid) || gameManager.playerLobbies.has(sid) || gameManager.spectatorGames.has(sid)) return null;
    // An SFU room is its own kind: voiceHandlers.authorize relays no mesh
    // signal there ('sfu_room'), TURN is still handed out
    if (isSfu(t)) return sfuRoom.isMember(t, sid) ? `sfu:${tid}` : null;
    return admitted(t).some((p) => p.socketId === sid) ? `tournament:${tid}` : null;
}

module.exports = {
    CAP,
    STATUS_CAP,
    MAX_ROOM_DEFAULT,
    MAX_ROOM_MIN,
    MAX_ROOM_MAX,
    maxRoom,
    meshMax,
    isSfu,
    tableCapable,
    announceTable,
    holdSeating,
    releaseSeating,
    seatingHeld,
    admitted,
    enter,
    relist,
    leave,
    leaveUser,
    leaveSocket,
    closeRoom,
    roomOf,
};
