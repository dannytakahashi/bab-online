/**
 * The game-notification devices (Mongo collection `pushDevices`, one row
 * per device token; server/database.js builds a unique index on `token`
 * and one on `username`):
 *
 *   { username,            the account, the exact username as in users
 *     platform,            'ios' | 'macos' | 'android'
 *     token,               APNs device token (lowercase hex) or FCM
 *                          registration token; unique: a token belongs to
 *                          one username, so registering it moves it
 *     environment,         'sandbox' | 'production' (Apple), null (android)
 *     build, client,       from the socket's clientHello (diagnostics)
 *     caps,                the clientHello caps when it registered (a Get
 *                          Your Bid lobby goes only to rows with getYourBid)
 *     createdAt, updatedAt }
 *
 * Written by the setPushDevice handler (socket/pushHandlers.js), read by
 * the Settings button's test (push/testPush.js: the account's own), removed by
 * on:false, by a sender that learns the token is dead (newGamePush), by an
 * admin's Sign out everywhere (socket/adminHandlers.js) and by an account
 * deletion; an admin rename or merge moves rows to the new name
 * (server/admin/accountDelete.js, accountRename.js, accountMerge.js).
 * Never log a token.
 */

'use strict';

/** The most devices one account keeps (the least recently registered go first). */
const MAX_DEVICES_PER_USER = 10;

/** The collection, or null (no database yet, or a test that mocks none). */
function collection() {
    try {
        return require('../database').getPushDevicesCollection?.() || null;
    } catch {
        return null;
    }
}

/**
 * Store (or move) a device for `username`.
 * @returns {Promise<{moved: boolean, pruned: number}>}
 */
async function register(coll, { username, platform, token, environment, build, client, caps, now = new Date() }) {
    const before = await coll.findOne({ token }, { projection: { username: 1 } });
    const set = { username, platform, environment: environment ?? null, build: build ?? null, client: client ?? null, caps: caps || [], updatedAt: now };
    try {
        await coll.updateOne({ token }, { $set: set, $setOnInsert: { token, createdAt: now } }, { upsert: true });
    } catch (error) {
        // Two upserts of one new token racing on the unique index: the
        // loser updates the row the winner inserted
        if (error?.code !== 11000) throw error;
        await coll.updateOne({ token }, { $set: set });
    }
    const pruned = await keepNewest(coll, username, MAX_DEVICES_PER_USER);
    return { moved: Boolean(before && before.username !== username), pruned };
}

/** Keep the account's `max` most recently updated rows (push/widgetDevices.js too). @returns {Promise<number>} removed */
async function keepNewest(coll, username, max) {
    const rows = await coll.find({ username }, { projection: { token: 1, updatedAt: 1 } }).toArray();
    let pruned = 0;
    if (rows.length > max) {
        rows.sort((a, b) => new Date(b.updatedAt) - new Date(a.updatedAt));
        for (const row of rows.slice(max)) {
            pruned += (await coll.deleteOne({ token: row.token, username }))?.deletedCount || 0;
        }
    }
    return pruned;
}

/** Remove `token` if it is `username`'s. @returns {Promise<boolean>} removed */
async function unregister(coll, { username, token }) {
    return ((await coll.deleteOne({ token, username }))?.deletedCount || 0) > 0;
}

/** A token a push service called dead. */
async function removeToken(coll, token) {
    return ((await coll.deleteOne({ token }))?.deletedCount || 0) > 0;
}

/** The fields a send needs (never the diagnostics). */
const SEND_PROJECTION = Object.freeze({ _id: 0, username: 1, platform: 1, token: 1, environment: 1, caps: 1 });

/**
 * The devices of every account not in `excluded` (the host, the lobby's
 * members, players online now or inside the gap): only the fields a send
 * needs, so a lobby never loads the whole collection's documents.
 */
async function candidates(coll, excluded) {
    return coll.find({ username: { $nin: [...new Set(excluded)] } }, { projection: SEND_PROJECTION }).toArray();
}

/**
 * `username`'s own devices (the Settings button's test, push/testPush.js):
 * all of them, or only the row with `token` (an Apple token in either case)
 * when one is given. Only the fields a send needs.
 */
async function ofAccount(coll, username, token) {
    const query = { username };
    if (typeof token === 'string' && token) query.token = { $in: [...new Set([token, token.toLowerCase()])] };
    return coll.find(query, { projection: SEND_PROJECTION }).toArray();
}

/** Remove every device of `username` (an admin's Sign out everywhere). @returns {Promise<number>} */
async function removeAccount(coll, username) {
    return (await coll.deleteMany({ username }))?.deletedCount || 0;
}

module.exports = { collection, register, keepNewest, unregister, removeToken, candidates, ofAccount, removeAccount, SEND_PROJECTION, MAX_DEVICES_PER_USER };
