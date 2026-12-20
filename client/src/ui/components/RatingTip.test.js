import { describe, it, expect } from 'vitest';
import { explainRating } from './RatingTip.js';

describe('explainRating (the same words in every client)', () => {
  it('mine, another player\'s, one win, as good as Mary, no rating yet', () => {
    const p = (rest) => ({ username: 'kim', ...rest });
    expect(explainRating(p({ rating: 1430, ratingError: 29 }), 'kim')).toBe('Your choices cost about 10 wins in 100. With Mary bots in the other three seats, your team would win about 40 games in 100 instead of 50. The true rating is very likely between 1401 and 1459.');
    expect(explainRating(p({ rating: 1464 }), 'ivy')).toBe("kim's choices cost about 5 wins in 100. With Mary bots in the other three seats, kim's team would win about 45 games in 100 instead of 50.");
    expect(explainRating(p({ rating: 1493 }))).toContain('cost about 1 win in 100.');
    expect(explainRating(p({ rating: 1500 }))).toBe("kim's choices are about as good as the Mary bot's. With Mary bots in the other three seats, kim's team would win about 50 games in 100.");
    expect(explainRating(p({ ratingGames: 22 }))).toBe('8 more games until a first rating.');
    expect(explainRating(p({}))).toBe('');
  });
});
