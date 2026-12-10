/**
 * bids.js mirrors the server's bid totals (CLAUDE.md, client/src/rules: "a
 * bore = the hand, capped at it; mirror the server"). The server sums
 * BID_RANKS (a bore 13 to 16) and caps a team's total at the hand
 * (gameHandlers.js, doneBidding), and blames a player for personalBidValue
 * (a bore is the hand). bids.test.js tests the web copy alone; this holds it
 * to the server's functions on every hand size and every pair of bids.
 */

import { describe, it, expect } from 'vitest';
import { createRequire } from 'node:module';
import { bidTricks, teamBidTotal, BORES } from './bids.js';

const require = createRequire(import.meta.url);
const { BID_RANKS, HAND_PROGRESSION, personalBidValue } = require('../../../server/game/rules.js');

const RULE = 'client/src/rules/bids.js must give the server\'s bid totals (a bore counts as the hand, a team total is capped at the hand; CLAUDE.md, client/src/rules)';
/** The server's team total (gameHandlers.js doneBidding): BID_RANKS summed, capped at the hand. */
const serverTeamTotal = (a, b, hand) => Math.min(hand, (BID_RANKS[a] || 0) + (BID_RANKS[b] || 0));
/** The bids a hand allows: 0..hand and the bores. */
const bidsFor = (hand) => [...Array.from({ length: hand + 1 }, (_, i) => String(i)), ...BORES];

/** Disagreements with the server, as messages naming the bid and the hand. */
function parityProblems(tricks = bidTricks, total = teamBidTotal) {
  const out = [];
  for (const hand of HAND_PROGRESSION) {
    const bids = bidsFor(hand);
    for (const a of bids) {
      if (tricks(a, hand) !== personalBidValue(a, hand)) {
        out.push(`bids.js bidTricks('${a}', ${hand}) = ${tricks(a, hand)}, the server's personalBidValue = ${personalBidValue(a, hand)}`);
      }
      for (const b of bids) {
        if (total(a, b, hand) !== serverTeamTotal(a, b, hand)) {
          out.push(`bids.js teamBidTotal('${a}', '${b}', ${hand}) = ${total(a, b, hand)}, the server's (gameHandlers.js) = ${serverTeamTotal(a, b, hand)}`);
        }
      }
    }
  }
  return out;
}

describe('bids.js against the server', () => {
  it('the bores and hand sizes are the server\'s', () => {
    expect([...BORES].sort()).toEqual(Object.keys(BID_RANKS).filter((k) => k.includes('B')).sort());
    expect(HAND_PROGRESSION.length).toBe(13);
  });

  it('every legal bid and every pair of bids on every hand size gives the server\'s tricks and team total', () => {
    const out = parityProblems();
    if (out.length) throw new Error(`${RULE}:\n  ${out.slice(0, 20).join('\n  ')}${out.length > 20 ? `\n  ... ${out.length - 20} more` : ''}`);
  });

  it('fault injection: a bore counted as 13 uncapped, or a total left uncapped, is caught', () => {
    const boreAs13 = (bid, hand) => (BORES.includes(String(bid)) ? 13 : bidTricks(bid, hand));
    expect(parityProblems(boreAs13).some((m) => m.startsWith("bids.js bidTricks('B', 12) = 13"))).toBe(true);
    const uncapped = (a, b, hand) => (bidTricks(a, hand) ?? 0) + (bidTricks(b, hand) ?? 0);
    expect(parityProblems(bidTricks, uncapped).some((m) => m.startsWith("bids.js teamBidTotal('B', '1', 12) = 13"))).toBe(true);
  });
});
