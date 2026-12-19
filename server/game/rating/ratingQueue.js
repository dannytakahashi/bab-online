/**
 * Grades finished games for the skill rating (grade.js), one at a time in a
 * worker, and stores each grade on its record as `rating {v, seats}`.
 *
 * There is no queue to lose: the work is every record that holds its cards
 * (`plays` / `botPlays`) and no grade of this RATING_V. `poke()` looks for
 * some when the database is ready (server/index.js) and after each recorded
 * game (profileHandlers), newest first; a deploy in the middle just leaves
 * the game for the next look. Two processes grading one game store the same
 * grade. A record that does not replay gets a grade with no seats, so it is
 * not tried again; one whose worker died or ran past JOB_MS is left until
 * the next start.
 *
 * The worker lives only while there is work. BAB_RATING=off stops all of it
 * (ratings already stored still show); off under Jest unless BAB_RATING=on.
 */

'use strict';

const path = require('path');
const { safeTimeout } = require('../../utils/safeTimer');
const { gameLogger } = require('../../utils/logger');
const { RATING_V } = require('./version');

const WORKER_FILE = path.join(__dirname, 'gradeWorker.js');
/** Far past any game (about a minute on the production server). */
const JOB_MS = 10 * 60 * 1000;
const GRADE_PROJECTION = Object.freeze({ gameId: 1, plays: 1, botPlays: 1, scorecard: 1, 'statsDeltas.assist': 1 });
const UNGRADED = Object.freeze({
    $or: [{ plays: { $exists: true } }, { botPlays: { $exists: true } }],
    'rating.v': { $ne: RATING_V },
});

let workerFile = WORKER_FILE;
let running = null;
let again = false;
/** gameIds this process gave up on. */
const failed = new Set();

function enabled() {
    const set = (process.env.BAB_RATING || '').trim().toLowerCase();
    return set === 'on' || (set !== 'off' && !process.env.JEST_WORKER_ID);
}

/** One game through `worker`: its grade, or a rejection. */
function grade(worker, rec) {
    return new Promise((resolve, reject) => {
        const { _id, ...plain } = rec;
        const done = (settle, value) => {
            clearTimeout(timer);
            worker.removeAllListeners('message');
            worker.removeAllListeners('error');
            worker.removeAllListeners('exit');
            // A late 'error' of a worker being thrown away is nobody's crash
            worker.on('error', () => {});
            settle(value);
        };
        const timer = safeTimeout(() => done(reject, new Error('took too long')), JOB_MS, 'ratingGrade');
        timer.unref?.();
        worker.on('message', ({ rating, err }) => (err === undefined ? done(resolve, rating) : done(reject, new Error(err))));
        worker.on('error', (error) => done(reject, error));
        worker.on('exit', (code) => done(reject, new Error(`worker exit ${code}`)));
        worker.postMessage(plain);
    });
}

async function run() {
    const { Worker } = require('worker_threads');
    const { getGameRecordsCollection } = require('../../database');
    const records = getGameRecordsCollection();
    if (!records) return;
    let worker = null;
    const out = { graded: 0, unreadable: 0, failed: 0 };
    try {
        do {
            again = false;
            const waiting = await records.find(UNGRADED, { projection: { gameId: 1 } }).sort({ completedAt: -1 }).toArray();
            for (const { _id, gameId } of waiting) {
                if (failed.has(gameId)) continue;
                const rec = await records.findOne({ _id }, { projection: GRADE_PROJECTION });
                if (!rec) continue;
                if (!worker) {
                    worker = new Worker(workerFile);
                    worker.unref();
                }
                let rating;
                try {
                    rating = await grade(worker, rec);
                } catch (error) {
                    failed.add(gameId);
                    out.failed++;
                    gameLogger.warn('Could not grade a game for the skill rating', { gameId, error: error.message });
                    await worker.terminate();
                    worker = null;
                    continue;
                }
                if (!rating) out.unreadable++;
                else out.graded++;
                await records.updateOne({ _id }, { $set: { rating: rating || { v: RATING_V, seats: {} } } });
                require('../../socket/profileHandlers').invalidateLeaderboard();
            }
        } while (again);
    } finally {
        if (worker) await worker.terminate();
        if (out.graded + out.unreadable + out.failed > 0) gameLogger.info('Skill rating: games graded', out);
    }
}

/** Grade whatever is waiting, in the background. Never throws. */
function poke() {
    if (!enabled()) return;
    again = true;
    if (running) return;
    again = false;
    running = run()
        .catch((error) => gameLogger.warn('Skill rating: grading stopped', { error: error.message }))
        .finally(() => {
            running = null;
            // Recorded while the last run was closing
            if (again) poke();
        });
}

/** Test helpers: the run under way, and another worker file. */
const _idle = async () => { while (running) await running; };
const _setWorkerFile = (file = WORKER_FILE) => { workerFile = file; failed.clear(); };

module.exports = { poke, enabled, _idle, _setWorkerFile };
