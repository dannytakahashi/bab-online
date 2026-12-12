/**
 * The "Same room" voice kill switch (server/voice/sameRoom.js), in a module
 * with no dependencies. SAME_ROOM:
 *   on (unset or any unknown value)  everything on
 *   nohint                            the button works, no same-network hint
 *   off / false / 0 / disabled / no   everything off: getVoiceSameRoom and
 *                                     setVoiceSameRoom are dropped silently,
 *                                     no voiceSameRoom / voiceSameRoomHint is
 *                                     sent and the sweep does nothing
 * Read on every call; never cached. A client shows the Same room button
 * only after a voiceSameRoom for its room arrives, and clears its groups
 * when a getVoiceSameRoom goes unanswered, so `off` hides the feature on
 * every capable client.
 */

'use strict';

const OFF = ['off', 'false', '0', 'disabled', 'no'];

/** 'on' | 'nohint' | 'off'. */
function sameRoomMode(env = process.env) {
    const v = String(env.SAME_ROOM || '').trim().toLowerCase();
    if (OFF.includes(v)) return 'off';
    if (v === 'nohint') return 'nohint';
    return 'on';
}

const sameRoomEnabled = (env = process.env) => sameRoomMode(env) !== 'off';
const sameRoomHints = (env = process.env) => sameRoomMode(env) === 'on';

module.exports = { sameRoomMode, sameRoomEnabled, sameRoomHints };
