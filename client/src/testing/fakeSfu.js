/**
 * Test fakes for the SFU transport (voice/sfu/): a scripted server that
 * answers every sfu* request the way server/socket/sfuHandlers.js does
 * (or as a test scripts it), the socket between them, and a fake
 * RTCPeerConnection that assigns mids, creates a receiving transceiver for
 * each mid an SFU offer names (firing ontrack inside setRemoteDescription,
 * as a browser does) and reports inbound bytes per mid from getStats. As in
 * a max-bundle browser the first m-section of the BUNDLE group (the tag)
 * carries the transport of all: an SDP exchange that rejects it (its
 * transceiver stopped) kills the fake's transport (`dead`: `connecting`,
 * then `new` for good, no more bytes; live with Cloudflare 2026-11-30).
 * And as in a browser, a promise still pending when the connection closes
 * NEVER settles (Chromium 156, measured 2026-11-30; pcLife.js). A test holds
 * an operation pending with `FakeSfuPC.hold(name)` (the next call of it, on
 * any connection) and lets it go on with the returned `release()`;
 * `settleLate()` settles it even after a close (a browser that does).
 */
import { vi } from 'vitest';

let pcSeq = 0;

export class FakeSender {
  constructor(track, pc = null) {
    this.track = track;
    this.pc = pc;
    this.params = { encodings: [{}] };
  }
  replaceTrack(t) {
    const doIt = () => {
      if (this.failReplace) throw new Error('replaceTrack refused (scripted)');
      this.track = t;
    };
    return this.pc ? this.pc.op('replaceTrack', doIt) : (async () => doIt())();
  }
  getParameters() { return JSON.parse(JSON.stringify(this.params)); }
  async setParameters(p) { this.params = p; }
}

export class FakeSfuPC {
  constructor(config) {
    this.id = ++pcSeq;
    this.config = config;
    this.connectionState = 'new';
    this.iceConnectionState = 'new';
    this.signalingState = 'stable';
    this.localDescription = null;
    this.remoteDescription = null;
    this.transceivers = [];
    this.nextMid = 0;
    this.bytes = {}; // mid -> inbound bytes (tests move them)
    this.dead = false; // the bundle's m-section was rejected: no transport
    this.order = []; // the m-sections' mids
    this.stableLocal = null; // the last negotiated local description (a rollback goes back to it)
    this.log = []; // what happened, in order
    this.restarts = 0;
    this.offerOpts = [];
    FakeSfuPC.all.push(this);
  }
  /**
   * One operation of the connection: `body` runs now (or, held, when it is
   * released) and its outcome comes a microtask later, unless the
   * connection closed first: then never. Called on a closed connection it
   * rejects, as the spec's operations do.
   */
  op(name, body) {
    if (this.signalingState === 'closed') return Promise.reject(new Error(`${name} on a closed connection`));
    return new Promise((resolve, reject) => {
      const run = (late) => {
        const closed = this.signalingState === 'closed';
        if (closed && !late) return;
        let out;
        let err = null;
        try { out = body(); } catch (e) { err = e; }
        if (closed) this.signalingState = 'closed'; // a late settlement reopens nothing
        Promise.resolve().then(() => {
          if (this.signalingState === 'closed' && !late) return;
          if (err) reject(err);
          else resolve(out);
        });
      };
      const held = FakeSfuPC.holds.find((h) => h.name === name && !h.taken);
      if (!held) {
        run(false);
        return;
      }
      held.taken = true;
      held.pc = this;
      held.run = run;
      held.reject = reject;
    });
  }
  addTransceiver(track, init = {}) {
    const tx = { mid: null, direction: init.direction, sender: new FakeSender(track, this), receiver: { track: null }, stopped: false, stop() { this.stopped = true; this.direction = 'stopped'; } };
    this.transceivers.push(tx);
    this.log.push(['addTransceiver', init.direction]);
    return tx;
  }
  getTransceivers() { return this.transceivers; }
  /** The m-sections, in the order they were negotiated (not the transceivers'), and the BUNDLE line (rejected ones are not in it). */
  sdpBody() {
    const sections = this.transceivers.filter((x) => x.mid !== null);
    for (const x of sections) if (!this.order.includes(x.mid)) this.order.push(x.mid);
    sections.sort((a, b) => this.order.indexOf(a.mid) - this.order.indexOf(b.mid));
    const live = sections.filter((x) => !x.stopped);
    const group = live.length ? `\r\na=group:BUNDLE ${live.map((x) => x.mid).join(' ')}` : '';
    return `${group}${sections.map((x) => `\r\nm=audio ${x.stopped ? 0 : 9}\r\na=mid:${x.mid}`).join('')}`;
  }
  /** m-sections in the local description: what "SDP stays bounded" counts. */
  get mLines() { return (this.localDescription?.sdp.match(/^m=audio/gm) || []).length; }
  /** An offer / answer exchange completed. */
  negotiated() {
    const tag = /a=group:BUNDLE (\S+)/.exec(this.stableLocal?.sdp || '')?.[1] ?? null;
    let tagRejected = false;
    for (const tx of this.transceivers) {
      if (!tx.stopped) continue;
      tx.currentDirection = 'stopped';
      if (tx.mid === tag) tagRejected = true;
    }
    this.stableLocal = this.localDescription;
    if (!tagRejected || this.dead) return;
    this.setState('connecting');
    this.setState('new');
    this.dead = true;
    this.frozen = { ...this.bytes };
  }
  // the mesh's calls (VoiceChatManager), so one fake serves both transports
  addTrack(track) {
    const sender = new FakeSender(track, this);
    (this.senders ||= []).push(sender);
    this.log.push(['addTrack']);
    return sender;
  }
  getSenders() { return this.senders || []; }
  async addIceCandidate() {}
  getConfiguration() { return { ...this.config }; }
  setConfiguration(c) { this.config = c; }
  createOffer(opts = {}) {
    return this.op('createOffer', () => this._createOffer(opts));
  }
  createAnswer() {
    return this.op('createAnswer', () => ({ type: 'answer', sdp: `v=0 answer pc${this.id}${this.sdpBody()}` }));
  }
  setLocalDescription(d) {
    return this.op(d.type === 'rollback' ? 'rollback' : 'setLocalDescription', () => this._setLocal(d));
  }
  setRemoteDescription(d) {
    return this.op('setRemoteDescription', () => this._setRemote(d));
  }
  _createOffer(opts) {
    this.offerOpts.push(opts);
    for (const tx of this.transceivers) if (tx.mid === null) tx.mid = String(this.nextMid++);
    return { type: 'offer', sdp: `v=0 offer pc${this.id}${opts.iceRestart ? ' iceRestart' : ''}${this.sdpBody()}` };
  }
  _setLocal(d) {
    this.log.push(['setLocal', d.type]);
    if (d.type === 'rollback') {
      this.signalingState = 'stable';
      this.localDescription = this.stableLocal;
      // an m-section never negotiated loses its mid again
      this.order = [...(this.stableLocal?.sdp || '').matchAll(/a=mid:(\S+)/g)].map((m) => m[1]);
      for (const tx of this.transceivers) if (!this.order.includes(tx.mid)) tx.mid = null;
      return;
    }
    this.localDescription = d;
    this.signalingState = d.type === 'offer' ? 'have-local-offer' : 'stable';
    if (d.type === 'answer') this.negotiated();
  }
  _setRemote(d) {
    if (FakeSfuPC.failRemote) {
      FakeSfuPC.failRemote = false;
      throw new Error('setRemoteDescription failed (scripted)');
    }
    this.log.push(['setRemote', d.type]);
    this.remoteDescription = d;
    this.signalingState = d.type === 'offer' ? 'have-remote-offer' : 'stable';
    if (d.type === 'answer') {
      // an answer that rejects m-sections (`reject=<mid>,<mid>`) stops their transceivers
      const reject = /reject=([0-9,]+)/.exec(d.sdp || '')?.[1].split(',') || [];
      for (const tx of this.transceivers) if (reject.includes(tx.mid)) tx.stop();
      this.negotiated();
    }
    const m = /mids=([0-9,]+)/.exec(d.sdp || '');
    if (d.type === 'offer' && m) {
      for (const mid of m[1].split(',')) {
        let tx = this.transceivers.find((x) => x.mid === mid && !x.stopped);
        if (tx) continue;
        // a reused mid takes the rejected m-section's place
        this.transceivers = this.transceivers.filter((x) => x.mid !== mid);
        const track = { kind: 'audio', id: `remote-${this.id}-${mid}-${Math.random().toString(36).slice(2, 6)}` };
        tx = { mid, direction: 'recvonly', sender: new FakeSender(null, this), receiver: { track }, stopped: false, stop() { this.stopped = true; this.direction = 'stopped'; } };
        this.transceivers.push(tx);
        this.ontrack?.({ transceiver: tx, track, streams: [] });
      }
    }
  }
  restartIce() { this.restarts++; }
  async getStats() {
    const out = new Map();
    for (const [mid, bytes] of Object.entries(this.dead ? this.frozen : this.bytes)) out.set(`in-${mid}`, { type: 'inbound-rtp', kind: 'audio', mid, bytesReceived: bytes });
    return out;
  }
  /** Move the connection (both state machines, or ICE's to `ice`) and fire the handlers. */
  setState(state, ice = state) {
    if (this.dead) return;
    this.connectionState = state;
    this.iceConnectionState = ice;
    this.onconnectionstatechange?.();
    this.oniceconnectionstatechange?.();
  }
  close() {
    this.signalingState = 'closed';
    this.connectionState = 'closed';
    this.log.push(['close']);
  }
}
FakeSfuPC.all = [];
FakeSfuPC.failRemote = false;
FakeSfuPC.holds = [];
FakeSfuPC.reset = () => { FakeSfuPC.all = []; FakeSfuPC.failRemote = false; FakeSfuPC.holds = []; };
/**
 * Hold the next `name` operation ('createOffer', 'createAnswer',
 * 'setLocalDescription', 'rollback', 'setRemoteDescription',
 * 'replaceTrack') of any connection.
 * @returns {{taken: boolean, pc: Object, release: Function, settleLate: (err?: Error) => void}}
 */
FakeSfuPC.hold = (name) => {
  const h = {
    name,
    taken: false,
    release: () => h.run(false),
    settleLate: (err = null) => (err ? h.reject(err) : h.run(true)),
  };
  FakeSfuPC.holds.push(h);
  return h;
};

/**
 * A scripted server and the socket the transport talks through.
 * `server.script(event, fn)`: fn(data, defaults) -> the reply fields, or
 * {ok: false, error} / null (no reply at all: the request hangs).
 */
export function createFakeSfuServer({ socketId = 'sock-1' } = {}) {
  const server = {
    requests: [],
    scripts: new Map(),
    onceScripts: new Map(),
    sessions: 0,
    midSeq: 100,
    reuseMids: false, // true: as Cloudflare, a pull takes the mid of a NEGOTIATED close (never a forced one's)
    freeMids: [],
    held: [],
    members: new Map(), // sessionId -> username (who published what, for pull replies)
    transport: null,
    socket: null,
    autoReply: true,
  };
  const socket = {
    id: socketId,
    isConnected: true,
    emit: vi.fn((event, data) => {
      server.requests.push({ event, data, at: Date.now() });
      const reply = server.answer(event, data);
      if (reply === null) {
        server.held.push({ event, data });
        return;
      }
      Promise.resolve().then(() => server.transport?.onReply(reply));
    }),
  };
  server.socket = socket;

  const err = (code, extra = {}) => ({ code, retryable: false, retryAfterMs: null, status: null, cfCode: null, ...extra });
  server.err = err;

  server.defaults = (event, data) => {
    switch (event) {
      case 'sfuSession': {
        server.sessions++;
        return { sessionId: `sess${server.sessions}`, sessionToken: `tok${server.sessions}` };
      }
      case 'sfuPush':
        return { answer: { type: 'answer', sdp: 'v=0 push answer' }, tracks: [{ mid: data.mid, trackName: data.trackName, errorCode: null, errorDescription: null }] };
      case 'sfuPull': {
        const tracks = data.tracks.map((t) => ({ username: server.members.get(t.sessionId) ?? null, sessionId: t.sessionId, trackName: t.trackName, mid: server.freeMids.shift() ?? String(server.midSeq++), errorCode: null, errorDescription: null }));
        const mids = tracks.map((t) => t.mid).join(',');
        return { requiresImmediateRenegotiation: true, offer: { type: 'offer', sdp: `v=0 sfu offer mids=${mids}` }, tracks };
      }
      case 'sfuRenegotiate': return {};
      case 'sfuClose':
        if (server.reuseMids && !data.force) server.freeMids.push(...data.mids);
        return { answer: data.force ? null : { type: 'answer', sdp: 'v=0 close answer' }, tracks: data.mids.map((mid) => ({ mid, trackName: null, errorCode: null, errorDescription: null })) };
      case 'sfuIceRestart': return { answer: { type: 'answer', sdp: 'v=0 ice answer' }, tracks: [] };
      case 'sfuResume': return {};
      case 'sfuLeave': return {};
      default: return {};
    }
  };

  server.answer = (event, data) => {
    const op = event.replace(/^sfu/, '').replace(/^./, (c) => c.toLowerCase());
    const base = { requestId: data.requestId, op, sessionId: data.sessionId ?? null };
    const once = server.onceScripts.get(event);
    let fields;
    if (once && once.length) {
      fields = once.shift()(data, () => server.defaults(event, data));
    } else if (server.scripts.has(event)) {
      fields = server.scripts.get(event)(data, () => server.defaults(event, data));
    } else if (!server.autoReply) {
      return null;
    } else {
      fields = server.defaults(event, data);
    }
    if (fields === null) return null;
    if (fields && fields.ok === false) return { ...base, ok: false, error: fields.error };
    return { ...base, ok: true, ...fields };
  };

  /** Answer the next `event` request with `fn` (once). */
  server.once = (event, fn) => {
    if (!server.onceScripts.has(event)) server.onceScripts.set(event, []);
    server.onceScripts.get(event).push(fn);
  };
  server.script = (event, fn) => server.scripts.set(event, fn);
  server.fail = (event, code, extra) => server.once(event, () => ({ ok: false, error: err(code, extra) }));
  server.sent = (event) => server.requests.filter((r) => r.event === event);
  server.last = (event) => server.sent(event).at(-1);
  /** Send a held request's reply now (by default its default reply). */
  server.release = (i = 0, fields = null) => {
    const h = server.held.splice(i, 1)[0];
    const reply = fields ?? server.defaults(h.event, h.data);
    const op = h.event.replace(/^sfu/, '').replace(/^./, (c) => c.toLowerCase());
    server.transport?.onReply({ requestId: h.data.requestId, op, ok: true, sessionId: h.data.sessionId ?? null, ...reply });
  };

  /** A roster for the transport ({username, sessionId, trackName, state}[]). */
  server.roster = (members, { status = 'admitted', bootId = 'boot1', rev = 1, self = null, cap = 100, tournamentId = 't1', gameId = null } = {}) => {
    for (const m of members) if (m.sessionId) server.members.set(m.sessionId, m.username);
    return { tournamentId, ...(gameId ? { gameId } : {}), bootId, rev, status, cap, graceMs: 38000, self, members: members.map((m) => ({ username: m.username, sessionId: m.sessionId ?? null, trackName: m.trackName ?? null, state: m.state || 'live' })) };
  };
  server.member = (event, m, { rev, bootId = 'boot1', tournamentId = 't1', gameId = null } = {}) => {
    if (m.sessionId) server.members.set(m.sessionId, m.username);
    return { tournamentId, ...(gameId ? { gameId } : {}), bootId, rev, event, member: { username: m.username, sessionId: m.sessionId ?? null, trackName: m.trackName ?? null, state: m.state || 'live' } };
  };
  return server;
}
