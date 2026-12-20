/**
 * A small finished game as gameDetailResponse.game carries it (the hand
 * history viewer's tests): two hands seen from seat 2 (bo), partner dee,
 * opponents cy (seat 3, next in turn) and al (seat 1).
 *
 *   hand 1 (2 cards, trump the 7 of spades, dealer al): bo and dee made
 *     their bid; cy and al were set, cy at fault; a bot played seat 3's
 *     second card; an all-zero deal was thrown away first (dee's 0 was
 *     the bid clock's)
 *   hand 2 (1 card, the HI joker turned: no trump, dealer bo): al bored
 *     and made it; a bot bid for cy
 */
const C = (rank, suit) => ({ rank, suit });

export function historyGame(over = {}) {
  return {
    gameId: 'g-1',
    completedAt: Date.UTC(2026, 10, 27, 20, 0),
    names: ['al', 'bo', 'cy', 'dee'],
    position: 2,
    scores: [-30, 31],
    scorecard: [
      { handNo: 6, handSize: 2, trump: C('7', 'spades'), dealer: 1, bids: ['1', '1', '1', '0'], took: [1, 1, 0, 0], points: [-20, 11], scores: [-20, 11], faults: [3], set: [true, false] },
      { handNo: 7, handSize: 1, trump: C('HI', 'joker'), dealer: 2, bids: ['B', '0', '0', '0'], took: [1, 0, 0, 0], points: [20, 0], scores: [0, 11], faults: [], set: [false, false] },
    ],
    hands: [
      {
        handNo: 6,
        tricks: [
          { lead: 2, winner: 2, cards: [C('2', 'hearts'), C('A', 'hearts'), C('10', 'hearts'), C('K', 'hearts')], auto: [] },
          { lead: 2, winner: 1, cards: [C('LO', 'joker'), C('3', 'clubs'), C('4', 'clubs'), C('5', 'clubs')], auto: [3] },
        ],
        botBids: [],
        timeoutBids: [],
        redeals: [{ bids: ['0', '0', '0', '0'], botBids: [], timeoutBids: [4] }],
      },
      {
        handNo: 7,
        tricks: [{ lead: 1, winner: 1, cards: [C('A', 'spades'), C('2', 'spades'), C('3', 'diamonds'), C('4', 'spades')], auto: [] }],
        botBids: [3],
        timeoutBids: [],
        redeals: [],
      },
    ],
    ...over,
  };
}

/** bo's costliest moves of that game, as its `coach` carries them: the worst first, a card and two bids. */
export const historyCoach = () => [
  { handNo: 6, cost: 23, trick: 2, card: C('A', 'hearts') },
  { handNo: 7, cost: 9, bid: '2B' },
  { handNo: 6, cost: 4, bid: '0' },
];

/** The same game as a row of gameHistoryResponse.games. */
export function historyRow(over = {}) {
  const { gameId, completedAt, names, position, scores } = historyGame();
  return { gameId, completedAt, names, position, scores, ...over };
}
