/**
 * Sampled play-outs for the early tricks of the big hands.
 *
 * On the 12- and 13-card hands, while the bot holds more cards than the exact
 * search can solve (playSearch.js takes over at SEARCH.maxCards), the bot
 * samples deals of the unseen cards consistent with everything it has seen
 * (the same sampler as the search), plays each legal card out to the end of
 * the hand with rule-based Mary in all four seats, and takes the card with
 * the best average hand score when it clearly beats the rule-based one.
 *
 * Smaller hands gain nothing measurable from it (sim/README.md "Play-outs").
 *
 * Two halves, so the slow one can run off the event loop (playOutPool.js):
 *  - playOutValues: pure, slow (tens of ms), knows nothing of the rule card
 *    or the personality; plain data in and out
 *  - pickPlayOut: instant; compares those values with the bot's rule card
 *
 * Determinism: seeded from the position and bounded by a count of deals,
 * never a clock or Math.random, so the same view gives the same card
 * wherever and whenever it is worked out.
 */

'use strict';

const { calculateScore, determineWinner, firstLegalCard } = require('../rules');
const cardMemory = require('./cardMemory');
const { SEARCH, readPosition, sampleDeal, pickByBidFit, positionSeed, mulberry32 } = require('./playSearch');

const PLAY_OUT = {
    /** Only on hands dealt with at least this many cards (99: never). */
    minHandSize: 12,
    /** Sampled deals per decision. */
    samples: 24,
    /** Candidate deals drawn per kept one before the bid-fit weighting. */
    oversample: 5,
    /** Fewest deals a decision may rest on. */
    minSamples: 12,
    /** Standard errors of the paired difference by which a card must beat
     *  the rule card to replace it. */
    margin: 1.5
};

const sameCard = (a, b) => a.suit === b.suit && a.rank === b.rank;

/** Is this a play the play-outs look at (more than one legal card is the caller's check)? */
function playOutEligible(cardsInHand, handSize) {
    return handSize >= PLAY_OUT.minHandSize && cardsInHand > SEARCH.maxCards;
}

/**
 * Play `card` and then the rest of the hand, every seat by the rules alone.
 * @returns {{team1: number, team2: number}} tricks each team ends the hand with
 */
function playOut(q, dealt, card, selectRuleCard) {
    const { trump, handSize, playContext, position } = q;
    const hands = { ...dealt, [position]: q.hand };
    const tricks = { ...playContext.tricks };
    const context = { ...playContext, tricks };
    const memory = {
        playedCards: q.memory.playedCards.slice(),
        trumpPlayed: q.memory.trumpPlayed.slice(),
        acesPlayed: { ...q.memory.acesPlayed },
        trickIndex: q.memory.trickIndex,
        totalCardsPlayed: q.memory.playedCards.length
    };
    let table = q.playedCards.slice();
    let count = table.filter(Boolean).length;
    let lead = count ? q.leadPosition : position;
    let leadCard = count ? table[lead - 1] : null;
    let broken = !!q.trumpBroken;
    let turn = position;
    let next = card;

    for (;;) {
        const hand = hands[turn];
        const isLeading = count === 0;
        if (!next) {
            next = hand.length === 1 ? hand[0] : selectRuleCard(
                hand, table, leadCard, isLeading ? null : lead, trump, broken, turn, memory, handSize, context
            ) || firstLegalCard(hand, { leadCard, isLeading, trump, trumpBroken: broken, position: turn, leadPosition: lead });
        }
        const played = next;
        next = null;
        hands[turn] = hand.filter(c => !sameCard(c, played));
        if (isLeading) { leadCard = played; lead = turn; }
        table[turn - 1] = played;
        count++;
        if (played.suit === 'joker' || played.suit === trump.suit) broken = true;
        cardMemory.recordCardPlayed(memory, played, turn, trump, lead);
        memory.totalCardsPlayed++;
        if (count < 4) { turn = (turn % 4) + 1; continue; }

        const winner = determineWinner(table, lead, trump);
        tricks[winner % 2 ? 'team1' : 'team2']++;
        if (hands[winner].length === 0) return tricks;
        cardMemory.advanceTrick(memory);
        table = [undefined, undefined, undefined, undefined];
        count = 0;
        leadCard = null;
        turn = lead = winner;
    }
}

/**
 * The slow half: every legal card's hand score (own points minus the
 * opponents') in each sampled deal.
 * @param {Object} q
 * @param {Array} q.hand
 * @param {Array} q.legal - its legal cards (more than one)
 * @param {Array} q.playedCards - current trick, indexed by position-1
 * @param {number|null} q.leadPosition - null when leading
 * @param {Object} q.trump
 * @param {boolean} q.trumpBroken
 * @param {number} q.position
 * @param {Object|null} q.memory
 * @param {number} q.handSize
 * @param {Object|null} q.playContext
 * @param {Function} q.estimateTricks - (hand) => expected own tricks, for the bid weighting
 * @param {Function} q.selectRuleCard - selectOptimalCard's leading arguments => rule-based card
 * @returns {number[][]|null} values[k][deal] for legal[k], or null when the
 *   position is unclear (no contract, a gap in the memory, too few deals)
 */
function playOutValues(q) {
    const { hand, legal, playedCards, trump, position, memory, handSize, playContext } = q;
    if (!trump || !memory || !legal || legal.length < 2) return null;
    const { bids, tricks } = playContext || {};
    if (!bids || !tricks || tricks.team1 + tricks.team2 !== handSize - hand.length) return null;
    const isLeading = playedCards.every(c => c === undefined || c === null);
    const pos = readPosition(hand, playedCards, isLeading ? null : q.leadPosition, trump, position, memory, handSize);
    if (!pos) return null;

    const rng = mulberry32(positionSeed(pos, hand, trump, position, handSize));
    const want = PLAY_OUT.samples * PLAY_OUT.oversample;
    const draw = () => {
        const list = [];
        for (let tries = 0; list.length < want && tries < want * 4; tries++) {
            const d = sampleDeal(pos, rng);
            if (d) list.push(d);
        }
        return list;
    };
    let deals = draw();
    if (deals.length < PLAY_OUT.minSamples && pos.loose) {
        // The last-seat reads leave too few deals: deal from the rules alone
        pos.others = pos.loose;
        pos.loose = null;
        deals = draw();
    }
    if (deals.length < PLAY_OUT.minSamples) return null;
    deals = pickByBidFit(deals, PLAY_OUT.samples, pos, q, SEARCH, rng);

    const sign = position % 2 ? 1 : -1;
    return legal.map(card => deals.map(dealt => {
        const end = playOut(q, dealt, card, q.selectRuleCard);
        return sign * (calculateScore(bids.team1, end.team1, playContext.team1Mult || 1, 0)
            - calculateScore(bids.team2, end.team2, playContext.team2Mult || 1, 0));
    }));
}

/**
 * The instant half: the card that beats the rule card by more than
 * PLAY_OUT.margin standard errors on the same deals, best average first;
 * null keeps the rule card.
 * @param {number[][]|null} values - playOutValues for these `legal` cards
 * @param {Array} legal
 * @param {Object} ruleCard
 */
function pickPlayOut(values, legal, ruleCard) {
    const base = values && values.length === legal.length ? values[legal.findIndex(c => sameCard(c, ruleCard))] : null;
    if (!base) return null;
    let best = null;
    let bestGain = 0;
    for (let k = 0; k < legal.length; k++) {
        const row = values[k];
        if (row === base) continue;
        const n = row.length;
        let sum = 0;
        let squares = 0;
        for (let i = 0; i < n; i++) {
            const d = row[i] - base[i];
            sum += d;
            squares += d * d;
        }
        const gain = sum / n;
        const error = Math.sqrt(Math.max(0, squares / n - gain * gain) / n);
        if (gain > bestGain + 1e-9 && gain > PLAY_OUT.margin * error) {
            bestGain = gain;
            best = legal[k];
        }
    }
    return best;
}

module.exports = { PLAY_OUT, playOutEligible, playOutValues, pickPlayOut };
