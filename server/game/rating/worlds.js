/**
 * Deals a seat could have been facing, for grading its move (grade.js):
 * its own hand, the cards already played and what the rules prove about each
 * seat (shownLimits) are kept, the rest is dealt at random, and deals are
 * favoured whose hands fit the bids the other seats made. The real unseen cards are
 * never read, so a good move that met bad luck is still a good move.
 */

'use strict';

const { RANK_VALUES } = require('../rules');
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

/**
 * What the cards played so far prove each seat cannot hold, jokers being
 * trump: `voids`, the suits it did not follow, and every side suit once it
 * led trump unbroken (only a hand of nothing but trump may); `cap`, the
 * highest trump it can have, once an opponent's HI joker lead made it play
 * its best.
 * @returns {Object} {1..4: {voids: Set, cap: number}}
 */
function shownLimits(s) {
    const trump = s.trump.suit;
    const suit = (c) => (c.suit === 'joker' ? trump : c.suit);
    const limits = {};
    for (const p of [1, 2, 3, 4]) limits[p] = { voids: new Set(), cap: Infinity };
    const leads = new Map();
    for (const c of s.memory.playedCards) if (c.isLead) leads.set(c.trickIndex, c);
    let broken = false;
    for (const c of s.memory.playedCards) {
        const own = limits[c.position];
        const lead = leads.get(c.trickIndex);
        if (c.isLead) {
            if (suit(c) === trump && !broken) for (const other of SUITS) if (other !== trump) own.voids.add(other);
        } else if (lead && suit(c) !== suit(lead)) {
            own.voids.add(suit(lead));
        } else if (lead && lead.rank === 'HI' && c.position % 2 !== lead.position % 2) {
            own.cap = Math.min(own.cap, RANK_VALUES[c.rank]);
        }
        if (suit(c) === trump) broken = true;
    }
    return limits;
}

/** One random deal of `unseen` over `others` (and the cards nobody was dealt), or null when it got stuck. */
function dealOnce(s, unseen, others, limits, random) {
    const suit = (c) => (c.suit === 'joker' ? s.trump.suit : c.suit);
    const mayHold = (p, c) => !limits[p].voids.has(suit(c)) && (suit(c) !== s.trump.suit || RANK_VALUES[c.rank] <= limits[p].cap);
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
    const limits = shownLimits(s);
    const played = { 1: [], 2: [], 3: [], 4: [] };
    for (const c of s.memory.playedCards) played[c.position].push({ suit: c.suit, rank: c.rank });

    const drawn = [];
    for (let k = 0; k < count * OVERSAMPLE; k++) {
        for (let tries = 0; tries < MAX_TRIES; tries++) {
            const hands = dealOnce(s, unseen, others, limits, random);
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

module.exports = { sampleWorlds, shownLimits, DECK };
