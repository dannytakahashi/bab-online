/**
 * The widgets' push addresses (Mongo collection `widgetDevices`, one row per
 * WidgetKit push token; server/database.js builds a unique index on `token`,
 * one on `username` and a TTL on `updatedAt`):
 *
 *   { username, platform ('ios' | 'macos'), token (lowercase hex),
 *     environment ('sandbox' | 'production'), createdAt, updatedAt }
 *
 * Written only by the widget's own request (routes/widget.js, `push`), and
 * only when the token is new, was another account's, changed its platform
 * or environment, or was not refreshed for REFRESH_MS: a widget asks every
 * few minutes and must not cost a write each time. A widget that is removed,
 * or whose device signed out, stops asking, and the TTL drops its row after
 * TTL_SEC. An account keeps its 10 most recently refreshed rows.
 *
 * Read by push/widgetPush.js (every row), removed by a dead token there, by
 * an admin's Sign out everywhere and by an account deletion; an admin rename
 * or merge moves rows to the new name (server/admin/, as pushDevices). Those
 * keep `updatedAt`: only a request from the widget proves it is still there.
 * Never log a token.
 */

'use strict';

const { keepNewest, SEND_PROJECTION: PUSH_PROJECTION } = require('./devices');

const MAX_WIDGETS_PER_USER = 10;
const REFRESH_MS = 24 * 60 * 60 * 1000;
const TTL_SEC = 14 * 24 * 60 * 60;

/** The fields a send needs (as the game notifications', without their caps). */
const { caps: _caps, ...SEND_PROJECTION } = PUSH_PROJECTION;

/** The collection, or null (no database yet, or a test that mocks none). */
function collection() {
    try {
        return require('../database').getWidgetDevicesCollection?.() || null;
    } catch {
        return null;
    }
}

/**
 * Store, move or refresh a widget's token for `username`; a row that is
 * already right and fresh is left alone.
 * @returns {Promise<{written: boolean, isNew: boolean, moved: boolean, pruned: number}>}
 */
async function note(coll, { username, platform, token, environment, now = new Date() }) {
    const before = await coll.findOne({ token });
    if (before && before.username === username && before.platform === platform && before.environment === environment
        && now - new Date(before.updatedAt) < REFRESH_MS) {
        return { written: false, isNew: false, moved: false, pruned: 0 };
    }
    const set = { username, platform, environment, updatedAt: now };
    try {
        await coll.updateOne({ token }, { $set: set, $setOnInsert: { token, createdAt: now } }, { upsert: true });
    } catch (error) {
        // Two widgets of one device asking at once with a new token: the
        // loser of the unique index updates the row the winner inserted
        if (error?.code !== 11000) throw error;
        await coll.updateOne({ token }, { $set: set });
    }
    const pruned = await keepNewest(coll, username, MAX_WIDGETS_PER_USER);
    return { written: true, isNew: !before, moved: Boolean(before && before.username !== username), pruned };
}

/** Every row, only the fields a send needs. */
async function all(coll) {
    return coll.find({}, { projection: SEND_PROJECTION }).toArray();
}

module.exports = { collection, note, all, MAX_WIDGETS_PER_USER, REFRESH_MS, TTL_SEC, SEND_PROJECTION };
