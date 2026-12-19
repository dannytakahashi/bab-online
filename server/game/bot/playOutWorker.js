/**
 * worker_threads side of playOutPool.js: the slow half of a big-hand play
 * (BotStrategy.evaluatePlayOut) off the event loop. Pure: plain data in,
 * plain numbers out, no game, socket, database or log.
 * Message in: { id, args } (evaluatePlayOut's arguments).
 * Message out: { id, values } or { id, err } (the error message).
 */

const { parentPort } = require('worker_threads');
const { evaluatePlayOut } = require('./BotStrategy');

parentPort.on('message', ({ id, args }) => {
    try {
        parentPort.postMessage({ id, values: evaluatePlayOut(...args) });
    } catch (error) {
        parentPort.postMessage({ id, err: error && error.message ? error.message : String(error) });
    }
});
