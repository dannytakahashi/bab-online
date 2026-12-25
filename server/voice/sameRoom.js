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
 *   edges     Map key -> {a, b, apartSince}  one per marked pair (a < b)
 *   links     Map username -> Set<username>  the same edges, by end
 *   restores  Map from\nto -> ms              one-sided restores waiting for
 *                                            the other end's (or an old app)
 *   hinted    Map pairKey -> ms              same-network hints already sent
 * A group is a connected component of edges (at most MAX_GROUP people); a
 * mark between two people adds their edge, an Undo removes edges, so a
 * mistaken mark never drags the marked person's own room-mates along when
 * it is undone. When someone leaves a group (a panel tap on them, "I am not
 * in this room", the sweep) the rest stay one group: their pieces are joined
 * again (relink), so a group built by one person marking everyone survives
 * that person leaving. Identity is the username (socket ids change on every
 * reconnect; the SFU has none on the wire), compared exactly.
 *
 * Restore (a client's re-assertion after a new bootId) is only for the first
 * graceMs() of this process's same-room traffic, never names someone whose
 * sockets are in another voice context, and makes a pair only when both ends
 * restore each other (both apps hold the group), or when the other end's app
 * in my room cannot (no cap); until then it waits, unseen by anyone.
 *
 * Who gets what (only sockets with the clientHello cap `sameRoom`; a capless
 * socket's c2s is dropped and it never gets an s2c, so its wire is
 * byte-identical):
 *   getVoiceSameRoom -> voiceSameRoom {bootId, group, peers} to that socket
 *     when it is signed in (peers: the people of its voice room,
 *     gameVoice.voiceRoomOf, [] outside voice); then the same-network hint
 *   setVoiceSameRoom -> voiceSameRoom {bootId, group, ack} to that socket
 *     (refused: true when refused), and voiceSameRoom {bootId, group,
 *     change?} to every capable socket of everyone whose group changed;
 *     `change` {by, on, with?} only on sockets in the actor's voice context,
 *     never for a restore both ends made, a no-op, or across a block
 *   the sweep -> voiceSameRoom {bootId, group} to everyone whose group a
 *     dropped edge changed
 * `group` is, per recipient, the other members of its component, the ones in
 * their apart-grace included (so a reconnect or a table split never plays a
 * room-mate for a moment), never one either side blocks.
 *
 * Removal: one sweep (every SWEEP_MS while an edge or a waiting restore
 * exists, and on every get / set), no hook in the many leave paths. An edge
 * whose two ends share no voice context (contextOf) starts its apart-grace;
 * graceMs() later it is dropped, and the people on either side of it who do
 * share a context are linked again (only the one who left goes). The grace outlasts every reconnect grace (seats 60 s, lobby seats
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
const restores = new Map();
/** Everyone who sent a restore in this process (re-asserting a group of their own: no notes for it). */
const restorers = new Set();
const hinted = new Map();
let sweepTimer = null;
let lastIo = null;
/** The first same-room call of this process: restores are taken for graceMs() from it. */
let firstCallAt = null;

/** How long an edge whose ends share no voice context is kept. */
function graceMs(env = process.env) {
    return Math.max(BASE_GRACE_MS, sfuConfig.graceMs(env) + 10000);
}

const pairKey = (a, b) => (a < b ? `${a}\n${b}` : `${b}\n${a}`);
const restoreKey = (from, to) => `${from}\n${to}`;

/**
 * The voice context of a voice room (gameVoice.voiceRoomOf): `lobby:X`,
 * `game:G` (a casual game), or `tour:T` for everything of one tournament (its
 * mesh room, its SFU room `sfu:T` and every table, `game:G` or `sfu:T/G`),
 * so a group survives the table splits between rounds. null: not in voice.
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
    if (kind === 'tournament' || kind === 'sfu') return `tour:${id.split('/')[0]}`;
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

/** Every edge of `username` removed. */
function removeAllEdges(username) {
    for (const other of [...(links.get(username) || [])]) removeEdge(username, other);
}

/**
 * After people left a group (their edges removed): the rest of its old
 * component (`rest`) stays one group where it was one through them. Its
 * pieces (components among `rest`) are joined by new edges, each between two
 * people neither of whom blocks the other, a pair that shares a voice
 * context first (present), else one starting its apart-grace at `now`;
 * onlyShared (the sweep): only pairs that share one, so people apart are
 * never glued together again.
 */
function relink(cen, rest, now, { onlyShared = false } = {}) {
    const pieceOf = new Map();
    let n = 0;
    for (const u of rest) {
        if (pieceOf.has(u)) continue;
        for (const v of component(u)) pieceOf.set(v, n);
        n++;
    }
    if (n < 2) return;
    const parent = Array.from({ length: n }, (_, i) => i);
    const find = (i) => (parent[i] === i ? i : (parent[i] = find(parent[i])));
    const people = [...pieceOf.keys()].sort();
    const pairs = [];
    for (let i = 0; i < people.length; i++) {
        for (let j = i + 1; j < people.length; j++) {
            const [x, y] = [people[i], people[j]];
            if (pieceOf.get(x) === pieceOf.get(y) || listsBlock(cen, x, y)) continue;
            const shared = shareContext(cen, x, y);
            if (shared || !onlyShared) pairs.push({ x, y, shared });
        }
    }
    pairs.sort((p, q) => Number(q.shared) - Number(p.shared));
    for (const { x, y, shared } of pairs) {
        const [px, py] = [find(pieceOf.get(x)), find(pieceOf.get(y))];
        if (px === py) continue;
        parent[px] = py;
        addEdge(x, y, shared ? null : now);
    }
}

/** `username` leaves its group: all its edges go, and the rest stay one group (relink). */
function removeMember(cen, username, now, opts) {
    const rest = [...component(username)].filter((u) => u !== username);
    removeAllEdges(username);
    relink(cen, rest, now, opts);
}

function ensureSweep() {
    if (sweepTimer || (edges.size === 0 && restores.size === 0)) return;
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
 * plain state on its others; no note (the plain state) to anyone in `quiet`
 * or across a block between them and `by`.
 */
function pushChanges(io, cen, affected, before, { by, on, target, actorCtx, skipSid, notes = true, quiet = null }) {
    for (const u of affected) {
        const prev = before.get(u) || [];
        const next = groupFor(cen, u);
        if (prev.length === next.length && prev.every((x, i) => x === next[i])) continue;
        // never a note naming someone either side blocks
        if (u === by || !notes || quiet?.has(u) || listsBlock(cen, by, u)) {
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
 * then the same-network hint. Not in a voice room: the group and peers [].
 * Not signed in: dropped.
 */
function answer(socket, io) {
    lastIo = io;
    const me = gameManager.getUserBySocketId(socket.id)?.username;
    if (!me) {
        socketLogger.debug('Voice same room: get dropped', { socketId: socket.id, reason: 'not_signed_in' });
        return;
    }
    firstCallAt ??= Date.now();
    sweep(io);
    const room = gameVoice.voiceRoomOf(socket.id);
    if (!room) {
        // between rooms (leaving, a transition): still an answer, so the
        // client keeps its bootId and group (no answer means switched off)
        reply(io, census(io), socket, me, { peers: [] });
        return;
    }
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
 * The edge by-username, their two groups merged; null, or why not: the
 * merged group would hold more than MAX_GROUP people ('full') or a pair one
 * of whom blocks the other ('blocked'). Already one group: only the edge, no
 * note. `onAdded` (the asker's reply) runs before the pushes.
 */
function join(io, cen, by, username, { apartSince = null, actorCtx = null, skipSid = null, notes = true, quiet = null, onAdded = null } = {}) {
    const a = component(by);
    const b = component(username);
    if (b.has(by)) {
        // already one group (both tapped the hint): the edge, and no note
        if (addEdge(by, username, apartSince)) socketLogger.info('Voice same room', { by, username, on: true, size: a.size });
        onAdded?.();
        return null;
    }
    if (a.size + b.size > MAX_GROUP) return 'full';
    for (const x of a) for (const y of b) if (listsBlock(cen, x, y)) return 'blocked';
    const affected = [...a, ...b];
    const before = groupsOf(cen, affected);
    addEdge(by, username, apartSince);
    socketLogger.info('Voice same room', { by, username, on: true, size: a.size + b.size });
    onAdded?.();
    pushChanges(io, cen, affected, before, { by, on: true, target: username, actorCtx, skipSid, notes, quiet });
    return null;
}

/**
 * A restore mark (setState, on and restore true). Never refused: a refusal
 * is the reply's ack with the person left out of group. Taken only for
 * graceMs() from this process's first same-room call (a restart's clients
 * come back within it), never for someone whose sockets are all in another
 * voice context, and the pair is made only when the other end restored me
 * too, or its app in my room cannot (no cap). Otherwise it waits (the reply
 * has no ack, so the client keeps the person applied) for the other end's
 * restore, or for the sweep to find an old app of theirs in my room, at most
 * graceMs(). A pair both ends restored sends no notes; a one-sided one tells
 * its third parties, but the ones re-asserting a group of their own.
 */
function restoreMark(io, cen, socket, me, username, room, refuse) {
    const now = Date.now();
    if (now - firstCallAt > graceMs()) return refuse('late');
    if (username === me) return refuse('self');
    if (blockedBy(socket, username) || listsBlock(cen, me, username)) return refuse('blocked');
    restorers.add(me);
    const theirs = cen.get(username) || [];
    const here = theirs.filter((e) => e.room === room);
    const ctx = contextOfRoom(room);
    if (here.length === 0 && theirs.some((e) => e.ctx && e.ctx !== ctx)) return refuse('elsewhere');
    const mutual = now - (restores.get(restoreKey(username, me)) ?? -Infinity) < graceMs();
    const oldApp = here.length > 0 && !here.every((e) => e.capable);
    if (!mutual && !oldApp && !component(me).has(username)) {
        restores.set(restoreKey(me, username), now);
        ensureSweep();
        socketLogger.debug('Voice same room: restore waits', { by: me, username });
        reply(io, cen, socket, me);
        return;
    }
    restores.delete(restoreKey(me, username));
    restores.delete(restoreKey(username, me));
    const reason = join(io, cen, me, username, {
        apartSince: now,
        actorCtx: ctx,
        skipSid: socket.id,
        notes: !mutual,
        quiet: restorers,
        onAdded: () => reply(io, cen, socket, me, { ack: { username, on: true } }),
    });
    if (reason) return refuse(reason);
    sweep(io);
}

/**
 * setVoiceSameRoom {username, on, restore?, link?} (voiceHandlers checked the
 * switch, the cap, the limit and Joi).
 *   on true: an edge between me and username, when username has a live
 *     socket in my exact voice room, is not me, neither side blocks the
 *     other (nor any pair the merge would join) and the merged group stays
 *     within MAX_GROUP; otherwise refused. restore true: restoreMark.
 *   on false: username me = I leave my group ("I am not in this room");
 *     link true = only the edge between me and username (a note's Undo);
 *     else username leaves the group (the panel), when username is in my
 *     group and I can see them (no block either way). The rest of the group
 *     stays one group (relink). Already apart: a no-op, never refused.
 */
function setState(socket, io, { username, on, restore = false, link = false }) {
    lastIo = io;
    const me = gameManager.getUserBySocketId(socket.id)?.username;
    if (!me) {
        socketLogger.debug('Voice same room: set dropped', { socketId: socket.id, reason: 'not_signed_in' });
        return;
    }
    firstCallAt ??= Date.now();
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

    if (on && restore) return restoreMark(io, cen, socket, me, username, room, refuse);
    if (on) {
        if (username === me) return refuse('self');
        const there = (cen.get(username) || []).filter((e) => room && e.room === room);
        if (there.length === 0) return refuse('not_here');
        // both lists consulted (no short circuit): a missing one starts loading
        const mine = blockedBy(socket, username);
        const theirs = there.map((e) => blockedBy(e.socket, me)).some(Boolean);
        if (mine || theirs) return refuse('blocked');
        const reason = join(io, cen, me, username, {
            actorCtx,
            skipSid: socket.id,
            onAdded: () => reply(io, cen, socket, me, { ack }),
        });
        if (reason) return refuse(reason);
        sweep(io);
        return;
    }

    // an unmark ends a restore of mine still waiting for them
    if (username === me) {
        for (const key of [...restores.keys()]) if (key.startsWith(`${me}\n`)) restores.delete(key);
    } else {
        restores.delete(restoreKey(me, username));
    }
    const comp = component(me);
    if (username !== me && (!comp.has(username) || listsBlock(cen, me, username))) {
        // not grouped with me, or hidden from me by a block: nothing to undo
        reply(io, cen, socket, me, { ack });
        return;
    }
    const affected = [...comp];
    const before = groupsOf(cen, affected);
    const now = Date.now();
    let target = username;
    if (username === me) {
        removeMember(cen, me, now);
        target = null;
    } else if (link) {
        removeEdge(me, username);
    } else {
        removeMember(cen, username, now);
    }
    cen = census(io);
    socketLogger.info('Voice same room', { by: me, username, on, size: component(me).size });
    reply(io, cen, socket, me, { ack });
    pushChanges(io, cen, affected, before, { by: me, on, target, actorCtx, skipSid: socket.id });
    if (edges.size === 0 && restores.size === 0) stopSweep();
    sweep(io);
}

/**
 * Drop `drops` ([edge, why]) and tell everyone whose group changed (no change
 * note: the sweep is nobody's act). The people on either side of an edge
 * dropped as apart who still share a voice context are linked again
 * (relink), so only the one who left goes.
 */
function dropEdges(io, cen, drops, now = Date.now()) {
    const affected = new Set();
    for (const [e] of drops) {
        for (const u of component(e.a)) affected.add(u);
        for (const u of component(e.b)) affected.add(u);
    }
    for (const [e, why] of drops) {
        if (!edges.has(pairKey(e.a, e.b))) continue;
        const rest = [...component(e.a)];
        removeEdge(e.a, e.b);
        relink(cen, rest, now, { onlyShared: true });
        socketLogger.info('Voice same room: dropped', { usernames: [e.a, e.b], why });
    }
    // everyone affected gets the group: a block already hides the pair from
    // groupFor, so comparing with before would miss what the client last saw
    for (const u of affected) sendState(io, cen, u);
    if (edges.size === 0 && restores.size === 0) stopSweep();
}

/** Do `a` and `b` have live sockets in one voice context? */
function shareContext(cen, a, b) {
    const ctxs = new Set((cen.get(a) || []).map((e) => e.ctx).filter(Boolean));
    return (cen.get(b) || []).some((e) => e.ctx && ctxs.has(e.ctx));
}

/**
 * Waiting restores (restoreMark): gone after graceMs(); made into a pair
 * when an app of the other end without the cap is in the restorer's room
 * now (it can never restore).
 */
function settleRestores(io, cen, now) {
    const grace = graceMs();
    for (const [key, at] of [...restores]) {
        if (now - at >= grace) {
            restores.delete(key);
            continue;
        }
        const [from, to] = key.split('\n');
        const rooms = new Set((cen.get(from) || []).map((e) => e.room).filter(Boolean));
        const here = (cen.get(to) || []).filter((e) => rooms.has(e.room));
        if (here.length === 0 || here.every((e) => e.capable)) continue;
        restores.delete(key);
        if (listsBlock(cen, from, to)) continue;
        join(io, cen, from, to, { quiet: restorers });
    }
}

/**
 * The sweep: an edge whose ends share a voice context is present (its grace
 * cleared); one that is apart starts its grace and is dropped graceMs() later;
 * one whose ends now block each other is dropped at once. Waiting restores
 * are settled first.
 */
function sweep(io = lastIo, now = Date.now()) {
    if (!sameRoomSwitch.sameRoomEnabled()) return;
    if (edges.size === 0 && restores.size === 0) {
        stopSweep();
        return;
    }
    if (!io) return;
    const cen = census(io);
    if (restores.size) settleRestores(io, cen, now);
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
    if (drops.length) dropEdges(io, cen, drops, now);
    if (edges.size === 0 && restores.size === 0) stopSweep();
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
    restores.clear();
    restorers.clear();
    hinted.clear();
    stopSweep();
    lastIo = null;
    firstCallAt = null;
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
    _restores: () => [...restores.keys()].map((k) => k.replace('\n', '>')).sort(),
    _resetForTests,
};
