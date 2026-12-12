/**
 * "Take back control" rules (state/takeBack.js): when the button is up (the
 * seats the server's /active takes back: docs/claude/server-seats.md) and
 * what a press does (one /active, then wait, then live again).
 */
import { describe, it, expect, vi, afterEach } from 'vitest';
import {
  takeBackSlot, takeBackVisible, createTakeBack, TAKE_BACK_COMMAND, TAKE_BACK_LABEL, TAKE_BACK_PENDING_LABEL,
  TAKE_BACK_CAPTION, TAKE_BACK_WAIT_MS, TAKE_BACK_LONGEST, TAKE_BACK_LONGEST_WORDS,
} from './takeBack.js';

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
    for (const t of [TAKE_BACK_LABEL, TAKE_BACK_PENDING_LABEL, TAKE_BACK_CAPTION]) expect(t).not.toMatch(/\//);
    expect(TAKE_BACK_LONGEST).toBe(TAKE_BACK_LABEL);
    // two lines: "Take back" / "control"
    expect(TAKE_BACK_LONGEST_WORDS).toBe('Take back'.length);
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

  it('reset forgets the wait without a redraw', () => {
    const { t, onChange } = make();
    t.press();
    t.reset();
    expect(t.pending).toBe(false);
    expect(vi.getTimerCount()).toBe(0);
    expect(onChange).toHaveBeenCalledTimes(1);
  });
});
