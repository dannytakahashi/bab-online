/**
 * The skill rating's grader (owner 2026-12-19: luck out, skill in). Reads a
 * finished game back from its record (`plays` / `botPlays`) and compares
 * every bid and card a person chose by themselves with the one a Mary bot
 * would have made from the same seat: both are played out on the same
 * SAMPLES deals that fit what the seat could see, Marys in all four seats
 * from there on, and the difference is the change in the team's chance to
 * win the game. A move Mary would have made too is worth 0.
 *
 * Left out: moves a bot or the bid clock made, moves made after /help or
 * with the tutorial on, cards that were the only legal one, and the bids of
 * a deal thrown away (its cards are not kept).
 *
 * Pure, deterministic (seeded by the game and the move) and slow (seconds a
 * game): the server runs it in a worker (ratingQueue.js). Anything here that
 * changes a grade raises RATING_V (version.js).
 */

'use strict';

const { HAND_PROGRESSION } = require('../rules');
const { decodePlays } = require('../playHistory');
const { mulberry32 } = require('../bot/playSearch');
const { startHand, applyMove, sameMove, isForced, maryMove, withHands, playOutFrom, teamOf, TABLE_MARY } = require('./replay');
const { sampleWorlds, DECK } = require('./worlds');
const { RATING_V } = require('./version');

/** Deals each move is played out on. */
const SAMPLES = 96;
/** /help uses a seat may have in a game that did not mark them move by move (before 2026-12-19). */
const UNMARKED_HELP = 3;

/**
 * The spread of what is still to come after each hand, in points: the
 * chance to win from `lead` points ahead is the normal curve at lead /
 * spread. Fitted to games between four Marys (sim/README.md "Skill rating"),
 * but for the last hand (13): its true curve is a step at 0, which makes one
 * close finish outweigh the rest of the game; this soft one steadies a
 * rating in about a third fewer games and keeps its average.
 */
const WIN_SPREAD = Object.freeze({ 12: 104, 10: 100, 8: 96, 6: 92, 4: 92, 2: 88, 1: 80, 3: 76, 5: 72, 7: 64, 9: 56, 11: 40, 13: 20 });

/** The normal distribution's upper-tail approximation (Abramowitz and Stegun 7.1.26). */
function normal(x) {
    const t = 1 / (1 + 0.3275911 * Math.abs(x) / Math.SQRT2);
    const tail = (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t * Math.exp(-x * x / 2) / 2;
    return x >= 0 ? 1 - tail : tail;
}

/** The chance to win the game when `lead` points ahead after the hand of `handSize` cards. */
function winChance(lead, handSize) {
    return normal(lead / WIN_SPREAD[handSize]);
}

const PLACE_IN_DECK = new Map(DECK.map((c, i) => [`${c.suit}${c.rank}`, i]));
const placeOf = (c) => PLACE_IN_DECK.get(`${c.suit}${c.rank}`);

function hash(text) {
    let h = 2166136261;
    for (let i = 0; i < text.length; i++) h = Math.imul(h ^ text.charCodeAt(i), 16777619);
    return h >>> 0;
}

/** What `move` is worth against `mary` for the seat on turn: the change in its team's chance to win. */
function moveValue(s, move, mary, random, samples) {
    const sign = teamOf(s.turn) === 1 ? 1 : -1;
    const lead = s.score[0] - s.score[1];
    const worlds = sampleWorlds(s, samples, random);
    let sum = 0;
    for (const hands of worlds) {
        const there = withHands(s, hands);
        sum += winChance(lead + playOutFrom(there, move), s.handSize) - winChance(lead + playOutFrom(there, mary), s.handSize);
    }
    return worlds.length ? (sign * sum) / worlds.length : 0;
}

/** The hands of a record as {deal, moves: [{move, skip}]}, in play order; null when it cannot be read. */
function readRecord(rec) {
    const plays = rec.plays || rec.botPlays;
    const decoded = decodePlays(plays, { help: true });
    const rows = Array.isArray(rec.scorecard) ? rec.scorecard : [];
    if (!decoded || decoded.length !== HAND_PROGRESSION.length) return null;
    let score = [0, 0];
    const hands = [];
    for (const h of decoded) {
        const row = rows.find((r) => r && r.handNo === h.handNo);
        if (!row || !row.trump || !Array.isArray(row.bids) || h.tricks.length !== row.handSize) return null;
        const dealt = { 1: [], 2: [], 3: [], 4: [] };
        for (const trick of h.tricks) trick.cards.forEach((c, i) => dealt[i + 1].push(c));
        // Mary breaks ties by the order of the hand, which must not be the order it was played in
        for (const hand of Object.values(dealt)) hand.sort((a, b) => placeOf(a) - placeOf(b));
        const moves = [];
        for (let i = 1; i <= 4; i++) {
            const p = ((row.dealer - 1 + i) % 4) + 1;
            moves.push({ move: row.bids[p - 1], skip: [...h.botBids, ...h.timeoutBids, ...h.helpedBids].includes(p) });
        }
        for (const trick of h.tricks) {
            for (let i = 0; i < 4; i++) {
                const p = ((trick.lead - 1 + i) % 4) + 1;
                moves.push({ move: trick.cards[p - 1], skip: trick.auto.includes(p) || trick.helped.includes(p) });
            }
        }
        hands.push({ deal: { handSize: row.handSize, trump: row.trump, dealer: row.dealer, hands: dealt, score }, moves, points: row.points });
        score = row.scores;
    }
    return hands;
}

/** Seats whose help this game did not mark move by move, and that used more than a little. */
function unmarkedHelp(rec) {
    const plays = rec.plays || rec.botPlays;
    if (plays.help === 1) return [];
    const assist = rec.statsDeltas?.assist || {};
    return [1, 2, 3, 4].filter((p) => assist[p] && (assist[p].tutorial || assist[p].help > UNMARKED_HELP));
}

/**
 * Grade one game.
 * @param {Object} rec - a gameRecords document: gameId, plays | botPlays, scorecard, statsDeltas.assist
 * @returns {{v: number, seats: Object}|null} seats {position: {w, n, t}}: `w`
 *   the sum over the seat's own moves (a chance to win, so -0.05 is five
 *   points of a hundred), `n` how many of its `t` moves were its own; a
 *   seat with none is left out. null: the record does not replay
 */
function gradeRecord(rec, { samples = SAMPLES } = {}) {
    const hands = readRecord(rec);
    if (!hands) return null;
    const left = unmarkedHelp(rec);
    const seats = { 1: { w: 0, n: 0, t: 0 }, 2: { w: 0, n: 0, t: 0 }, 3: { w: 0, n: 0, t: 0 }, 4: { w: 0, n: 0, t: 0 } };
    for (const [i, { deal, moves, points }] of hands.entries()) {
        const s = startHand(deal);
        for (const [k, { move, skip }] of moves.entries()) {
            const seat = seats[s.turn];
            seat.t++;
            if (!skip && !left.includes(s.turn)) {
                seat.n++;
                if (!isForced(s)) {
                    const mary = maryMove(s, TABLE_MARY);
                    if (!sameMove(s, move, mary)) seat.w += moveValue(s, move, mary, mulberry32(hash(`${rec.gameId}|${i}|${k}`)), samples);
                }
            }
            applyMove(s, move);
        }
        // The rules of today must score the hand as it was scored
        if (!s.points || s.points[0] !== points[0] || s.points[1] !== points[1]) return null;
    }
    const out = {};
    for (const [p, seat] of Object.entries(seats)) {
        if (seat.n > 0) out[p] = { w: Math.round(seat.w * 1e5) / 1e5, n: seat.n, t: seat.t };
    }
    return { v: RATING_V, seats: out };
}

module.exports = { SAMPLES, WIN_SPREAD, winChance, gradeRecord, readRecord };
