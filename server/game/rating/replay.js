/**
 * One hand as plain data, stepped a bid or a card at a time by the game's
 * own rules (rules.js), for grading a finished game (grade.js). The seat on
 * turn can be asked what a Mary bot would do there, seeing only what that
 * seat saw. No GameState, socket, clock or Math.random.
 *
 * deal: {handSize, trump, dealer, hands: {1..4: cards}, score: [team1, team2]}
 */

'use strict';

const rules = require('../rules');
const cardMemory = require('../bot/cardMemory');
const { calculateOptimalBid, selectOptimalCard } = require('../bot/BotStrategy');

const POSITIONS = [1, 2, 3, 4];
const emptyTable = () => [undefined, undefined, undefined, undefined];
const teamOf = (position) => (position % 2 === 1 ? 1 : 2);
const sameCard = (a, b) => a.suit === b.suit && a.rank === b.rank;

/** Each team's rainbow hands ([team1, team2]) when these are dealt. */
function rainbowsIn(hands, handSize, trump) {
    return [1, 2].map((team) => (handSize === 4
        ? POSITIONS.filter((p) => teamOf(p) === team && rules.isRainbow(hands[p], trump)).length : 0));
}

function startHand({ handSize, trump, dealer, hands, score }) {
    const firstBidder = (dealer % 4) + 1;
    return {
        handSize, trump, score, firstBidder, rainbows: rainbowsIn(hands, handSize, trump),
        hands: { ...hands },
        stage: 'bid', turn: firstBidder, bids: emptyTable(), bidCount: 0,
        table: emptyTable(), tableCount: 0, lead: null, leadCard: null, trumpBroken: false,
        teamBids: null, mult: null, tricks: { team1: 0, team2: 0 },
        memory: cardMemory.resetCardMemory(),
        points: null, // [team1, team2] once the hand is over
    };
}

function copyHand(s) {
    return {
        ...s,
        hands: { 1: s.hands[1].slice(), 2: s.hands[2].slice(), 3: s.hands[3].slice(), 4: s.hands[4].slice() },
        bids: s.bids.slice(), table: s.table.slice(), tricks: { ...s.tricks },
        memory: structuredClone(s.memory),
    };
}

function applyBid(s, bid) {
    s.bids[s.turn - 1] = bid;
    if (++s.bidCount < 4) { s.turn = (s.turn % 4) + 1; return; }
    const value = (i) => rules.BID_RANKS[s.bids[i]] || 0;
    s.teamBids = { team1: Math.min(s.handSize, value(0) + value(2)), team2: Math.min(s.handSize, value(1) + value(3)) };
    s.mult = [rules.calculateMultiplier(s.bids[0], s.bids[2]), rules.calculateMultiplier(s.bids[1], s.bids[3])];
    if (!s.teamBids.team1 && !s.teamBids.team2) { s.points = [0, 0]; return; } // dealt again
    s.stage = 'play';
    s.turn = s.lead = rules.findHighestBidder(s.firstBidder, s.bids) + 1;
}

function applyCard(s, card) {
    const p = s.turn;
    s.hands[p] = s.hands[p].filter((c) => !sameCard(c, card));
    if (s.tableCount === 0) s.leadCard = card;
    s.table[p - 1] = card;
    s.tableCount++;
    if (card.suit === s.trump.suit || card.suit === 'joker') s.trumpBroken = true;
    cardMemory.recordCardPlayed(s.memory, card, p, s.trump, s.lead);
    if (s.tableCount < 4) { s.turn = (p % 4) + 1; return; }
    const winner = rules.determineWinner(s.table, s.lead, s.trump);
    s.tricks[winner % 2 ? 'team1' : 'team2']++;
    cardMemory.advanceTrick(s.memory);
    s.lead = s.turn = winner;
    s.leadCard = null;
    s.tableCount = 0;
    s.table = emptyTable();
    if (s.hands[winner].length > 0) return;
    s.points = [
        rules.calculateScore(s.teamBids.team1, s.tricks.team1, s.mult[0], s.rainbows[0]),
        rules.calculateScore(s.teamBids.team2, s.tricks.team2, s.mult[1], s.rainbows[1]),
    ];
}

const applyMove = (s, move) => (s.stage === 'bid' ? applyBid(s, move) : applyCard(s, move));
const sameMove = (s, a, b) => (s.stage === 'bid' ? String(a) === String(b) : sameCard(a, b));

const trickFor = (s) => ({
    leadCard: s.leadCard, isLeading: s.tableCount === 0, trump: s.trump,
    trumpBroken: s.trumpBroken, position: s.turn, leadPosition: s.lead,
});

/** Does the seat on turn have one legal card only? (A bid is always a choice.) */
function isForced(s) {
    if (s.stage === 'bid') return false;
    const hand = s.hands[s.turn];
    const trick = trickFor(s);
    return hand.filter((c) => rules.isLegalPlay(c, hand, trick)).length < 2;
}

/** The bid Mary makes from `hand` at `position`, after `bids`. */
function maryBid(s, position, hand, bids, memory) {
    const own = teamOf(position) - 1;
    const bid = String(calculateOptimalBid(hand.slice(), s.trump, position, bids.slice(), s.handSize, memory,
        { teamScore: s.score[own], oppScore: s.score[1 - own], currentHandSize: s.handSize }, 'mary', [])).toUpperCase();
    return rules.isValidBid(bid, bids, s.handSize) ? bid : rules.safeBid(bids);
}

/**
 * What Mary does for the seat on turn.
 * @param {Object} [opts] - selectOptimalCard's: {playOut: true} is the Mary
 *   of the server's tables, RULES_ONLY the quick one of the play-outs
 */
function maryMove(s, opts) {
    const p = s.turn;
    const memory = cardMemory.getMemorySnapshot(s.memory);
    if (s.stage === 'bid') return maryBid(s, p, s.hands[p], s.bids, memory);
    const leading = s.tableCount === 0;
    const card = selectOptimalCard(s.hands[p].slice(), s.table.slice(), leading ? null : s.leadCard, leading ? null : s.lead,
        s.trump, s.trumpBroken, p, memory, s.handSize,
        { playerBids: s.bids, bids: s.teamBids, tricks: { ...s.tricks }, team1Mult: s.mult[0], team2Mult: s.mult[1] }, 'mary', opts);
    const own = card && s.hands[p].find((c) => sameCard(c, card));
    return own && rules.isLegalPlay(own, s.hands[p], trickFor(s)) ? own : rules.firstLegalCard(s.hands[p], trickFor(s));
}

const TABLE_MARY = Object.freeze({ playOut: true });
const RULES_ONLY = Object.freeze({ searchOptions: Object.freeze({ maxCards: 0 }) });

/** `s` as it would be had `hands` been dealt: rainbows are only public once the bidding is over. */
function withHands(s, hands) {
    return { ...s, hands, rainbows: s.stage === 'bid' ? rainbowsIn(hands, s.handSize, s.trump) : s.rainbows };
}

/** Play `move` and then the hand out, quick Marys in all four seats: team 1's points less team 2's. */
function playOutFrom(s, move) {
    const h = copyHand(s);
    applyMove(h, move);
    while (!h.points) applyMove(h, maryMove(h, RULES_ONLY));
    return h.points[0] - h.points[1];
}

module.exports = { startHand, copyHand, applyMove, sameMove, isForced, maryBid, maryMove, withHands, playOutFrom, teamOf, TABLE_MARY, RULES_ONLY };
