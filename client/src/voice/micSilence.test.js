/**
 * The silent-microphone watch (voice/micSilence.js): when the notice comes,
 * every case it must not come in, and when it goes.
 */
import { describe, it, expect, beforeEach } from 'vitest';
import { MicSilenceWatch, SILENT_AFTER_MS, HEARD_BEFORE_AFTER_MS, HEARD_PEAK } from './micSilence.js';

let events; let watch; let now; let track;
beforeEach(() => {
  events = [];
  watch = new MicSilenceWatch((e) => events.push(e));
  now = 1000;
  track = { id: 't1', readyState: 'live', muted: false };
});

/** Polls of 100 ms for `ms`. */
function run(ms, over = {}) {
  for (let t = 0; t < ms; t += 100) {
    now += 100;
    watch.sample({ track, muted: false, running: true, hidden: false, peak: 0, now, ...over });
  }
}
const SILENT = { reason: 'silent', announce: true };

describe('the notice comes', () => {
  it('after about 12 s of no sound at all, once', () => {
    run(SILENT_AFTER_MS);
    expect(watch.reason).toBeNull();
    run(200);
    expect(watch.reason).toBe('silent');
    run(60000);
    expect(events).toEqual([SILENT]);
  });

  it('for a track the system holds muted, with or without an analyser', () => {
    track.muted = true;
    run(SILENT_AFTER_MS + 200, { peak: null });
    expect(events).toEqual([SILENT]);
  });

  it('at once for a track that ended, even one heard before, with the context suspended', () => {
    run(1000, { peak: 0.2 });
    track.readyState = 'ended';
    run(100, { running: false });
    expect(events).toEqual([{ reason: 'ended', announce: true }]);
    run(60000);
    expect(events).toHaveLength(1);
  });

  it('a track that ended in a hidden tab: when the tab is back', () => {
    track.readyState = 'ended';
    run(5000, { hidden: true });
    expect(events).toEqual([]);
    run(100);
    expect(watch.reason).toBe('ended');
  });

  it('again for another track (a switch to one that is silent too)', () => {
    run(SILENT_AFTER_MS + 200);
    track = { id: 't2', readyState: 'live', muted: false };
    run(100);
    expect(watch.reason).toBeNull();
    run(SILENT_AFTER_MS + 200);
    expect(events).toEqual([SILENT, { reason: null, announce: false }, SILENT]);
  });

  it('for a system-muted track whatever the analyser reads', () => {
    track.muted = true;
    run(SILENT_AFTER_MS + 200, { peak: 0.5 });
    expect(watch.reason).toBe('silent');
  });
});

describe('the notice does not come', () => {
  it('while muted, however long', () => {
    run(60000, { muted: true });
    expect(events).toEqual([]);
  });

  it('for the time before an unmute (the window starts at it)', () => {
    run(11000);
    run(100, { muted: true });
    run(11000);
    expect(events).toEqual([]);
    run(2000);
    expect(watch.reason).toBe('silent');
  });

  it('while the AudioContext is not running, and the window starts when it is', () => {
    run(60000, { running: false });
    run(11000);
    expect(events).toEqual([]);
    run(100, { running: false });
    run(11000);
    expect(events).toEqual([]);
  });

  it('while the tab is hidden, and the window starts when it is back', () => {
    run(11000);
    run(60000, { hidden: true });
    run(11000);
    expect(events).toEqual([]);
  });

  it('with no microphone (listen only, a prompt not answered)', () => {
    run(60000, { track: null });
    expect(events).toEqual([]);
  });

  it('without an analyser to hear by', () => {
    run(60000, { peak: null });
    expect(events).toEqual([]);
  });

  it('once the track was ever heard, after a mute too', () => {
    run(100, { peak: HEARD_PEAK });
    run(60000);
    run(100, { muted: true });
    run(60000);
    expect(events).toEqual([]);
  });

  it('a sound in one poll is enough, at a working microphone\'s noise floor, in a hidden tab too', () => {
    run(6000);
    run(100, { peak: 3e-5, hidden: true });
    run(60000);
    expect(events).toEqual([]);
  });

  it('for the time a stalled or sleeping page did not poll', () => {
    run(1000);
    now += 3600000;
    run(8000);
    now -= 60000; // a clock set back
    run(1000);
    expect(events).toEqual([]);
  });
});

describe('a microphone heard earlier on this page (a noise gate, a virtual microphone)', () => {
  const open = (id, deviceId, label) => { track = { id, label, readyState: 'live', muted: false, getSettings: () => ({ deviceId }) }; };
  beforeEach(() => {
    open('t1', 'gated', 'Gated Mic');
    run(1000, { peak: 0.2 });
    run(100, { track: null }); // the session ended
  });

  it('opened again for the next room: a minute, and the mark only', () => {
    open('t2', 'gated', 'Gated Mic');
    run(HEARD_BEFORE_AFTER_MS - 1000);
    expect(events).toEqual([]);
    run(2000);
    expect(events).toEqual([{ reason: 'silent', announce: false }]);
  });

  it('its end is still said', () => {
    open('t2', 'gated', 'Gated Mic');
    run(100);
    track.readyState = 'ended';
    run(100);
    expect(events).toEqual([{ reason: 'ended', announce: true }]);
  });

  it('another microphone, under the same id too (the default entry), is not proven by it', () => {
    open('t2', 'gated', 'Other Mic');
    run(SILENT_AFTER_MS + 200);
    expect(events).toEqual([SILENT]);
  });

  it('a track whose device the browser does not say is never taken for a heard one', () => {
    for (const id of ['t2', 't3']) {
      track = { id, readyState: 'live', muted: false, getSettings: () => ({}) };
      run(100, { peak: id === 't2' ? 0.2 : 0 });
    }
    run(SILENT_AFTER_MS + 200);
    expect(events).toEqual([SILENT]);
  });
});

describe('the notice goes', () => {
  beforeEach(() => run(SILENT_AFTER_MS + 200));
  const GONE = { reason: null, announce: false };

  it('the moment any sound is heard, for good', () => {
    run(100, { peak: HEARD_PEAK });
    expect(events).toEqual([SILENT, GONE]);
    run(60000);
    expect(events).toHaveLength(2);
  });

  it('on a mute; still silent after the next unmute, the mark comes back without a second toast', () => {
    run(100, { muted: true });
    expect(events).toEqual([SILENT, GONE]);
    run(SILENT_AFTER_MS + 200);
    expect(events).toEqual([SILENT, GONE, { reason: 'silent', announce: false }]);
  });

  it('with the session (no track, clear)', () => {
    watch.clear();
    expect(events).toEqual([SILENT, GONE]);
    watch.clear();
    expect(events).toHaveLength(2);
  });

  it('stays while the tab is hidden or the context suspended', () => {
    run(5000, { hidden: true });
    run(5000, { running: false });
    expect(events).toEqual([SILENT]);
  });

  it('a silent track that then ends says nothing twice', () => {
    track.readyState = 'ended';
    run(1000);
    expect(events).toEqual([SILENT]);
  });
});
