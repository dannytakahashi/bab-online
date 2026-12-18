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
 * Written by the setPushDevice handler (socket/pushHandlers.js), removed by
 * on:false, by a sender that learns the token is dead (newGamePush) and by
 * an account deletion; an admin rename or merge moves rows to the new name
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
    // Keep the newest MAX_DEVICES_PER_USER for the account
    const rows = await coll.find({ username }, { projection: { token: 1, updatedAt: 1 } }).toArray();
    let pruned = 0;
    if (rows.length > MAX_DEVICES_PER_USER) {
        rows.sort((a, b) => new Date(b.updatedAt) - new Date(a.updatedAt));
        for (const row of rows.slice(MAX_DEVICES_PER_USER)) {
            pruned += (await coll.deleteOne({ token: row.token, username }))?.deletedCount || 0;
        }
    }
    return { moved: Boolean(before && before.username !== username), pruned };
}

/** Remove `token` if it is `username`'s. @returns {Promise<boolean>} removed */
async function unregister(coll, { username, token }) {
    return ((await coll.deleteOne({ token, username }))?.deletedCount || 0) > 0;
}

/** A token a push service called dead. */
async function removeToken(coll, token) {
    return ((await coll.deleteOne({ token }))?.deletedCount || 0) > 0;
}

/** Every device of every account but `username`. */
async function othersThan(coll, username) {
    return coll.find({ username: { $ne: username } }).toArray();
}

module.exports = { collection, register, unregister, removeToken, othersThan, MAX_DEVICES_PER_USER };
