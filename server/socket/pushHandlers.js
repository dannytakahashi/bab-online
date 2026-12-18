/**
 * Game notifications ("Notify me when someone starts a game", a per-device
 * Settings switch, off by default; owner 2026-12-17): the iOS and Mac apps
 * (and the Android app to come) register the device's push address with
 * c2s setPushDevice and get s2c pushDevice back (contract/src/c2s.js,
 * contract/README.md "Game notifications (push)"). The rows are
 * server/push/devices.js; the sending is server/push/newGamePush.js.
 *
 * Every request is answered pushDevice, to this socket only:
 *   {on: true}                stored for this account (a token another
 *                             account had moves here)
 *   {on: false}               on:false: the row is gone (or was never this
 *                             account's)
 *   {on: false, refused}      nothing changed: 'Invalid device' (schema, or
 *                             an Apple token that is not hex), 'Sign in
 *                             first', 'Try again later' (no database)
 * NEW_GAME_PUSH=false still stores and acks. Never log a token.
 */

const gameManager = require('../game/GameManager');
const { validate } = require('./validators');
const { socketLogger } = require('../utils/logger');
const devices = require('../push/devices');

const APPLE_PLATFORMS = new Set(['ios', 'macos']);
const HEX = /^[0-9a-fA-F]+$/;

/**
 * c2s setPushDevice {platform, token, environment?, on} -> pushDevice to
 * this socket only (registered with safeHandler and the setPushDevice limit;
 * Joi is checked here so a bad payload is a refused ack, never serverError).
 */
async function setPushDevice(socket, io, data) {
    const ack = (on, refused) => socket.emit('pushDevice', refused ? { on, refused } : { on });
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

module.exports = { setPushDevice };
