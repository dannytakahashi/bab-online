/**
 * The play history (owner 2026-11-28, the hand history viewer): every card
 * of a finished game, trick by trick, so a player can read a game back
 * ("which card was played by who in which trick"). With the scorecard's
 * rows (game/scorecard.js: trump, dealer, bids, tricks, points per hand)
 * it is the whole game.
 *
 * `game.playHistory` is the per-game tracker, written at five hooks:
 *   - noteBid / notePlay (GameState.applyBid / applyPlay: every bid and
 *     card, the player's socket and every bot): only WHO made the move, a
 *     mark when it was not the seat's human (a lazy, AFK, idle-replaced or
 *     resign bot, or the bid clock's timeout bid), so a bot's play is
 *     never read as the player's (owner: "keep track of mid game seat
 *     changes")
 *   - noteRedeal (gameHandlers.handlePostBid, both teams bid 0): the bids
 *     of the deal thrown away
 *   - noteTrick (gameHandlers.resumeTrick): the trick's lead, winner and
 *     four cards
 *   - noteHand (gameHandlers.scoreClassicHand, beside the scorecard's row):
 *     closes the hand
 * Each of them sits beside a write the game codec already saves, so the
 * tracker is SAVED with the game (persist/gameCodec, still v3, optional
 * both ways like the scorecard: a doc without it restores null and that
 * game keeps no history).
 *
 * The record (`gameRecords.plays`, profileHandlers.buildGameEndRecord) is
 * written only by `recordPlays`: a base game (never Get Your Bid) with no
 * NATIVE bot seat (owner: human games only; a game that started with four
 * people keeps its history when a seat was later taken by a lazy or resign
 * bot, and a /help-assisted game too) whose tracker saw every hand
 * completely. Otherwise nothing is written: a history is whole or absent.
 *
 * Stored compactly (about 1 KB a game), by position and never by name (so
 * an account rename, merge or deletion has nothing to rewrite here: the
 * names are the record's team lists):
 *   plays  {v: 1, hands: [hand]}            in play order
 *   hand   {n, t, bm?, rd?}
 *     n    handNo 1..13 (the scorecard row's)
 *     t    the tricks, 11 characters each: lead position, winning position,
 *          the four cards by position (1..4, two characters each), and one
 *          hex digit whose bit (position - 1) is set for a card the seat's
 *          human did not play
 *     bm   {<position>: 'b' | 't'}: a bid a bot made / the bid clock's
 *          timeout 0 (left out when every bid was the player's own)
 *     rd   the all-zero deals thrown away before this one, oldest first:
 *          [{b: [four bid strings], bm?}] (left out when none)
 *   card   rank then suit: '2'..'9', 'T', 'J', 'Q', 'K', 'A' and 'S', 'H',
 *          'D', 'C'; the jokers are 'XH' (HI) and 'XL' (LO)
 *
 * Pure: no emit, no Math.random, no await (it runs inside the turn).
 */

const V = 1;
const SEATS = 4;
const TRICK_LEN = 11;
const MAX_TRICKS = 13;
const MAX_REDEALS = 50;

const SUIT_CODE = { spades: 'S', hearts: 'H', diamonds: 'D', clubs: 'C' };
const CODE_SUIT = { S: 'spades', H: 'hearts', D: 'diamonds', C: 'clubs' };
const RANKS = ['2', '3', '4', '5', '6', '7', '8', '9', '10', 'J', 'Q', 'K', 'A'];
const BID_RE = /^(?:[0-9]|1[0-3]|[2-4]?B)$/;
const TRICK_RE = /^[1-4][1-4](?:[2-9TJQKA][SHDC]|X[HL]){4}[0-9a-f]$/;

/** A card's two characters, or null for anything that is not a card. */
function encodeCard(c) {
    if (!c || typeof c !== 'object') return null;
    if (c.suit === 'joker') return c.rank === 'HI' ? 'XH' : (c.rank === 'LO' ? 'XL' : null);
    const s = SUIT_CODE[c.suit];
    if (!s || !RANKS.includes(c.rank)) return null;
    return (c.rank === '10' ? 'T' : c.rank) + s;
}

function decodeCard(code) {
    if (code === 'XH') return { suit: 'joker', rank: 'HI' };
    if (code === 'XL') return { suit: 'joker', rank: 'LO' };
    const rank = code[0] === 'T' ? '10' : code[0];
    return { suit: CODE_SUIT[code[1]], rank };
}

const isPos = (p) => Number.isInteger(p) && p >= 1 && p <= SEATS;
const newCur = () => ({ tricks: [], bm: {}, pm: {}, rd: [] });

/** A new game's tracker. */
function newTrack() {
    return { v: V, hands: [], cur: newCur() };
}

function cleanMarks(m, allowed) {
    const out = {};
    if (!m || typeof m !== 'object' || Array.isArray(m)) return out;
    for (const p of [1, 2, 3, 4]) if (allowed.includes(m[p])) out[p] = m[p];
    return out;
}

function cleanRedeals(rd) {
    if (!Array.isArray(rd)) return [];
    return rd.filter((r) => r && Array.isArray(r.b) && r.b.length === SEATS && r.b.every((b) => typeof b === 'string' && BID_RE.test(b)))
        .slice(0, MAX_REDEALS)
        .map((r) => {
            const bm = cleanMarks(r.bm, ['b', 't']);
            return Object.keys(bm).length > 0 ? { b: [...r.b], bm } : { b: [...r.b] };
        });
}

const validTricks = (t) => typeof t === 'string' && t.length % TRICK_LEN === 0 && t.length <= TRICK_LEN * MAX_TRICKS
    && (t.match(/.{11}/g) || []).every((x) => TRICK_RE.test(x));

function cleanHand(h) {
    if (!h || typeof h !== 'object' || !Number.isInteger(h.n) || h.n < 1 || h.n > 13 || !validTricks(h.t) || h.t.length === 0) return null;
    const out = { n: h.n, t: h.t };
    const bm = cleanMarks(h.bm, ['b', 't']);
    if (Object.keys(bm).length > 0) out.bm = bm;
    const rd = cleanRedeals(h.rd);
    if (rd.length > 0) out.rd = rd;
    return out;
}

/** A saved tracker read back (persist): a well-formed one, else null (no history for that game). */
function normalizeTrack(v) {
    if (!v || typeof v !== 'object' || v.v !== V || !Array.isArray(v.hands) || !v.cur || typeof v.cur !== 'object') return null;
    const hands = v.hands.map(cleanHand);
    if (hands.some((h) => !h) || hands.length > 13) return null;
    const tricks = Array.isArray(v.cur.tricks) ? v.cur.tricks : null;
    if (!tricks || tricks.length > MAX_TRICKS || tricks.some((t) => typeof t !== 'string' || !TRICK_RE.test(t))) return null;
    return {
        v: V,
        hands,
        cur: { tricks: [...tricks], bm: cleanMarks(v.cur.bm, ['b', 't']), pm: cleanMarks(v.cur.pm, [1]), rd: cleanRedeals(v.cur.rd) },
    };
}

/** A bid was accepted: mark it when the seat's human did not make it. */
function noteBid(track, position, human, { auto = false } = {}) {
    if (!track || !isPos(position)) return;
    if (auto) track.cur.bm[position] = 't';
    else if (!human) track.cur.bm[position] = 'b';
    else delete track.cur.bm[position];
}

/** A card was accepted: mark it when the seat's human did not play it. */
function notePlay(track, position, human) {
    if (!track || !isPos(position)) return;
    if (human) delete track.cur.pm[position];
    else track.cur.pm[position] = 1;
}

/** Both teams bid 0: the deal is thrown away; keep its bids. */
function noteRedeal(track, playerBids) {
    if (!track) return;
    const b = [0, 1, 2, 3].map((i) => {
        const s = String(playerBids?.[i] ?? '0').toUpperCase();
        return BID_RE.test(s) ? s : '0';
    });
    const entry = { b };
    if (Object.keys(track.cur.bm).length > 0) entry.bm = { ...track.cur.bm };
    if (track.cur.rd.length < MAX_REDEALS) track.cur.rd.push(entry);
    track.cur.bm = {};
    track.cur.pm = {};
    track.cur.tricks = [];
}

/**
 * A trick was won.
 * @param {Object} o
 * @param {number} o.lead - the leading position
 * @param {number} o.winner - the winning position
 * @param {Object[]} o.cards - the four cards BY POSITION (game.playedCards)
 */
function noteTrick(track, { lead, winner, cards }) {
    if (!track) return;
    const codes = [0, 1, 2, 3].map((i) => encodeCard(cards?.[i]));
    if (!isPos(lead) || !isPos(winner) || codes.some((c) => !c) || track.cur.tricks.length >= MAX_TRICKS) {
        // A trick it cannot write: this game's history is not whole, so
        // there is none (recordPlays checks every hand's length)
        track.broken = true;
        track.cur.pm = {};
        return;
    }
    let mask = 0;
    for (const p of [1, 2, 3, 4]) if (track.cur.pm[p]) mask |= 1 << (p - 1);
    track.cur.tricks.push(`${lead}${winner}${codes.join('')}${mask.toString(16)}`);
    track.cur.pm = {};
}

/** The hand was scored: close it under its scorecard row's handNo. */
function noteHand(track, handNo) {
    if (!track) return;
    const hand = { n: handNo, t: track.cur.tricks.join('') };
    if (Object.keys(track.cur.bm).length > 0) hand.bm = { ...track.cur.bm };
    if (track.cur.rd.length > 0) hand.rd = track.cur.rd;
    track.cur = newCur();
    const at = track.hands.findIndex((h) => h.n === handNo);
    if (at === -1) track.hands.push(hand);
    else track.hands[at] = hand;
}

/**
 * The finished game's `plays` for its record, or null when it keeps none:
 * Get Your Bid, a native bot seat, no tracker, or a tracker that did not
 * see every hand of the scorecard whole (a game restored from a doc
 * without it, or through a release that drops it).
 */
function recordPlays(game) {
    const track = game?.playHistory;
    if (!track || track.broken || game.mode === 'gyb' || (game.seatCount || SEATS) !== SEATS) return null;
    const seats = typeof game.seatList === 'function' ? game.seatList() : [];
    if (seats.filter(Boolean).length !== SEATS || seats.some((s) => s && s.controller === 'bot')) return null;
    const rows = Array.isArray(game.scorecard) ? game.scorecard : [];
    const total = game.handStats?.totalHands;
    if (rows.length === 0 || rows.length !== total || track.hands.length !== rows.length) return null;
    const hands = [];
    for (const row of rows) {
        const hand = cleanHand(track.hands.find((h) => h.n === row.handNo));
        if (!hand || hand.t.length !== TRICK_LEN * row.handSize) return null;
        hands.push(hand);
    }
    return { v: V, hands };
}

/**
 * A record's `plays` as the history viewer's wire shape, or null when it
 * is not one this version reads. Per hand, in the stored order:
 *   {handNo, tricks: [{lead, winner, cards (by position - 1), auto
 *   (positions whose card the seat's human did not play)}], botBids,
 *   timeoutBids (positions), redeals: [{bids, botBids, timeoutBids}]}
 */
function decodePlays(plays) {
    if (!plays || typeof plays !== 'object' || plays.v !== V || !Array.isArray(plays.hands)) return null;
    const marked = (bm, mark) => [1, 2, 3, 4].filter((p) => bm?.[p] === mark);
    const out = [];
    for (const raw of plays.hands) {
        const h = cleanHand(raw);
        if (!h) return null;
        out.push({
            handNo: h.n,
            tricks: h.t.match(/.{11}/g).map((t) => {
                const mask = parseInt(t[10], 16);
                return {
                    lead: Number(t[0]),
                    winner: Number(t[1]),
                    cards: [0, 1, 2, 3].map((i) => decodeCard(t.slice(2 + i * 2, 4 + i * 2))),
                    auto: [1, 2, 3, 4].filter((p) => mask & (1 << (p - 1))),
                };
            }),
            botBids: marked(h.bm, 'b'),
            timeoutBids: marked(h.bm, 't'),
            redeals: (h.rd || []).map((r) => ({ bids: [...r.b], botBids: marked(r.bm, 'b'), timeoutBids: marked(r.bm, 't') })),
        });
    }
    return out;
}

module.exports = {
    newTrack, normalizeTrack, noteBid, notePlay, noteRedeal, noteTrick, noteHand,
    recordPlays, decodePlays, encodeCard, decodeCard, TRICK_LEN,
};
