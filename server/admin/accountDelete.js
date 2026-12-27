/**
 * Deleting an account: ONE implementation for the player's own Delete
 * account (authHandlers.deleteAccount; App Store Guideline 5.1.1(v)) and
 * the admin panel's (adminHandlers deleteAccount, owner 2026-11-11:
 * "ability to delete accounts from the admin panel").
 *
 * What a deletion removes or changes, keyed by the username:
 *   - open password reset links: revoked first (passwordResets keeps the
 *     used / revoked records as history; the link page refuses a deleted
 *     account anyway, this closes the link itself);
 *   - gameRecords: the name becomes '[deleted]' in team1Players /
 *     team2Players (shared documents: the other players keep their games;
 *     a bot game's personas in team1Bots / team2Bots are not names of
 *     accounts and stay as they are), and its entry leaves `statsPending`
 *     (a game still being credited: profileHandlers.recordGameStats);
 *     `statsDeltas.names.<pos>` (the seat names the Records superlatives
 *     read, 2026-11-20) becomes '[deleted]' too;
 *   - tournamentRecords (the tournament history, 2026-11-25): the name
 *     becomes '[deleted]' wherever a record holds it (players, winners,
 *     standings, the Cut for a buck participants and winner, the host:
 *     tournamentRecordNames.js); a tournament still running records the
 *     deleted name as '[deleted]' when it ends (deletedUsernames, and the
 *     name hold: profileHandlers.recordRenamer);
 *   - other players' blockedUsers: for an ADMIN delete the name is pulled,
 *     so a new account that later takes the freed name does not start out
 *     blocked; a player's OWN delete keeps them (pullBlocks: false), so a
 *     blocked player cannot clear every block on their name by deleting
 *     the account and signing up again as the same name;
 *   - reports: KEPT for the record (the owner keeps the history of who
 *     reported whom), marked `reporterDeletedAt` / `reportedDeletedAt`, so
 *     a report about a deleted account is never read as one about a new
 *     account with the same name;
 *   - pushDevices (game notifications, server/push/devices.js): every
 *     device row of the name is deleted (no notification goes to it again),
 *     and so is every widgetDevices row (the widgets' push addresses,
 *     server/push/widgetDevices.js); once more after the user document is
 *     replaced, for a widget or another device that asked meanwhile (a
 *     player's own delete revokes no session before that);
 *   - the user document itself (password hash, sessions, stats and
 *     botStats (human and bot games) and with them the leaderboard rows, pictures, block list, admin fields),
 *     REPLACED by _id AND name with a name hold (owner 2026-11-15): a
 *     tombstone `{username, mergedInto: '[deleted]', deletedAt,
 *     nameHeldUntil}` that keeps the name taken for NAME_HOLD_MS (30 days),
 *     so nobody can sign up as the name at once and inherit what is still
 *     keyed by it (other players' blocks, reports, an in-flight game). It
 *     is a tombstone to every reader (mergedInto set): sign-in says
 *     "Invalid username or password!", sign-up "That name is taken.",
 *     leaderboard / search / profiles skip it; a TTL index on
 *     nameHeldUntil (server/database.js) removes it when it lapses, and
 *     usernameRules.findNameClash frees a lapsed one it finds before the TTL
 *     monitor runs; an admin frees it earlier by deleting the tombstone in
 *     the panel. If the account was renamed meanwhile (the CLI, another
 *     process; the panel and the self-delete share one queue,
 *     mergeQueue.js) nothing is replaced and eraseAccount throws;
 *   - the tombstones that point at it (`mergedInto: <name>`: accounts
 *     merged into it and the redirects its renames left), so nothing tied
 *     to the person remains and those names are free again;
 *   - an admin rename that stopped partway (`renamePending.from` on the
 *     account: games, reports, block lists and tombstones may still name
 *     the OLD name, and deleting the account deletes the old name's
 *     redirect, freeing it): every step above runs for the old name too,
 *     so nothing of the person stays under a name anyone can take. Only
 *     while the old name is free or still this account's redirect (a
 *     different account that holds it now keeps its own data).
 * Not changed: adminAudit (a log of what happened, by the names of the
 * time). Data first, the user document last: a failure partway leaves the
 * account in place, and deleting again finishes the job (every step is
 * safe to repeat).
 *
 * In memory (forgetAccount): the leaderboard / records caches, the avatar
 * store, `gameManager.deletedUsernames` (an in-flight game cannot write
 * the name back into a new game record), with LIVE_PERSIST write the
 * account's chat in live games and tournaments and their saved docs
 * (liveStore.scrubChat), and the voice block lists of the
 * players whose lists changed (refreshBlockLists, without telling their
 * clients: a dead name in a client's list is harmless, and iOS builds up
 * to 1.2.1 build 9 show every blockListUpdated as a "Block list updated."
 * alert).
 *
 * Deleting a TOMBSTONE (deleteTombstone) is different: it removes only
 * that document, which frees the name. The account it points at keeps its
 * games and stats; for a merged name its `mergedFrom` entry moves to
 * `mergedFromFreed` (history kept), because `mergedFrom` is the merge's
 * "already merged" guard: a new account that signs up with the freed name
 * and is merged into the same account later gets its stats added.
 */

'use strict';

const { revokeOpenResetLinks } = require('./setPassword');
const { renameSeatNames } = require('./seatNames');
const { renameInTournamentRecords } = require('./tournamentRecordNames');
const { createModuleLogger } = require('../utils/logger');

const logger = createModuleLogger('admin');

const { DELETED_NAME, isNameHold } = require('./nameHold');
// How long a deleted account's name stays taken (owner 2026-11-15)
const NAME_HOLD_MS = 30 * 24 * 60 * 60 * 1000;

// When each name was deleted in this process (never cleared by a new
// sign-up of the name, unlike gameManager.deletedUsernames): a seat in a
// game created before then belonged to the deleted account, so nobody
// signed in as the name now may take it (rejoinGame, spectate, /active).
// Covers every live game while games do not outlive the process. Deploy
// survival (LIVE_PERSIST=on, PR 5) lets a game move to a new process: the
// adoption must rebuild this from the name hold's deletedAt (users doc
// {mergedInto: '[deleted]', deletedAt}) for every seat owner and chat
// sender it looks up: it does (persist/adopt.js -> noteDeletedAccount
// below). Write mode adopts nothing.
const deletedAt = new Map();

/**
 * Deploy survival (LIVE_PERSIST=on, persist/adopt.js): a game adopted from
 * another process names `username`, whose account is a name hold deleted
 * at `atMs` (users {mergedInto: '[deleted]', deletedAt}). This process
 * learns it as forgetAccount would have taught it: deletedSince and
 * gameManager.deletedUsernames (no stats, no name in the game record).
 */
function noteDeletedAccount(username, atMs) {
    if (typeof username !== 'string' || !username || !Number.isFinite(atMs)) return;
    const prev = deletedAt.get(username);
    if (prev === undefined || atMs > prev) deletedAt.set(username, atMs);
    require('../game/GameManager').deletedUsernames?.add(username);
}

/** Was `username` deleted after `sinceMs` (a game's createdAt)? */
function deletedSince(username, sinceMs) {
    const at = deletedAt.get(username);
    return at !== undefined && at >= (Number(sinceMs) || 0);
}

/**
 * @param {{users, gameRecords?, reports?, passwordResets?, tournamentRecords?, pushDevices?, widgetDevices?}} db
 * @param {{_id: *, username: string}} user - the account, already checked by the caller
 * @param {{now?: Date}} [options]
 * @returns {Promise<{resetLinks: number, gameRecords: number, tournamentRecords: number, blockLists: number, blockers: string[], reports: number, tombstones: number, oldName: string|null, heldUntil: Date}>}
 */
async function eraseAccount(db, user, { now = new Date(), pullBlocks = true } = {}) {
    const { username } = user;
    const out = { resetLinks: 0, gameRecords: 0, tournamentRecords: 0, blockLists: 0, blockers: [], reports: 0, tombstones: 0, oldName: null };
    out.oldName = await unfinishedOldName(db, user);
    const names = out.oldName ? [username, out.oldName] : [username];

    for (const name of names) {
        out.resetLinks += await revokeOpenResetLinks(db, { username: name }, { now });
    }

    // Its game-notification devices and its widgets' push addresses
    const deleteDevices = async (coll) => {
        for (const name of names) {
            out[coll] += (await db[coll].deleteMany({ username: name }))?.deletedCount || 0;
        }
    };
    const deviceColls = ['pushDevices', 'widgetDevices'].filter((coll) => db[coll]);
    for (const coll of deviceColls) {
        out[coll] = 0;
        await deleteDevices(coll);
    }

    if (db.gameRecords) {
        for (const name of names) {
            for (const team of ['team1Players', 'team2Players']) {
                const res = await db.gameRecords.updateMany(
                    { [team]: name },
                    { $set: { [`${team}.$[p]`]: DELETED_NAME } },
                    { arrayFilters: [{ p: name }] }
                );
                out.gameRecords += res?.modifiedCount || 0;
            }
            // The superlatives' seat names (the same records: not counted again)
            await renameSeatNames(db.gameRecords, name, DELETED_NAME);
            // Nothing left to credit; the sweep clears an emptied list
            await db.gameRecords.updateMany(
                { 'statsPending.username': name },
                { $pull: { statsPending: { username: name } } }
            );
        }
    }

    for (const name of names) {
        out.tournamentRecords += await renameInTournamentRecords(db.tournamentRecords, name, DELETED_NAME);
    }

    // Who blocked this name (their live sockets are told afterwards)
    const blockers = new Set();
    for (const name of pullBlocks ? names : []) {
        const found = await db.users.find(
            { blockedUsers: name, _id: { $ne: user._id } },
            { projection: { username: 1 } }
        ).toArray();
        if (!found.length) continue;
        const res = await db.users.updateMany(
            { blockedUsers: name, _id: { $ne: user._id } },
            { $pull: { blockedUsers: name } }
        );
        out.blockLists += res?.modifiedCount || 0;
        for (const b of found) blockers.add(b.username);
    }
    out.blockers = [...blockers];

    if (db.reports) {
        for (const name of names) {
            for (const [field, mark] of [['reporter', 'reporterDeletedAt'], ['reported', 'reportedDeletedAt']]) {
                const res = await db.reports.updateMany(
                    { [field]: name, [mark]: { $exists: false } },
                    { $set: { [mark]: now } }
                );
                out.reports += res?.modifiedCount || 0;
            }
        }
    }

    // The account becomes its name hold in one write (never a moment with
    // the name free, which a sign-up could take)
    const gone = await db.users.replaceOne(
        { _id: user._id, username, mergedInto: { $exists: false } },
        { username, mergedInto: DELETED_NAME, deletedAt: now, nameHeldUntil: new Date(now.getTime() + NAME_HOLD_MS) }
    );
    if (!gone?.matchedCount) {
        // Renamed or merged since the caller read it: never delete the
        // document under another name (deleting again finds it by its name)
        throw new Error(`eraseAccount: "${username}" changed before its document was deleted`);
    }
    out.heldUntil = new Date(now.getTime() + NAME_HOLD_MS);
    // Rows written since the first pass: the sessions worked until just now
    // (from here on routes/widget.js takes its own row back). The account is
    // gone, so a failure is only logged: deleting again is not possible
    for (const coll of deviceColls) {
        try {
            await deleteDevices(coll);
        } catch (error) {
            logger.warn('Deleted account: devices added during the deletion not removed', { coll, error: error.message });
        }
    }
    // Its tombstones, the old name's redirect among them; for an unfinished
    // rename also the ones still pointing at the old name
    for (const name of names) {
        out.tombstones += (await db.users.deleteMany({ mergedInto: name }))?.deletedCount || 0;
    }
    return out;
}

/**
 * The old name of this account's admin rename that stopped partway
 * (`renamePending.from`, server/admin/accountRename.js), while that name
 * is still the person's: free, or the redirect pointing at this account.
 * Otherwise null (no unfinished rename, or another account holds the name).
 */
async function unfinishedOldName(db, user) {
    const self = await db.users.findOne({ _id: user._id, username: user.username }, { projection: { renamePending: 1 } });
    const from = self?.renamePending?.from;
    if (typeof from !== 'string' || !from || from === user.username) return null;
    const holder = await db.users.findOne({ username: from }, { projection: { mergedInto: 1 } });
    if (!holder || holder.mergedInto === user.username) return from;
    logger.warn('Unfinished rename: the old name belongs to another account now, its data is kept', { username: user.username, oldName: from });
    return null;
}

/**
 * Delete one tombstone (a merged account, or the redirect a rename left):
 * that document only. Refused (null) when the name is not a tombstone by
 * the time of the write.
 * @returns {Promise<{username: string, mergedInto: string}|null>}
 */
async function deleteTombstone(db, username, { now = new Date() } = {}) {
    const doc = await db.users.findOne({ username, mergedInto: { $exists: true } }, { projection: { username: 1, mergedInto: 1 } });
    if (!doc) return null;
    // First (safe to repeat): the kept account's merge record of this name
    // stops counting as "already merged"
    const kept = await db.users.findOne(
        { username: doc.mergedInto, 'mergedFrom.username': username },
        { projection: { mergedFrom: 1 } }
    );
    const entries = (kept?.mergedFrom || []).filter(e => e && e.username === username);
    if (entries.length) {
        await db.users.updateOne(
            { _id: kept._id },
            {
                $pull: { mergedFrom: { username } },
                $push: { mergedFromFreed: { $each: entries.map(e => ({ ...e, nameFreedAt: now })) } }
            }
        );
    }
    const res = await db.users.deleteOne({ _id: doc._id, mergedInto: { $exists: true } });
    return res?.deletedCount ? { username: doc.username, mergedInto: doc.mergedInto } : null;
}

/**
 * The in-process state a deletion must reach (the caller signs the live
 * sockets out itself).
 * @param {Object} io
 * @param {{users}} db
 * @param {string} username
 * @param {{blockers?: string[]}} [erased] - eraseAccount's result
 * @returns {Promise<number>} live sockets whose block list was refreshed
 */
function forgetAccount(io, db, username, erased = {}) {
    const gameManager = require('../game/GameManager');
    const profile = require('../socket/profileHandlers');
    profile.invalidateLeaderboard?.();
    profile.invalidateRecords?.();
    // The old name of an unfinished rename too (eraseAccount erased it)
    for (const name of erased.oldName ? [username, erased.oldName] : [username]) {
        require('../avatar/avatarStore').forgetUser?.(name);
        // Keep an in-flight game from re-inserting this username into a new
        // game record after the anonymization
        gameManager.deletedUsernames?.add(name);
        deletedAt.set(name, Date.now());
        // Deploy survival (LIVE_PERSIST write): their chat lines leave every
        // live game (by sender) and tournament (by username, players' and
        // spectators'), and the saved docs are rewritten without them.
        // System lines stay. A no-op with LIVE_PERSIST off
        require('../game/persist/liveStore').getLiveStore().scrubChat(name);
    }
    return refreshBlockLists(io, db, erased.blockers || [], { emit: false });
}

/**
 * Players whose saved block list changed (a deletion pulled a name, a
 * rename re-pointed one): their live sockets get the new list for voice
 * signaling (socket.data.blockedUsers). With `emit` (a rename) the clients
 * get it too, since they hide blocked players' chat by name and the
 * renamed player's chat would otherwise show: blockListUpdated, the reply
 * both clients already handle, with `silent: true` when asked (web then
 * updates without its "Block list updated" toast, as does iOS from 1.2.2;
 * iOS builds up to 1.2.1 build 9 ignore the field and show their
 * "Block list updated." alert). Read from
 * the database, so it is the list as saved. Best effort: a failure only
 * means the list refreshes at the player's next sign-in.
 * @returns {Promise<number>} sockets updated
 */
async function refreshBlockLists(io, db, usernames, { emit = true, silent = false } = {}) {
    if (!usernames.length || !io?.sockets?.sockets || !db?.users) return 0;
    const gameManager = require('../game/GameManager');
    const { rememberBlockList } = require('../socket/voiceHandlers');
    let n = 0;
    try {
        const docs = await db.users.find({ username: { $in: usernames } }, { projection: { username: 1, blockedUsers: 1 } }).toArray();
        const lists = new Map(docs.map(d => [d.username, d.blockedUsers || []]));
        const owners = new Map((gameManager.currentUsers || []).map(u => [u.socketId, u.username]));
        for (const [id, sock] of io.sockets.sockets) {
            const name = owners.get(id) || sock?.data?.username;
            if (!lists.has(name)) continue;
            rememberBlockList(sock, lists.get(name));
            if (emit) sock.emit('blockListUpdated', { success: true, blockedUsers: lists.get(name), ...(silent ? { silent: true } : {}) });
            n++;
        }
    } catch (error) {
        logger.warn('Live block lists not refreshed (they refresh at the next sign-in)', { error: error.message });
    }
    return n;
}

module.exports = {
    eraseAccount, deleteTombstone, forgetAccount, refreshBlockLists, deletedSince, isNameHold, noteDeletedAccount,
    DELETED_NAME, NAME_HOLD_MS
};
