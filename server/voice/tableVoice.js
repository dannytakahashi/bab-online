/**
 * The SFU voice rooms of a tournament's tables: the registry sfu/sfuRoom.js
 * reads. Nothing opens a table's room yet, so every lookup here is empty.
 *
 * A table's room hangs on a host, held in its tournament's `t.voiceTables`
 * (Map gameId -> host), beside the tournament's own room (`t.voiceRoom`):
 *   {kind: 'table', tournamentId, gameId, t, over,
 *    voiceRoom: {mode: 'sfu' | 'mesh', order, members, sfu}}
 *   voiceRoom.members  sid -> {username, order, sfu: true}, as a
 *                      tournament's; sfuRoom.sync(io, host) brings the
 *                      roster in line after a change, then `reindex(host)`
 *   over               the game is gone; sfuRoom takes the host out of
 *                      `voiceTables` with its last member
 */

'use strict';

const gameManager = require('../game/GameManager');

// sid -> the host whose room it is in (one at most)
const sidIndex = new Map();

/** `host`'s members changed: the index follows. */
function reindex(host) {
    for (const [sid, h] of sidIndex) if (h === host) sidIndex.delete(sid);
    for (const sid of host.voiceRoom.members.keys()) sidIndex.set(sid, host);
}

/** The host whose room `sid` is in, or null. */
const hostOf = (sid) => sidIndex.get(sid) ?? null;

/** Every SFU host of the registered tournaments. */
function hosts() {
    const all = [];
    for (const t of gameManager.tournaments.values()) {
        if (t.retired || !t.voiceTables) continue;
        for (const host of t.voiceTables.values()) if (host.voiceRoom.mode === 'sfu') all.push(host);
    }
    return all;
}

module.exports = { reindex, hostOf, hosts };
