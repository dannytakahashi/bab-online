/**
 * The web's Cloudflare SFU transport for a tournament's voice rooms: its
 * lobby's, and each of its tables' (the players and the members watching)
 * (owner 2026-11-26; docs/claude/voice.md, "SFU voice (server)", whose 15
 * steps of "The client protocol" this follows, and "SFU voice, web").
 *
 * The server relays every request (sfu* -> sfuReply); media goes between
 * this page and Cloudflare on ONE RTCPeerConnection per session. The room's
 * roster (sfuRoster, then sfuMember upserts) says who is here and what each
 * member publishes; this transport keeps its session in step with it by one
 * serial reconcile loop: register the session on this socket (resume), make
 * one when there is something to pull or push (lazy), push my microphone
 * after the first unmute, close the pulls the roster no longer backs, pull
 * the rest in batches of 64. A session's requests all go through that one
 * loop, on the session's own SerialQueue, so a replaced session's pending
 * work is dropped with it (step 3).
 *
 * The page decides the mode (main.js, step 1): an sfuRoster after a
 * tournament lobby entry, or at a table, is this transport's room; a mesh
 * event (voicePeerList / voicePeerJoined / tournamentVoiceStatus) means the
 * mesh, and a session still held is closed first (`onMeshEvent`).
 *
 * A room is the pair (tournamentId, gameId): no gameId is the lobby's room,
 * used only on the tournament lobby screen (`enterRoom('lobby')`); a gameId
 * is that table's, used only at that table and its score screen
 * (`enterRoom('table')`, `getTableGameId`). Any other roster is not acted
 * on. Each room has its own Cloudflare session, never carried to another.
 *
 * Audio goes to the VoiceChatManager (`audio.add` / `audio.remove`, one
 * AudioContext for every pull, step 14); the microphone comes from it
 * (`getMicTrack`).
 */

import { CLIENT_EVENTS } from '../../constants/events.js';
import { closePc, untilClosed } from '../pcLife.js';
import { createSfuRequester, SerialQueue } from './sfuRequests.js';

/** What the spike used; the SFU is ice-lite, so nothing waits for gathering. */
export const SFU_ICE_SERVERS = Object.freeze([Object.freeze({ urls: 'stun:stun.cloudflare.com:3478' })]);
export const TRACK_NAME = 'mic';
/** At most this many tracks per sfuPull (Cloudflare's per-request limit). */
export const PULL_BATCH = 64;
/** empty_track_error / not_found_track_error: retried this often, this many times. */
export const PULL_RETRY_MS = 1000;
export const PULL_RETRY_MAX = 10;
/**
 * ... and after those, slowly while the member is live and publishing (a
 * publisher Cloudflare never lists, seen live when several members unmute
 * at once: the server ends that session and the publisher makes a new one;
 * this side keeps asking meanwhile instead of giving up on the pair).
 */
export const PULL_SLOW_RETRY_MS = 5000;
/** Retryable errors: retryAfterMs, at least these, growing per failure in a row. */
export const BACKOFF_MS = Object.freeze([500, 1000, 2000, 4000]);
/** Step 9: never act on the first `disconnected`; recover when still down after this. */
export const DISCONNECT_WAIT_MS = 2000;
/** Away under this (and published, not 410'd): an ICE restart on the same session; else a new one. */
export const ICE_RESTART_MAX_AWAY_MS = 25000;
export const ICE_RESTART_CONNECT_MS = 6000;
export const ICE_RESTART_TRIES = 2;
/**
 * A new session's connection not up this long after its first negotiation
 * (the SFU connects in 0.6-0.9 s; Chromium reports failed only after ~15 s,
 * seen once in six live runs): recovered as a drop (step 9).
 */
export const CONNECT_TIMEOUT_MS = 5000;
/** Step 10: the downlink stall detector. */
export const STALL_SAMPLE_MS = 500;
export const STALL_MS = 2000;
export const STALL_COOLDOWN_MS = 10000;
/** Step 12: after a new bootId, close no pull of a member who is missing or has no session yet. */
export const BOOT_HOLD_MS = 20000;
/**
 * Back at a table on a new socket (its carrier came): the roster follows at
 * once from a server that has this table as an SFU room. None this long
 * after, and no mesh event: the room is gone (awaitRoster).
 */
export const AWAIT_ROSTER_MS = 10000;
/**
 * Opus through the SFU measured 21-26 kbps of payload a stream at 2, 6 and
 * 12 members (step 14; 2026-11-26), the mesh's ~24 already, so no cap:
 * null = Chromium's default. A number caps my sender
 * (RTCRtpSender.setParameters maxBitrate, bits per second).
 */
export const OPUS_MAX_BITRATE = null;
/**
 * The loop's one step running longer than this is stuck (a bug: every
 * await in a step settles, the longest a pull with its three renegotiate
 * tries, ~52 s, and the session's close ends it at once: SerialQueue.drop):
 * logged and the loop freed, so SFU voice never dies for the rest of the
 * page.
 */
export const BUSY_STUCK_MS = 60000;

/** Per-track pull errors worth a retry (Cloudflare's: the publisher has no media yet, or not yet everywhere). */
const PULL_RETRY_CODES = new Set(['empty_track_error', 'not_found_track_error']);
/** Request errors retried after a backoff (step 8), plus this side's own. */
const RETRY_CODES = new Set(['rate_limited', 'busy', 'timeout', 'cloudflare_unreachable', 'server_error', 'client_timeout', 'disconnected']);

const sdpOf = (d) => ({ type: d.type, sdp: d.sdp });

/**
 * The BUNDLE-tag mid of a description: the first mid of its
 * `a=group:BUNDLE` line, whose transport carries every m-section
 * (max-bundle). Null without one.
 */
export function bundleTagOf(description) {
  const m = /^a=group:BUNDLE[ \t]+(\S+)/m.exec(description?.sdp || '');
  return m ? m[1] : null;
}
/** A room's identity: the tournament's lobby, or one of its tables. */
const roomKeyOf = (room) => `${room.tournamentId ?? ''}/${room.gameId ?? ''}`;
const pairKey = (username, sessionId, trackName) => `${username}|${sessionId}|${trackName}`;

/**
 * What a failed reply asks for (step 8).
 * @returns {'gone'|'drop'|'register'|'pause'|'retry'|'fatal'|'cancelled'}
 */
export function classifyError(reply) {
  const code = reply?.error?.code;
  if (code === 'session_gone') return 'gone';
  if (code === 'superseded') return 'drop';
  if (code === 'not_your_session') return 'register';
  if (code === 'not_in_room') return 'pause';
  if (code === 'cancelled') return 'cancelled';
  if (RETRY_CODES.has(code)) return 'retry';
  if (code === 'cloudflare_error' && reply.error.retryable) return 'retry';
  return 'fatal';
}

export class SfuTransport {
  /**
   * @param {Object} o
   * @param {() => (Object|null)} o.getSocket - the SocketManager ({id, isConnected, emit})
   * @param {{add: Function, remove: Function}} o.audio - (username, track, info) / (username)
   * @param {() => (MediaStreamTrack|null)} o.getMicTrack - my microphone's track, null until the first unmute
   * @param {(config: Object) => RTCPeerConnection} [o.createPeerConnection]
   * @param {() => (string|null)} [o.getTableGameId] - the table on screen (its score screen too); also bindTable
   * @param {Function} [o.onTableRoomLost] - the server moved me from the table's room to the lobby's; also bindTable
   * @param {Window|EventTarget|null} [o.win] - online / offline / pagehide
   * @param {Function} [o.log]
   */
  constructor({ getSocket, audio, getMicTrack, createPeerConnection, getTableGameId, onTableRoomLost, win, log } = {}) {
    this._getSocket = getSocket || (() => null);
    this._audio = audio || { add() {}, remove() {} };
    this._getMicTrack = getMicTrack || (() => null);
    this._createPc = createPeerConnection || ((config) => new RTCPeerConnection(config));
    this.bindTable({ getTableGameId, onTableRoomLost });
    this._win = win === undefined ? (typeof window !== 'undefined' ? window : null) : win;
    this._log = log || ((...a) => console.log('[Voice SFU]', ...a));
    this.opusMaxBitrate = OPUS_MAX_BITRATE;

    this._req = createSfuRequester({
      emit: (event, data) => this._getSocket()?.emit(event, data),
      isConnected: () => !!this._getSocket()?.isConnected,
    });

    /** null (undecided: no voice event yet on this screen) | 'sfu' | 'mesh'. */
    this.mode = null;
    /** @type {null|'lobby'|'table'} the page shows the tournament lobby, or a table (enterRoom .. exitRoom) */
    this._place = null;
    this._room = this._emptyRoom();
    /** @type {Object|null} the session: see _newSession */
    this.session = null;
    this._running = false;
    this._paused = false;      // not_in_room / unavailable: until the next sfuRoster
    this._retryAt = 0;         // backoff after a retryable error
    this._failures = 0;
    this._holdUntil = 0;       // step 12
    this._pullFail = new Map(); // pairKey -> {attempts, retryAt, permanent}
    this._busy = false;
    this._busySince = 0;
    this._loopGen = 0;
    this._dirty = false;
    this._wake = null;         // the timer that re-runs the loop (backoff, retries, the hold's end)
    this._wakeAt = 0;
    this._awaitTimer = null;   // awaitRoster
    this._changeCallbacks = [];
    this._listeners = null;
    this._offlineAt = null;
    this._hidden = false;
    this.stats = { sessions: 0, pushes: 0, pulls: 0, closes: 0, iceRestarts: 0, resumes: 0, stalls: 0, errors: 0 };
  }

  _emptyRoom() {
    return { tournamentId: null, gameId: null, bootId: null, rev: -1, status: null, cap: null, graceMs: null, self: null, members: new Map(), socketId: null };
  }

  // ------------------------------------------------------------ the page's view

  /** Room status: null | 'admitted' | 'waiting' | 'out'. */
  get status() { return this.mode === 'sfu' ? this._room.status : null; }
  get cap() { return this._room.cap; }
  get bootId() { return this._room.bootId; }
  get running() { return this._running; }
  /** Where the page is: null | 'lobby' | 'table' (enterRoom). */
  get place() { return this._place; }

  /** Is another member listed in my SFU room (no voice alone, step 2)? */
  hasCompany() {
    return this.mode === 'sfu' && this._room.status === 'admitted' && this._room.members.size > 0;
  }

  /** The room's other members, in roster order: [{username, state, publishing, pulled}]. */
  members() {
    if (this.mode !== 'sfu' || this._room.status !== 'admitted') return [];
    const s = this.session;
    return [...this._room.members].map(([username, m]) => ({
      username,
      state: m.state,
      publishing: !!(m.sessionId && m.trackName),
      pulled: !!s?.pulls.get(username)?.mid,
    }));
  }

  /** A change the page may draw (company, status, members). */
  onChange(cb) {
    this._changeCallbacks.push(cb);
  }

  _notify() {
    for (const cb of [...this._changeCallbacks]) {
      try { cb(); } catch (e) { /* ignore */ }
    }
  }

  // ------------------------------------------------------------ the page's calls

  /**
   * The page's side of a table's room (main.js; the manager makes this
   * transport before the page has a session).
   * @param {{getTableGameId?: () => (string|null), onTableRoomLost?: Function}} o
   */
  bindTable({ getTableGameId, onTableRoomLost } = {}) {
    this._getTableGameId = getTableGameId || (() => null);
    this._onTableRoomLost = onTableRoomLost || (() => {});
  }

  /**
   * The tournament lobby screen was (re-)entered, or a table: the next
   * voice event decides the mode (step 1); a session held so far waits for
   * it (an sfuRoster resumes it, a mesh event closes it). A table's
   * re-entry (a rejoin, a new role) is no new room: the page does not call
   * this again there.
   * @param {'lobby'|'table'} [place]
   */
  enterRoom(place = 'lobby') {
    this._clearAwait();
    this._place = place;
    this.mode = null;
    this._paused = false;
    this._notify();
  }

  /** Off the tournament lobby screen, or the table (the voice stop ran first): forget the room. */
  exitRoom() {
    this._clearAwait();
    if (this.session) this._closeSession(this.session, { leave: true });
    this._place = null;
    this.mode = null;
    this._room = this._emptyRoom();
    this._holdUntil = 0;
    this._pullFail.clear();
    this._paused = false;
    this._notify();
  }

  /**
   * A mesh voice event: this room is a mesh (step 1). A session still held
   * (a deploy onto a process with the flag off) is closed with no sfuLeave
   * (it would answer not_in_room there).
   */
  onMeshEvent() {
    this._clearAwait();
    if (this.mode === 'mesh' && !this.session) return;
    if (this.session) {
      this._log('mesh room: closing the SFU session');
      this._closeSession(this.session, { leave: false });
    }
    this.mode = 'mesh';
    this._room = { ...this._emptyRoom(), bootId: this._room.bootId };
    this._notify();
  }

  /**
   * The table's state came again (main.js, a re-entry of the table screen).
   * On a new socket the room I hold is only what the last socket knew: with
   * no roster AWAIT_ROSTER_MS later (the table came back as a mesh with
   * nobody to list yet, or on a server without table rooms) it is forgotten
   * and its session closed with no sfuLeave, so the old list is no company.
   */
  awaitRoster() {
    const sock = this._getSocket()?.id ?? null;
    if (this._awaitTimer || this._place !== 'table' || this.mode !== 'sfu' || !sock || this._room.socketId === sock) return;
    this._awaitTimer = setTimeout(() => {
      this._awaitTimer = null;
      this._log('no roster after the reconnect: this table has no SFU room now');
      if (this.session) this._closeSession(this.session, { leave: false });
      this.mode = null;
      this._room = { ...this._emptyRoom(), bootId: this._room.bootId };
      this._holdUntil = 0;
      this._notify();
    }, AWAIT_ROSTER_MS);
  }

  _clearAwait() {
    if (this._awaitTimer) clearTimeout(this._awaitTimer);
    this._awaitTimer = null;
  }

  /** Voice runs (VoiceChatManager.initialize): the loop may make a session now. */
  start() {
    if (this._running) return;
    this._running = true;
    this._listen();
    this._kick();
  }

  /**
   * Voice stops (VoiceChatManager.shutdown: no company, the screen left, a
   * stop): sfuLeave (best effort: the room drops my track at once and the
   * server closes my pulls) and the PeerConnection closes (step 13). The
   * roster stays, so voice can start again on the next arrival.
   */
  stop({ leave = true } = {}) {
    this._running = false;
    this._unlisten();
    this._clearWake();
    if (this.session) this._closeSession(this.session, { leave });
    this._req.cancelAll();
  }

  /** My microphone is open (the first unmute): push it (step 4). */
  micReady() {
    this._kick();
  }

  _micSender() {
    return this.session?.published?.sender || this.session?.pushTx?.sender || null;
  }

  /**
   * The gear menu switched microphones: the published sender takes the new
   * track. Rejects when it refuses (the caller keeps the old microphone, as
   * for a mesh call). A session closed meanwhile is no refusal and is not
   * waited for (its promise may never settle): the caller opens the new
   * microphone, and the next session's push sends that one.
   */
  async replaceMicTrack(track) {
    const s = this.session;
    const sender = this._micSender();
    if (!sender) return;
    try {
      await untilClosed(s.pc, sender.replaceTrack(track));
    } catch (err) {
      this._log('replaceTrack failed:', err?.message);
      if (this.session === s) throw err;
    }
  }

  // ------------------------------------------------------------ the wire

  /**
   * sfuRoster: the room as the server has it for this socket (steps 1, 7,
   * 11, 12). Only for the room this page shows (`_isHere`). The lobby's
   * roster at a table: a reconnect on a round's score screen makes the
   * server put the player back in the lobby's room (the page ignores that
   * tournamentJoined), and acting on it would push the table's open
   * microphone into the lobby. The way back to the lobby asks the server
   * (returnToTournament), which sends it again. But it also says that the
   * table's room is over for me: `onTableRoomLost` (its voice stops).
   * @returns {boolean} this page is in that SFU room (or in its line) now
   */
  onRoster(d) {
    if (!d || typeof d !== 'object' || !Array.isArray(d.members)) return false;
    const gameId = d.gameId ?? null;
    if (!this._isHere(gameId)) {
      this._log('roster of a room this page does not show: not used');
      const tableHeld = this._place === 'table' && this.mode === 'sfu' && this._room.gameId !== null;
      if (tableHeld && gameId === null && (d.status === 'admitted' || d.status === 'waiting')) this._onTableRoomLost();
      return false;
    }
    this._clearAwait();
    const prev = this._room;
    const sock = this._getSocket()?.id ?? null;
    // A roster on a new socket: replies to the old one's open requests are
    // lost with it (the disconnect hook fails them already when it fired)
    if (prev.socketId && sock && prev.socketId !== sock) this._req.failAll('disconnected');
    const members = new Map();
    for (const m of d.members) {
      if (m && typeof m.username === 'string') members.set(m.username, { sessionId: m.sessionId ?? null, trackName: m.trackName ?? null, state: m.state || 'live' });
    }
    this._room = {
      tournamentId: d.tournamentId ?? null,
      gameId,
      bootId: d.bootId ?? null,
      rev: typeof d.rev === 'number' ? d.rev : -1,
      status: d.status,
      cap: d.cap ?? null,
      graceMs: d.graceMs ?? null,
      self: d.self || null,
      members,
      socketId: sock,
    };
    this.mode = 'sfu';
    this._paused = false;
    this._failures = 0;
    this._retryAt = 0;
    // "do not retry until the roster changes": it changed
    for (const [k, f] of this._pullFail) if (f.permanent) this._pullFail.delete(k);
    if (this.session && prev.tournamentId !== null && roomKeyOf(prev) !== roomKeyOf(this._room)) {
      // another room (each screen change ends its own first, so this is the
      // backstop): its session is its own, and the server ended it already
      this._holdUntil = 0;
      this._closeSession(this.session, { leave: false });
    }
    const s = this.session;
    if (d.status !== 'admitted') {
      // waiting in line or out of the room: no voice here (no sfuLeave)
      if (s) this._closeSession(s, { leave: false });
    } else if (s && s.socketId && s.socketId === sock && d.bootId && d.bootId === s.bootId && (d.self?.sessionId ?? null) !== s.sessionId) {
      // the same socket and process no longer list my session: the server
      // ended it (a published track Cloudflare lost, step 11's "same
      // bootId with null"): pc.close() and a new one when needed, never a resume
      this._log('the server ended my session: a new one');
      this._closeSession(s, { leave: false });
    } else if (s && prev.bootId && d.bootId && prev.bootId !== d.bootId) {
      // a server restart: media never stopped; resume the same session and
      // hold every pull while the others re-register (step 12)
      this._holdUntil = Date.now() + BOOT_HOLD_MS;
      this._log('new bootId: resuming, pulls held', BOOT_HOLD_MS, 'ms');
      this._wakeIn(BOOT_HOLD_MS + 10);
    }
    this._notify();
    this._kick();
    return d.status !== 'out';
  }

  /** Is this the room of the screen I show: the lobby's (no gameId), or this very table's? */
  _isHere(gameId) {
    if (gameId === null) return this._place === 'lobby';
    return this._place === 'table' && gameId === this._getTableGameId();
  }

  /** sfuMember: one member's whole record, an upsert by username (`left` removes; step 7). */
  onMember(d) {
    if (!d || typeof d !== 'object' || !d.member || typeof d.member.username !== 'string') return;
    const room = this._room;
    if (this.mode !== 'sfu' || room.status !== 'admitted') return;
    if (room.tournamentId && d.tournamentId && d.tournamentId !== room.tournamentId) return;
    if ((d.gameId ?? null) !== room.gameId) return;
    if (room.bootId && d.bootId && d.bootId !== room.bootId) return;
    if (typeof d.rev === 'number' && d.rev <= room.rev) return;
    if (typeof d.rev === 'number') room.rev = d.rev;
    const u = d.member.username;
    if (d.event === 'left') room.members.delete(u);
    else room.members.set(u, { sessionId: d.member.sessionId ?? null, trackName: d.member.trackName ?? null, state: d.member.state || 'live' });
    for (const [k, f] of this._pullFail) if (f.permanent && k.startsWith(`${u}|`)) this._pullFail.delete(k);
    this._notify();
    this._kick();
  }

  /** sfuReply (every one, from handlers/voiceHandlers.js). */
  onReply(d) {
    return this._req.onReply(d);
  }

  /**
   * The signaling socket dropped (SocketManager 'disconnect'): a reply to
   * any request still open went with it, so they fail now (retryable) and
   * the loop is free when the next socket's roster comes (step 11: resume
   * AT ONCE, not after the 12 s reply timeout).
   */
  onSocketDisconnect() {
    this._clearAwait(); // the next socket's carrier starts it again
    this._req.failAll('disconnected');
  }

  // ------------------------------------------------------------ the loop

  _kick() {
    if (this._busy && Date.now() - this._busySince > BUSY_STUCK_MS) {
      // never expected (every await of a step settles): free the loop
      // rather than leave SFU voice dead for the rest of the page
      this._log('loop stuck for', Date.now() - this._busySince, 'ms: freed');
      this._busy = false;
    }
    if (this._busy) {
      this._dirty = true;
      return;
    }
    const gen = ++this._loopGen;
    this._busy = true;
    this._busySince = Date.now();
    this._dirty = true;
    (async () => {
      try {
        let guard = 0;
        while (this._dirty && guard++ < 200 && gen === this._loopGen) {
          this._dirty = false;
          // one step at a time; a step that did something runs the loop again
          // eslint-disable-next-line no-await-in-loop
          const more = await this._step();
          // freed as stuck meanwhile: what this step did or left is not the new loop's
          if (gen !== this._loopGen) break;
          if (more) this._dirty = true;
          this._busySince = Date.now();
        }
      } catch (err) {
        this._log('loop error:', err?.message);
        if (gen !== this._loopGen) return;
        this._abandonAsks();
        this._backoff(null);
      } finally {
        if (gen === this._loopGen) {
          this._busy = false;
          if (this._dirty) this._kick();
        }
      }
    })();
  }

  /**
   * A step threw (a bug or a browser refusal no step expected): no pull of
   * the session may stay `asking` (it would never be asked again or
   * closed), and a mid mapped for it is closed by force next.
   */
  _abandonAsks() {
    const s = this.session;
    if (!s) return;
    for (const [u, p] of [...s.pulls]) if (p.asking) s.pulls.delete(u);
    for (const [mid, u] of [...s.byMid]) {
      if (s.pulls.get(u)?.mid === mid) continue;
      s.byMid.delete(mid);
      s.closeBacklog.push(mid);
    }
  }

  _sock() {
    return this._getSocket()?.id ?? null;
  }

  /** Is the room mine to act in now (running, an SFU room that admitted this very socket)? */
  _ready() {
    if (!this._running || this.mode !== 'sfu' || this._paused || this._hidden) return false;
    const room = this._room;
    if (room.status !== 'admitted') return false;
    const socket = this._getSocket();
    if (!socket?.isConnected || !room.socketId || socket.id !== room.socketId) return false;
    if (Date.now() < this._retryAt) {
      this._wakeAt0(this._retryAt);
      return false;
    }
    return true;
  }

  async _step() {
    if (!this._ready()) return false;
    const s = this.session;
    if (s && s.socketId !== this._sock()) return this._register(s);
    if (s && s.recover) return this._recover(s);
    if (!s) return this._needsSession() ? this._newSession() : false;
    if (s.closeBacklog.length) return this._forceClose(s, s.closeBacklog.splice(0, PULL_BATCH));
    if (this._getMicTrack() && !s.published && !s.publishFailed) return this._push(s);
    const closes = this._closesNeeded(s);
    if (closes.length) return this._close(s, closes);
    const pulls = this._pullsNeeded(s);
    if (pulls.length) return this._pull(s, pulls);
    return false;
  }

  _alive(s) {
    return this.session === s && this._running && !s.queue.dropped;
  }

  /** Something to pull (another member publishing) or to push (my microphone): step 2's lazy session. */
  _needsSession() {
    if (this._getMicTrack()) return true;
    return this._pullsWanted(null).length > 0;
  }

  _backoff(retryAfterMs) {
    const step = BACKOFF_MS[Math.min(this._failures, BACKOFF_MS.length - 1)];
    this._failures++;
    const wait = Math.max(step, typeof retryAfterMs === 'number' ? retryAfterMs : 0);
    this._retryAt = Date.now() + wait;
    this._wakeAt0(this._retryAt);
  }

  _ok() {
    this._failures = 0;
    this._retryAt = 0;
  }

  /** Run the loop again at `at` (the earliest asked wins). */
  _wakeAt0(at) {
    if (this._wake && this._wakeAt <= at) return;
    this._clearWake();
    this._wakeAt = at;
    this._wake = setTimeout(() => {
      this._wake = null;
      this._wakeAt = 0;
      this._kick();
    }, Math.max(0, at - Date.now()));
  }

  _wakeIn(ms) {
    this._wakeAt0(Date.now() + ms);
  }

  _clearWake() {
    if (this._wake) clearTimeout(this._wake);
    this._wake = null;
    this._wakeAt = 0;
  }

  /**
   * Act on a failed reply (step 8); the caller stops its step (the loop
   * runs again on its own when there is anything to do).
   * @returns {string} the class (classifyError)
   */
  _failed(s, op, r) {
    const kind = classifyError(r);
    this.stats.errors++;
    this._log(op, 'refused:', r?.error?.code, kind);
    if (kind === 'gone') {
      if (s && this.session === s) {
        s.gone = true;
        this._closeSession(s, { leave: false });
      }
    } else if (kind === 'register') {
      if (s && this.session === s) s.socketId = null;
      this._dirty = true;
    } else if (kind === 'drop') {
      // the work belonged to a replaced session: dropped; the loop looks
      // again after a short wait (never a tight loop of refused asks)
      this._backoff(null);
    } else if (kind === 'pause') {
      this._paused = true;
    } else if (kind === 'retry' && r?.error?.code === 'disconnected') {
      // no backoff: nothing is sent until the next socket's roster (_ready),
      // and that roster's work (a resume) goes at once (step 11)
      this._dirty = true;
    } else if (kind === 'retry') {
      this._backoff(r?.error?.retryAfterMs ?? null);
    }
    return kind;
  }

  // ------------------------------------------------------------ steps

  /** A new session (step 2) and its one PeerConnection (step 3). */
  async _newSession() {
    const sock = this._sock();
    const asked = roomKeyOf(this._room);
    const r = await this._req.request(CLIENT_EVENTS.SFU_SESSION, {});
    if (!this._running || this.session || this._sock() !== sock) return false;
    if (r.ok && (this.mode !== 'sfu' || this._room.status !== 'admitted' || roomKeyOf(this._room) !== asked)) {
      // the room stopped being my admitted SFU room while it was asked (a
      // mesh event, waiting, out, a new lobby entry, another room): no PeerConnection; the
      // server may still hold it as mine, so it is let go (best effort)
      this._log('session answered after the room changed: not used');
      this._req.request(CLIENT_EVENTS.SFU_LEAVE, { sessionId: r.sessionId });
      return false;
    }
    if (!r.ok) {
      const kind = this._failed(null, 'session', r);
      if (kind === 'fatal') this._paused = true; // unavailable / invalid: until the next roster
      return false;
    }
    this._ok();
    // pull failures were facts about the old session (too_many_pulls, a
    // duplicate, the tries): a new session asks every member again
    this._pullFail.clear();
    const pc = this._createPc({ bundlePolicy: 'max-bundle', iceServers: SFU_ICE_SERVERS.map((x) => ({ ...x })) });
    const s = {
      sessionId: r.sessionId,
      token: r.sessionToken,
      pc,
      queue: new SerialQueue(),
      socketId: sock,
      bootId: this._room.bootId,
      published: null,
      pushTx: null,
      publishFailed: false,
      closeBacklog: [],   // mids to close by force next (a close that could not reach the SFU, the BUNDLE tag's)
      bundleTx: null,     // the transceiver whose m-section's transport carries the bundle (_noteBundle)
      pulls: new Map(),   // username -> {sessionId, trackName, mid, transceiver, bytes, grewAt}
      byMid: new Map(),   // mid -> username (set BEFORE setRemoteDescription: ontrack fires inside it)
      recover: false,
      forced: false,
      downSince: null,
      iceTries: 0,
      gone: false,
      timers: new Set(),
      stall: { timer: null, lastAt: 0 },
      createdAt: Date.now(),
    };
    this.session = s;
    this.stats.sessions++;
    this._log('session created');
    this._watchPc(s);
    this._notify();
    return true;
  }

  _watchPc(s) {
    const pc = s.pc;
    pc.ontrack = (e) => {
      if (this.session !== s) return;
      const mid = e.transceiver?.mid ?? null;
      const username = mid !== null ? s.byMid.get(mid) : null;
      if (!username || !e.track) return;
      const p = s.pulls.get(username);
      if (p) p.track = e.track;
      this._audio.add(username, e.track, { mid });
    };
    const onState = () => {
      if (this.session !== s) return;
      const c = pc.connectionState;
      const ice = pc.iceConnectionState;
      if (this._isUp(pc)) {
        this._clearTimer(s, 'down');
        this._clearTimer(s, 'connect');
        // a forced recovery (stall, online) still runs, and keeps when the
        // drop began (_healed compares the media with it)
        if (!s.forced) {
          s.recover = false;
          s.downSince = null;
          s.iceTries = 0;
        }
        s.connectedOnce = true;
        this._startStallWatch(s);
        if (s.waitConnected) s.waitConnected();
        return;
      }
      if (c === 'failed' || ice === 'failed') {
        if (s.downSince === null) s.downSince = Date.now();
        this._requestRecover(s, 'failed');
        return;
      }
      const lost = this._lostTransport(s);
      if ((c === 'disconnected' || ice === 'disconnected' || lost) && s.downSince === null) {
        // never on the first blip: 5-12 s drops heal by themselves
        s.downSince = Date.now();
        this._setTimer(s, 'down', DISCONNECT_WAIT_MS, () => {
          if (this.session !== s) return;
          if (!this._isUp(pc)) this._requestRecover(s, lost ? `back to ${c}` : 'disconnected');
        });
      }
    };
    pc.onconnectionstatechange = onState;
    pc.oniceconnectionstatechange = onState;
  }

  /**
   * Up? `connectionState` alone says it, as on iOS: ICE may still say
   * `connected` while it reads `new` (the bundle's transport went away) or
   * `connecting` (DTLS is down, or not up yet). ICE answers only in a
   * browser without it (Firefox before 113).
   */
  _isUp(pc) {
    if (pc.connectionState !== undefined) return pc.connectionState === 'connected';
    return pc.iceConnectionState === 'connected' || pc.iceConnectionState === 'completed';
  }

  /**
   * Connected once and now back to `new` / `connecting`: the transport went
   * away under the session, with no `disconnected` or `failed` to say so (a
   * rejected BUNDLE tag did this: deaf and mute for good). Treated as a
   * disconnect, as iOS (SfuVoice.lostTransport).
   */
  _lostTransport(s) {
    const pc = s.pc;
    return !!s.connectedOnce && (pc.connectionState === 'new' || pc.connectionState === 'connecting');
  }

  /** After a negotiation: remember the m-section whose transport carries the bundle. */
  _noteBundle(s) {
    if (s.bundleTx) return;
    const tag = bundleTagOf(s.pc.localDescription);
    s.bundleTx = (tag !== null && (s.pc.getTransceivers?.() || []).find((x) => x.mid === tag)) || null;
  }

  /** Was the bundle's m-section rejected (stopped here or by the SFU)? */
  _bundleStopped(s) {
    const tx = s.bundleTx;
    return !!tx && (tx.currentDirection === 'stopped' || tx.direction === 'stopped' || tx.stopped === true);
  }

  /**
   * The mid whose m-section must never be rejected (step 6): the BUNDLE
   * tag, else the first live transceiver's.
   */
  _bundleTag(s) {
    const tag = bundleTagOf(s.pc.localDescription);
    if (tag !== null) return tag;
    return (s.pc.getTransceivers?.() || []).find((x) => x.mid !== null && x.direction !== 'stopped')?.mid ?? null;
  }

  _setTimer(s, name, ms, fn) {
    this._clearTimer(s, name);
    const t = setTimeout(() => {
      s.timers.delete(s[`_t_${name}`]);
      s[`_t_${name}`] = null;
      fn();
    }, ms);
    s[`_t_${name}`] = t;
    s.timers.add(t);
  }

  _clearTimer(s, name) {
    const t = s[`_t_${name}`];
    if (t) {
      clearTimeout(t);
      s.timers.delete(t);
    }
    s[`_t_${name}`] = null;
  }

  /** After a session's first negotiation: it must connect within CONNECT_TIMEOUT_MS. */
  _armConnectTimer(s) {
    if (s.connectedOnce || s._t_connect) return;
    this._setTimer(s, 'connect', CONNECT_TIMEOUT_MS, () => {
      if (this.session !== s || s.connectedOnce) return;
      if (s.downSince === null) s.downSince = Date.now() - CONNECT_TIMEOUT_MS;
      // never connected: nothing to keep, so no ICE restart (a new session)
      s.iceTries = ICE_RESTART_TRIES;
      this._requestRecover(s, 'not connected');
    });
  }

  _requestRecover(s, why, { force = false } = {}) {
    if (this.session !== s || s.gone) return;
    this._log('recover:', why);
    s.recover = true;
    if (force) s.forced = true;
    this._kick();
  }

  /**
   * Register a held session on this socket (step 11, step 12): the roster
   * lists my session as reconnecting (a new socket), or a new bootId lists
   * none (a server restart): sfuResume at once while the PeerConnection is
   * alive. The same bootId with no session: the server dropped it (the
   * grace ran out): a new one.
   */
  async _register(s) {
    const room = this._room;
    const self = room.self || {};
    const pcAlive = s.pc.connectionState !== 'failed' && s.pc.connectionState !== 'closed' && s.pc.signalingState !== 'closed';
    const listed = self.sessionId === s.sessionId;
    const restarted = !self.sessionId && room.bootId && s.bootId && room.bootId !== s.bootId;
    if (!pcAlive || !(listed || restarted)) {
      this._log('session not resumable:', !pcAlive ? 'connection gone' : 'the server dropped it');
      this._closeSession(s, { leave: false });
      return true;
    }
    const sock = this._sock();
    const pulls = [];
    for (const p of s.pulls.values()) if (p.mid) pulls.push({ mid: p.mid, sessionId: p.sessionId, trackName: p.trackName });
    const r = await s.queue.run(() => this._req.request(CLIENT_EVENTS.SFU_RESUME, {
      sessionId: s.sessionId,
      sessionToken: s.token,
      trackName: s.published?.trackName ?? null,
      mid: s.published?.mid ?? null,
      pulls: pulls.slice(0, 512),
    }));
    if (r.superseded || !this._alive(s) || this._sock() !== sock) return false;
    if (!r.ok) {
      const kind = this._failed(s, 'resume', r);
      // bad_token / invalid (a bug or a state change): never the same resume again
      if (kind === 'fatal' && this.session === s) this._closeSession(s, { leave: false });
      return false;
    }
    this._ok();
    s.socketId = sock;
    s.bootId = room.bootId;
    this.stats.resumes++;
    this._log('session resumed', { published: !!s.published, pulls: pulls.length });
    return true;
  }

  /** The first unmute: publish my microphone on this session (step 4). */
  async _push(s) {
    const mic = this._getMicTrack();
    if (!mic) return false;
    const r = await s.queue.run(async () => {
      const pc = s.pc;
      if (!s.pushTx) s.pushTx = pc.addTransceiver(mic, { direction: 'sendonly' });
      else if (s.pushTx.sender?.track !== mic) await s.pushTx.sender?.replaceTrack?.(mic);
      await pc.setLocalDescription(await pc.createOffer());
      if (!this._alive(s)) return { superseded: true };
      const mid = s.pushTx.mid;
      const reply = await this._req.request(CLIENT_EVENTS.SFU_PUSH, { sessionId: s.sessionId, offer: sdpOf(pc.localDescription), mid, trackName: TRACK_NAME });
      if (!this._alive(s)) return { superseded: true };
      if (!reply.ok) {
        await pc.setLocalDescription({ type: 'rollback' }).catch(() => {});
        return reply;
      }
      await pc.setRemoteDescription(reply.answer);
      return { ...reply, mid };
    });
    if (r.superseded || !this._alive(s)) return false;
    if (!r.ok) {
      const kind = this._failed(s, 'push', r);
      if (kind === 'fatal') s.publishFailed = true; // already_published / invalid: not the same push again
      return false;
    }
    this._ok();
    const mine = (r.tracks || []).find((t) => t.mid === r.mid) || (r.tracks || [])[0];
    if (mine?.errorCode) {
      this._log('push track error:', mine.errorCode);
      this._backoff(null);
      return false;
    }
    s.published = { mid: r.mid, trackName: TRACK_NAME, sender: s.pushTx.sender };
    this._noteBundle(s);
    this.stats.pushes++;
    this._armConnectTimer(s);
    this._applyOpusCap(s);
    this._log('published', { mid: r.mid });
    return true;
  }

  async _applyOpusCap(s) {
    const sender = s.published?.sender;
    if (!this.opusMaxBitrate || !sender?.getParameters || !sender.setParameters) return;
    try {
      const params = sender.getParameters();
      if (!params.encodings || params.encodings.length === 0) params.encodings = [{}];
      params.encodings[0].maxBitrate = this.opusMaxBitrate;
      await sender.setParameters(params);
    } catch (err) {
      this._log('opus cap not applied:', err?.message);
    }
  }

  /** The members whose published track I do not pull yet and may (step 5). */
  _pullsWanted(s) {
    const out = [];
    const now = Date.now();
    let soonest = 0;
    for (const [username, m] of this._room.members) {
      if (!m.sessionId || !m.trackName) continue;
      if (s && (s.pulls.has(username))) continue;
      const f = this._pullFail.get(pairKey(username, m.sessionId, m.trackName));
      if (f?.permanent) continue;
      // the slow tries only while the member is here and live
      if (f?.slow && m.state !== 'live') continue;
      if (f && f.retryAt > now) {
        soonest = soonest ? Math.min(soonest, f.retryAt) : f.retryAt;
        continue;
      }
      out.push({ username, sessionId: m.sessionId, trackName: m.trackName });
    }
    if (out.length === 0 && soonest && s) this._wakeAt0(soonest);
    return out;
  }

  _pullsNeeded(s) {
    return this._pullsWanted(s).slice(0, PULL_BATCH);
  }

  /**
   * The pulls the roster no longer backs (step 6), compared with the pull
   * I HOLD: a member gone, unpublished, or on another (sessionId,
   * trackName). A member reconnecting keeps its pull; during the restart
   * hold (step 12) so does one missing or with no session yet.
   */
  _closesNeeded(s) {
    const out = [];
    const hold = Date.now() < this._holdUntil;
    for (const [username, p] of s.pulls) {
      const m = this._room.members.get(username);
      if (!m) {
        if (!hold) out.push(username);
        continue;
      }
      if (m.state === 'reconnecting') continue;
      if (!m.sessionId) {
        if (!hold) out.push(username);
        continue;
      }
      if (!m.trackName || m.sessionId !== p.sessionId || m.trackName !== p.trackName) out.push(username);
    }
    return out.slice(0, PULL_BATCH);
  }

  /** Batched pull (step 5): map each mid before setRemoteDescription, answer whenever offered. */
  async _pull(s, list) {
    for (const t of list) s.pulls.set(t.username, { sessionId: t.sessionId, trackName: t.trackName, mid: null, transceiver: null, asking: true, bytes: 0, grewAt: 0 });
    const r = await s.queue.run(async () => {
      const reply = await this._req.request(CLIENT_EVENTS.SFU_PULL, { sessionId: s.sessionId, tracks: list.map((t) => ({ sessionId: t.sessionId, trackName: t.trackName })) });
      if (!this._alive(s) || !reply.ok) return reply;
      const fresh = [];
      for (const t of reply.tracks || []) {
        const want = list.find((x) => x.sessionId === t.sessionId && x.trackName === t.trackName && (!t.username || x.username === t.username));
        if (!want || !t.mid || t.errorCode) continue;
        s.byMid.set(String(t.mid), want.username);
        fresh.push(String(t.mid));
      }
      let reneg = null;
      if (reply.offer) {
        const pc = s.pc;
        try {
          await pc.setRemoteDescription(reply.offer);
          if (!this._alive(s)) return { superseded: true };
          for (const tx of pc.getTransceivers?.() || []) {
            const u = tx.mid !== null ? s.byMid.get(tx.mid) : null;
            const p = u ? s.pulls.get(u) : null;
            if (!p || p.transceiver || !fresh.includes(tx.mid)) continue;
            p.transceiver = tx;
            // an m-section that was receiving already (a mid closed by force
            // and kept) fires no ontrack: its track is this member's now
            if (!p.track && tx.receiver?.track) {
              p.track = tx.receiver.track;
              this._audio.add(u, p.track, { mid: tx.mid });
            }
          }
          await pc.setLocalDescription(await pc.createAnswer());
          this._noteBundle(s);
        } catch (err) {
          // the browser refused the SFU's offer: nothing of it is answered,
          // so its new mids are closed by force and the pulls asked again
          this._log('pull offer failed:', err?.message);
          await pc.setLocalDescription({ type: 'rollback' }).catch(() => {});
          return { ok: false, error: { code: 'local_error', retryable: true }, fresh };
        }
        if (!this._alive(s)) return { superseded: true };
        reneg = await this._renegotiate(s);
      }
      return { ...reply, fresh, reneg };
    });
    if (r.superseded || !this._alive(s)) {
      if (this.session === s) for (const t of list) if (s.pulls.get(t.username)?.asking) s.pulls.delete(t.username);
      return false;
    }
    if (!r.ok && r.error?.code === 'local_error') {
      for (const t of list) if (s.pulls.get(t.username)?.asking) s.pulls.delete(t.username);
      for (const mid of r.fresh || []) s.byMid.delete(mid);
      s.closeBacklog.push(...(r.fresh || []));
      this.stats.errors++;
      this._backoff(null);
      return false;
    }
    if (!r.ok && (r.error?.code === 'timeout' || (r.error?.code === 'cloudflare_error' && r.error?.cfCode === 'invalid_session_description'))) {
      // Cloudflare did not answer the pull in time: it may still have opened
      // the tracks with an offer this side never answers, and every later
      // pull of the session then answered 406 invalid_session_description
      // until a 410 about 20 s on (seen live 2026-11-26): a new session now
      this._log('pull', r.error.code, ': a new session');
      this.stats.errors++;
      this._closeSession(s, { leave: false });
      return true;
    }
    if (!r.ok) {
      for (const t of list) if (s.pulls.get(t.username)?.asking) s.pulls.delete(t.username);
      const kind = this._failed(s, 'pull', r);
      if (kind === 'fatal') for (const t of list) this._pullFail.set(pairKey(t.username, t.sessionId, t.trackName), { attempts: 0, retryAt: 0, permanent: true });
      return false;
    }
    this._ok();
    const forceClose = [];
    for (const t of list) {
      const res = (r.tracks || []).find((x) => x.sessionId === t.sessionId && x.trackName === t.trackName && (!x.username || x.username === t.username));
      const p = s.pulls.get(t.username);
      const key = pairKey(t.username, t.sessionId, t.trackName);
      if (res && res.mid && !res.errorCode && p) {
        p.mid = String(res.mid);
        p.asking = false;
        this._pullFail.delete(key);
        this.stats.pulls++;
        continue;
      }
      s.pulls.delete(t.username);
      const code = res?.errorCode || 'no_result';
      if (PULL_RETRY_CODES.has(code)) {
        const f = this._pullFail.get(key) || { attempts: 0, retryAt: 0, permanent: false };
        f.attempts++;
        // fast tries first, then slowly (never given up: _pullsWanted asks
        // again only while that member is live and publishing)
        f.slow = f.attempts >= PULL_RETRY_MAX;
        f.retryAt = Date.now() + (f.slow ? PULL_SLOW_RETRY_MS : PULL_RETRY_MS);
        f.permanent = false;
        this._pullFail.set(key, f);
        this._wakeAt0(f.retryAt);
      } else if (code === 'duplicate') {
        // this session pulls it already (a pull whose reply came too late
        // to be read): close the mid I do not use, then pull again once
        const m = /mid (\S+)/.exec(res?.errorDescription || '');
        const f = this._pullFail.get(key);
        if (m && !s.byMid.has(m[1]) && !f?.dupClosed) {
          forceClose.push(m[1]);
          this._pullFail.set(key, { attempts: 0, retryAt: 0, permanent: false, dupClosed: true });
        } else {
          this._pullFail.set(key, { attempts: 0, retryAt: 0, permanent: true });
        }
      } else {
        // not_in_room / own_track / blocked / too_many_pulls / no_result: until the roster changes
        this._pullFail.set(key, { attempts: 0, retryAt: 0, permanent: true });
      }
    }
    if (r.reneg && !r.reneg.ok) {
      // the SFU never got my answer: these pulls cannot flow; closed by force and asked again later
      const mids = r.fresh.filter((mid) => s.byMid.has(mid));
      for (const mid of mids) {
        const u = s.byMid.get(mid);
        s.byMid.delete(mid);
        if (u && s.pulls.get(u)?.mid === mid) {
          s.pulls.delete(u);
          this._audio.remove(u);
        }
      }
      forceClose.push(...mids);
      const kind = this._failed(s, 'renegotiate', r.reneg);
      if (kind === 'gone' || kind === 'pause') return false;
    }
    if (r.reneg?.ok) this._armConnectTimer(s);
    if (forceClose.length && this._alive(s)) await this._forceClose(s, forceClose);
    this._notify();
    return true;
  }

  /** My answer to the SFU's offer, retried on a retryable error (a few times). */
  async _renegotiate(s) {
    let reply = null;
    for (let i = 0; i < 3; i++) {
      reply = await this._req.request(CLIENT_EVENTS.SFU_RENEGOTIATE, { sessionId: s.sessionId, answer: sdpOf(s.pc.localDescription) });
      // a dropped socket: no wait here (the next socket's roster re-registers first)
      if (reply.ok || !this._alive(s) || classifyError(reply) !== 'retry' || reply.error?.code === 'disconnected') return reply;
      // eslint-disable-next-line no-await-in-loop
      await new Promise((res) => setTimeout(res, Math.max(reply.error?.retryAfterMs || 0, BACKOFF_MS[i])));
      if (!this._alive(s)) return reply;
    }
    return reply;
  }

  /**
   * Close pulls (step 6): negotiated (transceiver.stop(), my offer, the
   * SFU's answer); on any error roll back and close by force. The audio
   * goes at once. The pull on the BUNDLE-tag m-section (the first pull of a
   * member that started muted) is closed by force only and its transceiver
   * never stopped: rejecting that m-section takes the transport of every
   * other one down (live 2026-11-30: connectionState `new`, no audio either
   * way). The m-section stays, idle (Cloudflare never reuses that mid), so a
   * session holds at most one such.
   */
  async _close(s, usernames) {
    const items = [];
    for (const u of usernames) {
      const p = s.pulls.get(u);
      s.pulls.delete(u);
      this._audio.remove(u);
      if (!p?.mid) continue;
      if (s.byMid.get(p.mid) === u) s.byMid.delete(p.mid);
      items.push(p);
    }
    this._notify();
    const tag = this._bundleTag(s);
    const onTag = items.findIndex((p) => p.mid === tag);
    if (onTag >= 0) {
      // by force, as the loop's next step (after the negotiated ones here)
      s.closeBacklog.push(tag);
      items.splice(onTag, 1);
    }
    if (items.length === 0) return true;
    const mids = items.map((p) => p.mid);
    const r = await s.queue.run(async () => {
      const pc = s.pc;
      let offered = false;
      try {
        for (const p of items) {
          const tx = p.transceiver || (pc.getTransceivers?.() || []).find((x) => x.mid === p.mid);
          tx?.stop?.();
        }
        await pc.setLocalDescription(await pc.createOffer());
        offered = true;
      } catch (err) {
        this._log('close offer failed:', err?.message);
      }
      if (!this._alive(s)) return { superseded: true };
      if (offered) {
        const reply = await this._req.request(CLIENT_EVENTS.SFU_CLOSE, { sessionId: s.sessionId, mids, offer: sdpOf(pc.localDescription) });
        if (!this._alive(s)) return { superseded: true };
        if (reply.ok) {
          try {
            if (reply.answer) await pc.setRemoteDescription(reply.answer);
            return reply;
          } catch (err) {
            this._log('close answer failed:', err?.message);
          }
        } else if (classifyError(reply) === 'gone' || classifyError(reply) === 'pause' || classifyError(reply) === 'register') {
          return reply;
        }
        await pc.setLocalDescription({ type: 'rollback' }).catch(() => {});
      }
      return { forceNeeded: true };
    });
    if (r.superseded || !this._alive(s)) return false;
    if (r.forceNeeded) return this._forceClose(s, mids);
    if (!r.ok) {
      // gone: nothing left to close; else (my socket's registration, a
      // pause) by force once the session is mine again
      if (this._failed(s, 'close', r) !== 'gone') s.closeBacklog.push(...mids);
      return false;
    }
    this._ok();
    this.stats.closes += mids.length;
    return true;
  }

  async _forceClose(s, mids) {
    const r = await s.queue.run(() => this._req.request(CLIENT_EVENTS.SFU_CLOSE, { sessionId: s.sessionId, mids: mids.slice(0, PULL_BATCH), force: true }));
    if (r.superseded || !this._alive(s)) return false;
    if (!r.ok) {
      // retried when it may work later; otherwise the server closes what a
      // session it no longer holds pulled, and a live one keeps the stray
      // mid (silent: nothing maps it) until the session ends
      const kind = this._failed(s, 'close(force)', r);
      if (kind === 'retry' || kind === 'register' || kind === 'pause') s.closeBacklog.push(...mids);
      return false;
    }
    this._ok();
    this.stats.closes += mids.length;
    return true;
  }

  /**
   * Media drop recovery (step 9): away under 25 s, not 410'd and
   * published: an ICE restart on the same session (at most 2 tries, 6 s
   * each for connected); otherwise a new session (pushed again when
   * unmuted, everyone pulled again).
   */
  async _recover(s) {
    // Healed by itself meanwhile (a 5-12 s drop does; the recovery may have
    // waited for the signaling socket): connected and media flowing again
    if (this._healed(s)) {
      this._log('recover skipped: healed');
      s.recover = false;
      s.forced = false;
      s.downSince = null;
      s.iceTries = 0;
      return true;
    }
    const away = s.downSince === null ? 0 : Date.now() - s.downSince;
    // no transport left to restart ICE on (back to `new`, the bundle's
    // m-section rejected): a new session at once
    const noTransport = (s.connectedOnce && s.pc.connectionState === 'new') || this._bundleStopped(s);
    if (away < ICE_RESTART_MAX_AWAY_MS && !s.gone && s.published && !noTransport && s.iceTries < ICE_RESTART_TRIES) {
      s.iceTries++;
      this.stats.iceRestarts++;
      const t0 = Date.now();
      const r = await s.queue.run(async () => {
        const pc = s.pc;
        try {
          pc.restartIce?.();
          await pc.setLocalDescription(await pc.createOffer({ iceRestart: true }));
        } catch (err) {
          return { ok: false, error: { code: 'local_error', retryable: false } };
        }
        if (!this._alive(s)) return { superseded: true };
        const reply = await this._req.request(CLIENT_EVENTS.SFU_ICE_RESTART, { sessionId: s.sessionId, offer: sdpOf(pc.localDescription) });
        if (!this._alive(s)) return { superseded: true };
        if (!reply.ok) {
          await pc.setLocalDescription({ type: 'rollback' }).catch(() => {});
          return reply;
        }
        try {
          await pc.setRemoteDescription(reply.answer);
        } catch (err) {
          await pc.setLocalDescription({ type: 'rollback' }).catch(() => {});
          return { ok: false, error: { code: 'local_error', retryable: false } };
        }
        if (!this._alive(s)) return { superseded: true };
        const up = await this._waitConnected(s, ICE_RESTART_CONNECT_MS);
        return { ok: true, up };
      });
      if (r.superseded || !this._alive(s)) return false;
      if (!r.ok) {
        const code = r.error?.code;
        if (code === 'no_local_track') {
          this._closeSession(s, { leave: false });
          return true;
        }
        const kind = this._failed(s, 'iceRestart', r);
        if (kind === 'gone' || kind === 'pause' || kind === 'register') return false;
        return true; // the next try, or a new session after the last
      }
      this._ok();
      if (r.up) {
        this._log('ICE restart connected in', Date.now() - t0, 'ms');
        // media gets STALL_MS on the new path before the detector judges it
        const now = Date.now();
        for (const p of s.pulls.values()) if (p.grewAt) p.grewAt = now;
        s.recover = false;
        s.forced = false;
        s.downSince = null;
        s.iceTries = 0;
      }
      return true;
    }
    this._log('recover with a new session', { away, gone: s.gone, published: !!s.published, tries: s.iceTries });
    this._closeSession(s, { leave: false });
    return true;
  }

  /**
   * A pulled track received bytes again after the drop began (the stall
   * detector's samples, taken in every state): the path works again, even
   * while ICE still says disconnected for a moment.
   */
  _healed(s) {
    if (s.downSince === null || s.pc.connectionState === 'failed' || s.pc.connectionState === 'closed') return false;
    const now = Date.now();
    for (const p of s.pulls.values()) {
      if (p.grewAt && p.grewAt > s.downSince + STALL_MS && now - p.grewAt < STALL_MS) return true;
    }
    return false;
  }

  /**
   * Connected again within `ms`? A connection that says connected already
   * (a forced restart: the stall detector or the network-up event) is not
   * waited on: its state never changes, and the stall detector checks the
   * media again. ICE alone is not enough (_isUp): DTLS must be up too.
   */
  _waitConnected(s, ms) {
    const pc = s.pc;
    const isUp = () => this._isUp(pc);
    if (isUp()) return Promise.resolve(true);
    return new Promise((resolve) => {
      const done = (v) => {
        s.waitConnected = null;
        this._clearTimer(s, 'iceWait');
        resolve(v);
      };
      s.waitConnected = (v = true) => done(v);
      this._setTimer(s, 'iceWait', ms, () => done(isUp()));
    });
  }

  /**
   * The downlink stall detector (step 10): connected, pulling at least one
   * track, and every pulled track that has received bytes received nothing
   * for 2 s: recover (an ICE restart though ICE says connected), at most
   * once per 10 s. It also watches a connection whose transport went away
   * under it (_lostTransport), and a rejected bundle m-section recovers at
   * the next sample.
   */
  _startStallWatch(s) {
    if (s.stall.timer) return;
    s.stall.timer = setInterval(() => this._sampleStall(s), STALL_SAMPLE_MS);
    s.timers.add(s.stall.timer);
  }

  async _sampleStall(s) {
    if (this.session !== s || !s.pc.getStats || s.sampling) return;
    const pc = s.pc;
    if (pc.signalingState === 'closed') return;
    if (!s.recover && this._bundleStopped(s)) {
      this._requestRecover(s, 'the bundle m-section was rejected', { force: true });
      return;
    }
    s.sampling = true;
    let report = null;
    try {
      report = await pc.getStats();
    } catch (err) {
      report = null;
    } finally {
      s.sampling = false;
    }
    if (!report || this.session !== s) return;
    const bytesByMid = new Map();
    report.forEach((st) => {
      if (st.type !== 'inbound-rtp' || st.kind !== 'audio' || st.mid === undefined) return;
      // Chrome may keep a tiny extra stream on a mid that survived a close: the biggest counts
      const prev = bytesByMid.get(String(st.mid)) || 0;
      bytesByMid.set(String(st.mid), Math.max(prev, st.bytesReceived || 0));
    });
    const now = Date.now();
    let watched = 0;
    let stalled = 0;
    for (const [username, p] of s.pulls) {
      if (!p.mid) continue;
      const b = bytesByMid.get(p.mid) || 0;
      if (b > p.bytes) {
        p.bytes = b;
        p.grewAt = now;
      }
      const m = this._room.members.get(username);
      if (!p.grewAt || m?.state === 'reconnecting') continue;
      watched++;
      if (now - p.grewAt >= STALL_MS) stalled++;
    }
    // the bytes are watched in every state (a recovery that waited may find
    // the media flowing again: _healed); a stall counts only while connected
    const up = this._isUp(pc) || this._lostTransport(s);
    if (up && !s.recover && watched > 0 && stalled === watched && now - s.stall.lastAt >= STALL_COOLDOWN_MS) {
      s.stall.lastAt = now;
      this.stats.stalls++;
      if (s.downSince === null) s.downSince = now - STALL_MS;
      this._requestRecover(s, 'downlink stall', { force: true });
    }
  }

  /** Inbound bytes per pulled member (tests and the live harness): {username: bytes}. */
  pulledBytes() {
    const out = {};
    for (const [u, p] of this.session?.pulls || []) out[u] = p.bytes;
    return out;
  }

  // ------------------------------------------------------------ teardown

  /**
   * End a session now: its queue, its PeerConnection, its audio. A step the loop is in for it (waiting for a reply, or in a WebRTC
   * promise that never settles once the connection is closed) is abandoned
   * by the queue's drop, so the loop is free for the next session at once.
   */
  _closeSession(s, { leave }) {
    if (leave && s.socketId && s.socketId === this._sock()) {
      // best effort, never awaited
      this._req.request(CLIENT_EVENTS.SFU_LEAVE, { sessionId: s.sessionId });
    }
    s.queue.drop();
    // an ICE restart waiting for connected (the abandoned job): its timer
    // goes below, so nothing else would end it
    const waiter = s.waitConnected;
    s.waitConnected = null;
    waiter?.(false);
    for (const t of s.timers) {
      clearTimeout(t);
      clearInterval(t);
    }
    s.timers.clear();
    try {
      s.pc.ontrack = null;
      s.pc.onconnectionstatechange = null;
      s.pc.oniceconnectionstatechange = null;
      closePc(s.pc);
    } catch (err) { /* closed already */ }
    for (const u of s.pulls.keys()) this._audio.remove(u);
    s.pulls.clear();
    s.byMid.clear();
    if (this.session === s) {
      this.session = null;
      // its pull failures go with it (a listener with only a refused pair
      // would otherwise never make a new session: _needsSession)
      this._pullFail.clear();
      this._notify();
      if (this._running) this._kick();
    }
  }

  // ------------------------------------------------------------ the page's network events

  _listen() {
    const w = this._win;
    if (!w || this._listeners || typeof w.addEventListener !== 'function') return;
    this._listeners = {
      offline: () => { this._offlineAt = Date.now(); },
      online: () => {
        // the OS says the network is back: recover now (step 9), not after ICE notices
        const s = this.session;
        const since = this._offlineAt;
        this._offlineAt = null;
        if (!s) return this._kick();
        if (s.downSince === null) s.downSince = since ?? Date.now();
        this._requestRecover(s, 'online', { force: true });
        return undefined;
      },
      pagehide: () => {
        // the page goes away (step 13): the room drops my track now, and
        // nothing new is made while it unloads
        this._hidden = true;
        if (this.session) this._closeSession(this.session, { leave: true });
      },
      pageshow: () => {
        this._hidden = false;
        this._kick();
      },
    };
    for (const [ev, fn] of Object.entries(this._listeners)) w.addEventListener(ev, fn);
  }

  _unlisten() {
    const w = this._win;
    if (!w || !this._listeners) return;
    for (const [ev, fn] of Object.entries(this._listeners)) w.removeEventListener(ev, fn);
    this._listeners = null;
  }
}
