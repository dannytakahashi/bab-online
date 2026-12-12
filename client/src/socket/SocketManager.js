/**
 * Socket.IO connection manager with listener tracking.
 *
 * Provides centralized socket management with:
 * - Listener tracking for proper cleanup
 * - Game-specific listener cleanup between games
 * - Connection state management
 * - The iOS Safari background check (ping first, reconnect only if dead)
 */

import { CLIENT_EVENTS, SERVER_EVENTS } from '../constants/events.js';
import { safeSessionStorage } from '../utils/safeStorage.js';

// A background longer than this pings the socket on return
export const BACKGROUND_PROBE_AFTER_MS = 5000;
// No answer to that ping within this long: force a reconnect
export const PROBE_TIMEOUT_MS = 3000;

// The emit gate (_send): at most this many held for the restore, each for
// at most this long (an older click is stale: dropped with a notice)
export const HOLD_MAX = 20;
export const HOLD_MAX_MS = 30000;

/**
 * Emits that never wait for the session: auth itself, the hello, snapshot
 * pings (answered either way), voice signaling (live only: a held offer
 * is useless) and client error reports (telemetry/clientErrors.js keeps its
 * own buffer and waits FLUSH_DELAY_MS after a connect for the restore; a
 * held one would take a chat line's HOLD_MAX slot, and the server takes one
 * from a socket with no session).
 */
export const SESSIONLESS_EVENTS = new Set([
  CLIENT_EVENTS.SIGN_IN, CLIENT_EVENTS.SIGN_UP, CLIENT_EVENTS.RESTORE_SESSION, CLIENT_EVENTS.CLIENT_HELLO,
  CLIENT_EVENTS.REQUEST_SNAPSHOT, CLIENT_EVENTS.VOICE_OFFER, CLIENT_EVENTS.VOICE_ANSWER,
  CLIENT_EVENTS.VOICE_ICE_CANDIDATE, CLIENT_EVENTS.GET_VOICE_ICE_SERVERS, CLIENT_EVENTS.CLIENT_ERROR,
  // the SFU room's requests (voice/sfu/): live only, each times out on its own
  CLIENT_EVENTS.SFU_SESSION, CLIENT_EVENTS.SFU_PUSH, CLIENT_EVENTS.SFU_PULL, CLIENT_EVENTS.SFU_RENEGOTIATE,
  CLIENT_EVENTS.SFU_CLOSE, CLIENT_EVENTS.SFU_ICE_RESTART, CLIENT_EVENTS.SFU_RESUME, CLIENT_EVENTS.SFU_LEAVE,
  // Same room (voice/sameRoom.js): live only, a held mark would land late
  CLIENT_EVENTS.GET_VOICE_SAME_ROOM, CLIENT_EVENTS.SET_VOICE_SAME_ROOM,
]);

/**
 * Emits refused (false, no notice: the caller says it) rather than held
 * while the session is not restored: my bid and play (MyAction: a held one
 * would land after the rejoin's snapshot, maybe for a turn gone) and admin
 * requests (adminApi times them out, and one sent from an anonymous socket
 * was answered 'forbidden', which closed the panel and its reset link).
 */
export const REFUSED_WHILE_RESTORING = new Set([
  CLIENT_EVENTS.PLAY_CARD, CLIENT_EVENTS.PLAYER_BID, CLIENT_EVENTS.ADMIN_REQUEST,
]);

/**
 * Emits that need this socket seated at its table: after a reconnect they
 * wait for the rejoin's answer too (ClientSession), since the server
 * resolves the sender by socket id and its rejoinGame seats the new socket
 * only after an awaited auth check. A failed rejoin drops them.
 */
export const TABLE_EVENTS = new Set([
  CLIENT_EVENTS.CHAT_MESSAGE, CLIENT_EVENTS.DRAW, CLIENT_EVENTS.FORCE_RESIGN,
]);

/** Why an emit was refused: the connection gave up, or HOLD_MAX are already waiting. */
export const REFUSAL = Object.freeze({ OFFLINE: 'offline', FULL: 'full' });

/** Chat events (a refusal keeps the draft; its notice says the message was not sent). */
export const CHAT_EVENTS = new Set([
  CLIENT_EVENTS.CHAT_MESSAGE, CLIENT_EVENTS.MAIN_ROOM_CHAT, CLIENT_EVENTS.LOBBY_CHAT, CLIENT_EVENTS.TOURNAMENT_CHAT,
]);

// Connection states
export const CONNECTION_STATE = {
  DISCONNECTED: 'disconnected',
  CONNECTING: 'connecting',
  CONNECTED: 'connected',
  RECONNECTING: 'reconnecting',
};

/**
 * Socket manager with listener lifecycle management.
 */
export class SocketManager {
  /**
   * @param {Object} socket - Socket.IO socket instance (or null for testing)
   */
  constructor(socket = null) {
    this._socket = socket;
    this._state = CONNECTION_STATE.DISCONNECTED;
    this._gameId = null;

    // Track listeners by category for cleanup
    this._globalListeners = new Map(); // Persist across games
    this._gameListeners = new Map(); // Cleanup between games
    this._stateListeners = new Set(); // Connection state listeners

    // iOS Safari background/foreground reconnection
    this._hiddenAt = null;
    this._isForceReconnecting = false;
    this._probe = null;
    this._probeSeq = 0;
    // Parked (another tab took the session: sessionSuperseded): no ping
    // after a background and no forced reconnect, which would restore the
    // session here and take it back without the player asking
    this._parked = false;

    // The seq gate (state/SeqGate.js): every listener registered here runs
    // through it, so sequenced events apply in seq order. One handler per
    // event (eventHandlerMap.test.js), so per listener is per event
    this._gate = null;
    this._wrapped = new Map(); // callback -> the socket listener
  }

  /**
   * Route every listener registered from now on through a seq gate
   * ({admit(event, data, apply)}).
   * @param {Object|null} gate
   */
  setGate(gate) {
    this._gate = gate;
  }

  /**
   * Get underlying socket instance.
   */
  get socket() {
    return this._socket;
  }

  /**
   * Get socket ID.
   */
  get id() {
    return this._socket?.id || null;
  }

  /** Park / unpark (ui/components/SupersededNotice.js: Use here unparks first). */
  setParked(parked) {
    this._parked = Boolean(parked);
    if (this._parked) this._cancelProbe();
  }

  get isParked() {
    return this._parked;
  }

  /**
   * Get connection state.
   */
  get state() {
    return this._state;
  }

  /**
   * Check if connected.
   */
  get isConnected() {
    return this._state === CONNECTION_STATE.CONNECTED;
  }

  /**
   * Get stored game ID.
   */
  get gameId() {
    return this._gameId || safeSessionStorage().getItem('gameId');
  }

  /**
   * Get stored username.
   */
  get username() {
    return safeSessionStorage().getItem('username');
  }

  // ============================================
  // Connection Management
  // ============================================

  /**
   * Initialize socket with connection handlers.
   * @param {Object} socket - Socket.IO socket instance
   */
  initialize(socket) {
    this._socket = socket;
    this._installEmitGate(socket);
    // The socket may have connected before the app initialized (the
    // connect event has fired already): start from its real state
    if (socket?.connected) {
      this._state = CONNECTION_STATE.CONNECTED;
    }
    this._setupConnectionHandlers();
  }

  /**
   * Set up built-in connection handlers.
   */
  _setupConnectionHandlers() {
    if (!this._socket) return;

    // Rejoining is the client session's job (state/ClientSession.js): on
    // every connect it restores the session first, then rejoins once
    this._socket.on(SERVER_EVENTS.CONNECT, () => {
      this._cancelProbe();
      this._setState(CONNECTION_STATE.CONNECTED);
    });

    this._socket.on(SERVER_EVENTS.DISCONNECT, (reason) => {
      this._cancelProbe();
      this._setState(CONNECTION_STATE.DISCONNECTED);
      this._emitStateChange('disconnect', { reason });
    });

    // Socket.IO v3+ emits reconnection events on the Manager (socket.io),
    // not on the Socket, so listeners on the Socket never fire
    const ioManager = this._socket.io;
    if (ioManager) {
      ioManager.on(SERVER_EVENTS.RECONNECT_ATTEMPT, (attemptNumber) => {
        this._setState(CONNECTION_STATE.RECONNECTING);
        this._emitStateChange('reconnecting', { attempt: attemptNumber });
      });

      ioManager.on(SERVER_EVENTS.RECONNECT_FAILED, () => {
        this._setState(CONNECTION_STATE.DISCONNECTED);
        this.clearGameId();
        this._emitStateChange('reconnectFailed');
      });
    }

    this._setupVisibilityHandler();
  }

  /**
   * Set connection state and notify listeners.
   */
  _setState(state) {
    const oldState = this._state;
    this._state = state;
    this._emitStateChange('stateChanged', { oldState, newState: state });
  }

  /**
   * Emit state change to listeners.
   */
  _emitStateChange(event, data = {}) {
    this._stateListeners.forEach((callback) => {
      try {
        callback(event, data);
      } catch (err) {
        console.error('Error in state listener:', err);
      }
    });
  }

  /**
   * Set up visibility change handler for iOS Safari background/foreground.
   *
   * iOS kills WebSocket connections when Safari is backgrounded, but
   * Socket.IO's frozen heartbeat timer doesn't detect it immediately. After
   * a background of more than 5 s the socket is pinged first (requestSnapshot
   * with a fresh requestId: every socket gets a stateSnapshot back, in or out
   * of a game), and only a ping with no answer within PROBE_TIMEOUT_MS forces
   * a clean disconnect/reconnect (which the client session then resumes).
   */
  _setupVisibilityHandler() {
    if (typeof document === 'undefined') return;

    document.addEventListener('visibilitychange', () => {
      if (document.hidden) {
        this._hiddenAt = Date.now();
      } else {
        if (!this._hiddenAt) return;

        const hiddenDuration = Date.now() - this._hiddenAt;
        this._hiddenAt = null;

        if (hiddenDuration > BACKGROUND_PROBE_AFTER_MS) {
          this.probeConnection();
        }
      }
    });
  }

  /**
   * Ping the server over this socket; force a reconnect only when it does
   * not answer. A socket that already knows it is down is left to
   * Socket.IO's own reconnection.
   * @returns {boolean} whether a ping went out
   */
  probeConnection(timeoutMs = PROBE_TIMEOUT_MS) {
    if (!this._socket || this._probe || this._isForceReconnecting || this._parked) return false;
    if (this._socket.connected === false) return false;

    const requestId = `ping-${Date.now().toString(36)}-${++this._probeSeq}`;
    const onReply = (data) => {
      if (data?.requestId !== requestId) return;
      this._finishProbe(true);
    };
    const timer = setTimeout(() => this._finishProbe(false), timeoutMs);
    this._probe = { requestId, onReply, timer };
    this._socket.on(SERVER_EVENTS.STATE_SNAPSHOT, onReply);
    this._socket.emit(CLIENT_EVENTS.REQUEST_SNAPSHOT, { requestId, customPics: false, log: false });
    return true;
  }

  _finishProbe(alive) {
    if (!this._probe) return;
    this._cancelProbe();
    if (!alive) {
      console.log('Ping after background got no answer: forcing a reconnect');
      this._forceReconnect();
    }
  }

  _cancelProbe() {
    const probe = this._probe;
    if (!probe) return;
    clearTimeout(probe.timer);
    this._socket?.off(SERVER_EVENTS.STATE_SNAPSHOT, probe.onReply);
    this._probe = null;
  }

  /**
   * Force a clean disconnect/reconnect cycle; the next connect is resumed
   * by the client session (restoreSession, then rejoin/re-enter).
   */
  /** A dead-looking connection (an unanswered ack resync): reconnect cleanly. */
  forceReconnect() {
    if (!this._socket || this._parked) return;
    this._forceReconnect();
  }

  _forceReconnect() {
    if (this._isForceReconnecting) return;
    this._isForceReconnecting = true;

    console.log('Force reconnecting after background (iOS Safari workaround)');
    this._socket.disconnect();

    setTimeout(() => {
      this._socket.connect();
      this._isForceReconnecting = false;
    }, 100);
  }

  // ============================================
  // Game ID Management
  // ============================================

  /**
   * Store game ID for reconnection.
   */
  setGameId(gameId) {
    this._gameId = gameId;
    safeSessionStorage().setItem('gameId', gameId);
  }

  /**
   * Clear game ID.
   */
  clearGameId() {
    this._gameId = null;
    safeSessionStorage().removeItem('gameId');
  }

  // ============================================
  // Listener Management
  // ============================================

  /**
   * Register a global listener (persists across games).
   * @param {string} event - Event name
   * @param {Function} callback - Handler function
   * @returns {Function} Unsubscribe function
   */
  on(event, callback) {
    return this._addListener(event, callback, this._globalListeners);
  }

  /**
   * Register a game-specific listener (cleaned up between games).
   * @param {string} event - Event name
   * @param {Function} callback - Handler function
   * @returns {Function} Unsubscribe function
   */
  onGame(event, callback) {
    return this._addListener(event, callback, this._gameListeners);
  }

  /**
   * Add a listener to a tracking map.
   */
  _addListener(event, callback, listenerMap) {
    if (!this._socket) {
      console.warn('Socket not initialized');
      return () => {};
    }

    // Track the listener
    if (!listenerMap.has(event)) {
      listenerMap.set(event, new Set());
    }
    listenerMap.get(event).add(callback);

    // Register with socket, through the seq gate when there is one (set
    // before the handler modules register: main.js initializeApp)
    let listener = callback;
    if (this._gate) {
      const gate = this._gate;
      listener = (data) => gate.admit(event, data, () => callback(data));
      this._wrapped.set(callback, listener);
    }
    this._socket.on(event, listener);

    // Return unsubscribe function
    return () => this._removeListener(event, callback, listenerMap);
  }

  /**
   * Remove a listener from tracking and socket.
   */
  _removeListener(event, callback, listenerMap) {
    const listeners = listenerMap.get(event);
    if (listeners) {
      listeners.delete(callback);
    }

    if (this._socket) {
      this._socket.off(event, this._wrapped.get(callback) || callback);
    }
  }

  /**
   * Remove a specific listener.
   */
  off(event, callback) {
    this._removeListener(event, callback, this._globalListeners);
    this._removeListener(event, callback, this._gameListeners);
  }

  /**
   * Remove all listeners for an event.
   */
  offAll(event) {
    this._removeAllListeners(event, this._globalListeners);
    this._removeAllListeners(event, this._gameListeners);
  }

  /**
   * Remove all listeners for an event from a map.
   */
  _removeAllListeners(event, listenerMap) {
    const listeners = listenerMap.get(event);
    if (listeners && this._socket) {
      listeners.forEach((callback) => {
        this._socket.off(event, this._wrapped.get(callback) || callback);
      });
      listenerMap.delete(event);
    }
  }

  /**
   * Clean up all game-specific listeners.
   * Call this when a game ends or player returns to lobby.
   */
  cleanupGameListeners() {
    this._gameListeners.forEach((listeners, event) => {
      listeners.forEach((callback) => {
        if (this._socket) {
          this._socket.off(event, this._wrapped.get(callback) || callback);
        }
      });
    });
    this._gameListeners.clear();
    console.log('Game listeners cleaned up');
  }

  /**
   * Subscribe to connection state changes.
   * @param {Function} callback - Called with (event, data)
   * @returns {Function} Unsubscribe function
   */
  onStateChange(callback) {
    this._stateListeners.add(callback);
    return () => this._stateListeners.delete(callback);
  }

  // ============================================
  // Emit
  // ============================================

  /**
   * Emit an event to the server.
   * @param {string} event - Event name
   * @param {*} data - Event data
   */
  emit(event, data) {
    if (!this._socket) {
      console.warn('Socket not initialized');
      return false;
    }

    return this._socket.emit(event, data);
  }

  // ============================================
  // Emit gate (later #10): nothing that needs the session goes out before
  // this socket's restoreSession is answered
  // ============================================

  /**
   * Socket.IO buffers an emit made while disconnected and flushes it on
   * connect BEFORE the connect handler's restoreSession, so the server
   * got it from an anonymous socket and dropped it ("Not in main room":
   * a chat line lost). Every emit of the page goes through here instead
   * (the socket's own emit is wrapped, so screens calling socket.emit are
   * covered): while a signed-in tab's socket is not restored, one that
   * needs the session is held, and sent in order once the restore (and
   * its rejoin / re-entry) went out (flushHeld); offline, or with
   * HOLD_MAX held, it is refused (returns false: a chat form keeps the
   * draft) with a notice. Held longer than HOLD_MAX_MS it is dropped at
   * the flush, with a notice. My bids and plays never wait: MyAction asks
   * canSend first and the player plays again once back.
   */
  _installEmitGate(socket) {
    if (!socket || typeof socket.emit !== 'function' || socket.emit.__babGated) return;
    const raw = socket.emit.bind(socket);
    this._rawEmit = raw;
    this._held = [];
    const gated = (event, ...args) => this._send(event, args);
    gated.__babGated = true;
    socket.emit = gated;
  }

  /**
   * @param {Object|null} gate
   * @param {Function} gate.hasSession - () => this tab is signed in (holds credentials)
   * @param {Function} gate.isRestored - () => this connected socket's session is restored
   * @param {Function} gate.isOffline - () => the connection gave up (no reconnect coming by itself)
   */
  setSessionGate(gate) {
    this._sessionGate = gate || null;
  }

  /** {refused(event, reason: REFUSAL), dropped(events)}: the page's notices (main.js toasts). */
  setEmitNotices(notices) {
    this._emitNotices = notices || null;
  }

  /** Would `event` go out now (not held, not refused)? */
  canSend(event) {
    return !this._mustWait(event);
  }

  /** Events held for the restore, in order (tests, debugging). */
  get heldEvents() {
    return (this._held || []).map((h) => h.event);
  }

  _mustWait(event) {
    const g = this._sessionGate;
    if (!g || SESSIONLESS_EVENTS.has(event)) return false;
    try {
      return !!g.hasSession() && !g.isRestored();
    } catch {
      return false;
    }
  }

  _send(event, args) {
    if (!this._mustWait(event)) return this._rawEmit(event, ...args);
    if (REFUSED_WHILE_RESTORING.has(event)) return false;
    let offline = false;
    try { offline = !!this._sessionGate.isOffline?.(); } catch { /* treat as reconnecting */ }
    if (offline || this._held.length >= HOLD_MAX) {
      this._notice('refused', event, offline ? REFUSAL.OFFLINE : REFUSAL.FULL);
      return false;
    }
    this._held.push({ event, args, at: Date.now() });
    return this._socket;
  }

  /**
   * The restore went out and was answered: send what was held, in order.
   * @param {number} [now]
   * @param {Object} [o]
   * @param {Set<string>} [o.drop] - events that can no longer land (a failed rejoin: TABLE_EVENTS): dropped with the notice
   */
  flushHeld(now = Date.now(), { drop = null } = {}) {
    const held = this._held || [];
    if (!held.length) return;
    this._held = [];
    const lost = [];
    for (const h of held) {
      if (now - h.at > HOLD_MAX_MS || drop?.has(h.event)) lost.push(h.event);
      else this._send(h.event, h.args);
    }
    if (lost.length) this._notice('dropped', lost);
  }

  /** Signed out (or the restore failed): nothing held may go out later; their drafts are gone, so say so. */
  dropHeld() {
    const events = this.heldEvents;
    if (this._held) this._held = [];
    if (events.length) this._notice('dropped', events);
    return events;
  }

  _notice(kind, ...payload) {
    try {
      this._emitNotices?.[kind]?.(...payload);
    } catch (err) {
      console.error('SocketManager: emit notice failed', err);
    }
  }

  // ============================================
  // Debug
  // ============================================

  /**
   * Get listener counts for debugging.
   */
  getListenerCounts() {
    const counts = {};

    this._globalListeners.forEach((listeners, event) => {
      counts[event] = (counts[event] || 0) + listeners.size;
    });

    this._gameListeners.forEach((listeners, event) => {
      counts[event] = (counts[event] || 0) + listeners.size;
    });

    return counts;
  }

  /**
   * Get total listener count.
   */
  getTotalListenerCount() {
    let total = 0;

    this._globalListeners.forEach((listeners) => {
      total += listeners.size;
    });

    this._gameListeners.forEach((listeners) => {
      total += listeners.size;
    });

    return total;
  }
}

// Singleton instance
let instance = null;

/**
 * Get or create the SocketManager singleton.
 */
export function getSocketManager() {
  if (!instance) {
    instance = new SocketManager();
  }
  return instance;
}

/**
 * Initialize the singleton with a socket.
 * @param {Object} socket - Socket.IO socket instance
 */
export function initializeSocketManager(socket) {
  const manager = getSocketManager();
  manager.initialize(socket);
  return manager;
}

/**
 * Reset the singleton (for testing).
 */
export function resetSocketManager() {
  if (instance) {
    instance.cleanupGameListeners();
    instance._globalListeners.clear();
    instance._stateListeners.clear();
  }
  instance = null;
}
