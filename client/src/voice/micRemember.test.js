/**
 * The remembered microphone and the silent-microphone notice in the
 * VoiceChatManager (owner 2026-11-29; docs/claude/voice.md "The microphone
 * this browser remembers"): what is saved when, what an unmute and a resumed
 * unmuted start open, the gear menu's tick, and the notice fed by the
 * speaking poll. A new VoiceChatManager stands for a page reload: nothing
 * but localStorage carries over.
 */
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest';
import { VoiceChatManager } from './VoiceChatManager.js';
import { CLIENT_EVENTS } from '../constants/events.js';
import { getGameState } from '../state/GameState.js';
import { forgetSessionMute, rememberSessionMute } from './voiceSessionMute.js';
import { MIC_CHOICE_KEY, loadMicChoice, saveMicChoice, forgetMicChoice } from './micChoice.js';
import { SILENT_AFTER_MS } from './micSilence.js';
import { safeLocalStorage } from '../utils/safeStorage.js';
import { clearAllSessionData } from '../utils/sessionPersistence.js';

const flush = async () => { for (let i = 0; i < 20; i++) await Promise.resolve(); };
const gone = () => Object.assign(new Error('no such device'), { name: 'OverconstrainedError' });
const refused = () => Object.assign(new Error('Permission denied'), { name: 'NotAllowedError' });

let inputs; // what enumerateDevices lists
let opened; // every track opened
let level; // what the self analyser reads
let contexts;
let gum;
let visibility;

function stream(deviceId, label) {
  const track = {
    kind: 'audio', id: `t${opened.length}`, label, enabled: true, muted: false, readyState: 'live',
    stop: vi.fn(function stop() { this.readyState = 'ended'; }),
    getSettings: () => ({ deviceId }),
  };
  opened.push(track);
  return { getAudioTracks: () => [track], getTracks: () => [track] };
}

/** A browser's getUserMedia over `inputs`: the default is its first entry. */
async function browserGum({ audio }) {
  const id = audio?.deviceId?.exact;
  const d = id ? inputs.find((i) => i.deviceId === id) : inputs[0];
  if (!d) throw gone();
  return stream(d.deviceId, d.label);
}
const asked = () => gum.mock.calls.map(([c]) => c.audio?.deviceId?.exact ?? c.audio);

const USB = { kind: 'audioinput', deviceId: 'usb-1', label: 'USB Mic' };
const BUILT_IN = { kind: 'audioinput', deviceId: 'built-in', label: 'Built-in' };
const DEFAULT = { kind: 'audioinput', deviceId: 'default', label: 'Default - Built-in' };

beforeEach(() => {
  vi.useFakeTimers();
  forgetSessionMute();
  forgetMicChoice();
  inputs = [DEFAULT, BUILT_IN, USB];
  opened = [];
  level = 0;
  contexts = [];
  visibility = 'visible';
  getGameState().username = 'alice';
  gum = vi.fn(browserGum);
  vi.stubGlobal('navigator', {
    mediaDevices: { getUserMedia: gum, enumerateDevices: vi.fn(async () => inputs) },
    permissions: { query: async () => ({ state: 'granted' }) },
  });
  vi.spyOn(document, 'visibilityState', 'get').mockImplementation(() => visibility);
  vi.spyOn(window.HTMLMediaElement.prototype, 'play').mockImplementation(() => Promise.resolve());
  const node = () => ({ connect() {}, disconnect() {} });
  window.AudioContext = function AudioContext() {
    const ctx = {
      state: 'running',
      createMediaStreamSource: node,
      createAnalyser: () => ({ ...node(), fftSize: 0, getFloatTimeDomainData(b) { b.fill(level); } }),
      createMediaStreamDestination: () => {
        const track = { kind: 'audio', id: 'silent', enabled: true, stop: vi.fn() };
        return { ...node(), stream: { getAudioTracks: () => [track], getTracks: () => [track] } };
      },
      close: async () => {},
    };
    contexts.push(ctx);
    return ctx;
  };
});

afterEach(() => {
  forgetMicChoice();
  vi.useRealTimers();
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
  delete window.AudioContext;
  getGameState().username = null;
});

const managers = [];
afterEach(() => { for (const vm of managers.splice(0)) vm.shutdown(); });

/** A page: a manager whose voice started (muted unless the tab was unmuted before). */
async function page() {
  const vm = new VoiceChatManager();
  managers.push(vm);
  await start(vm);
  return vm;
}
async function start(vm) {
  const sent = [];
  const sm = { id: 'sock-a', emit: (event, data) => sent.push({ event, data }) };
  const p = vm.initialize(sm);
  await flush();
  const req = sent.filter((s) => s.event === CLIENT_EVENTS.GET_VOICE_ICE_SERVERS).at(-1);
  if (req) vm.onIceServers({ iceServers: [{ urls: ['stun:stun.example.invalid:3478'] }], turn: true, expiresInSec: 3600, requestId: req.data.requestId });
  await flush();
  await p;
}
const stored = () => loadMicChoice()?.deviceId ?? null;

describe('what is remembered', () => {
  it('a pick that took effect: id and label; the reloaded page opens it', async () => {
    const vm = await page();
    await vm.setMuted(false);
    expect(asked()).toEqual([true]);
    await vm.switchAudioDevice('usb-1');
    expect(loadMicChoice()).toEqual({ deviceId: 'usb-1', label: 'USB Mic' });
    expect(vm.getActiveDeviceId()).toBe('usb-1');
    vm.shutdown();

    const vm2 = await page();
    await vm2.setMuted(false);
    expect(asked()).toEqual([true, 'usb-1', 'usb-1']);
    expect(vm2.getActiveDeviceId()).toBe('usb-1');
  });

  it('the resumed unmuted start opens it too', async () => {
    saveMicChoice({ deviceId: 'usb-1', label: 'USB Mic' });
    rememberSessionMute(false);
    const vm = await page();
    expect(vm.isMuted()).toBe(false);
    expect(asked()).toEqual(['usb-1']);
  });

  it('a pick before any microphone is held, with the label the browser gives (never the made-up one)', async () => {
    const vm = await page();
    await vm.switchAudioDevice('usb-1');
    expect(gum).not.toHaveBeenCalled();
    expect(loadMicChoice()).toEqual({ deviceId: 'usb-1', label: 'USB Mic' });
    inputs = [{ kind: 'audioinput', deviceId: 'x-1', label: '' }];
    await vm.switchAudioDevice('x-1');
    expect(loadMicChoice()).toEqual({ deviceId: 'x-1', label: '' });
  });

  it('a pick the browser refused, or a call that would not take it, is not remembered', async () => {
    const vm = await page();
    await vm.setMuted(false);
    gum.mockImplementationOnce(async () => { throw refused(); });
    await expect(vm.switchAudioDevice('usb-1')).rejects.toThrow('Permission denied');
    expect(stored()).toBeNull();
    vm.peers.set('b', { connection: { signalingState: 'stable' }, sender: { replaceTrack: async () => { throw new Error('no'); } } });
    await expect(vm.switchAudioDevice('usb-1')).rejects.toThrow('no');
    vm.peers.clear();
    expect(stored()).toBeNull();
    expect(vm.getActiveDeviceId()).toBe('default');
  });

  it('picking the browser\'s default entry clears it, with and without an open microphone', async () => {
    saveMicChoice({ deviceId: 'usb-1', label: 'USB Mic' });
    const vm = await page();
    await vm.setMuted(false);
    await vm.switchAudioDevice('default');
    expect(safeLocalStorage().getItem(MIC_CHOICE_KEY)).toBeNull();
    vm.shutdown();
    saveMicChoice({ deviceId: 'usb-1', label: 'USB Mic' });
    const vm2 = await page();
    await vm2.switchAudioDevice('default');
    expect(stored()).toBeNull();
    gum.mockClear();
    await vm2.setMuted(false);
    expect(asked()).toEqual([true]);
  });

  it('a sign-out keeps it', async () => {
    const vm = await page();
    await vm.switchAudioDevice('usb-1');
    clearAllSessionData();
    expect(stored()).toBe('usb-1');
  });

  it('storage blocked: a pick still carries from room to room in this page', async () => {
    const saved = Object.getOwnPropertyDescriptor(globalThis, 'localStorage');
    Object.defineProperty(globalThis, 'localStorage', { configurable: true, get() { throw new DOMException('blocked', 'SecurityError'); } });
    try {
      const vm = await page();
      await vm.setMuted(false);
      await vm.switchAudioDevice('usb-1');
      vm.shutdown();
      await start(vm);
      await vm.setMuted(false);
      expect(asked().at(-1)).toBe('usb-1');
    } finally {
      forgetMicChoice();
      if (saved) Object.defineProperty(globalThis, 'localStorage', saved);
      else delete globalThis.localStorage;
    }
  });

  it('a garbage stored value opens the default', async () => {
    safeLocalStorage().setItem(MIC_CHOICE_KEY, '{"id":["usb-1"]');
    const vm = await page();
    await vm.setMuted(false);
    expect(asked()).toEqual([true]);
  });

  it('voice stopping while the picked microphone opens: released, and the pick is for the next unmute', async () => {
    const vm = await page();
    await vm.setMuted(false);
    let open;
    gum.mockImplementationOnce(() => new Promise((r) => { open = r; }));
    const run = vm.switchAudioDevice('usb-1');
    await flush();
    vm.shutdown();
    open(stream('usb-1', 'USB Mic'));
    await run;
    expect(opened.at(-1).stop).toHaveBeenCalled();
    expect(vm.localStream).toBeNull();
    expect(stored()).toBe('usb-1');
  });

  it('a mute while the calls take the new track holds on it; two quick picks end on the second', async () => {
    const vm = await page();
    await vm.setMuted(false);
    vm.peers.set('b', { connection: { signalingState: 'stable' }, sender: { replaceTrack: async () => { vm.setMuted(true); } } });
    await vm.switchAudioDevice('usb-1');
    vm.peers.clear();
    expect(opened.at(-1).enabled).toBe(false);
    const a = vm.switchAudioDevice('built-in');
    const b = vm.switchAudioDevice('usb-1');
    await Promise.all([a, b]);
    expect(vm.getActiveDeviceId()).toBe('usb-1');
    expect(stored()).toBe('usb-1');
    expect(opened.filter((t) => t.readyState === 'live')).toHaveLength(1);
  });
});

describe('the remembered microphone is missing', () => {
  it('the same label under another id opens, and the new id is remembered', async () => {
    saveMicChoice({ deviceId: 'usb-old', label: 'USB Mic' });
    const vm = await page();
    await vm.setMuted(false);
    expect(asked()).toEqual(['usb-old', 'usb-1']);
    expect(loadMicChoice()).toEqual({ deviceId: 'usb-1', label: 'USB Mic' });
    expect(vm.micDenied).toBe(false);
  });

  it.each(['OverconstrainedError', 'NotFoundError'])('%s with no such label: the default for this session, the pick kept for when it is back', async (name) => {
    saveMicChoice({ deviceId: 'headset', label: 'Headset' });
    gum.mockImplementationOnce(async () => { throw Object.assign(new Error('x'), { name }); });
    const vm = await page();
    await vm.setMuted(false);
    expect(asked()).toEqual(['headset', true]);
    expect(vm.getActiveDeviceId(inputs)).toBe('default'); // the tick: what is open
    expect(loadMicChoice()).toEqual({ deviceId: 'headset', label: 'Headset' });
    vm.shutdown();
    // plugged in again: the next room opens it, in the same page
    inputs = [...inputs, { kind: 'audioinput', deviceId: 'headset', label: 'Headset' }];
    await start(vm);
    await vm.setMuted(false);
    expect(asked().at(-1)).toBe('headset');
  });

  it('an empty label matches nothing', async () => {
    inputs = [{ kind: 'audioinput', deviceId: 'a', label: '' }, { kind: 'audioinput', deviceId: 'b', label: '' }];
    saveMicChoice({ deviceId: 'gone', label: '' });
    const vm = await page();
    await vm.setMuted(false);
    expect(asked()).toEqual(['gone', true]);
    expect(stored()).toBe('gone');
  });

  it('a browser that names no input before the grant: looked for again after it (Safari)', async () => {
    saveMicChoice({ deviceId: 'usb-old', label: 'USB Mic' });
    const named = inputs;
    inputs = named.map((d) => ({ ...d, label: '' }));
    gum.mockImplementation(async (c) => {
      const s = await browserGum(c);
      inputs = named; // granted: named from now on
      return s;
    });
    const vm = await page();
    await vm.setMuted(false);
    expect(asked()).toEqual(['usb-old', true, 'usb-1']);
    expect(vm.getActiveDeviceId()).toBe('usb-1');
    expect(stored()).toBe('usb-1');
    expect(opened.filter((t) => t.readyState === 'live')).toHaveLength(1);
  });

  it('there the default already is that microphone: opened once; a refused second one keeps the default', async () => {
    saveMicChoice({ deviceId: 'usb-old', label: 'USB Mic' });
    const named = [USB, BUILT_IN];
    inputs = named.map((d) => ({ ...d, label: '' }));
    gum.mockImplementation(async (c) => { const s = await browserGum(c); inputs = named; return s; });
    const vm = await page();
    await vm.setMuted(false);
    expect(asked()).toEqual(['usb-old', true]);
    expect(stored()).toBe('usb-1');
    vm.shutdown();

    saveMicChoice({ deviceId: 'usb-old', label: 'USB Mic' });
    inputs = [BUILT_IN, USB].map((d) => ({ ...d, label: '' }));
    gum.mockReset();
    gum.mockImplementation(async (c) => {
      if (c.audio?.deviceId?.exact === 'usb-1') throw refused();
      const s = await browserGum(c);
      inputs = [BUILT_IN, USB];
      return s;
    });
    const vm2 = await page();
    expect(await vm2.setMuted(false)).toBe(false);
    expect(vm2.getActiveDeviceId()).toBe('built-in');
    expect(stored()).toBe('usb-old');
  });

  it('a refusal is never asked twice: for the stored id, and for its match', async () => {
    saveMicChoice({ deviceId: 'usb-1', label: 'USB Mic' });
    gum.mockImplementation(async () => { throw refused(); });
    const vm = await page();
    expect(await vm.setMuted(false)).toBe(true);
    expect(gum).toHaveBeenCalledTimes(1);
    expect(vm.micDenied).toBe(true);
    expect(stored()).toBe('usb-1');
    vm.shutdown();
    saveMicChoice({ deviceId: 'usb-old', label: 'USB Mic' });
    gum.mockReset();
    gum.mockImplementation(async (c) => { throw c.audio.deviceId?.exact === 'usb-old' ? gone() : refused(); });
    const vm2 = await page();
    expect(await vm2.setMuted(false)).toBe(true);
    expect(asked()).toEqual(['usb-old', 'usb-1']);
  });

  it('no enumerateDevices at all: the default', async () => {
    delete navigator.mediaDevices.enumerateDevices;
    saveMicChoice({ deviceId: 'usb-old', label: 'USB Mic' });
    const vm = await page();
    expect(await vm.setMuted(false)).toBe(false);
    expect(asked()).toEqual(['usb-old', true]);
  });
});

describe('the remembered microphone is there but does not start', () => {
  it.each(['NotReadableError', 'AbortError'])('%s: the default for this session, the pick kept', async (name) => {
    saveMicChoice({ deviceId: 'usb-1', label: 'USB Mic' });
    gum.mockImplementationOnce(async () => { throw Object.assign(new Error('x'), { name }); });
    const vm = await page();
    expect(await vm.setMuted(false)).toBe(false);
    expect(asked()).toEqual(['usb-1', true]);
    expect(vm.micDenied).toBe(false);
    expect(loadMicChoice()).toEqual({ deviceId: 'usb-1', label: 'USB Mic' });
  });

  it('the same for its label match, and for the resumed unmuted start', async () => {
    saveMicChoice({ deviceId: 'usb-old', label: 'USB Mic' });
    rememberSessionMute(false);
    gum.mockImplementation(async (c) => {
      if (c.audio?.deviceId?.exact === 'usb-1') throw Object.assign(new Error('x'), { name: 'NotReadableError' });
      return browserGum(c);
    });
    const vm = await page();
    expect(vm.isMuted()).toBe(false);
    expect(asked()).toEqual(['usb-old', 'usb-1', true]);
    expect(stored()).toBe('usb-old');
  });

  it.each(['NotAllowedError', 'SecurityError'])('%s is a refusal: nothing else is asked', async (name) => {
    saveMicChoice({ deviceId: 'usb-1', label: 'USB Mic' });
    gum.mockImplementation(async () => { throw Object.assign(new Error('x'), { name }); });
    const vm = await page();
    expect(await vm.setMuted(false)).toBe(true);
    expect(gum).toHaveBeenCalledTimes(1);
    expect(vm.micDenied).toBe(true);
  });
});

describe('the ticked microphone clicked', () => {
  it('after a fallback it is remembered, opened no second time; the default entry forgets the one that is away', async () => {
    saveMicChoice({ deviceId: 'headset', label: 'Headset' });
    inputs = [BUILT_IN, USB]; // no default entry (Safari, Firefox)
    const vm = await page();
    await vm.setMuted(false);
    expect(vm.getActiveDeviceId(inputs)).toBe('built-in');
    expect(stored()).toBe('headset');
    const track = vm.localStream.getAudioTracks()[0];
    await vm.switchAudioDevice('built-in');
    expect(loadMicChoice()).toEqual({ deviceId: 'built-in', label: 'Built-in' });
    expect(vm.localStream.getAudioTracks()[0]).toBe(track);
    expect(gum).toHaveBeenCalledTimes(2);
    vm.shutdown();

    saveMicChoice({ deviceId: 'headset', label: 'Headset' });
    inputs = [DEFAULT, BUILT_IN, USB];
    const vm2 = await page();
    await vm2.setMuted(false);
    expect(vm2.getActiveDeviceId(inputs)).toBe('default');
    gum.mockClear();
    await vm2.switchAudioDevice('default');
    expect(stored()).toBeNull();
    expect(gum).not.toHaveBeenCalled();
    vm2.shutdown();
    inputs = [...inputs, { kind: 'audioinput', deviceId: 'headset', label: 'Headset' }];
    await start(vm2);
    await vm2.setMuted(false);
    expect(asked()).toEqual([true]);
  });
});

describe('a device prompt left up (Firefox asks per device)', () => {
  async function pending() {
    const vm = await page();
    await vm.setMuted(false);
    let settle;
    gum.mockImplementationOnce(() => new Promise((resolve, reject) => { settle = { resolve, reject }; }));
    const first = vm.switchAudioDevice('usb-1');
    await flush();
    return { vm, first, settle };
  }

  it('holds no later pick back; answered late, it is released', async () => {
    const { vm, first, settle } = await pending();
    await vm.switchAudioDevice('built-in');
    expect(vm.getActiveDeviceId()).toBe('built-in');
    const late = stream('usb-1', 'USB Mic');
    settle.resolve(late);
    await first;
    expect(late.getAudioTracks()[0].stop).toHaveBeenCalled();
    expect(vm.getActiveDeviceId()).toBe('built-in');
    expect(stored()).toBe('built-in');
  });

  it('the open one clicked takes the pick back; a late refusal says nothing', async () => {
    const { vm, first, settle } = await pending();
    await vm.switchAudioDevice('default');
    settle.reject(refused());
    await expect(first).resolves.toBeUndefined();
    expect(vm.getActiveDeviceId()).toBe('default');
    expect(stored()).toBeNull();
  });

  it('the old microphone picked while the calls take the new one: opened again, the last pick', async () => {
    const vm = await page();
    await vm.setMuted(false);
    let back;
    let once = true;
    vm.peers.set('b', { connection: { signalingState: 'stable' }, sender: { replaceTrack: async () => {
      if (once) { once = false; back = vm.switchAudioDevice('default'); }
    } } });
    gum.mockImplementation(async (c) => (c.audio?.deviceId?.exact === 'default' ? stream('default', 'Default - Built-in') : browserGum(c)));
    await vm.switchAudioDevice('usb-1');
    await back;
    vm.peers.clear();
    expect(vm.getActiveDeviceId()).toBe('default');
    expect(stored()).toBeNull();
    expect(opened.filter((t) => t.readyState === 'live')).toHaveLength(1);
  });

  it('an AudioContext that never resumes holds nothing back', async () => {
    const vm = await page();
    await vm.setMuted(false);
    contexts[0].state = 'suspended';
    contexts[0].resume = () => new Promise(() => {});
    await vm.switchAudioDevice('usb-1');
    await vm.switchAudioDevice('built-in');
    expect(vm.getActiveDeviceId()).toBe('built-in');
  });
});

describe('the gear menu\'s tick, and another tab', () => {
  it('nothing open: the pick, its label match, else the default entry', async () => {
    const vm = await page();
    expect(vm.getActiveDeviceId(inputs)).toBe('default');
    expect(vm.getActiveDeviceId([BUILT_IN])).toBeNull();
    saveMicChoice({ deviceId: 'usb-1', label: 'USB Mic' });
    expect(vm.getActiveDeviceId(inputs)).toBe('usb-1');
    saveMicChoice({ deviceId: 'usb-old', label: 'USB Mic' });
    expect(vm.getActiveDeviceId(inputs)).toBe('usb-1');
    saveMicChoice({ deviceId: 'headset', label: 'Headset' });
    expect(vm.getActiveDeviceId(inputs)).toBe('default');
  });

  it('an ended track is not open, so it can be picked again', async () => {
    const vm = await page();
    await vm.switchAudioDevice('usb-1');
    await vm.setMuted(false);
    opened[0].readyState = 'ended';
    expect(vm.getActiveDeviceId()).toBeNull();
    await vm.switchAudioDevice('usb-1');
    expect(vm.getActiveDeviceId()).toBe('usb-1');
  });

  it('another tab\'s pick leaves this tab\'s open call alone, and its own pick its own', async () => {
    const vm = await page();
    await vm.switchAudioDevice('built-in');
    await vm.setMuted(false);
    const track = vm.localStream.getAudioTracks()[0];
    const other = await page();
    await other.switchAudioDevice('usb-1');
    expect(stored()).toBe('usb-1');
    expect(vm.localStream.getAudioTracks()[0]).toBe(track);
    expect(track.stop).not.toHaveBeenCalled();
    expect(vm.getActiveDeviceId()).toBe('built-in');
    await vm.setMuted(true);
    await vm.setMuted(false);
    expect(vm.getActiveDeviceId()).toBe('built-in');
    vm.shutdown();
    await start(vm);
    await vm.setMuted(false);
    expect(vm.getActiveDeviceId()).toBe('built-in');
    expect(stored()).toBe('usb-1');
  });
});

describe('the silent-microphone notice, fed by the speaking poll', () => {
  const watchOf = (vm) => { const ev = []; vm.onMicNotice((e) => ev.push(e)); return ev; };
  const wait = (ms) => vi.advanceTimersByTimeAsync(ms);

  it('unmuted with no sound for 12 s: on, once; any sound: off', async () => {
    const vm = await page();
    const ev = watchOf(vm);
    await vm.setMuted(false);
    await wait(SILENT_AFTER_MS - 500);
    expect(ev).toEqual([]);
    await wait(1000);
    expect(ev).toEqual([{ on: true, reason: 'silent', announce: true }]);
    expect(vm.micNotice).toBe(true);
    await wait(30000);
    expect(ev).toHaveLength(1);
    level = 2e-5; // a noise floor, far under the speaking threshold
    await wait(200);
    expect(ev.at(-1)).toEqual({ on: false, reason: null, announce: false });
    expect(vm.micNotice).toBe(false);
    expect(vm.isSpeaking('self')).toBe(false);
  });

  it('a mute, a switch and a stop clear it at once', async () => {
    const vm = await page();
    const ev = watchOf(vm);
    await vm.setMuted(false);
    await wait(13000);
    expect(vm.micNotice).toBe(true);
    await vm.setMuted(true);
    expect(vm.micNotice).toBe(false);
    await vm.setMuted(false);
    await wait(13000);
    expect(ev.at(-1)).toEqual({ on: true, reason: 'silent', announce: false });
    await vm.switchAudioDevice('usb-1');
    expect(vm.micNotice).toBe(false);
    await wait(13000);
    expect(ev.at(-1)).toEqual({ on: true, reason: 'silent', announce: true });
    vm.shutdown();
    expect(vm.micNotice).toBe(false);
    expect(ev.at(-1).on).toBe(false);
  });

  it('a track that ends: at once, heard before or not, and it is never opened again by itself', async () => {
    level = 0.2;
    const vm = await page();
    const ev = watchOf(vm);
    await vm.setMuted(false);
    await wait(1000);
    level = 0;
    opened[0].readyState = 'ended';
    await wait(150);
    expect(ev).toEqual([{ on: true, reason: 'ended', announce: true }]);
    await wait(30000);
    expect(gum).toHaveBeenCalledTimes(1);
  });

  it('nothing while muted, listen only, hidden, or the context is suspended', async () => {
    const vm = await page();
    const ev = watchOf(vm);
    await wait(30000); // no microphone held
    await vm.setMuted(false);
    await vm.setMuted(true);
    await wait(30000); // muted
    await vm.setMuted(false);
    contexts[0].state = 'suspended';
    await wait(30000);
    contexts[0].state = 'running';
    visibility = 'hidden';
    await wait(30000);
    visibility = 'visible';
    await wait(10000);
    expect(ev).toEqual([]);
    await wait(3000);
    expect(ev).toHaveLength(1);
  });

  it('heard in one room, quiet in the next: the mark only, after a minute; a reload starts over', async () => {
    level = 0.2;
    const vm = await page();
    await vm.setMuted(false);
    await wait(1000);
    vm.shutdown();
    level = 0;
    await start(vm);
    const ev = watchOf(vm);
    await vm.setMuted(false);
    await wait(59000);
    expect(ev).toEqual([]);
    await wait(2000);
    expect(ev).toEqual([{ on: true, reason: 'silent', announce: false }]);
    vm.shutdown();
    const reloaded = await page();
    const ev2 = watchOf(reloaded);
    await reloaded.setMuted(false);
    await wait(13000);
    expect(ev2).toEqual([{ on: true, reason: 'silent', announce: true }]);
  });

  it('nothing while the prompt is up, however long', async () => {
    let grant;
    gum.mockImplementationOnce(() => new Promise((r) => { grant = r; }));
    const vm = await page();
    const ev = watchOf(vm);
    const run = vm.setMuted(false);
    await wait(60000);
    grant(stream('default', 'Default'));
    await run;
    await wait(5000);
    expect(ev).toEqual([]);
  });

  it('my analyser holds more than a poll of sound; the speaking level still reads the newest 256 samples', async () => {
    const vm = await page();
    await vm.setMuted(false);
    const { analyser, dataArray } = vm._analysers.get('self');
    expect(dataArray.length / 48000).toBeGreaterThan(0.1);
    // a click heard earlier in the poll: heard, not speaking
    analyser.getFloatTimeDomainData = (b) => { b.fill(0); b[10] = 0.9; };
    const ev = watchOf(vm);
    await wait(30000);
    expect(ev).toEqual([]);
    expect(vm.isSpeaking('self')).toBe(false);
    analyser.getFloatTimeDomainData = (b) => { b.fill(0); b.fill(0.1, b.length - 256); };
    await wait(200);
    expect(vm.isSpeaking('self')).toBe(true);
  });
});
