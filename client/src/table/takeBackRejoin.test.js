/**
 * "Take back control" after a rejoin onto my bot-played seat (contract v2
 * fixture lazy-watcher: a /lazy owner back from another socket, the server's
 * rejoinSuccess with viewer role lazyWatcher in the watch view; the same
 * for a resigned seat's owner, docs/claude/server-seats.md "Rejoin as a lazy
 * or resigned owner, and /active"): the button is under my plate from the
 * first render, a press sends /active; a pure spectator never gets one.
 */
import { describe, it, expect, beforeAll, afterAll, vi } from 'vitest';

vi.mock('../vendor.js', () => ({}));
vi.mock('../socket/createSocket.js', () => ({ createSocket: () => globalThis.__fakeSocket }));
vi.mock('../voice/VoiceChatManager.js', () => ({ getVoiceChatManager: () => globalThis.__fakeVoice }));

let page;
let replay;
let fixtures;
let seqGate;
let hudLayout;
let sock = 0;

beforeAll(async () => {
  replay = await import('../testing/replay.js');
  fixtures = replay.loadV2Fixtures();
  page = await replay.realTablePage({ username: 'max' });
  ({ getSeqGate: seqGate } = await import('../state/SeqGate.js'));
  ({ hudLayout } = await import('../ui/tableHud.js'));
});

afterAll(() => vi.useRealTimers());

const btn = () => document.getElementById('take-back-btn');

/** A fixture on its carrier (a new socket each time: one rejoin per socket). */
function deliver(name) {
  const fx = fixtures.find((f) => f.name === name);
  const snap = JSON.parse(JSON.stringify(fx.snapshot));
  page.socket.reconnect(`sock-fx-${++sock}`);
  page.socket.fire('restoreSessionResponse', { success: true, username: 'max', blockedUsers: [] });
  if (snap.viewer.role === 'spectator') {
    const players = snap.seats.map((s) => ({ position: s.position, username: s.username, socketId: `s${s.position}`, pic: s.pic ?? 1 }));
    page.socket.fire('spectatorJoined', { gameId: snap.gameId, players, trump: snap.trump, snapshot: snap });
  } else {
    page.socket.fire('rejoinSuccess', { gameId: snap.gameId, snapshot: snap, isLazy: snap.viewer.role === 'lazyWatcher' });
  }
  replay.advance(50);
  return snap;
}

describe('"Take back control" after a rejoin onto my bot-played seat', () => {
  it('the watch view of my lazy seat: the button under my plate, the pill\'s caption', () => {
    const snap = deliver('lazy-watcher');
    expect(snap.viewer.position).toBe(2);
    expect(page.session.role).toBe('lazy');
    expect(btn()).not.toBeNull();
    expect(btn().parentElement.classList.contains('hud-takeback')).toBe(true);
    expect(hudLayout().takeBack).toBeTruthy();
    expect(document.getElementById('spectating-indicator').textContent).toBe('A bot is playing for you.');
  });

  it('a press sends /active from the watch view (the server answers with restorePlayerState and playerActiveMode)', () => {
    page.socket.clearEmits();
    btn().click();
    expect(page.socket.emitted('chatMessage').map((d) => d.message)).toEqual(['/active']);
    page.socket.fire('playerActiveMode', { position: 2, username: 'max', pic: 3, seq: seqGate().lastSeq + 1 });
    replay.advance(500);
    expect(btn()).toBeNull();
    expect(hudLayout().takeBack).toBeUndefined();
  });

  it('a pure spectator of a game: no button', () => {
    deliver('spectator-mid-hand');
    expect(btn()).toBeNull();
    expect(hudLayout().takeBack).toBeUndefined();
  });
});
