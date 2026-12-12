/**
 * "Take back control" on the real page and scene (owner 2026-12-11: a
 * button instead of typing /active). The recorded live table events-bots-s12,
 * seat 1, stopped on my open turn: no button while I play; /lazy (or an AFK
 * takeover: the same playerLazyMode) puts it right under my name plate, the
 * pill says only "A bot is playing for you."; a press sends the chat line
 * /active and waits; a refusal or the wait running out makes it live again;
 * playerActiveMode takes it (and the spot) away.
 */
import { describe, it, expect, beforeAll, afterAll, vi } from 'vitest';

vi.mock('../vendor.js', () => ({}));
vi.mock('../socket/createSocket.js', () => ({ createSocket: () => globalThis.__fakeSocket }));
vi.mock('../voice/VoiceChatManager.js', () => ({ getVoiceChatManager: () => globalThis.__fakeVoice }));

let page;
let replay;
let log;
let seqGate;
let computeTableLayout;
let intersects;
let hudLayout;
let TAKE_BACK_WAIT_MS;

const ME = 'ios_ann';

beforeAll(async () => {
  replay = await import('../testing/replay.js');
  const rec = replay.loadRecording('events-bots-s12');
  log = rec.logs.seat1;
  page = await replay.realTablePage({ username: ME, socketId: 'ios-h1' });
  ({ getSeqGate: seqGate } = await import('../state/SeqGate.js'));
  ({ computeTableLayout, intersects } = await import('../phaser/layout/computeTableLayout.js'));
  ({ hudLayout } = await import('../ui/tableHud.js'));
  ({ TAKE_BACK_WAIT_MS } = await import('../state/takeBack.js'));
  const k = log.findIndex((e, i) => e.event === 'updateTurn' && e.data.currentTurn === 1 &&
    log.slice(0, i).some((p) => p.event === 'doneBidding'));
  expect(k).toBeGreaterThan(0);
  replay.replayLog(page, log, { to: k + 1 });
  replay.advance(3000);
});

afterAll(() => vi.useRealTimers());

const seq = () => seqGate().lastSeq + 1;
const btn = () => document.getElementById('take-back-btn');
const pill = () => document.getElementById('spectating-indicator');
const sentLines = () => page.socket.emitted('chatMessage').map((d) => d.message);
const goLazy = () => {
  page.socket.fire('playerLazyMode', { position: 1, botUsername: '🤖 Zach', botPic: 7, originalUsername: ME, seq: seq() });
  replay.advance(500);
};

describe('"Take back control" under my seat', () => {
  it('while I play my seat: no button, no spot', () => {
    expect(btn()).toBeNull();
    expect(page.scene.getLayout().takeBack).toBeUndefined();
    expect(hudLayout().takeBack).toBeUndefined();
  });

  it('a bot takes my seat: the button right under my name plate (the bot\'s), above my HSI and voice row', () => {
    goLazy();
    const b = btn();
    expect(b).not.toBeNull();
    expect(b.tagName).toBe('BUTTON');
    expect(b.textContent).toBe('Take back control');
    expect(b.getAttribute('aria-disabled')).toBeNull();
    expect(b.parentElement.classList.contains('hud-takeback')).toBe(true);
    // my plate shows the bot now
    expect(document.querySelector('#player-avatar-container .hud-plate').textContent).toBe('🤖 Zach');
    const L = hudLayout();
    expect(L).toEqual(computeTableLayout({ w: L.w, h: L.h, dpr: L.dpr, isSpectator: false, logW: L.logW, takeBack: true }));
    const self = L.seats.self;
    const r = L.takeBack.rect;
    expect(r.y).toBeGreaterThanOrEqual(self.plate.y + self.plate.h);
    expect(self.hsi.rect.y).toBeGreaterThanOrEqual(r.y + r.h);
    expect(L.voice.rect.y).toBeGreaterThan(self.hsi.rect.y);
    // never over my cards, the bid sheet, my avatar or the frog
    for (const other of [L.hand.rect, L.bidSheet.rect, self.avatar.rect, self.dealer.rect, self.seatBadge.rect]) expect(intersects(r, other)).toBe(false);
    // the HUD places its slot there
    const hud = document.getElementById('table-hud');
    expect(hud.style.getPropertyValue('--takeback-y')).toBe(`${Math.round(r.y * 100) / 100}px`);
  });

  it('the pill says a bot plays for me, never to type /active', () => {
    expect(pill().dataset.kind).toBe('lazy');
    expect(pill().textContent).toBe('A bot is playing for you.');
    expect(pill().textContent).not.toMatch(/\/active/);
    // the button is under my seat, not in the pill
    expect(pill().contains(btn())).toBe(false);
  });

  it('a press sends exactly the chat line /active (no new event), then waits', () => {
    page.socket.clearEmits();
    btn().click();
    expect(sentLines()).toEqual(['/active']);
    expect(page.socket.emittedNames()).toEqual(['chatMessage']);
    expect(btn().getAttribute('aria-disabled')).toBe('true');
    expect(btn().getAttribute('aria-busy')).toBe('true');
    expect(btn().textContent).toBe('Taking back…');
    btn().click();
    expect(sentLines()).toEqual(['/active']);
  });

  it('the server refuses it (serverError for chatMessage): live again', () => {
    page.socket.fire('serverError', { code: 'rejected', message: 'Not in lazy mode.', handler: 'chatMessage' });
    expect(btn().getAttribute('aria-disabled')).toBeNull();
    expect(btn().textContent).toBe('Take back control');
  });

  it('no answer within the wait: live again', () => {
    btn().click();
    expect(btn().getAttribute('aria-disabled')).toBe('true');
    replay.advance(TAKE_BACK_WAIT_MS);
    expect(btn().getAttribute('aria-disabled')).toBeNull();
    expect(sentLines()).toEqual(['/active', '/active']);
  });

  it('a paused table holds the line ("This will happen when it resumes."): it keeps waiting, past the wait', () => {
    page.socket.clearEmits();
    btn().focus();
    btn().click();
    page.socket.fire('serverError', { code: 'rejected', message: 'The game is paused. This will happen when it resumes.', handler: 'chatMessage' });
    replay.advance(TAKE_BACK_WAIT_MS * 3);
    expect(btn().getAttribute('aria-disabled')).toBe('true');
    expect(btn().textContent).toBe('Taking back…');
    btn().click();
    expect(sentLines()).toEqual(['/active']);
  });

  it('back in control (playerActiveMode, here the resume running the held line): the button, its spot and the pill go, and that is said', () => {
    const said = () => [...document.querySelectorAll('.hud-announcer > p')].map((p) => p.textContent);
    expect(said()).not.toContain('You are back in control.');
    expect(document.activeElement).toBe(btn());
    page.socket.fire('playerActiveMode', { position: 1, username: ME, pic: 3, seq: seq() });
    replay.advance(500);
    expect(btn()).toBeNull();
    expect(pill()).toBeNull();
    expect(hudLayout().takeBack).toBeUndefined();
    expect(page.scene.getLayout().voice.tutorial).toBe(true);
    // the screen reader's line, once
    expect(said().filter((t) => t === 'You are back in control.')).toHaveLength(1);
    // the focused button went: focus stays on the table, never the page's body
    expect(document.activeElement).not.toBe(document.body);
    expect(document.activeElement.closest('.hud-announcer, .hud-hand')).not.toBeNull();
  });

  it('idle again (an AFK takeover): the button comes back, live (no wait left over)', () => {
    goLazy();
    expect(btn()).not.toBeNull();
    expect(btn().getAttribute('aria-disabled')).toBeNull();
  });

  it('a resize keeps it under my plate', () => {
    page.scene.relayout();
    const L = hudLayout();
    expect(L.takeBack).toBeTruthy();
    expect(btn().parentElement.classList.contains('hud-takeback')).toBe(true);
  });
});
