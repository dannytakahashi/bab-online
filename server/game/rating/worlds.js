/**
 * Deals a seat could have been facing, for grading its move (grade.js):
 * its own hand, the cards already played and the suits each seat has shown
 * it lacks are kept, the rest is dealt at random, and deals are favoured
 * whose hands fit the bids the other seats made. The real unseen cards are
 * never read, so a good move that met bad luck is still a good move.
 */

'use strict';

const cardMemory = require('../bot/cardMemory');
const { maryBid } = require('./replay');

const SUITS = ['spades', 'hearts', 'diamonds', 'clubs'];
const RANKS = ['2', '3', '4', '5', '6', '7', '8', '9', '10', 'J', 'Q', 'K', 'A'];
const DECK = Object.freeze([
    ...SUITS.flatMap((suit) => RANKS.map((rank) => ({ suit, rank }))),
    { suit: 'joker', rank: 'HI' }, { suit: 'joker', rank: 'LO' },
]);
/** Deals drawn for each one kept. */
const OVERSAMPLE = 4;
const MAX_TRIES = 30;

const idOf = (c) => `${c.suit}${c.rank}`;

/** Suits (jokers are trump) each seat has shown it does not hold. */
function shownVoids(s) {
    const suit = (c) => (c.suit === 'joker' ? s.trump.suit : c.suit);
    const voids = { 1: new Set(), 2: new Set(), 3: new Set(), 4: new Set() };
    const leads = new Map();
    for (const c of s.memory.playedCards) if (c.isLead) leads.set(c.trickIndex, suit(c));
    for (const c of s.memory.playedCards) {
        const led = leads.get(c.trickIndex);
        if (led !== undefined && !c.isLead && suit(c) !== led) voids[c.position].add(led);
    }
    return voids;
}

/** One random deal of `unseen` over `others` (and the cards nobody was dealt), or null when it got stuck. */
function dealOnce(s, unseen, others, voids, random) {
    const suit = (c) => (c.suit === 'joker' ? s.trump.suit : c.suit);
    const mayHold = (p, c) => !voids[p].has(suit(c));
    const hands = {};
    const room = {};
    for (const p of others) { hands[p] = []; room[p] = s.hands[p].length; }
    let stock = unseen.length - others.reduce((sum, p) => sum + room[p], 0);
    // The cards with the fewest possible holders first, else at random
    const order = unseen.map((c) => [c, others.filter((p) => mayHold(p, c)).length + random() * 0.9]).sort((a, b) => a[1] - b[1]);
    for (const [card] of order) {
        const takers = others.filter((p) => room[p] > 0 && mayHold(p, card));
        const places = stock + takers.reduce((sum, p) => sum + room[p], 0);
        if (places === 0) return null;
        let x = random() * places;
        if (x < stock) { stock--; continue; }
        x -= stock;
        let to = takers[takers.length - 1];
        for (const p of takers) { if (x < room[p]) { to = p; break; } x -= room[p]; }
        hands[to].push(card);
        room[to]--;
    }
    return others.some((p) => room[p] > 0) ? null : hands;
}

/** How far the bids the others made are from the ones Mary makes on these hands, as a log weight. */
function bidFit(s, hands, others, played) {
    const value = (bid) => (String(bid).includes('B') ? s.handSize + 1 : Number(bid));
    const fresh = cardMemory.getMemorySnapshot(cardMemory.resetCardMemory());
    let log = 0;
    for (const p of others) {
        if (s.bids[p - 1] === undefined) continue;
        const before = [undefined, undefined, undefined, undefined];
        for (let i = 0; i < (p - s.firstBidder + 4) % 4; i++) {
            const seat = (s.firstBidder - 1 + i) % 4;
            before[seat] = s.bids[seat];
        }
        const off = value(maryBid(s, p, hands[p].concat(played[p]), before, fresh)) - value(s.bids[p - 1]);
        log -= Math.min(8, (off * off) / 2);
    }
    return log;
}

/**
 * `count` deals for the seat on turn in `s` (fewer, or none, when hardly
 * any fits what was shown).
 * @param {Function} random - a seeded generator
 * @returns {Object[]} {1..4: cards} each
 */
function sampleWorlds(s, count, random) {
    const me = s.turn;
    const others = [1, 2, 3, 4].filter((p) => p !== me);
    const seen = new Set([...s.hands[me], ...s.memory.playedCards, s.trump].map(idOf));
    const unseen = DECK.filter((c) => !seen.has(idOf(c)));
    const voids = shownVoids(s);
    const played = { 1: [], 2: [], 3: [], 4: [] };
    for (const c of s.memory.playedCards) played[c.position].push({ suit: c.suit, rank: c.rank });

    const drawn = [];
    for (let k = 0; k < count * OVERSAMPLE; k++) {
        for (let tries = 0; tries < MAX_TRIES; tries++) {
            const hands = dealOnce(s, unseen, others, voids, random);
            if (!hands) continue;
            drawn.push({ hands: { ...hands, [me]: s.hands[me] }, weight: Math.exp(bidFit(s, hands, others, played)) });
            break;
        }
    }
    if (drawn.length === 0) return [];
    // Evenly spaced picks over the weights
    const step = drawn.reduce((sum, d) => sum + d.weight, 0) / count;
    const out = [];
    let i = 0;
    let passed = 0;
    for (let k = 0, at = random() * step; k < count; k++, at += step) {
        while (i < drawn.length - 1 && passed + drawn[i].weight < at) passed += drawn[i++].weight;
        out.push(drawn[i].hands);
    }
    return out;
}

module.exports = { sampleWorlds, shownVoids, DECK };
