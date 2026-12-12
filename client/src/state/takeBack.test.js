/**
 * "Take back control" rules (state/takeBack.js): when the button is up (the
 * seats the server's /active takes back: docs/claude/server-seats.md) and
 * what a press does (one /active, then wait, then live again).
 */
import { describe, it, expect, vi, afterEach } from 'vitest';
import {
  takeBackSlot, takeBackVisible, takeBackAnswered, createTakeBack, TAKE_BACK_COMMAND, TAKE_BACK_LABEL, TAKE_BACK_PENDING_LABEL,
  TAKE_BACK_SHORT_LABEL, TAKE_BACK_CAPTION, TAKE_BACK_WAIT_MS, TAKE_BACK_LONGEST, TAKE_BACK_LONGEST_WORDS, TAKE_BACK_HELD_LINE,
} from './takeBack.js';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

const lazySeat = (over = {}) => ({ isLazy: true, isSpectator: false, position: 2, phase: 'playing', ...over });

describe('when the button is up', () => {
  it('a bot plays my own seat (lazy, AFK, replaced, or a resigned seat I rejoined): GameState.isLazy', () => {
    expect(takeBackSlot(lazySeat())).toBe(true);
    expect(takeBackVisible(lazySeat())).toBe(true);
    expect(takeBackVisible(lazySeat({ phase: 'bidding' }))).toBe(true);
  });

  it('never while I play my seat, for a spectator, without a seat or a state', () => {
    expect(takeBackVisible(lazySeat({ isLazy: false }))).toBe(false);
    expect(takeBackVisible(lazySeat({ isSpectator: true }))).toBe(false);
    expect(takeBackVisible(lazySeat({ position: null }))).toBe(false);
    expect(takeBackVisible(null)).toBe(false);
    expect(takeBackSlot(lazySeat({ isSpectator: true }))).toBe(false);
  });

  it('never once the game ended (the server ignores /active then) or off the table', () => {
    for (const phase of ['ended', 'none', 'lobby']) expect(takeBackVisible(lazySeat({ phase })), phase).toBe(false);
    // the layout's spot stays with the lazy seat (the table under the score screen is as it was)
    expect(takeBackSlot(lazySeat({ phase: 'ended' }))).toBe(true);
  });

  it('its words: a plain label, no slash command to type', () => {
    expect(TAKE_BACK_COMMAND).toBe('/active');
    expect(TAKE_BACK_LABEL).toBe('Take back control');
    for (const t of [TAKE_BACK_LABEL, TAKE_BACK_PENDING_LABEL, TAKE_BACK_SHORT_LABEL, TAKE_BACK_CAPTION]) expect(t).not.toMatch(/\//);
    expect(TAKE_BACK_LABEL.startsWith(TAKE_BACK_SHORT_LABEL)).toBe(true);
    expect(TAKE_BACK_LONGEST).toBe(TAKE_BACK_LABEL);
    // two lines: "Take back" / "control"
    expect(TAKE_BACK_LONGEST_WORDS).toBe('Take back'.length);
  });
});

describe('a press answered', () => {
  it('my seat is mine again while the game runs', () => {
    expect(takeBackAnswered(lazySeat({ isLazy: false }))).toBe(true);
    expect(takeBackAnswered(lazySeat({ isLazy: false, phase: 'bidding' }))).toBe(true);
  });

  it('never while a bot still plays it, once the game ended, off the table or for a spectator', () => {
    expect(takeBackAnswered(lazySeat())).toBe(false);
    expect(takeBackAnswered(lazySeat({ isLazy: false, phase: 'ended' }))).toBe(false);
    expect(takeBackAnswered(lazySeat({ isLazy: false, phase: 'none' }))).toBe(false);
    expect(takeBackAnswered(lazySeat({ isLazy: false, isSpectator: true }))).toBe(false);
    expect(takeBackAnswered(lazySeat({ isLazy: false, position: null }))).toBe(false);
    expect(takeBackAnswered(null)).toBe(false);
  });
});

describe('a paused table\'s held line', () => {
  it('is the server\'s own words (seatLifecycle HELD_LINE)', () => {
    const src = readFileSync(resolve(__dirname, '../../../server/socket/seatLifecycle.js'), 'utf8');
    const m = /const HELD_LINE = '([^']+)';/.exec(src);
    expect(m?.[1]).toBe(TAKE_BACK_HELD_LINE);
  });
});

describe('a press', () => {
  afterEach(() => vi.useRealTimers());

  const make = (sendResult = true) => {
    vi.useFakeTimers();
    const sent = [];
    const onChange = vi.fn();
    const t = createTakeBack({ send: (line) => { sent.push(line); return sendResult; }, onChange });
    return { t, sent, onChange };
  };

  it('sends /active once and waits', () => {
    const { t, sent, onChange } = make();
    expect(t.press()).toBe(true);
    expect(sent).toEqual(['/active']);
    expect(t.pending).toBe(true);
    expect(onChange).toHaveBeenCalledTimes(1);
    // a second press while it waits sends nothing
    expect(t.press()).toBe(false);
    expect(sent).toEqual(['/active']);
  });

  it('nothing changed within TAKE_BACK_WAIT_MS: live again, and a new press sends again', () => {
    const { t, sent, onChange } = make();
    t.press();
    vi.advanceTimersByTime(TAKE_BACK_WAIT_MS - 1);
    expect(t.pending).toBe(true);
    vi.advanceTimersByTime(1);
    expect(t.pending).toBe(false);
    expect(onChange).toHaveBeenCalledTimes(2);
    t.press();
    expect(sent).toEqual(['/active', '/active']);
  });

  it('the server refused it: live again at once (no wait left behind)', () => {
    const { t, onChange } = make();
    t.press();
    t.refused();
    expect(t.pending).toBe(false);
    expect(onChange).toHaveBeenCalledTimes(2);
    vi.advanceTimersByTime(TAKE_BACK_WAIT_MS);
    expect(onChange).toHaveBeenCalledTimes(2);
    // a refusal with nothing waiting changes nothing
    t.refused();
    expect(onChange).toHaveBeenCalledTimes(2);
  });

  it('my seat changed (settle): the wait ends', () => {
    const { t } = make();
    t.press();
    t.settle();
    expect(t.pending).toBe(false);
    expect(vi.getTimerCount()).toBe(0);
  });

  it('a line that could not go (offline) leaves nothing waiting', () => {
    const { t, sent, onChange } = make(false);
    expect(t.press()).toBe(false);
    expect(sent).toEqual(['/active']);
    expect(t.pending).toBe(false);
    expect(onChange).not.toHaveBeenCalled();
  });

  it('held by a paused table: waits past TAKE_BACK_WAIT_MS until my seat changes or a refusal', () => {
    const { t, sent, onChange } = make();
    t.press();
    t.held();
    vi.advanceTimersByTime(TAKE_BACK_WAIT_MS * 20);
    expect(t.pending).toBe(true);
    expect(onChange).toHaveBeenCalledTimes(1);
    expect(t.press()).toBe(false);
    expect(sent).toEqual(['/active']);
    // the thaw refuses it (e.g. "Not in lazy mode."): live again
    t.refused();
    expect(t.pending).toBe(false);
    // held with nothing waiting changes nothing
    t.held();
    expect(t.pending).toBe(false);
    expect(onChange).toHaveBeenCalledTimes(2);
  });

  it('reset forgets the wait without a redraw', () => {
    const { t, onChange } = make();
    t.press();
    t.reset();
    expect(t.pending).toBe(false);
    expect(vi.getTimerCount()).toBe(0);
    expect(onChange).toHaveBeenCalledTimes(1);
  });
});
