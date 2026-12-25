/**
 * The web SFU transport against a scripted fake server and a fake
 * RTCPeerConnection (docs/claude/voice.md, "SFU voice (server)": the 15
 * steps of the client protocol; "SFU voice, web"). Each block names the
 * step it checks.
 */
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest';
import {
  SfuTransport, PULL_BATCH, PULL_RETRY_MAX, PULL_SLOW_RETRY_MS, BOOT_HOLD_MS, AWAIT_ROSTER_MS, BUSY_STUCK_MS, ICE_RESTART_MAX_AWAY_MS, STALL_COOLDOWN_MS, CONNECT_TIMEOUT_MS, bundleTagOf, classifyError,
} from './SfuTransport.js';
import { REPLY_TIMEOUT_MS, SerialQueue } from './sfuRequests.js';
import { FakeSfuPC, createFakeSfuServer } from '../../testing/fakeSfu.js';

const settle = async (ms = 0) => {
  await vi.advanceTimersByTimeAsync(ms);
  for (let i = 0; i < 30; i++) await Promise.resolve();
};

function setup({ mic = null, socketId = 'sock-1', place = 'lobby', table = null } = {}) {
  const server = createFakeSfuServer({ socketId });
  const audio = { add: vi.fn(), remove: vi.fn() };
  const win = new EventTarget();
  const state = { mic, table };
  const onTableRoomLost = vi.fn();
  const t = new SfuTransport({
    getSocket: () => server.socket,
    audio,
    getMicTrack: () => state.mic,
    createPeerConnection: (cfg) => new FakeSfuPC(cfg),
    getTableGameId: () => state.table,
    onTableRoomLost,
    win,
    log: () => {},
  });
  server.transport = t;
  t.enterRoom(place); // the tournament lobby screen, or a table
  return { t, server, audio, win, state, onTableRoomLost, pc: () => t.session?.pc };
}

const micTrack = () => ({ kind: 'audio', id: `mic-${Math.random().toString(36).slice(2, 6)}`, enabled: true });
const A = { username: 'alice', sessionId: 'sa', trackName: 'mic' };
const B = { username: 'bob', sessionId: 'sb', trackName: 'mic' };
const QUIET = { username: 'carol', sessionId: null, trackName: null };

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout', 'setInterval', 'clearInterval', 'Date'] });
  FakeSfuPC.reset();
});
afterEach(() => {
  vi.useRealTimers();
});

describe('step 1: mode', () => {
  it('an sfuRoster makes it an SFU room; a mesh event a mesh room (a held session closes, no sfuLeave)', async () => {
    const { t, server, pc } = setup();
    expect(t.mode).toBe(null);
    t.start();
    t.onRoster(server.roster([A]));
    expect(t.mode).toBe('sfu');
    await settle();
    expect(pc()).toBeTruthy();
    const held = pc();
    t.onMeshEvent();
    expect(t.mode).toBe('mesh');
    expect(held.connectionState).toBe('closed');
    expect(t.session).toBe(null);
    expect(server.sent('sfuLeave')).toHaveLength(0);
    expect(t.hasCompany()).toBe(false);
  });

  it('enterRoom undecides the mode and keeps the session for the next roster', async () => {
    const { t, server } = setup();
    t.start();
    t.onRoster(server.roster([A]));
    await settle();
    const s = t.session;
    t.enterRoom();
    expect(t.mode).toBe(null);
    expect(t.hasCompany()).toBe(false);
    expect(t.session).toBe(s);
    t.onRoster(server.roster([A], { rev: 2, self: { sessionId: s.sessionId, trackName: null, state: 'live' } }));
    expect(t.hasCompany()).toBe(true);
    await settle();
    expect(t.session).toBe(s);
  });

  it('waiting: no company, no session; out: the session ends with no sfuLeave', async () => {
    const { t, server } = setup();
    t.start();
    t.onRoster(server.roster([], { status: 'waiting', cap: 2 }));
    await settle();
    expect(t.status).toBe('waiting');
    expect(t.cap).toBe(2);
    expect(t.hasCompany()).toBe(false);
    expect(server.sent('sfuSession')).toHaveLength(0);
    t.onRoster(server.roster([A], { rev: 2 }));
    await settle();
    const pc = t.session.pc;
    t.onRoster(server.roster([], { status: 'out', rev: 3 }));
    await settle();
    expect(pc.connectionState).toBe('closed');
    expect(t.session).toBe(null);
    expect(server.sent('sfuLeave')).toHaveLength(0);
  });

  it('nothing is sent before voice runs (no voice alone), and a roster before start is kept', async () => {
    const { t, server } = setup();
    t.onRoster(server.roster([A]));
    await settle();
    expect(server.requests).toHaveLength(0);
    expect(t.hasCompany()).toBe(true);
    t.start();
    await settle();
    expect(server.sent('sfuSession')).toHaveLength(1);
  });
});

describe('step 2: the lazy session', () => {
  it('no session while nobody publishes and I am muted; one when someone publishes', async () => {
    const { t, server } = setup();
    t.start();
    t.onRoster(server.roster([QUIET]));
    await settle();
    expect(server.sent('sfuSession')).toHaveLength(0);
    t.onMember(server.member('published', { username: 'carol', sessionId: 'sc', trackName: 'mic' }, { rev: 2 }));
    await settle();
    expect(server.sent('sfuSession')).toHaveLength(1);
    expect(server.sent('sfuPull')).toHaveLength(1);
  });

  it('the first unmute makes a session when there is nothing to pull', async () => {
    const { t, server, state } = setup();
    t.start();
    t.onRoster(server.roster([QUIET]));
    await settle();
    expect(server.sent('sfuSession')).toHaveLength(0);
    state.mic = micTrack();
    t.micReady();
    await settle();
    expect(server.sent('sfuSession')).toHaveLength(1);
    expect(server.sent('sfuPush')).toHaveLength(1);
  });
});

describe('step 3: one PeerConnection per session, one serial queue', () => {
  it('max-bundle with the Cloudflare STUN server', async () => {
    const { t, server, pc } = setup();
    t.start();
    t.onRoster(server.roster([A]));
    await settle();
    expect(FakeSfuPC.all).toHaveLength(1);
    expect(pc().config.bundlePolicy).toBe('max-bundle');
    expect(pc().config.iceServers).toEqual([{ urls: 'stun:stun.cloudflare.com:3478' }]);
  });

  it('never two requests of a session in flight at once', async () => {
    const { t, server, state } = setup({ mic: micTrack() });
    server.autoReply = false;
    t.start();
    t.onRoster(server.roster([A, B]));
    await settle();
    expect(server.held.map((h) => h.event)).toEqual(['sfuSession']);
    server.release();
    await settle();
    // the push waits for nothing but its own reply; the pull waits behind it
    expect(server.held.map((h) => h.event)).toEqual(['sfuPush']);
    server.release();
    await settle();
    expect(server.held.map((h) => h.event)).toEqual(['sfuPull']);
    server.release();
    await settle();
    expect(server.held.map((h) => h.event)).toEqual(['sfuRenegotiate']);
    server.release();
    await settle();
    expect(server.held).toHaveLength(0);
    expect(state.mic).toBeTruthy();
  });
});

describe('step 4: push on the first unmute, never before', () => {
  it('a muted listener pushes nothing; the unmute adds a sendonly transceiver and pushes it as "mic"', async () => {
    const { t, server, state, pc } = setup();
    t.start();
    t.onRoster(server.roster([A]));
    await settle();
    expect(server.sent('sfuPush')).toHaveLength(0);
    expect(pc().transceivers.filter((x) => x.direction === 'sendonly')).toHaveLength(0);
    state.mic = micTrack();
    t.micReady();
    await settle();
    const push = server.last('sfuPush');
    expect(push.data.trackName).toBe('mic');
    const tx = pc().transceivers.find((x) => x.direction === 'sendonly');
    expect(tx.sender.track).toBe(state.mic);
    expect(push.data.mid).toBe(tx.mid);
    expect(push.data.offer.type).toBe('offer');
    expect(pc().log).toContainEqual(['setRemote', 'answer']);
    expect(t.session.published).toMatchObject({ mid: tx.mid, trackName: 'mic' });
    // mute is the track's enabled flag (the manager's): nothing more is pushed
    state.mic.enabled = false;
    t.micReady();
    await settle();
    expect(server.sent('sfuPush')).toHaveLength(1);
  });

  it('already_published is a bug: never the same push again', async () => {
    const { t, server } = setup({ mic: micTrack() });
    server.fail('sfuPush', 'already_published');
    t.start();
    t.onRoster(server.roster([QUIET]));
    await settle(10000);
    expect(server.sent('sfuPush')).toHaveLength(1);
    expect(t.session.publishFailed).toBe(true);
  });

  it('a failed push rolls its offer back and retries on the same transceiver', async () => {
    const { t, server, pc } = setup({ mic: micTrack() });
    server.fail('sfuPush', 'busy', { retryable: true, retryAfterMs: 500 });
    t.start();
    t.onRoster(server.roster([QUIET]));
    await settle();
    expect(pc().log).toContainEqual(['setLocal', 'rollback']);
    await settle(600);
    expect(server.sent('sfuPush')).toHaveLength(2);
    expect(pc().transceivers.filter((x) => x.direction === 'sendonly')).toHaveLength(1);
    expect(t.session.published).toBeTruthy();
  });

  it('the Opus cap, when set, is applied to the published sender', async () => {
    const { t, server, pc } = setup({ mic: micTrack() });
    t.opusMaxBitrate = 24000;
    t.start();
    t.onRoster(server.roster([QUIET]));
    await settle();
    const tx = pc().transceivers.find((x) => x.direction === 'sendonly');
    expect(tx.sender.params.encodings[0].maxBitrate).toBe(24000);
  });
});

describe('step 5: batched pulls', () => {
  it('maps every mid to its member before setRemoteDescription, answers, renegotiates', async () => {
    const { t, server, audio, pc } = setup();
    t.start();
    t.onRoster(server.roster([A, B, QUIET]));
    await settle();
    const pull = server.last('sfuPull');
    expect(pull.data.tracks).toEqual([{ sessionId: 'sa', trackName: 'mic' }, { sessionId: 'sb', trackName: 'mic' }]);
    // ontrack fired inside setRemoteDescription, already mapped
    expect(audio.add.mock.calls.map((c) => c[0]).sort()).toEqual(['alice', 'bob']);
    expect(pc().log.map((x) => x.join(' '))).toEqual(expect.arrayContaining(['setRemote offer', 'setLocal answer']));
    expect(server.sent('sfuRenegotiate')).toHaveLength(1);
    expect(server.last('sfuRenegotiate').data.answer.type).toBe('answer');
    expect(t.members().filter((m) => m.pulled).map((m) => m.username)).toEqual(['alice', 'bob']);
  });

  it(`at most ${PULL_BATCH} tracks a pull`, async () => {
    const { t, server } = setup();
    const many = Array.from({ length: 70 }, (_, i) => ({ username: `p${i}`, sessionId: `s${i}`, trackName: 'mic' }));
    t.start();
    t.onRoster(server.roster(many));
    await settle();
    expect(server.sent('sfuPull').map((r) => r.data.tracks.length)).toEqual([64, 6]);
  });

  it(`empty_track_error / not_found_track_error: retried every 1 s ${PULL_RETRY_MAX} times, then every ${PULL_SLOW_RETRY_MS / 1000} s while the member is live; the offer is still answered`, async () => {
    const { t, server, audio, pc } = setup();
    server.script('sfuPull', (data, def) => {
      const r = def();
      r.tracks = r.tracks.map((x) => (x.sessionId === 'sa' ? { ...x, mid: null, errorCode: 'empty_track_error' } : x));
      return r;
    });
    t.start();
    t.onRoster(server.roster([A, B]));
    await settle();
    pc().setState('connected');
    expect(server.sent('sfuRenegotiate')).toHaveLength(1);
    expect(audio.add.mock.calls.map((c) => c[0])).toEqual(['bob']);
    const asksForA = () => server.sent('sfuPull').filter((r) => r.data.tracks.some((x) => x.sessionId === 'sa')).length;
    for (let i = 0; i < PULL_RETRY_MAX + 2; i++) await settle(1000);
    expect(asksForA()).toBe(PULL_RETRY_MAX);
    // never given up (review of #434: a publisher Cloudflare lost is made
    // pullable again by a new session; the slow tries catch a late heal)
    await settle(PULL_SLOW_RETRY_MS * 3);
    expect(asksForA()).toBe(PULL_RETRY_MAX + 3);
    // not while the member is reconnecting
    t.onMember(server.member('reconnecting', { ...A, state: 'reconnecting' }, { rev: 2 }));
    await settle(PULL_SLOW_RETRY_MS * 3);
    expect(asksForA()).toBe(PULL_RETRY_MAX + 3);
    t.onMember(server.member('resumed', A, { rev: 3 }));
    await settle();
    expect(asksForA()).toBe(PULL_RETRY_MAX + 4);
  });

  it('blocked / not_in_room / own_track / too_many_pulls / no_result: no retry until the roster changes', async () => {
    for (const code of ['blocked', 'not_in_room', 'own_track', 'too_many_pulls', 'no_result']) {
      const { t, server } = setup();
      server.script('sfuPull', (data) => ({ requiresImmediateRenegotiation: false, offer: null, tracks: data.tracks.map((x) => ({ ...x, username: null, mid: null, errorCode: code, errorDescription: null })) }));
      t.start();
      t.onRoster(server.roster([A]));
      await settle(5000);
      expect(server.sent('sfuPull')).toHaveLength(1);
      t.onMember(server.member('session', { ...A }, { rev: 5 }));
      await settle();
      expect(server.sent('sfuPull')).toHaveLength(2);
      t.stop();
    }
  });

  it('duplicate naming a mid I do not use: that mid is closed by force, then pulled again', async () => {
    const { t, server } = setup();
    server.once('sfuPull', (data) => ({ requiresImmediateRenegotiation: false, offer: null, tracks: data.tracks.map((x) => ({ ...x, username: 'alice', mid: null, errorCode: 'duplicate', errorDescription: 'already pulled as mid 7' })) }));
    t.start();
    t.onRoster(server.roster([A]));
    await settle();
    const force = server.sent('sfuClose').find((r) => r.data.force);
    expect(force.data.mids).toEqual(['7']);
    expect(server.sent('sfuPull')).toHaveLength(2);
    expect(t.members()[0].pulled).toBe(true);
  });
});

describe('step 6: close', () => {
  it('a member left: its pull closes negotiated (transceiver stopped, my offer, the answer), audio gone at once', async () => {
    const { t, server, audio, pc } = setup();
    t.start();
    t.onRoster(server.roster([A, B]));
    await settle();
    const bobMid = t.session.pulls.get('bob').mid;
    t.onMember(server.member('left', B, { rev: 2 }));
    expect(audio.remove).toHaveBeenCalledWith('bob');
    await settle();
    const close = server.last('sfuClose');
    expect(close.data).toMatchObject({ mids: [bobMid] });
    expect(close.data.offer.type).toBe('offer');
    expect(close.data.force).toBeUndefined();
    expect(pc().transceivers.find((x) => x.mid === bobMid).stopped).toBe(true);
    expect(pc().log.at(-1)).toEqual(['setRemote', 'answer']);
    expect(t.session.pulls.has('bob')).toBe(false);
    expect(t.session.pulls.has('alice')).toBe(true);
  });

  it('a failed negotiated close rolls back and closes by force', async () => {
    const { t, server, pc } = setup();
    t.start();
    t.onRoster(server.roster([A, B]));
    await settle();
    server.fail('sfuClose', 'cloudflare_error');
    t.onMember(server.member('left', B, { rev: 2 }));
    await settle();
    const closes = server.sent('sfuClose');
    expect(closes).toHaveLength(2);
    expect(closes[1].data.force).toBe(true);
    expect(pc().log).toContainEqual(['setLocal', 'rollback']);
  });

  it('a new pair (another session) closes the old pull and pulls the new track; the same pair does nothing', async () => {
    const { t, server } = setup();
    t.start();
    t.onRoster(server.roster([A]));
    await settle();
    t.onMember(server.member('session', { ...A }, { rev: 2 }));
    await settle();
    expect(server.sent('sfuClose')).toHaveLength(0);
    expect(server.sent('sfuPull')).toHaveLength(1);
    t.onMember(server.member('published', { ...A, sessionId: 'sa2' }, { rev: 3 }));
    await settle();
    expect(server.sent('sfuClose')).toHaveLength(1);
    expect(server.last('sfuPull').data.tracks).toEqual([{ sessionId: 'sa2', trackName: 'mic' }]);
  });

  it('unpublished (trackName null) closes; reconnecting keeps the pull', async () => {
    const { t, server } = setup();
    t.start();
    t.onRoster(server.roster([A, B]));
    await settle();
    t.onMember(server.member('reconnecting', { ...A, state: 'reconnecting' }, { rev: 2 }));
    await settle();
    expect(server.sent('sfuClose')).toHaveLength(0);
    t.onMember(server.member('resumed', { ...A }, { rev: 3 }));
    await settle();
    expect(server.sent('sfuClose')).toHaveLength(0);
    expect(server.sent('sfuPull')).toHaveLength(1);
    t.onMember(server.member('unpublished', { ...B, trackName: null }, { rev: 4 }));
    await settle();
    expect(server.sent('sfuClose')).toHaveLength(1);
  });
});

describe('step 7: roster events', () => {
  it('an upsert by username; old revs and other bootIds ignored', async () => {
    const { t, server } = setup();
    t.onRoster(server.roster([QUIET], { rev: 5 }));
    t.onMember(server.member('joined', A, { rev: 4 }));
    expect(t.members().map((m) => m.username)).toEqual(['carol']);
    t.onMember(server.member('joined', A, { rev: 6, bootId: 'other' }));
    expect(t.members().map((m) => m.username)).toEqual(['carol']);
    t.onMember(server.member('joined', A, { rev: 6 }));
    t.onMember(server.member('published', { ...QUIET, sessionId: 'sc', trackName: 'mic' }, { rev: 7 }));
    expect(t.members()).toEqual([
      { username: 'carol', state: 'live', publishing: true, pulled: false },
      { username: 'alice', state: 'live', publishing: true, pulled: false },
    ]);
    t.onMember(server.member('left', QUIET, { rev: 8 }));
    expect(t.members().map((m) => m.username)).toEqual(['alice']);
  });
});

describe('step 8: errors', () => {
  it('session_gone: the PeerConnection closes, a new session, pushed again, everyone pulled again', async () => {
    const { t, server, state, pc } = setup({ mic: micTrack() });
    t.start();
    t.onRoster(server.roster([A, B]));
    await settle();
    pc().setState('connected');
    await settle();
    const first = t.session;
    server.fail('sfuClose', 'session_gone', { status: 410 });
    t.onMember(server.member('left', B, { rev: 2 }));
    await settle();
    pc().setState('connected');
    await settle();
    expect(first.pc.connectionState).toBe('closed');
    expect(t.session).not.toBe(first);
    expect(server.sent('sfuSession')).toHaveLength(2);
    expect(server.sent('sfuPush')).toHaveLength(2);
    expect(server.last('sfuPull').data.sessionId).toBe(t.session.sessionId);
    expect(server.last('sfuPull').data.tracks).toEqual([{ sessionId: 'sa', trackName: 'mic' }]);
    expect(state.mic).toBeTruthy();
  });

  it('superseded: the work is dropped (no retry)', async () => {
    const { t, server } = setup();
    server.fail('sfuPull', 'superseded');
    t.start();
    t.onRoster(server.roster([A]));
    await settle(5000);
    expect(classifyError({ error: { code: 'superseded' } })).toBe('drop');
    // the next roster change asks again
    t.onMember(server.member('session', A, { rev: 2 }));
    await settle();
    expect(server.sent('sfuPull').length).toBeGreaterThanOrEqual(2);
  });

  it('not_your_session: the session is registered on this socket (sfuResume) and the work goes on', async () => {
    const { t, server } = setup();
    t.start();
    t.onRoster(server.roster([A, B]));
    await settle();
    const sid = t.session.sessionId;
    t.onRoster(server.roster([A, B], { rev: 2, self: { sessionId: sid, trackName: null, state: 'live' } }));
    await settle();
    expect(server.sent('sfuResume')).toHaveLength(0);
    server.fail('sfuClose', 'not_your_session');
    t.onMember(server.member('left', B, { rev: 3 }));
    await settle();
    expect(server.last('sfuResume').data.sessionId).toBe(sid);
    expect(server.sent('sfuClose').length).toBeGreaterThanOrEqual(2);
    expect(t.session.sessionId).toBe(sid);
  });

  it('not_in_room: SFU voice pauses until the next sfuRoster', async () => {
    const { t, server } = setup();
    server.fail('sfuSession', 'not_in_room');
    t.start();
    t.onRoster(server.roster([A]));
    await settle(10000);
    expect(server.sent('sfuSession')).toHaveLength(1);
    t.onMember(server.member('joined', B, { rev: 2 }));
    await settle(10000);
    expect(server.sent('sfuSession')).toHaveLength(1);
    t.onRoster(server.roster([A, B], { rev: 3 }));
    await settle();
    expect(server.sent('sfuSession')).toHaveLength(2);
  });

  it('rate_limited / busy / timeout / cloudflare_unreachable / retryable cloudflare_error: backoff 0.5, 1, 2, 4 s (at least retryAfterMs)', async () => {
    const { t, server } = setup();
    for (let i = 0; i < 5; i++) server.fail('sfuSession', ['rate_limited', 'busy', 'timeout', 'cloudflare_unreachable', 'cloudflare_error'][i], { retryable: true, retryAfterMs: i === 0 ? 1500 : null });
    t.start();
    t.onRoster(server.roster([A]));
    await settle();
    const at = () => server.sent('sfuSession').map((r) => r.at);
    expect(at()).toHaveLength(1);
    await settle(1499);
    expect(at()).toHaveLength(1); // retryAfterMs 1500 beats the first step (500)
    await settle(1);
    expect(at()).toHaveLength(2);
    await settle(1000);
    expect(at()).toHaveLength(3);
    await settle(2000);
    expect(at()).toHaveLength(4);
    await settle(4000);
    expect(at()).toHaveLength(5);
    await settle(4000);
    expect(at()).toHaveLength(6);
    expect(t.session).toBeTruthy();
  });

  it('invalid / unavailable on sfuSession: never asked again until the next roster', async () => {
    for (const code of ['invalid', 'unavailable']) {
      const { t, server } = setup();
      server.fail('sfuSession', code);
      t.start();
      t.onRoster(server.roster([A]));
      await settle(20000);
      expect(server.sent('sfuSession')).toHaveLength(1);
      t.stop();
    }
  });

  it('bad_token on a resume: a new session, never that resume again', async () => {
    const { t, server } = setup();
    t.start();
    t.onRoster(server.roster([A]));
    await settle();
    const first = t.session;
    server.socket.id = 'sock-2';
    server.fail('sfuResume', 'bad_token');
    t.onRoster(server.roster([A], { rev: 2, self: { sessionId: first.sessionId, trackName: null, state: 'reconnecting' } }));
    await settle();
    expect(server.sent('sfuResume')).toHaveLength(1);
    expect(first.pc.connectionState).toBe('closed');
    expect(server.sent('sfuSession')).toHaveLength(2);
  });

  it('no reply within 12 s: retried after a backoff; the late reply is ignored by its requestId', async () => {
    const { t, server } = setup();
    server.once('sfuSession', () => null);
    t.start();
    t.onRoster(server.roster([A]));
    await settle(REPLY_TIMEOUT_MS - 1);
    expect(server.sent('sfuSession')).toHaveLength(1);
    await settle(1);
    await settle(600);
    expect(server.sent('sfuSession')).toHaveLength(2);
    const sessionNow = t.session;
    expect(sessionNow.sessionId).toBe('sess1');
    // the first request's reply comes now: ignored (no second PeerConnection)
    server.release(0, { sessionId: 'late', sessionToken: 'late' });
    await settle();
    expect(t.session).toBe(sessionNow);
    expect(FakeSfuPC.all).toHaveLength(1);
  });

  it('a disconnected socket sends nothing (socket.io would deliver it on the next socket)', async () => {
    const { t, server } = setup();
    server.socket.isConnected = false;
    t.start();
    t.onRoster(server.roster([A]));
    await settle(10000);
    expect(server.socket.emit).not.toHaveBeenCalled();
  });
});

describe('step 9: media drops', () => {
  async function connectedPublisher() {
    const env = setup({ mic: micTrack() });
    env.t.start();
    env.t.onRoster(env.server.roster([A]));
    await settle();
    env.pc().setState('connected');
    await settle();
    return env;
  }

  it('the first disconnected does nothing; healed within 2 s nothing at all', async () => {
    const { server, pc } = await connectedPublisher();
    pc().setState('disconnected');
    await settle(1900);
    pc().setState('connected');
    await settle(5000);
    expect(server.sent('sfuIceRestart')).toHaveLength(0);
    expect(server.sent('sfuSession')).toHaveLength(1);
  });

  it('still disconnected after 2 s: an ICE restart on the same session (restartIce, iceRestart offer, the answer)', async () => {
    const { t, server, pc } = await connectedPublisher();
    const s = t.session;
    pc().setState('disconnected');
    await settle(2000);
    expect(server.sent('sfuIceRestart')).toHaveLength(1);
    expect(pc().restarts).toBe(1);
    expect(pc().offerOpts.at(-1)).toEqual({ iceRestart: true });
    pc().setState('connected');
    await settle();
    expect(t.session).toBe(s);
    expect(s.recover).toBe(false);
    expect(server.sent('sfuSession')).toHaveLength(1);
  });

  it('failed: at once; two restarts that never connect: a new session', async () => {
    const { t, server, pc } = await connectedPublisher();
    const s = t.session;
    pc().setState('failed');
    await settle();
    expect(server.sent('sfuIceRestart')).toHaveLength(1);
    await settle(6000);
    expect(server.sent('sfuIceRestart')).toHaveLength(2);
    await settle(6000);
    expect(s.pc.connectionState).toBe('closed');
    expect(t.session).not.toBe(s);
    expect(server.sent('sfuSession')).toHaveLength(2);
    expect(server.sent('sfuPush')).toHaveLength(2);
  });

  it('a failed restart request rolls its offer back', async () => {
    const { server, pc } = await connectedPublisher();
    server.fail('sfuIceRestart', 'cloudflare_error');
    pc().setState('failed');
    await settle();
    expect(pc().log).toContainEqual(['setLocal', 'rollback']);
  });

  it(`away ${ICE_RESTART_MAX_AWAY_MS / 1000} s or more: a new session, no ICE restart`, async () => {
    const { t, server, pc } = await connectedPublisher();
    const s = t.session;
    // the 2 s timer is the only clock: a page asleep for 30 s wakes late
    s.downSince = Date.now() - 30000;
    pc().setState('failed');
    await settle();
    expect(server.sent('sfuIceRestart')).toHaveLength(0);
    expect(t.session).not.toBe(s);
    expect(server.sent('sfuSession')).toHaveLength(2);
  });

  it('a session that pushed nothing recovers with a new session (the restart form needs my track)', async () => {
    const { t, server, pc } = setup();
    t.start();
    t.onRoster(server.roster([A]));
    await settle();
    pc().setState('connected');
    const s = t.session;
    pc().setState('failed');
    await settle();
    expect(server.sent('sfuIceRestart')).toHaveLength(0);
    expect(t.session).not.toBe(s);
    expect(server.last('sfuPull').data.sessionId).toBe(t.session.sessionId);
  });

  it('no_local_track from the server: a new session', async () => {
    const { t, server, pc } = await connectedPublisher();
    const s = t.session;
    server.fail('sfuIceRestart', 'no_local_track');
    pc().setState('failed');
    await settle();
    expect(t.session).not.toBe(s);
  });

  it(`a new session not connected ${CONNECT_TIMEOUT_MS / 1000} s after its first negotiation: a new session (no ICE restart); connected in time: nothing`, async () => {
    const { t, server, pc } = setup({ mic: micTrack() });
    t.start();
    t.onRoster(server.roster([A]));
    await settle();
    const first = t.session;
    await settle(CONNECT_TIMEOUT_MS - 100);
    expect(t.session).toBe(first);
    await settle(200);
    expect(server.sent('sfuIceRestart')).toHaveLength(0);
    expect(first.pc.connectionState).toBe('closed');
    expect(t.session).not.toBe(first);
    pc().setState('connected');
    await settle(CONNECT_TIMEOUT_MS * 3);
    expect(server.sent('sfuSession')).toHaveLength(2);
  });

  it('a drop that healed by itself while the socket was away: no ICE restart once the room is back', async () => {
    const { t, server, pc, win } = await connectedPublisher();
    const s = t.session;
    const mid = s.pulls.get('alice').mid;
    let n = 0;
    const flow = setInterval(() => { n += 100; pc().bytes[mid] = n; }, 200);
    await settle(1000);
    clearInterval(flow);
    server.socket.isConnected = false;
    server.socket.id = null;
    win.dispatchEvent(new Event('offline'));
    await settle(4000);
    // the network is back (a forced recovery, ICE still says connected); the socket comes back later
    win.dispatchEvent(new Event('online'));
    await settle();
    expect(s.recover).toBe(true);
    const flow2 = setInterval(() => { n += 100; pc().bytes[mid] = n; }, 200);
    await settle(3000);
    server.socket.isConnected = true;
    server.socket.id = 'sock-2';
    t.onRoster(server.roster([A], { rev: 5, self: { sessionId: s.sessionId, trackName: 'mic', state: 'reconnecting' } }));
    await settle(1000);
    clearInterval(flow2);
    expect(server.sent('sfuResume')).toHaveLength(1);
    expect(server.sent('sfuIceRestart')).toHaveLength(0);
    expect(t.session).toBe(s);
    expect(s.recover).toBe(false);
  });

  it('the online event recovers at once (an ICE restart while connected says nothing yet)', async () => {
    const { server, win } = await connectedPublisher();
    win.dispatchEvent(new Event('offline'));
    await settle(3000);
    win.dispatchEvent(new Event('online'));
    await settle();
    expect(server.sent('sfuIceRestart')).toHaveLength(1);
  });
});

describe('step 10: the downlink stall detector', () => {
  it('connected, every pulled track silent for 2 s: an ICE restart, at most once per 10 s', async () => {
    const { t, server, pc, state } = setup({ mic: micTrack() });
    t.start();
    t.onRoster(server.roster([A, B]));
    await settle();
    pc().setState('connected');
    await settle();
    const [ma, mb] = ['alice', 'bob'].map((u) => t.session.pulls.get(u).mid);
    let n = 0;
    const flow = setInterval(() => { n += 100; pc().bytes[ma] = n; pc().bytes[mb] = n; }, 200);
    await settle(5000);
    expect(server.sent('sfuIceRestart')).toHaveLength(0);
    clearInterval(flow);
    await settle(2600);
    expect(server.sent('sfuIceRestart')).toHaveLength(1);
    expect(t.session.pc).toBe(pc());
    await settle(5000);
    expect(server.sent('sfuIceRestart')).toHaveLength(1);
    await settle(STALL_COOLDOWN_MS);
    expect(server.sent('sfuIceRestart')).toHaveLength(2);
    expect(state.mic).toBeTruthy();
  });

  it('one track still flowing: no stall; a reconnecting member is not counted', async () => {
    const { t, server, pc } = setup({ mic: micTrack() });
    t.start();
    t.onRoster(server.roster([A, B]));
    await settle();
    pc().setState('connected');
    await settle();
    const [ma, mb] = ['alice', 'bob'].map((u) => t.session.pulls.get(u).mid);
    pc().bytes[ma] = 100;
    pc().bytes[mb] = 100;
    await settle(600);
    let n = 100;
    const flow = setInterval(() => { n += 100; pc().bytes[mb] = n; }, 200);
    await settle(6000);
    expect(server.sent('sfuIceRestart')).toHaveLength(0);
    clearInterval(flow);
    // bob reconnects (his media stops): alice alone is watched
    t.onMember(server.member('reconnecting', { ...B, state: 'reconnecting' }, { rev: 2 }));
    await settle(600);
    expect(server.sent('sfuIceRestart')).toHaveLength(1);
  });
});

describe('step 11: a socket reconnect resumes the session', () => {
  it('the new socket\'s roster lists my session reconnecting: sfuResume at once with my track and pulls', async () => {
    const { t, server, pc } = setup({ mic: micTrack() });
    t.start();
    t.onRoster(server.roster([A]));
    await settle();
    pc().setState('connected');
    await settle();
    const s = t.session;
    server.socket.isConnected = false;
    server.socket.id = null;
    await settle(5000);
    server.socket.isConnected = true;
    server.socket.id = 'sock-2';
    const before = server.requests.length;
    t.onRoster(server.roster([A], { rev: 9, self: { sessionId: s.sessionId, trackName: 'mic', state: 'reconnecting' } }));
    await settle();
    const next = server.requests.slice(before);
    expect(next[0].event).toBe('sfuResume');
    expect(next[0].data).toEqual({
      requestId: expect.any(String),
      sessionId: s.sessionId,
      sessionToken: s.token,
      trackName: 'mic',
      mid: s.published.mid,
      pulls: [{ mid: s.pulls.get('alice').mid, sessionId: 'sa', trackName: 'mic' }],
    });
    expect(t.session).toBe(s);
    expect(next.filter((r) => r.event === 'sfuPull' || r.event === 'sfuSession')).toHaveLength(0);
  });

  it('a PeerConnection that failed meanwhile: a new session instead', async () => {
    const { t, server, pc } = setup();
    t.start();
    t.onRoster(server.roster([A]));
    await settle();
    const s = t.session;
    server.socket.id = 'sock-2';
    s.pc.connectionState = 'failed';
    t.onRoster(server.roster([A], { rev: 2, self: { sessionId: s.sessionId, trackName: null, state: 'reconnecting' } }));
    await settle();
    expect(server.sent('sfuResume')).toHaveLength(0);
    expect(server.sent('sfuSession')).toHaveLength(2);
    expect(pc()).not.toBe(s.pc);
  });

  it('the same bootId with self.sessionId null: the server dropped it (the grace ran out): pc.close, a new session, never a resume', async () => {
    const { t, server } = setup();
    t.start();
    t.onRoster(server.roster([A]));
    await settle();
    const s = t.session;
    server.socket.id = 'sock-2';
    t.onRoster(server.roster([A], { rev: 2, self: { sessionId: null, trackName: null, state: 'live' } }));
    await settle();
    expect(server.sent('sfuResume')).toHaveLength(0);
    expect(s.pc.connectionState).toBe('closed');
    expect(server.sent('sfuSession')).toHaveLength(2);
  });

  it('requests wait while the socket is gone (no roster of this socket yet)', async () => {
    const { t, server } = setup();
    t.start();
    t.onRoster(server.roster([A]));
    await settle();
    server.socket.id = 'sock-2';
    const before = server.requests.length;
    t.onMember(server.member('joined', B, { rev: 2 }));
    await settle(10000);
    expect(server.requests.length).toBe(before);
  });
});

describe('step 12: a server restart (a new bootId)', () => {
  it('resumes the SAME session and holds the pulls of members missing or with no session for 20 s', async () => {
    const { t, server, pc } = setup({ mic: micTrack() });
    t.start();
    t.onRoster(server.roster([A, B], { bootId: 'boot1' }));
    await settle();
    pc().setState('connected');
    const s = t.session;
    server.socket.id = 'sock-2';
    // the new process: nobody registered yet
    t.onRoster(server.roster([], { bootId: 'boot2', rev: 1, self: { sessionId: null, trackName: null, state: 'live' } }));
    await settle();
    expect(server.last('sfuResume').data.sessionId).toBe(s.sessionId);
    expect(t.session).toBe(s);
    t.onMember(server.member('joined', { username: 'alice', sessionId: null, trackName: null }, { rev: 2, bootId: 'boot2' }));
    t.onMember(server.member('session', A, { rev: 3, bootId: 'boot2' }));
    await settle(BOOT_HOLD_MS - 1000);
    expect(server.sent('sfuClose')).toHaveLength(0);
    expect(server.sent('sfuPull')).toHaveLength(1);
    expect(s.pulls.has('bob')).toBe(true);
    // bob never came back: after the hold his pull closes
    await settle(2000);
    expect(server.sent('sfuClose')).toHaveLength(1);
    expect(s.pulls.has('bob')).toBe(false);
    expect(s.pulls.has('alice')).toBe(true);
  });
});

describe('step 13: leaving', () => {
  it('stop: sfuLeave (best effort) then pc.close; never on a socket drop', async () => {
    const { t, server, audio } = setup();
    t.start();
    t.onRoster(server.roster([A]));
    await settle();
    const s = t.session;
    server.socket.isConnected = false;
    await settle(5000);
    expect(server.sent('sfuLeave')).toHaveLength(0);
    server.socket.isConnected = true;
    t.stop();
    expect(server.sent('sfuLeave')).toHaveLength(1);
    expect(server.last('sfuLeave').data.sessionId).toBe(s.sessionId);
    expect(s.pc.connectionState).toBe('closed');
    expect(audio.remove).toHaveBeenCalledWith('alice');
    expect(t.session).toBe(null);
    // the roster stays: voice can start again on the next arrival
    expect(t.hasCompany()).toBe(true);
    await settle(5000);
    expect(server.sent('sfuSession')).toHaveLength(1);
  });

  it('pagehide sends sfuLeave and makes nothing new while the page unloads', async () => {
    const { t, server, win } = setup();
    t.start();
    t.onRoster(server.roster([A]));
    await settle();
    win.dispatchEvent(new Event('pagehide'));
    await settle(3000);
    expect(server.sent('sfuLeave')).toHaveLength(1);
    expect(server.sent('sfuSession')).toHaveLength(1);
  });

  it('exitRoom forgets the room', async () => {
    const { t, server } = setup();
    t.start();
    t.onRoster(server.roster([A]));
    await settle();
    t.stop();
    t.exitRoom();
    expect(t.mode).toBe(null);
    expect(t.hasCompany()).toBe(false);
    expect(t.members()).toEqual([]);
  });
});

describe('review of #434', () => {
  async function connectedPublisher(members = [A]) {
    const env = setup({ mic: micTrack() });
    env.t.start();
    env.t.onRoster(env.server.roster(members));
    await settle();
    env.pc().setState('connected');
    await settle();
    return env;
  }

  it('stop() while an ICE restart waits for connected frees the loop: the next tournament makes a session', async () => {
    const { t, server, pc } = await connectedPublisher();
    pc().setState('failed');
    await settle();
    expect(server.sent('sfuIceRestart')).toHaveLength(1);
    // waiting up to 6 s for connected: the screen is left
    t.stop();
    t.exitRoom();
    await settle(20000);
    expect(t._busy).toBe(false);
    const before = server.sent('sfuSession').length;
    t.enterRoom();
    t.start();
    t.onRoster(server.roster([B], { tournamentId: 't2', rev: 1 }));
    await settle();
    expect(server.sent('sfuSession').length - before).toBe(1);
    pc().setState('connected');
    await settle();
    expect(server.last('sfuPull').data.tracks).toEqual([{ sessionId: 'sb', trackName: 'mic' }]);
  });

  it(`a loop step stuck past ${BUSY_STUCK_MS / 1000} s is freed (logged), never SFU voice dead for the page`, async () => {
    const { t, server } = setup();
    const step = t._step.bind(t);
    let hung = true;
    t._step = () => (hung ? new Promise(() => {}) : step());
    t.start();
    t.onRoster(server.roster([A]));
    await settle(BUSY_STUCK_MS - 1000);
    hung = false;
    t.onMember(server.member('joined', B, { rev: 2 }));
    await settle();
    expect(server.sent('sfuSession')).toHaveLength(0);
    await settle(2000);
    t.onMember(server.member('joined', { username: 'dan', sessionId: 'sd', trackName: 'mic' }, { rev: 3 }));
    await settle();
    expect(server.sent('sfuSession')).toHaveLength(1);
    expect(server.sent('sfuPull')).toHaveLength(1);
  });

  it('a pull offer the browser refuses: no member left asking; its mids closed by force and pulled again', async () => {
    const { t, server, audio } = setup();
    t.start();
    FakeSfuPC.failRemote = true;
    t.onRoster(server.roster([A]));
    await settle();
    expect(server.sent('sfuPull')).toHaveLength(1);
    const firstMid = server.requests.length && t.session.byMid.size === 0;
    expect(firstMid).toBe(true);
    expect(t.session.pulls.has('alice')).toBe(false);
    await settle(1000);
    const force = server.sent('sfuClose').find((r) => r.data.force);
    expect(force.data.mids).toEqual(['100']);
    expect(server.sent('sfuPull')).toHaveLength(2);
    expect(t.session.pulls.get('alice')).toMatchObject({ mid: '101', asking: false });
    expect(audio.add).toHaveBeenCalledWith('alice', expect.anything(), { mid: '101' });
  });

  it('a step that throws leaves no pull asking (the loop catch)', async () => {
    const { t, server } = setup();
    t.start();
    t.onRoster(server.roster([A]));
    await settle();
    const s = t.session;
    s.pulls.set('bob', { sessionId: 'sb', trackName: 'mic', mid: null, asking: true });
    s.byMid.set('42', 'bob');
    t._abandonAsks();
    expect(s.pulls.has('bob')).toBe(false);
    expect(s.byMid.has('42')).toBe(false);
    expect(s.closeBacklog).toEqual(['42']);
    expect(s.pulls.get('alice').mid).toBeTruthy();
  });

  it('a request in flight when the socket drops: the resume goes within one tick of the new roster (disconnect hook)', async () => {
    const { t, server } = await connectedPublisher();
    const sid = t.session.sessionId;
    server.autoReply = false;
    t.onMember(server.member('joined', B, { rev: 2 }));
    await settle();
    expect(server.held.map((h) => h.event)).toEqual(['sfuPull']);
    server.socket.isConnected = false;
    t.onSocketDisconnect();
    await settle(500);
    server.socket.id = 'sock-2';
    server.socket.isConnected = true;
    server.autoReply = true;
    t.onRoster(server.roster([A, B], { rev: 3, self: { sessionId: sid, trackName: 'mic', state: 'reconnecting' } }));
    await settle();
    expect(server.sent('sfuResume')).toHaveLength(1);
    expect(t.session.sessionId).toBe(sid);
  });

  it('... and with no disconnect hook: the new socket\'s roster fails the old requests itself', async () => {
    const { t, server } = await connectedPublisher();
    const sid = t.session.sessionId;
    server.autoReply = false;
    t.onMember(server.member('joined', B, { rev: 2 }));
    await settle();
    server.socket.isConnected = false;
    await settle(500);
    server.socket.id = 'sock-2';
    server.socket.isConnected = true;
    server.autoReply = true;
    t.onRoster(server.roster([A, B], { rev: 3, self: { sessionId: sid, trackName: 'mic', state: 'reconnecting' } }));
    await settle();
    expect(server.sent('sfuResume')).toHaveLength(1);
  });

  it('a pull refused for good (too_many_pulls) does not outlive its session: a new session pulls that member again', async () => {
    const { t, server } = setup();
    t.start();
    server.once('sfuPull', (data, def) => { const d = def(); d.tracks = d.tracks.map((x) => ({ ...x, mid: null, errorCode: 'too_many_pulls' })); d.offer = null; return d; });
    t.onRoster(server.roster([A]));
    await settle(1000);
    const s1 = t.session;
    expect(server.sent('sfuPull')).toHaveLength(1);
    t._closeSession(s1, { leave: false });
    await settle(1000);
    expect(t.session).not.toBe(s1);
    expect(t.session).toBeTruthy();
    expect(server.sent('sfuPull')).toHaveLength(2);
    expect(t.session.pulls.get('alice').mid).toBeTruthy();
  });

  it('an sfuSession answered after the room became a mesh: no PeerConnection, the session let go', async () => {
    const { t, server } = setup();
    t.start();
    server.autoReply = false;
    t.onRoster(server.roster([A]));
    await settle();
    expect(server.held.map((h) => h.event)).toEqual(['sfuSession']);
    t.onMeshEvent();
    server.autoReply = true;
    server.release(0);
    await settle(100);
    expect(t.mode).toBe('mesh');
    expect(t.session).toBe(null);
    expect(FakeSfuPC.all).toHaveLength(0);
    expect(server.last('sfuLeave').data.sessionId).toBe('sess1');
  });

  it('the same socket and bootId list my session as gone (the server ended it): pc.close, a new session, pushed again', async () => {
    const { t, server, pc } = await connectedPublisher([A]);
    const s = t.session;
    expect(server.sent('sfuPush')).toHaveLength(1);
    t.onRoster(server.roster([A], { rev: 7, self: { sessionId: null, trackName: null, state: 'live' } }));
    await settle();
    expect(s.pc.connectionState).toBe('closed');
    expect(t.session).not.toBe(s);
    expect(server.sent('sfuResume')).toHaveLength(0);
    expect(server.sent('sfuSession')).toHaveLength(2);
    expect(server.sent('sfuPush')).toHaveLength(2);
    pc().setState('connected');
    await settle();
    expect(server.last('sfuPull').data.sessionId).toBe(t.session.sessionId);
    // a relisted roster that still names my session changes nothing
    const s2 = t.session;
    t.onRoster(server.roster([A], { rev: 8, self: { sessionId: s2.sessionId, trackName: 'mic', state: 'live' } }));
    await settle();
    expect(t.session).toBe(s2);
  });

  it('a pull Cloudflare did not answer in time (timeout), or a 406 invalid_session_description: a new session at once, everyone pulled again', async () => {
    for (const [code, extra] of [['timeout', { retryable: true, retryAfterMs: 1000 }], ['cloudflare_error', { retryable: true, retryAfterMs: 1000, status: 406, cfCode: 'invalid_session_description' }]]) {
      const { t, server } = setup();
      server.fail('sfuPull', code, extra);
      t.start();
      t.onRoster(server.roster([A]));
      await settle();
      const first = FakeSfuPC.all.at(-2);
      expect(first.connectionState).toBe('closed');
      expect(server.sent('sfuSession')).toHaveLength(2);
      expect(server.sent('sfuPull')).toHaveLength(2);
      expect(server.last('sfuPull').data.sessionId).toBe(t.session.sessionId);
      expect(t.session.pulls.get('alice').mid).toBeTruthy();
      t.stop();
      FakeSfuPC.reset();
    }
  });
});

describe('the BUNDLE-tag m-section (step 6; live 2026-11-30: deaf and mute when its publisher left)', () => {
  const ALL = [A, B, { username: 'dan', sessionId: 'sd', trackName: 'mic' }];

  /** A muted listener: its first m-section is a pull (alice's). Media flows on every pull while the transport lives. */
  async function listener({ mic = null, members = ALL } = {}) {
    const env = setup({ mic });
    env.t.start();
    env.t.onRoster(env.server.roster(members));
    await settle();
    env.pc().setState('connected');
    await settle();
    const flow = setInterval(() => {
      const pc = env.t.session?.pc;
      for (const p of env.t.session?.pulls.values() || []) if (p.mid) pc.bytes[p.mid] = (pc.bytes[p.mid] || 0) + 100;
    }, 100);
    return { ...env, flow };
  }

  it('its publisher leaves: closed by force with the m-section kept; the session, its transport and the others go on', async () => {
    const { t, server, audio, pc, flow } = await listener();
    const s = t.session;
    const tag = s.pulls.get('alice').mid;
    expect(bundleTagOf(pc().localDescription)).toBe(tag);
    t.onMember(server.member('left', A, { rev: 2 }));
    expect(audio.remove).toHaveBeenCalledWith('alice');
    await settle();
    expect(server.sent('sfuClose').map((r) => r.data)).toEqual([{ requestId: expect.any(String), sessionId: s.sessionId, mids: [tag], force: true }]);
    expect(pc().transceivers.find((x) => x.mid === tag).stopped).toBe(false);
    expect(pc().connectionState).toBe('connected');
    expect(s.pulls.has('alice')).toBe(false);
    expect(s.byMid.has(tag)).toBe(false);
    expect(s.closeBacklog).toEqual([]);
    // the others still flow, nothing recovers
    const before = t.pulledBytes().bob;
    await settle(5000);
    expect(t.pulledBytes().bob).toBeGreaterThan(before);
    expect(t.session).toBe(s);
    expect(t.stats.stalls).toBe(0);
    clearInterval(flow);
  });

  it('several leave at once: the tag by force, the rest negotiated; the last one too', async () => {
    const { t, server, pc, flow } = await listener();
    const mids = ALL.map((m) => t.session.pulls.get(m.username).mid);
    t.onMember(server.member('left', A, { rev: 2 }));
    t.onMember(server.member('left', B, { rev: 3 }));
    await settle();
    const closes = server.sent('sfuClose').map((r) => r.data);
    expect(closes.filter((d) => d.force).map((d) => d.mids)).toEqual([[mids[0]]]);
    expect(closes.filter((d) => !d.force).flatMap((d) => d.mids)).toEqual([mids[1]]);
    t.onRoster(server.roster([], { rev: 4, self: { sessionId: t.session.sessionId, trackName: null, state: 'live' } }));
    await settle();
    expect(server.last('sfuClose').data).toMatchObject({ mids: [mids[2]], offer: { type: 'offer' } });
    expect(pc().connectionState).toBe('connected');
    expect(t.session.pulls.size).toBe(0);
    clearInterval(flow);
  });

  it('the same member comes back: pulled on a new mid, heard; my unmute still pushes on the same session', async () => {
    const { t, server, audio, state, pc, flow } = await listener();
    const s = t.session;
    const tag = s.pulls.get('alice').mid;
    t.onMember(server.member('left', A, { rev: 2 }));
    await settle();
    audio.add.mockClear();
    t.onMember(server.member('joined', { ...A, sessionId: 'sa2' }, { rev: 3 }));
    await settle();
    const p = s.pulls.get('alice');
    expect(p.mid).not.toBe(tag);
    expect(s.byMid.get(p.mid)).toBe('alice');
    expect(p.transceiver.mid).toBe(p.mid);
    expect(audio.add.mock.calls).toEqual([['alice', p.transceiver.receiver.track, { mid: p.mid }]]);
    await settle(1000);
    expect(t.pulledBytes().alice).toBeGreaterThan(0);
    state.mic = micTrack();
    t.micReady();
    await settle();
    expect(server.sent('sfuPush').map((r) => r.data.sessionId)).toEqual([s.sessionId]);
    expect(t.session).toBe(s);
    expect(pc().connectionState).toBe('connected');
    // it leaves again: a mid of its own now, negotiated
    t.onMember(server.member('left', { ...A, sessionId: 'sa2' }, { rev: 4 }));
    await settle();
    expect(server.last('sfuClose').data).toMatchObject({ mids: [p.mid], offer: { type: 'offer' } });
    clearInterval(flow);
  });

  it('should the SFU ever offer the kept mid again, its track is the new member\'s though no ontrack fires', async () => {
    const { t, server, audio, pc, flow } = await listener();
    const tag = t.session.pulls.get('alice').mid;
    const kept = pc().transceivers.find((x) => x.mid === tag);
    t.onMember(server.member('left', A, { rev: 2 }));
    await settle();
    audio.add.mockClear();
    server.freeMids.push(tag);
    t.onMember(server.member('joined', { ...A, sessionId: 'sa2' }, { rev: 3 }));
    await settle();
    expect(t.session.pulls.get('alice')).toMatchObject({ mid: tag, transceiver: kept });
    expect(audio.add.mock.calls).toEqual([['alice', kept.receiver.track, { mid: tag }]]);
    clearInterval(flow);
  });

  it('SDP stays bounded through churn: one kept m-section, every other mid reused', async () => {
    const { t, server, pc, flow } = await listener();
    server.reuseMids = true;
    const s = t.session;
    let rev = 1;
    const at = { alice: 'sa', bob: 'sb', dan: 'sd' };
    for (let i = 0; i < 30; i++) {
      for (const username of Object.keys(at)) {
        t.onMember(server.member('left', { username, sessionId: at[username], trackName: 'mic' }, { rev: ++rev }));
        // eslint-disable-next-line no-await-in-loop
        await settle(50);
        at[username] = `${username}-${i}`;
        t.onMember(server.member('joined', { username, sessionId: at[username], trackName: 'mic' }, { rev: ++rev }));
        // eslint-disable-next-line no-await-in-loop
        await settle(50);
      }
    }
    expect(pc().mLines).toBe(4);
    expect(t.session).toBe(s);
    expect([...s.pulls.keys()].sort()).toEqual(['alice', 'bob', 'dan']);
    expect(server.sent('sfuClose').filter((r) => r.data.force)).toHaveLength(1);
    expect(server.sent('sfuSession')).toHaveLength(1);
    clearInterval(flow);
  });

  it('a publisher first: my own m-section is the tag, so every pull closes negotiated', async () => {
    const { t, server, pc, flow } = await listener({ mic: micTrack() });
    expect(bundleTagOf(pc().localDescription)).toBe(t.session.published.mid);
    t.onMember(server.member('left', A, { rev: 2 }));
    await settle();
    expect(server.sent('sfuClose').map((r) => !!r.data.force)).toEqual([false]);
    expect(pc().connectionState).toBe('connected');
    clearInterval(flow);
  });

  it('the tag is the SDP\'s, not the first transceiver: my push refused first, pushed after the pulls', async () => {
    const { t, server, pc } = setup({ mic: micTrack() });
    t.start();
    server.fail('sfuPush', 'busy');
    server.once('sfuPush', () => ({ ok: false, error: server.err('busy') }));
    t.onRoster(server.roster([A, B]));
    await settle();
    // muted meanwhile: the pulls go first
    const mic = t._getMicTrack();
    t._getMicTrack = () => null;
    await settle(2000);
    pc().setState('connected');
    t._getMicTrack = () => mic;
    server.onceScripts.clear();
    t.micReady();
    await settle();
    expect(t.session.published).toBeTruthy();
    expect(pc().transceivers[0]).toBe(t.session.pushTx);
    const tag = t.session.pulls.get('alice').mid;
    expect(bundleTagOf(pc().localDescription)).toBe(tag);
    t.onMember(server.member('left', A, { rev: 2 }));
    await settle();
    expect(server.last('sfuClose').data).toMatchObject({ mids: [tag], force: true });
    expect(pc().connectionState).toBe('connected');
  });

  it('a local description with no BUNDLE line: the first live m-section counts as the tag', async () => {
    const { t, server, pc, flow } = await listener();
    const first = t.session.pulls.get('alice').mid;
    pc().localDescription = { ...pc().localDescription, sdp: pc().localDescription.sdp.replace(/\r\na=group:BUNDLE[^\r]*/, '') };
    expect(bundleTagOf(pc().localDescription)).toBe(null);
    t.onMember(server.member('left', A, { rev: 2 }));
    await settle();
    expect(server.sent('sfuClose').map((r) => [r.data.mids, !!r.data.force])).toEqual([[[first], true]]);
    clearInterval(flow);
  });

  it('should the SFU\'s answer reject it, the dead transport is replaced: a new session, everyone else pulled and heard again', async () => {
    const { t, server, audio, pc, flow } = await listener();
    const s = t.session;
    const dead = pc();
    const tag = s.pulls.get('alice').mid;
    server.once('sfuClose', (d, defaults) => ({ ...defaults(), answer: { type: 'answer', sdp: `v=0 close answer reject=${tag}` } }));
    t.onMember(server.member('left', B, { rev: 2 })); // bob's own close is negotiated
    await settle();
    expect(dead.dead).toBe(true);
    expect(dead.connectionState).toBe('new');
    audio.add.mockClear();
    await settle(600);
    expect(t.session).not.toBe(s);
    expect(dead.signalingState).toBe('closed');
    expect(server.sent('sfuIceRestart')).toHaveLength(0);
    expect(audio.add.mock.calls.map((c) => c[0])).toEqual(['alice', 'dan']);
    pc().setState('connected');
    await settle(1000);
    expect(t.pulledBytes().dan).toBeGreaterThan(0);
    clearInterval(flow);
  });

  it('a force close the server could not take goes again (the backlog), never a stop', async () => {
    const { t, server, pc, flow } = await listener();
    const tag = t.session.pulls.get('alice').mid;
    server.fail('sfuClose', 'busy');
    t.onMember(server.member('left', A, { rev: 2 }));
    await settle(3000);
    expect(server.sent('sfuClose').map((r) => [r.data.mids, !!r.data.force])).toEqual([[[tag], true], [[tag], true]]);
    expect(pc().transceivers.find((x) => x.mid === tag).stopped).toBe(false);
    clearInterval(flow);
  });
});

describe('a transport that went away under the session (connected once, then new / connecting)', () => {
  async function connected({ mic = null } = {}) {
    const env = setup({ mic });
    env.t.start();
    env.t.onRoster(env.server.roster([A, B]));
    await settle();
    env.pc().setState('connected');
    await settle();
    return env;
  }

  it('back to new: 2 s, then a new session (no ICE restart: nothing to restart on), pushed and pulled again', async () => {
    const { t, server, pc } = await connected({ mic: micTrack() });
    const s = t.session;
    pc().setState('connecting');
    pc().setState('new');
    await settle(1900);
    expect(t.session).toBe(s);
    await settle(200);
    expect(s.pc.connectionState).toBe('closed');
    expect(t.session).not.toBe(s);
    expect(server.sent('sfuIceRestart')).toHaveLength(0);
    expect(server.sent('sfuPush')).toHaveLength(2);
    expect(server.last('sfuPull').data.tracks).toHaveLength(2);
    expect(server.last('sfuPull').data.sessionId).toBe(t.session.sessionId);
  });

  it('new with ICE still saying connected (Chromium\'s order) counts as down', async () => {
    const { t, pc } = await connected();
    const s = t.session;
    pc().connectionState = 'new';
    pc().onconnectionstatechange();
    await settle(2100);
    expect(t.session).not.toBe(s);
  });

  it('a browser without connectionState (Firefox before 113): ICE says it', async () => {
    const { t, server, pc } = setup({ mic: micTrack() });
    t.start();
    t.onRoster(server.roster([A]));
    await settle();
    const s = t.session;
    pc().setState(undefined, 'checking');
    expect(s.connectedOnce).toBeFalsy();
    pc().setState(undefined, 'connected');
    await settle(CONNECT_TIMEOUT_MS * 2);
    expect(t.session).toBe(s);
    pc().setState(undefined, 'completed');
    pc().setState(undefined, 'disconnected');
    await settle(2000);
    expect(server.sent('sfuIceRestart')).toHaveLength(1);
  });

  it('connecting with ICE still connected (DTLS down) is not up: a publisher with nobody to pull recovers too', async () => {
    const { t, server, pc } = setup({ mic: micTrack() });
    t.start();
    t.onRoster(server.roster([QUIET]));
    await settle();
    pc().setState('connected');
    await settle();
    const s = t.session;
    expect(s.pulls.size).toBe(0);
    pc().setState('connecting', 'connected');
    await settle(1900);
    expect(server.sent('sfuIceRestart')).toHaveLength(0);
    await settle(100);
    expect(server.sent('sfuIceRestart')).toHaveLength(1);
    // the restart's answer does not bring DTLS back: 6 s, the second try, 6 s, a new session
    await settle(5900);
    expect(server.sent('sfuIceRestart')).toHaveLength(1);
    await settle(100);
    expect(server.sent('sfuIceRestart')).toHaveLength(2);
    await settle(6000);
    expect(t.session).not.toBe(s);
    expect(server.sent('sfuPush')).toHaveLength(2);
  });

  it('new, then connecting with ICE connected: the recovery armed by new still comes', async () => {
    const { t, server, pc } = await connected({ mic: micTrack() });
    pc().setState('new', 'connected');
    await settle(1000);
    pc().setState('connecting', 'connected');
    await settle(900);
    expect(server.sent('sfuIceRestart')).toHaveLength(0);
    await settle(100);
    expect(server.sent('sfuIceRestart')).toHaveLength(1);
    expect(t.session.downSince).not.toBe(null);
  });

  it('a first connect stuck in DTLS (ICE connected, connecting) is not connected: replaced at the connect timeout', async () => {
    const { t, server, pc } = setup({ mic: micTrack() });
    t.start();
    t.onRoster(server.roster([A]));
    await settle();
    const s = t.session;
    pc().setState('connecting', 'connected');
    await settle(CONNECT_TIMEOUT_MS - 100);
    expect(t.session).toBe(s);
    await settle(200);
    expect(t.session).not.toBe(s);
    expect(server.sent('sfuIceRestart')).toHaveLength(0);
  });

  it('connecting: the 2 s wait, then an ICE restart on the same session; healed meanwhile: nothing', async () => {
    const { t, server, pc } = await connected({ mic: micTrack() });
    const s = t.session;
    pc().setState('connecting');
    await settle(1000);
    pc().setState('connected');
    await settle(3000);
    expect(server.sent('sfuIceRestart')).toHaveLength(0);
    pc().setState('connecting');
    await settle(2000);
    expect(server.sent('sfuIceRestart')).toHaveLength(1);
    expect(t.session).toBe(s);
  });

  it('a session still connecting for the first time is not lost', async () => {
    const { t, server, pc } = setup({ mic: micTrack() });
    t.start();
    t.onRoster(server.roster([A]));
    await settle();
    const s = t.session;
    pc().setState('connecting');
    await settle(3000);
    expect(t.session).toBe(s);
    expect(server.sent('sfuIceRestart')).toHaveLength(0);
  });

  it('the stall detector keeps watching it', async () => {
    const { t, pc } = await connected();
    const s = t.session;
    for (const p of s.pulls.values()) pc().bytes[p.mid] = 100;
    await settle(600);
    // no state event at all: only the bytes say it
    pc().connectionState = 'connecting';
    pc().iceConnectionState = 'new';
    await settle(3000);
    expect(t.stats.stalls).toBe(1);
    expect(t.session).not.toBe(s);
  });

  it('the bundle m-section rejected (the SFU\'s answer): a new session at the next sample, whatever the state says', async () => {
    const { t, server, pc } = await connected({ mic: micTrack() });
    const s = t.session;
    s.bundleTx.currentDirection = 'stopped';
    expect(s.bundleTx.mid).toBe(s.published.mid);
    expect(pc().connectionState).toBe('connected');
    await settle(600);
    expect(t.session).not.toBe(s);
    expect(server.sent('sfuIceRestart')).toHaveLength(0);
    expect(server.sent('sfuPush')).toHaveLength(2);
  });

  it.each([
    ['a listener that never unmutes: its first pull', null, [A], (s) => s.pulls.get('alice').mid],
    ['a publisher with nobody to pull: its push', micTrack(), [QUIET], (s) => s.published.mid],
  ])('the bundle m-section is noted by the first negotiation: %s', async (_name, mic, members, mid) => {
    const { t, server, pc } = setup({ mic });
    t.start();
    t.onRoster(server.roster(members));
    await settle();
    pc().setState('connected');
    const s = t.session;
    const tx = pc().transceivers.find((x) => x.mid === mid(s));
    tx.currentDirection = 'stopped';
    await settle(600);
    expect(t.session).not.toBe(s);
    expect(t.session.sessionId).toBe('sess2');
  });

  it.each([['currentDirection', 'stopped'], ['direction', 'stopped'], ['stopped', true]])('a stopped bundle transceiver is seen by its %s alone', async (field, value) => {
    const { t, pc } = await connected();
    const s = t.session;
    const tx = pc().transceivers.find((x) => x.mid === s.pulls.get('alice').mid);
    await settle(1100);
    expect(t.session).toBe(s);
    tx[field] = value;
    await settle(600);
    expect(t.session).not.toBe(s);
  });

  it('a rejected bundle m-section while the socket is away: asked once, no state event or late media cancels it, a new session once the room is back', async () => {
    const { t, server, pc } = await connected({ mic: micTrack() });
    const s = t.session;
    const recover = vi.spyOn(t, '_requestRecover');
    server.socket.isConnected = false;
    t.onSocketDisconnect();
    s.bundleTx.currentDirection = 'stopped';
    await settle(3000);
    expect(recover).toHaveBeenCalledTimes(1);
    pc().setState('connected'); // an up event with no transport behind it
    for (const p of s.pulls.values()) pc().bytes[p.mid] = 100; // a last read of old packets
    await settle(600);
    expect(recover).toHaveBeenCalledTimes(1);
    server.socket.id = 'sock-2';
    server.socket.isConnected = true;
    t.onRoster(server.roster([A, B], { rev: 2, self: { sessionId: s.sessionId, trackName: 'mic', state: 'reconnecting' } }));
    await settle();
    expect(t.session).not.toBe(s);
    expect(server.sent('sfuIceRestart')).toHaveLength(0);
    expect(server.sent('sfuPush')).toHaveLength(2);
  });
});

describe('a session closed while the loop is inside one of its steps (live 2026-11-30: no voice for a minute)', () => {
  const C = { username: 'carl', sessionId: 'sc', trackName: 'mic' };
  /** In the room, published, pulling alice (the bundle's own m-section is my push), bob and carl. */
  async function inRoom({ mic = micTrack() } = {}) {
    const env = setup({ mic });
    const lines = [];
    env.t._log = (...a) => lines.push(a.join(' '));
    env.t.start();
    env.t.onRoster(env.server.roster([A, B, C]));
    await settle();
    env.pc().setState('connected');
    await settle();
    return { ...env, lines, old: env.t.session, oldPc: env.pc() };
  }
  const leave = (t) => {
    t.stop({ leave: true });
    t.exitRoom();
  };
  const back = (t, server, members = [B, C]) => {
    t.enterRoom();
    t.start();
    t.onRoster(server.roster(members, { rev: 50 }));
  };
  /** Both ways on a new session, at once: no time passes. */
  async function voiceAgain({ t, server, old, lines, audio }, { pushes, members = ['bob', 'carl'] }) {
    for (let i = 0; i < 400; i++) await Promise.resolve();
    expect(t.session).toBeTruthy();
    expect(t.session).not.toBe(old);
    expect(server.sent('sfuPush')).toHaveLength(pushes);
    expect(t.session.published).toBeTruthy();
    expect([...t.session.pulls.keys()]).toEqual(members);
    for (const u of members) {
      expect(t.session.pulls.get(u)).toMatchObject({ asking: false, mid: expect.any(String) });
      expect(audio.add.mock.calls.filter((c) => c[0] === u).at(-1)[1]).toBe(t.session.pulls.get(u).track);
    }
    expect(t._busy).toBe(false);
    expect(t.stats.errors).toBe(0); // a superseded step is no refused one
    expect(lines.filter((l) => /stuck|loop error|refused/.test(l))).toEqual([]);
  }

  it('the fake does as a browser: a promise pending at close never settles, a call after it rejects', async () => {
    const pc = new FakeSfuPC({});
    const seen = [];
    const hold = FakeSfuPC.hold('createOffer');
    pc.createOffer().then(() => seen.push('offer'), () => seen.push('offer refused'));
    pc.setRemoteDescription({ type: 'answer', sdp: '' }).then(() => seen.push('remote'), () => seen.push('remote refused'));
    pc.close();
    hold.release();
    await settle(60000);
    expect(seen).toEqual([]);
    await expect(pc.createOffer()).rejects.toThrow('closed');
  });

  // each WebRTC promise of a close that another member's leave started
  for (const op of ['createOffer', 'setLocalDescription', 'setRemoteDescription']) {
    it(`leaving while a close waits in ${op}: back in the lobby, voice both ways at once`, async () => {
      const env = await inRoom();
      const { t, server, oldPc } = env;
      const hold = FakeSfuPC.hold(op);
      t.onMember(server.member('left', { username: 'alice' }, { rev: 2 }));
      await settle();
      expect(hold).toMatchObject({ taken: true, pc: oldPc });
      expect(t._busy).toBe(true);
      leave(t);
      expect(oldPc.connectionState).toBe('closed');
      await settle();
      expect(t._busy).toBe(false);
      back(t, server);
      await voiceAgain(env, { pushes: 2 });
      expect(server.last('sfuPull').data.sessionId).toBe(t.session.sessionId);
    });
  }

  it('... and back in the same task (no microtask between)', async () => {
    const env = await inRoom();
    FakeSfuPC.hold('setLocalDescription');
    env.t.onMember(env.server.member('left', { username: 'alice' }, { rev: 2 }));
    await settle();
    leave(env.t);
    back(env.t, env.server);
    await voiceAgain(env, { pushes: 2 });
  });

  for (const op of ['setRemoteDescription', 'createAnswer', 'setLocalDescription']) {
    it(`leaving while a pull waits in ${op}`, async () => {
      const env = await inRoom();
      const { t, server } = env;
      const hold = FakeSfuPC.hold(op);
      t.onMember(server.member('published', { username: 'dan', sessionId: 'sd', trackName: 'mic' }, { rev: 2 }));
      await settle();
      expect(hold.taken).toBe(true);
      leave(t);
      back(t, server);
      await voiceAgain(env, { pushes: 2 });
    });
  }

  for (const op of ['createOffer', 'setLocalDescription', 'setRemoteDescription']) {
    it(`leaving while the push waits in ${op}`, async () => {
      const env = await inRoom({ mic: null });
      const { t, server, state } = env;
      const hold = FakeSfuPC.hold(op);
      state.mic = micTrack();
      t.micReady();
      await settle();
      expect(hold.taken).toBe(true);
      const pushes = server.sent('sfuPush').length;
      leave(t);
      back(t, server);
      await voiceAgain(env, { pushes: pushes + 1 });
    });

    it(`leaving while an ICE restart waits in ${op}`, async () => {
      const env = await inRoom();
      const { t, server, oldPc } = env;
      const hold = FakeSfuPC.hold(op);
      oldPc.setState('failed');
      await settle();
      expect(hold.taken).toBe(true);
      leave(t);
      back(t, server);
      await voiceAgain(env, { pushes: 2 });
    });
  }

  const LATE_REFUSAL = { ok: false, error: { code: 'cloudflare_error', retryable: true, retryAfterMs: null, status: 503, cfCode: null } };
  for (const [event, late] of ['sfuClose', 'sfuPull', 'sfuRenegotiate', 'sfuPush', 'sfuIceRestart'].flatMap((e) => [[e, null], [e, LATE_REFUSAL]])) {
    it(`a request still waiting for its reply (${event}) when the session ends holds nothing up, and its late ${late ? 'refusal' : 'reply'} does nothing`, async () => {
      const env = await inRoom({ mic: event === 'sfuPush' ? null : micTrack() });
      const { t, server, state, oldPc, old } = env;
      server.once(event, () => null); // no reply
      if (event === 'sfuClose') t.onMember(server.member('left', { username: 'alice' }, { rev: 2 }));
      else if (event === 'sfuPush') {
        state.mic = micTrack();
        t.micReady();
      } else if (event === 'sfuIceRestart') oldPc.setState('failed');
      else t.onMember(server.member('published', { username: 'dan', sessionId: 'sd', trackName: 'mic' }, { rev: 2 }));
      await settle();
      expect(server.held.map((h) => h.event)).toEqual([event]);
      // the server ended the session, with no stop() (which cancels requests)
      const pushes = server.sent('sfuPush').length;
      t.onRoster(server.roster([B, C], { rev: 60, self: { sessionId: null } }));
      await voiceAgain(env, { pushes: pushes + 1 });
      // its reply comes after all: nothing of the new session moves
      const now = t.session;
      now.pc.setState('connected');
      const pulls = JSON.stringify([...now.pulls.keys()]);
      const requests = server.requests.length;
      const adds = env.audio.add.mock.calls.length;
      const spies = ['createOffer', 'createAnswer', 'setLocalDescription', 'setRemoteDescription'].map((m) => vi.spyOn(oldPc, m));
      server.release(0, late);
      await settle(REPLY_TIMEOUT_MS);
      for (const spy of spies) expect(spy).not.toHaveBeenCalled();
      expect(t.stats.errors).toBe(0);
      expect(t.session).toBe(now);
      expect(JSON.stringify([...now.pulls.keys()])).toBe(pulls);
      expect(old.pulls.size).toBe(0);
      expect(env.audio.add.mock.calls.length).toBe(adds);
      expect(server.requests.slice(requests).filter((r) => r.data.sessionId === old.sessionId)).toEqual([]);
    });
  }

  it('leaving between two tries of a refused renegotiate: the second is never sent', async () => {
    const env = await inRoom();
    const { t, server, old } = env;
    server.once('sfuRenegotiate', () => LATE_REFUSAL);
    t.onMember(server.member('published', { username: 'dan', sessionId: 'sd', trackName: 'mic' }, { rev: 2 }));
    await settle();
    const tries = () => server.sent('sfuRenegotiate').filter((r) => r.data.sessionId === old.sessionId).length;
    const before = tries();
    leave(t);
    back(t, server);
    await voiceAgain(env, { pushes: 2 });
    await settle(20000);
    expect(tries()).toBe(before);
  });

  it('leaving while a resume waits for its reply', async () => {
    const env = await inRoom();
    const { t, server, old } = env;
    server.once('sfuResume', () => null);
    server.socket.id = 'sock-2';
    t.onRoster(server.roster([A, B, C], { rev: 40, self: { sessionId: old.sessionId } }));
    await settle();
    expect(server.held.map((h) => h.event)).toEqual(['sfuResume']);
    leave(t);
    back(t, server);
    await voiceAgain(env, { pushes: 2 });
  });

  it('a rollback that never settles (a refused close, then the leave)', async () => {
    const env = await inRoom();
    const { t, server } = env;
    const hold = FakeSfuPC.hold('rollback');
    server.fail('sfuClose', 'invalid');
    t.onMember(server.member('left', { username: 'alice' }, { rev: 2 }));
    await settle();
    expect(hold.taken).toBe(true);
    leave(t);
    back(t, server);
    await voiceAgain(env, { pushes: 2 });
  });

  for (const [how, err] of [['resolves', null], ['rejects', new Error('late')]]) {
    it(`a browser where the abandoned promise ${how} after all, while the new session's loop is at work: nothing of it moves`, async () => {
      const env = await inRoom();
      const { t, server, old } = env;
      const hold = FakeSfuPC.hold('createOffer');
      t.onMember(server.member('left', { username: 'alice' }, { rev: 2 }));
      await settle();
      leave(t);
      server.once('sfuPull', () => null); // the new session's pull waits for its reply
      back(t, server);
      await settle();
      const now = t.session;
      expect(now).not.toBe(old);
      expect(t._busy).toBe(true);
      const requests = server.requests.length;
      hold.settleLate(err);
      await settle();
      expect(t._busy).toBe(true); // still the new loop's
      expect(t.session).toBe(now);
      expect([...now.pulls.values()].every((p) => p.asking)).toBe(true);
      expect(now.closeBacklog).toEqual([]);
      expect(t._retryAt).toBe(0);
      expect(server.requests).toHaveLength(requests);
      server.release();
      await voiceAgain(env, { pushes: 2 });
    });
  }

  for (const [op, how, err] of [
    ['setRemoteDescription', 'resolves', null], ['setRemoteDescription', 'rejects', new Error('late')],
    ['createAnswer', 'resolves', null], ['setLocalDescription', 'resolves', null],
  ]) {
    it(`a pull's ${op} that ${how} after all: the dead session goes no further (no answer, no request, no audio)`, async () => {
      const env = await inRoom();
      const { t, server, audio, old, oldPc } = env;
      const hold = FakeSfuPC.hold(op);
      t.onMember(server.member('published', { username: 'dan', sessionId: 'sd', trackName: 'mic' }, { rev: 2 }));
      await settle();
      expect(hold).toMatchObject({ taken: true, pc: oldPc });
      leave(t);
      back(t, server);
      await voiceAgain(env, { pushes: 2 });
      const requests = server.requests.length;
      const adds = audio.add.mock.calls.length;
      const now = t.session;
      const answers = vi.spyOn(oldPc, 'createAnswer');
      const mids = JSON.stringify([...now.byMid]);
      hold.settleLate(err);
      await settle();
      expect(oldPc.signalingState).toBe('closed');
      expect(answers).not.toHaveBeenCalled();
      expect(server.requests).toHaveLength(requests);
      expect(audio.add.mock.calls.length).toBe(adds);
      expect(t.session).toBe(now);
      expect(JSON.stringify([...now.byMid])).toBe(mids);
      expect(now.closeBacklog).toEqual([]);
      expect([old.pulls.size, old.byMid.size, old.closeBacklog.length]).toEqual([0, 0, 0]);
      expect(t._retryAt).toBe(0);
    });
  }

  for (const op of ['createOffer', 'setLocalDescription', 'setRemoteDescription']) {
    it(`an ICE restart's ${op} that resolves after all: the dead session sends nothing and waits for nothing (no timer)`, async () => {
      const env = await inRoom();
      const { t, server, old, oldPc } = env;
      const hold = FakeSfuPC.hold(op);
      oldPc.setState('failed');
      await settle();
      expect(hold).toMatchObject({ taken: true, pc: oldPc });
      leave(t);
      back(t, server);
      await voiceAgain(env, { pushes: 2 });
      const requests = server.requests.length;
      hold.settleLate();
      await settle();
      expect(server.requests).toHaveLength(requests);
      expect(old.timers.size).toBe(0);
      expect(old.waitConnected).toBeFalsy();
    });

    it(`the push's ${op} that resolves after all: the dead session sends nothing and is not published`, async () => {
      const env = await inRoom({ mic: null });
      const { t, server, state, old, oldPc } = env;
      const hold = FakeSfuPC.hold(op);
      state.mic = micTrack();
      t.micReady();
      await settle();
      expect(hold).toMatchObject({ taken: true, pc: oldPc });
      const pushes = server.sent('sfuPush').length;
      leave(t);
      back(t, server);
      await voiceAgain(env, { pushes: pushes + 1 });
      const requests = server.requests.length;
      const { published } = t.session;
      hold.settleLate();
      await settle();
      expect(server.requests).toHaveLength(requests);
      expect(old.published).toBe(null);
      expect(t.session.published).toBe(published);
    });

    it(`a close's ${op} that resolves after all: the dead session sends nothing`, async () => {
      const env = await inRoom();
      const { t, server, old, oldPc } = env;
      const hold = FakeSfuPC.hold(op);
      t.onMember(server.member('left', { username: 'alice' }, { rev: 2 }));
      await settle();
      expect(hold).toMatchObject({ taken: true, pc: oldPc });
      leave(t);
      back(t, server);
      await voiceAgain(env, { pushes: 2 });
      const requests = server.requests.length;
      const { closes } = t.stats;
      hold.settleLate();
      await settle();
      expect(server.requests).toHaveLength(requests);
      expect(t.stats.closes).toBe(closes);
      expect(old.closeBacklog).toEqual([]);
    });
  }

  // a queued job starts one microtask after its step: a stop in between
  for (const [what, start] of [
    ['a pull', ({ t, server }) => t.onMember(server.member('published', { username: 'dan', sessionId: 'sd', trackName: 'mic' }, { rev: 2 }))],
    ['a close', ({ t, server }) => t.onMember(server.member('left', { username: 'alice' }, { rev: 2 }))],
    ['a push', ({ t, state }) => { state.mic = micTrack(); t.micReady(); }],
    ['an ICE restart', ({ oldPc }) => oldPc.setState('failed')],
    ['a close by force', ({ t, old }) => { old.closeBacklog.push('77'); t._kick(); }],
  ]) {
    it(`leaving in the same task that started ${what}: none of it runs on the dead session`, async () => {
      const env = await inRoom({ mic: what === 'a push' ? null : micTrack() });
      const { t, server, oldPc, old } = env;
      const pushes = server.sent('sfuPush').length;
      const requests = server.requests.length;
      const spies = ['addTransceiver', 'createOffer', 'createAnswer', 'setLocalDescription', 'setRemoteDescription', 'restartIce'].map((m) => vi.spyOn(oldPc, m));
      start(env);
      expect(t._busy).toBe(true);
      leave(t);
      back(t, server);
      await voiceAgain(env, { pushes: pushes + 1 });
      expect(server.requests.slice(requests).filter((r) => r.data.sessionId === old.sessionId).map((r) => r.event)).toEqual(['sfuLeave']);
      for (const spy of spies) expect(spy).not.toHaveBeenCalled();
    });
  }

  it('a loop freed as stuck whose step ends late: the new loop\'s own stuck clock and dirty flag stay', async () => {
    const { t, server } = setup({ mic: micTrack() });
    const lines = [];
    t._log = (...a) => lines.push(a.join(' '));
    const step = t._step.bind(t);
    const ends = [];
    t._step = () => new Promise((resolve) => { ends.push(resolve); });
    t.start();
    t.onRoster(server.roster([A]));
    await settle(BUSY_STUCK_MS + 1000);
    t.onMember(server.member('joined', B, { rev: 2 })); // freed; the new loop hangs too
    await settle(BUSY_STUCK_MS / 2);
    expect(ends).toHaveLength(2);
    ends[0](true); // the first loop's step: "run me again"
    await settle();
    expect(t._dirty).toBe(false);
    expect(ends).toHaveLength(2);
    await settle(BUSY_STUCK_MS / 2 + 1000);
    t._step = step;
    t.micReady(); // stuck for longer than BUSY_STUCK_MS by its own clock: freed
    await settle();
    expect(lines.filter((l) => l.includes('loop stuck'))).toHaveLength(2);
    expect(t.session?.published).toBeTruthy();
    expect([...t.session.pulls.keys()]).toEqual(['alice', 'bob']);
  });

  it('a loop freed as stuck: its late end clears nothing of the new loop (the busy flag, the asks, the backoff)', async () => {
    const { t, server } = setup({ mic: micTrack() });
    const step = t._step.bind(t);
    let fail;
    t._step = () => new Promise((_, reject) => { fail = reject; });
    t.start();
    t.onRoster(server.roster([A]));
    await settle(BUSY_STUCK_MS + 1000);
    t._step = step;
    server.once('sfuPull', () => null);
    t.onMember(server.member('joined', B, { rev: 2 }));
    await settle();
    expect(t._busy).toBe(true);
    expect(t.session.pulls.get('alice').asking).toBe(true);
    fail(new Error('late'));
    await settle();
    expect(t._busy).toBe(true);
    expect(t.session.pulls.get('alice')?.asking).toBe(true);
    expect(t._retryAt).toBe(0);
    server.release();
    await settle();
    expect(t.session.pulls.get('alice').mid).toBeTruthy();
    expect(t._busy).toBe(false);
  });
});

describe('SerialQueue', () => {
  it('drop settles the running and the waiting jobs at once, and a run after it', async () => {
    const q = new SerialQueue();
    const ran = [];
    const a = q.run(() => { ran.push('a'); return new Promise(() => {}); });
    const b = q.run(() => { ran.push('b'); return 1; });
    await settle();
    q.drop();
    expect(await a).toEqual({ superseded: true });
    expect(await b).toEqual({ superseded: true });
    expect(await q.run(() => { ran.push('c'); })).toEqual({ superseded: true });
    expect(ran).toEqual(['a']);
  });

  for (const [how, end] of [['settles', (j) => j.resolve('late')], ['rejects', (j) => j.reject(new Error('late'))]]) {
    it(`the jobs waiting behind one that ${how} after the drop never run`, async () => {
      const q = new SerialQueue();
      const ran = [];
      const job = {};
      const a = q.run(() => { ran.push('a'); return new Promise((resolve, reject) => Object.assign(job, { resolve, reject })); });
      const b = q.run(() => { ran.push('b'); return 1; });
      const c = q.run(() => { ran.push('c'); return 2; });
      await settle();
      expect(ran).toEqual(['a']);
      q.drop();
      end(job); // the tail is free: only `dropped` stops b and c now
      await settle();
      expect(await Promise.all([a, b, c])).toEqual([{ superseded: true }, { superseded: true }, { superseded: true }]);
      expect(ran).toEqual(['a']);
      expect(q.pending).toBe(0);
    });
  }

  it('a drop in the same task as the run: the job never starts', async () => {
    const q = new SerialQueue();
    const ran = [];
    const a = q.run(() => { ran.push('a'); return 1; });
    q.drop();
    expect(await a).toEqual({ superseded: true });
    await settle();
    expect(ran).toEqual([]);
  });

  it('a job that rejects after the drop rejects nowhere (no unhandled rejection)', async () => {
    const q = new SerialQueue();
    let fail;
    const a = q.run(() => new Promise((_, reject) => { fail = reject; }));
    await settle();
    q.drop();
    fail(new Error('late'));
    expect(await a).toEqual({ superseded: true });
    await settle();
  });
});

describe('off the tournament lobby screen', () => {
  it('a roster there (a reconnect on the score screen) is not used: no session, no push of the open mic', async () => {
    const { t, server } = setup({ mic: micTrack() });
    t.exitRoom();
    t.start(); // the table's voice
    expect(t.onRoster(server.roster([A]))).toBe(false);
    t.onMember(server.member('joined', B, { rev: 2 }));
    await settle(5000);
    expect(server.requests).toEqual([]);
    expect(t.mode).toBe(null);
    expect(t.hasCompany()).toBe(false);
    expect(t.members()).toEqual([]);
    // back on the lobby: the server sends it again (returnToTournament)
    t.enterRoom();
    expect(t.onRoster(server.roster([A, B], { rev: 2 }))).toBe(true);
    await settle();
    expect(t.hasCompany()).toBe(true);
    expect(server.sent('sfuPush')).toHaveLength(1);
    expect([...t.session.pulls.keys()]).toEqual(['alice', 'bob']);
  });

  it('a page that never showed the lobby (a reload at the table) is off it', () => {
    const t = new SfuTransport({ win: null, log: () => {} });
    expect(t.onRoster(createFakeSfuServer().roster([A]))).toBe(false);
    expect(t.mode).toBe(null);
  });
});

describe('a tournament table\'s room (gameId)', () => {
  const G1 = { gameId: 'g1' };

  it('used only at that table: another game\'s, or any table\'s on the lobby screen, changes nothing', async () => {
    const { t, server, state } = setup({ mic: micTrack(), place: 'table', table: 'g1' });
    t.start();
    expect(t.onRoster(server.roster([A], { gameId: 'g2' }))).toBe(false);
    expect(t.mode).toBe(null);
    expect(t.onRoster(server.roster([A], G1))).toBe(true);
    await settle();
    expect(t.hasCompany()).toBe(true);
    expect(server.sent('sfuPush')).toHaveLength(1);
    expect(t.members().map((m) => m.username)).toEqual(['alice']);
    // a late one for a table left before
    expect(t.onRoster(server.roster([], { gameId: 'g0', status: 'out', rev: 9 }))).toBe(false);
    expect(t.status).toBe('admitted');
    t.stop();
    t.exitRoom();
    t.enterRoom('lobby');
    state.table = null;
    expect(t.onRoster(server.roster([A], { ...G1, rev: 2 }))).toBe(false);
    expect(t.mode).toBe(null);
  });

  it('sfuMember: only of the room I hold (a lobby one at the table, a table one in the lobby, another table\'s are ignored)', () => {
    const { t, server } = setup({ place: 'table', table: 'g1' });
    t.onRoster(server.roster([A], G1));
    t.onMember(server.member('joined', B, { rev: 5 }));
    t.onMember(server.member('joined', B, { rev: 5, gameId: 'g2' }));
    expect(t.members().map((m) => m.username)).toEqual(['alice']);
    t.onMember(server.member('joined', B, { rev: 2, ...G1 }));
    expect(t.members().map((m) => m.username)).toEqual(['alice', 'bob']);
    t.exitRoom();
    t.enterRoom('lobby');
    t.onRoster(server.roster([A]));
    t.onMember(server.member('joined', B, { rev: 2, ...G1 }));
    expect(t.members().map((m) => m.username)).toEqual(['alice']);
  });

  it('lobby, then a table, then the lobby: a new session and PeerConnection each, my microphone pushed to each', async () => {
    const { t, server, state } = setup({ mic: micTrack() });
    t.start();
    t.onRoster(server.roster([A]));
    await settle();
    const lobbyPc = t.session.pc;
    t.onRoster(server.roster([], { status: 'out', rev: 2 }));
    expect(lobbyPc.connectionState).toBe('closed');
    t.stop();
    t.exitRoom();
    state.table = 'g1';
    t.enterRoom('table');
    t.onRoster(server.roster([B], G1));
    t.start();
    await settle();
    expect(t.session.pc).not.toBe(lobbyPc);
    expect(t.session.sessionId).toBe('sess2');
    expect([...t.session.pulls.keys()]).toEqual(['bob']);
    const tablePc = t.session.pc;
    t.stop();
    t.exitRoom();
    state.table = null;
    t.enterRoom('lobby');
    expect(tablePc.connectionState).toBe('closed');
    expect(server.sent('sfuLeave').map((r) => r.data.sessionId)).toEqual(['sess2']);
    t.onRoster(server.roster([A], { rev: 3 }));
    t.start();
    await settle();
    expect(t.session.sessionId).toBe('sess3');
    expect(server.sent('sfuPush').map((r) => r.data.sessionId)).toEqual(['sess1', 'sess2', 'sess3']);
    expect(server.sent('sfuResume')).toHaveLength(0);
  });

  it('a roster of another table while a session is held closes it first, with no sfuLeave and no resume', async () => {
    const { t, server, state } = setup({ mic: micTrack(), place: 'table', table: 'g1' });
    t.start();
    t.onRoster(server.roster([A], G1));
    await settle();
    const { pc } = t.session;
    state.table = 'g2';
    server.socket.id = 'sock-2';
    // even one that names the old session and a new bootId
    t.onRoster(server.roster([B], { gameId: 'g2', bootId: 'boot2', self: { sessionId: 'sess1', trackName: 'mic', state: 'reconnecting' } }));
    await settle();
    expect(pc.connectionState).toBe('closed');
    expect(t.session.sessionId).toBe('sess2');
    expect([...t.session.pulls.keys()]).toEqual(['bob']);
    expect(server.sent('sfuLeave')).toHaveLength(0);
    expect(server.sent('sfuResume')).toHaveLength(0);
  });

  it('a session asked for in one room and answered in another is not used', async () => {
    const { t, server, state } = setup({ mic: micTrack(), place: 'table', table: 'g1' });
    server.once('sfuSession', () => null); // held
    t.start();
    t.onRoster(server.roster([A], G1));
    await settle();
    state.table = 'g2';
    t.onRoster(server.roster([A], { gameId: 'g2' }));
    server.release(0, { sessionId: 'old', sessionToken: 'x' });
    await settle();
    expect(server.sent('sfuLeave').map((r) => r.data.sessionId)).toEqual(['old']);
    expect(t.session.sessionId).toBe('sess1');
    expect(server.sent('sfuPush')).toHaveLength(1);
  });

  it('a socket reconnect at the table (its score screen too) resumes the same session on the roster after the carrier', async () => {
    const { t, server } = setup({ mic: micTrack(), place: 'table', table: 'g1' });
    t.start();
    t.onRoster(server.roster([A], G1));
    await settle();
    const s = t.session;
    t.onSocketDisconnect();
    server.socket.id = 'sock-2';
    t.onRoster(server.roster([A], { ...G1, rev: 4, self: { sessionId: s.sessionId, trackName: 'mic', state: 'reconnecting' } }));
    await settle();
    expect(t.session).toBe(s);
    expect(server.sent('sfuResume')).toHaveLength(1);
    expect(server.sent('sfuSession')).toHaveLength(1);
  });

  it('back on a new socket with no roster: after a while the room and its session are gone (no sfuLeave), the old list is no company', async () => {
    const { t, server } = setup({ mic: micTrack(), place: 'table', table: 'g1' });
    t.start();
    t.onRoster(server.roster([A], G1));
    await settle();
    const { pc } = t.session;
    const changed = vi.fn();
    t.onChange(changed);
    // the same socket (a new role at the table): nothing to wait for
    t.awaitRoster();
    await settle(AWAIT_ROSTER_MS + 100);
    expect(t.hasCompany()).toBe(true);
    t.onSocketDisconnect();
    server.socket.id = 'sock-2';
    t.awaitRoster();
    // dropped again meanwhile: the wait starts over with the next carrier
    await settle(AWAIT_ROSTER_MS - 1000);
    t.onSocketDisconnect();
    server.socket.id = 'sock-3';
    t.awaitRoster();
    await settle(AWAIT_ROSTER_MS - 1000);
    expect(t.hasCompany()).toBe(true);
    changed.mockClear();
    await settle(1100);
    expect(pc.connectionState).toBe('closed');
    expect(t.session).toBe(null);
    expect(t.mode).toBe(null);
    expect(t.hasCompany()).toBe(false);
    expect(changed).toHaveBeenCalled();
    expect(server.sent('sfuLeave')).toHaveLength(0);
    // a player comes back: the mesh; or the room opens after all
    t.onRoster(server.roster([A], { ...G1, bootId: 'boot2' }));
    expect(t.hasCompany()).toBe(true);
  });

  it.each([
    ['the roster', (t, server) => t.onRoster(server.roster([A], { ...G1, rev: 4 })), 'sfu'],
    ['a mesh event', (t) => t.onMeshEvent(), 'mesh'],
    ['the table left', (t) => t.exitRoom(), null],
  ])('%s ends that wait', async (_, act, mode) => {
    const { t, server } = setup({ place: 'table', table: 'g1' });
    t.onRoster(server.roster([A], G1));
    server.socket.id = 'sock-2';
    t.awaitRoster();
    act(t, server);
    const changed = vi.fn();
    t.onChange(changed);
    await settle(AWAIT_ROSTER_MS + 100);
    expect(changed).not.toHaveBeenCalled();
    expect(t.mode).toBe(mode);
  });

  it('the lobby\'s roster at a table whose room I hold says that room is over for me; without one, or with "out", nothing', async () => {
    const { t, server, onTableRoomLost } = setup({ mic: micTrack(), place: 'table', table: 'g1' });
    t.start();
    // no table room held (a mesh table): the lobby's roster is just not used
    expect(t.onRoster(server.roster([A]))).toBe(false);
    t.onMeshEvent();
    expect(t.onRoster(server.roster([A]))).toBe(false);
    expect(onTableRoomLost).not.toHaveBeenCalled();
    t.onRoster(server.roster([A], G1));
    await settle();
    expect(t.onRoster(server.roster([], { status: 'out' }))).toBe(false);
    expect(onTableRoomLost).not.toHaveBeenCalled();
    expect(t.onRoster(server.roster([A, B]))).toBe(false);
    expect(onTableRoomLost).toHaveBeenCalledTimes(1);
    // the page stops voice (main.js); nothing of the lobby was joined
    expect(t.members().map((m) => m.username)).toEqual(['alice']);
    expect(server.sent('sfuPush')).toHaveLength(1);
    // the same when the server first says "out" of the table's room
    t.onRoster(server.roster([], { ...G1, status: 'out', rev: 5 }));
    t.onRoster(server.roster([A]));
    expect(onTableRoomLost).toHaveBeenCalledTimes(2);
  });

  it('the switch to the mesh: "out" ends the session with no sfuLeave, a mesh event makes it a mesh room; a later table roster is an SFU room again', async () => {
    const { t, server } = setup({ mic: micTrack(), place: 'table', table: 'g1' });
    t.start();
    t.onRoster(server.roster([A], G1));
    await settle();
    const { pc } = t.session;
    expect(t.onRoster(server.roster([], { ...G1, status: 'out', rev: 2 }))).toBe(false);
    expect(pc.connectionState).toBe('closed');
    expect(t.hasCompany()).toBe(false);
    t.onMeshEvent();
    expect(t.mode).toBe('mesh');
    await settle(3000);
    expect(server.sent('sfuLeave')).toHaveLength(0);
    expect(server.sent('sfuSession')).toHaveLength(1);
    // a deploy restored the table as an SFU room
    expect(t.onRoster(server.roster([A], { ...G1, bootId: 'boot2' }))).toBe(true);
    await settle();
    expect(server.sent('sfuSession')).toHaveLength(2);
  });
});

describe('replaceMicTrack', () => {
  async function published() {
    const env = setup({ mic: micTrack() });
    env.t.start();
    env.t.onRoster(env.server.roster([A]));
    await settle();
    return env;
  }

  it('a refused sender.replaceTrack rejects', async () => {
    const { t } = await published();
    const { sender } = t.session.published;
    const old = sender.track;
    sender.failReplace = true;
    await expect(t.replaceMicTrack(micTrack())).rejects.toThrow('replaceTrack refused');
    expect(sender.track).toBe(old);
  });

  it('a session closed meanwhile is no refusal and not waited for (the promise never settles): the next push sends the new track', async () => {
    const { t, server, state } = await published();
    const track = micTrack();
    const old = t.session;
    const hold = FakeSfuPC.hold('replaceTrack');
    let done = false;
    const p = t.replaceMicTrack(track).then(() => {
      done = true;
      state.mic = track; // as VoiceChatManager._replaceOpenMic
    });
    await settle();
    expect(hold.taken).toBe(true);
    expect(done).toBe(false);
    t._closeSession(old, { leave: false });
    await p;
    await settle();
    expect(t.session).not.toBe(old);
    expect(server.sent('sfuPush')).toHaveLength(2);
    expect(t.session.published.sender.track).toBe(track);
  });

  it('a refusal that comes after the close is none either', async () => {
    const { t } = await published();
    const { session } = t;
    session.published.sender.replaceTrack = () => new Promise((_, reject) => {
      t._closeSession(session, { leave: false });
      reject(new Error('InvalidStateError'));
    });
    await t.replaceMicTrack(micTrack());
  });

  it('nothing published: nothing to do', async () => {
    const { t } = setup();
    await t.replaceMicTrack(micTrack());
  });
});
