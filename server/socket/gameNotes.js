/**
 * Game notes (owner 2026-12-06; the web only for now): the players of a
 * finished game write short notes on its results screen, each sees the
 * others' as they are added, and Game History shows them under the game's
 * scorecard.
 *
 * Only a game kept in Game History has notes (a `gameRecords` document
 * with `plays`: a base game that started with four people), since that is
 * the only place they are read back. They live on that record, by seat
 * position and never by name (as `plays`: a rename, merge or deletion
 * rewrites nothing; the names come from the record when it is read):
 *
 *   gameRecords.notes: [{p: 1..4, t: text, at: Date}]   (absent until the first)
 *
 *   s2c gameNotes {gameId, notes}       private, unsequenced, cap `gameNotes`
 *     the game's notes so far, oldest first: sent once the record is
 *     written (an empty list: "this game takes notes", so the results
 *     screen shows the field) and again after every note, to each player
 *     of the game who is online with the cap
 *   c2s addGameNote {gameId, text}  ->  addGameNoteResponse {success, gameId}
 *     a player of the game adds one, for NOTE_WINDOW_MS after the game
 *
 * Text is profanity-filtered like chat, and a note whose author the
 * receiver blocked is left out of what that socket is sent (live and in
 * getGameDetail), as a snapshot leaves out their chat.
 */

const { getGameRecordsCollection } = require('../database');
const gameManager = require('../game/GameManager');
const { authLogger } = require('../utils/logger');
const { filterProfanity } = require('../utils/profanityFilter');
const { hasCap } = require('./clientInfo');
const { playedBy, seatNames, timeOf } = require('./historyHandlers');

const NOTES_CAP = 'gameNotes';
const MAX_NOTE_LENGTH = 200;
const MAX_NOTES = 40;
// Notes are written from the results screen; a day covers one left open
const NOTE_WINDOW_MS = 24 * 60 * 60 * 1000;

const NOTE_PROJECTION = Object.freeze({
    _id: 0, gameId: 1, completedAt: 1, team1Players: 1, team2Players: 1, 'statsDeltas.names': 1, notes: 1,
});

let liveIo = null;
/** The io the end-of-game announcement goes out on (gameHandlers.finishGame). */
function setIo(io) {
    if (io) liveIo = io;
}

const storedNotes = (rec) => (Array.isArray(rec?.notes) ? rec.notes : [])
    .filter((n) => n && Number.isInteger(n.p) && n.p >= 1 && n.p <= 4 && typeof n.t === 'string' && n.t !== '');

/**
 * A record's notes as one socket is sent them: oldest first, without the
 * notes of the authors that socket blocked.
 * @param {Object} rec - a gameRecords document (names + notes)
 * @param {Set<string>} [blocked] - socket.data.blockedUsers
 * @returns {Array<{position: number, text: string, at: number}>}
 */
function notesWire(rec, blocked = null) {
    const names = seatNames(rec);
    return storedNotes(rec)
        .filter((n) => !(blocked && blocked.has(names[n.p - 1])))
        .map((n) => ({ position: n.p, text: n.t, at: timeOf(n.at) }));
}

/** The live socket of `username`, if its client shows notes. */
function noteSocket(io, username) {
    if (!username) return null;
    const user = gameManager.currentUsers.find((u) => u.username === username);
    const socket = user && io?.sockets?.sockets?.get(user.socketId);
    return socket && hasCap(socket, NOTES_CAP) ? socket : null;
}

/** Send the record's notes to every player of it who is online with the cap. */
function broadcast(io, rec) {
    if (!io || !rec?.gameId) return;
    for (const username of new Set(seatNames(rec))) {
        try {
            const socket = noteSocket(io, username);
            if (socket) socket.emit('gameNotes', { gameId: rec.gameId, notes: notesWire(rec, socket.data?.blockedUsers) });
        } catch (error) {
            authLogger.warn('Could not send gameNotes', { gameId: rec.gameId, error: error.message });
        }
    }
}

/**
 * The game's record was just written (profileHandlers.writeGameStats): a
 * game kept in Game History tells its players that it takes notes.
 */
function announce(record) {
    if (!record || !record.plays) return;
    broadcast(liveIo, record);
}

async function addGameNote(socket, io, data) {
    const gameId = typeof data?.gameId === 'string' ? data.gameId : '';
    const fail = (message) => socket.emit('addGameNoteResponse', { success: false, gameId, message });
    const user = gameManager.getUserBySocketId(socket.id);
    if (!user) return fail('User not found');
    const text = typeof data?.text === 'string' ? data.text.trim() : '';
    if (text === '' || text.length > MAX_NOTE_LENGTH) return fail('Write a note first');
    try {
        const records = getGameRecordsCollection();
        // A player of a game kept in Game History; anyone else, and a game
        // without one, is 'Game not found' (as getGameDetail)
        const rec = await records.findOne({ gameId, ...playedBy(user.username) }, { projection: NOTE_PROJECTION });
        const position = rec ? seatNames(rec).indexOf(user.username) + 1 : 0;
        if (!rec || position === 0) return fail('Game not found');
        if (Date.now() - timeOf(rec.completedAt) > NOTE_WINDOW_MS) return fail('Notes are closed for this game');
        const before = storedNotes(rec);
        if (before.length >= MAX_NOTES) return fail('This game has all the notes it can hold');
        const note = { p: position, t: filterProfanity(text), at: new Date() };
        await records.updateOne({ gameId }, { $push: { notes: note } });
        socket.emit('addGameNoteResponse', { success: true, gameId });
        broadcast(io, { ...rec, notes: [...before, note] });
    } catch (error) {
        authLogger.error('Error adding a game note', { gameId, error: error.message });
        fail('Database error');
    }
}

module.exports = { NOTES_CAP, MAX_NOTE_LENGTH, MAX_NOTES, NOTE_WINDOW_MS, setIo, notesWire, announce, addGameNote };
