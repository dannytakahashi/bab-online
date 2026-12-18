/**
 * The Settings button "Send a test notification" (owner 2026-12-18): one
 * notification to the requesting account's own registered devices, so a
 * player can see that game notifications reach a device without a second
 * account. c2s testPush {token?} -> s2c testPushResult
 * (socket/pushHandlers.js; contract/README.md "Game notifications (push)").
 *
 * Unlike a new-game notification it ignores the online rule, the 5-minute
 * gap, blocks and the Get Your Bid cap: the press is the opt-in. It still
 * needs sending on (NEW_GAME_PUSH) and a sender (APNs / FCM credentials).
 * With `token`, only that device's row of this account; without, every
 * device of the account (at most devices.MAX_DEVICES_PER_USER).
 *
 * sendTest resolves (never rejects) to one of
 *   {result: 'off'}            NEW_GAME_PUSH is false
 *   {result: 'notConfigured'}  no APNs and no FCM credentials
 *   {result: 'noDevice'}       no row for this account (or for `token`)
 *   {result: 'refused', refused: 'Try again later'}  no database, or a read failed
 *   {result: 'tried', devices: [{platform, environment?, outcome, reason?, removed?}]}
 * where outcome is 'sent' (the service took it), 'rejected' (the service
 * answered no: reason is its code, BadDeviceToken / Unregistered /
 * DeviceTokenNotForTopic / UNREGISTERED...), 'failed' (no answer: timeout,
 * a connection error) or 'noSender' (no credentials for that platform). A
 * token the service calls dead is deleted as for a new-game notification
 * (removed: true). Never a token, a key or a JWT in the result or the log.
 */

'use strict';

const config = require('./config');
const devices = require('./devices');
const newGamePush = require('./newGamePush');

const TEST_KIND = 'test';
/** What the device shows (the tap only opens the app). */
const TEST_NOTIFICATION = Object.freeze({
    kind: TEST_KIND,
    title: 'BAB Online',
    body: 'Test notification: game notifications work on this device.'
});
const REASON_MAX = 64;

/** A service's reason as the result carries it: short, plain characters only. */
function cleanReason(reason, status) {
    const text = typeof reason === 'string' && reason ? reason : (status ? `HTTP ${status}` : 'no answer');
    return text.replace(/[^A-Za-z0-9 _.:-]/g, '').slice(0, REASON_MAX) || 'no answer';
}

/** One device's line of the result (never its token). */
function line(row, res) {
    const base = { platform: row.platform, ...(row.environment && { environment: row.environment }) };
    if (!res) return { ...base, outcome: 'noSender' };
    if (res.ok) return { ...base, outcome: 'sent' };
    return {
        ...base,
        outcome: res.status ? 'rejected' : 'failed',
        reason: cleanReason(res.reason, res.status),
        ...(res.remove && { removed: true })
    };
}

/**
 * Send the test to `username`'s devices (or the one with `token`).
 * @param {{username: string, token?: string, log?: {warn: Function}}} req
 */
async function sendTest({ username, token, log }) {
    if (!config.enabled()) return { result: 'off' };
    const s = newGamePush.senders();
    if (!s.apns && !s.fcm) return { result: 'notConfigured' };
    const coll = devices.collection();
    if (!coll) return { result: 'refused', refused: 'Try again later' };
    let rows;
    try {
        rows = (await devices.ofAccount(coll, username, token))
            .filter((r) => typeof r?.token === 'string' && r.token && newGamePush.PLATFORM_SENDER[r.platform]);
    } catch (error) {
        log?.warn('Test notification: devices not read', { error: error.message });
        return { result: 'refused', refused: 'Try again later' };
    }
    if (!rows.length) return { result: 'noDevice' };
    const lines = await newGamePush.mapLimit(rows, newGamePush.SEND_CONCURRENCY, async (row) => {
        const sender = s[newGamePush.PLATFORM_SENDER[row.platform]];
        if (!sender) return line(row, null);
        const res = await sender.send(row, TEST_NOTIFICATION);
        if (res.remove) {
            try {
                await devices.removeToken(coll, row.token);
            } catch (error) {
                log?.warn('Dead push device not removed', { platform: row.platform, error: error.message });
                return line(row, { ...res, remove: false });
            }
        }
        return line(row, res);
    });
    return { result: 'tried', devices: lines };
}

module.exports = { sendTest, TEST_NOTIFICATION, TEST_KIND, cleanReason };
