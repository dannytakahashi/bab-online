/**
 * The hand history viewer's models (owner 2026-11-28): the list row, the
 * scorecard (state/scorecard.js), and a hand trick by trick, all
 * from the viewer's own seat.
 */
import { describe, it, expect } from 'vitest';
import { cardFace, sortHand, seatOrder, listRow, sheetModel, handModel, coachModel, validGame, validDetail, dateLabel } from './gameHistory.js';
import { buildScorecard } from './scorecard.js';
import { historyCoach, historyGame, historyRow } from '../testing/historyGame.js';

const C = (rank, suit) => ({ rank, suit });

describe('cards', () => {
  it('draws an index and a suit mark, coloured by suit, the jokers by name', () => {
    expect(cardFace(C('10', 'hearts'))).toEqual({ rank: '10', symbol: '♥', suit: 'hearts', joker: false, spoken: '10 of hearts' });
    // a four-colour deck: every suit its own colour key, the jokers theirs
    expect(['spades', 'hearts', 'diamonds', 'clubs'].map((s) => cardFace(C('5', s)).suit)).toEqual(['spades', 'hearts', 'diamonds', 'clubs']);
    expect(cardFace(C('HI', 'joker')).suit).toBe('joker');
    expect(cardFace(C('K', 'spades'))).toMatchObject({ rank: 'K', symbol: '♠', suit: 'spades', spoken: 'king of spades' });
    expect(cardFace(C('HI', 'joker'))).toMatchObject({ rank: 'HI', joker: true, spoken: 'high joker' });
    expect(cardFace(C('LO', 'joker'))).toMatchObject({ rank: 'LO', joker: true, spoken: 'low joker' });
    expect(cardFace(null).spoken).toBe('unknown card');
  });

  it('sorts a dealt hand: jokers, the trump suit, then the other suits, high to low', () => {
    const hand = [C('2', 'clubs'), C('K', 'hearts'), C('LO', 'joker'), C('3', 'diamonds'), C('A', 'hearts'), C('9', 'spades'), C('HI', 'joker')];
    expect(sortHand(hand, C('7', 'hearts')).map((c) => `${c.rank}${c.suit[0]}`)).toEqual(['HIj', 'LOj', 'Ah', 'Kh', '9s', '2c', '3d']);
    expect(sortHand(hand, C('HI', 'joker')).map((c) => `${c.rank}${c.suit[0]}`)).toEqual(['HIj', 'LOj', '9s', 'Ah', 'Kh', '2c', '3d']);
  });
});

describe('the viewer\'s seats', () => {
  it('me, my partner, then the next seat in turn and its partner', () => {
    expect(seatOrder(1)).toEqual([1, 3, 2, 4]);
    expect(seatOrder(2)).toEqual([2, 4, 3, 1]);
    expect(seatOrder(4)).toEqual([4, 2, 1, 3]);
    // a record that no longer names the viewer's seat is read from seat 1
    expect(seatOrder(null)).toEqual([1, 3, 2, 4]);
  });
});

describe('the list row', () => {
  it('reads the result from the viewer\'s team', () => {
    const r = listRow(historyRow(), { locale: 'en-US' });
    expect(r).toMatchObject({ gameId: 'g-1', result: 'won', resultLabel: 'Won', letters: ['b', 'a'], mine: 31, theirs: -30, partner: 'dee', opponents: ['cy', 'al'] });
    expect(r.date).toBe(dateLabel(Date.UTC(2026, 10, 27, 20, 0), 'en-US'));
    expect(r.spoken).toContain('Won 31 to minus 30, with dee against cy and al');
    expect(listRow(historyRow({ position: 1 }))).toMatchObject({ result: 'lost', letters: ['a', 'b'], mine: -30, theirs: 31, partner: 'cy', opponents: ['bo', 'dee'] });
    expect(listRow(historyRow({ scores: [40, 40] })).result).toBe('tied');
  });

  it('refuses a row it cannot draw', () => {
    expect(validGame(historyRow())).toBe(true);
    for (const bad of [null, {}, historyRow({ gameId: '' }), historyRow({ names: ['a'] }), historyRow({ scores: [1] })]) expect(validGame(bad)).toBe(false);
  });
});

describe('the scorecard', () => {
  const m = sheetModel(historyGame());

  it('is the results screen\'s card for the same rows, seen from the viewer\'s seat', () => {
    const g = historyGame();
    const card = buildScorecard({ rows: g.scorecard, me: 2, name: (p) => g.names[p - 1] });
    expect(m.players).toEqual(card.players);
    expect(m.groups).toEqual(card.groups);
    expect(m.scores).toEqual(card.scores);
    expect(m.rows.map((r) => r.scores)).toEqual(card.rows.map((r) => r.scores));
    expect(m.rows.map((r) => r.cells.map(({ by, ...c }) => c))).toEqual(card.rows.map((r) => r.cells));
    expect(m.rows.map((r) => [r.index, r.handNo, r.hand.size, r.dealerName])).toEqual([[0, 6, 2, 'al'], [1, 7, 1, 'bo']]);
  });

  it('keeps each pair\'s names and colour from every seat', () => {
    const seen = [1, 2, 3, 4, null].map((position) => sheetModel(historyGame({ position })).groups.map((g) => `${g.label} ${g.letter}`));
    expect(seen).toEqual([
      ['al & cy a', 'bo & dee b'], ['bo & dee b', 'cy & al a'], ['cy & al a', 'dee & bo b'], ['dee & bo b', 'al & cy a'], ['al & cy a', 'bo & dee b'],
    ]);
  });

  it('marks a bore, a bid a bot made and the bid clock\'s, drawn and spoken', () => {
    const [h1, h2] = m.rows;
    expect(h2.cells.map((c) => [c.bid, c.bore, c.by])).toEqual([['0', false, 'player'], ['0', false, 'player'], ['0', false, 'bot'], ['B', true, 'player']]);
    expect(h1.redeals).toEqual([{ cells: [{ bid: '0', by: 'player' }, { bid: '0', by: 'timeout' }, { bid: '0', by: 'player' }, { bid: '0', by: 'player' }] }]);
    expect(h2.redeals).toEqual([]);
    expect(h1.spoken).toBe('Hand 2, spades. Dealer al. bo bid 1, took 1. dee bid 0, took 0. cy bid 1, took 0, at fault. al bid 1, took 1. bo and dee 11, plus 11. cy and al minus 20, minus 20. Redealt once first.');
    expect(h2.spoken).toContain('cy bid 0 (a bot bid for them), took 0.');
    const twice = historyGame();
    twice.hands[0].redeals.push({ bids: ['0', '0', '0', '0'], botBids: [1], timeoutBids: [] });
    expect(sheetModel(twice).rows[0].spoken).toMatch(/Redealt 2 times first\.$/);
    expect(sheetModel(twice).rows[0].redeals[1].cells.map((c) => c.by)).toEqual(['player', 'player', 'player', 'bot']);
  });

  it('leaves out a hand without its scorecard row or with a trick missing', () => {
    const g = historyGame();
    g.scorecard = g.scorecard.slice(1);
    expect(sheetModel(g).rows.map((r) => r.handNo)).toEqual([7]);
    const short = historyGame();
    short.hands[0].tricks.pop();
    expect(sheetModel(short).rows.map((r) => r.handNo)).toEqual([7]);
    expect(validDetail(historyGame())).toBe(true);
    expect(validDetail(historyGame({ hands: [] }))).toBe(false);
  });
});

describe('a hand', () => {
  const m = handModel(historyGame(), 0);

  it('shows who led, who won and a card a bot played, a column per seat in the viewer\'s order', () => {
    expect(m).toMatchObject({ index: 0, count: 2, handNo: 6, size: 2, dealerName: 'al' });
    expect(m.trumpCard).toMatchObject({ rank: '7', symbol: '♠' });
    const [t1, t2] = m.tricks;
    expect(t1.cells.map((c) => [c.position, c.face.rank + c.face.symbol, c.led, c.won, c.auto])).toEqual([
      [2, 'A♥', true, true, false], [4, 'K♥', false, false, false], [3, '10♥', false, false, false], [1, '2♥', false, false, false],
    ]);
    expect(t1.note).toBe('');
    expect(t2.cells.map((c) => [c.position, c.won, c.auto])).toEqual([[2, false, false], [4, false, false], [3, false, true], [1, true, false]]);
    // al's joker is the first trump of the hand
    expect(t2.note).toBe('Trump broken');
    expect(t2.spoken).toBe('Trick 2. bo led the 3 of clubs, dee played the 5 of clubs, cy played the 4 of clubs (a bot played it), al played the low joker. al won. Trump broken.');
  });

  it('rebuilds each seat\'s dealt hand from its plays, with its bid, tricks and fault', () => {
    expect(m.players.map((p) => [p.name, p.bid, p.took, p.fault, p.dealt.map((f) => f.rank + f.symbol)])).toEqual([
      ['bo', '1', 1, false, ['A♥', '3♣']],
      ['dee', '0', 0, false, ['K♥', '5♣']],
      ['cy', '1', 0, true, ['10♥', '4♣']],
      ['al', '1', 1, false, ['LO★', '2♥']],
    ]);
    expect(m.faults).toEqual(['Fault: cy (bid 1, took 0)']);
  });

  it('says each seat\'s bid as the scorecard does: a bore in words, who really bid, a fault', () => {
    expect(m.players[2].spoken).toBe('cy: bid 1, took 0, at fault. Dealt 10 of hearts, 4 of clubs.');
    const said = handModel(historyGame(), 1).players.map((p) => p.spoken);
    expect(said[2]).toContain('cy: bid 0 (a bot bid for them), took 0.');
    expect(said[3]).toContain('al: bid a bore, took 1.');
  });

  it('a no-trump hand never says trump broken; an index past the game is nothing', () => {
    const h2 = handModel(historyGame(), 1);
    expect(h2.tricks.map((t) => t.note)).toEqual(['']);
    expect(h2.players.find((p) => p.name === 'cy').by).toBe('bot');
    expect(handModel(historyGame(), 2)).toBeNull();
    expect(handModel(historyGame(), -1)).toBeNull();
  });
});

describe('the coach', () => {
  const coached = (coach, over = {}) => historyGame({ coach, ...over });

  it('puts each move beside the Mary bot\'s, the worst first, and says it in one sentence', () => {
    const rows = coachModel(coached(historyCoach()));
    expect(rows.map((r) => [r.index, r.trick, r.where, r.verbs, r.cost])).toEqual([
      [0, 2, 'Hand of 2 · Trick 2', ['led', 'leads'], '−23%'],
      [1, null, 'Hand of 1 · Bid', ['bid', 'bids'], '−9%'],
      [0, null, 'Hand of 2 · Bid', ['bid', 'bids'], '−4%'],
    ]);
    expect(rows[0].own.face).toEqual(cardFace(C('3', 'clubs')));
    expect(rows[0].mary.face).toEqual(cardFace(C('A', 'hearts')));
    expect(rows[1]).toMatchObject({ own: { bid: '0', bore: false }, mary: { bid: '2B', bore: true } });
    expect(rows.map((r) => r.spoken)).toEqual([
      'Hand of 2, trick 2. You led the 3 of clubs. The Mary bot leads the ace of hearts. It lowered your team\'s chance to win by 23 percent.',
      'Hand of 1, bid. You bid 0. The Mary bot bids a double bore. It lowered your team\'s chance to win by 9 percent.',
      'Hand of 2, bid. You bid 1. The Mary bot bids 0. It lowered your team\'s chance to win by 4 percent.',
    ]);
  });

  it('a card that followed is played, not led, and the moves are the asker\'s seat\'s', () => {
    const [r] = coachModel(coached([{ handNo: 6, cost: 5, trick: 2, card: C('2', 'hearts') }], { position: 1 }));
    expect(r.spoken).toContain('You played the low joker. The Mary bot plays the 2 of hearts.');
  });

  it('nothing cost much is an empty list; no key is nothing', () => {
    expect(coachModel(coached([]))).toEqual([]);
    expect(coachModel(historyGame())).toBeNull();
    expect(coachModel(coached('x'))).toBeNull();
  });

  it('drops an entry it cannot read, and is nothing when none is left', () => {
    const card = C('A', 'hearts');
    const bad = [
      null, 'x', {}, { handNo: 3, cost: 5, bid: '2' }, { handNo: 6, cost: '5', bid: '2' }, { handNo: 6, bid: '2' }, { handNo: 6, cost: 5 }, { handNo: 6, cost: 5, bid: 2 }, { handNo: 6, cost: 5, bid: '5B' },
      { handNo: 6, cost: 5, trick: 0, card }, { handNo: 6, cost: 5, trick: 3, card }, { handNo: 6, cost: 5, card }, { handNo: 6, cost: 5, trick: 1 }, { handNo: 6, cost: 5, trick: 1, card: C('1', 'hearts') },
    ];
    expect(coachModel(coached([...bad, ...historyCoach()]))).toHaveLength(3);
    for (const b of bad) expect(coachModel(coached([b])), JSON.stringify(b)).toBeNull();
    expect(coachModel(coached(historyCoach(), { position: null }))).toBeNull();
  });

  it('a hand has its own moves in play order, the bid first', () => {
    const g = coached([...historyCoach(), { handNo: 6, cost: 3, trick: 1, card: C('3', 'clubs') }]);
    expect(handModel(g, 0).coach.map((r) => r.where)).toEqual(['Hand of 2 · Bid', 'Hand of 2 · Trick 1', 'Hand of 2 · Trick 2']);
    expect(handModel(g, 1).coach.map((r) => r.cost)).toEqual(['−9%']);
    expect(handModel(historyGame(), 0).coach).toEqual([]);
  });
});
