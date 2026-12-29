/**
 * Game notifications (owner 2026-12-17): "<host> is starting a game!" to
 * the opted-in devices of other players when someone creates a lobby.
 *
 * mainRoomHandlers.createLobby calls lobbyCreated(io, lobby) after its own
 * emits. Nothing is armed when sending is off (NEW_GAME_PUSH=false) or no
 * sender is configured (no APNs and no FCM credentials). Otherwise, after
 * pacing().NEW_GAME_PUSH_DELAY_MS (0: at once, on the next timer tick, after
 * createLobby's own emits), sendForLobby decides, and sends nothing unless at
 * that moment:
 *   - the lobby still exists (the same lobby object: not left, not started;
 *     a started game deletes it) and is not private (lobbyPrivacy);
 *   - it has an open seat (fewer members, bots included, than its seats:
 *     4, or 3 for Get Your Bid);
 *   - its creator is still in it, signed in as a person (never a bot
 *     persona; the demo / ambient games never come from a lobby, and a
 *     lobby marked isDemo is skipped too), and is not the App Review account
 *     (owner 2026-12-28: AMBIENT_CHAT_USERS, default test1).
 * Recipients: every account with a device row except the creator and the
 * lobby's members, minus
 *   - anyone online now: a currentUsers entry whose socket is connected (a
 *     dropped socket leaves currentUsers on disconnect, so a reconnect grace
 *     period, lobby or seat, does not count as online);
 *   - anyone sent one in the last pacing().NEW_GAME_PUSH_GAP_MS (5 min), in
 *     memory: a deploy or restart forgets it;
 *   - a block in either direction (users.blockedUsers of the creator or the
 *     recipient), and an account that is gone or a tombstone;
 *   - for a Get Your Bid lobby, devices whose registration did not carry
 *     the cap getYourBid (a device without it is skipped, not the account).
 * Nothing is sent once a graceful shutdown has begun (a lobby does not
 * survive a deploy). Only the devices of accounts not excluded up front
 * (host, members, online, inside the gap) are read, with the fields a send
 * needs. Each recipient's devices are sent to through their platform's
 * sender (ios / macos: APNs, android: FCM), SEND_CONCURRENCY at a time; a
 * platform without a sender is skipped.
 * A token a service calls dead is deleted. One info line per lobby that
 * sends (counts only, never a token).
 */

'use strict';

const gameManager = require('../game/GameManager');
const pacing = require('../game/pacing');
const { isGyb, seatsOf, GYB_CAP } = require('../game/gameMode');
const { isReviewAccount } = require('../utils/ambientChatUsers');
const { safeTimeout } = require('../utils/safeTimer');
const { createModuleLogger } = require('../utils/logger');
const config = require('./config');
const devices = require('./devices');

const logger = createModuleLogger('push');

const isBotName = (name) => typeof name === 'string' && name.startsWith('🤖 ');
const PLATFORM_SENDER = { ios: 'apns', macos: 'apns', android: 'fcm' };
/** Sends in flight at once for one lobby */
const SEND_CONCURRENCY = 20;

/** lobbyId -> timer of a pending decision */
const pending = new Map();
/** username -> when the last notification went to them (ms) */
const lastSent = new Map();
/** {apns, fcm} built once from the environment (undefined: not yet) */
let built;

function senders() {
    if (built === undefined) {
        const a = config.apns();
        const f = config.fcm();
        built = {
            apns: a.config ? require('./apns').createApnsSender(a.config) : null,
            fcm: f.config ? require('./fcm').createFcmSender(f.config) : null
        };
    }
    return built;
}

/** One info line per platform at boot: configured, or why not (never a key). */
function logStatus(log = logger) {
    const a = config.apns();
    const f = config.fcm();
    for (const note of [...a.ignored, ...f.ignored]) log.warn(`Game notifications: ${note}`);
    log.info('Game notifications', {
        sending: config.enabled(),
        apns: a.config ? (a.config.testOrigin ? 'configured (test origin)' : 'configured') : `off: ${a.problem}; iOS and Mac devices get none`,
        fcm: f.config ? (f.config.testOrigin ? 'configured (test origin)' : 'configured') : `off: ${f.problem}; Android devices get none`
    });
}

/** Is the currentUsers entry `u` a connected socket? */
function connected(io, u) {
    const table = io?.sockets?.sockets;
    if (!table || typeof table.get !== 'function') return true;
    const sock = table.get(u.socketId);
    return Boolean(sock && sock.connected !== false);
}

/** Is `username` in the app right now (a connected signed-in socket)? */
function isOnline(io, username) {
    return (gameManager.currentUsers || []).some((u) => u.username === username && connected(io, u));
}

/** Every username in the app right now. */
function onlineNames(io) {
    return (gameManager.currentUsers || []).filter((u) => typeof u.username === 'string' && connected(io, u)).map((u) => u.username);
}

/** Usernames sent one less than `gapMs` before `t`. */
function gapNames(t, gapMs) {
    return [...lastSent].filter(([, at]) => t - at < gapMs).map(([name]) => name);
}

/** `fn` over `items`, at most `limit` at a time; results in order. */
async function mapLimit(items, limit, fn) {
    const out = new Array(items.length);
    let next = 0;
    const worker = async () => {
        while (next < items.length) {
            const i = next++;
            out[i] = await fn(items[i]);
        }
    };
    await Promise.all(Array.from({ length: Math.min(limit, items.length) }, worker));
    return out;
}

/** Has a graceful shutdown begun (lobbies are not handed off; push/widgetPush.js asks too)? */
function shuttingDown() {
    try {
        return require('../utils/shutdown').isShuttingDown() === true;
    } catch {
        return false;
    }
}

/** Why the lobby takes no notification now, or null. */
function lobbyRefusal(lobbyId, lobbyRef, host) {
    const lobby = gameManager.getLobbyById(lobbyId);
    if (!lobby || lobby !== lobbyRef) return 'gone';
    if (lobby.isDemo) return 'demo';
    if (require('../socket/lobbyPrivacy').isPrivate(lobby)) return 'private';
    if ((lobby.players || []).length >= seatsOf(lobby)) return 'full';
    if (!(lobby.players || []).some((p) => !p.isBot && p.username === host)) return 'hostLeft';
    return null;
}

/**
 * createLobby's hook: arm the decision for `lobby`. Never throws.
 * @returns {boolean} armed
 */
function lobbyCreated(io, lobby) {
    try {
        if (!lobby?.id || lobby.isDemo) return false;
        const host = lobby.createdBy;
        if (typeof host !== 'string' || !host || isBotName(host) || isReviewAccount(host)) return false;
        if (!config.enabled()) return false;
        const s = senders();
        if (!s.apns && !s.fcm) return false;
        const lobbyId = lobby.id;
        clearTimeout(pending.get(lobbyId));
        const timer = safeTimeout(() => {
            pending.delete(lobbyId);
            return sendForLobby(io, lobbyId, lobby, host);
        }, pacing().NEW_GAME_PUSH_DELAY_MS, 'newGamePush');
        timer.unref?.();
        pending.set(lobbyId, timer);
        return true;
    } catch (error) {
        logger.warn('Game notification not armed', { error: error.message });
        return false;
    }
}

/**
 * The decision and the sends (see the header).
 * @returns {Promise<{skipped?: string, recipients?: string[], sent?: number, failed?: number, removed?: number}>}
 */
async function sendForLobby(io, lobbyId, lobbyRef, host, { now = Date.now } = {}) {
    if (!config.enabled()) return { skipped: 'off' };
    if (shuttingDown()) return { skipped: 'shutdown' };
    const early = lobbyRefusal(lobbyId, lobbyRef, host);
    if (early) return { skipped: early };
    const s = senders();
    const coll = devices.collection();
    const users = (() => {
        try {
            return require('../database').getUsersCollection?.() || null;
        } catch {
            return null;
        }
    })();
    // Without the users collection the blocks cannot be checked: send nothing
    if (!coll || !users) return { skipped: 'noDb' };

    const gyb = isGyb(lobbyRef);
    const members = new Set((lobbyRef.players || []).filter((p) => !p.isBot).map((p) => p.username));
    const usable = (row) => typeof row?.username === 'string' && row.username !== host && !members.has(row.username)
        && Boolean(s[PLATFORM_SENDER[row.platform]]) && typeof row.token === 'string' && row.token
        && (!gyb || (Array.isArray(row.caps) && row.caps.includes(GYB_CAP)));
    const gapMs = pacing().NEW_GAME_PUSH_GAP_MS;
    // Only the devices of accounts that could get one now (the rest are
    // checked again after the reads)
    const excluded = [host, ...members, ...onlineNames(io), ...gapNames(now(), gapMs)];
    const rows = (await devices.candidates(coll, excluded)).filter(usable);
    const wanted = (name, t) => !isOnline(io, name) && !(t - (lastSent.get(name) ?? -Infinity) < gapMs);
    let names = [...new Set(rows.map((r) => r.username))].filter((n) => wanted(n, now()));
    if (!names.length) return { skipped: 'nobody', recipients: [] };

    const [hostDoc, docs] = await Promise.all([
        users.findOne({ username: host }, { projection: { blockedUsers: 1 } }),
        users.find({ username: { $in: names } }, { projection: { username: 1, blockedUsers: 1, mergedInto: 1 } }).toArray()
    ]);
    const hostBlocks = new Set(Array.isArray(hostDoc?.blockedUsers) ? hostDoc.blockedUsers : []);
    const ok = new Set(docs
        .filter((d) => !d.mergedInto && !hostBlocks.has(d.username) && !(Array.isArray(d.blockedUsers) && d.blockedUsers.includes(host)))
        .map((d) => d.username));

    // At send time, after the awaits: the lobby and every recipient again,
    // and the gap is taken in the same synchronous step
    if (shuttingDown()) return { skipped: 'shutdown' };
    const late = lobbyRefusal(lobbyId, lobbyRef, host);
    if (late) return { skipped: late };
    const t = now();
    names = names.filter((n) => ok.has(n) && !members.has(n) && wanted(n, t));
    for (const n of names) lastSent.set(n, t);
    prune(t, gapMs);
    if (!names.length) return { skipped: 'nobody', recipients: [] };

    const chosen = new Set(names);
    const notification = { body: `${host} is starting a game!`, lobbyId, host };
    const results = await mapLimit(rows.filter((r) => chosen.has(r.username)), SEND_CONCURRENCY, async (row) => {
        const res = await s[PLATFORM_SENDER[row.platform]].send(row, notification);
        if (res.remove) {
            try {
                await devices.removeToken(coll, row.token);
            } catch (error) {
                logger.warn('Dead push device not removed', { platform: row.platform, error: error.message });
            }
        }
        return { platform: row.platform, ...res };
    });
    const out = {
        recipients: names,
        sent: results.filter((r) => r.ok).length,
        failed: results.filter((r) => !r.ok).length,
        removed: results.filter((r) => r.remove).length
    };
    const reasons = [...new Set(results.filter((r) => !r.ok).map((r) => `${r.platform} ${r.status} ${r.reason || ''}`.trim()))];
    logger.info('Game notification sent', { lobbyId, host, players: names.length, devices: results.length, sent: out.sent, failed: out.failed, removed: out.removed, ...(reasons.length && { reasons }) });
    return out;
}

/** Forget gap entries older than the gap (the map stays small). */
function prune(t, gapMs) {
    for (const [name, at] of lastSent) if (t - at >= gapMs) lastSent.delete(name);
}

/** Test-only: the senders to use (null for none), and a clean slate. */
function _setSendersForTests(next) {
    built = next === undefined ? undefined : { apns: next?.apns || null, fcm: next?.fcm || null };
}

function _resetForTests() {
    for (const t of pending.values()) clearTimeout(t);
    pending.clear();
    lastSent.clear();
    if (built) for (const s of Object.values(built)) s?.close?.();
    built = undefined;
}

module.exports = {
    lobbyCreated, sendForLobby, logStatus, isOnline, senders, mapLimit, shuttingDown, PLATFORM_SENDER, SEND_CONCURRENCY,
    _pending: pending, _lastSent: lastSent, _setSendersForTests, _resetForTests
};
