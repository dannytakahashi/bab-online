import { describe, it, expect } from 'vitest';
import { lobbySlot } from './lobbySlot.js';

const rows = (...ready) => ready.map((r, i) => ({ username: `p${i}`, ready: r }));

describe('the game lobby\'s main button', () => {
  it('says how many are missing, disabled, until the table has its players (3 in Get Your Bid)', () => {
    expect(lobbySlot({ members: rows(false, false) })).toEqual({ action: null, label: 'Waiting for 2 more...', caption: null });
    expect(lobbySlot({ members: rows(true, false), seats: 3, isReady: true })).toEqual({ action: null, label: 'Waiting for 1 more...', caption: null });
  });

  it('Ready, then Unready with who it waits for above it', () => {
    expect(lobbySlot({ members: rows(false, false, false, false) })).toEqual({ action: 'ready', label: 'Ready', caption: null });
    expect(lobbySlot({ members: rows(true, false, false, true), isReady: true })).toEqual({ action: 'unready', label: 'Unready', caption: 'Waiting for 2 players to ready up' });
    expect(lobbySlot({ members: rows(true, true, false), seats: 3, isReady: true }).caption).toBe('Waiting for 1 player to ready up');
  });

  it('counts no bot (they ready themselves), and no more than the table\'s places', () => {
    const bots = [1, 2].map((i) => ({ username: `b${i}`, ready: false, isBot: true }));
    expect(lobbySlot({ members: [...rows(true, false), ...bots], isReady: true }).caption).toBe('Waiting for 1 player to ready up');
    // sitting-out bots count for nothing
    expect(lobbySlot({ members: [...rows(true, false, false, false, false), ...bots.map((x) => ({ ...x, ready: true }))], isReady: true }).caption).toBe('Waiting for 3 players to ready up');
    expect(lobbySlot({ members: rows(true, true, true, false, false, false), isReady: true }).caption).toBe('Waiting for 1 player to ready up');
  });

  it('a table full with others: disabled, with what happens above it; a ready player of it may still unready', () => {
    const members = rows(true, true, true, true, false);
    const slot = lobbySlot({ members, watching: true });
    expect(slot).toMatchObject({ action: null, label: 'Table full — you\'ll watch' });
    expect(slot.caption).toMatch(/^The first 4 to tap Ready play; you will watch/);
    expect(lobbySlot({ members, isReady: true })).toEqual({ action: 'unready', label: 'Unready', caption: null });
  });
});
