/**
 * Players' skill ratings from their graded games (grade.js).
 *
 * A game's grade is how much a seat's own moves changed its team's chance
 * to win against Mary's; the average over a player's games, put on the
 * chess scale, is the rating: Mary is 1500 by definition, and a player whose
 * moves cost 5 chances in 100 a game is 1465. Who the partner was, what was
 * dealt and who won have no part in it.
 *
 * A game counts for the share of the seat's moves the player made alone, so
 * half a game played by a lazy bot or through /help is half a game. No
 * rating before RATED_GAMES of them (owner). Pure.
 */

'use strict';

const { DELETED_NAME } = require('../../admin/nameHold');

const MARY_RATING = 1500;
const RATED_GAMES = 30;
/** How much one game's grade varies around a player's average, before and besides what their own games show. */
const GAME_SPREAD = 0.13;
const SPREAD_GAMES = 10;

const toRating = (change) => {
    const chance = 0.5 + Math.max(-0.45, Math.min(0.45, change));
    return MARY_RATING + 400 * Math.log10(chance / (1 - chance));
};

/** The name at a seat of a record. */
function nameAt(rec, position) {
    const byPos = rec.statsDeltas?.names?.[position];
    if (typeof byPos === 'string') return byPos;
    const list = position % 2 ? rec.team1Players : rec.team2Players;
    return Array.isArray(list) && list.length === 2 ? list[position > 2 ? 1 : 0] : null;
}

/**
 * @param {Object[]} records - gameRecords documents with a `rating`
 *   (RATING_PROJECTION)
 * @returns {Map<string, {games: number, rating?: number, error?: number}>}
 *   `games` whole games counted so far; `rating` and `error` (it is 95%
 *   sure to be within that much) from RATED_GAMES on
 */
function ratePlayers(records) {
    const grades = new Map();
    for (const rec of records) {
        for (const [p, seat] of Object.entries(rec.rating?.seats || {})) {
            const name = nameAt(rec, Number(p));
            if (!name || name === DELETED_NAME || !(seat.t > 0) || !Number.isFinite(seat.w)) continue;
            if (!grades.has(name)) grades.set(name, []);
            grades.get(name).push({ change: seat.w, share: seat.n / seat.t });
        }
    }
    const out = new Map();
    for (const [name, list] of grades) {
        // (+1e-9: thirty whole games add up to thirty)
        const counted = list.reduce((sum, g) => sum + g.share, 0) + 1e-9;
        const games = Math.floor(counted);
        if (games < RATED_GAMES) { out.set(name, { games }); continue; }
        const average = list.reduce((sum, g) => sum + g.change, 0) / counted;
        const around = list.reduce((sum, g) => sum + (g.change - average * g.share) ** 2, 0);
        const spread = Math.sqrt((SPREAD_GAMES * GAME_SPREAD ** 2 + around) / (SPREAD_GAMES + counted));
        const off = (1.96 * spread) / Math.sqrt(counted);
        out.set(name, {
            games,
            rating: Math.round(toRating(average)),
            error: Math.round((toRating(average + off) - toRating(average - off)) / 2),
        });
    }
    return out;
}

const RATING_PROJECTION = Object.freeze({ _id: 0, rating: 1, 'statsDeltas.names': 1, team1Players: 1, team2Players: 1 });

module.exports = { MARY_RATING, RATED_GAMES, RATING_PROJECTION, ratePlayers };
