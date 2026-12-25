/**
 * The session's mute choice across a tournament's voice rooms
 * (docs/claude/voice.md "Session mute" and "Tournament voice"), on the real
 * page and the real VoiceChatManager with the SFU rooms of a scripted
 * server: the tournament lobby, a table watched from it, the lobby again.
 * Voice stops and starts on the way; a mute or unmute by hand carries both
 * ways, watching changes nothing, and what is published follows it.
 */
import { describe, it, expect, beforeAll, beforeEach, afterAll, vi } from 'vitest';
import { loadPage, mainRoomPayload, tournamentPayload, spectatorState } from '../testing/fakePage.js';
import { createFakeSfuServer, FakeSfuPC } from '../testing/fakeSfu.js';
import { forgetSessionMute } from '../voice/voiceSessionMute.js';

vi.mock('../vendor.js', () => ({}));
vi.mock('../socket/createSocket.js', () => ({ createSocket: () => globalThis.__fakeSocket }));

class FakeMediaStream {
  constructor(tracks = []) { this.tracks = [...tracks]; }
  addTrack(t) { this.tracks.push(t); }
  removeTrack(t) { this.tracks = this.tracks.filter((x) => x !== t); }
  getAudioTracks() { return this.tracks; }
  getTracks() { return this.tracks; }
}

function fakeContext() {
  const node = () => ({ gain: { value: 1, setTargetAtTime() {} }, fftSize: 256, connect() {}, disconnect() {}, getFloatTimeDomainData(b) { b.fill(0); } });
  return {
    state: 'running', currentTime: 0, destination: {},
    createMediaStreamSource: node, createAnalyser: node, createGain: node,
    createMediaStreamDestination: () => ({ ...node(), stream: new FakeMediaStream([{ kind: 'audio', id: 'silent', enabled: true, stop() {} }]) }),
    resume: async () => {}, close: async () => {}, addEventListener() {}, removeEventListener() {},
  };
}

let page;
let socket;
let server;
let vm;
let mics;
const BOB = { username: 'bob', sessionId: 'sb', trackName: 'mic' };
const ANN = { username: 'ann', sessionId: 'sa', trackName: 'mic' };
const settle = () => new Promise((r) => setTimeout(r, 40));
const muteButton = () => document.getElementById('voice-mute-btn');
/** What the others hear of me: my published track is on (nothing published: not at all). */
const onAir = () => {
  const tx = vm.sfu.session?.pc.transceivers.find((x) => x.direction === 'sendonly' && x.sender.track);
  return !!tx && mics.includes(tx.sender.track) && tx.sender.track.enabled;
};

beforeAll(async () => {
  mics = [];
  vi.stubGlobal('RTCPeerConnection', FakeSfuPC);
  vi.stubGlobal('MediaStream', FakeMediaStream);
  vi.stubGlobal('navigator', Object.assign(Object.create(navigator), {
    mediaDevices: {
      enumerateDevices: async () => [],
      getUserMedia: vi.fn(async () => {
        const track = { kind: 'audio', id: `mic-${mics.length}`, enabled: true, stop: vi.fn(), getSettings: () => ({}) };
        mics.push(track);
        return new FakeMediaStream([track]);
      }),
    },
  }));
  vi.spyOn(window.HTMLMediaElement.prototype, 'play').mockImplementation(() => Promise.resolve());
  window.AudioContext = function AudioContext() { return fakeContext(); };

  page = await loadPage({ connected: false });
  socket = page.socket;
  const { getVoiceChatManager } = await import('../voice/VoiceChatManager.js');
  vm = getVoiceChatManager();
  // the page's own socket answers the voice requests
  server = createFakeSfuServer();
  const emit = socket.emit;
  socket.emit = (event, data) => {
    emit(event, data);
    if (event === 'getVoiceIceServers') {
      Promise.resolve().then(() => socket.fire('voiceIceServers', { iceServers: [{ urls: 'stun:stun.example.invalid:3478' }], turn: false, expiresInSec: null, requestId: data.requestId }));
    } else if (event.startsWith('sfu')) {
      const reply = server.answer(event, data);
      Promise.resolve().then(() => socket.fire('sfuReply', reply));
    }
    return socket;
  };
  socket.reconnect('sock-2');
  socket.fire('signInResponse', { success: true, username: 'me', sessionToken: 'tok-me', blockedUsers: [] });
  socket.fire('mainRoomJoined', mainRoomPayload());
});

afterAll(() => {
  vm.shutdown();
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
  delete window.AudioContext;
});

let rev = 0;
async function lobby() {
  socket.fire('tournamentJoined', tournamentPayload({ creator: 'me' }));
  socket.fire('sfuRoster', server.roster([BOB], { rev: ++rev }));
  await vi.waitFor(() => expect(vm.active).toBe(true));
  await settle();
  expect(page.session.screen).toBe('tournamentLobby');
}

async function watch() {
  socket.fire('sfuRoster', server.roster([], { status: 'out', rev: ++rev }));
  socket.fire('spectatorJoined', spectatorState({ gameId: 'g2' }));
  socket.fire('sfuRoster', server.roster([ANN], { gameId: 'g2', rev: ++rev }));
  socket.fire('voiceSettings', { gameId: 'g2', host: null, spectatorsCanTalk: true, role: 'spectator', canTalk: true, canChange: false });
  await vi.waitFor(() => expect(vm.active).toBe(true));
  await settle();
  expect(page.session.role).toBe('spectator');
  expect(vm.getPeers().map((p) => p.username)).toEqual(['ann']);
}

async function back() {
  socket.fire('sfuRoster', server.roster([], { gameId: 'g2', status: 'out', rev: ++rev }));
  socket.fire('leftGame');
  await lobby();
  expect(vm.getPeers().map((p) => p.username)).toEqual(['bob']);
}

async function press(label) {
  await vi.waitFor(() => expect(muteButton()?.getAttribute('aria-label')).toMatch(label));
  muteButton().click();
  await settle();
}

const says = (label) => vi.waitFor(() => expect(muteButton()?.getAttribute('aria-label')).toMatch(label));

describe('tournament lobby -> a watched table -> the lobby', () => {
  beforeEach(async () => {
    socket.fire('forceLogout');
    await settle();
    forgetSessionMute();
    mics.length = 0;
    socket.clearEmits();
    socket.reconnect(`sock-${++rev}`);
    socket.fire('signInResponse', { success: true, username: 'me', sessionToken: 'tok-me', blockedUsers: [] });
    socket.fire('mainRoomJoined', mainRoomPayload());
    await lobby();
  });

  it('never unmuted: muted at the table and back, with no microphone asked for and nothing published', async () => {
    await watch();
    await says(/Unmute/);
    expect(vm.isMuted()).toBe(true);
    await back();
    await says(/Unmute/);
    expect(vm.isMuted()).toBe(true);
    expect(mics).toHaveLength(0);
    expect(socket.emitted('sfuSession')).toHaveLength(3);
    expect(socket.emitted('sfuPush')).toHaveLength(0);
  });

  it('unmuted in the lobby: on the air to the table\'s room at once, and in the lobby again after', async () => {
    await press(/Unmute/);
    expect(onAir()).toBe(true);
    await watch();
    await says(/^Mute/);
    expect(vm.isMuted()).toBe(false);
    expect(onAir()).toBe(true);
    await back();
    await says(/^Mute/);
    expect(onAir()).toBe(true);
    // one publish for each of the three rooms, each to its own session
    const sessions = socket.emitted('sfuPush').map((d) => d.sessionId);
    expect(new Set(sessions).size).toBe(3);
  });

  it('muted by hand while watching: muted in the lobby too; unmuted while watching: unmuted there', async () => {
    await press(/Unmute/);
    await watch();
    await press(/^Mute/);
    expect(onAir()).toBe(false);
    await back();
    await says(/Unmute/);
    expect(vm.isMuted()).toBe(true);
    expect(onAir()).toBe(false);
    await watch();
    await says(/Unmute/);
    await press(/Unmute/);
    expect(onAir()).toBe(true);
    await back();
    await says(/^Mute/);
    expect(onAir()).toBe(true);
  });
});
