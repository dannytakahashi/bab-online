/**
 * The widget nudge: a silent WidgetKit push ("content-changed", no name and
 * no content, ever) that has the widgets read the lists again
 * (routes/widget.js) when the main room's lists changed in a way a widget
 * shows. iOS / iPadOS 26 and macOS 26 widgets send a push token; older ones
 * have none and only refresh on their own schedule.
 *
 * gameLifecycle.emitLobbiesUpdated (every list change passes there) calls
 * listsChanged(). It compares widgetList.signature() (lobbies and member
 * counts, listed games but the demo, tournaments' phase and round; not
 * scores, watchers or names) with the one last sent, and on a difference
 * arms one round:
 *   - pacing().WIDGET_PUSH_COALESCE_MS (3 s) after the first change, so a
 *     burst is one round;
 *   - never less than pacing().WIDGET_PUSH_GAP_MS (2 min) after the last
 *     round, and always then (trailing), so the last state is always sent.
 * The signature is taken again when the timer fires: back to the last one
 * sent, the round goes only to the widgets that are `behind`, usually none:
 * those that read the lists in between (listsRead, from routes/widget.js)
 * and so show something that is gone, and those the last send did not reach.
 *
 * Lobbies do not outlive a process, and the widgets still show the last
 * one's. So the first socket connection sends a round (firstClient, from
 * socket/index.js): by then requests reach this process. At the boot itself
 * they may not yet (a deploy's two processes overlap), and the widgets would
 * read the old lists again.
 *
 * A round goes to every widgetDevices row through APNs, SEND_CONCURRENCY at
 * a time; a dead token is deleted. A send that failed for now (no answer,
 * 429, 5xx) is tried again after the gap, for that widget only, at most
 * MAX_RETRIES times in a row until the lists change again; after that the
 * widget's own schedule has to do. A round whose rows could not be read is tried again
 * after the gap. One info line per round that sends: counts and failure
 * reasons, never a token or a name.
 *
 * Off (nothing armed, checked again at every step) when WIDGET_PUSH is
 * false / off / 0 / no / disabled, without APNs credentials, and once a
 * graceful shutdown has begun. The hook never throws, emits or awaits; the
 * timer never keeps the process alive.
 */

'use strict';

const pacing = require('../game/pacing');
const widgetList = require('../game/widgetList');
const { safeTimeout } = require('../utils/safeTimer');
const { createModuleLogger } = require('../utils/logger');
const config = require('./config');
const { removeToken } = require('./devices');
const newGamePush = require('./newGamePush');
const widgetDevices = require('./widgetDevices');

const logger = createModuleLogger('push');

/** What a widget nudge says (apns.js payload / headers). */
const NUDGE = Object.freeze({ kind: 'widgets' });

/** Rounds that only try failed sends again, in a row (with the gap: about ten minutes). */
const MAX_RETRIES = 5;

/** The signature of the last round sent (null: unknown, after a boot or a failed round) */
let lastSignature = null;
/** Tokens of widgets that may show something else than lastSignature */
const behind = new Set();
/** Retries in a row (a round for every widget starts over) */
let retries = 0;
/** When the last round started (ms) */
let lastRoundAt = -Infinity;
let timer = null;

/** The APNs sender, or null while nothing may be sent. */
function sender() {
    if (!config.widgetEnabled() || newGamePush.shuttingDown()) return null;
    return newGamePush.senders().apns;
}

/** One info line at boot: is the nudge on, and can it be sent (never a key). */
function logStatus(log = logger) {
    const a = config.apns();
    log.info('Widget updates', { sending: config.widgetEnabled(), apns: a.config ? 'configured' : `off: ${a.problem}; widgets refresh on their own schedule` });
}

function arm() {
    if (timer) return;
    const wait = Math.max(pacing().WIDGET_PUSH_COALESCE_MS, lastRoundAt + pacing().WIDGET_PUSH_GAP_MS - Date.now());
    timer = safeTimeout(() => {
        timer = null;
        return round();
    }, wait, 'widgetPush');
    timer.unref?.();
}

/** emitLobbiesUpdated's hook. Never throws. @returns {boolean} a round is armed */
function listsChanged() {
    try {
        // (a pending round compares for itself when it fires)
        if (timer) return true;
        if (!sender() || widgetList.signature() === lastSignature) return false;
        arm();
        return true;
    } catch (error) {
        logger.warn('Widget update not armed', { error: error.message });
        return false;
    }
}

/**
 * routes/widget.js: the widget with this push `token` is being answered with
 * the lists as they are now. Never throws. Lists that differ from the last
 * ones sent always have a round pending, which empties `behind`, so without
 * one there is nothing to remember.
 */
function listsRead(token) {
    try {
        if (!timer) return;
        if (widgetList.signature() === lastSignature) behind.delete(token);
        else behind.add(token);
    } catch (error) {
        logger.warn('Widget read not noted', { error: error.message });
    }
}

/** This process got its first client: whatever was sent before, the widgets read the lists again. Never throws. */
function firstClient() {
    lastSignature = null;
    listsChanged();
}

/** A failure that may pass: no answer, too many requests, APNs' own trouble. */
const mayPass = (r) => !r.ok && !r.remove && (r.status === 0 || r.status === 429 || r.status >= 500);

/**
 * Send one round now: to every widget if the lists differ from the last ones
 * sent, else to the ones that are behind.
 * @returns {Promise<{skipped?: string, devices?: number, sent?: number, failed?: number, removed?: number}>}
 */
async function round() {
    const apns = sender();
    if (!apns) return { skipped: 'off' };
    const signature = widgetList.signature();
    const only = signature === lastSignature ? new Set(behind) : null;
    if (only?.size === 0) return { skipped: 'unchanged' };
    // Taken before the first await: a change from here on is the next round's
    lastSignature = signature;
    behind.clear();
    if (!only) retries = 0;
    lastRoundAt = Date.now();
    const coll = widgetDevices.collection();
    let rows;
    try {
        if (!coll) throw new Error('no database');
        rows = (await widgetDevices.all(coll)).filter((r) => typeof r.token === 'string' && r.token && (!only || only.has(r.token)));
    } catch (error) {
        logger.warn('Widget update not sent: devices not read', { error: error.message });
        lastSignature = null;
        arm();
        return { skipped: 'noDb' };
    }
    if (!rows.length) return { skipped: 'nobody' };
    if (newGamePush.shuttingDown()) return { skipped: 'off' };

    const results = await newGamePush.mapLimit(rows, newGamePush.SEND_CONCURRENCY, async (row) => {
        const res = await apns.send(row, NUDGE);
        if (res.remove) {
            try {
                await removeToken(coll, row.token);
            } catch (error) {
                logger.warn('Dead widget device not removed', { platform: row.platform, error: error.message });
            }
        }
        return { platform: row.platform, token: row.token, ...res };
    });
    const again = results.filter(mayPass);
    if (!again.length) retries = 0;
    else if (retries < MAX_RETRIES) {
        retries++;
        for (const r of again) behind.add(r.token);
        arm();
    }
    const failures = results.filter((r) => !r.ok);
    const out = { devices: results.length, sent: results.length - failures.length, failed: failures.length, removed: results.filter((r) => r.remove).length };
    const reasons = [...new Set(failures.map((r) => `${r.platform} ${r.status} ${r.reason || ''}`.trim()))];
    logger.info('Widget update sent', { ...out, ...(reasons.length && { reasons }) });
    return out;
}

/** Test-only: a clean slate (as after a boot). */
function _resetForTests() {
    clearTimeout(timer);
    timer = null;
    lastSignature = null;
    lastRoundAt = -Infinity;
    behind.clear();
    retries = 0;
}

module.exports = { listsChanged, listsRead, firstClient, logStatus, NUDGE, MAX_RETRIES, _round: round, _isArmed: () => timer !== null, _resetForTests };
