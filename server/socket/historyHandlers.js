/**
 * The hand history viewer's two requests (owner 2026-11-28; the web, and
 * the iOS Account sheet). Both read `gameRecords` documents that carry `plays`
 * (game/playHistory.js: a base game that started with four people, every
 * trick kept) and both answer ONLY a player of that game (owner: "only
 * players who were in it"): the signed-in user's name must be in the
 * record's team lists, which a rename, merge or deletion keeps current.
 *
 *   getGameHistory {before?}  -> gameHistoryResponse {success, games, more}
 *     the asker's games with a history, newest first, HISTORY_PAGE at a
 *     time; `before` (a completedAt in ms, the last row's) pages back
 *   getGameDetail {gameId}    -> gameDetailResponse {success, gameId, game}
 *     one game: its scorecard rows and every hand's tricks (and the
 *     players' notes, gameNotes.js, when it has any; and the asker's own
 *     costliest moves, rating/coach.js, once the game is graded)
 *
 * A game the asker did not play in answers exactly like a game that does
 * not exist ('Game not found'): no id tells a stranger anything. Names are
 * by position (statsDeltas.names, else the team lists); a deleted
 * account's is '[deleted]', as on the Records page.
 */

const { getGameRecordsCollection } = require('../database');
const gameManager = require('../game/GameManager');
const { authLogger } = require('../utils/logger');
const { decodePlays } = require('../game/playHistory');
const { coachWire } = require('../game/rating/coach');

const HISTORY_PAGE = 20;

const LIST_PROJECTION = Object.freeze({
    _id: 0, gameId: 1, completedAt: 1, team1Score: 1, team2Score: 1,
    team1Players: 1, team2Players: 1, 'statsDeltas.names': 1,
});
const DETAIL_PROJECTION = Object.freeze({ ...LIST_PROJECTION, scorecard: 1, plays: 1, notes: 1, 'rating.seats': 1 });

/** The records `username` played in that kept their plays. */
const playedBy = (username) => ({
    plays: { $exists: true },
    $or: [{ team1Players: username }, { team2Players: username }],
});

/** The four seats' names, by position - 1 ('' for a seat the record does not name). */
function seatNames(rec) {
    const byPos = rec?.statsDeltas?.names;
    const t1 = Array.isArray(rec?.team1Players) ? rec.team1Players : [];
    const t2 = Array.isArray(rec?.team2Players) ? rec.team2Players : [];
    const teamName = { 1: t1[0], 2: t2[0], 3: t1[1], 4: t2[1] };
    return [1, 2, 3, 4].map((pos) => {
        const n = byPos && typeof byPos[pos] === 'string' ? byPos[pos] : teamName[pos];
        return typeof n === 'string' ? n : '';
    });
}

const timeOf = (d) => {
    const t = d instanceof Date ? d.getTime() : new Date(d).getTime();
    return Number.isFinite(t) ? t : 0;
};

/** A record as a row of the list (and the head of the detail). */
function summary(rec, username) {
    const names = seatNames(rec);
    const at = names.indexOf(username);
    return {
        gameId: rec.gameId,
        completedAt: timeOf(rec.completedAt),
        names,
        // The asker's seat (1..4), or null when the record's seat names do
        // not show it (the team lists still do: they passed the query)
        position: at === -1 ? null : at + 1,
        scores: [Number(rec.team1Score) || 0, Number(rec.team2Score) || 0],
    };
}

async function getGameHistory(socket, io, data) {
    const user = gameManager.getUserBySocketId(socket.id);
    if (!user) {
        socket.emit('gameHistoryResponse', { success: false, message: 'User not found' });
        return;
    }
    const before = Number.isFinite(data?.before) && data.before > 0 ? data.before : null;
    try {
        const filter = playedBy(user.username);
        if (before !== null) filter.completedAt = { $lt: new Date(before) };
        const found = await getGameRecordsCollection()
            .find(filter, { projection: LIST_PROJECTION })
            .sort({ completedAt: -1 })
            .limit(HISTORY_PAGE + 1)
            .toArray();
        const reply = {
            success: true,
            games: found.slice(0, HISTORY_PAGE).map((rec) => summary(rec, user.username)),
            more: found.length > HISTORY_PAGE,
        };
        if (before !== null) reply.before = before;
        socket.emit('gameHistoryResponse', reply);
    } catch (error) {
        authLogger.error('Error reading game history', { error: error.message });
        const reply = { success: false, message: 'Database error' };
        if (before !== null) reply.before = before;
        socket.emit('gameHistoryResponse', reply);
    }
}

async function getGameDetail(socket, io, data) {
    const gameId = typeof data?.gameId === 'string' ? data.gameId : '';
    const fail = (message) => socket.emit('gameDetailResponse', { success: false, gameId, message });
    const user = gameManager.getUserBySocketId(socket.id);
    if (!user) return fail('User not found');
    try {
        const rec = await getGameRecordsCollection()
            .findOne({ gameId, ...playedBy(user.username) }, { projection: DETAIL_PROJECTION });
        const hands = rec ? decodePlays(rec.plays) : null;
        const rows = Array.isArray(rec?.scorecard) ? rec.scorecard : [];
        // Every hand needs its scorecard row (trump, dealer, bids, points)
        if (!hands || hands.length === 0 || hands.some((h) => !rows.some((r) => r && r.handNo === h.handNo))) return fail('Game not found');
        const detail = {
            ...summary(rec, user.username),
            scorecard: hands.map((h) => rows.find((r) => r.handNo === h.handNo)),
            hands,
        };
        // The players' notes (gameNotes.js; owner 2026-12-06), only when
        // there are any: a game without them answers as it always did.
        // Required here: gameNotes requires this module
        const notes = require('./gameNotes').notesWire(rec, socket.data?.blockedUsers);
        if (notes.length > 0) detail.notes = notes;
        // The asker's own seat only, never another player's
        const coach = detail.position === null ? null : coachWire(rec, detail.position);
        if (coach) detail.coach = coach;
        socket.emit('gameDetailResponse', { success: true, gameId, game: detail });
    } catch (error) {
        authLogger.error('Error reading a game\'s history', { gameId, error: error.message });
        fail('Database error');
    }
}

module.exports = { getGameHistory, getGameDetail, HISTORY_PAGE, seatNames, playedBy, timeOf };
