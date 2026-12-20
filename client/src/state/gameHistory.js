/**
 * The hand history viewer's models (owner 2026-11-28): a player reads a
 * finished game back, "down to which card was played by who in which
 * trick". The server sends everything (server/socket/historyHandlers.js):
 * gameHistoryResponse.games (the list's rows) and gameDetailResponse.game
 * (the scorecard rows plus every hand's tricks); the page computes no
 * score. Three levels, laid out here and drawn by
 * ui/screens/GameHistoryPage.js:
 *
 *   listRow     one game of the list: date, result, score, partner, opponents
 *   sheetModel  one game: the scorecard (state/scorecard.js), a row per
 *               hand, plus the deals thrown away and who made each bid
 *   handModel   one hand: the four dealt hands (every dealt card is played,
 *               so a seat's hand is its cards in the tricks), the bids, and
 *               a row per trick with a column per seat
 *   coachModel  the viewer's own costliest moves of the game and what the
 *               Mary bot does there (the server's `coach`)
 *
 * Every model is seen from the viewer's own seat (`game.position`; seat 1
 * when the record no longer names it): me, my partner, then the two
 * opponents in turn order.
 *
 * Pure: no DOM, no socket. Seat arrays on the wire are by position - 1.
 */

import { seatLetter, seatsAround, team } from '../utils/positions.js';
import { BY_WORDS, boreWords, buildScorecard, cellOf, handLabel, isBid, isBore, plainName, spokenNumber, validRow } from './scorecard.js';

const SUITS = { spades: '♠', hearts: '♥', diamonds: '♦', clubs: '♣' };
const SUIT_WORDS = { spades: 'spades', hearts: 'hearts', diamonds: 'diamonds', clubs: 'clubs' };
const RANK_WORDS = { A: 'ace', K: 'king', Q: 'queen', J: 'jack' };
const RANK_ORDER = ['2', '3', '4', '5', '6', '7', '8', '9', '10', 'J', 'Q', 'K', 'A'];
const SUIT_ORDER = ['spades', 'hearts', 'clubs', 'diamonds'];
const isPos = (p) => Number.isInteger(p) && p >= 1 && p <= 4;
const isCard = (c) => !!c && typeof c === 'object'
  && ((c.suit === 'joker' && (c.rank === 'HI' || c.rank === 'LO')) || (!!SUITS[c.suit] && RANK_ORDER.includes(c.rank)));

/** A card as the page draws it: its index, its suit mark, its suit (the four-colour deck's colour) and its words. */
export function cardFace(card) {
  if (!isCard(card)) return { rank: '?', symbol: '', suit: '', joker: false, spoken: 'unknown card' };
  if (card.suit === 'joker') {
    const hi = card.rank === 'HI';
    return { rank: hi ? 'HI' : 'LO', symbol: '★', suit: 'joker', joker: true, spoken: hi ? 'high joker' : 'low joker' };
  }
  return {
    rank: card.rank,
    symbol: SUITS[card.suit],
    // the page draws the four-colour deck by suit (screens.css .history-card.is-<suit>)
    suit: card.suit,
    joker: false,
    spoken: `${RANK_WORDS[card.rank] || card.rank} of ${SUIT_WORDS[card.suit]}`,
  };
}

const isTrump = (card, trump) => card.suit === 'joker' || (trump && trump.suit !== 'joker' && card.suit === trump.suit);

/** A dealt hand in reading order: jokers, then the trump suit, then the other suits, high to low. */
export function sortHand(cards, trump) {
  const suits = trump && SUITS[trump.suit] ? [trump.suit, ...SUIT_ORDER.filter((s) => s !== trump.suit)] : SUIT_ORDER;
  const key = (c) => (c.suit === 'joker'
    ? (c.rank === 'HI' ? 0 : 1)
    : 2 + suits.indexOf(c.suit) * 13 + (12 - RANK_ORDER.indexOf(c.rank)));
  return [...cards].sort((a, b) => key(a) - key(b));
}

/** The viewer's seat order: me, my partner, the next seat in turn and its partner. */
export function seatOrder(position) {
  const me = isPos(position) ? position : 1;
  const a = seatsAround(me, 4);
  return [me, team(me), a.opp1, a.opp2];
}

const teamIndex = (pos) => (pos % 2 === 1 ? 0 : 1);

/** A score as shown: a true minus for a negative one ("−40"), as the points column. */
export const scoreText = (n) => (n < 0 ? `−${-n}` : `${n}`);

/** Is this a game row the page can show (the list and the detail's head)? */
export function validGame(g) {
  return !!g && typeof g === 'object' && typeof g.gameId === 'string' && g.gameId.length > 0
    && Array.isArray(g.names) && g.names.length === 4
    && Array.isArray(g.scores) && g.scores.length === 2 && g.scores.every(Number.isFinite);
}

/** A seat's name as shown ("You" is never used: names read the same on every screen). */
function nameOf(game, pos) {
  const n = game.names?.[pos - 1];
  return typeof n === 'string' && n ? n : `Player ${pos}`;
}

/** "Nov 27, 2026" in the reader's locale; '' for no date. */
export function dateLabel(ms, locale) {
  if (!Number.isFinite(ms) || ms <= 0) return '';
  return new Date(ms).toLocaleDateString(locale, { year: 'numeric', month: 'short', day: 'numeric' });
}

/**
 * One game of the list, from the viewer's side.
 * @returns {{gameId, date, result: 'won'|'lost'|'tied', resultLabel, mine, theirs, letters: [string, string], partner, opponents: string[], spoken}}
 */
export function listRow(game, { locale } = {}) {
  const [me, partner, o1, o2] = seatOrder(game.position);
  const mine = game.scores[teamIndex(me)];
  const theirs = game.scores[1 - teamIndex(me)];
  const result = mine > theirs ? 'won' : (mine < theirs ? 'lost' : 'tied');
  const resultLabel = { won: 'Won', lost: 'Lost', tied: 'Tied' }[result];
  const date = dateLabel(game.completedAt, locale);
  const partnerName = nameOf(game, partner);
  const opponents = [nameOf(game, o1), nameOf(game, o2)];
  return {
    gameId: game.gameId,
    date,
    result,
    resultLabel,
    mine,
    theirs,
    // the pairs' colours, by seat as on the scorecard (1 and 3 'a', 2 and 4 'b')
    letters: [seatLetter(me, 4), seatLetter(o1, 4)],
    partner: partnerName,
    opponents,
    spoken: `${date ? `${date}. ` : ''}${resultLabel} ${spokenNumber(mine)} to ${spokenNumber(theirs)}, with ${plainName(partnerName)} against ${plainName(opponents[0])} and ${plainName(opponents[1])}`,
  };
}

/** The readable hands of a detail: each with its scorecard row, in play order. */
function handsOf(game) {
  const rows = Array.isArray(game?.scorecard) ? game.scorecard : [];
  const hands = Array.isArray(game?.hands) ? game.hands : [];
  const out = [];
  for (const h of hands) {
    const row = rows.find((r) => r && r.handNo === h?.handNo);
    if (!row || !validRow(row) || row.bids.length !== 4 || row.points.length !== 2) continue;
    if (!Array.isArray(h.tricks) || h.tricks.length !== row.handSize) continue;
    if (!h.tricks.every((t) => isPos(t?.lead) && isPos(t?.winner) && Array.isArray(t.cards) && t.cards.length === 4 && t.cards.every(isCard))) continue;
    out.push({ row, hand: h });
  }
  return out;
}

/** Can the page draw this game (the list row's fields and at least one whole hand)? */
export function validDetail(game) {
  return validGame(game) && handsOf(game).length > 0;
}

const list = (a) => (Array.isArray(a) ? a.filter(isPos) : []);

/** Who made a seat's bid, of a hand or a deal thrown away. */
const bidBy = (bids, pos) => (list(bids?.botBids).includes(pos) ? 'bot' : (list(bids?.timeoutBids).includes(pos) ? 'timeout' : 'player'));

/**
 * One game's scorecard (state/scorecard.js, the owner's design): its model
 * from the viewer's seat, each row with its hand's `index` (handModel), the
 * all-zero deals thrown away before it (`redeals`, bids in the columns'
 * order) and who made each bid (`by`).
 */
export function sheetModel(game) {
  const entries = handsOf(game);
  const handFor = (handNo) => entries.find((e) => e.row.handNo === handNo)?.hand;
  const card = buildScorecard({
    rows: entries.map((e) => e.row),
    me: isPos(game.position) ? game.position : null,
    name: (pos) => nameOf(game, pos),
    by: (row, pos) => bidBy(handFor(row.handNo), pos),
  });
  const rows = card.rows.map((r, index) => {
    const raw = handFor(r.handNo).redeals;
    const redeals = (Array.isArray(raw) ? raw : [])
      .filter((d) => Array.isArray(d?.bids) && d.bids.length === 4)
      .map((d) => ({ cells: card.players.map((p) => ({ bid: String(d.bids[p.position - 1]), by: bidBy(d, p.position) })) }));
    const first = redeals.length ? ` Redealt ${redeals.length === 1 ? 'once' : `${redeals.length} times`} first.` : '';
    return { ...r, index, redeals, spoken: `${r.spoken}${first}` };
  });
  return { ...card, rows };
}

const bidMove = (bid) => ({ bid, bore: isBore(bid), words: isBore(bid) ? boreWords(bid) : bid });
const cardMove = (card) => {
  const face = cardFace(card);
  return { face, words: `the ${face.spoken}` };
};

/** One entry of the server's `coach` beside the viewer's own move, or null when the page cannot say it. */
function coachRow(game, entries, c) {
  const index = entries.findIndex((e) => e.row.handNo === c?.handNo);
  if (index < 0 || !isPos(game.position) || !Number.isInteger(c.cost) || c.cost < 1 || c.cost > 100) return null;
  const { row, hand } = entries[index];
  const seat = game.position - 1;
  let trick = null;
  let verbs;
  let own;
  let mary;
  if (isBid(c.bid)) {
    verbs = ['bid', 'bids'];
    own = bidMove(String(row.bids[seat]));
    mary = bidMove(c.bid);
  } else {
    const t = Number.isInteger(c.trick) ? hand.tricks[c.trick - 1] : null;
    if (!t || !isCard(c.card)) return null;
    trick = c.trick;
    verbs = t.lead === game.position ? ['led', 'leads'] : ['played', 'plays'];
    own = cardMove(t.cards[seat]);
    mary = cardMove(c.card);
  }
  return {
    index,
    trick,
    where: `Hand of ${row.handSize} · ${trick ? `Trick ${trick}` : 'Bid'}`,
    verbs,
    own,
    mary,
    cost: `−${c.cost}%`,
    spoken: `Hand of ${row.handSize}, ${trick ? `trick ${trick}` : 'bid'}. You ${verbs[0]} ${own.words}. The Mary bot ${verbs[1]} ${mary.words}. It lowered your team's chance to win by ${c.cost} percent.`,
  };
}

/**
 * The coach: the viewer's costliest moves in the server's order, the worst
 * first, each with its hand's `index` (handModel).
 * @returns {null | Array<{index, trick: number|null, where, verbs: [string, string],
 *   own: {bid, bore}|{face}, mary: {bid, bore}|{face}, cost, spoken}>} empty:
 *   nothing cost much. null: nothing to show (no grade yet, an older server,
 *   or no entry the page can read)
 */
export function coachModel(game) {
  if (!Array.isArray(game?.coach)) return null;
  const entries = handsOf(game);
  const rows = game.coach.map((c) => coachRow(game, entries, c)).filter(Boolean);
  return rows.length === 0 && game.coach.length > 0 ? null : rows;
}

/**
 * One hand, trick by trick.
 * @param {Object} game - gameDetailResponse.game
 * @param {number} index - the hand's index among the sheet's rows
 * @returns {null | {index, count, handNo, size, trump, trumpCard, dealerName,
 *   players: [{position, name, bid, by, took, fault, bore, boreSet, dealt: face[], spoken}],
 *   tricks: [{no, cells: [{position, face, led, won, auto}], note, spoken}], faults: string[],
 *   coach: the hand's coachModel rows in play order}}
 */
export function handModel(game, index) {
  const all = handsOf(game);
  const entry = all[index];
  if (!entry) return null;
  const { row, hand } = entry;
  const order = seatOrder(game.position);
  const trump = row.trump && row.trump.suit !== 'joker' ? row.trump : null;
  let broken = false;
  const tricks = hand.tricks.map((t, i) => {
    // The first trick a trump (or a joker) was played to: trump is broken
    // from then on
    let note = '';
    if (!broken && t.cards.some((c) => isTrump(c, trump))) {
      broken = true;
      note = 'Trump broken';
    }
    const auto = list(t.auto);
    const cells = order.map((p) => ({
      position: p,
      face: cardFace(t.cards[p - 1]),
      led: t.lead === p,
      won: t.winner === p,
      auto: auto.includes(p),
    }));
    const said = cells.map((c) => `${plainName(nameOf(game, c.position))} ${c.led ? 'led' : 'played'} the ${c.face.spoken}${c.auto ? ' (a bot played it)' : ''}`);
    return {
      no: i + 1,
      cells,
      note,
      spoken: `Trick ${i + 1}. ${said.join(', ')}. ${plainName(nameOf(game, t.winner))} won.${note ? ` ${note}.` : ''}`,
    };
  });
  const players = order.map((p) => {
    const c = { ...cellOf(row, p), by: bidBy(hand, p) };
    const dealt = sortHand(hand.tricks.map((t) => t.cards[p - 1]), trump).map(cardFace);
    const bidWord = `${c.bore ? boreWords(c.bid) : c.bid}${BY_WORDS[c.by] || ''}`;
    return {
      position: p,
      name: nameOf(game, p),
      bid: c.bid,
      by: c.by,
      took: row.took[p - 1],
      fault: c.fault,
      bore: c.bore,
      boreSet: c.boreSet,
      dealt,
      spoken: `${plainName(nameOf(game, p))}: bid ${bidWord}, took ${row.took[p - 1]}${c.boreSet ? ', set' : c.fault ? ', at fault' : ''}. Dealt ${dealt.map((f) => f.spoken).join(', ')}.`,
    };
  });
  return {
    index,
    count: all.length,
    handNo: row.handNo,
    size: row.handSize,
    trump: handLabel(row.handSize, row.trump),
    trumpCard: cardFace(row.trump),
    dealerName: plainName(nameOf(game, row.dealer)),
    players,
    tricks,
    // the game log's own words for a set hand's faults
    faults: players.filter((p) => p.fault).map((p) => `Fault: ${plainName(p.name)} (bid ${p.bid}, took ${p.took})`),
    coach: (coachModel(game) || []).filter((r) => r.index === index).sort((a, b) => (a.trick ?? 0) - (b.trick ?? 0)),
  };
}
