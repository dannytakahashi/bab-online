/**
 * "Take back control" (the DOM; the real page is table/takeBackButton.test.js):
 * a real button in its HUD slot under my name plate where the layout has the
 * spot, the lazy status pill's action where the table had no room, nowhere
 * otherwise; a press sends the chat line /active and waits.
 */
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';

vi.mock('../../socket/SocketManager.js', () => ({ getSocketManager: () => ({ canSend: () => globalThis.__canSend !== false }) }));
vi.mock('./Toast.js', () => ({ showNotice: vi.fn() }));
vi.mock('../handA11y.js', () => {
  const announcer = () => {
    let log = document.querySelector('.hud-announcer');
    if (!log) {
      log = document.createElement('div');
      log.className = 'hud-announcer';
      log.tabIndex = -1;
      document.body.appendChild(log);
    }
    return log;
  };
  return { announce: vi.fn(), announcer, offerTurnFocus: vi.fn(() => false) };
});

import {
  syncTakeBackButton, takeBackSeatChanged, takeBackRefused, takeBackConnectionLost, takeBackPending, resetTakeBackButton,
  TAKE_BACK_BUTTON_ID, TAKE_BACK_DONE,
} from './TakeBackButton.js';
import { showNotice } from './Toast.js';
import { announce, offerTurnFocus } from '../handA11y.js';
import { applyHudLayout, clearHud } from '../tableHud.js';
import { layoutForViewport } from '../../phaser/layout/computeTableLayout.js';
import { TAKE_BACK_WAIT_MS, TAKE_BACK_LABEL, TAKE_BACK_PENDING_LABEL, TAKE_BACK_SHORT_LABEL, TAKE_BACK_HELD_LINE } from '../../state/takeBack.js';
import { NOTICE } from '../../state/noticeText.js';

const lazy = (over = {}) => ({ isLazy: true, isSpectator: false, position: 1, phase: 'playing', ...over });
const btn = () => document.getElementById(TAKE_BACK_BUTTON_ID);
let sent;

beforeEach(() => {
  vi.useFakeTimers();
  document.body.innerHTML = '';
  const container = document.createElement('div');
  container.id = 'game-container';
  document.body.appendChild(container);
  applyHudLayout(layoutForViewport({ vw: 1280, vh: 800, takeBack: true }));
  sent = [];
  globalThis.__canSend = true;
  window.socket = { connected: true, emit: (event, data) => { sent.push([event, data]); return window.socket; } };
  showNotice.mockClear();
  announce.mockClear();
  offerTurnFocus.mockClear();
});
afterEach(() => {
  resetTakeBackButton();
  clearHud();
  document.body.innerHTML = '';
  delete window.socket;
  vi.useRealTimers();
});

describe('the button', () => {
  it('a real kit button labelled "Take back control", in the HUD slot under my plate', () => {
    syncTakeBackButton(lazy());
    const b = btn();
    expect(b.tagName).toBe('BUTTON');
    expect(b.type).toBe('button');
    expect(b.textContent).toBe(TAKE_BACK_LABEL);
    expect(b.classList.contains('kit-btn')).toBe(true);
    expect(b.classList.contains('kit-btn--primary')).toBe(true);
    expect(b.parentElement.classList.contains('hud-takeback')).toBe(true);
    expect(b.parentElement.parentElement.id).toBe('table-hud');
    expect(b.getAttribute('aria-disabled')).toBeNull();
    // the HUD holds its box from the layout
    const hud = document.getElementById('table-hud');
    expect(hud.dataset.takeBack).toBe('1');
    expect(hud.style.getPropertyValue('--takeback-w')).not.toBe('');
    // again: the same node, once
    syncTakeBackButton(lazy());
    expect(document.querySelectorAll(`#${TAKE_BACK_BUTTON_ID}`)).toHaveLength(1);
  });

  it('only while a bot plays my seat and the game runs', () => {
    syncTakeBackButton(lazy());
    expect(btn()).not.toBeNull();
    syncTakeBackButton(lazy({ isLazy: false }));
    expect(btn()).toBeNull();
    syncTakeBackButton(lazy({ isSpectator: true }));
    expect(btn()).toBeNull();
    syncTakeBackButton(lazy({ phase: 'ended' }));
    expect(btn()).toBeNull();
  });

  it('no spot in the layout yet (the lazy relayout still to come): nowhere, never in the pill', () => {
    applyHudLayout(layoutForViewport({ vw: 1280, vh: 800 }));
    const pill = document.createElement('div');
    pill.id = 'spectating-indicator';
    pill.dataset.kind = 'lazy';
    document.getElementById('table-hud').appendChild(pill);
    syncTakeBackButton(lazy());
    expect(btn()).toBeNull();
  });

  it('a table with no room for the spot (takeBack null): the lazy pill holds it as its action', () => {
    const L = layoutForViewport({ vw: 360, vh: 400, takeBack: true });
    expect(L.takeBack).toBeNull();
    applyHudLayout(L);
    expect(document.getElementById('table-hud').dataset.takeBack).toBe('none');
    const pill = document.createElement('div');
    pill.id = 'spectating-indicator';
    pill.dataset.kind = 'lazy';
    document.getElementById('table-hud').appendChild(pill);
    syncTakeBackButton(lazy());
    expect(btn().parentElement).toBe(pill);
    expect(pill.classList.contains('has-action')).toBe(true);
    expect(btn().classList.contains('spectating-indicator__action')).toBe(true);
    expect(btn().classList.contains('kit-btn')).toBe(false);
    // the pill is narrow: the short label, the whole one as its name
    expect(btn().textContent).toBe(TAKE_BACK_SHORT_LABEL);
    expect(btn().getAttribute('aria-label')).toBe(TAKE_BACK_LABEL);
    // waiting there: dimmed and busy, same words
    btn().click();
    expect(btn().textContent).toBe(TAKE_BACK_SHORT_LABEL);
    expect(btn().getAttribute('aria-disabled')).toBe('true');
    expect(btn().getAttribute('aria-busy')).toBe('true');
    // room again (a resize): back under my plate, the whole label, its own name
    takeBackRefused();
    applyHudLayout(layoutForViewport({ vw: 1280, vh: 800, takeBack: true }));
    btn().focus();
    syncTakeBackButton(lazy());
    expect(btn().parentElement.classList.contains('hud-takeback')).toBe(true);
    expect(btn().textContent).toBe(TAKE_BACK_LABEL);
    expect(btn().getAttribute('aria-label')).toBeNull();
    expect(pill.classList.contains('has-action')).toBe(false);
    // a keyboard user's focus moves with it
    expect(document.activeElement).toBe(btn());
  });
});

describe('a press', () => {
  it('sends exactly what typing /active sends, then waits: disabled, busy, "Taking back…"', () => {
    syncTakeBackButton(lazy());
    btn().click();
    expect(sent).toEqual([['chatMessage', { message: '/active' }]]);
    expect(takeBackPending()).toBe(true);
    expect(btn().getAttribute('aria-disabled')).toBe('true');
    expect(btn().getAttribute('aria-busy')).toBe('true');
    expect(btn().textContent).toBe(TAKE_BACK_PENDING_LABEL);
    // still focusable (aria-disabled, not disabled), and a second click sends nothing
    expect(btn().disabled).toBe(false);
    btn().click();
    expect(sent).toHaveLength(1);
  });

  it('keyboard: Enter / Space on the focused button are its click (a real <button>)', () => {
    syncTakeBackButton(lazy());
    btn().focus();
    expect(document.activeElement).toBe(btn());
    expect(btn().tabIndex).toBe(0);
  });

  it('my seat comes back: the button goes, and that is said once', () => {
    const s = lazy();
    syncTakeBackButton(s);
    btn().click();
    s.isLazy = false;
    takeBackSeatChanged(s);
    expect(btn()).toBeNull();
    expect(takeBackPending()).toBe(false);
    expect(announce).toHaveBeenCalledWith(TAKE_BACK_DONE);
    // a lazy flip with no press waiting says nothing
    announce.mockClear();
    s.isLazy = true;
    takeBackSeatChanged(s);
    expect(btn().getAttribute('aria-disabled')).toBeNull();
    expect(announce).not.toHaveBeenCalled();
  });

  it('said even when a redraw (the relayout of my seat\'s box) hides it before the seat change is handled', () => {
    // GameScene.handlePlayerActiveMode: syncTutorial relays out (and syncs the
    // button) before takeBackSeatChanged
    const s = lazy();
    syncTakeBackButton(s);
    btn().click();
    s.isLazy = false;
    syncTakeBackButton(s);
    expect(btn()).toBeNull();
    expect(announce).toHaveBeenCalledWith(TAKE_BACK_DONE);
    takeBackSeatChanged(s);
    expect(announce).toHaveBeenCalledTimes(1);
  });

  it('never said when no press waited, or when the game ended under a waiting press', () => {
    const s = lazy();
    syncTakeBackButton(s);
    s.isLazy = false;
    takeBackSeatChanged(s);
    expect(announce).not.toHaveBeenCalled();
    s.isLazy = true;
    syncTakeBackButton(s);
    btn().click();
    syncTakeBackButton({ ...s, isLazy: false, phase: 'ended' });
    expect(btn()).toBeNull();
    expect(takeBackPending()).toBe(false);
    expect(announce).not.toHaveBeenCalled();
  });

  it('it goes while focused (a keyboard press answered): focus goes to the table, never the body', () => {
    const s = lazy();
    syncTakeBackButton(s);
    btn().focus();
    btn().click();
    s.isLazy = false;
    takeBackSeatChanged(s);
    expect(btn()).toBeNull();
    expect(document.activeElement).toBe(document.querySelector('.hud-announcer'));
    // (and on to my hand when it is my turn to play)
    expect(offerTurnFocus).toHaveBeenCalledTimes(1);
  });

  it('it goes unfocused: focus is left where it is', () => {
    const s = lazy();
    syncTakeBackButton(s);
    const other = document.createElement('button');
    document.body.appendChild(other);
    other.focus();
    s.isLazy = false;
    takeBackSeatChanged(s);
    expect(document.activeElement).toBe(other);
    expect(offerTurnFocus).not.toHaveBeenCalled();
  });

  it('a paused table holds the line ("This will happen when it resumes."): it keeps waiting, past the wait', () => {
    const s = lazy();
    syncTakeBackButton(s);
    btn().click();
    takeBackRefused({ message: TAKE_BACK_HELD_LINE });
    vi.advanceTimersByTime(TAKE_BACK_WAIT_MS * 10);
    expect(btn().getAttribute('aria-disabled')).toBe('true');
    btn().click();
    expect(sent).toHaveLength(1);
    // the resume runs it: back in control
    s.isLazy = false;
    takeBackSeatChanged(s);
    expect(btn()).toBeNull();
    expect(announce).toHaveBeenCalledWith(TAKE_BACK_DONE);
  });

  it('a held line whose connection dropped (the server drops it): live again', () => {
    syncTakeBackButton(lazy());
    btn().click();
    takeBackRefused({ message: TAKE_BACK_HELD_LINE });
    takeBackConnectionLost();
    expect(takeBackPending()).toBe(false);
    expect(btn().getAttribute('aria-disabled')).toBeNull();
    expect(btn().textContent).toBe(TAKE_BACK_LABEL);
    // with nothing waiting: nothing to do
    takeBackConnectionLost();
    expect(btn().textContent).toBe(TAKE_BACK_LABEL);
  });

  it('nothing changes within the wait: live again', () => {
    syncTakeBackButton(lazy());
    btn().click();
    vi.advanceTimersByTime(TAKE_BACK_WAIT_MS);
    expect(btn().getAttribute('aria-disabled')).toBeNull();
    expect(btn().getAttribute('aria-busy')).toBeNull();
    expect(btn().textContent).toBe(TAKE_BACK_LABEL);
    btn().click();
    expect(sent).toHaveLength(2);
  });

  it('the server refused the line: live again at once', () => {
    syncTakeBackButton(lazy());
    btn().click();
    takeBackRefused();
    expect(btn().getAttribute('aria-disabled')).toBeNull();
    expect(btn().textContent).toBe(TAKE_BACK_LABEL);
  });

  it('offline or while the session is restored: the reconnecting notice, nothing sent, nothing waits', () => {
    syncTakeBackButton(lazy());
    window.socket.connected = false;
    btn().click();
    expect(sent).toEqual([]);
    expect(showNotice).toHaveBeenCalledWith(NOTICE.RECONNECTING);
    expect(btn().getAttribute('aria-disabled')).toBeNull();
    window.socket.connected = true;
    globalThis.__canSend = false;
    btn().click();
    expect(sent).toEqual([]);
    expect(takeBackPending()).toBe(false);
  });
});
