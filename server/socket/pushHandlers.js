/**
 * Game notifications ("Notify me when someone starts a game", a per-device
 * Settings switch, off by default; owner 2026-12-17): the iOS and Mac apps
 * (and the Android app to come) register the device's push address with
 * c2s setPushDevice and get s2c pushDevice back (contract/src/c2s.js,
 * contract/README.md "Game notifications (push)"). The rows are
 * server/push/devices.js; the sending is server/push/newGamePush.js.
 *
 * Every request is answered pushDevice, to this socket only (each answer
 * also carries caps: ['testPush'], the server features a client may offer):
 *   {on: true}                stored for this account (a token another
 *                             account had moves here)
 *   {on: false}               on:false: the row is gone (or was never this
 *                             account's)
 *   {on: false, refused}      nothing changed: 'Invalid device' (schema, or
 *                             an Apple token that is not hex), 'Sign in
 *                             first', 'Try again later' (no database)
 * NEW_GAME_PUSH=false still stores and acks. Never log a token.
 *
 * c2s testPush {token?} (the Settings button "Send a test notification",
 * owner 2026-12-18) -> s2c testPushResult to this socket only: one test
 * notification to this account's own devices (server/push/testPush.js has
 * the results). Refusals: {result: 'refused', refused} with 'Invalid
 * device', 'Sign in first', 'Try again in a minute' (rateLimiter.testPush,
 * checked here so every press is answered) or 'Try again later'.
 */

const gameManager = require('../game/GameManager');
const { validate } = require('./validators');
const { socketLogger } = require('../utils/logger');
const devices = require('../push/devices');
const rateLimiter = require('./rateLimiter');

/** The server's game-notification features, on every pushDevice (contract s2c pushDevice.caps). */
const SERVER_CAPS = Object.freeze(['testPush']);

const APPLE_PLATFORMS = new Set(['ios', 'macos']);
const HEX = /^[0-9a-fA-F]+$/;

/**
 * c2s setPushDevice {platform, token, environment?, on} -> pushDevice to
 * this socket only (registered with safeHandler and the setPushDevice limit;
 * Joi is checked here so a bad payload is a refused ack, never serverError).
 */
async function setPushDevice(socket, io, data) {
    const ack = (on, refused) => socket.emit('pushDevice', refused ? { on, refused, caps: [...SERVER_CAPS] } : { on, caps: [...SERVER_CAPS] });
    let req;
    try {
        req = validate('setPushDevice', data);
    } catch {
        return ack(false, 'Invalid device');
    }
    const apple = APPLE_PLATFORMS.has(req.platform);
    if (apple && !HEX.test(req.token)) return ack(false, 'Invalid device');
    const user = gameManager.getUserBySocketId(socket.id);
    if (!user) return ack(false, 'Sign in first');
    const coll = devices.collection();
    if (!coll) return ack(false, 'Try again later');

    // APNs tokens are hex; one spelling, so a re-registration finds its row
    const token = apple ? req.token.toLowerCase() : req.token;
    const { username } = user;
    try {
        if (req.on) {
            const info = socket.data?.client || {};
            const appBuild = socket.data?.appBuild ?? socket.data?.androidBuild;
            const res = await devices.register(coll, {
                username,
                platform: req.platform,
                token,
                environment: apple ? (req.environment || 'production') : null,
                build: info.build ?? (appBuild != null ? String(appBuild) : null),
                client: info.client ?? null,
                caps: Array.isArray(info.caps) ? info.caps : []
            });
            socketLogger.info('Push device on', { username, platform: req.platform, ...(apple && { environment: req.environment || 'production' }), ...(res.moved && { moved: true }), ...(res.pruned && { pruned: res.pruned }) });
            return ack(true);
        }
        const removed = await devices.unregister(coll, { username, token });
        socketLogger.info('Push device off', { username, platform: req.platform, removed });
        return ack(false);
    } catch (error) {
        socketLogger.warn('Push device not saved', { username, platform: req.platform, error: error.message });
        return ack(false, 'Try again later');
    }
}

/** A press's id as the client sent it (echoed in the answer), else undefined. */
function pressId(data) {
    const id = data?.id;
    return Number.isInteger(id) && id >= 0 && id <= MAX_PRESS_ID ? id : undefined;
}
const MAX_PRESS_ID = 2147483647;

/**
 * c2s testPush {token?, id?} -> testPushResult to this socket only
 * (registered with safeHandler, no wrapper limit: the limits are checked
 * here and answered). Every answer echoes the press's `id` when it sent a
 * valid one, so a client can drop an answer to an older press. Limits: 3 a
 * minute per socket (rateLimiter.testPush) and, after the sign-in check, 5
 * at once then 5 a minute per account (bucket testPushAccount), so a
 * reconnecting script gets no fresh budget. Never a token in the answer or
 * the log.
 */
async function testPush(socket, io, data) {
    const id = pressId(data);
    const answer = (payload) => socket.emit('testPushResult', id === undefined ? payload : { ...payload, id });
    const tooSoon = { result: 'refused', refused: 'Try again in a minute' };
    if (!rateLimiter.check(socket.id, 'testPush')) return answer(tooSoon);
    let req;
    try {
        req = validate('testPush', data ?? {});
    } catch {
        return answer({ result: 'refused', refused: 'Invalid device' });
    }
    const user = gameManager.getUserBySocketId(socket.id);
    if (!user) return answer({ result: 'refused', refused: 'Sign in first' });
    if (!rateLimiter.take('testPushAccount', user.username).ok) {
        socketLogger.warn('Test notification: account limit', { username: user.username });
        return answer(tooSoon);
    }
    let out;
    try {
        out = await require('../push/testPush').sendTest({ username: user.username, token: req.token, log: socketLogger });
    } catch (error) {
        // every press is answered, never left to the client's timeout
        socketLogger.warn('Test notification failed', { username: user.username, error: error.message });
        out = { result: 'refused', refused: 'Try again later' };
    }
    const tried = out.devices || [];
    socketLogger.info('Test notification', {
        username: user.username,
        result: out.result,
        ...(tried.length && {
            devices: tried.length,
            sent: tried.filter((d) => d.outcome === 'sent').length,
            outcomes: tried.map((d) => `${d.platform} ${d.outcome}${d.reason ? ` ${d.reason}` : ''}`)
        })
    });
    return answer(out);
}

module.exports = { setPushDevice, testPush, SERVER_CAPS };
