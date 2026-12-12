/**
 * "Take back control" (the DOM; the real page is table/takeBackButton.test.js):
 * a real button in its HUD slot under my name plate where the layout has the
 * spot, the lazy status pill's action where the table had no room, nowhere
 * otherwise; a press sends the chat line /active and waits.
 */
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';

vi.mock('../../socket/SocketManager.js', () => ({ getSocketManager: () => ({ canSend: () => globalThis.__canSend !== false }) }));
vi.mock('./Toast.js', () => ({ showNotice: vi.fn() }));
vi.mock('../handA11y.js', () => ({ announce: vi.fn() }));

import {
  syncTakeBackButton, takeBackSeatChanged, takeBackRefused, takeBackPending, resetTakeBackButton, TAKE_BACK_BUTTON_ID, TAKE_BACK_DONE,
} from './TakeBackButton.js';
import { showNotice } from './Toast.js';
import { announce } from '../handA11y.js';
import { applyHudLayout, clearHud } from '../tableHud.js';
import { layoutForViewport } from '../../phaser/layout/computeTableLayout.js';
import { TAKE_BACK_WAIT_MS, TAKE_BACK_LABEL, TAKE_BACK_PENDING_LABEL } from '../../state/takeBack.js';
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
