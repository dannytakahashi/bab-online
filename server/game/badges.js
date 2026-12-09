/**
 * Badges (achievements; owner 2026-11-24 / 25): the catalog, the per-game
 * tracker and the rules that turn a finished game into each seat's badges.
 * Pure: no I/O, no game mutation outside the tracker handed in. The DB side
 * (who already has what, the lifetime badges, the private badgesAwarded
 * event) is server/socket/badgeAwards.js.
 *
 * Owner rules:
 *   - a badge a player has not earned is never shown or named anywhere
 *     ("they should be a surprise"): the catalog stays on the server and
 *     only earned entries go on the wire (publicBadge);
 *   - bot games earn nothing, by the leaderboard's rule: only a seat whose
 *     stats go to the human bucket (profileHandlers.seatBucket 'stats');
 *   - a Get Your Bid game earns nothing (it records no stats at all);
 *   - 500 points also earn the 400 badge; Go Big or Go Home needs only the
 *     bid; Spectator's five zero bids are in a row within one game (kept
 *     hands: an all-zero redeal's bids are not counted); Heavy Hitter is
 *     the team's score for one hand;
 *   - (owner 2026-11-25) a badge credited from a seat's own bids, plays or
 *     held cards counts only what the seat did while its controller was
 *     HUMAN: a lazy, AFK or resign bot's bids and plays earn its owner
 *     nothing. The tracker marks each seat's bid of the hand (`hb`) and
 *     card of the trick (`hp`) human or not when it is made
 *     (GameState.applyBid / applyPlay -> noteBid / notePlay), and only a
 *     human-made one counts toward Go Big or Go Home, Spectator (a
 *     bot-made bid ends the run of zeros), Hammer Time (the hand's bid
 *     was the human's), Double Rainbow (the seat's own hand was the
 *     human's), Bet Big Win Big / Lost the Farm (the 4B was a human's
 *     bid), the over-trumped count behind Child Labor (the beaten
 *     card was a human's) and Life Raft (owner 2026-12-04: the seat's
 *     bid and every card of the hand were the human's). The badges about the result (the scores,
 *     sets, leads, a hand's points, the tricks of a won game) are the
 *     team's and stay as they are.
 *
 * The tracker (game.badgeTrack, saved by the game codec like seatBags:
 * optional both ways, null for a game restored from a doc without it) only
 * records "it happened", so a game that lost it under-awards and never
 * awards wrongly. Six badges are lifetime totals and are decided in
 * badgeAwards.js after the game's stats are written: Century (100 human
 * games), Chemistry (20 human games with the same partner) and the four of
 * LIFETIME_COUNTS, each a per-user counter (users.badgeProgress) that a
 * game's count (lifetimeCounts) is added to: Child Labor (over-trumped 50
 * times, `ot`) and, owner 2026-11-28, Teacher's Pet (5 /help suggestions
 * taken, `pet`), Contrarian (5 not taken, `contra`) and Faultless (5
 * faultless games). Their counts start with that release (no backfill); a
 * badge earned under the once-is-enough rule before it is kept.
 */

'use strict';

const RANK_VALUES = {
    '2': 2, '3': 3, '4': 4, '5': 5, '6': 6, '7': 7, '8': 8,
    '9': 9, '10': 10, 'J': 11, 'Q': 12, 'K': 13, 'A': 14,
    'LO': 15, 'HI': 16
};

/** Every badge: id (also the art's file name, client/assets/badges/<id>.svg), name, what it was for. */
const BADGES = Object.freeze([
    { id: 'five-hundred', name: '500', description: 'Scored 500 points in a game.' },
    { id: 'four-hundred', name: '400', description: 'Scored 400 points in a game.' },
    { id: 'comeback-kid', name: 'Comeback Kid', description: 'Won a game after trailing by more than 100 points.' },
    { id: 'choke-artist', name: 'Choke Artist', description: 'Lost a game after leading by 100 points.' },
    { id: 'heavy-hitter', name: 'Heavy Hitter', description: 'Scored 90 points in a single hand.' },
    { id: 'bet-big-win-big', name: 'Bet Big Win Big', description: 'Won a quadruple bore.' },
    { id: 'lost-the-farm', name: 'Lost the Farm', description: 'Lost a quadruple bore.' },
    { id: 'in-the-red', name: 'In the Red', description: 'Had a score below -99 during a game.' },
    { id: 'felted', name: 'Felted', description: 'Ended a game with a negative score.' },
    { id: 'hurt-people-mode', name: 'Hurt People Mode', description: 'Set the opponents 5 or more times in a game.' },
    { id: 'double-rainbow', name: 'Double Rainbow', description: 'Had a rainbow in the same hand as your partner.' },
    { id: 'backpack', name: 'Backpack', description: 'Won a game taking more than twice as many tricks as your partner.' },
    { id: 'ball-and-chain', name: 'Ball and Chain', description: 'Won a game taking fewer than half the tricks your partner did.' },
    { id: 'century', name: 'Century', description: 'Played 100 human games.' },
    { id: 'child-labor', name: 'Child Labor', description: 'Got over-trumped 50 times.' },
    { id: 'go-big-or-go-home', name: 'Go Big or Go Home', description: 'Bid 6 or more on a single hand.' },
    { id: 'spectator', name: 'Spectator', description: 'Bid zero five times in a row.' },
    { id: 'chemistry', name: 'Chemistry', description: 'Played 20 games with the same partner.' },
    { id: 'exact-tie', name: 'Exact Tie', description: 'Ended a game in a tie.' },
    { id: 'hammer-time', name: 'Hammer Time', description: 'Held the HI joker 5 times in a game.' },
    // Owner 2026-11-28: the tutorial, /help and Faultless (rules: gameBadges, lifetimeCounts)
    { id: 'graduate', name: 'Graduate', description: 'Finished a game with the tutorial on.' },
    { id: 'teachers-pet', name: "Teacher's Pet", description: 'Asked for /help and took the advice 5 times.' },
    { id: 'contrarian', name: 'Contrarian', description: 'Asked for /help and did something else 5 times.' },
    { id: 'faultless', name: 'Faultless', description: 'Finished 5 games without a single fault.' },
    // Owner 2026-12-04: short of your own bid, but your partner's extra
    // tricks kept the team from being set (the fault lines' opposite case)
    { id: 'life-raft', name: 'Life Raft', description: 'Fell short of your bid 3 times in a game, but your partner kept the team afloat.' },
    // Owner 2026-12-05: 100 solo games, the player and three native bots
    // (soloBotSeat; a lifetime count in any stats bucket, LIFETIME_COUNTS)
    { id: 'table-for-one', name: 'Table for One', description: 'Played 100 solo games against three bots.' }
].map(Object.freeze));

const BY_ID = new Map(BADGES.map((b) => [b.id, b]));
const BADGE_IDS = Object.freeze(BADGES.map((b) => b.id));
const isBadgeId = (id) => typeof id === 'string' && BY_ID.has(id);

/**
 * The badges a seat may earn in ANY stats bucket (owner 2026-11-28): every
 * other badge needs a seat whose stats go to the human bucket, but a
 * tutorial game is bot-assisted by design (its winning seat goes to the
 * bot-game stats, and a new account's first game is often a game with bot
 * seats), so Graduate is the one exception.
 */
const ANY_BUCKET_BADGES = Object.freeze(['graduate']);
const anyBucket = (id) => ANY_BUCKET_BADGES.includes(id);

/** Thresholds (the owner's numbers). */
const LIMITS = Object.freeze({
    fiveHundred: 500,
    fourHundred: 400,
    comebackTrail: 100,    // trailed by MORE than this
    chokeLead: 100,        // led by this or more
    heavyHand: 90,
    inTheRed: -99,         // a score BELOW this
    oppSets: 5,
    bigBid: 6,
    zeroRun: 5,
    hiJokers: 5,
    centuryGames: 100,
    chemistryGames: 20,
    overTrumped: 50,
    helpTaken: 5,          // Teacher's Pet
    helpIgnored: 5,        // Contrarian
    faultlessGames: 5,     // Faultless
    carriedHands: 3,       // Life Raft: hands in one game
    soloGames: 100,        // Table for One: solo games with three bots
    helpPerGame: 104       // a cap on one game's `pet` / `contra`: a seat's 13 bids and 91 cards
});

/**
 * The lifetime badges kept as a per-user counter: `key` is the field of
 * users.badgeProgress and of the game record's statsDeltas ({<pos>: n}, a
 * human-bucket seat's count of that game), `need` the total that earns it.
 * `humanGame` (owner 2026-11-29, the two /help badges): counted in every
 * human game (statsDeltas.bucket not 'botStats', so no native bot seat),
 * also for a seat /help or the tutorial moved to the bot stats.
 * `anyBucket` (owner 2026-12-05, Table for One): counted in whatever bucket
 * the game's stats go to, since a solo game is a bot game by definition
 * (the badge is the second exception to "bot games never count", after
 * Graduate, ANY_BUCKET_BADGES); lifetimeCounts only ever gives it to the
 * one human of a solo game (soloBotSeat).
 */
const LIFETIME_COUNTS = Object.freeze([
    { key: 'overtrumped', badge: 'child-labor', need: LIMITS.overTrumped },
    { key: 'helpTaken', badge: 'teachers-pet', need: LIMITS.helpTaken, humanGame: true },
    { key: 'helpIgnored', badge: 'contrarian', need: LIMITS.helpIgnored, humanGame: true },
    { key: 'faultless', badge: 'faultless', need: LIMITS.faultlessGames },
    { key: 'soloGames', badge: 'table-for-one', need: LIMITS.soloGames, anyBucket: true }
].map(Object.freeze));

/**
 * The LIFETIME_COUNTS a seat of a game adds to: all of them for a seat in
 * the human bucket; for one moved to the bot stats only the `humanGame`
 * ones, and in a bot game none; the `anyBucket` ones (Table for One) in
 * every case.
 * @param {string} gameBucket - the game's bucket (statsDeltas.bucket)
 * @param {boolean} humanSeat - this seat's stats go to the human bucket
 */
function seatLifetimeCounts(gameBucket, humanSeat) {
    return LIFETIME_COUNTS.filter((c) => c.anyBucket === true
        || (gameBucket !== 'botStats' && (humanSeat || c.humanGame === true)));
}

const POSITIONS = Object.freeze([1, 2, 3, 4]);
const teamKey = (pos) => (pos % 2 === 1 ? 'team1' : 'team2');
const otherTeam = (team) => (team === 'team1' ? 'team2' : 'team1');
const partnerOf = (pos) => (pos > 2 ? pos - 2 : pos + 2);
const int = (v) => (Number.isSafeInteger(v) ? v : 0);
const count = (v) => Math.max(0, int(v));
const helpCount = (v) => Math.min(LIMITS.helpPerGame, count(v));
const isPlainObject = (v) => v !== null && typeof v === 'object' && !Array.isArray(v);

/**
 * One seat's counts. `hb` / `hp`: the seat's bid of this hand / card of
 * this trick was made by a HUMAN controller (1) or not (0; also a tracker
 * restored from a doc without them, so it under-awards, never wrongly).
 * Since 2026-11-28 (read only while the tracker's `marks` is 1, below):
 * `mv` the seat's bids and cards noted (Faultless and Graduate need some),
 * `bot` 1 once any bid or card of the seat was made by a controller that
 * is not human (Faultless), `untut` 1 once any was made while the seat's
 * tutorial was off, or once it was turned off at all (Graduate;
 * noteTutorialOff); `pet` / `contra` how often the seat's human took / did
 * not take a /help suggestion (Teacher's Pet / Contrarian; a game saved by
 * the release before has 0 / 1 there, which reads as that count), and
 * `sg` the seat's pending suggestion: {key: the decision's turnKey, bid}
 * or {key, card: {suit, rank}} (noteHelpSuggestion), null once that seat
 * bids or plays. Since 2026-12-04 (Life Raft): `hh` 1 while the seat's
 * bid of this hand and every card of it so far were the HUMAN's (set by
 * noteBid, cleared by a card a bot played), `cr` the hands of this game
 * the seat was carried (noteHandScored). A doc without them reads 0: it
 * under-awards, never wrongly.
 */
function newSeatTrack() {
    return { ot: 0, zeros: 0, zeroBest: 0, bigBid: 0, hi: 0, dbl: 0, hb: 0, hp: 0, mv: 0, bot: 0, untut: 0, pet: 0, contra: 0, sg: null, hh: 0, cr: 0 };
}

/**
 * A pending /help suggestion as saved / restored, or null: {key, bid} or
 * {key, card: {suit, rank}}, strings only.
 */
function normalizeSuggestion(v) {
    if (!isPlainObject(v) || typeof v.key !== 'string' || v.key.length === 0 || v.key.length > 200) return null;
    if (typeof v.bid === 'string' && v.bid.length > 0 && v.bid.length <= 4) return { key: v.key, bid: v.bid };
    const c = v.card;
    if (isPlainObject(c) && typeof c.suit === 'string' && typeof c.rank === 'string' && c.suit.length <= 10 && c.rank.length <= 3) {
        return { key: v.key, card: { suit: c.suit, rank: c.rank } };
    }
    return null;
}

/**
 * A new game's tracker (GameState starts with one). `marks` 1: the move
 * marks of 2026-11-28 (`bot`, `untut`) were kept from the first deal, so
 * Faultless and Graduate may be read from them. A tracker without it (a doc
 * saved by a process from before them, or one that went through such a
 * process, whose normalizeTrack drops the fields) earns neither: it
 * under-awards, never wrongly.
 */
function newTrack() {
    return {
        marks: 1,
        low: { team1: 0, team2: 0 },        // the lowest score reached
        lead: { team1: 0, team2: 0 },       // the largest lead held (own - other)
        bestHand: { team1: 0, team2: 0 },   // the most points from one hand
        quadWon: { team1: 0, team2: 0 },    // 4B bid and made
        quadLost: { team1: 0, team2: 0 },   // 4B bid and set
        byPos: { 1: newSeatTrack(), 2: newSeatTrack(), 3: newSeatTrack(), 4: newSeatTrack() }
    };
}

/**
 * A tracker as saved / restored: the same shape with safe integers, or null
 * for anything that is not one (a doc from a process without badges).
 */
function normalizeTrack(v) {
    if (!isPlainObject(v) || !isPlainObject(v.byPos)) return null;
    const pair = (o, fix) => ({ team1: fix(o?.team1), team2: fix(o?.team2) });
    const out = {
        low: pair(v.low, (n) => Math.min(0, int(n))),
        lead: pair(v.lead, int),
        bestHand: pair(v.bestHand, int),
        quadWon: pair(v.quadWon, count),
        quadLost: pair(v.quadLost, count),
        marks: v.marks === 1 ? 1 : 0,
        byPos: {}
    };
    for (const pos of POSITIONS) {
        const s = isPlainObject(v.byPos[pos]) ? v.byPos[pos] : {};
        out.byPos[pos] = {
            ot: count(s.ot), zeros: count(s.zeros), zeroBest: count(s.zeroBest),
            bigBid: count(s.bigBid), hi: count(s.hi), dbl: count(s.dbl),
            hb: s.hb === 1 ? 1 : 0, hp: s.hp === 1 ? 1 : 0,
            mv: count(s.mv), bot: s.bot === 0 ? 0 : 1, untut: s.untut === 0 ? 0 : 1,
            pet: helpCount(s.pet), contra: helpCount(s.contra),
            sg: normalizeSuggestion(s.sg),
            hh: s.hh === 1 ? 1 : 0, cr: Math.min(13, count(s.cr))
        };
    }
    return out;
}

const isBore = (bid) => typeof bid === 'string' && /B$/.test(bid);
const isTrumpCard = (card, trump) => !!card && !!trump && (card.suit === 'joker' || card.suit === trump.suit);

/**
 * The over-trumps of one trick (the owner's 2026-11-11 OT rule, CLAUDE.md
 * Cross-client rules; web client/src/rules/overTrump.js): a trump or joker,
 * on a lead that is not trump, that takes the trick from an OPPONENT whose
 * winning card was a trump or joker. The winner so far is rules.js
 * determineWinner's order. The shared case table runs against it
 * (server/game/__tests__/badges.test.js).
 * @param {number} lead - the leading position (1-4)
 * @param {Array<{suit, rank}>} cards - the trick in play order, the lead first (may be partial)
 * @param {{suit, rank}} trump
 * @returns {Array<{by: number, victim: number, index: number}>} one per over-trump, in play order
 */
function overTrumps(lead, cards, trump) {
    const out = [];
    if (!Array.isArray(cards) || cards.length === 0 || !trump) return out;
    const suitOf = (c) => (c.suit === 'joker' ? trump.suit : c.suit);
    const posAt = (k) => ((lead - 1 + k) % 4) + 1;
    const leadSuit = suitOf(cards[0]);
    const leadIsTrump = isTrumpCard(cards[0], trump);
    let winner = 0;
    for (let k = 1; k < cards.length; k++) {
        const current = cards[k];
        const winning = cards[winner];
        if (!current || !winning) return out;
        const currentIsTrump = isTrumpCard(current, trump);
        const winningIsTrump = isTrumpCard(winning, trump);
        let takes = false;
        if (currentIsTrump && !winningIsTrump) takes = true;
        else if (currentIsTrump && winningIsTrump) takes = RANK_VALUES[current.rank] > RANK_VALUES[winning.rank];
        else if (suitOf(current) === leadSuit && suitOf(winning) === leadSuit) takes = RANK_VALUES[current.rank] > RANK_VALUES[winning.rank];
        if (!takes) continue;
        const by = posAt(k);
        const victim = posAt(winner);
        if (!leadIsTrump && currentIsTrump && winningIsTrump && by % 2 !== victim % 2) out.push({ by, victim, index: k });
        winner = k;
    }
    return out;
}

/**
 * The seat moved (a bid or a card): the 2026-11-28 marks, and its pending
 * /help suggestion settled. Only the human's own move for the decision the
 * suggestion was for counts (`key`, the turnKey before the move): a bot's
 * (lazy, AFK, idle-replaced, resign), the server's timeout bid (`auto`) or
 * a move for another decision credits neither badge. Either way the
 * suggestion is gone.
 */
function noteMove(seat, human, { key = null, tutorial = false, auto = false } = {}, same) {
    seat.mv = count(seat.mv) + 1;
    if (!human) seat.bot = 1;
    if (!tutorial) seat.untut = 1;
    const sg = seat.sg;
    seat.sg = null;
    if (!sg || !human || auto || typeof key !== 'string' || sg.key !== key) return;
    const took = same(sg);
    if (took === true) seat.pet = helpCount(count(seat.pet) + 1);
    else if (took === false) seat.contra = helpCount(count(seat.contra) + 1);
}

/**
 * A bid went in (GameState.applyBid, every bid path: the player's socket
 * and every bot): was the seat's controller HUMAN when it was made.
 * @param {Object|null} track
 * @param {number} pos
 * @param {boolean} human
 * @param {{key?: string, tutorial?: boolean, auto?: boolean, bid?: string}} [move]
 *   key: game.turnKey() before the bid; tutorial: the seat's tutorial was
 *   on (its owner's record); auto: the server bid for the seat (the bid
 *   clock's timeout); bid: the bid as recorded
 */
function noteBid(track, pos, human, move = {}) {
    const seat = track?.byPos?.[pos];
    if (!seat) return;
    seat.hb = human ? 1 : 0;
    seat.hh = human ? 1 : 0;
    noteMove(seat, human, move, (sg) => (typeof sg.bid === 'string' ? sg.bid.toUpperCase() === String(move.bid).toUpperCase() : null));
}

/**
 * A card went on the table (GameState.applyPlay): played by a HUMAN
 * controller or not (`move` as noteBid's, with `card` the card played).
 */
function notePlay(track, pos, human, move = {}) {
    const seat = track?.byPos?.[pos];
    if (!seat) return;
    seat.hp = human ? 1 : 0;
    if (!human) seat.hh = 0;
    noteMove(seat, human, move, (sg) => (sg.card ? sg.card.suit === move.card?.suit && sg.card.rank === move.card?.rank : null));
}

/**
 * /help answered the seat's own open decision with a concrete suggestion
 * (assistHandlers.help: a bid or a card, never a forced move, never the
 * off-turn status line). A second ask on the same decision replaces it:
 * the move is compared with the latest suggestion.
 * @param {Object|null} track
 * @param {number} pos
 * @param {string} key - game.turnKey() of the decision
 * @param {{bid?: string|number}|{card?: {suit, rank}}} suggest - explain()'s suggest
 * @returns {boolean} whether it was noted
 */
function noteHelpSuggestion(track, pos, key, suggest) {
    const seat = track?.byPos?.[pos];
    if (!seat || !isPlainObject(suggest)) return false;
    const raw = suggest.bid !== undefined && suggest.bid !== null
        ? { key, bid: String(suggest.bid).toUpperCase() }
        : { key, card: suggest.card };
    const sg = normalizeSuggestion(raw);
    seat.sg = sg;
    return sg !== null;
}

/**
 * The seat's tutorial went off (assistHandlers.turnOff): Graduate is lost
 * for the game, even if it goes back on before the seat's next bid or
 * card (noteMove only sees the tutorial at the seat's own moves).
 * @param {Object|null} track
 * @param {number} pos
 */
function noteTutorialOff(track, pos) {
    const seat = track?.byPos?.[pos];
    if (seat) seat.untut = 1;
}

/**
 * A hand the bids keep (handlePostBid, BIDDING -> PLAYING; never an
 * all-zero redeal): each seat's bid and who holds the HI joker, counted
 * only for a seat whose bid a human made (noteBid; a bot-made bid also
 * ends the seat's run of zeros).
 * @param {Object|null} track
 * @param {{playerBids: string[], handSize: number, hiJokerPosition: number|null}} hand - bids by position - 1
 */
function noteHandKept(track, { playerBids, handSize, hiJokerPosition }) {
    if (!track || !Array.isArray(playerBids)) return;
    for (const pos of POSITIONS) {
        const seat = track.byPos[pos];
        const bid = playerBids[pos - 1];
        if (seat.hb !== 1) {
            seat.zeros = 0;
            continue;
        }
        // A bore bids the whole hand (client rules/bids.js: a bore = the hand)
        const tricks = isBore(bid) ? int(handSize) : (parseInt(bid, 10) || 0);
        if (tricks >= LIMITS.bigBid) seat.bigBid = 1;
        if (String(bid) === '0') {
            seat.zeros++;
            if (seat.zeros > seat.zeroBest) seat.zeroBest = seat.zeros;
        } else {
            seat.zeros = 0;
        }
        if (pos === hiJokerPosition) seat.hi++;
    }
}

/**
 * A resolved trick (resumeTrick): the seats over-trumped in it, each only
 * when its beaten card was a human's play (notePlay).
 */
function noteTrick(track, { lead, cards, trump }) {
    if (!track) return;
    for (const { victim } of overTrumps(lead, cards, trump)) {
        if (track.byPos[victim]?.hp === 1) track.byPos[victim].ot++;
    }
}

/**
 * A scored hand (scoreClassicHand, after game.score moved).
 * @param {Object|null} track
 * @param {Object} hand
 * @param {{team1: number, team2: number}} hand.score - the scores after the hand
 * @param {{team1: number, team2: number}} hand.delta - the hand's points
 * @param {string[]} hand.playerBids - by position - 1
 * @param {{team1: number, team2: number}} hand.bids - the capped team bids
 * @param {{team1: number, team2: number}} hand.tricks
 * @param {{team1: number, team2: number}} hand.rainbows
 * @param {Object} [hand.handTricks] - {1..4: tricks each seat won this hand} (Life Raft)
 */
function noteHandScored(track, { score, delta, playerBids, bids, tricks, rainbows, handTricks }) {
    if (!track) return;
    for (const team of ['team1', 'team2']) {
        const own = int(score?.[team]);
        const other = int(score?.[otherTeam(team)]);
        if (own < track.low[team]) track.low[team] = own;
        if (own - other > track.lead[team]) track.lead[team] = own - other;
        if (int(delta?.[team]) > track.bestHand[team]) track.bestHand[team] = int(delta[team]);
        const seats = team === 'team1' ? [1, 3] : [2, 4];
        // A 4B counts for the team only when a human bid it (noteBid)
        if (Array.isArray(playerBids) && seats.some((pos) => playerBids[pos - 1] === '4B' && track.byPos[pos].hb === 1)) {
            if (int(tricks?.[team]) >= int(bids?.[team])) track.quadWon[team] = 1;
            else track.quadLost[team] = 1;
        }
        // Double Rainbow: for each seat whose own hand was the human's
        if (int(rainbows?.[team]) >= 2) for (const pos of seats) if (track.byPos[pos].hb === 1) track.byPos[pos].dbl = 1;
    }
    for (const pos of carriedSeats({ playerBids, bids, tricks, handTricks })) {
        const seat = track.byPos[pos];
        if (seat.hh === 1) seat.cr = Math.min(13, count(seat.cr) + 1);
    }
}

/**
 * Life Raft's hand (owner 2026-12-04): the seats that took fewer tricks
 * than their own bid on a team that was NOT set, because the partner took
 * more than THEIR own bid (the fault lines' opposite: rules.handFaults is
 * the same shortfall on a set team). Decisions (documented in
 * docs/claude/server-records.md, Life Raft): a team with a bore (either
 * seat) never counts, since its contract was the whole hand for both and
 * a made bore took every trick (as rules.seatBags treats it); a 0 bid
 * can never be short; and a team that made its bid only because the
 * combined bid was capped at the hand size, with the partner exactly on
 * their own bid, does not count (nobody took extra). Whether the bids and cards were the
 * human's is the caller's (noteHandScored: `hh`; the backfill: the
 * record's bot marks). Pure; the backfill reads it too.
 * @param {Object} hand
 * @param {Array} hand.playerBids - by position - 1
 * @param {{team1: number, team2: number}} hand.bids - the capped team bids
 * @param {{team1: number, team2: number}} hand.tricks
 * @param {Object} hand.handTricks - {1..4: tricks}
 * @returns {number[]} positions, ascending
 */
function carriedSeats({ playerBids, bids, tricks, handTricks } = {}) {
    if (!Array.isArray(playerBids) || !handTricks || !bids || !tricks) return [];
    const out = [];
    for (const pos of POSITIONS) {
        const team = teamKey(pos);
        const partner = partnerOf(pos);
        const mine = playerBids[pos - 1];
        const theirs = playerBids[partner - 1];
        if (isBore(mine) || isBore(theirs)) continue;
        if (int(tricks[team]) < int(bids[team])) continue; // set: the fault lines' case
        const bid = parseInt(mine, 10) || 0;
        const partnerBid = parseInt(theirs, 10) || 0;
        if (count(handTricks[pos]) < bid && count(handTricks[partner]) > partnerBid) out.push(pos);
    }
    return out;
}

/**
 * Each seat's badges from one finished game (the per-game ones; the
 * lifetime badges are badgeAwards.js's).
 * @param {Object} game - score {team1, team2}, handStats {team1Sets, team2Sets},
 *   playerStats {<pos>: {totalTricks}}, badgeTrack (or null)
 * @returns {{1: string[], 2: string[], 3: string[], 4: string[]}}
 */
function gameBadges(game) {
    const track = normalizeTrack(game?.badgeTrack);
    const score = { team1: int(game?.score?.team1), team2: int(game?.score?.team2) };
    const out = {};
    // Get Your Bid records nothing (no teams, faults, /help or tutorial)
    if (game?.mode === 'gyb') {
        for (const pos of POSITIONS) out[pos] = [];
        return out;
    }
    for (const pos of POSITIONS) {
        const team = teamKey(pos);
        const opp = otherTeam(team);
        const own = score[team];
        const won = own > score[opp];
        const lost = own < score[opp];
        const ids = [];
        if (own >= LIMITS.fiveHundred) ids.push('five-hundred');
        if (own >= LIMITS.fourHundred) ids.push('four-hundred');
        if (own < 0) ids.push('felted');
        if (own === score[opp]) ids.push('exact-tie');
        if (count(game?.handStats?.[`${opp}Sets`]) >= LIMITS.oppSets) ids.push('hurt-people-mode');
        const mine = count(game?.playerStats?.[pos]?.totalTricks);
        const partners = count(game?.playerStats?.[partnerOf(pos)]?.totalTricks);
        if (won && mine > 2 * partners) ids.push('backpack');
        if (won && 2 * mine < partners) ids.push('ball-and-chain');
        if (track) {
            const seat = track.byPos[pos];
            if (won && track.lead[opp] > LIMITS.comebackTrail) ids.push('comeback-kid');
            if (lost && track.lead[team] >= LIMITS.chokeLead) ids.push('choke-artist');
            if (track.bestHand[team] >= LIMITS.heavyHand) ids.push('heavy-hitter');
            if (track.quadWon[team]) ids.push('bet-big-win-big');
            if (track.quadLost[team]) ids.push('lost-the-farm');
            if (track.low[team] < LIMITS.inTheRed) ids.push('in-the-red');
            if (seat.dbl) ids.push('double-rainbow');
            if (seat.bigBid) ids.push('go-big-or-go-home');
            if (seat.zeroBest >= LIMITS.zeroRun) ids.push('spectator');
            if (seat.hi >= LIMITS.hiJokers) ids.push('hammer-time');
            if (seat.cr >= LIMITS.carriedHands) ids.push('life-raft');
            const marked = track.marks === 1 && seat.mv > 0;
            if (marked && seat.untut === 0 && tutorialAtEnd(game, pos)) ids.push('graduate');
        }
        out[pos] = ids;
    }
    return out;
}

/**
 * Graduate's end check: the seat's owner still has the tutorial on (their
 * own record, assistState) and finished the game at the table (not a seat
 * they resigned or left for good). The moves were checked by `untut`.
 */
function tutorialAtEnd(game, pos) {
    const seat = typeof game?.seat === 'function' ? game.seat(pos) : game?.seats?.[pos];
    const a = game?.assist?.[pos];
    if (!seat || !seat.ownerUsername || !a || a.tutorial !== true || a.user !== seat.ownerUsername) return false;
    return seat.controller !== 'resignBot' && seat.presence !== 'gone';
}

/** Faultless's fault check: the seat's faults (rules.handFaults, the profile's Faults/Game) were 0. */
function noFaults(game, pos) {
    const ps = game?.playerStats?.[pos];
    return isPlainObject(ps) && ps.setsCaused === 0 && int(game?.handStats?.totalHands) > 0;
}

/**
 * What one finished game adds to each seat's LIFETIME_COUNTS (only counts
 * above 0; none without a tracker, so it under-counts, never wrongly):
 * times over-trumped, /help suggestions taken / not taken, and 1 for a
 * faultless game (no fault, and every move the human's).
 * @returns {{overtrumped: Object, helpTaken: Object, helpIgnored: Object, faultless: Object}} each {<pos>: n}
 */
function lifetimeCounts(game) {
    const out = Object.fromEntries(LIFETIME_COUNTS.map(({ key }) => [key, {}]));
    // Table for One: needs no tracker, only the seats at the end
    const solo = soloBotSeat(game);
    if (solo !== null) out.soloGames[solo] = 1;
    const track = normalizeTrack(game?.badgeTrack);
    if (!track || game?.mode === 'gyb') return out;
    for (const pos of POSITIONS) {
        const seat = track.byPos[pos];
        const faultless = track.marks === 1 && seat.mv > 0 && seat.bot === 0 && noFaults(game, pos);
        const counts = { overtrumped: seat.ot, helpTaken: seat.pet, helpIgnored: seat.contra, faultless: faultless ? 1 : 0 };
        for (const { key } of LIFETIME_COUNTS) if (counts[key] > 0) out[key][pos] = counts[key];
    }
    return out;
}

/**
 * Table for One (owner 2026-12-05): a solo bot game is a finished base game
 * (never Get Your Bid; an aborted game records nothing, so never reaches
 * this) where exactly one seat has a human owner and the other three are
 * native bots (controller 'bot', no owner: a solo table, lobby Add Bot or a
 * tournament's filler bots). A lazy, AFK or idle-replaced bot at the
 * player's own seat keeps it solo (the player's game still, as Century
 * counts it); a second human's seat, even one a resign bot finished or one
 * left in the draw (a resignBot with that owner), makes it not solo. The
 * same rule as the Records page's botFriends and soloRecordName below (1
 * name in teamNPlayers, 3 in teamNBots).
 * @returns {number|null} the human's position, or null when not solo
 */
function soloBotSeat(game) {
    if (!game || game.mode === 'gyb' || typeof game.seat !== 'function') return null;
    let human = null;
    for (const pos of POSITIONS) {
        const seat = game.seat(pos);
        if (!seat) return null;
        if (seat.ownerUsername) {
            if (human !== null) return null;
            human = pos;
        } else if (seat.controller !== 'bot') {
            return null;
        }
    }
    return human;
}

/**
 * A stored game record's solo player (Table for One's backfill): the one
 * name of a bot-game record (withBots) with exactly one human in its
 * teamNPlayers and three bot personas in its teamNBots, else null. Bot-game
 * records exist since 2026-11-13 (docs/claude/server-infra.md, Stats
 * scopes); '[deleted]' is returned as is (the caller skips it).
 */
function soloRecordName(record) {
    if (record?.withBots !== true) return null;
    const list = (k) => (Array.isArray(record[k]) ? record[k] : []);
    const humans = [...list('team1Players'), ...list('team2Players')];
    const bots = [...list('team1Bots'), ...list('team2Bots')];
    if (humans.length !== 1 || bots.length !== 3 || typeof humans[0] !== 'string') return null;
    return humans[0];
}

/**
 * Does seat `position` of a stored game record count for badges: its stats
 * went to the human bucket (profileHandlers.seatBucket: not a 'botStats'
 * game, not a seat whose bucketByPosition is 'botStats'). A record from
 * before statsDeltas counts when it is not withBots. Chemistry
 * (badgeAwards.gamesTogether, the same rule as a query) and the backfill
 * read it, so an opponent's /help win never takes a game from a pair.
 * @param {{statsDeltas?: Object, withBots?: boolean}} record
 * @param {number|string} position
 */
function recordSeatCounts(record, position) {
    const sd = record?.statsDeltas;
    if (!isPlainObject(sd)) return record?.withBots !== true;
    if (sd.bucket === 'botStats') return false;
    return !(isPlainObject(sd.bucketByPosition) && sd.bucketByPosition[position] === 'botStats');
}

/** The wire form of an earned badge: {id, name, description} (+ `at` as ISO when given). */
function publicBadge(id, at) {
    const b = BY_ID.get(id);
    if (!b) return null;
    const out = { id: b.id, name: b.name, description: b.description };
    const when = at instanceof Date ? at : (typeof at === 'string' || typeof at === 'number' ? new Date(at) : null);
    if (when && !Number.isNaN(when.getTime())) out.at = when.toISOString();
    return out;
}

/**
 * A user's earned badges for the wire, oldest first, each id once and only
 * ids this server knows.
 * @param {Array<{id: string, at?: Date}>|undefined} stored - users.badges
 */
function publicBadges(stored) {
    if (!Array.isArray(stored)) return [];
    const seen = new Set();
    const rows = [];
    for (const entry of stored) {
        const id = entry?.id;
        if (!isBadgeId(id) || seen.has(id)) continue;
        seen.add(id);
        rows.push({ badge: publicBadge(id, entry.at), order: BADGE_IDS.indexOf(id), time: entry.at instanceof Date ? entry.at.getTime() : 0 });
    }
    rows.sort((a, b) => a.time - b.time || a.order - b.order);
    return rows.map((r) => r.badge);
}

module.exports = {
    BADGES,
    BADGE_IDS,
    ANY_BUCKET_BADGES,
    LIMITS,
    LIFETIME_COUNTS,
    seatLifetimeCounts,
    isBadgeId,
    anyBucket,
    partnerOf,
    newTrack,
    normalizeTrack,
    overTrumps,
    noteBid,
    notePlay,
    noteHandKept,
    noteTrick,
    noteHandScored,
    carriedSeats,
    noteHelpSuggestion,
    noteTutorialOff,
    gameBadges,
    lifetimeCounts,
    soloBotSeat,
    soloRecordName,
    recordSeatCounts,
    publicBadge,
    publicBadges
};
