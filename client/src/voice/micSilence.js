/**
 * Is the open microphone silent? (owner 2026-11-29: a player talked into the
 * wrong input for minutes with nothing on screen saying so.) Fed by the
 * speaking poll of VoiceChatManager (every 100 ms), it raises a notice when
 * this session is unmuted and
 *   - no sound at all came from the microphone's track for
 *     SILENT_AFTER_MS since it was opened or unmuted ('silent'; a track the
 *     system holds muted, `track.muted`, counts as no sound), or
 *   - the track ended ('ended': unplugged), at once.
 * A wrong notice is worse than a missed one, so the silent window starts
 * again whenever the evidence is not good: muted, the AudioContext not
 * running (a suspended one reads zeros), the tab hidden, no analyser. Only
 * observed time counts, at most MAX_STEP_MS per poll, so a stalled or
 * sleeping page adds nothing. A track heard once is never called silent
 * (it may still end).
 *
 * A microphone heard earlier on this page, opened again (the next room), was
 * shown to work a moment ago, and some give exact zeros until someone speaks
 * (a noise gate, a virtual microphone, the Mac's Voice Isolation): its
 * silent window is HEARD_BEFORE_AFTER_MS and only the mark shows, no toast.
 *
 * The notice goes the moment any sound is heard, and on a mute, another
 * track (a device switch) or the end of the session. `announce` (the toast)
 * is true at most once per track and reason; the mark may come back after an unmute
 * when the track is still silent.
 */

/** How long with no sound at all before the notice. */
export const SILENT_AFTER_MS = 12000;
/** The same for a microphone heard earlier on this page. */
export const HEARD_BEFORE_AFTER_MS = 60000;
/**
 * A sample at or above this is sound. Not the speaking threshold (0.005):
 * any working microphone has a noise floor, after the browser's noise
 * suppression too, while a dead input (the Mac's own microphone with the lid
 * closed, an unfed virtual device, a hardware mute switch) reads exact zeros.
 * 1e-5 (-100 dBFS) is a third of one 16-bit step, so any nonzero sample a
 * device can deliver counts as heard and only rounding residue does not.
 */
export const HEARD_PEAK = 1e-5;
const MAX_STEP_MS = 250;

/** The microphone a track is of (kept in memory only), or null when the browser does not say. */
function micOf(track) {
  const id = track?.getSettings?.()?.deviceId;
  return id ? `${id}\n${track.label}` : null;
}

export class MicSilenceWatch {
  /** @param {(n: {reason: 'silent'|'ended'|null, announce: boolean}) => void} onChange */
  constructor(onChange) {
    this._onChange = onChange;
    this._track = null;
    this._reason = null;
    this._heardMics = new Set(); // for the life of the page
    this._reset();
  }

  /** The notice showing now: 'silent', 'ended' or null. */
  get reason() {
    return this._reason;
  }

  _reset() {
    this._heard = false;
    this._heardBefore = this._heardMics.has(micOf(this._track));
    this._announced = new Set();
    this._restart();
  }

  _restart() {
    this._window = 0;
    this._last = null;
  }

  _set(reason) {
    if (this._reason === reason) return;
    this._reason = reason;
    const announce = !!reason && !this._announced.has(reason) && !(reason === 'silent' && this._heardBefore);
    if (reason) this._announced.add(reason);
    this._onChange?.({ reason, announce });
  }

  /** A mute, a switch, the session's end: nothing showing, the window starts again. */
  clear() {
    this._restart();
    this._set(null);
  }

  /**
   * One poll.
   * @param {Object} s
   * @param {MediaStreamTrack|null} s.track - the open microphone's track (null: listen-only)
   * @param {boolean} s.muted - my mute
   * @param {boolean} s.running - the AudioContext runs
   * @param {boolean} s.hidden - the tab is hidden
   * @param {number|null} s.peak - the loudest sample of this poll (null: no analyser)
   * @param {number} s.now - ms
   */
  sample({ track, muted, running, hidden, peak, now }) {
    if (track !== this._track) {
      this._track = track;
      this.clear();
      this._reset();
    }
    if (!track || muted) {
      this.clear();
      return;
    }
    if (track.readyState === 'ended') {
      this._restart();
      // a toast in a hidden tab would be gone before anyone sees it
      if (!hidden && !this._reason) this._set('ended');
      return;
    }
    if (running && !track.muted && peak !== null && peak >= HEARD_PEAK) {
      if (!this._heard) {
        this._heard = true;
        const mic = micOf(track);
        if (mic) this._heardMics.add(mic);
      }
      this.clear();
      return;
    }
    if (this._heard || !running || hidden || (peak === null && !track.muted)) {
      this._restart();
      return;
    }
    if (this._last !== null) this._window += Math.min(Math.max(now - this._last, 0), MAX_STEP_MS);
    this._last = now;
    if (this._window >= (this._heardBefore ? HEARD_BEFORE_AFTER_MS : SILENT_AFTER_MS)) this._set('silent');
  }
}
