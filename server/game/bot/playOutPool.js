/**
 * The bots' play-outs (playOut.js) in a small worker_threads pool, so the
 * tens of milliseconds a 12- or 13-card decision takes never hold up the
 * other games on the event loop. BotController starts a job as the bot's
 * turn opens and reads the answer when its think time is over.
 *
 * - Pool size: BAB_PLAY_OUT_WORKERS (default 2; 0 turns the play-outs off).
 *   Workers start with the first bot seated (warm: a cold start can outlast
 *   a bot's think time), stay up, are unref'd while idle, and a job goes to
 *   the least-busy one.
 * - Nothing here fails a play: a full queue (MAX_PENDING), a worker that
 *   dies, cannot start or throws, and a job past JOB_MS all answer `false`,
 *   which selectOptimalCard takes as "play the rule card".
 * - A job past JOB_MS is for a turn already played: the worker skips it when
 *   it gets there. A worker that answered nothing in that time is replaced.
 * - DEATHS_IN_A_ROW workers lost with no answer between them (one that
 *   cannot load, say): no play-outs for COOL_DOWN_MS, then it tries again.
 * - Off under Jest unless BAB_PLAY_OUT_POOL=1: suites on fake timers would
 *   never see a worker answer, so server games there play the rule card on
 *   those tricks (as /help suggests). bot/__tests__/playOut*.test.js turn it on.
 */

'use strict';

const path = require('path');
const { safeTimeout } = require('../../utils/safeTimer');

const WORKER_FILE = path.join(__dirname, 'playOutWorker.js');
/** Jobs in the pool at once; about 2 s of work for two workers. */
const MAX_PENDING = 40;
/** Longest a job is worth: past any think time plus BotController's wait. */
const JOB_MS = 2000;
const DEATHS_IN_A_ROW = 3;
const COOL_DOWN_MS = 5 * 60 * 1000;

let workerFile = WORKER_FILE;
let workers = [];
let nextId = 1;
let pending = 0;
let deaths = 0;
let offUntil = 0;
/** Plays left to the rule card since startup, by reason. */
const failures = { busy: 0, died: 0, threw: 0, expired: 0, late: 0, stale: 0 };

function poolSize() {
    const n = parseInt(process.env.BAB_PLAY_OUT_WORKERS, 10);
    return Number.isInteger(n) && n >= 0 ? n : 2;
}

/** Do the server's bots use the play-outs at all? */
function enabled() {
    if (process.env.JEST_WORKER_ID && process.env.BAB_PLAY_OUT_POOL !== '1') return false;
    return poolSize() > 0 && Date.now() >= offUntil;
}

/** Loaded on the first warning only, as in BotStrategy.noteSearchError. */
function warn(message, meta) {
    require('../../utils/logger').gameLogger.warn(message, meta);
}

/** Count plays left to the rule card; the first and every 100th of a kind is logged. */
function note(kind, meta = {}) {
    if (failures[kind]++ % 100 === 0) warn('Bot play-out not used; played the rule card', { kind, ...meta, failures: { ...failures } });
}

function settle(entry, id, values) {
    const job = entry.jobs.get(id);
    if (!job) return;
    entry.jobs.delete(id);
    pending--;
    clearTimeout(job.timer);
    if (entry.jobs.size === 0) entry.worker.unref();
    job.done(values);
}

/** A worker was lost, or never started. */
function countDeath(reason) {
    if (++deaths < DEATHS_IN_A_ROW) return;
    deaths = 0;
    offUntil = Date.now() + COOL_DOWN_MS;
    require('../../utils/logger').gameLogger.error('Bot play-out workers keep dying; bots play the rule card for now', { reason, offMs: COOL_DOWN_MS });
}

/** The job took JOB_MS: give it up, and the worker too when it has gone quiet. */
function expire(entry, id, startedAt) {
    if (!entry.jobs.has(id)) return;
    note('expired');
    settle(entry, id, false);
    if (entry.answeredAt >= startedAt || entry.dead) return;
    entry.worker.terminate();
    drop(entry, 'no answer');
}

function drop(entry, reason) {
    if (entry.dead) return;
    entry.dead = true;
    workers = workers.filter(w => w !== entry);
    for (const id of [...entry.jobs.keys()]) {
        note('died', { reason });
        settle(entry, id, false);
    }
    countDeath(reason);
}

function spawn() {
    const { Worker } = require('worker_threads');
    const worker = new Worker(workerFile);
    const entry = { worker, jobs: new Map(), dead: false, answeredAt: 0 };
    worker.unref();
    worker.on('message', ({ id, values, err }) => {
        entry.answeredAt = Date.now();
        deaths = 0;
        if (err !== undefined) {
            note('threw', { error: err });
            settle(entry, id, false);
        } else {
            settle(entry, id, values);
        }
    });
    worker.on('error', (error) => drop(entry, error.message));
    worker.on('exit', (code) => drop(entry, `exit ${code}`));
    workers.push(entry);
    return entry;
}

/** Start every worker that is not up, ahead of the first job. */
function warm() {
    if (!enabled()) return;
    try {
        while (workers.length < poolSize()) spawn();
    } catch (error) {
        countDeath(error.message);
    }
}

/** The least-busy live worker, spawning one while the pool is not full and every worker is busy. */
function pickWorker() {
    let best = null;
    for (const w of workers) {
        if (!best || w.jobs.size < best.jobs.size) best = w;
    }
    if ((!best || best.jobs.size > 0) && workers.length < poolSize()) {
        try {
            return spawn();
        } catch (error) {
            countDeath(error.message);
        }
    }
    return best;
}

/**
 * Start working out a play.
 * @param {Array} args - BotStrategy.evaluatePlayOut's arguments (plain data)
 * @param {Function} done - (values|null|false), for selectOptimalCard's
 *   `opts.playOut`; called before this returns when there is nothing to
 *   wait for
 */
function start(args, done) {
    if (pending >= MAX_PENDING) {
        note('busy');
        return done(false);
    }
    const entry = pickWorker();
    if (!entry) return done(false);
    const id = nextId++;
    pending++;
    const now = Date.now();
    const timer = safeTimeout(() => expire(entry, id, now), JOB_MS, 'botPlayOut');
    timer.unref?.();
    entry.jobs.set(id, { done, timer });
    entry.worker.ref();
    try {
        entry.worker.postMessage({ id, args, deadline: now + JOB_MS });
    } catch (error) {
        // Not plain data: never let that reach the turn
        note('threw', { error: error.message });
        settle(entry, id, false);
    }
    return undefined;
}

/** Test helper: stop every worker (waiting jobs are abandoned) and reset. */
async function _shutdown() {
    const all = workers;
    workers = [];
    for (const w of all) {
        w.dead = true;
        for (const job of w.jobs.values()) clearTimeout(job.timer);
    }
    await Promise.all(all.map(w => w.worker.terminate()));
    pending = 0;
    deaths = 0;
    offUntil = 0;
    workerFile = WORKER_FILE;
    Object.keys(failures).forEach(k => { failures[k] = 0; });
}

/** Test helper: run `file` in place of the worker, until _shutdown. */
function _setWorkerFile(file) {
    workerFile = file;
}

/** Test helper: the live workers. */
function _workers() {
    return workers.map(w => ({ worker: w.worker, jobs: w.jobs.size }));
}

module.exports = { enabled, warm, start, note, failures, MAX_PENDING, DEATHS_IN_A_ROW, COOL_DOWN_MS, _shutdown, _workers, _setWorkerFile };
