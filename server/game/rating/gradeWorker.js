/**
 * worker_threads side of ratingQueue.js: grades one game (seconds of work)
 * off the event loop. Plain data in and out; no database, socket or log.
 * Message in: a gameRecords document (grade.gradeRecord's fields).
 * Message out: {rating} (null: the record does not replay) or {err}.
 */

const { parentPort } = require('worker_threads');
const { gradeRecord } = require('./grade');

parentPort.on('message', (rec) => {
    try {
        parentPort.postMessage({ rating: gradeRecord(rec) });
    } catch (error) {
        parentPort.postMessage({ err: error && error.message ? error.message : String(error) });
    }
});
