/**
 * The coach in Game History (owner 2026-12-19): a player's costliest moves
 * of one finished game and what the Mary bot does there, read from the
 * game's grade (grade.js `costliest`). Private: only the seat's own player
 * ever gets it. Pure.
 */

'use strict';

/**
 * gameDetailResponse.game.coach for the seat at `position`.
 * @returns {Object[]|null} the costliest first: {handNo, cost, bid} (the bid
 *   Mary makes) or {handNo, cost, trick, card} (the card she plays to that
 *   trick, from 1); `cost` in wins out of 100. Empty: nothing cost much.
 *   null: no grade, an older one, or no move of the player's own
 */
function coachWire(rec, position) {
    const moves = rec?.rating?.seats?.[position]?.m;
    if (!Array.isArray(moves)) return null;
    return moves.map(({ h, t, m, c }) => {
        const head = { handNo: h, cost: Math.round(c * 100) };
        return t === 0 ? { ...head, bid: m } : { ...head, trick: t, card: { suit: m.suit, rank: m.rank } };
    });
}

module.exports = { coachWire };
