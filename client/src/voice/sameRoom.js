/**
 * Same room (docs/claude/voice.md "Same room"): the page's record of who
 * sits in my physical room, so their voice is turned down here (their
 * voice already reaches me through the air; playing it again starts an
 * acoustic loop). Pure: main.js owns one instance outside the voice
 * session (a stop, a suspend or play again keep it) and clears it at
 * sign-out; VoiceChatManager.setSameRoom reads `isSameRoom`.
 *
 *   group      the server's last word (voiceSameRoom.group)
 *   pending    my own marks until their ack (or ACK_MS); a note's Undo
 *              (link) waits for its answer instead (the person may stay
 *              in my group through someone else)
 *   restoring  the old group after a server restart (a new bootId), or as
 *              saved before a reload (load), kept applied until an answer
 *              names the person or RESTORE_MS
 *   dormant    the group as it was when an ask went unanswered (nothing
 *              applies then); a later answer from a new process restores it
 *   capable    peers[].capable: does that person's app turn me down too
 *   roomPeers  the people of my voice room in the last answer
 *   available  a voiceSameRoom came for this room (the button shows)
 *   declined / shown hints: once per person per sign-in
 */

/** A mark's own effect without an ack lasts this long. */
export const SAME_ROOM_ACK_MS = 3000;
/** getVoiceSameRoom unanswered this long (SAME_ROOM=off, an old server): nothing applies. */
export const SAME_ROOM_ANSWER_MS = 5000;
/** The server's apart-grace floor: a restored person not named again by then is let go. */
export const SAME_ROOM_RESTORE_MS = 90000;

const isName = (u) => typeof u === 'string' && u.length > 0;

/**
 * @param {{now?: () => number}} [opts]
 */
export function createSameRoomState({ now = () => Date.now() } = {}) {
  const st = {
    bootId: null,
    group: new Set(),
    pending: new Map(), // username -> {on, at}
    restoring: new Map(), // username -> since
    dormant: new Set(),
    capable: new Map(), // username -> boolean
    roomPeers: new Set(),
    available: false,
    // restoring came from a saved copy (load), not from a restart seen here
    loaded: false,
    declinedHints: new Set(),
    shownHints: new Set(),
    oldClientWarned: new Set(),
  };

  function prune() {
    const t = now();
    for (const [u, p] of st.pending) if (t - p.at >= SAME_ROOM_ACK_MS) st.pending.delete(u);
    for (const [u, since] of st.restoring) if (t - since >= SAME_ROOM_RESTORE_MS) st.restoring.delete(u);
  }

  /** Is this person in my physical room (what playback follows)? */
  function isSameRoom(username) {
    if (!isName(username)) return false;
    prune();
    const p = st.pending.get(username);
    if (p) return p.on;
    return st.group.has(username) || st.restoring.has(username);
  }

  /** Everyone applied now (the group, restoring and pending marks). */
  function members() {
    prune();
    const out = new Set([...st.group, ...st.restoring.keys()]);
    for (const [u, p] of st.pending) {
      if (p.on) out.add(u);
      else out.delete(u);
    }
    return out;
  }

  /** My button: apply at once (an Undo of one link waits for the answer), return what to send. */
  function mark(username, on, { link = false } = {}) {
    if (link) return { username, on: !!on, link: true };
    st.pending.set(username, { on: !!on, at: now() });
    return { username, on: !!on };
  }

  /**
   * A voiceSameRoom for this socket.
   * @returns {null | {restore: string[], note: null | {by: string, on: boolean, with: string[] | null}, refused: string | null}}
   *   restore: the old group to mark again (restore: true) after a restart
   */
  function apply(payload) {
    if (!payload || typeof payload !== 'object' || !isName(payload.bootId) || !Array.isArray(payload.group)) return null;
    prune();
    const restore = [];
    if (st.bootId && payload.bootId !== st.bootId) {
      const old = new Set([...st.group, ...st.restoring.keys(), ...st.dormant]);
      for (const u of old) {
        if (!st.restoring.has(u)) st.restoring.set(u, now());
        restore.push(u);
      }
    } else if (st.loaded) {
      // the same process as before the reload: its group is the truth
      st.restoring.clear();
    }
    st.loaded = false;
    st.dormant = new Set();
    st.bootId = payload.bootId;
    st.group = new Set(payload.group.filter(isName));
    for (const u of st.group) st.restoring.delete(u);
    if (Array.isArray(payload.peers)) {
      st.roomPeers = new Set(payload.peers.map((p) => p?.username).filter(isName));
      for (const p of payload.peers) {
        if (p && isName(p.username) && typeof p.capable === 'boolean') st.capable.set(p.username, p.capable);
      }
    }
    let refused = null;
    const ack = payload.ack;
    if (ack && isName(ack.username)) {
      const p = st.pending.get(ack.username);
      if (p && p.on === ack.on) st.pending.delete(ack.username);
      // a restore the server let go (blocked, full): not named, not kept
      if (!st.group.has(ack.username)) st.restoring.delete(ack.username);
      if (payload.refused === true) {
        st.pending.delete(ack.username);
        refused = ack.username;
      }
    }
    st.available = true;
    let note = null;
    const c = payload.change;
    if (c && isName(c.by) && typeof c.on === 'boolean') {
      note = { by: c.by, on: c.on, with: Array.isArray(c.with) ? c.with.filter(isName) : null };
    }
    return { restore, note, refused };
  }

  /**
   * getVoiceSameRoom went unanswered (SAME_ROOM=off): nothing applies, no
   * button. The bootId and the group are kept aside, so a later answer from
   * a new process still restores the group.
   */
  function noAnswer() {
    st.dormant = new Set([...st.dormant, ...st.group, ...st.restoring.keys()]);
    st.group = new Set();
    st.pending.clear();
    st.restoring.clear();
    st.roomPeers = new Set();
    st.available = false;
    st.loaded = false;
  }

  /** What a reload needs (saved by the page per username): the process and everyone applied. */
  function snapshot() {
    prune();
    return { bootId: st.bootId, group: [...new Set([...st.group, ...st.restoring.keys(), ...st.dormant])].sort() };
  }

  /**
   * A reloaded page's saved snapshot: its group applies at once (restoring)
   * until the first answer, which keeps it (same process: the server's
   * group) or restores it (a new one). Only into a state with no answer yet.
   */
  function load(saved) {
    if (st.bootId || !saved || !isName(saved.bootId) || !Array.isArray(saved.group)) return false;
    st.bootId = saved.bootId;
    for (const u of saved.group) if (isName(u)) st.restoring.set(u, now());
    st.loaded = true;
    return true;
  }

  /** Was this person in my voice room at the last answer? */
  function inRoom(username) {
    return st.roomPeers.has(username);
  }

  /** A hint for this person: show it (true, remembered) or not. */
  function takeHint(username) {
    if (!isName(username) || isSameRoom(username)) return false;
    if (st.declinedHints.has(username) || st.shownHints.has(username)) return false;
    st.shownHints.add(username);
    return true;
  }

  function declineHint(username) {
    if (isName(username)) st.declinedHints.add(username);
  }

  /** The old-client toast for this person: once (true) per sign-in. */
  function takeOldClientWarning(username) {
    if (!isName(username) || st.oldClientWarned.has(username)) return false;
    st.oldClientWarned.add(username);
    return true;
  }

  /** false: that person's app cannot turn me down; undefined: not known. */
  function capableOf(username) {
    return st.capable.get(username);
  }

  /** Signed out (or another account): forget everything. */
  function reset() {
    noAnswer();
    st.dormant = new Set();
    st.bootId = null;
    st.capable.clear();
    st.declinedHints.clear();
    st.shownHints.clear();
    st.oldClientWarned.clear();
  }

  return {
    get available() { return st.available; },
    get bootId() { return st.bootId; },
    isSameRoom,
    members,
    mark,
    apply,
    noAnswer,
    snapshot,
    load,
    inRoom,
    takeHint,
    declineHint,
    takeOldClientWarning,
    capableOf,
    reset,
  };
}

/**
 * The note's or toast's words for a change (names only, never a pronoun).
 * No `with`: I was the one marked or let go. With `with`: who joined or
 * left my group through someone else's mark (`by` among them: their own).
 */
export function changeText(note) {
  if (!note) return null;
  if (!note.with) {
    return note.on ? `${note.by} marked you as in the same room.` : `${note.by} turned off Same room with you.`;
  }
  const names = note.with;
  if (names.length === 0) return null;
  const isAre = names.length > 1 ? 'are' : 'is';
  if (names.includes(note.by)) {
    if (!note.on && names.length === 1) return `${note.by} turned off Same room.`;
    return note.on
      ? `${listNames(names)} ${isAre} now in the same room as you.`
      : `${listNames(names)} ${isAre} no longer in the same room as you.`;
  }
  return note.on
    ? `${note.by} marked ${listNames(names)} as in the same room as you.`
    : `${note.by} turned off Same room for ${listNames(names)}.`;
}

export function listNames(names) {
  if (names.length <= 1) return names.join('');
  if (names.length === 2) return `${names[0]} and ${names[1]}`;
  return `${names.slice(0, -1).join(', ')} and ${names[names.length - 1]}`;
}

export const sameRoomStrings = {
  hint: (name) => `You and ${name} look like you're on the same Wi-Fi. Sitting together?`,
  oldClient: (name) => `Ask ${name} to mute you. ${name}'s app can't do this yet.`,
  refused: (name) => `Same room isn't available for ${name} right now.`,
  label: (name) => `Same room as ${name}`,
};
