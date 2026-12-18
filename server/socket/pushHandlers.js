/**
 * Game notifications ("Notify me when someone starts a game", a per-device
 * Settings switch, off by default; owner 2026-12-17): the iOS and Mac apps
 * register the device's push address with c2s setPushDevice and get s2c
 * pushDevice back (contract/src/c2s.js, contract/README.md "Game
 * notifications").
 *
 * WIRE STUB: this file only answers the event so the contract holds. It
 * checks the payload and the sign-in and stores nothing yet: a valid
 * request from a signed-in socket is answered {on: false, refused: 'Not
 * available yet'}. The device store and the APNs / FCM senders replace it.
 */

const gameManager = require('../game/GameManager');
const { validate } = require('./validators');

const APPLE_PLATFORMS = new Set(['ios', 'macos']);
const HEX = /^[0-9a-fA-F]+$/;

/**
 * c2s setPushDevice {platform, token, environment?, on} -> pushDevice to
 * this socket only (registered with safeHandler and the setPushDevice limit;
 * Joi is checked here so a bad payload is a refused ack, never serverError).
 */
function setPushDevice(socket, io, data) {
    const ack = (on, refused) => socket.emit('pushDevice', refused ? { on, refused } : { on });
    let req;
    try {
        req = validate('setPushDevice', data);
    } catch {
        return ack(false, 'Invalid device');
    }
    if (APPLE_PLATFORMS.has(req.platform) && !HEX.test(req.token)) return ack(false, 'Invalid device');
    if (!gameManager.getUserBySocketId(socket.id)) return ack(false, 'Sign in first');
    return ack(false, 'Not available yet');
}

module.exports = { setPushDevice };
