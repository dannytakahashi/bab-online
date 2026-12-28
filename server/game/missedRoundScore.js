/**
 * The score of a tournament round somebody has no table score for
 * (TournamentState.scoreMissedRound):
 *
 *   - a round that began before they arrived (owner 2026-12-27): `drawScore`,
 *     one of the round's team scores at random once the best and the worst
 *     fifth are left out, so arriving late neither helps nor hurts much.
 *   - a round they sat out as a member (dropped, or not ready): `lowestScore`,
 *     so sitting out never beats playing (owner 2026-11-15).
 *
 * A draw goes by the teams that played: partners share one score, so counting
 * players would leave the best score in when one of its two copies is cut.
 */

'use strict';

const crypto = require('crypto');
const Deck = require('./Deck');

/** The share of the team scores left out at each end. */
const TRIM = 0.2;

/** n -> 0..n-1: the seeded Math.random in a test run (Deck.isSeeded), else crypto. */
function defaultRandomInt(n) {
    return Deck.isSeeded() ? Math.floor(Math.random() * n) : crypto.randomInt(n);
}

/**
 * [username, detail] of everybody with a table score in a round. Not a score
 * given for a missed round, nor that of somebody who left a table that was
 * then played out: it is theirs alone (tournamentScoring).
 */
function tableScores(scoreboard, roundNumber) {
    return Object.entries(scoreboard)
        .map(([username, entry]) => [username, entry.roundDetails.find((d) => d.roundNumber === roundNumber)])
        .filter(([, d]) => d && !d.missed && !(d.left && !d.aborted));
}

/**
 * Each team's score in a round, lowest first.
 * @param {Object} scoreboard - username -> {roundDetails}
 * @param {number} roundNumber
 * @returns {number[]}
 */
function teamScores(scoreboard, roundNumber) {
    const teams = new Map();
    for (const [username, d] of tableScores(scoreboard, roundNumber)) {
        const team = d.gameId && d.position ? `${d.gameId}:${d.position % 2}` : `player:${username}`;
        // Partners differ only at an aborted table one of them left (at most
        // 0 for the leaver): the team's score is the one who stayed
        if (!teams.has(team) || !d.left) teams.set(team, d.teamScore);
    }
    return [...teams.values()].sort((a, b) => a - b);
}

/**
 * The scores a draw picks from: at least one team is left out at each end,
 * except with one or two teams, where nothing would be left.
 * @param {number[]} sorted
 * @returns {number[]}
 */
function middle(sorted) {
    if (sorted.length < 3) return sorted;
    const cut = Math.max(1, Math.round(sorted.length * TRIM));
    return sorted.slice(cut, sorted.length - cut);
}

/** A late arrival's score: 0 when nobody has one. */
function drawScore(scoreboard, roundNumber, randomInt = defaultRandomInt) {
    const pool = middle(teamScores(scoreboard, roundNumber));
    return pool.length > 0 ? pool[randomInt(pool.length)] : 0;
}

/** The score for sitting a round out: 0 when nobody has one. */
function lowestScore(scoreboard, roundNumber) {
    const scores = tableScores(scoreboard, roundNumber).map(([, d]) => d.teamScore);
    return scores.length > 0 ? Math.min(...scores) : 0;
}

module.exports = { TRIM, teamScores, middle, drawScore, lowestScore };
