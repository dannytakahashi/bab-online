/**
 * "Same room" voice: people sitting together in one physical room mark each
 * other so their devices stop playing each other (the acoustic loop: one
 * device's speaker into the other's microphone and back, a howl). Only the
 * playback stops, on the clients: microphones, calls and speaking detection
 * are untouched, and nothing here touches audio. docs/claude/voice.md,
 * "Same room".
 *
 * State (module level, in memory only: never saved, lost on a restart or a
 * deploy; every payload carries the process's bootId so a client that sees a
 * new one re-asserts its last group with restore: true):
 *   edges   Map key -> {a, b, apartSince}  one per marked pair (a < b)
 *   links   Map username -> Set<username>  the same edges, by end
 *   hinted  Map pairKey -> ms              same-network hints already sent
 * A group is a connected component of edges (at most MAX_GROUP people); a
 * mark between two people adds their edge, an Undo removes edges, so a
 * mistaken mark never drags the marked person's own room-mates along when
 * it is undone. Identity is the username (socket ids change on every
 * reconnect; the SFU has none on the wire), compared exactly.
 *
 * Who gets what (only sockets with the clientHello cap `sameRoom`; a capless
 * socket's c2s is dropped and it never gets an s2c, so its wire is
 * byte-identical):
 *   getVoiceSameRoom -> voiceSameRoom {bootId, group, peers} to that socket,
 *     when it is signed in and in a voice room (gameVoice.voiceRoomOf); then
 *     the same-network hint (hint below)
 *   setVoiceSameRoom -> voiceSameRoom {bootId, group, ack} to that socket
 *     (refused: true when refused), and voiceSameRoom {bootId, group,
 *     change?} to every capable socket of everyone whose group changed;
 *     `change` {by, on, with?} only on sockets in the actor's voice context
 *     and never for a restore or a no-op
 *   the sweep -> voiceSameRoom {bootId, group} to everyone whose group a
 *     dropped edge changed
 * `group` is, per recipient, the other members of its component, the ones in
 * their apart-grace included (so a reconnect or a table split never plays a
 * room-mate for a moment), never one either side blocks.
 *
 * Removal: one sweep (every SWEEP_MS while an edge exists, and on every
 * get / set), no hook in the many leave paths. An edge whose two ends share
 * no voice context (contextOf) starts its apart-grace; graceMs() later it is
 * dropped. The grace outlasts every reconnect grace (seats 60 s, lobby seats
 * 30 s, SFU VOICE_SFU_GRACE_MS + 10 s), so a reload, the lobby -> game start,
 * play again and an SFU reconnect keep the group. An edge whose ends now
 * block each other is dropped at once (blockListChanged, the sweep).
 *
 * Kill switch: SAME_ROOM (utils/sameRoomSwitch.js). Never logs or sends an
 * IP address or anything derived from one.
 */

'use strict';

const gameManager = require('../game/GameManager');
const clientInfo = require('../socket/clientInfo');
const gameVoice = require('./gameVoice');
const sfuConfig = require('./sfu/config');
const { ipBucketKey } = require('../utils/clientIp');
const { bootId } = require('../utils/instanceId');
const { safeInterval } = require('../utils/safeTimer');
const { socketLogger } = require('../utils/logger');
const sameRoomSwitch = require('../utils/sameRoomSwitch');

const CAP = 'sameRoom';
/** The most people one group (a connected component) may hold. */
const MAX_GROUP = 20;
/** The apart-grace's floor (above every reconnect grace but the SFU's, which graceMs() follows). */
const BASE_GRACE_MS = 90000;
const SWEEP_MS = 10000;
/** A pair hinted once is not hinted again for this long (any context). */
const HINT_TTL_MS = 12 * 60 * 60 * 1000;
/** Hints in a tournament's voice room only while it holds at most this many people. */
const HINT_TOUR_MAX = 8;

const edges = new Map();
const links = new Map();
const hinted = new Map();
let sweepTimer = null;
let lastIo = null;

/** How long an edge whose ends share no voice context is kept. */
function graceMs(env = process.env) {
    return Math.max(BASE_GRACE_MS, sfuConfig.graceMs(env) + 10000);
}

const pairKey = (a, b) => (a < b ? `${a}\n${b}` : `${b}\n${a}`);

/**
 * The voice context of a voice room (gameVoice.voiceRoomOf): `lobby:X`,
 * `game:G` (a casual game), or `tour:T` for everything of one tournament (its
 * mesh room, its SFU room and every table), so a group survives the table
 * splits between rounds. null: not in voice.
 */
function contextOfRoom(room) {
    if (typeof room !== 'string') return null;
    const i = room.indexOf(':');
    const kind = room.slice(0, i);
    const id = room.slice(i + 1);
    if (kind === 'lobby') return room;
    if (kind === 'game') {
        const tid = gameManager.games.get(id)?.tournamentId;
        return tid ? `tour:${tid}` : room;
    }
    if (kind === 'tournament' || kind === 'sfu') return `tour:${id}`;
    return null;
}

const contextOf = (sid) => contextOfRoom(gameVoice.voiceRoomOf(sid));

/**
 * One pass over the live sockets: username -> [{sid, socket, room, ctx,
 * capable}] for every signed-in one. O(sockets) per call; the rate limits
 * bound the calls.
 */
function census(io) {
    const byUser = new Map();
    for (const [sid, socket] of io?.sockets?.sockets || []) {
        const username = gameManager.getUserBySocketId(sid)?.username;
        if (!username) continue;
        const room = gameVoice.voiceRoomOf(sid);
        const entry = { sid, socket, room, ctx: contextOfRoom(room), capable: clientInfo.hasCap(socket, CAP) };
        if (!byUser.has(username)) byUser.set(username, []);
        byUser.get(username).push(entry);
    }
    return byUser;
}

/** Does a loaded block list of a live socket of either user name the other? (Unloaded lists say nothing here.) */
function listsBlock(cen, a, b) {
    const has = (u, other) => (cen.get(u) || []).some((e) => e.socket?.data?.blockedUsers instanceof Set && e.socket.data.blockedUsers.has(other));
    return has(a, b) || has(b, a);
}

/** voiceHandlers.blockedBy (fail closed: an unloaded list blocks, and starts loading). Lazy: voiceHandlers requires this module. */
const blockedBy = (socket, username) => require('../socket/voiceHandlers').blockedBy(socket, username);

/** The connected component of `username` (itself included). */
function component(username) {
    const seen = new Set([username]);
    const todo = [username];
    while (todo.length) {
        const u = todo.pop();
        for (const v of links.get(u) || []) {
            if (!seen.has(v)) {
                seen.add(v);
                todo.push(v);
            }
        }
    }
    return seen;
}

/** `recipient`'s group as it is sent: the rest of its component, never one either side blocks, sorted. */
function groupFor(cen, recipient) {
    return [...component(recipient)]
        .filter((u) => u !== recipient && !listsBlock(cen, recipient, u))
        .sort();
}

function addEdge(a, b, apartSince) {
    const key = pairKey(a, b);
    if (edges.has(key)) return false;
    edges.set(key, { a: a < b ? a : b, b: a < b ? b : a, apartSince });
    for (const [x, y] of [[a, b], [b, a]]) {
        if (!links.has(x)) links.set(x, new Set());
        links.get(x).add(y);
    }
    ensureSweep();
    return true;
}

function removeEdge(a, b) {
    const key = pairKey(a, b);
    if (!edges.delete(key)) return false;
    for (const [x, y] of [[a, b], [b, a]]) {
        const s = links.get(x);
        if (!s) continue;
        s.delete(y);
        if (s.size === 0) links.delete(x);
    }
    return true;
}

/** Every edge of `username` removed; how many. */
function removeAllEdges(username) {
    let n = 0;
    for (const other of [...(links.get(username) || [])]) if (removeEdge(username, other)) n++;
    return n;
}

function ensureSweep() {
    if (sweepTimer || edges.size === 0) return;
    sweepTimer = safeInterval(() => sweep(), SWEEP_MS, 'sameRoom.sweep');
    sweepTimer.unref?.();
}

function stopSweep() {
    if (!sweepTimer) return;
    clearInterval(sweepTimer);
    sweepTimer = null;
}

/** Each user's group, for diffing before / after a change. */
function groupsOf(cen, users) {
    const out = new Map();
    for (const u of users) out.set(u, groupFor(cen, u));
    return out;
}

/** One voiceSameRoom to one socket. */
function emitState(io, sid, payload) {
    io.to(sid).emit('voiceSameRoom', payload);
}

/**
 * Send `username`'s group to its capable sockets: `change` only on those in
 * `changeCtx` (the actor's voice context), none to `skipSid` (the asker,
 * which gets its own reply).
 */
function sendState(io, cen, username, { change = null, changeCtx = null, skipSid = null } = {}) {
    const group = groupFor(cen, username);
    for (const e of cen.get(username) || []) {
        if (!e.capable || e.sid === skipSid) continue;
        const payload = { bootId, group };
        if (change && changeCtx && e.ctx === changeCtx) payload.change = change;
        emitState(io, e.sid, payload);
    }
}

/** The asker's own copy: its group, plus peers / ack / refused. */
function reply(io, cen, socket, username, extra = {}) {
    emitState(io, socket.id, { bootId, group: groupFor(cen, username), ...extra });
}

/**
 * After a change by `by`: everyone in `affected` whose group differs from
 * `before` gets the new one; `change` {by, on} for the direct `target`,
 * {by, on, with} (the people who joined or left their group) for the rest.
 * `by` itself gets only the reply (skipSid) on the asking socket and the
 * plain state on its others.
 */
function pushChanges(io, cen, affected, before, { by, on, target, actorCtx, skipSid, notes = true }) {
    for (const u of affected) {
        const prev = before.get(u) || [];
        const next = groupFor(cen, u);
        if (prev.length === next.length && prev.every((x, i) => x === next[i])) continue;
        if (u === by || !notes) {
            sendState(io, cen, u, { skipSid: u === by ? skipSid : null });
            continue;
        }
        const diff = on ? next.filter((x) => !prev.includes(x)) : prev.filter((x) => !next.includes(x));
        let change = null;
        if (u === target) change = { by, on };
        else if (diff.length) change = { by, on, with: diff };
        sendState(io, cen, u, { change, changeCtx: actorCtx });
    }
}

/**
 * The reply to getVoiceSameRoom (voiceHandlers checked the switch, the cap,
 * the limit and Joi): this socket's group and the people of its voice room,
 * then the same-network hint. Not signed in or not in a voice room: dropped.
 */
function answer(socket, io) {
    lastIo = io;
    const me = gameManager.getUserBySocketId(socket.id)?.username;
    const room = gameVoice.voiceRoomOf(socket.id);
    if (!me || !room) {
        socketLogger.debug('Voice same room: get dropped', { socketId: socket.id, reason: me ? 'not_in_voice' : 'not_signed_in' });
        return;
    }
    sweep(io);
    const cen = census(io);
    const peers = [];
    const here = [];
    for (const [username, entries] of cen) {
        if (username === me) continue;
        const inRoom = entries.filter((e) => e.room === room);
        if (inRoom.length === 0) continue;
        if (blockedBy(socket, username) || listsBlock(cen, me, username)) continue;
        here.push(username);
        // every socket of theirs in my room must take part: an older app
        // there keeps playing me whatever their other tab does
        peers.push({ username, capable: inRoom.every((e) => e.capable) });
    }
    peers.sort((x, y) => (x.username < y.username ? -1 : x.username > y.username ? 1 : 0));
    reply(io, cen, socket, me, { peers });
    hint(io, socket, me, cen, room, here);
}

/**
 * The same-network hint: each other person of my voice room whose live
 * socket there has the same public address as mine (IPv4 exactly, IPv6 by
 * its /64; clientIp.ipBucketKey), not grouped with me, not blocked either
 * way and not hinted in the last HINT_TTL_MS, gets voiceSameRoomHint {me}
 * and I get one naming them (capable sockets in the room only). Only in a
 * lobby, a casual game, or a tournament's voice of at most HINT_TOUR_MAX
 * people. Compared in memory only: no address or bucket is kept, sent or
 * logged, and the log line has the room kind and the count only.
 */
function hint(io, socket, me, cen, room, here) {
    if (!sameRoomSwitch.sameRoomHints()) return;
    const ctx = contextOfRoom(room);
    const kind = ctx ? ctx.slice(0, ctx.indexOf(':')) : null;
    if (!kind) return;
    if (kind === 'tour' && here.length + 1 > HINT_TOUR_MAX) return;
    const mine = socket.data?.clientIp;
    if (!mine) return;
    const now = Date.now();
    for (const [k, at] of hinted) if (now - at >= HINT_TTL_MS) hinted.delete(k);
    const myKey = ipBucketKey(mine);
    const grouped = component(me);
    let count = 0;
    for (const other of here) {
        if (grouped.has(other) || hinted.has(pairKey(me, other))) continue;
        const theirs = (cen.get(other) || []).filter((e) => e.room === room);
        if (!theirs.some((e) => e.socket?.data?.clientIp && ipBucketKey(e.socket.data.clientIp) === myKey)) continue;
        if (theirs.some((e) => blockedBy(e.socket, me))) continue;
        // only between two people who can both act on it
        if (!theirs.every((e) => e.capable)) continue;
        hinted.set(pairKey(me, other), now);
        count++;
        for (const e of cen.get(me) || []) {
            if (e.capable && e.room === room) io.to(e.sid).emit('voiceSameRoomHint', { username: other });
        }
        for (const e of theirs) {
            if (e.capable) io.to(e.sid).emit('voiceSameRoomHint', { username: me });
        }
    }
    if (count) socketLogger.info('Voice same room: hint', { kind, count });
}

/**
 * setVoiceSameRoom {username, on, restore?, link?} (voiceHandlers checked the
 * switch, the cap, the limit and Joi).
 *   on true: an edge between me and username, when username has a live
 *     socket in my exact voice room, is not me, neither side blocks the
 *     other (nor any pair the merge would join) and the merged group stays
 *     within MAX_GROUP; otherwise refused. restore true (a re-assertion after
 *     a new bootId): no presence check, never refused (a refusal is a silent
 *     no-op), the edge starts in its apart-grace, no change notes.
 *   on false: username me = all my edges ("I am not in this room");
 *     link true = only the edge between me and username (a note's Undo);
 *     else all of username's edges (the panel), when username is in my
 *     group. Already apart: a no-op, never refused.
 */
function setState(socket, io, { username, on, restore = false, link = false }) {
    lastIo = io;
    const me = gameManager.getUserBySocketId(socket.id)?.username;
    if (!me) {
        socketLogger.debug('Voice same room: set dropped', { socketId: socket.id, reason: 'not_signed_in' });
        return;
    }
    const room = gameVoice.voiceRoomOf(socket.id);
    if (on && restore && !room) {
        socketLogger.debug('Voice same room: set dropped', { socketId: socket.id, reason: 'not_in_voice' });
        return;
    }
    const ack = { username, on };
    const actorCtx = contextOfRoom(room);
    let cen = census(io);
    const refuse = (reason) => {
        socketLogger.debug('Voice same room: refused', { by: me, username, reason });
        if (restore) reply(io, cen, socket, me, { ack });
        else reply(io, cen, socket, me, { ack, refused: true });
    };

    if (on) {
        if (username === me) return refuse('self');
        if (!restore) {
            const there = (cen.get(username) || []).filter((e) => room && e.room === room);
            if (there.length === 0) return refuse('not_here');
            // both lists consulted (no short circuit): a missing one starts loading
            const mine = blockedBy(socket, username);
            const theirs = there.map((e) => blockedBy(e.socket, me)).some(Boolean);
            if (mine || theirs) return refuse('blocked');
        } else if (blockedBy(socket, username) || listsBlock(cen, me, username)) {
            return refuse('blocked');
        }
        const a = component(me);
        const b = component(username);
        if (b.has(me)) {
            // already one group (both tapped the hint): the edge, and no note
            if (addEdge(me, username, restore ? Date.now() : null)) {
                socketLogger.info('Voice same room', { by: me, username, on, size: a.size });
            }
            reply(io, cen, socket, me, { ack });
            sweep(io);
            return;
        }
        if (a.size + b.size > MAX_GROUP) return refuse('full');
        for (const x of a) for (const y of b) if (listsBlock(cen, x, y)) return refuse('blocked');
        const affected = [...a, ...b];
        const before = groupsOf(cen, affected);
        addEdge(me, username, restore ? Date.now() : null);
        socketLogger.info('Voice same room', { by: me, username, on, size: a.size + b.size });
        reply(io, cen, socket, me, { ack });
        pushChanges(io, cen, affected, before, { by: me, on, target: username, actorCtx, skipSid: socket.id, notes: !restore });
        sweep(io);
        return;
    }

    const comp = component(me);
    if (username !== me && !comp.has(username)) {
        // not grouped with me: nothing to undo
        reply(io, cen, socket, me, { ack });
        return;
    }
    const affected = [...comp];
    const before = groupsOf(cen, affected);
    let target = username;
    if (username === me) {
        removeAllEdges(me);
        target = null;
    } else if (link) {
        removeEdge(me, username);
    } else {
        removeAllEdges(username);
    }
    cen = census(io);
    socketLogger.info('Voice same room', { by: me, username, on, size: component(me).size });
    reply(io, cen, socket, me, { ack });
    pushChanges(io, cen, affected, before, { by: me, on, target, actorCtx, skipSid: socket.id });
    if (edges.size === 0) stopSweep();
    sweep(io);
}

/** Drop `drops` ([edge, why]) and tell everyone whose group changed (no change note: the sweep is nobody's act). */
function dropEdges(io, cen, drops) {
    const affected = new Set();
    for (const [e] of drops) {
        for (const u of component(e.a)) affected.add(u);
        for (const u of component(e.b)) affected.add(u);
    }
    for (const [e, why] of drops) {
        removeEdge(e.a, e.b);
        socketLogger.info('Voice same room: dropped', { usernames: [e.a, e.b], why });
    }
    // everyone affected gets the group: a block already hides the pair from
    // groupFor, so comparing with before would miss what the client last saw
    for (const u of affected) sendState(io, cen, u);
    if (edges.size === 0) stopSweep();
}

/** Do `a` and `b` have live sockets in one voice context? */
function shareContext(cen, a, b) {
    const ctxs = new Set((cen.get(a) || []).map((e) => e.ctx).filter(Boolean));
    return (cen.get(b) || []).some((e) => e.ctx && ctxs.has(e.ctx));
}

/**
 * The sweep: an edge whose ends share a voice context is present (its grace
 * cleared); one that is apart starts its grace and is dropped graceMs() later;
 * one whose ends now block each other is dropped at once.
 */
function sweep(io = lastIo, now = Date.now()) {
    if (!sameRoomSwitch.sameRoomEnabled()) return;
    if (edges.size === 0) {
        stopSweep();
        return;
    }
    if (!io) return;
    const cen = census(io);
    const grace = graceMs();
    const drops = [];
    for (const e of edges.values()) {
        if (listsBlock(cen, e.a, e.b)) {
            drops.push([e, 'blocked']);
            continue;
        }
        if (shareContext(cen, e.a, e.b)) {
            e.apartSince = null;
            continue;
        }
        if (e.apartSince === null) e.apartSince = now;
        if (now - e.apartSince >= grace) drops.push([e, 'apart']);
    }
    if (drops.length) dropEdges(io, cen, drops);
}

/**
 * A socket's block list changed (voiceHandlers.rememberBlockList: sign-in,
 * blockUser / unblockUser): an edge between its user and anyone now on that
 * list is dropped at once.
 */
function blockListChanged(socket, list) {
    if (edges.size === 0 || !lastIo || !(list instanceof Set)) return;
    const me = gameManager.getUserBySocketId(socket?.id)?.username;
    if (!me) return;
    const drops = [];
    for (const other of links.get(me) || []) {
        if (list.has(other)) drops.push([edges.get(pairKey(me, other)), 'blocked']);
    }
    if (drops.length && sameRoomSwitch.sameRoomEnabled()) dropEdges(lastIo, census(lastIo), drops);
}

function _resetForTests() {
    edges.clear();
    links.clear();
    hinted.clear();
    stopSweep();
    lastIo = null;
}

module.exports = {
    CAP,
    MAX_GROUP,
    BASE_GRACE_MS,
    SWEEP_MS,
    HINT_TTL_MS,
    HINT_TOUR_MAX,
    graceMs,
    contextOf,
    contextOfRoom,
    answer,
    setState,
    sweep,
    blockListChanged,
    sendState,
    hint,
    _edges: () => [...edges.values()].map((e) => ({ ...e })),
    _resetForTests,
};
