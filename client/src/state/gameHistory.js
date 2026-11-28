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
 *   sheetModel  one game: the owner's score sheet, a row per hand
 *               (Hand, Trump, Dealer, my team's two bids / tricks / points,
 *               the opponents' two bids / tricks / points, the game score)
 *   handModel   one hand: the four dealt hands (every dealt card is played,
 *               so a seat's hand is its cards in the tricks), the bids, and
 *               a row per trick with a column per seat
 *
 * Every model is seen from the viewer's own seat (`game.position`; seat 1
 * when the record no longer names it): me, my partner, then the two
 * opponents in turn order.
 *
 * Pure: no DOM, no socket. Seat arrays on the wire are by position - 1.
 */

import { seatsAround, team } from '../utils/positions.js';
import { cellOf, handLabel, plainName, signed, validRow } from './scorecard.js';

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
  if (!isCard(card)) return { rank: '?', symbol: '', suit: '', red: false, joker: false, spoken: 'unknown card' };
  if (card.suit === 'joker') {
    const hi = card.rank === 'HI';
    return { rank: hi ? 'HI' : 'LO', symbol: '★', suit: 'joker', red: false, joker: true, spoken: hi ? 'high joker' : 'low joker' };
  }
  return {
    rank: card.rank,
    symbol: SUITS[card.suit],
    // the page draws a four-colour deck by suit (owner 2026-11-28)
    suit: card.suit,
    red: card.suit === 'hearts' || card.suit === 'diamonds',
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
 * @returns {{gameId, date, result: 'won'|'lost'|'tied', resultLabel, mine, theirs, partner, opponents: string[], spoken}}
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
    partner: partnerName,
    opponents,
    spoken: `${date ? `${date}. ` : ''}${resultLabel} ${mine} to ${theirs}, with ${plainName(partnerName)} against ${plainName(opponents[0])} and ${plainName(opponents[1])}`,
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

/** A bid cell of the sheet: the scorecard's cell plus who really made the bid. */
function bidCell(row, pos, hand) {
  const c = cellOf(row, pos);
  const by = list(hand.botBids).includes(pos) ? 'bot' : (list(hand.timeoutBids).includes(pos) ? 'timeout' : 'player');
  return { ...c, by };
}

const BY_WORDS = { bot: ' (a bot bid for them)', timeout: ' (out of time)' };

function side(row, hand, pair, names) {
  const t = teamIndex(pair[0]);
  const cells = pair.map((p) => bidCell(row, p, hand));
  const took = row.took[pair[0] - 1] + row.took[pair[1] - 1];
  const points = row.points[t];
  return {
    cells,
    took,
    points,
    pointsLabel: signed(points),
    set: Array.isArray(row.set) ? row.set[t] === true : points < 0,
    spoken: `${cells.map((c, i) => `${names[i]} bid ${c.bid}${BY_WORDS[c.by] || ''}`).join(', ')}; took ${took}, ${signed(points)}`,
  };
}

/**
 * The score sheet of one game (the owner's columns):
 *   Hand | Trump | Dealer | me | partner | Took | Pts | opp | opp | Took | Pts | Score
 * @returns {{players: [{position, name}], rows: [...], final: [mine, theirs]}}
 */
export function sheetModel(game) {
  const order = seatOrder(game.position);
  const players = order.map((position) => ({ position, name: nameOf(game, position) }));
  const plain = players.map((p) => plainName(p.name));
  const mineT = teamIndex(order[0]);
  const rows = handsOf(game).map(({ row, hand }, index) => {
    const label = { ...handLabel(row.handSize, row.trump), suit: SUITS[row.trump?.suit] ? row.trump.suit : '' };
    const dealerName = plainName(nameOf(game, row.dealer));
    const mine = side(row, hand, [order[0], order[1]], [plain[0], plain[1]]);
    const theirs = side(row, hand, [order[2], order[3]], [plain[2], plain[3]]);
    const score = [row.scores[mineT], row.scores[1 - mineT]];
    const redeals = (Array.isArray(hand.redeals) ? hand.redeals : [])
      .filter((r) => Array.isArray(r?.bids) && r.bids.length === 4)
      .map((r) => ({
        cells: order.map((p) => ({
          bid: String(r.bids[p - 1]),
          by: list(r.botBids).includes(p) ? 'bot' : (list(r.timeoutBids).includes(p) ? 'timeout' : 'player'),
        })),
      }));
    return {
      index,
      handNo: row.handNo,
      size: row.handSize,
      trump: label,
      dealerName,
      mine,
      theirs,
      score,
      redeals,
      spoken: `${label.spoken}. Dealer ${dealerName}. ${mine.spoken}. ${theirs.spoken}. Score ${score[0]} to ${score[1]}.`,
    };
  });
  const last = rows[rows.length - 1];
  return { players, rows, final: last ? last.score : [game.scores[mineT], game.scores[1 - mineT]] };
}

/**
 * One hand, trick by trick.
 * @param {Object} game - gameDetailResponse.game
 * @param {number} index - the hand's index among the sheet's rows
 * @returns {null | {index, count, handNo, size, trump, trumpCard, dealerName,
 *   players: [{position, name, bid, by, took, fault, dealt: face[]}],
 *   tricks: [{no, cells: [{position, face, led, won, auto}], note, spoken}], faults: string[]}}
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
    const c = bidCell(row, p, hand);
    return {
      position: p,
      name: nameOf(game, p),
      bid: c.bid,
      by: c.by,
      took: row.took[p - 1],
      fault: c.fault,
      bore: c.bore,
      boreSet: c.boreSet,
      dealt: sortHand(hand.tricks.map((t) => t.cards[p - 1]), trump).map(cardFace),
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
  };
}
