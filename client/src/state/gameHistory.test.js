/**
 * The hand history viewer's models (owner 2026-11-28): the list row, the
 * score sheet in the owner's column order, and a hand trick by trick, all
 * from the viewer's own seat.
 */
import { describe, it, expect } from 'vitest';
import { cardFace, sortHand, seatOrder, listRow, sheetModel, handModel, validGame, validDetail, dateLabel } from './gameHistory.js';
import { historyGame, historyRow } from '../testing/historyGame.js';

const C = (rank, suit) => ({ rank, suit });

describe('cards', () => {
  it('draws an index and a suit mark, red for hearts and diamonds, the jokers by name', () => {
    expect(cardFace(C('10', 'hearts'))).toEqual({ rank: '10', symbol: '♥', suit: 'hearts', red: true, joker: false, spoken: '10 of hearts' });
    // a four-colour deck: every suit its own colour key, the jokers theirs
    expect(['spades', 'hearts', 'diamonds', 'clubs'].map((s) => cardFace(C('5', s)).suit)).toEqual(['spades', 'hearts', 'diamonds', 'clubs']);
    expect(cardFace(C('HI', 'joker')).suit).toBe('joker');
    expect(cardFace(C('K', 'spades'))).toMatchObject({ rank: 'K', symbol: '♠', red: false, spoken: 'king of spades' });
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
    expect(r).toMatchObject({ gameId: 'g-1', result: 'won', resultLabel: 'Won', mine: 31, theirs: -30, partner: 'dee', opponents: ['cy', 'al'] });
    expect(r.date).toBe(dateLabel(Date.UTC(2026, 10, 27, 20, 0), 'en-US'));
    expect(r.spoken).toContain('Won 31 to -30, with dee against cy and al');
    expect(listRow(historyRow({ position: 1 }))).toMatchObject({ result: 'lost', mine: -30, theirs: 31, partner: 'cy', opponents: ['bo', 'dee'] });
    expect(listRow(historyRow({ scores: [40, 40] })).result).toBe('tied');
  });

  it('refuses a row it cannot draw', () => {
    expect(validGame(historyRow())).toBe(true);
    for (const bad of [null, {}, historyRow({ gameId: '' }), historyRow({ names: ['a'] }), historyRow({ scores: [1] })]) expect(validGame(bad)).toBe(false);
  });
});

describe('the score sheet', () => {
  const m = sheetModel(historyGame());

  it('has the owner\'s columns: my team\'s two bids, tricks and points, then the opponents\', then the game score', () => {
    expect(m.players.map((p) => p.name)).toEqual(['bo', 'dee', 'cy', 'al']);
    const [h1, h2] = m.rows;
    expect(h1).toMatchObject({ handNo: 6, size: 2, dealerName: 'al', score: [11, -20] });
    expect(h1.trump).toMatchObject({ symbol: '♠', red: false });
    expect(h1.mine.cells.map((c) => c.bid)).toEqual(['1', '0']);
    expect(h1.mine).toMatchObject({ took: 1, points: 11, pointsLabel: '+11', set: false });
    expect(h1.theirs.cells.map((c) => c.bid)).toEqual(['1', '1']);
    expect(h1.theirs).toMatchObject({ took: 1, points: -20, pointsLabel: '−20', set: true });
    // cy is the player at fault
    expect(h1.theirs.cells.map((c) => c.fault)).toEqual([true, false]);
    expect(h2).toMatchObject({ handNo: 7, size: 1, dealerName: 'bo', score: [11, 0] });
    expect(h2.trump).toMatchObject({ symbol: 'HI', joker: true });
    expect(m.final).toEqual([11, 0]);
  });

  it('marks a bore, a bid a bot made and the bid clock\'s', () => {
    const [h1, h2] = m.rows;
    expect(h2.theirs.cells.map((c) => [c.bid, c.bore, c.by])).toEqual([['0', false, 'bot'], ['B', true, 'player']]);
    expect(h1.redeals).toEqual([{ cells: [{ bid: '0', by: 'player' }, { bid: '0', by: 'timeout' }, { bid: '0', by: 'player' }, { bid: '0', by: 'player' }] }]);
    expect(h2.redeals).toEqual([]);
    expect(h2.spoken).toContain('cy bid 0 (a bot bid for them)');
  });

  it('seen from the other team the same hand is theirs', () => {
    const other = sheetModel(historyGame({ position: 1 }));
    expect(other.players.map((p) => p.name)).toEqual(['al', 'cy', 'bo', 'dee']);
    expect(other.rows[0].mine).toMatchObject({ took: 1, points: -20, set: true });
    expect(other.rows[0].score).toEqual([-20, 11]);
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

  it('a no-trump hand never says trump broken; an index past the game is nothing', () => {
    const h2 = handModel(historyGame(), 1);
    expect(h2.tricks.map((t) => t.note)).toEqual(['']);
    expect(h2.players.find((p) => p.name === 'cy').by).toBe('bot');
    expect(handModel(historyGame(), 2)).toBeNull();
    expect(handModel(historyGame(), -1)).toBeNull();
  });
});
