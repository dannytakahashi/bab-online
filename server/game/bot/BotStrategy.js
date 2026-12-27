/**
 * Pure strategy functions for bot decision making.
 * No side effects - all functions take inputs and return outputs.
 *
 * Strategy is informed by docs/bot-strategy-guide.md
 */

const {
    RANK_VALUES,
    BID_RANKS,
    getPartnerPosition,
    isVoidInSuit,
    isTrumpTight,
    isLegalMove,
    determineWinner,
    HAND_PROGRESSION
} = require('../rules');
const { getBidStyle, getPlayStyle } = require('./personalities');
const { searchCard, SEARCH } = require('./playSearch');
const { playOutEligible, playOutValues, pickPlayOut } = require('./playOut');
const { OWN_TRICKS, PARTNER_OVER, TEAM_SD, TEAM_SD_NO_TRUMP, SECOND_BID_PMF } = require('./bidModel');

// (HAND_PROGRESSION, from rules.js, places a hand in the game for the phase)

// --- Decision traces (the /help explainer) ---
//
// The bid and play functions take an optional last `trace` object. Bots never
// pass one, so on the bot path each hook is a single falsy check and no
// decision, RNG draw or search changes with it. When given, it records the
// path the decision actually took:
//  - trace.bid: {path, ...the numbers that path used} (calculateOptimalBid,
//    decideBore)
//  - trace.path: [{code, facts}] for the rule plays, one entry per return
//    taken (selectLead / selectFollow / selectDiscard); the last entry is the
//    terminal code. Earlier entries are context (a follow that hands over to
//    selectDiscard notes why first).
//  - trace.contract, trace.ruleCard, trace.search (selectOptimalCard)

/** Record a rule-play code and return `x` unchanged: `return note(trace, 'L.x', card)`. */
function note(trace, code, x, facts) {
    if (trace) (trace.path || (trace.path = [])).push(facts ? { code, facts } : { code });
    return x;
}

/** The bid part of a trace, created on first use. */
function bidTrace(trace) {
    return trace.bid || (trace.bid = {});
}

/**
 * Check if the current hand is no-trump (joker was flipped)
 */
function isNoTrump(trump) {
    return trump.suit === 'joker';
}

/**
 * Scaling factor for non-trump high card values by hand size.
 * As hand size decreases, opponents are more likely void in your suit.
 */
function getNonTrumpScale(handSize) {
    if (handSize <= 1) return 0.0;
    if (handSize <= 2) return 0.1;
    if (handSize <= 3) return 0.2;
    if (handSize <= 4) return 0.3;
    if (handSize <= 6) return 0.5;
    if (handSize <= 8) return 0.7;
    if (handSize <= 10) return 0.85;
    return 1.0;
}

/**
 * Scaling factor for trump card values by hand size.
 * Mid-trump becomes more valuable in small hands (fewer trump in play).
 */
function getTrumpScale(handSize) {
    if (handSize <= 2) return 1.2;
    if (handSize <= 4) return 1.1;
    return 1.0;
}

/**
 * Get opponent positions for a given player position
 */
function getOpponentPositions(position) {
    const partner = getPartnerPosition(position);
    return [1, 2, 3, 4].filter(p => p !== position && p !== partner);
}

/**
 * Check if any opponent has not yet played in the current trick.
 * Since the bot is the current player, any unplayed position (other than itself) plays after it.
 */
function hasOpponentsAfterMe(playedCards, position) {
    const partnerPosition = getPartnerPosition(position);
    for (let i = 0; i < 4; i++) {
        const pos = i + 1;
        if (pos === position || pos === partnerPosition) continue;
        if (playedCards[i] === undefined || playedCards[i] === null) return true;
    }
    return false;
}

/**
 * Select the best card from a sorted-highest-first list, preserving HI joker for leading.
 * HI joker's forcing ability (opponents must play highest trump) is too valuable to waste
 * on a follow. Only play it when it's the sole winner or genuinely needed to hold the trick.
 */
function bestWithoutHiJoker(sortedCards, winningCard, trump) {
    if (sortedCards.length === 0) return null;
    const best = sortedCards[0];

    // If best card isn't HI joker, no issue
    if (best.rank !== 'HI' || best.suit !== 'joker') return best;

    // HI joker is our best card — should we play it?
    // Yes if it's our only option
    if (sortedCards.length === 1) return best;

    // Spend HI only when the current winner is trump strong enough that our
    // next-best winner can't reliably hold the trick (LO joker or trump Ace).
    // A non-trump winner never needs HI — every card in this list already
    // beats it. And if our next-best winner is the LO joker, it is itself
    // unbeatable (we hold the HI), so hold HI even then.
    const winningIsTrump = winningCard && (winningCard.suit === 'joker' ||
        (trump.suit !== 'joker' && winningCard.suit === trump.suit));
    if (winningIsTrump && (winningCard.rank === 'LO' || winningCard.rank === 'A')) {
        const next = sortedCards[1];
        if (!(next.rank === 'LO' && next.suit === 'joker')) return best;
    }

    // Otherwise hold HI joker for leading — use next best card
    return sortedCards[1];
}

/**
 * Determine if the current winning card is vulnerable to being beaten by an opponent still to play.
 * A win is "good" (not vulnerable) if no card that outranks it remains in unseen hands
 * AND (for non-trump winners) no remaining opponent is known void in the led suit.
 * @param {Array} [hand] - Our own hand; cards we hold can't beat the winner from elsewhere
 */
function isWinVulnerable(winningCard, leadCard, trump, memory, playedCards, position, hand = []) {
    const noTrump = isNoTrump(trump);
    const winningIsTrump = winningCard.suit === 'joker' || (!noTrump && winningCard.suit === trump.suit);

    // Check if any remaining opponent is known void in the led suit (trump-in risk)
    const opponentVoids = getOpponentVoidSuits(memory, position, trump);
    const opponents = getOpponentPositions(position);
    let opponentKnownVoid = false;
    for (const opp of opponents) {
        // Only check opponents who haven't played yet
        if (playedCards[opp - 1] !== undefined && playedCards[opp - 1] !== null) continue;
        const leadSuit = leadCard.suit === 'joker' ? (noTrump ? 'joker' : trump.suit) : leadCard.suit;
        if (opponentVoids.has(`${opp}:${leadSuit}`)) {
            opponentKnownVoid = true;
            break;
        }
    }

    // Trump winner: only a higher trump still in unseen hands threatens it.
    // Counting actual outstanding cards lets a trump Queen stand once the
    // jokers/A/K are accounted for, instead of overtaking partner "just in case".
    if (winningIsTrump) {
        if (!memory) {
            // No memory: fall back to rank heuristics
            return !(winningCard.rank === 'HI' || winningCard.rank === 'LO' || winningCard.rank === 'A');
        }
        return countHigherUnseen(winningCard, hand, memory, trump) > 0;
    }

    // Non-trump winner: vulnerable to a ruff from a known-void opponent.
    // In no-trump the one live joker is still trump — the ruff risk only
    // disappears once that joker is accounted for.
    if (opponentKnownVoid && (!noTrump || countLiveJokersOutside(hand, memory, trump) > 0)) {
        return true;
    }
    // ...or to a higher card of the suit in unseen hands
    if (!memory) return winningCard.rank !== 'A';
    return countHigherUnseen(winningCard, hand, memory, trump) > 0;
}

/**
 * Analyze memory to find suits opponents have shown voids in.
 * Returns a Set of strings like "2:hearts" meaning position 2 is void in hearts.
 */
function getOpponentVoidSuits(memory, position, trump) {
    const voidSuits = new Set();
    if (!memory || !memory.playedCards || memory.playedCards.length === 0) return voidSuits;

    const partnerPosition = getPartnerPosition(position);

    // Group played cards by trick
    const tricks = {};
    for (const entry of memory.playedCards) {
        if (!tricks[entry.trickIndex]) tricks[entry.trickIndex] = [];
        tricks[entry.trickIndex].push(entry);
    }

    for (const trickCards of Object.values(tricks)) {
        if (trickCards.length === 0) continue;
        const leadEntry = findLeadEntry(trickCards);
        if (!leadEntry) continue; // partially observed trick (bot joined mid-trick)
        const leadSuit = leadEntry.suit === 'joker' ? (isNoTrump(trump) ? 'joker' : trump.suit) : leadEntry.suit;

        for (const entry of trickCards) {
            if (entry.position === position || entry.position === partnerPosition) continue;
            const entrySuit = entry.suit === 'joker' ? (isNoTrump(trump) ? 'joker' : trump.suit) : entry.suit;
            if (entrySuit !== leadSuit) {
                voidSuits.add(`${entry.position}:${leadSuit}`);
            }
        }
    }

    return voidSuits;
}

/**
 * Find the entry that led a recorded trick. Entries carry an explicit isLead
 * flag (recorded by BotPlayer); when absent (older recordings), fall back to
 * assuming the first recorded card led — only safe when the bot observed the
 * trick from its start.
 */
function findLeadEntry(trickCards) {
    const hasLeadInfo = trickCards.some(e => e.isLead !== undefined);
    if (hasLeadInfo) return trickCards.find(e => e.isLead) || null;
    return trickCards[0];
}

/**
 * Analyze memory to find suits partner has shown voids in.
 * Returns a Set of suit names.
 */
function getPartnerVoidSuits(memory, position, trump) {
    const voidSuits = new Set();
    if (!memory || !memory.playedCards || memory.playedCards.length === 0) return voidSuits;

    const partnerPosition = getPartnerPosition(position);

    const tricks = {};
    for (const entry of memory.playedCards) {
        if (!tricks[entry.trickIndex]) tricks[entry.trickIndex] = [];
        tricks[entry.trickIndex].push(entry);
    }

    for (const trickCards of Object.values(tricks)) {
        if (trickCards.length === 0) continue;
        const leadEntry = findLeadEntry(trickCards);
        if (!leadEntry) continue; // partially observed trick (bot joined mid-trick)
        const leadSuit = leadEntry.suit === 'joker' ? (isNoTrump(trump) ? 'joker' : trump.suit) : leadEntry.suit;

        for (const entry of trickCards) {
            if (entry.position !== partnerPosition) continue;
            const entrySuit = entry.suit === 'joker' ? (isNoTrump(trump) ? 'joker' : trump.suit) : entry.suit;
            if (entrySuit !== leadSuit) {
                voidSuits.add(leadSuit);
            }
        }
    }

    return voidSuits;
}

const SUIT_RANKS = ['2', '3', '4', '5', '6', '7', '8', '9', '10', 'J', 'Q', 'K', 'A'];

/**
 * Count cards still in opponents'/partner's hands that would beat this card
 * in direct comparison: higher cards of its suit (for trump, higher trump
 * including jokers). Excludes cards already played, cards in our own hand,
 * and the flipped trump card (which is out of play). 0 means the card is
 * boss — nothing left in other hands outranks it (it can still lose to a
 * ruff if it isn't trump; that risk is tracked separately).
 */
function countHigherUnseen(card, hand, memory, trump) {
    const noTrump = isNoTrump(trump);
    const cardIsTrump = card.suit === 'joker' || (!noTrump && card.suit === trump.suit);
    const myVal = RANK_VALUES[card.rank];

    const gone = new Set();
    gone.add(`${trump.suit}:${trump.rank}`); // flipped card is out of play
    for (const c of hand) gone.add(`${c.suit}:${c.rank}`);
    if (memory && memory.playedCards) {
        for (const e of memory.playedCards) gone.add(`${e.suit}:${e.rank}`);
    }
    if (memory && memory.acesPlayed) {
        for (const [suit, played] of Object.entries(memory.acesPlayed)) {
            if (played) gone.add(`${suit}:A`);
        }
    }

    let count = 0;
    if (cardIsTrump) {
        if (!noTrump) {
            for (const r of SUIT_RANKS) {
                if (RANK_VALUES[r] > myVal && !gone.has(`${trump.suit}:${r}`)) count++;
            }
        }
        if (RANK_VALUES['LO'] > myVal && !gone.has('joker:LO')) count++;
        if (RANK_VALUES['HI'] > myVal && !gone.has('joker:HI')) count++;
    } else {
        for (const r of SUIT_RANKS) {
            if (RANK_VALUES[r] > myVal && !gone.has(`${card.suit}:${r}`)) count++;
        }
    }
    return count;
}

/**
 * Card-play tuning switches. Each one was kept because it wins a paired
 * A/B against the previous bots (see sim/README.md, "Play inference").
 * Exported so the sim harness can switch a rule off to re-measure it.
 */
const PLAY_TUNING = {
    // --- Ruffs (void in the led suit, an opponent winning) ---
    ruffLow2nd: true,         // 2nd seat: the lowest winning trump, not the highest
    holdLoneHiRuff: false,    // 2nd seat: throw a loser rather than ruff with a lone HI joker.
                              // OFF: it declines a winnable trick for +0.09 +-0.07 points a game
                              // once the endings are searched, and it breaks partner's soft read
    ruffLow3rd: true,         // 3rd seat: low unless the opponent behind may over-ruff
    ruffLow3rdMinUnseen: 3,   // ...judged by the unseen cards of the led suit
    ruffForPartner: true,     // 3rd seat: a low ruff over partner's shaky winner
    ruffForPartnerMaxRank: RANK_VALUES.J, // ...shaky = this rank or lower, a higher card out
    ruffForPartnerNoTrump: false, // ...not in no-trump, where the ruff costs a joker
    // --- Leads ---
    leadBossTrump: true,      // a boss trump below the HI joker goes first
    effBossTrump: true,       // ...including one neither opponent can beat (trump caps)
    leadLowTrump: true,       // long trump, no boss among them: the lowest trump
    leadLowTrumpMin: 3,
    cashBossOffsuit: true,    // cash an established off-suit winner nobody can ruff
    leadVoidInference: true,  // a void only counts while its owner still has trump
    oppLedPenalty: 12,        // suit score: avoid suits the opponents chose to lead
    // --- What the card view reads from the play so far ---
    useTrumpOut: true,        // certain: failed to follow trump, HI-lead caps, counts
    useSoftTrumpOut: true     // likely: declined to ruff / over-ruff an opponent's winner
};

/**
 * Everything the public record says about the unseen cards: what is still
 * out, who is void where, who is out of trump, and an upper bound on each
 * player's highest remaining trump. Built from the bot's own hand and its
 * card memory only (no hidden information).
 *
 * Trump facts come from three public events:
 *  - a player who did not follow a trump lead has none (certain);
 *  - an opponent of a HI-joker lead must play their highest trump, so every
 *    trump they still hold is below the one they played (certain);
 *  - a player void in the led suit who discarded while an opponent's
 *    non-trump card was winning had no trump to ruff with, and one who
 *    discarded under an opponent's winning trump had nothing above it
 *    ("soft": true of the rule-based bots and of most human play; a bot
 *    searching a small ending may keep its trump, so it is a read, not a fact).
 */
function buildCardView(hand, memory, trump) {
    const noTrump = isNoTrump(trump);
    const trumpKey = noTrump ? 'joker' : trump.suit;
    const isTrumpCard = (c) => c.suit === 'joker' || (!noTrump && c.suit === trump.suit);

    const gone = new Set();
    gone.add(`${trump.suit}:${trump.rank}`);
    for (const c of hand) gone.add(`${c.suit}:${c.rank}`);
    const played = (memory && memory.playedCards) || [];
    for (const e of played) gone.add(`${e.suit}:${e.rank}`);

    const unseenInSuit = { spades: 0, hearts: 0, diamonds: 0, clubs: 0 };
    const unseenTrumpRanks = [];
    for (const suit of Object.keys(unseenInSuit)) {
        for (const r of SUIT_RANKS) {
            if (gone.has(`${suit}:${r}`)) continue;
            unseenInSuit[suit]++;
            if (!noTrump && suit === trump.suit) unseenTrumpRanks.push(RANK_VALUES[r]);
        }
    }
    if (!gone.has('joker:LO')) unseenTrumpRanks.push(RANK_VALUES.LO);
    if (!gone.has('joker:HI')) unseenTrumpRanks.push(RANK_VALUES.HI);

    const voids = { 1: new Set(), 2: new Set(), 3: new Set(), 4: new Set() };
    const hardOut = { 1: false, 2: false, 3: false, 4: false };
    const softOut = { 1: false, 2: false, 3: false, 4: false };
    const hardCap = { 1: Infinity, 2: Infinity, 3: Infinity, 4: Infinity };
    const softCap = { 1: Infinity, 2: Infinity, 3: Infinity, 4: Infinity };

    // Replay the recorded tricks in play order
    const ledBy = { spades: new Set(), hearts: new Set(), diamonds: new Set(), clubs: new Set() };
    let i = 0;
    while (i < played.length) {
        let j = i;
        while (j < played.length && played[j].trickIndex === played[i].trickIndex) j++;
        const trick = played.slice(i, j);
        i = j;
        const lead = findLeadEntry(trick);
        if (!lead) continue; // partially observed trick
        const leadSuit = lead.suit === 'joker' ? trumpKey : lead.suit;
        const hiLead = lead.rank === 'HI' && lead.suit === 'joker';
        if (lead.suit !== 'joker') ledBy[lead.suit].add(lead.position);
        let winner = lead;
        for (const e of trick) {
            if (e === lead) continue;
            const p = e.position;
            const eSuit = e.suit === 'joker' ? trumpKey : e.suit;
            const eTrump = isTrumpCard(e);
            if (eSuit !== leadSuit) {
                voids[p].add(leadSuit);
                if (leadSuit === trumpKey) {
                    hardOut[p] = true;
                } else if (!eTrump && (winner.position % 2) !== (p % 2)) {
                    // Declined to ruff an opponent's winner
                    if (isTrumpCard(winner)) softCap[p] = Math.min(softCap[p], RANK_VALUES[winner.rank]);
                    else softOut[p] = true;
                }
            }
            if (hiLead && eTrump && (p % 2) !== (lead.position % 2)) {
                hardCap[p] = Math.min(hardCap[p], RANK_VALUES[e.rank]);
            }
            if (canBeatCard(e, winner, lead, trump)) winner = e;
        }
    }

    const T = PLAY_TUNING;
    /** Upper bound (exclusive) on the rank value of p's remaining trump */
    const trumpCap = (p) => {
        if (!T.useTrumpOut) return Infinity;
        if (hardOut[p] || (T.useSoftTrumpOut && softOut[p])) return -Infinity;
        return T.useSoftTrumpOut ? Math.min(hardCap[p], softCap[p]) : hardCap[p];
    };
    /** Could p hold a trump that beats this trump card? */
    const canBeatTrump = (p, card) => {
        const cap = trumpCap(p);
        const v = RANK_VALUES[card.rank];
        return unseenTrumpRanks.some(r => r > v && r < cap);
    };
    /** True when p is known to hold no trump */
    const trumpOut = (p) => {
        const cap = trumpCap(p);
        return !unseenTrumpRanks.some(r => r < cap);
    };

    return {
        trumpKey,
        ledBy,
        unseenInSuit,
        unseenTrump: unseenTrumpRanks.length,
        isVoid: (p, suit) => voids[p].has(suit) || (suit !== trumpKey && unseenInSuit[suit] === 0),
        trumpOut,
        trumpCap,
        canBeatTrump
    };
}

/**
 * Count jokers still in other players' hands (not flipped, not ours, not yet
 * played). In no-trump hands the one live joker is still trump and can ruff.
 */
function countLiveJokersOutside(hand, memory, trump) {
    const gone = new Set();
    gone.add(`${trump.suit}:${trump.rank}`);
    for (const c of hand) gone.add(`${c.suit}:${c.rank}`);
    if (memory && memory.playedCards) {
        for (const e of memory.playedCards) gone.add(`${e.suit}:${e.rank}`);
    }
    let count = 0;
    if (!gone.has('joker:HI')) count++;
    if (!gone.has('joker:LO')) count++;
    return count;
}

/**
 * Derive the contract picture from play context (see BotController.buildPlayContext).
 * Returns null when context is unavailable; callers fall back to contract-blind play.
 *
 * The core output is `target` — how many of the remaining tricks the team
 * should fight for — and the effort level that follows from it:
 *  - 'max':    every remaining trick matters (live bore, or bid exactly
 *              coverable, or one trick sets an opponent bore)
 *  - 'cheap':  nothing left but ±1 overtricks — never spend honors or trump
 *  - 'normal': contested middle
 */
function getContractState(playContext, position, handSize) {
    if (!playContext || !playContext.bids || !playContext.tricks) return null;

    const isTeam1 = position === 1 || position === 3;
    const myBid = (isTeam1 ? playContext.bids.team1 : playContext.bids.team2) || 0;
    const oppBid = (isTeam1 ? playContext.bids.team2 : playContext.bids.team1) || 0;
    const myTricks = (isTeam1 ? playContext.tricks.team1 : playContext.tricks.team2) || 0;
    const oppTricks = (isTeam1 ? playContext.tricks.team2 : playContext.tricks.team1) || 0;

    const partnerPosition = getPartnerPosition(position);
    const playerBids = playContext.playerBids || [];
    const isBoreBid = (b) => ['B', '2B', '3B', '4B'].includes(String(b));
    const teamBored = isBoreBid(playerBids[position - 1]) || isBoreBid(playerBids[partnerPosition - 1]);
    const oppBored = getOpponentPositions(position).some(p => isBoreBid(playerBids[p - 1]));

    const tricksRemaining = handSize - myTricks - oppTricks;
    const needed = Math.max(0, myBid - myTricks);
    const oppNeeded = Math.max(0, oppBid - oppTricks);

    // Objectives still alive: making our own bid, and setting theirs
    const makeTarget = needed <= tricksRemaining ? needed : 0; // 0 when our bid is already dead
    const toSetOpp = oppNeeded > 0 ? tricksRemaining - oppNeeded + 1 : Infinity;
    // Denial is worth chasing only when realistic: an opposing bore (huge
    // swing), or a set that doesn't demand sweeping far beyond what our own
    // bid already requires. Without this gate, opponents sitting one trick
    // from a small bid would push the bot into sweep-everything mode all hand.
    let setTarget = 0;
    if (toSetOpp > 0 && toSetOpp <= tricksRemaining) {
        if (oppBored || toSetOpp <= Math.max(makeTarget, Math.ceil(tricksRemaining / 2))) {
            setTarget = toSetOpp;
        }
    }

    const target = Math.max(makeTarget, setTarget);
    let effort = 'normal';
    if (target === 0) effort = 'cheap';
    else if (target >= tricksRemaining) effort = 'max';
    // An opposing bore is worth so much that the one trick that sets it
    // always justifies maximum effort
    else if (oppBored && myTricks === 0) effort = 'max';

    return {
        teamBored,
        oppBored,
        needed,
        oppNeeded,
        tricksRemaining,
        target,
        effort,
        urgency: tricksRemaining > 0 ? target / tricksRemaining : 0
    };
}

/**
 * Determine how far along the game is (0.0 = start, 1.0 = end)
 */
function getGameProgress(currentHandSize) {
    const idx = HAND_PROGRESSION.indexOf(currentHandSize);
    if (idx === -1) return 0.5;
    return idx / (HAND_PROGRESSION.length - 1);
}

/**
 * Evaluate hand strength for bidding with hand-size-dependent scaling
 * @param {Array} hand - Player's cards
 * @param {Object} trump - Trump card
 * @param {number} handSize - Number of cards dealt this hand
 * @returns {Object} - { points, trumpCount, voids, suitCounts, hasHighJoker, hasLowJoker, hasTrumpAce }
 */
function evaluateHand(hand, trump, handSize) {
    let points = 0;
    let trumpCount = 0;
    const suitCounts = { spades: 0, hearts: 0, diamonds: 0, clubs: 0 };
    const noTrump = isNoTrump(trump);
    const ntScale = getNonTrumpScale(handSize);
    const tScale = getTrumpScale(handSize);

    for (const card of hand) {
        const isTrump = card.suit === 'joker' || (!noTrump && card.suit === trump.suit);

        // Count suits (excluding jokers)
        if (card.suit !== 'joker') {
            suitCounts[card.suit]++;
        }

        if (isTrump) {
            trumpCount++;
        }

        // --- Point evaluation ---
        // The flipped trump card is out of play: when it's the HI joker the LO
        // becomes unbeatable, and a trump King under a flipped Ace is the boss
        // trump card after the jokers.
        if (card.rank === 'HI') {
            points += 1.9;
        } else if (card.rank === 'LO') {
            points += (trump.rank === 'HI' ? 1.9 : 1.4);
        } else if (isTrump && card.rank === 'A') {
            points += 1.4 * tScale;
        } else if (isTrump && card.rank === 'K') {
            points += (trump.rank === 'A' ? 1.4 : 0.9) * tScale;
        } else if (isTrump && card.rank === 'Q') {
            points += (trump.rank === 'K' ? 0.9 : 0.4) * tScale;
        } else if (isTrump) {
            // Low/mid trump (2-J): every trump card pulls weight — it ruffs or
            // forces out a bigger trump. Worth more in small hands (fewer
            // trump in play) and when higher in rank.
            const mid = RANK_VALUES[card.rank] >= 7;
            if (handSize <= 4) points += (mid ? 0.45 : 0.35) * tScale;
            else if (handSize <= 7) points += (mid ? 0.25 : 0.1) * tScale;
            else points += (mid ? 0.15 : 0.05) * tScale;
        } else if (!isTrump && card.rank === 'A') {
            if (noTrump) {
                points += 1.3;
            } else {
                points += 0.8 * ntScale;
            }
        } else if (!isTrump && card.rank === 'K') {
            if (noTrump) {
                points += 0.7;
            } else {
                points += 0.4 * ntScale;
            }
        } else if (noTrump && card.rank === 'Q') {
            points += 0.3;
        }
    }

    // Single trump card devaluation in large hands
    if (trumpCount === 1 && handSize >= 8 && !noTrump) {
        const singleTrump = hand.find(c =>
            c.suit === trump.suit || c.suit === 'joker'
        );
        if (singleTrump && singleTrump.rank !== 'HI' && singleTrump.rank !== 'LO') {
            if (singleTrump.rank === 'A') points -= 0.4;
            else if (singleTrump.rank === 'K') points -= 0.3;
            else if (singleTrump.rank === 'Q') points -= 0.15;
        }
    }

    // Count voids (excluding trump suit and joker)
    let voids = 0;
    for (const [suit, count] of Object.entries(suitCounts)) {
        if (count === 0 && (noTrump || suit !== trump.suit)) {
            voids++;
        }
    }

    // Void + trump synergy: scales with trump count
    // Voids are worthless without trump - can't trump in
    if (!noTrump) {
        if (trumpCount > 0) {
            const voidBonus = Math.min(0.3 + trumpCount * 0.15, 1.5);
            points += voids * voidBonus;
        }
    } else {
        // In no-trump, voids are nearly worthless
        points += voids * 0.1;
    }

    // Trump length bonus (large hands only) — smaller than before since each
    // trump card now carries value of its own; this models the extra control
    // long trump gives beyond the sum of its cards
    if (handSize >= 6 && !noTrump) {
        if (trumpCount >= 6) points += 0.75;
        else if (trumpCount >= 5) points += 0.4;
        else if (trumpCount >= 4) points += 0.15;
    }

    return {
        points,
        trumpCount,
        voids,
        suitCounts,
        hasHighJoker: hand.some(c => c.rank === 'HI'),
        hasLowJoker: hand.some(c => c.rank === 'LO'),
        hasTrumpAce: hand.some(c => c.rank === 'A' && (c.suit === trump.suit || c.suit === 'joker'))
    };
}

/**
 * Calculate optimal bid based on hand evaluation
 * @param {Array} hand - Player's cards
 * @param {Object} trump - Trump card
 * @param {number} position - Player's position (1-4)
 * @param {Array} existingBids - Bids already made [pos1, pos2, pos3, pos4] (sparse)
 * @param {number} handSize - Cards per player
 * @param {Object|null} memory - Card memory snapshot
 * @param {Object|null} gameContext - { teamScore, oppScore, currentHandSize }
 * @param {string} personality - Bot personality key (default: 'mary')
 * @param {Array} partnerHistory - Zach's partner tracking data
 * @returns {string} - Bid value
 */
/**
 * Count the cards in hand that are guaranteed to win a trick no matter how
 * play unfolds: an unbroken run of the highest trumps in play, counted down
 * from the HI joker. The flipped trump card is out of play, so it is skipped
 * rather than breaking the run (e.g. HI flipped → LO, trump A, ... lead it).
 *
 * Holding N such cards guarantees N tricks — a top trump wins whatever trick
 * it is played into, and if a hand is entirely top trumps it may lead trump
 * even when trump isn't broken.
 */
function countLockedWinners(hand, trump) {
    const noTrump = isNoTrump(trump);
    const order = [{ suit: 'joker', rank: 'HI' }, { suit: 'joker', rank: 'LO' }];
    if (!noTrump) {
        for (let i = SUIT_RANKS.length - 1; i >= 0; i--) {
            order.push({ suit: trump.suit, rank: SUIT_RANKS[i] });
        }
    }

    let locked = 0;
    for (const c of order) {
        if (c.suit === trump.suit && c.rank === trump.rank) continue; // flipped: out of play
        if (hand.some(h => h.suit === c.suit && h.rank === c.rank)) locked++;
        else break;
    }
    return locked;
}

const NEXT_BORE = { null: 'B', B: '2B', '2B': '3B', '3B': '4B', '4B': null };

/** Binomial coefficient C(n, k) as a float (n <= 54 here, so it stays exact). */
function choose(n, k) {
    if (k < 0 || k > n) return 0;
    if (k > n - k) k = n - k;
    let r = 1;
    for (let i = 1; i <= k; i++) r = (r * (n - k + i)) / i;
    return r;
}

/**
 * What a seat would bid on a small hand holding exactly these trump cards
 * (off-suit cards contribute ~nothing at hand sizes 1-5). Mirrors this
 * module's own small-hand bidding — which is also how people bid them — and
 * is used to read opponents' bids: a 0 says "no top trump", a number says
 * "probably one".
 */
function impliedTrumpBid(trumps, trump, handSize) {
    const m = trumps.length;
    const isJoker = c => c.rank === 'HI' || c.rank === 'LO';
    if (handSize === 1) {
        return (m > 0 && (isJoker(trumps[0]) || RANK_VALUES[trumps[0].rank] >= RANK_VALUES['7'])) ? 1 : 0;
    }
    if (handSize === 2) {
        let winners = trumps.filter(c => isJoker(c) || RANK_VALUES[c.rank] >= RANK_VALUES['Q']).length;
        if (winners === 0 && m === 2) winners = 1;
        return Math.min(winners, 2);
    }
    const ts = getTrumpScale(handSize);
    let points = 0;
    for (const c of trumps) {
        if (c.rank === 'HI') points += 1.9;
        else if (c.rank === 'LO') points += (trump.rank === 'HI' ? 1.9 : 1.4);
        else if (c.rank === 'A') points += 1.4 * ts;
        else if (c.rank === 'K') points += (trump.rank === 'A' ? 1.4 : 0.9) * ts;
        else if (c.rank === 'Q') points += (trump.rank === 'K' ? 0.9 : 0.4) * ts;
        else {
            const mid = RANK_VALUES[c.rank] >= 7;
            points += (handSize <= 4 ? (mid ? 0.45 : 0.35) : (mid ? 0.25 : 0.1)) * ts;
        }
    }
    let bid = Math.floor(points);
    if (handSize <= 4) {
        const hi = trumps.some(c => c.rank === 'HI') ? 1 : 0;
        const lo = trumps.some(c => c.rank === 'LO') ? 1 : 0;
        bid = Math.min(bid, Math.ceil(m * 0.75) + hi + lo);
    }
    return bid;
}

/**
 * Probability that our hand sweeps when it holds the opening lead — which a
 * bore bid wins, as the highest bid on the table.
 *
 * Models the line the bot plays at max effort: while trump is unbroken a
 * mixed hand must lead its off-suit cards first; once only trump remains it
 * leads the HI joker, then the rest of its trump top-down. Each opponent's
 * trump holding is enumerated exactly (every subset of the unseen trump,
 * weighted by its hypergeometric probability) and scored against the
 * worst-case defence. An opponent holding m trumps against our r can save
 * its best for trick min(m, r):
 *  - our HI joker led first forces its highest trump, so it beats us iff its
 *    SECOND-highest outranks our min(m, r)-th trump;
 *  - without the HI it beats us iff its highest does.
 * An off-suit lead loses iff the opponent holds a higher card of the suit,
 * or is void in it with a trump to ruff.
 *
 * oppBids are the two opponents' bids seen so far: each holding is weighted
 * by how consistent it is with the bid (BORE_TUNING.likelihood). The two
 * opponents are combined as independent, and partner's cards are treated as
 * harmless (they can only help), so the estimate is mildly pessimistic —
 * except after an opponent's non-zero bid, where the soft likelihood leaves
 * it optimistic; calculateOptimalBid demands a much higher bar there.
 *
 * @returns {number} P(sweep) in [0, 1]
 */
function analyzeLeadSweep(hand, trump, handSize, oppBids = []) {
    const noTrump = isNoTrump(trump);
    const isTrumpCard = c => c.suit === 'joker' || (!noTrump && c.suit === trump.suit);
    const key = c => `${c.suit}:${c.rank}`;
    const mine = new Set(hand.map(key));
    const flipped = key(trump);

    // Unseen trump cards, high to low
    const pool = [];
    for (const rank of ['HI', 'LO']) {
        if (!mine.has(`joker:${rank}`) && `joker:${rank}` !== flipped) pool.push({ suit: 'joker', rank });
    }
    if (!noTrump) {
        for (let i = SUIT_RANKS.length - 1; i >= 0; i--) {
            const c = { suit: trump.suit, rank: SUIT_RANKS[i] };
            if (!mine.has(key(c)) && key(c) !== flipped) pool.push(c);
        }
    }
    const T = pool.length;
    const N = 54 - 1 - hand.length; // unseen cards
    const n = handSize;
    const myTrump = hand.filter(isTrumpCard).map(c => RANK_VALUES[c.rank]).sort((a, b) => b - a);
    const r = myTrump.length;
    const hasHi = r > 0 && myTrump[0] === RANK_VALUES.HI;

    const offsuit = hand.filter(c => !isTrumpCard(c)).map(c => {
        let inSuit = 0, higher = 0;
        for (const rank of SUIT_RANKS) {
            const k = `${c.suit}:${rank}`;
            if (mine.has(k) || k === flipped) continue;
            inSuit++;
            if (RANK_VALUES[rank] > RANK_VALUES[c.rank]) higher++;
        }
        return { inSuit, higher };
    });

    // P(every off-suit lead survives this opponent | it holds m trumps)
    const offOk = [];
    for (let m = 0; m <= n; m++) {
        const k = n - m;
        const tot = choose(N - T, k);
        let ok = 1;
        for (const o of offsuit) {
            if (tot === 0) break;
            const pHigher = 1 - choose(N - T - o.higher, k) / tot;
            const pVoid = m > 0 ? choose(N - T - o.inSuit, k) / tot : 0;
            ok *= Math.max(0, 1 - pHigher - pVoid);
        }
        offOk.push(ok);
    }

    const L = BORE_TUNING.likelihood;
    const likelihood = (held, bid) => {
        if (bid === undefined || bid === null) return 1;
        const implied = impliedTrumpBid(held, trump, n);
        if (['B', '2B', '3B', '4B'].includes(bid)) return implied >= 1 ? 1 : L.boreWithout;
        if ((BID_RANKS[bid] || 0) === 0) return implied === 0 ? 1 : L.zeroWith;
        return implied >= 1 ? 1 : L.numberWithout;
    };

    const totalHands = choose(N, n);
    let pSweep = 1;
    for (let o = 0; o < 2; o++) {
        const bid = oppBids[o];
        let okMass = 0, mass = 0;
        const held = [];
        const visit = (start) => {
            const m = held.length;
            const w = choose(N - T, n - m) / totalHands;
            if (w > 0) {
                let beatsTrump = false;
                if (r > 0 && m > 0) {
                    const v = myTrump[Math.min(m, r) - 1];
                    let above = 0;
                    for (const c of held) if (RANK_VALUES[c.rank] > v) above++;
                    beatsTrump = hasHi ? above >= 2 : above >= 1;
                }
                const ok = beatsTrump ? 0 : offOk[m];
                const lw = likelihood(held, bid);
                okMass += w * lw * ok;
                mass += w * lw;
            }
            if (m >= n) return;
            for (let i = start; i < T; i++) {
                held.push(pool[i]);
                visit(i + 1);
                held.pop();
            }
        };
        visit(0);
        pSweep *= mass > 0 ? okMass / mass : 0;
    }
    return pSweep;
}

/**
 * Sim-tuned bore knobs (see sim/README.md for the measurements). Exported so
 * the tuning harness can sweep them; production code never mutates them.
 */
const BORE_TUNING = {
    // Hand sizes the sweep model decides (bigger hands fall back to the
    // conservative large-hand rule — the model ignores too much there)
    maxModelHandSize: 5,
    // Minimum modelled P(sweep) to open a bore (no bore on the table yet)
    threshold: { 1: 0.6, 2: 0.6, 3: 0.6, 4: 0.6, 5: 0.6 },
    // ...after an opponent bid a number: the model reads such bids softly and
    // is badly optimistic there (measured 2-card bores at model p 0.5-0.7
    // swept only 10-35%), so demand near-certainty
    thresholdAfterOppBid: 0.9,
    // How strongly an opponent's bid says it holds a top trump: weight of a
    // holding the bid is inconsistent with (see impliedTrumpBid)
    likelihood: { boreWithout: 0.05, zeroWith: 0.1, numberWithout: 0.25 }
};

/**
 * Decide whether to bore (or escalate a bore) and at what level. Returns the
 * bore bid, or null to bid a number.
 *
 * Legality: the only bore ever returned is NEXT_BORE[highest bore on the
 * table] — 'B' when none is out, otherwise exactly one level up. A bore
 * never repeats or skips a level.
 *
 * "Guaranteed" is only ever claimed for a true lock (countLockedWinners
 * covers the whole hand): those cards win every trick whoever leads. Any
 * other sweep estimate assumes we keep the opening lead, which a later seat
 * can take by escalating — so it is never used to counter-bore an opponent.
 */
function decideBore(hand, trump, handSize, evaluation, existingBids, position, table, trace) {
    const { highestBore, highestBorePosition, opponentBored, oppNumericBid } = table;
    const nextBore = NEXT_BORE[highestBore];
    if (!nextBore) return null;
    const tb = trace ? bidTrace(trace) : null;

    // Guaranteed sweep: every card is a top trump, so our team wins every
    // trick regardless of seat, lead, or what anyone else bid. Bore — or
    // escalate one level over any existing bore (partner's raises our
    // multiplier; an opponent's is certain to be set while ours is certain
    // to make).
    if (countLockedWinners(hand, trump) >= handSize) {
        if (tb) tb.path = 'bore:lock';
        return nextBore;
    }

    const partnerPosition = getPartnerPosition(position);
    const loIsBoss = evaluation.hasLowJoker && trump.rank === 'HI';

    if (highestBore) {
        // An opponent holds the top bore: counter only on a true lock (above).
        // Everything else measured strongly negative (-20 to -80 per hand).
        if (highestBorePosition !== partnerPosition) return null;

        // Partner holds the top bore: escalating doubles our own multiplier
        // and hands us the lead.
        if (handSize === 1) {
            // A 1-card bore is near-certain (~99% sweep) and our card can only
            // help, so escalate whatever we hold (+19 points per decision in
            // sim counterfactuals, even holding an off-suit 2). Over an
            // opponent's counter-bore, only with the unbeatable card.
            if (!opponentBored) {
                if (tb) { tb.path = 'bore:escalate'; tb.escalate = 'oneCard'; }
                return nextBore;
            }
            if (evaluation.hasHighJoker || loIsBoss) {
                if (tb) { tb.path = 'bore:escalate'; tb.escalate = 'oneCardTop'; }
                return nextBore;
            }
            return null;
        }
        if (handSize <= 4) {
            // Escalating over an OPPONENT's counter-bore doubles the stakes on a
            // contested hand — only do it holding the unbeatable card ourselves
            if (opponentBored && !(evaluation.hasHighJoker || loIsBoss)) return null;
            if (evaluation.trumpCount >= Math.ceil(handSize / 2)) {
                if (tb) { tb.path = 'bore:escalate'; tb.escalate = 'trumps'; tb.trumpCount = evaluation.trumpCount; }
                return nextBore;
            }
            // 2 cards: an off-suit Ace is a safe lead once we hold the lead
            // (no off-suit King to strand); measured +12.8 per decision
            if (handSize === 2 && !opponentBored) {
                const off = hand.filter(c => c.suit !== 'joker' && (isNoTrump(trump) || c.suit !== trump.suit));
                if (off.some(c => c.rank === 'A') && !off.some(c => c.rank === 'K')) {
                    if (tb) { tb.path = 'bore:escalate'; tb.escalate = 'sideAce'; }
                    return nextBore;
                }
            }
        }
        return null;
    }

    // No bore on the table yet: bore when the modelled sweep chance clears
    // the bar. A bore pays +/-20 per card against roughly +10 to +20 for a
    // plain small-hand bid, so it is +EV down to roughly a 60-65% sweep.
    if (handSize <= BORE_TUNING.maxModelHandSize) {
        const opps = getOpponentPositions(position);
        const p = analyzeLeadSweep(hand, trump, handSize, opps.map(o => existingBids[o - 1]));
        const th = oppNumericBid ? BORE_TUNING.thresholdAfterOppBid : BORE_TUNING.threshold[handSize];
        if (tb) { tb.sweepP = p; tb.sweepThreshold = th; }
        if (p >= th) {
            if (tb) tb.path = 'bore:sweep';
            return 'B';
        }
        return null;
    }

    // Large hand bore (10+, keep conservative)
    if (handSize >= 10 && evaluation.points >= 8 && evaluation.trumpCount >= 7 &&
        evaluation.hasHighJoker && evaluation.hasLowJoker) {
        if (tb) { tb.path = 'bore:big'; tb.trumpCount = evaluation.trumpCount; }
        return 'B';
    }
    return null;
}

// --- Expected-value bidding (hands of EV_MIN_HAND_SIZE+ cards) ---
//
// Instead of flooring a point estimate, the bot estimates a DISTRIBUTION of
// team tricks (fitted tables in bidModel.js) and bids whatever maximizes the
// expected team score. Under this scoring a made bid pays 10/trick plus 1 per
// overtrick while a set costs 10/trick of the whole team bid, so raising the
// team bid from B to B+1 gains +9 when it makes and loses 20B+10 when the team
// lands on exactly B: the optimum still usually wins more than it bids, but by
// a margin set by the hand's actual uncertainty, not by a fixed rounding rule.

const EV_MIN_HAND_SIZE = 2;

/**
 * Bid-selection knobs (sim-tuned; see sim/README.md). Tolerances are in
 * expected points: a "lean" picks the highest (or lowest) bid whose EV is
 * within the tolerance of the best one.
 */
const EV_TUNING = {
    // Late game (progress >= 0.7) and behind / ahead by more than 30
    riskTolerance: 2,
    // Personality leans: Danny takes the highest near-best bid, Sharon the lowest
    personalityTolerance: 1.5
};

/**
 * Tricks a person who bid before us wins beyond their bid, by hand size, from
 * recorded games (sim/README.md "Beside a person"). Bots win more, so their
 * PARTNER_OVER would bid the team too high (2 cards: they win no more, and
 * the bots' figure stays).
 */
function personPartnerOver(handSize) {
    if (handSize <= 2) return PARTNER_OVER[handSize].first;
    if (handSize <= 4) return 0.21;
    if (handSize <= 7) return 0.42;
    if (handSize <= 10) return 0.49;
    return 0.66;
}

function bidModelGroup(handSize) {
    if (handSize <= 2) return 'XS';
    if (handSize <= 4) return 'S';
    if (handSize <= 7) return 'M';
    if (handSize <= 10) return 'L';
    return 'XL';
}

/**
 * Expected tricks this hand wins on its own (fitted per-card values; see
 * bidModel.js for the features).
 * @param {number} oppBidSum - Sum of numeric opponent bids already made
 * @param {number} oppBidCount - Number of opponents who have already bid
 */
function estimateOwnTricks(hand, trump, handSize, oppBidSum = 0, oppBidCount = 0) {
    const G = bidModelGroup(handSize);
    if (isNoTrump(trump)) {
        const w = OWN_TRICKS.noTrump[G];
        let y = w.base + w.oppBidSum * oppBidSum + w.oppBidCount * oppBidCount;
        for (const c of hand) {
            if (c.rank === 'HI' || c.rank === 'LO' || c.rank === 'A' || c.rank === 'K' || c.rank === 'Q') {
                y += w[c.rank];
            }
        }
        return y;
    }

    const w = OWN_TRICKS.trump[G];
    let y = w.base + w.oppBidSum * oppBidSum + w.oppBidCount * oppBidCount;
    const sideRanks = { spades: [], hearts: [], diamonds: [], clubs: [] };
    let trumpCount = 0;
    for (const c of hand) {
        const isTrump = c.suit === 'joker' || c.suit === trump.suit;
        if (isTrump) trumpCount++;
        if (c.rank === 'HI') y += w.HI;
        else if (c.rank === 'LO') y += w.LO;
        else if (isTrump) {
            if (c.rank === 'A') y += w.tA;
            else if (c.rank === 'K') y += w.tK;
            else if (c.rank === 'Q') y += w.tQ;
            else y += RANK_VALUES[c.rank] >= RANK_VALUES['7'] ? w.tMid : w.tLow;
        } else {
            sideRanks[c.suit].push(c.rank);
        }
    }
    for (const [suit, ranks] of Object.entries(sideRanks)) {
        if (suit === trump.suit) continue;
        if (ranks.length === 0) y += w.voids;
        if (ranks.length === 1) y += w.single;
        if (ranks.includes('A')) y += w.sA;
        if (ranks.includes('K')) y += ranks.includes('A') ? w.sKwA : w.sK;
        if (ranks.includes('Q')) y += w.sQ;
    }
    y += w.tLen4p * Math.max(0, trumpCount - 3);
    return y;
}

/** Standard normal CDF (Abramowitz-Stegun 7.1.26, |error| < 1.5e-7). */
function normalCdf(z) {
    const x = Math.abs(z) / Math.SQRT2;
    const t = 1 / (1 + 0.3275911 * x);
    const erf = 1 - (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t * Math.exp(-x * x);
    return z >= 0 ? (1 + erf) / 2 : (1 - erf) / 2;
}

/**
 * Probability of each team trick count 0..handSize: a normal around `mean`
 * discretized to whole tricks, with the tails folded into 0 and handSize.
 */
function teamTrickDistribution(mean, sd, handSize) {
    const pmf = [];
    let prev = 0;
    for (let k = 0; k <= handSize; k++) {
        const cdf = k === handSize ? 1 : normalCdf((k + 0.5 - mean) / sd);
        pmf.push(cdf - prev);
        prev = cdf;
    }
    return pmf;
}

/** Team score for a numeric contract (multiplier 1; team bid 0 scores 1/trick). */
function contractScore(teamBid, tricks) {
    return tricks >= teamBid ? teamBid * 10 + (tricks - teamBid) : -teamBid * 10;
}

/**
 * Expected team score of each own bid 0..handSize.
 * @param {number} ownMean - estimateOwnTricks()
 * @param {number|null} partnerBid - partner's numeric bid, or null if partner bids after us
 * @param {number} partnerOver - expected (partner tricks - partner bid)
 * @param {boolean} zeroRedeals - an all-zero table redeals, so our 0 is worth 0
 * @param {boolean} noTrump - a joker was flipped: team tricks spread wider
 */
function bidExpectedValues(ownMean, handSize, partnerBid, partnerOver, zeroRedeals = false, noTrump = false) {
    const weBidFirst = partnerBid === null;
    const sd = noTrump ? TEAM_SD_NO_TRUMP[handSize] : TEAM_SD[handSize][weBidFirst ? 'first' : 'second'];
    // Bidding second we know the partner's bid; bidding first we average over
    // what a second-of-team partner typically adds
    const scenarios = weBidFirst
        ? SECOND_BID_PMF[handSize].map((w, pb) => [pb, w]).filter(([, w]) => w > 0)
        : [[partnerBid, 1]];
    const evs = new Array(handSize + 1).fill(0);
    for (const [pb, weight] of scenarios) {
        const pmf = teamTrickDistribution(ownMean + pb + partnerOver, sd, handSize);
        for (let b = 0; b <= handSize; b++) {
            // The table caps a team bid at the hand size
            const teamBid = Math.min(b + pb, handSize);
            let ev = 0;
            for (let t = 0; t <= handSize; t++) ev += pmf[t] * contractScore(teamBid, t);
            evs[b] += weight * ev;
        }
    }
    if (zeroRedeals) evs[0] = 0;
    return evs;
}

/**
 * Pick a bid from an EV curve. lean 0: the best bid (lowest on ties);
 * lean > 0 / < 0: the highest / lowest bid within `tolerance` points of best.
 */
function pickBidFromEV(evs, lean = 0, tolerance = 0) {
    let best = 0;
    for (let b = 1; b < evs.length; b++) if (evs[b] > evs[best]) best = b;
    if (lean === 0) return best;
    const floor = evs[best] - tolerance;
    if (lean > 0) {
        for (let b = evs.length - 1; b > best; b--) if (evs[b] >= floor) return b;
    } else {
        for (let b = 0; b < best; b++) if (evs[b] >= floor) return b;
    }
    return best;
}


/**
 * The bot's bid.
 * @param {Object|null} gameContext - { teamScore, oppScore, currentHandSize,
 *   personPartner }; personPartner: BotController.personPartner (the skill
 *   rating never sets it)
 * @param {Object} [trace] - when given, trace.bid records the path the bid
 *   took (see note() above); bots never pass it
 */
function calculateOptimalBid(hand, trump, position, existingBids, handSize, memory, gameContext, personality = 'mary', partnerHistory = [], trace) {
    const evaluation = evaluateHand(hand, trump, handSize);
    const noTrump = isNoTrump(trump);

    // --- Parse all existing bids ---
    const partnerPosition = getPartnerPosition(position);
    const partnerBidIndex = partnerPosition - 1;
    const partnerBid = existingBids[partnerBidIndex];
    const partnerBidValue = (partnerBid !== undefined && partnerBid !== null)
        ? (BID_RANKS[partnerBid] || 0)
        : null;

    const opponentPositions = getOpponentPositions(position);

    let opponentTotalBid = 0;
    let opponentBidCount = 0;
    let opponentBored = false;
    let highestBore = null;
    let highestBorePosition = null;
    let oppNumericBid = false;     // an opponent bid a number > 0

    for (let i = 0; i < 4; i++) {
        const bid = existingBids[i];
        if (bid === undefined || bid === null) continue;
        const bidValue = BID_RANKS[bid] || 0;
        const bidPosition = i + 1;
        const isBoreBid = ['B', '2B', '3B', '4B'].includes(bid);

        if (!isBoreBid && bidValue > 0) {
            if (opponentPositions.includes(bidPosition)) oppNumericBid = true;
        }

        if (opponentPositions.includes(bidPosition)) {
            // Bores carry BID_RANKS values 13-16; keep them out of trick math
            opponentTotalBid += isBoreBid ? 0 : bidValue;
            opponentBidCount++;
        }

        if (isBoreBid) {
            if (!highestBore || BID_RANKS[bid] > BID_RANKS[highestBore]) {
                highestBore = bid;
                highestBorePosition = bidPosition;
            }
            if (opponentPositions.includes(bidPosition)) opponentBored = true;
        }
    }

    // --- Game-level score awareness ---
    let riskAdjustment = 0; // positive = more aggressive, negative = more conservative
    if (gameContext) {
        const progress = getGameProgress(gameContext.currentHandSize);
        const scoreDiff = gameContext.teamScore - gameContext.oppScore;

        if (progress >= 0.7) {
            // Late game
            if (scoreDiff < -30) riskAdjustment = 1;      // Behind: bid more aggressively
            else if (scoreDiff > 30) riskAdjustment = -1;  // Ahead: protect the lead
        }
    }

    const tb = trace ? bidTrace(trace) : null;
    if (tb) {
        tb.partnerBid = partnerBidValue;
        tb.riskAdjustment = riskAdjustment;
        tb.highestBore = highestBore;
    }

    // --- BORE DECISIONS (check before normal bidding) ---
    const boreBid = decideBore(hand, trump, handSize, evaluation, existingBids, position, {
        highestBore, highestBorePosition, opponentBored, oppNumericBid
    }, trace);
    if (boreBid) return boreBid;

    // Certain winners (top jokers / trump in an unbroken run from the HI
    // joker) are never underbid. The fitted per-card values average the LO
    // joker / trump A over hands that lack the cards above them, so EV bid one
    // under a lock on ~0.03% of 3+ card hands (both jokers on 3 cards, first
    // to bid: 1). Bidding first, the floor is our own bid (partner then bids
    // on top of an honest number). Partner already bid: the floor is the TEAM
    // bid, because partner's winners can fall on the same trick as ours
    // (raising our own bid there lost points on 2-card hands, where the old
    // rules trim us under a partner's bid on purpose). Applied before the
    // team cap; hands with a bore out keep their rules.
    const lockedFloor = highestBore ? 0
        : Math.max(0, countLockedWinners(hand, trump) - (partnerBidValue || 0));
    if (tb) tb.lockedFloor = lockedFloor;

    // --- EXPECTED-VALUE BIDDING (2+ cards, no bore on the table) ---
    if (handSize >= EV_MIN_HAND_SIZE && !highestBore) {
        const ownMean = estimateOwnTricks(hand, trump, handSize, opponentTotalBid, opponentBidCount);
        let partnerOver = PARTNER_OVER[handSize][partnerBidValue === null ? 'second' : 'first'];
        if (partnerBidValue !== null && gameContext && gameContext.personPartner) partnerOver = personPartnerOver(handSize);
        // Zach reads his partner from what they actually did instead of the
        // population average (shrunk toward it while the history is short)
        if (getBidStyle(personality) === 'adaptive' && partnerHistory.length >= 3) {
            const observed = partnerHistory.reduce((s, h) => s + (h.tricks - h.bid), 0) / partnerHistory.length;
            const k = partnerHistory.length;
            partnerOver = (observed * k + partnerOver * 3) / (k + 3);
        }
        // Last to bid over three zeros: our 0 redeals the hand
        const zeroRedeals = partnerBidValue === 0 && opponentBidCount === 2 && opponentTotalBid === 0;
        const evs = bidExpectedValues(ownMean, handSize, partnerBidValue, partnerOver, zeroRedeals, noTrump);

        // Late game: behind, take the highest near-best bid (variance is
        // worth points); ahead, the lowest
        let bid = pickBidFromEV(evs, riskAdjustment, EV_TUNING.riskTolerance);
        if (tb) {
            tb.path = 'ev';
            tb.ownMean = ownMean;
            tb.partnerOver = partnerOver;
            tb.zeroRedeals = zeroRedeals;
            tb.evs = evs.slice();
            tb.best = pickBidFromEV(evs);
            tb.picked = bid;
        }
        bid = applyBidModifier(bid, personality, evaluation, handSize, partnerHistory, evs);
        if (tb) tb.modified = bid;
        bid = Math.max(bid, lockedFloor);
        if (tb) tb.floored = bid > tb.modified;
        if (partnerBidValue !== null) {
            const before = bid;
            bid = Math.min(bid, Math.max(0, handSize - partnerBidValue));
            if (tb) tb.capped = bid < before;
        } else if (tb) {
            tb.capped = false;
        }
        return String(Math.max(0, Math.min(bid, handSize)));
    }

    // --- RULE-BASED BIDDING (1-card hands, and any hand with a bore out) ---

    // Conservative rounding: floor instead of round. The set penalty
    // (-10/trick) dwarfs the overtrick payoff (+1/trick); sim-tested against
    // +0.2/+0.45 offsets — same win rate, materially fewer sets.
    let bid = Math.floor(evaluation.points);
    if (tb) {
        tb.path = 'rule';
        tb.rule = [];
        tb.points = evaluation.points;
    }

    // No extra first-bidder discount: the pessimistic evaluation plus floor()
    // already price in the uncertainty — stacking a further -1 triple-counts
    // it (sim-tested: the discount cost ~1.2% win rate).

    // Cap at hand size
    bid = Math.min(bid, handSize);

    // --- Small hand special logic ---
    if (handSize === 1) {
        if (evaluation.hasHighJoker || evaluation.hasLowJoker || evaluation.hasTrumpAce) {
            bid = 1;
            if (tb) tb.rule.push('oneCard.top');
        } else if (noTrump && (hand[0].rank === 'A' || hand[0].rank === 'K')) {
            // No-trump: an Ace (or King) can't be ruffed and we lead as the
            // highest bidder — near-certain winner
            bid = 1;
            if (tb) tb.rule.push('oneCard.noTrumpHigh');
        } else if (!noTrump &&
            (hand[0].suit === trump.suit || hand[0].suit === 'joker') &&
            RANK_VALUES[hand[0].rank] >= RANK_VALUES['7']) {
            // High trump is a likely winner even into an unknown field
            bid = 1;
            if (tb) tb.rule.push('oneCard.highTrump');
        } else {
            bid = 0;
            if (tb) tb.rule.push('oneCard.low');
        }
    } else if (handSize === 2) {
        if (noTrump) {
            // Nothing can be ruffed: jokers and aces are near-certain winners
            let winners = 0;
            for (const c of hand) {
                if (c.rank === 'HI' || c.rank === 'LO' || c.rank === 'A') winners++;
            }
            bid = Math.min(winners, 2);
            if (tb) { tb.rule.push('twoCard'); tb.winners = winners; }
        } else {
            let winners = 0;
            let trumps = 0;
            for (const c of hand) {
                const isTrumpCard = c.suit === 'joker' || c.suit === trump.suit;
                if (isTrumpCard) trumps++;
                if (c.rank === 'HI' || c.rank === 'LO') winners++;
                else if (isTrumpCard && RANK_VALUES[c.rank] >= RANK_VALUES['Q']) winners++;
            }
            // Two trump cards: the higher one usually scores a trick
            if (winners === 0 && trumps === 2) winners = 1;
            bid = Math.min(winners, 2);
            if (tb) { tb.rule.push('twoCard'); tb.winners = winners; }
        }
    } else if (handSize <= 4) {
        // Cap at trump-based estimate for small hands
        const trumpBidCap = Math.ceil(evaluation.trumpCount * 0.75) +
            (evaluation.hasHighJoker ? 1 : 0) +
            (evaluation.hasLowJoker ? 1 : 0);
        const before = bid;
        bid = Math.min(bid, trumpBidCap, handSize);
        if (tb && bid < before) { tb.rule.push('smallCap'); tb.trumpBidCap = trumpBidCap; }
    }

    // --- Partner bid coordination ---
    if (partnerBidValue !== null) {
        const combinedBid = bid + partnerBidValue;
        if (combinedBid > handSize) {
            bid = Math.max(0, handSize - partnerBidValue);
            if (tb) tb.rule.push('partnerCap');
        }
    }

    // --- Opponent bid adjustments ---
    if (opponentBidCount === 2 && opponentTotalBid >= handSize * 0.6) {
        const before = bid;
        bid = Math.max(0, bid - 1);
        if (tb && bid < before) { tb.rule.push('oppHeavy'); tb.oppBidTotal = opponentTotalBid; }
    }

    // An opponent bored: either they sweep (we're set regardless of our bid)
    // or we take a trick and set them. Keep our own bid minimal.
    if (opponentBored) {
        bid = Math.min(bid, 1);
        if (tb) tb.rule.push('oppBored');
    }

    if (partnerBidValue !== null && partnerBidValue >= Math.ceil(handSize * 0.5)) {
        const before = bid;
        bid = Math.min(bid, Math.max(0, handSize - partnerBidValue - 1));
        if (tb && bid < before) tb.rule.push('partnerBig');
    }

    // --- Game-level score adjustment ---
    if (riskAdjustment > 0 && bid < handSize) {
        // Behind late: slightly more aggressive
        // Only bump up if evaluation is close to next integer
        if (evaluation.points - bid >= 0.4) {
            bid = Math.min(bid + 1, handSize);
            if (tb) tb.rule.push('late');
        }
    } else if (riskAdjustment < 0 && bid > 0) {
        // Ahead late: slightly more conservative
        if (evaluation.points - bid < 0.3) {
            bid = Math.max(0, bid - 1);
            if (tb) tb.rule.push('late');
        }
    }

    bid = Math.max(0, bid);

    // Apply personality-specific bid modifier
    if (tb) tb.picked = bid;
    bid = applyBidModifier(bid, personality, evaluation, handSize, partnerHistory);
    if (tb) tb.modified = bid;
    bid = Math.max(bid, lockedFloor);
    if (tb) tb.floored = bid > tb.modified;

    // Personality adjustments must still respect the combined-bid cap — a
    // team bid above hand size is unmakeable — and the opponent-bore cap
    const beforeCaps = bid;
    if (partnerBidValue !== null) {
        bid = Math.min(bid, Math.max(0, handSize - partnerBidValue));
    }
    if (opponentBored) {
        bid = Math.min(bid, 1);
    }
    bid = Math.max(0, Math.min(bid, handSize));
    if (tb) tb.capped = bid < beforeCaps;

    return String(bid);
}

/**
 * Apply personality-specific bid modification after base (Mary) calculation.
 * @param {number} baseBid - Mary's calculated bid
 * @param {string} personality - Bot personality key
 * @param {Object} evaluation - Hand evaluation from evaluateHand()
 * @param {number} handSize - Cards per player
 * @param {Array} partnerHistory - Zach's partner tracking [{ bid, tricks }]
 * @param {Array|null} evs - Expected score per bid (EV bidding, 2+ cards). When
 *   given, Sharon and Danny lean along the EV curve instead of the
 *   trick-fraction rules below, and Zach's adjustment is already in the curve.
 * @returns {number} - Modified bid
 */
function applyBidModifier(baseBid, personality, evaluation, handSize, partnerHistory, evs = null) {
    let bid = baseBid;

    if (evs) {
        switch (getBidStyle(personality)) {
            case 'conservative':
                // Sharon takes the lowest bid within a few points of the best
                return Math.min(bid, pickBidFromEV(evs, -1, EV_TUNING.personalityTolerance));
            case 'calculated-aggressive':
                // Danny takes the highest bid within a few points of the best
                return Math.max(bid, pickBidFromEV(evs, 1, EV_TUNING.personalityTolerance));
            case 'overconfident':
                if (Math.random() < 0.10) bid = Math.min(baseBid + 1, handSize);
                return bid;
            default:
                return bid;
        }
    }

    switch (getBidStyle(personality)) {
        case 'conservative':
            // Sharon trims big bids by one: banks the safety, forfeits ~9
            // points of upside on hands she'd usually make anyway
            if (bid >= 3) {
                bid = bid - 1;
            }
            break;

        case 'calculated-aggressive':
            // Danny rounds up bids that just missed the next trick.
            // But don't override small-hand special logic: a 0 bid on ≤4 cards
            // means the hand genuinely lacks trick-taking power
            if (evaluation.points - baseBid >= 0.85) {
                if (baseBid === 0 && handSize <= 4) break;
                bid = Math.min(baseBid + 1, handSize);
            }
            break;

        case 'overconfident':
            // Mike misjudges his hand now and then
            if (Math.random() < 0.10) {
                bid = Math.min(baseBid + 1, handSize);
            }
            break;

        case 'adaptive': {
            // Zach compensates for his partner's observed bid error. The
            // deadband is asymmetric because well-calibrated partners run
            // ~+0.5-1 tricks over their bid by design (conservative floor
            // rounding) — only a clearly larger surplus means sandbagging.
            if (partnerHistory.length >= 3) {
                const totalError = partnerHistory.reduce((sum, h) => sum + (h.tricks - h.bid), 0);
                const avgError = totalError / partnerHistory.length;

                if (avgError < -0.5) {
                    // Partner overbids (gets set) - compensate down
                    bid = Math.max(0, bid - 1);
                } else if (avgError > 1.5) {
                    // Partner sandbags heavily - pick up the slack when the
                    // hand supports it
                    if (evaluation.points - baseBid >= 0.5) {
                        bid = Math.min(bid + 1, handSize);
                    }
                }
            }
            break;
        }

        // 'neutral' (Mary) and default: no modification
    }

    return bid;
}

/**
 * Get all legal cards from hand
 */
function getLegalCards(hand, leadCard, isLeading, trump, trumpBroken, position, leadPosition) {
    return hand.filter(card => {
        const remainingHand = hand.filter(c => c !== card);
        return isLegalMove(card, remainingHand, leadCard || card, isLeading, trump, trumpBroken, position, leadPosition || position);
    });
}

/**
 * Check if a card can beat the current winning card
 */
function canBeatCard(card, winningCard, leadCard, trump) {
    const cardIsTrump = card.suit === trump.suit || card.suit === 'joker';
    const winningIsTrump = winningCard.suit === trump.suit || winningCard.suit === 'joker';
    const cardSuit = card.suit === 'joker' ? trump.suit : card.suit;
    const winningSuit = winningCard.suit === 'joker' ? trump.suit : winningCard.suit;
    const leadSuit = leadCard.suit === 'joker' ? trump.suit : leadCard.suit;

    if (cardIsTrump && !winningIsTrump) return true;
    if (cardIsTrump && winningIsTrump) return RANK_VALUES[card.rank] > RANK_VALUES[winningCard.rank];
    if (cardSuit === leadSuit && winningSuit === leadSuit) return RANK_VALUES[card.rank] > RANK_VALUES[winningCard.rank];
    return false;
}

/**
 * Find the current winning card and position in a partial trick
 */
function getCurrentWinner(playedCards, leadPosition, trump) {
    let winnerPosition = leadPosition;
    let winnerCard = playedCards[leadPosition - 1];

    for (let i = 0; i < 4; i++) {
        if (playedCards[i] && i !== leadPosition - 1) {
            if (canBeatCard(playedCards[i], winnerCard, playedCards[leadPosition - 1], trump)) {
                winnerCard = playedCards[i];
                winnerPosition = i + 1;
            }
        }
    }

    return { card: winnerCard, position: winnerPosition };
}

/**
 * Pick which of several trick-winning cards to actually play.
 * Always prefers the cheapest BOSS winner (a card nothing left in unseen
 * hands can beat — secure AND cheap). With no boss available: highest
 * winner when securing matters, lowest when it doesn't. HI joker is held
 * back whenever an alternative does the job.
 */
function pickWinner(winners, hand, memory, trump, winningCard, secure) {
    const asc = [...winners].sort((a, b) => RANK_VALUES[a.rank] - RANK_VALUES[b.rank]);
    const isHi = (c) => c.rank === 'HI' && c.suit === 'joker';

    // Cheapest non-HI boss: secure AND cheap
    const nonHiBoss = asc.filter(c => !isHi(c) && countHigherUnseen(c, hand, memory, trump) === 0);
    if (nonHiBoss.length > 0) return nonHiBoss[0];

    // HI is always boss but too valuable to spend while alternatives exist —
    // bestWithoutHiJoker arbitrates the exceptions
    if (asc.length === 1) return asc[0];
    if (secure) {
        const desc = [...winners].sort((a, b) => RANK_VALUES[b.rank] - RANK_VALUES[a.rank]);
        return bestWithoutHiJoker(desc, winningCard, trump);
    }
    return asc[0];
}

/**
 * note() for a pick among winners: `sureCode` when nothing unseen outranks
 * the card (it is boss), `fightCode` otherwise. Traced calls only.
 */
function noteWinner(trace, sureCode, fightCode, card, hand, memory, trump) {
    if (!trace) return card;
    const higherUnseen = countHigherUnseen(card, hand, memory, trump);
    return note(trace, higherUnseen === 0 ? sureCode : fightCode, card, { higherUnseen });
}

/**
 * Select optimal card when leading
 * @param {Object|null} contract - From getContractState(); null = contract-blind
 * @param {Object} [trace] - when given, trace.path records the codes (note())
 */
function selectLead(hand, trump, trumpBroken, gameState, memory, handSize, contract, trace) {
    const legalCards = getLegalCards(hand, null, true, trump, trumpBroken, gameState.position, gameState.position);

    if (legalCards.length === 1) return note(trace, 'L.only', legalCards[0]);

    const noTrump = isNoTrump(trump);
    const opponentVoids = getOpponentVoidSuits(memory, gameState.position, trump);
    const partnerVoids = getPartnerVoidSuits(memory, gameState.position, trump);
    const effort = contract ? contract.effort : 'normal';
    const opponents = getOpponentPositions(gameState.position);
    const T = PLAY_TUNING;
    const view = memory ? buildCardView(hand, memory, trump) : null;
    const partnerPos = getPartnerPosition(gameState.position);
    // An opponent's known void only matters while they still have trump to ruff with
    const oppCanRuff = (o, suit) => opponentVoids.has(`${o}:${suit}`) &&
        !(view && T.leadVoidInference && view.trumpOut(o));

    const legalTrump = legalCards.filter(c => c.suit === 'joker' || (!noTrump && c.suit === trump.suit));
    const legalOffsuit = legalCards.filter(c => c.suit !== 'joker' && (noTrump || c.suit !== trump.suit));
    // "Safe" boss: nothing outranks it AND no known-void opponent can ruff it
    // (in no-trump, ruffs stay possible until the live joker is accounted for)
    const ruffersExist = !noTrump || countLiveJokersOutside(hand, memory, trump) > 0;
    const safeBossOffsuit = legalOffsuit.filter(c =>
        countHigherUnseen(c, hand, memory, trump) === 0 &&
        (!ruffersExist || !opponents.some(o => oppCanRuff(o, c.suit))));

    // --- Maximum effort (live bore / must-win-every-trick): lead raw strength ---
    if (effort === 'max') {
        const hiJoker = legalCards.find(c => c.rank === 'HI');
        if (hiJoker) return note(trace, 'L.maxHi', hiJoker);
        const bossTrump = legalTrump
            .filter(c => countHigherUnseen(c, hand, memory, trump) === 0)
            .sort((a, b) => RANK_VALUES[b.rank] - RANK_VALUES[a.rank])[0];
        if (bossTrump) return note(trace, 'L.maxBossTrump', bossTrump);
        if (safeBossOffsuit.length > 0) return note(trace, 'L.maxCashBoss', safeBossOffsuit[0]);
        if (legalTrump.length > 0) {
            return note(trace, 'L.maxTrump', legalTrump.sort((a, b) => RANK_VALUES[b.rank] - RANK_VALUES[a.rank])[0]);
        }
        return note(trace, 'L.maxHigh', legalCards.sort((a, b) => RANK_VALUES[b.rank] - RANK_VALUES[a.rank])[0]);
    }

    // Opponents can still hold trump (otherwise drawing it only strips partner)
    const oppsHoldTrump = !view || !opponents.every(o => view.trumpOut(o));

    // --- A boss trump below the HI joker (the LO joker, or the top trump
    // left) is a sure trick that also pulls two opposing trump: lead it
    // first and keep the HI joker's forcing lead for later ---
    if (T.leadBossTrump && view && oppsHoldTrump) {
        const bossTrump = legalTrump
            .filter(c => c.rank !== 'HI' && (countHigherUnseen(c, hand, memory, trump) === 0 ||
                (T.effBossTrump && !opponents.some(o => view.canBeatTrump(o, c)))))
            .sort((a, b) => RANK_VALUES[b.rank] - RANK_VALUES[a.rank])[0];
        if (bossTrump) {
            return note(trace, 'L.bossTrump', bossTrump,
                trace && { higherUnseen: countHigherUnseen(bossTrump, hand, memory, trump) });
        }
    }

    // --- Only ±1 overtricks left: cash sure winners while we have the lead ---
    if (effort === 'cheap' && safeBossOffsuit.length > 0) {
        return note(trace, 'L.cashBoss', safeBossOffsuit[0], trace && { cheap: true });
    }

    // 1. Lead HI joker when we have it (draws out opponent trump)
    const highJoker = legalCards.find(c => c.rank === 'HI');
    if (highJoker) return note(trace, 'L.hiJoker', highJoker);

    // --- Long trump with no boss among them: lead the lowest to draw the
    // opponents' trump (ours outlast theirs) ---
    if (T.leadLowTrump && view && oppsHoldTrump && legalOffsuit.length > 0 &&
        legalTrump.length >= T.leadLowTrumpMin &&
        !legalTrump.some(c => countHigherUnseen(c, hand, memory, trump) === 0)) {
        return note(trace, 'L.lowTrump', legalTrump.sort((a, b) => RANK_VALUES[a.rank] - RANK_VALUES[b.rank])[0],
            trace && { trumps: legalTrump.length });
    }

    // --- Cash an established off-suit winner nobody can ruff ---
    if (T.cashBossOffsuit && safeBossOffsuit.length > 0) return note(trace, 'L.cashBoss', safeBossOffsuit[0]);

    // 2. Group by suit
    const bySuit = { spades: [], hearts: [], diamonds: [], clubs: [] };
    const trumpSuitCards = [];
    for (const card of legalCards) {
        if (card.suit === 'joker' || (!noTrump && card.suit === trump.suit)) {
            trumpSuitCards.push(card);
        } else if (card.suit !== 'joker') {
            bySuit[card.suit].push(card);
        }
    }

    // 3. Score each off-suit for leading
    let bestSuit = null;
    let bestScore = -Infinity;
    // Traced only: each suit's score and the terms it came from
    const scores = trace ? {} : null;

    for (const [suit, cards] of Object.entries(bySuit)) {
        if (cards.length === 0) continue;
        if (!noTrump && suit === trump.suit) continue;

        let score = 0;

        // Prefer suits partner is void in (they can trump in), while
        // partner still has trump to do it with
        if (partnerVoids.has(suit) &&
            !(view && T.leadVoidInference && view.trumpOut(partnerPos))) score += 10;

        // Avoid suits opponents are void in (and can still ruff)
        if (oppCanRuff(opponents[0], suit)) score -= 5;
        if (oppCanRuff(opponents[1], suit)) score -= 5;

        // Prefer suits where we have Ace (guaranteed trick)
        const hasAce = cards.some(c => c.rank === 'A');
        if (hasAce) score += 8;

        // Prefer shorter suits (opponents less likely void, voids us faster)
        score += (5 - cards.length);

        // A suit an opponent chose to lead is one they are short or strong in
        if (view && T.oppLedPenalty && opponents.some(o => view.ledBy[suit].has(o))) {
            score -= T.oppLedPenalty;
        }

        // Penalize suits with unprotected King on large hands
        const hasKing = cards.some(c => c.rank === 'K');
        if (hasKing && !hasAce && handSize >= 8 && memory && !memory.acesPlayed[suit]) {
            score -= 3;
        }

        if (scores) {
            scores[suit] = {
                score,
                partnerVoid: partnerVoids.has(suit) && !(view && T.leadVoidInference && view.trumpOut(partnerPos)),
                oppRuff: opponents.filter(o => oppCanRuff(o, suit)),
                hasAce,
                length: cards.length,
                oppLed: !!(view && T.oppLedPenalty && opponents.some(o => view.ledBy[suit].has(o))),
                unguardedKing: hasKing && !hasAce && handSize >= 8 && !!memory && !memory.acesPlayed[suit]
            };
        }

        if (score > bestScore) {
            bestScore = score;
            bestSuit = suit;
        }
    }

    if (bestSuit && bySuit[bestSuit].length > 0) {
        if (scores) note(trace, 'L.suit', undefined, { suit: bestSuit, ...scores[bestSuit], scores });
        const sorted = bySuit[bestSuit].sort((a, b) => RANK_VALUES[b.rank] - RANK_VALUES[a.rank]);

        // Lead Ace if we have it
        const ace = sorted.find(c => c.rank === 'A');
        if (ace) return note(trace, 'L.suitAce', ace);

        // Lead King only if Ace has been played (or small hand where Ace may not be dealt)
        const king = sorted.find(c => c.rank === 'K');
        if (king) {
            const aceIsGone = (memory && memory.acesPlayed[bestSuit]) || handSize <= 4;
            if (aceIsGone) {
                return note(trace, 'L.suitKing', king,
                    trace && { acePlayed: !!(memory && memory.acesPlayed[bestSuit]) });
            }
        }

        // Lead low from the suit
        return note(trace, 'L.suitLow', sorted[sorted.length - 1]);
    }

    // Only have trump: lead low trump
    if (trumpSuitCards.length > 0) {
        return note(trace, 'L.onlyTrump', trumpSuitCards.sort((a, b) => RANK_VALUES[a.rank] - RANK_VALUES[b.rank])[0]);
    }

    // Fallback
    return note(trace, 'L.fallback', legalCards.sort((a, b) => RANK_VALUES[a.rank] - RANK_VALUES[b.rank])[0]);
}

/**
 * Select optimal card when following
 * @param {Object|null} contract - From getContractState(); null = contract-blind
 * @param {string} [playStyle] - Personality play style (see personalities.js);
 *   styles never apply at 'max' effort — flavor must not bust a live bore
 * @param {Object} [trace] - when given, trace.path records the codes (note())
 */
function selectFollow(hand, playedCards, leadCard, leadPosition, trump, trumpBroken, position, memory, handSize, contract, playStyle = 'balanced', trace) {
    const legalCards = getLegalCards(hand, leadCard, false, trump, trumpBroken, position, leadPosition);

    if (legalCards.length === 1) return note(trace, 'F.only', legalCards[0]);

    const partnerPosition = getPartnerPosition(position);
    const { card: winningCard, position: winnerPosition } = getCurrentWinner(playedCards, leadPosition, trump);
    const partnerIsWinning = winnerPosition === partnerPosition;
    const partnerHasPlayed = playedCards[partnerPosition - 1] != null;
    const effort = contract ? contract.effort : 'normal';

    const leadSuit = leadCard.suit === 'joker' ? trump.suit : leadCard.suit;

    // Check if we can follow suit
    const followCards = legalCards.filter(c => {
        const suit = c.suit === 'joker' ? trump.suit : c.suit;
        return suit === leadSuit;
    });

    const canFollow = followCards.length > 0;

    const opponentsRemain = hasOpponentsAfterMe(playedCards, position);

    const effortIsMax = effort === 'max';
    const T = PLAY_TUNING;
    const view = memory ? buildCardView(hand, memory, trump) : null;
    const oppsBehind = getOpponentPositions(position).filter(p => playedCards[p - 1] == null);

    if (canFollow) {
        // We can follow suit
        if (partnerIsWinning && partnerHasPlayed) {
            const partnerVulnerable = isWinVulnerable(winningCard, leadCard, trump, memory, playedCards, position, hand);

            // Mike sometimes overtakes a partner who is winning just fine
            if (playStyle === 'erratic' && !effortIsMax && !partnerVulnerable && Math.random() < 0.12) {
                const higherCards = followCards.filter(c => canBeatCard(c, winningCard, leadCard, trump));
                if (higherCards.length > 0) {
                    return note(trace, 'F.erraticOvertake', pickWinner(higherCards, hand, memory, trump, winningCard, true));
                }
            }

            // If opponents still play after us and partner's win is vulnerable, overtake it
            if (opponentsRemain && partnerVulnerable) {
                const higherCards = followCards.filter(c => canBeatCard(c, winningCard, leadCard, trump));
                if (higherCards.length > 0) {
                    return noteWinner(trace, 'F.overtake', 'F.overtakeFight',
                        pickWinner(higherCards, hand, memory, trump, winningCard, true), hand, memory, trump);
                }
            }
            // Partner's win is good, or we can't beat it — play low
            return note(trace, 'F.partnerWinsLow', followCards.sort((a, b) => RANK_VALUES[a.rank] - RANK_VALUES[b.rank])[0],
                trace && { partnerCard: winningCard, partnerVulnerable, opponentsRemain });
        }

        // Try to win
        const winners = followCards.filter(c => canBeatCard(c, winningCard, leadCard, trump));
        if (winners.length > 0) {
            if (opponentsRemain) {
                // Sharon won't spend honors on a contested trick — she ducks
                // unless she holds a sure (boss) winner
                if (playStyle === 'hoarding' && !effortIsMax) {
                    const sureWinners = winners.filter(c =>
                        !(c.rank === 'HI' && c.suit === 'joker') &&
                        countHigherUnseen(c, hand, memory, trump) === 0);
                    if (sureWinners.length === 0) {
                        return note(trace, 'F.hoardDuck', followCards.sort((a, b) => RANK_VALUES[a.rank] - RANK_VALUES[b.rank])[0]);
                    }
                }
                // Danny reaches straight for the big card a cheaper winner
                // would have held with
                if (playStyle === 'flashy' && !effortIsMax) {
                    const desc = [...winners].sort((a, b) => RANK_VALUES[b.rank] - RANK_VALUES[a.rank]);
                    return note(trace, 'F.flashyWin', bestWithoutHiJoker(desc, winningCard, trump));
                }
                // Cheapest boss winner when we have one, else highest to fight
                // for the trick (HI joker preserved when alternatives exist)
                return noteWinner(trace, 'F.winSure', 'F.winFight',
                    pickWinner(winners, hand, memory, trump, winningCard, true), hand, memory, trump);
            }

            // No opponents remain — the lowest winner always holds the trick
            return note(trace, 'F.lastLowestWin', winners.sort((a, b) => RANK_VALUES[a.rank] - RANK_VALUES[b.rank])[0],
                trace && { winningCard });
        }

        // Can't win - play lowest
        return note(trace, 'F.cantWin', followCards.sort((a, b) => RANK_VALUES[a.rank] - RANK_VALUES[b.rank])[0],
            trace && { winningCard, winnerPosition });
    }

    // We're void in lead suit
    const trumpCards = legalCards.filter(c => c.suit === trump.suit || c.suit === 'joker');
    const nonTrumpCards = legalCards.filter(c => c.suit !== trump.suit && c.suit !== 'joker');

    if (partnerIsWinning && partnerHasPlayed) {
        // When sweeping is mandatory, secure a vulnerable partner win with trump
        if (effort === 'max' && opponentsRemain && trumpCards.length > 0 &&
            isWinVulnerable(winningCard, leadCard, trump, memory, playedCards, position, hand)) {
            const winningIsTrump = winningCard.suit === trump.suit || winningCard.suit === 'joker';
            const candidates = winningIsTrump
                ? trumpCards.filter(c => RANK_VALUES[c.rank] > RANK_VALUES[winningCard.rank])
                : trumpCards;
            if (candidates.length > 0) {
                return note(trace, 'F.ruffMaxPartner', pickWinner(candidates, hand, memory, trump, winningCard, true),
                    trace && { partnerCard: winningCard });
            }
        }
        // Partner's non-trump winner is shaky (J or lower, a higher card
        // of the suit is still out) and the opponent behind is not known
        // to be ruffing: a low ruff secures the trick
        if (T.ruffForPartner && view && opponentsRemain && trumpCards.length > 0 && nonTrumpCards.length > 0 &&
            (T.ruffForPartnerNoTrump || !isNoTrump(trump))) {
            const partnerOnTrump = winningCard.suit === trump.suit || winningCard.suit === 'joker';
            if (!partnerOnTrump && RANK_VALUES[winningCard.rank] <= T.ruffForPartnerMaxRank &&
                countHigherUnseen(winningCard, hand, memory, trump) > 0 &&
                !oppsBehind.some(o => view.isVoid(o, leadSuit))) {
                return note(trace, 'F.ruffForPartner', trumpCards.sort((a, b) => RANK_VALUES[a.rank] - RANK_VALUES[b.rank])[0],
                    trace && { partnerCard: winningCard, oppsBehind });
            }
        }
        // Partner winning - don't trump, just discard
        if (nonTrumpCards.length > 0) {
            if (trace) note(trace, 'D.partnerWins', undefined, { partnerCard: winningCard });
            return selectDiscard(nonTrumpCards, trump, trumpCards.length > 0, memory, hand, trace);
        }
        return note(trace, 'F.onlyTrumpLeft', trumpCards.sort((a, b) => RANK_VALUES[a.rank] - RANK_VALUES[b.rank])[0],
            trace && { partnerWinning: true });
    }

    // Opponent winning - try to trump
    if (trumpCards.length > 0) {
        const winningIsTrump = winningCard.suit === trump.suit || winningCard.suit === 'joker';
        const candidates = winningIsTrump
            ? trumpCards.filter(c => RANK_VALUES[c.rank] > RANK_VALUES[winningCard.rank])
            : trumpCards;

        if (candidates.length > 0) {
            if (opponentsRemain) {
                if (view) {
                    const asc = [...candidates].sort((a, b) => RANK_VALUES[a.rank] - RANK_VALUES[b.rank]);
                    const seat = playedCards.filter(c => c != null).length + 1;
                    if ((seat === 2 ? T.ruffLow2nd : T.ruffLow3rd)) {
                        // The cheapest trump no opponent behind can beat
                        const safe = asc.find(c => !oppsBehind.some(o => view.canBeatTrump(o, c)));
                        // 2nd seat with only the HI joker to ruff with:
                        // partner still plays, so keep its forcing lead and
                        // throw a loser instead (never when every trick is
                        // needed). Switched off: see PLAY_TUNING
                        if (seat === 2 && T.holdLoneHiRuff && asc[0].rank === 'HI' && !effortIsMax) {
                            const losers = nonTrumpCards.filter(c => countHigherUnseen(c, hand, memory, trump) > 0);
                            if (losers.length > 0) {
                                return note(trace, 'F.holdHi', losers.sort((a, b) => RANK_VALUES[a.rank] - RANK_VALUES[b.rank])[0]);
                            }
                        }
                        if (safe === asc[0]) return note(trace, 'F.ruffLowSafe', safe, trace && { oppsBehind });
                        // Partner still plays behind us and the 4th seat
                        // usually follows suit: a high ruff is mostly waste
                        if (seat === 2) return note(trace, 'F.ruffLow2nd', asc[0]);
                        if (!winningIsTrump) {
                            const o = oppsBehind[0];
                            if (!view.isVoid(o, leadSuit) && view.unseenInSuit[leadSuit] >= T.ruffLow3rdMinUnseen) {
                                return note(trace, 'F.ruffLow3rd', asc[0], trace && { oppBehind: o });
                            }
                        }
                        // Over-ruff threat: fall through to the secure pick
                    }
                }
                // Where the ruff does need to be high, Danny reaches for the
                // very top one (Mary takes the cheapest boss). His flashy
                // style no longer skips the low-ruff rules above.
                if (playStyle === 'flashy' && !effortIsMax) {
                    const desc = [...candidates].sort((a, b) => RANK_VALUES[b.rank] - RANK_VALUES[a.rank]);
                    return note(trace, 'F.flashyRuff', bestWithoutHiJoker(desc, winningCard, trump));
                }
                return noteWinner(trace, 'F.ruffSecure', 'F.ruffFight',
                    pickWinner(candidates, hand, memory, trump, winningCard, true), hand, memory, trump);
            }
            return note(trace, 'F.ruffLast', candidates.sort((a, b) => RANK_VALUES[a.rank] - RANK_VALUES[b.rank])[0],
                trace && { winningCard });
        }

        // Can't overtrump - discard
        if (nonTrumpCards.length > 0) {
            if (trace) note(trace, 'D.cantOvertrump', undefined, { winningCard, winnerPosition });
            return selectDiscard(nonTrumpCards, trump, true, memory, hand, trace);
        }
        return note(trace, 'F.underTrump', trumpCards.sort((a, b) => RANK_VALUES[a.rank] - RANK_VALUES[b.rank])[0],
            trace && { winningCard, winnerPosition });
    }

    // No trump available - discard
    if (trace) note(trace, 'D.noTrump', undefined, { winningCard, winnerPosition });
    return selectDiscard(legalCards, trump, false, memory, hand, trace);
}

/**
 * Select a card to discard (when we can't win)
 * @param {Array} cards - Available cards to discard from
 * @param {Object} trump - Trump card
 * @param {boolean} hasTrumpInHand - Whether bot holds any trump cards
 * @param {Object|null} [memory] - Card memory; enables boss-card protection
 * @param {Array} [fullHand] - Complete current hand (for boss detection)
 * @param {Object} [trace] - when given, trace.path records the codes (note())
 */
function selectDiscard(cards, trump, hasTrumpInHand, memory = null, fullHand = null, trace) {
    const nonTrump = cards.filter(c => c.suit !== trump.suit && c.suit !== 'joker');
    const pool = nonTrump.length > 0 ? nonTrump : cards;

    // A card is worth protecting if nothing left in unseen hands beats it
    // (established winner), or — without memory — if it's an Ace or King
    const isProtected = (c) => {
        if (memory && fullHand) return countHigherUnseen(c, fullHand, memory, trump) === 0;
        return c.rank === 'A' || c.rank === 'K';
    };

    if (!hasTrumpInHand) {
        // No trump = voiding is pointless. Keep suit coverage and winners,
        // dump the lowest unprotected card.
        const sorted = [...pool].sort((a, b) => RANK_VALUES[a.rank] - RANK_VALUES[b.rank]);
        const unprotected = sorted.find(c => !isProtected(c));
        return unprotected
            ? note(trace, 'D.lowest', unprotected, trace && { noTrump: true })
            : note(trace, 'D.allWinners', sorted[0]);
    }

    // Has trump - try to void shortest suit, but protect established winners
    const bySuit = {};
    for (const card of pool) {
        if (!bySuit[card.suit]) bySuit[card.suit] = [];
        bySuit[card.suit].push(card);
    }

    let shortestSuit = null;
    let shortestLength = Infinity;
    for (const [suit, suitCards] of Object.entries(bySuit)) {
        if (suitCards.length < shortestLength) {
            shortestLength = suitCards.length;
            shortestSuit = suit;
        }
    }

    if (shortestSuit) {
        const candidate = bySuit[shortestSuit]
            .sort((a, b) => RANK_VALUES[a.rank] - RANK_VALUES[b.rank])[0];

        // Don't slough a winner to complete a void - find a lower card elsewhere
        if (isProtected(candidate)) {
            const allSorted = [...pool]
                .sort((a, b) => RANK_VALUES[a.rank] - RANK_VALUES[b.rank]);
            const lowerCard = allSorted.find(c => !isProtected(c));
            if (lowerCard) return note(trace, 'D.keepWinner', lowerCard, trace && { kept: candidate });
            // Everything is a winner - discard the lowest-ranked one
            return note(trace, 'D.allWinners', allSorted[0]);
        }

        return note(trace, 'D.voidShortest', candidate, trace && { suit: shortestSuit, length: shortestLength });
    }

    return note(trace, 'D.lowest', pool.sort((a, b) => RANK_VALUES[a.rank] - RANK_VALUES[b.rank])[0]);
}

/**
 * Select optimal card to play
 * @param {Object|null} playContext - Contract state from BotController.buildPlayContext;
 *   null falls back to contract-blind tactics (used by older callers/tests)
 * @param {string} [personality] - Personality key; its playStyle flavors following
 * @param {Object} [opts] - for callers other than the bots (the /help
 *   explainer); bots never pass it, and without it nothing changes
 * @param {Object} [opts.trace] - filled with {contract, ruleCard, path, search}:
 *   path from the rule functions (note()), search = the search's stats
 *   ({detail: true, samples, nodes, cands, ruleIdx, totals, tricks, makes,
 *   sets}; see playSearch.searchCard) when the search ran
 * @param {Object} [opts.searchOptions] - overrides of SEARCH for this call
 *   ({maxCards: 0}: rules only)
 * @param {Function} [opts.onError] - (err, cardsInHand, handSize) for an
 *   error inside the search, in place of noteSearchError (which counts it in
 *   SEARCH.errors and logs it)
 * @param {number[][]|true} [opts.playOut] - the play-outs of the big hands
 *   (playOut.js): the values worked out ahead by evaluatePlayOut (the
 *   server's bots, playOutPool.js), or true to work them out here and now
 *   (tens of ms: the sim). Anything else plays the rule card there
 */
function selectOptimalCard(hand, playedCards, leadCard, leadPosition, trump, trumpBroken, position, memory, handSize, playContext = null, personality = 'mary', opts) {
    const trace = opts?.trace;
    const isLeading = !leadCard || playedCards.every(c => c === undefined || c === null);
    const contract = getContractState(playContext, position, handSize);
    if (trace) trace.contract = contract;

    const ruleCard = isLeading
        ? selectLead(hand, trump, trumpBroken, { position }, memory, handSize, contract, trace)
        : selectFollow(hand, playedCards, leadCard, leadPosition, trump, trumpBroken, position, memory, handSize, contract, getPlayStyle(personality), trace);
    if (trace) trace.ruleCard = ruleCard;

    // Small endings: sampled double-dummy search (playSearch.js) may replace
    // the rule-based card when it is clearly better; it returns null outside
    // its scope or when the bot's memory does not cover the whole hand
    const maxCards = opts?.searchOptions?.maxCards ?? SEARCH.maxCards;
    if (!ruleCard || !trump || hand.length < 2) return ruleCard;
    const playOut = opts?.playOut && playOutEligible(hand.length, handSize) ? opts.playOut : null;
    if (hand.length > maxCards && !playOut) return ruleCard;
    try {
        const legal = getLegalCards(hand, leadCard, isLeading, trump, trumpBroken, position, leadPosition);
        if (legal.length < 2 || !legal.includes(ruleCard)) return ruleCard;
        if (playOut) {
            // Early tricks of the 12- and 13-card hands: sampled play-outs
            const values = playOut === true
                ? evaluatePlayOut(hand, playedCards, leadCard, leadPosition, trump, trumpBroken, position, memory, handSize, playContext)
                : playOut;
            return pickPlayOut(values, legal, ruleCard) || ruleCard;
        }
        const found = searchCard({
            hand, legal, ruleCard, playedCards, leadPosition, trump, trumpBroken, position, memory, handSize, playContext,
            estimateTricks: (h) => estimateOwnTricks(h, trump, handSize),
            options: opts?.searchOptions,
            stats: trace ? (trace.search = { detail: true }) : undefined
        });
        return found || ruleCard;
    } catch (err) {
        // never let search break a play
        (opts?.onError ?? noteSearchError)(err, hand.length, handSize);
        return ruleCard;
    }
}

const RULES_ONLY = { searchOptions: { maxCards: 0 } };
const selectRuleCard = (...args) => selectOptimalCard(...args, 'mary', RULES_ONLY);

/**
 * The slow half of a big-hand play (playOut.playOutValues): what each legal
 * card is worth over the sampled deals, from plain data only, so it can run
 * in a worker (playOutPool.js) while the bot "thinks". Takes
 * selectOptimalCard's arguments up to playContext; the personality has no
 * part in it, and no Math.random is drawn.
 * @returns {number[][]|null} for selectOptimalCard's `opts.playOut`; null
 *   when there is nothing to work out (not such a play, one legal card, an
 *   unclear position)
 */
function evaluatePlayOut(hand, playedCards, leadCard, leadPosition, trump, trumpBroken, position, memory, handSize, playContext) {
    if (!trump || !playOutEligible(hand.length, handSize)) return null;
    const isLeading = !leadCard || playedCards.every(c => c === undefined || c === null);
    return playOutValues({
        hand,
        legal: getLegalCards(hand, leadCard, isLeading, trump, trumpBroken, position, leadPosition),
        playedCards, leadPosition, trump, trumpBroken, position, memory, handSize, playContext,
        estimateTricks: (h) => estimateOwnTricks(h, trump, handSize),
        selectRuleCard
    });
}

/**
 * Search errors: the rule card is played, SEARCH.errors counts every one
 * (sims and harnesses read it), and a warning goes to the server log for the
 * first one and then at most one per `intervalMs`, with how many were held
 * back in between. The warning names the error and the hand size, never a
 * card. `warn` replaces the server logger (the sim sends it to stderr); the
 * logger is loaded on the first warning only, so pure bot users (sims, the
 * pair harnesses) never load it. Nothing here reaches a decision.
 */
const SEARCH_ERROR_LOG = { intervalMs: 5 * 60 * 1000, lastAt: null, heldBack: 0, warn: null };

function noteSearchError(err, cards, handSize) {
    SEARCH.errors = (SEARCH.errors || 0) + 1;
    const log = SEARCH_ERROR_LOG;
    const now = Date.now();
    if (log.lastAt !== null && now - log.lastAt < log.intervalMs) {
        log.heldBack++;
        return;
    }
    const meta = {
        error: String((err && err.message) || err).slice(0, 200),
        where: String((err && err.stack) || '').split('\n').find(l => /^\s+at /.test(l))?.trim().slice(0, 200) || null,
        cardsInHand: cards,
        handSize,
        errors: SEARCH.errors,
        heldBack: log.heldBack
    };
    log.lastAt = now;
    log.heldBack = 0;
    try {
        const warn = log.warn || ((msg, m) => require('../../utils/logger').gameLogger.warn(msg, m));
        warn('Bot play search failed; played the rule card', meta);
    } catch (_) {
        // logging must never break a play either
    }
}

module.exports = {
    evaluateHand,
    calculateOptimalBid,
    getLegalCards,
    canBeatCard,
    getCurrentWinner,
    selectLead,
    selectFollow,
    selectDiscard,
    selectOptimalCard,
    evaluatePlayOut,
    // Exported for testing
    isNoTrump,
    getNonTrumpScale,
    getTrumpScale,
    getOpponentPositions,
    getOpponentVoidSuits,
    getPartnerVoidSuits,
    getGameProgress,
    applyBidModifier,
    hasOpponentsAfterMe,
    isWinVulnerable,
    bestWithoutHiJoker,
    countHigherUnseen,
    countLockedWinners,
    analyzeLeadSweep,
    decideBore,
    estimateOwnTricks,
    teamTrickDistribution,
    contractScore,
    bidExpectedValues,
    pickBidFromEV,
    EV_TUNING,
    BORE_TUNING,
    NEXT_BORE,
    getContractState,
    pickWinner,
    buildCardView,
    PLAY_TUNING,
    SEARCH_ERROR_LOG
};
