/**
 * The SFU room inside the VoiceChatManager (docs/claude/voice.md, "SFU
 * voice, web"): every pulled track mixed in the session's ONE AudioContext
 * (a GainNode and an AnalyserNode per pull, one muted element for all of
 * them), the per-person volume (0-200%), mute and speaking indicator under
 * `sfu:<username>` ids, the first unmute's push and mute by track.enabled,
 * the stop's sfuLeave; and the mesh unchanged (flag off: no SFU traffic; a
 * mesh room while an SFU session is held closes it first).
 */
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest';
import { getVoiceChatManager, resetVoiceChatManager, sfuPeerId } from '../VoiceChatManager.js';
import { registerVoiceHandlers } from '../../handlers/voiceHandlers.js';
import { SERVER_EVENTS, CLIENT_EVENTS } from '../../constants/events.js';
import { getGameState } from '../../state/GameState.js';
import { forgetSessionMute } from '../voiceSessionMute.js';
import { FakeSfuPC, createFakeSfuServer } from '../../testing/fakeSfu.js';

const settle = async (ms = 0) => {
  await vi.advanceTimersByTimeAsync(ms);
  for (let i = 0; i < 30; i++) await Promise.resolve();
};

let contexts;
let micTracks;
class FakeMediaStream {
  constructor(tracks = []) { this.tracks = [...tracks]; }
  addTrack(t) { this.tracks.push(t); }
  removeTrack(t) { this.tracks = this.tracks.filter((x) => x !== t); }
  getAudioTracks() { return this.tracks; }
  getTracks() { return this.tracks; }
}

function fakeContext() {
  const ctx = {
    state: 'running',
    currentTime: 0,
    destination: { name: 'destination' },
    sources: [],
    gains: [],
    analysers: [],
    level: new Map(), // track -> rms the analyser reads
    createMediaStreamSource(stream) {
      const src = { stream, connected: [], connect(n) { this.connected.push(n); }, disconnect: vi.fn() };
      ctx.sources.push(src);
      return src;
    },
    createAnalyser() {
      const a = {
        fftSize: 256,
        connect() {},
        disconnect() {},
        getFloatTimeDomainData(buf) {
          const src = ctx.sources.find((s) => s.connected.includes(a));
          const v = ctx.level.get(src?.stream.tracks[0]) || 0;
          buf.fill(v);
        },
      };
      ctx.analysers.push(a);
      return a;
    },
    createGain() {
      const g = {
        gain: { value: 1, setTargetAtTime: vi.fn(function set(v) { this.value = v; }) },
        connected: [],
        connect(n) { this.connected.push(n); },
        disconnect: vi.fn(),
      };
      ctx.gains.push(g);
      return g;
    },
    createMediaStreamDestination() {
      const track = { kind: 'audio', id: 'silent', enabled: true, stop: vi.fn() };
      return { connect() {}, disconnect() {}, stream: new FakeMediaStream([track]) };
    },
    resume: async () => {},
    close: async () => {},
  };
  contexts.push(ctx);
  return ctx;
}

function newMic() {
  const track = { kind: 'audio', id: `mic-${micTracks.length}`, enabled: true, stop: vi.fn(), getSettings: () => ({}) };
  micTracks.push(track);
  return new FakeMediaStream([track]);
}

/** A SocketManager-shaped fake that the voice handlers register on, wired to the scripted SFU server. */
function fakeSignalSocket(server) {
  const handlers = new Map();
  const sm = server.socket;
  sm.on = (event, cb) => handlers.set(event, cb);
  sm.fire = (event, data) => handlers.get(event)?.(data);
  return sm;
}

async function startVoice(vm, sm) {
  const p = vm.initialize(sm);
  await settle();
  const req = sm.emit.mock.calls.filter((c) => c[0] === CLIENT_EVENTS.GET_VOICE_ICE_SERVERS).at(-1);
  if (req) vm.onIceServers({ iceServers: [{ urls: 'stun:stun.example.invalid:3478' }], turn: false, expiresInSec: null, requestId: req[1].requestId });
  await settle();
  await p;
}

const A = { username: 'alice', sessionId: 'sa', trackName: 'mic' };
const B = { username: 'bob', sessionId: 'sb', trackName: 'mic' };
const sfuEmits = (sm) => sm.emit.mock.calls.filter((c) => String(c[0]).startsWith('sfu'));

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout', 'setInterval', 'clearInterval', 'Date'] });
  forgetSessionMute();
  FakeSfuPC.reset();
  contexts = [];
  micTracks = [];
  getGameState().username = 'me';
  vi.stubGlobal('RTCPeerConnection', FakeSfuPC);
  vi.stubGlobal('RTCSessionDescription', function RTCSessionDescription(d) { return d; });
  vi.stubGlobal('RTCIceCandidate', function RTCIceCandidate(c) { return c; });
  vi.stubGlobal('MediaStream', FakeMediaStream);
  vi.stubGlobal('navigator', { mediaDevices: { getUserMedia: vi.fn(async () => newMic()) } });
  vi.spyOn(window.HTMLMediaElement.prototype, 'play').mockImplementation(() => Promise.resolve());
  window.AudioContext = function AudioContext() { return fakeContext(); };
});

afterEach(() => {
  resetVoiceChatManager();
  vi.useRealTimers();
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
  delete window.AudioContext;
  getGameState().username = null;
  document.querySelectorAll('audio').forEach((el) => el.remove());
});

function setup() {
  const server = createFakeSfuServer();
  const sm = fakeSignalSocket(server);
  resetVoiceChatManager();
  const vm = getVoiceChatManager();
  server.transport = vm.sfu;
  registerVoiceHandlers(sm, {});
  vm.sfu.enterRoom(); // the tournament lobby screen
  return { vm, sm, server };
}

describe('step 14: every pull mixed in ONE AudioContext', () => {
  it('a GainNode + AnalyserNode per pull into the one destination; one muted element for all; no element per person', async () => {
    const { vm, sm, server } = setup();
    sm.fire(SERVER_EVENTS.SFU_ROSTER, server.roster([A, B]));
    await startVoice(vm, sm);
    await settle();
    expect(contexts).toHaveLength(1);
    const ctx = contexts[0];
    expect(ctx.gains).toHaveLength(2);
    expect(ctx.gains.every((g) => g.connected.includes(ctx.destination))).toBe(true);
    expect(ctx.analysers).toHaveLength(2);
    const audios = [...document.querySelectorAll('audio')];
    expect(audios).toHaveLength(1);
    expect(audios[0].id).toBe('voice-sfu-sink');
    expect(audios[0].muted).toBe(true);
    expect(audios[0].srcObject.getAudioTracks()).toHaveLength(2);
    // the peer-facing API: by username
    expect(vm.getPeers()).toEqual([
      { socketId: sfuPeerId('alice'), username: 'alice' },
      { socketId: sfuPeerId('bob'), username: 'bob' },
    ]);
    expect(vm.peerUsername('sfu:bob')).toBe('bob');
    expect(vm.isUnavailable('sfu:bob')).toBe(false);
    vm.shutdown();
  });

  it('per-person volume 0-200% on the GainNode (an element capped at 100%), my mute of a person to 0', async () => {
    const { vm, sm, server } = setup();
    sm.fire(SERVER_EVENTS.SFU_ROSTER, server.roster([A]));
    await startVoice(vm, sm);
    await settle();
    const gain = contexts[0].gains[0];
    expect(gain.gain.value).toBe(1);
    vm.setPeerVolume('sfu:alice', 1.8);
    expect(gain.gain.value).toBeCloseTo(1.8);
    expect(vm.getPeerVolume('sfu:alice')).toBeCloseTo(1.8);
    vm.setPeerVolume('sfu:alice', 5);
    expect(gain.gain.value).toBe(2);
    vm.setPeerVolume('sfu:alice', 0);
    expect(gain.gain.value).toBe(0);
    vm.setPeerVolume('sfu:alice', 1);
    vm.mutePeer('sfu:alice');
    expect(gain.gain.value).toBe(0);
    expect(vm.isPeerMuted('sfu:alice')).toBe(true);
    vm.unmutePeer('sfu:alice');
    expect(gain.gain.value).toBe(1);
    vm.shutdown();
  });

  it('same room turns a pull\'s GainNode to 0 by username; ungrouped it is my volume again, a manual mute stays', async () => {
    const { vm, sm, server } = setup();
    sm.fire(SERVER_EVENTS.SFU_ROSTER, server.roster([A, B]));
    await startVoice(vm, sm);
    await settle();
    const [ga, gb] = contexts[0].gains;
    vm.setPeerVolume('sfu:alice', 1.5);
    vm.mutePeer('sfu:bob');
    vm.setSameRoom(new Set(['alice', 'bob']));
    expect(vm.isPeerSameRoom('sfu:alice')).toBe(true);
    expect([ga.gain.value, gb.gain.value]).toEqual([0, 0]);
    vm.setSameRoom(new Set());
    expect(ga.gain.value).toBeCloseTo(1.5);
    expect(gb.gain.value).toBe(0);
    expect(vm.isPeerMuted('sfu:alice')).toBe(false);
    vm.shutdown();
  });

  it('the speaking indicator and the noise gate per pull; a member leaving stops its ring and its nodes', async () => {
    const { vm, sm, server } = setup();
    sm.fire(SERVER_EVENTS.SFU_ROSTER, server.roster([A]));
    await startVoice(vm, sm);
    const seen = [];
    vm.onSpeakingChange((id, on) => seen.push([id, on]));
    await settle();
    const ctx = contexts[0];
    const track = ctx.sources.find((s) => s.stream.tracks[0]?.id?.startsWith('remote')).stream.tracks[0];
    ctx.level.set(track, 0.2);
    await settle(200);
    expect(seen).toContainEqual(['sfu:alice', true]);
    expect(vm.isSpeaking('sfu:alice')).toBe(true);
    ctx.level.set(track, 0);
    await settle(600);
    expect(seen).toContainEqual(['sfu:alice', false]);
    // the gate closed: silence between words
    expect(ctx.gains[0].gain.value).toBe(0);
    ctx.level.set(track, 0.2);
    await settle(200);
    expect(ctx.gains[0].gain.value).toBe(1);
    sm.fire(SERVER_EVENTS.SFU_MEMBER, server.member('left', A, { rev: 2 }));
    await settle();
    expect(seen.at(-1)).toEqual(['sfu:alice', false]);
    expect(ctx.gains[0].disconnect).toHaveBeenCalled();
    expect(document.getElementById('voice-sfu-sink').srcObject.getAudioTracks()).toHaveLength(0);
    expect(vm.getPeers()).toEqual([]);
    vm.shutdown();
  });

  it('a suspended AudioContext waits for a gesture ("Click anywhere to hear voice chat.")', async () => {
    const { vm, sm, server } = setup();
    window.AudioContext = function AudioContext() {
      const c = fakeContext();
      c.state = 'suspended';
      c.resume = vi.fn(async () => {});
      return c;
    };
    const blocked = vi.fn();
    vm.onAutoplayBlocked(blocked);
    sm.fire(SERVER_EVENTS.SFU_ROSTER, server.roster([A]));
    await startVoice(vm, sm);
    await settle(1100);
    expect(blocked).toHaveBeenCalled();
    contexts[0].resume.mockImplementation(async () => { contexts[0].state = 'running'; });
    document.dispatchEvent(new Event('pointerdown'));
    await settle();
    expect(contexts[0].state).toBe('running');
    vm.shutdown();
  });
});

describe('step 4 through the manager: the first unmute publishes, mute is track.enabled', () => {
  it('muted at the start: no push; unmute: getUserMedia once and sfuPush; mute / unmute only flip enabled', async () => {
    const { vm, sm, server } = setup();
    sm.fire(SERVER_EVENTS.SFU_ROSTER, server.roster([A]));
    await startVoice(vm, sm);
    await settle();
    expect(server.sent('sfuPush')).toHaveLength(0);
    expect(navigator.mediaDevices.getUserMedia).not.toHaveBeenCalled();
    await vm.toggleSelfMute();
    await settle();
    expect(navigator.mediaDevices.getUserMedia).toHaveBeenCalledTimes(1);
    expect(server.sent('sfuPush')).toHaveLength(1);
    const tx = vm.sfu.session.pc.transceivers.find((x) => x.direction === 'sendonly');
    expect(tx.sender.track).toBe(micTracks[0]);
    expect(micTracks[0].enabled).toBe(true);
    await vm.toggleSelfMute();
    expect(micTracks[0].enabled).toBe(false);
    await vm.toggleSelfMute();
    await settle();
    expect(micTracks[0].enabled).toBe(true);
    expect(server.sent('sfuPush')).toHaveLength(1);
    expect(server.sent('sfuSession')).toHaveLength(1);
    vm.shutdown();
  });

  it('shutdown sends sfuLeave, closes the PeerConnection and removes the mixer', async () => {
    const { vm, sm, server } = setup();
    sm.fire(SERVER_EVENTS.SFU_ROSTER, server.roster([A]));
    await startVoice(vm, sm);
    await settle();
    const pc = vm.sfu.session.pc;
    vm.shutdown();
    expect(server.sent('sfuLeave')).toHaveLength(1);
    expect(pc.connectionState).toBe('closed');
    expect(document.getElementById('voice-sfu-sink')).toBe(null);
  });
});

describe('the mesh is unchanged', () => {
  it('flag off (no sfuRoster): a tournament room\'s voicePeerList makes mesh calls and no sfu* request is ever sent', async () => {
    const { vm, sm } = setup();
    await startVoice(vm, sm);
    sm.fire(SERVER_EVENTS.VOICE_PEER_LIST, { peers: [{ socketId: 'peer-b', username: 'bob' }] });
    await settle();
    expect(vm.sfu.mode).toBe('mesh');
    const offers = sm.emit.mock.calls.filter((c) => c[0] === CLIENT_EVENTS.VOICE_OFFER);
    expect(offers.map((c) => c[1].targetSocketId)).toEqual(['peer-b']);
    expect(sfuEmits(sm)).toEqual([]);
    expect(vm.getPeers()).toEqual([{ socketId: 'peer-b', username: 'bob' }]);
    sm.fire(SERVER_EVENTS.TOURNAMENT_VOICE_STATUS, { admitted: false, cap: 8 });
    await settle(30000);
    expect(sfuEmits(sm)).toEqual([]);
    vm.shutdown();
    expect(sfuEmits(sm)).toEqual([]);
  });

  it('a mesh room while an SFU session is held (a deploy onto a flag-off process): pc.close first, no sfuLeave, then the mesh', async () => {
    const { vm, sm, server } = setup();
    sm.fire(SERVER_EVENTS.SFU_ROSTER, server.roster([A]));
    await startVoice(vm, sm);
    await settle();
    const pc = vm.sfu.session.pc;
    vm.sfu.enterRoom();
    sm.fire(SERVER_EVENTS.VOICE_PEER_LIST, { peers: [{ socketId: 'peer-b', username: 'bob' }] });
    await settle();
    expect(pc.connectionState).toBe('closed');
    expect(server.sent('sfuLeave')).toHaveLength(0);
    expect(vm.getPeers()).toEqual([{ socketId: 'peer-b', username: 'bob' }]);
    expect(document.getElementById('voice-sfu-sink').srcObject.getAudioTracks()).toHaveLength(0);
    vm.shutdown();
    expect(server.sent('sfuLeave')).toHaveLength(0);
  });

  it('sfuReply / sfuRoster / sfuMember reach the transport through the voice handlers', async () => {
    const { vm, sm, server } = setup();
    const spy = vi.spyOn(vm.sfu, 'onReply');
    sm.fire(SERVER_EVENTS.SFU_REPLY, { requestId: 'x', op: 'session', ok: true });
    expect(spy).toHaveBeenCalled();
    sm.fire(SERVER_EVENTS.SFU_ROSTER, server.roster([A]));
    expect(vm.sfu.hasCompany()).toBe(true);
    sm.fire(SERVER_EVENTS.SFU_MEMBER, server.member('left', A, { rev: 2 }));
    expect(vm.sfu.hasCompany()).toBe(false);
  });
});

describe('the signaling socket drops (review of #434)', () => {
  it('the SocketManager\'s disconnect fails the SFU requests still open, so the next socket resumes at once', async () => {
    const { vm, sm, server } = setup();
    const listeners = new Set();
    sm.onStateChange = (cb) => { listeners.add(cb); return () => listeners.delete(cb); };
    vm.setSignalSocket(sm);
    sm.fire(SERVER_EVENTS.SFU_ROSTER, server.roster([A]));
    await startVoice(vm, sm);
    await settle();
    const sid = vm.sfu.session.sessionId;
    server.autoReply = false;
    sm.fire(SERVER_EVENTS.SFU_MEMBER, server.member('joined', B, { rev: 2 }));
    await settle();
    expect(server.held.map((h) => h.event)).toEqual(['sfuPull']);
    sm.isConnected = false;
    expect(vm.sfu._req.openCount).toBe(1);
    for (const cb of listeners) cb('disconnect', { reason: 'transport close' });
    expect(vm.sfu._req.openCount).toBe(0);
    await settle(300);
    sm.id = 'sock-2';
    sm.isConnected = true;
    server.autoReply = true;
    sm.fire(SERVER_EVENTS.SFU_ROSTER, server.roster([A, B], { rev: 3, self: { sessionId: sid, trackName: null, state: 'reconnecting' } }));
    await settle();
    expect(server.sent('sfuResume')).toHaveLength(1);
    // a later socket manager replaces the subscription
    vm.setSignalSocket(null);
    expect(listeners.size).toBe(0);
    vm.shutdown();
  });
});

describe('review of the rollout (2026-11-30)', () => {
  it('the first pull\'s member leaves and comes back: out of the mixer and the sink, then back in on its new track', async () => {
    const { vm, sm, server } = setup();
    sm.fire(SERVER_EVENTS.SFU_ROSTER, server.roster([A, B]));
    await startVoice(vm, sm);
    await settle();
    const s = vm.sfu.session;
    const sink = () => document.getElementById('voice-sfu-sink').srcObject.getAudioTracks();
    const [aliceTrack, bobTrack] = ['alice', 'bob'].map((u) => s.pulls.get(u).track);
    expect(sink()).toEqual([aliceTrack, bobTrack]);
    sm.fire(SERVER_EVENTS.SFU_MEMBER, server.member('left', A, { rev: 2 }));
    await settle();
    expect(sink()).toEqual([bobTrack]);
    expect(contexts[0].gains[0].disconnect).toHaveBeenCalled();
    sm.fire(SERVER_EVENTS.SFU_MEMBER, server.member('joined', { ...A, sessionId: 'sa2' }, { rev: 3 }));
    await settle();
    const again = s.pulls.get('alice').track;
    expect(again).not.toBe(aliceTrack);
    expect(sink()).toEqual([bobTrack, again]);
    expect(contexts[0].gains.at(-1).connected).toContain(contexts[0].destination);
    expect(vm.sfu.session).toBe(s);
    vm.shutdown();
  });

  async function meshLobby() {
    const env = setup();
    await startVoice(env.vm, env.sm);
    env.sm.fire(SERVER_EVENTS.VOICE_PEER_LIST, { peers: [{ socketId: 'peer-a', username: 'alice' }, { socketId: 'peer-b', username: 'bob' }] });
    await settle();
    const pcs = [...env.vm.peers.values()].map((p) => p.connection);
    expect(pcs).toHaveLength(2);
    return { ...env, pcs };
  }

  it('a deploy turns the flag on: the lobby\'s sfuRoster closes the mesh calls (nobody heard twice); mute and volume carry', async () => {
    const { vm, sm, server, pcs } = await meshLobby();
    vm.mutePeer('peer-a');
    vm.setPeerVolume('peer-b', 0.4);
    sm.id = 'sock-2';
    vm.sfu.enterRoom();
    sm.fire(SERVER_EVENTS.SFU_ROSTER, server.roster([A, B]));
    await settle();
    expect(pcs.map((p) => p.connectionState)).toEqual(['closed', 'closed']);
    expect(vm.peers.size).toBe(0);
    expect(vm.getPeers().map((p) => p.socketId)).toEqual(['sfu:alice', 'sfu:bob']);
    expect(vm.isPeerMuted('sfu:alice')).toBe(true);
    expect(vm.getPeerVolume('sfu:bob')).toBeCloseTo(0.4);
    expect([...vm.sfu.session.pulls.keys()]).toEqual(['alice', 'bob']);
    // ... and nothing of them comes back
    await settle(60000);
    expect(sm.emit.mock.calls.filter((c) => c[0] === CLIENT_EVENTS.VOICE_OFFER)).toHaveLength(2);
    vm.shutdown();
  });

  it('a mesh call still being looked up when the roster comes is not made', async () => {
    const { vm, sm, server, pcs } = await meshLobby();
    // alice on a new socket: her old call (up) is sampled for a while first
    pcs.forEach((p) => { p.setState('connected'); p.bytes[0] = 100; });
    sm.fire(SERVER_EVENTS.VOICE_PEER_LIST, { peers: [{ socketId: 'peer-a2', username: 'alice' }] });
    await settle();
    vm.sfu.enterRoom();
    sm.fire(SERVER_EVENTS.SFU_ROSTER, server.roster([A, B]));
    await settle(10000);
    expect(pcs.map((p) => p.connectionState)).toEqual(['closed', 'closed']);
    expect(vm.peers.size).toBe(0);
    expect(sm.emit.mock.calls.filter((c) => c[0] === CLIENT_EVENTS.VOICE_OFFER).map((c) => c[1].targetSocketId)).toEqual(['peer-a', 'peer-b']);
    vm.shutdown();
  });

  it('waiting in the SFU room\'s line closes them too (that room has no mesh)', async () => {
    const { vm, sm, server, pcs } = await meshLobby();
    vm.sfu.enterRoom();
    sm.fire(SERVER_EVENTS.SFU_ROSTER, server.roster([], { status: 'waiting', cap: 2 }));
    await settle();
    expect(pcs.map((p) => p.connectionState)).toEqual(['closed', 'closed']);
    expect(vm.peers.size).toBe(0);
    vm.shutdown();
  });

  it('a re-offer owed to a closed call, and the socket each player was last on, go with the calls', async () => {
    const { vm, sm, server } = await meshLobby();
    vm._reofferPending.add('peer-a'); // the fallback: re-offered once alice answers
    expect([...vm._latestId.keys()]).toEqual(['alice', 'bob']);
    vm.sfu.enterRoom();
    sm.fire(SERVER_EVENTS.SFU_ROSTER, server.roster([A, B]));
    expect([...vm._reofferPending]).toEqual([]);
    expect([...vm._latestId]).toEqual([]);
    vm.shutdown();
  });

  it('buffered mesh peers and offers (voice not started yet) are dropped too', async () => {
    const { vm, sm, server } = setup();
    sm.fire(SERVER_EVENTS.VOICE_PEER_LIST, { peers: [{ socketId: 'peer-a', username: 'alice' }] });
    sm.fire(SERVER_EVENTS.VOICE_OFFER, { fromSocketId: 'peer-b', offer: { type: 'offer', sdp: 'v=0' }, username: 'bob' });
    sm.fire(SERVER_EVENTS.VOICE_ICE_CANDIDATE, { fromSocketId: 'peer-b', candidate: { candidate: 'c' } });
    expect(vm._pendingCandidates.size).toBe(1);
    vm.sfu.enterRoom();
    sm.fire(SERVER_EVENTS.SFU_ROSTER, server.roster([A, B]));
    expect(vm._pendingCandidates.size).toBe(0);
    await startVoice(vm, sm);
    await settle();
    expect(vm.peers.size).toBe(0);
    vm.shutdown();
  });

  it('a game table\'s mesh calls are never closed by a roster (the score screen, or the room telling me "out")', async () => {
    const { vm, sm, server, pcs } = await meshLobby();
    await vm.toggleSelfMute(); // the microphone is open at the table
    await settle();
    vm.sfu.exitRoom();
    sm.emit.mockClear();
    sm.fire(SERVER_EVENTS.SFU_ROSTER, server.roster([A, B]));
    await settle(3000);
    expect(pcs.map((p) => p.connectionState)).not.toContain('closed');
    expect(vm.peers.size).toBe(2);
    expect(sfuEmits(sm)).toEqual([]);
    // the lobby screen, seated meanwhile: "out" is no room to close calls for
    vm.sfu.enterRoom();
    sm.fire(SERVER_EVENTS.SFU_ROSTER, server.roster([], { status: 'out' }));
    expect(vm.peers.size).toBe(2);
    vm.shutdown();
  });

  it('a refused replaceTrack on the published sender: the microphone switch rolls back, as for a mesh call', async () => {
    const { vm, sm, server } = setup();
    sm.fire(SERVER_EVENTS.SFU_ROSTER, server.roster([A]));
    await startVoice(vm, sm);
    await vm.toggleSelfMute();
    await settle();
    const { sender } = vm.sfu.session.published;
    const old = vm.localStream;
    sender.failReplace = true;
    await expect(vm.switchAudioDevice('usb-1')).rejects.toThrow('replaceTrack refused');
    expect(vm.localStream).toBe(old);
    expect(micTracks).toHaveLength(2);
    expect(micTracks[0].stop).not.toHaveBeenCalled();
    expect(micTracks[1].stop).toHaveBeenCalled();
    expect(sender.track).toBe(micTracks[0]);
    // the next pick works
    sender.failReplace = false;
    await vm.switchAudioDevice('usb-1');
    expect(sender.track).toBe(micTracks[2]);
    expect(micTracks[0].stop).toHaveBeenCalled();
    vm.shutdown();
  });
});

describe('a tournament table\'s SFU room', () => {
  const G1 = { gameId: 'g1' };
  const offers = (sm) => sm.emit.mock.calls.filter((c) => c[0] === CLIENT_EVENTS.VOICE_OFFER).map((c) => c[1].targetSocketId);

  function atTable() {
    const env = setup();
    env.vm.sfu.exitRoom();
    env.vm.sfu.bindTable({ getTableGameId: () => 'g1' });
    env.vm.sfu.enterRoom('table');
    return env;
  }

  it('the switch to the mesh: the pulls and rings end, the microphone goes on in the calls, a person\'s mute and volume move to their call, and back', async () => {
    const { vm, sm, server } = atTable();
    sm.fire(SERVER_EVENTS.SFU_ROSTER, server.roster([A, B], G1));
    await startVoice(vm, sm);
    await vm.toggleSelfMute();
    await settle();
    const { pc } = vm.sfu.session;
    const rings = [];
    vm.onSpeakingChange((id, on) => rings.push([id, on]));
    contexts[0].level.set(vm.sfu.session.pulls.get('bob').track, 0.2);
    await settle(200);
    expect(rings).toEqual([['sfu:bob', true]]);
    vm.mutePeer('sfu:alice');
    vm.setPeerVolume('sfu:bob', 0.4);

    sm.fire(SERVER_EVENTS.SFU_ROSTER, server.roster([], { ...G1, status: 'out', rev: 2 }));
    expect(rings.at(-1)).toEqual(['sfu:bob', false]);
    sm.fire(SERVER_EVENTS.VOICE_PEER_LIST, { peers: [{ socketId: 'peer-a', username: 'alice' }] });
    // bob was told of me instead: his offer makes the call
    sm.fire(SERVER_EVENTS.VOICE_PEER_JOINED, { socketId: 'peer-b', username: 'bob' });
    sm.fire(SERVER_EVENTS.VOICE_OFFER, { fromSocketId: 'peer-b', offer: { type: 'offer', sdp: 'v=0' }, username: 'bob' });
    await settle();
    expect(pc.connectionState).toBe('closed');
    expect(vm.sfu.mode).toBe('mesh');
    expect(offers(sm)).toEqual(['peer-a']);
    expect(server.sent('sfuLeave')).toHaveLength(0);
    expect(vm.getPeers()).toEqual([{ socketId: 'peer-a', username: 'alice' }, { socketId: 'peer-b', username: 'bob' }]);
    expect(vm.isPeerMuted('peer-a')).toBe(true);
    expect(vm.getPeerVolume('peer-b')).toBeCloseTo(0.4);
    expect(navigator.mediaDevices.getUserMedia).toHaveBeenCalledTimes(1);
    expect(micTracks[0].stop).not.toHaveBeenCalled();
    for (const p of vm.peers.values()) expect(p.connection.getSenders()[0].track).toBe(micTracks[0]);
    expect(vm.isMuted()).toBe(false);

    // changed on the call; a deploy then restores the table as an SFU room
    vm.unmutePeer('peer-a');
    vm.setPeerVolume('peer-b', 1.5);
    const calls = [...vm.peers.values()].map((p) => p.connection);
    sm.fire(SERVER_EVENTS.SFU_ROSTER, server.roster([A, B], { ...G1, bootId: 'boot2' }));
    await settle();
    expect(calls.map((c) => c.connectionState)).toEqual(['closed', 'closed']);
    expect(vm.isPeerMuted('sfu:alice')).toBe(false);
    expect(vm.getPeerVolume('sfu:bob')).toBeCloseTo(1.5);
    vm.shutdown();
  });

  it('Same room at an SFU table: the pull of a person beside me plays at 0', async () => {
    const { vm, sm, server } = atTable();
    vm.setSameRoom(new Set(['alice']));
    sm.fire(SERVER_EVENTS.SFU_ROSTER, server.roster([A, B], G1));
    await startVoice(vm, sm);
    await settle();
    expect(vm.isPeerSameRoom('sfu:alice')).toBe(true);
    expect(contexts[0].gains.map((g) => g.gain.value)).toEqual([0, 1]);
    vm.shutdown();
  });
});

describe('a mesh call closed while its sender takes a new track (the promise never settles: pcLife.js)', () => {
  /** In a mesh room with bob's call, the microphone about to open. */
  async function meshCall() {
    const env = setup();
    await startVoice(env.vm, env.sm);
    env.sm.fire(SERVER_EVENTS.VOICE_PEER_LIST, { peers: [{ socketId: 's-bob', username: 'bob' }] });
    await settle();
    expect(env.vm.peers.has('s-bob')).toBe(true);
    return env;
  }

  it('the first unmute is not stuck: the lobby turned SFU meanwhile publishes the microphone, and mute / unmute go on', async () => {
    const { vm, server } = await meshCall();
    const hold = FakeSfuPC.hold('replaceTrack');
    let muted = null;
    vm.setMuted(false).then((m) => { muted = m; });
    await settle();
    expect(hold.taken).toBe(true);
    vm.sfu.onRoster(server.roster([A]));
    vm.closeMeshCalls();
    await settle();
    expect(muted).toBe(false);
    expect(vm.micRequestInFlight).toBe(false);
    expect(server.sent('sfuPush')).toHaveLength(1);
    expect(await vm.setTalk(false)).toBe(false);
    expect(await vm.setTalk(true)).toBe(true);
  });

  it('listen only: the microphone is let go though the call went', async () => {
    const { vm } = await meshCall();
    await vm.setMuted(false);
    await settle();
    const mic = micTracks.at(-1);
    const hold = FakeSfuPC.hold('replaceTrack');
    const p = vm.setTalk(false);
    await settle();
    expect(hold.taken).toBe(true);
    vm._closePeer('s-bob');
    expect(await p).toBe(false);
    expect(mic.stop).toHaveBeenCalled();
  });

  it('a microphone switch at a shutdown: the new microphone is let go, the switch settles', async () => {
    const { vm } = await meshCall();
    await vm.setMuted(false);
    await settle();
    const hold = FakeSfuPC.hold('replaceTrack');
    const p = vm.switchAudioDevice('usb');
    await settle();
    expect(hold.taken).toBe(true);
    const opened = micTracks.at(-1);
    vm.shutdown();
    await p;
    expect(opened.stop).toHaveBeenCalled();
  });
});
