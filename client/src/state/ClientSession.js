/**
 * Client session: the one place that knows which screen the web client is
 * on, how it sits at a table, and the state of its connection.
 *
 * Screens (an explicit FSM; TRANSITIONS lists every legal move):
 *
 *   BOOT -> SIGN_IN | MAIN_ROOM | TOURNAMENT_LOBBY | TABLE
 *   SIGN_IN -> SIGN_IN | MAIN_ROOM | TOURNAMENT_LOBBY | TABLE
 *   MAIN_ROOM -> MAIN_ROOM | LOBBY | TOURNAMENT_LOBBY | TABLE | SIGN_IN
 *   LOBBY -> LOBBY | MAIN_ROOM | TOURNAMENT_LOBBY | TABLE | SIGN_IN
 *   TOURNAMENT_LOBBY -> TOURNAMENT_LOBBY | MAIN_ROOM | TABLE | SIGN_IN
 *   TABLE(role) -> TABLE | GAME_END | MAIN_ROOM | TOURNAMENT_LOBBY | SIGN_IN
 *   GAME_END -> MAIN_ROOM | LOBBY | TOURNAMENT_LOBBY | TABLE | SIGN_IN
 *
 * GAME_END -> LOBBY is play again (owner 2026-11-16): at the end of a
 * casual game a lobby started the server moves this socket back into a
 * copy of that lobby and says so with the private lobbyReturn. The score
 * modal stays exactly as it is, for as long as the player likes; the
 * session only remembers the lobby (noteLobbyReturn), and the modal's
 * Return to Lobby lands there (exitTable(EXIT.LOBBY_RETURN, {to: LOBBY})).
 *
 * A self-transition re-enters the screen (new data from the server, e.g.
 * mainRoomJoined after a reconnect); TABLE -> TABLE changes the role. An
 * illegal transition logs and fails closed (nothing changes); under Vitest
 * it throws. Each screen has enter/exit hooks (main.js renders/removes the
 * DOM there), run as exit(from) then enter(to).
 *
 * The table is entered only through enterTable(role, gameId) and left only
 * through exitTable(reason): exitTable owns the whole teardown (the
 * teardownTable hook: scene, log, overlays, bubbles, voice; then every
 * gameId copy, the rejoin flags and the per-game GameState) and the route
 * out (the tournament lobby for a tournament player, else the main room,
 * or the sign-in screen).
 *
 * Reconnects: every connect of a signed-in tab restores the session first
 * (restoreSession, once per socket id), and its reply rejoins the game
 * (exactly one rejoinGame per socket), re-spectates, or re-enters the
 * current screen. Spectators never persist gameId (only spectatingGameId).
 *
 * Connection region (connected | reconnecting | offline) follows the
 * SocketManager state; the ConnectionBanner shows the same transitions.
 */

import { CLIENT_EVENTS } from '../constants/events.js';
import { reportClientError } from '../telemetry/clientErrors.js';
import { safeSessionStorage } from '../utils/safeStorage.js';
import { TABLE_EVENTS } from '../socket/SocketManager.js';

export const SCREEN = Object.freeze({
  BOOT: 'boot',
  SIGN_IN: 'signIn',
  MAIN_ROOM: 'mainRoom',
  LOBBY: 'lobby',
  TOURNAMENT_LOBBY: 'tournamentLobby',
  TABLE: 'table',
  GAME_END: 'gameEnd',
});

export const ROLE = Object.freeze({
  PLAYER: 'player',
  LAZY: 'lazy',
  SPECTATOR: 'spectator',
});

export const CONNECTION = Object.freeze({
  CONNECTED: 'connected',
  RECONNECTING: 'reconnecting',
  OFFLINE: 'offline',
});

/** Why the table is left (exitTable's reason). */
export const EXIT = Object.freeze({
  GAME_END_RETURN: 'gameEndReturn',
  LEFT_GAME: 'leftGame',
  ABORT: 'abortGame',
  REJOIN_FAILED: 'rejoinFailed',
  SPECTATE_FAILED: 'spectateFailed',
  TABLE_LOST: 'tableLost',
  TOURNAMENT_CANCELLED: 'tournamentCancelled',
  FORCE_LOGOUT: 'forceLogout',
  SIGN_OUT: 'signOut',
  RECONNECT_FAILED: 'reconnectFailed',
  NEW_TABLE: 'newTable',
  // Return to Lobby after a casual game whose lobby reopened (play again):
  // the teardown keeps voice (the lobby's calls are the game's)
  LOBBY_RETURN: 'lobbyReturn',
});

const S = SCREEN;
export const TRANSITIONS = Object.freeze({
  [S.BOOT]: [S.SIGN_IN, S.MAIN_ROOM, S.TOURNAMENT_LOBBY, S.TABLE],
  [S.SIGN_IN]: [S.SIGN_IN, S.MAIN_ROOM, S.TOURNAMENT_LOBBY, S.TABLE],
  [S.MAIN_ROOM]: [S.MAIN_ROOM, S.LOBBY, S.TOURNAMENT_LOBBY, S.TABLE, S.SIGN_IN],
  [S.LOBBY]: [S.LOBBY, S.MAIN_ROOM, S.TOURNAMENT_LOBBY, S.TABLE, S.SIGN_IN],
  [S.TOURNAMENT_LOBBY]: [S.TOURNAMENT_LOBBY, S.MAIN_ROOM, S.TABLE, S.SIGN_IN],
  [S.TABLE]: [S.TABLE, S.GAME_END, S.MAIN_ROOM, S.TOURNAMENT_LOBBY, S.SIGN_IN],
  [S.GAME_END]: [S.MAIN_ROOM, S.LOBBY, S.TOURNAMENT_LOBBY, S.TABLE, S.SIGN_IN],
});

const ROLES = new Set(Object.values(ROLE));

// A route request (joinMainRoom / returnToTournament) counts as in flight
// until its reply (or a disconnect); after this long another may go out
export const ROUTE_TIMEOUT_MS = 5000;

// After a reconnect's rejoinGame the emit gate stays shut until its answer
// (rejoinSuccess / rejoinFailed); with no answer for this long it opens anyway
export const REJOIN_HOLD_MS = 10000;

// TOURNAMENT: the tournament lobby this tab shows (a reload re-enters it;
// the server records activeTournamentId only once a tournament begins).
// TOURNAMENT_SPECTATE: that tournament's id when this tab only watches it
// (spectateTournament): a reload re-spectates, and the lobby shows no
// player controls (the server's returnToTournament reply carries no
// isSpectator flag).
// LOBBY: the game lobby this tab shows, so a reload re-enters it (the
// server holds the seat for 30 s: GameManager.LOBBY_SEAT_GRACE_MS)
const STORAGE = {
  GAME: 'gameId', SPECTATE: 'spectatingGameId', USER: 'username', TOKEN: 'sessionToken',
  TOURNAMENT: 'tournamentId', TOURNAMENT_SPECTATE: 'tournamentSpectate', LOBBY: 'lobbyId',
};

function isTestRun() {
  try {
    return import.meta.env?.MODE === 'test';
  } catch {
    return false;
  }
}

export class IllegalTransitionError extends Error {}

export class ClientSession {
  /**
   * @param {Object} [options]
   * @param {boolean} [options.strict] - throw on an illegal transition (default: under Vitest)
   * @param {Object} [options.logger] - console-like
   */
  constructor({ strict = isTestRun(), logger = console } = {}) {
    this._strict = strict;
    this._log = logger;
    this._screen = SCREEN.BOOT;
    this._role = null;
    this._connection = CONNECTION.RECONNECTING;
    this._hooks = {};
    this._teardownTable = null;
    this._socketManager = null;
    this._gameState = null;
    // Never throws: blocked storage used to throw here, at module load
    this._storage = safeSessionStorage();
    this._started = false;
    this._connectionListeners = new Set();
    this._screenListeners = new Set();
    this._unsubscribeSocket = null;
    this._resetBookkeeping();
    this.history = [];
  }

  _resetBookkeeping() {
    // Bumped by every enterTable/exitTable: deferred table work (a rejoin
    // waiting for the scene) checks it and stops when it changed
    this.tableGeneration = 0;
    this.lobbyId = null;
    this.rejoinAttempted = false;
    this.rejoinSucceeded = false;
    this._rejoinSentFor = null; // socket id
    this._rejoinSucceededFor = null; // `${socketId}:${gameId}`
    this._restoreSentFor = null; // socket id
    this._restoredSocketId = null;
    this._clearRejoinHold();
    this._superseded = false; // another tab has the session (sessionSuperseded)
    this._routeInFlight = null; // { kind, at }
    this._pendingLobbyRejoin = null; // lobbyId
    this._lobbyRejoinAfterGame = false; // that re-entry is a play-again return
    this._lobbyReturn = null; // play again: { data, gameId, startedGameId }
    this.endedGameId = null; // the game whose score modal is up (GAME_END)
    this._pendingSpectate = null; // gameId
    this._pendingTournamentRejoin = null; // { tournamentId, spectator }
    this._tournamentWatchSocket = null; // socket id the server knows as the tournament's spectator
  }

  // ============================================
  // Wiring
  // ============================================

  /**
   * @param {Object} deps
   * @param {import('../socket/SocketManager.js').SocketManager} deps.socketManager
   * @param {import('./GameState.js').GameState} deps.gameState
   * @param {Storage} [deps.storage]
   */
  attach({ socketManager, gameState, storage } = {}) {
    if (storage) this._storage = storage;
    if (gameState) this._gameState = gameState;
    if (socketManager && socketManager !== this._socketManager) {
      this._unsubscribeSocket?.();
      this._socketManager = socketManager;
      this._unsubscribeSocket = socketManager.onStateChange?.((event, data) => this._onSocketState(event, data)) || null;
      if (socketManager.isConnected) this._setConnection(CONNECTION.CONNECTED);
      // The emit gate: a signed-in tab's emits wait for this socket's
      // restore (SocketManager._send); the restore's reply flushes them
      socketManager.setSessionGate?.({
        hasSession: () => !!this.credentials(),
        isRestored: () => !!socketManager.socket?.connected && this.sessionRestored && !this.awaitingRejoin,
        isOffline: () => this._connection === CONNECTION.OFFLINE,
      });
    }
    return this;
  }

  /**
   * @param {Object} hooks
   * @param {Object} [hooks.screens] - {[SCREEN]: {enter(data, ctx), exit(ctx)}}
   * @param {Function} [hooks.teardownTable] - (reason, opts) => void
   */
  setHooks({ screens = {}, teardownTable = null } = {}) {
    this._hooks = { ...this._hooks, ...screens };
    if (teardownTable) this._teardownTable = teardownTable;
  }

  /**
   * Another tab of this browser took the session (sessionSuperseded): this
   * tab stays where it is, paused, and a reconnect does NOT restore the
   * session (that would silently take it back). Use here unparks and
   * reconnects; a sign-out or a restore that lands here unparks too.
   */
  park() {
    this._superseded = true;
    this._routeInFlight = null;
    this._pendingLobbyRejoin = null;
    this._lobbyRejoinAfterGame = false;
    this._pendingTournamentRejoin = null;
    this._pendingSpectate = null;
  }

  unpark() {
    this._superseded = false;
  }

  get isParked() {
    return this._superseded;
  }

  /** The page is wired (handlers registered): connects may resume the session now. */
  start() {
    this._started = true;
    if (this._socketManager?.socket?.connected) this.resume();
  }

  // ============================================
  // Reads
  // ============================================

  get screen() { return this._screen; }
  get role() { return this._role; }
  get connection() { return this._connection; }
  get isAtTable() { return this._screen === SCREEN.TABLE; }
  /** At the table or on its game-end screen: there is table UI to tear down. */
  get hasTable() { return this._screen === SCREEN.TABLE || this._screen === SCREEN.GAME_END; }
  get isSpectator() { return this.hasTable && this._role === ROLE.SPECTATOR; }
  get gameId() { return this._gameState?.gameId || null; }
  /**
   * The game of the table on screen, its score screen included; null off
   * the table. A player's gameState.gameId is null from startDraw to
   * gameStart: noteTableGame stored the id at allPlayersReady.
   */
  get tableGameId() {
    if (this._screen === SCREEN.GAME_END) return this.endedGameId;
    if (this._screen === SCREEN.TABLE) return this.gameId || this.persistedGameId || null;
    return null;
  }
  get persistedGameId() { return this._storage.getItem(STORAGE.GAME); }
  get persistedSpectateId() { return this._storage.getItem(STORAGE.SPECTATE); }
  get persistedTournamentId() { return this._storage.getItem(STORAGE.TOURNAMENT); }
  get persistedLobbyId() { return this._storage.getItem(STORAGE.LOBBY); }
  get username() { return this._gameState?.username || this._storage.getItem(STORAGE.USER) || null; }
  get tournamentId() { return this._gameState?.tournamentId || null; }
  get routeInFlight() { return this._routeInFlight?.kind || null; }
  get pendingSpectate() { return this._pendingSpectate; }
  get pendingLobbyRejoin() { return this._pendingLobbyRejoin; }
  /** The pending lobby re-entry is a play-again Return to Lobby (its refusal is worded so). */
  get lobbyRejoinAfterGame() { return !!this._pendingLobbyRejoin && this._lobbyRejoinAfterGame; }

  can(to) {
    return (TRANSITIONS[this._screen] || []).includes(to);
  }

  // ============================================
  // Screen FSM
  // ============================================

  /**
   * Move to a screen (or re-enter the current one).
   * @returns {boolean} false when the move is illegal (nothing changed)
   */
  transition(to, data = undefined) {
    const from = this._screen;
    if (!TRANSITIONS[to] && to !== SCREEN.BOOT) {
      return this._illegal(from, to, 'unknown screen');
    }
    if (!this.can(to)) {
      return this._illegal(from, to);
    }
    const reenter = from === to;
    const ctx = { from, to, reenter, data, session: this };
    if (!reenter) this._runHook(from, 'exit', ctx);
    this._screen = to;
    if (to !== SCREEN.TABLE && to !== SCREEN.GAME_END) {
      this._role = null;
      // The lobby a finished game reopened is only remembered while its
      // table (or score modal) is up
      this._lobbyReturn = null;
      this.endedGameId = null;
    }
    if (to !== SCREEN.LOBBY) {
      this.lobbyId = null;
      this._storage.removeItem(STORAGE.LOBBY);
    }
    if (to === SCREEN.TOURNAMENT_LOBBY && data?.tournamentId) this._noteTournamentLobby(data);
    else if (to === SCREEN.MAIN_ROOM || to === SCREEN.SIGN_IN) this._forgetTournamentLobby();
    this.history.push(reenter ? `${to}*` : to);
    if (this.history.length > 50) this.history.shift();
    this._runHook(to, 'enter', ctx);
    for (const fn of [...this._screenListeners]) {
      try {
        fn(to, ctx);
      } catch (err) {
        if (this._strict) throw err;
        this._log.error?.('ClientSession: screen listener failed', err);
      }
    }
    return true;
  }

  /**
   * Call fn(screen, ctx) after every transition (re-entries too), once the
   * screen's enter hook ran: the table's chrome and the Phaser loop follow
   * the screen. Returns an unsubscribe function.
   */
  onScreenChange(fn) {
    this._screenListeners.add(fn);
    return () => this._screenListeners.delete(fn);
  }

  _noteTournamentLobby(data) {
    // Joined after watching (a late arrival): a player of it now
    if (this.isTournamentPlayer(data)) this._storage.removeItem(STORAGE.TOURNAMENT_SPECTATE);
    this._storage.setItem(STORAGE.TOURNAMENT, data.tournamentId);
    if (data.isSpectator) {
      this._storage.setItem(STORAGE.TOURNAMENT_SPECTATE, data.tournamentId);
      // The server knows THIS socket as the tournament's spectator
      this._tournamentWatchSocket = this._socketManager?.id || null;
    } else if (!this.isTournamentSpectator(data.tournamentId)) {
      this._storage.removeItem(STORAGE.TOURNAMENT_SPECTATE);
    }
  }

  /** Does a tournamentJoined payload name me among the players (never a spectator)? */
  isTournamentPlayer(data) {
    return !data.isSpectator && !!this.username && !!data.players?.some((p) => p.username === this.username);
  }

  /** The tournament this tab only watches (kept across the TABLE it watches). */
  get watchedTournamentId() {
    return this._storage.getItem(STORAGE.TOURNAMENT_SPECTATE) || null;
  }

  _forgetTournamentLobby() {
    this._storage.removeItem(STORAGE.TOURNAMENT);
    this._storage.removeItem(STORAGE.TOURNAMENT_SPECTATE);
  }

  /** This tab watches that tournament (spectateTournament) rather than playing in it. */
  isTournamentSpectator(tournamentId) {
    return !!tournamentId && this._storage.getItem(STORAGE.TOURNAMENT_SPECTATE) === tournamentId;
  }

  _illegal(from, to, why = 'illegal transition') {
    const message = `ClientSession: ${why} ${from} -> ${to}`;
    if (this._strict) throw new IllegalTransitionError(message);
    this._log.error?.(message);
    reportClientError('screen', message);
    return false;
  }

  _runHook(screen, kind, ctx) {
    const fn = this._hooks[screen]?.[kind];
    if (!fn) return;
    try {
      fn(ctx.data, ctx);
    } catch (err) {
      if (this._strict) throw err;
      this._log.error?.(`ClientSession: ${screen}.${kind} hook failed`, err);
      reportClientError('screenHook', err, { where: `${screen}.${kind}` });
    }
  }

  // ============================================
  // Table
  // ============================================

  /**
   * Sit at (or watch) a table. From TABLE it changes the role (the same
   * table) or, for another gameId, leaves the old table first; from
   * GAME_END the finished table is torn down first.
   * @returns {boolean}
   */
  enterTable(role, gameId = null) {
    if (!ROLES.has(role)) {
      if (this._strict) throw new Error(`ClientSession: unknown table role ${role}`);
      this._log.error?.(`ClientSession: unknown table role ${role}`);
      return false;
    }
    const from = this._screen;
    if (!this.can(SCREEN.TABLE)) return this._illegal(from, SCREEN.TABLE);

    const otherTable = from === SCREEN.TABLE && gameId && this.gameId && gameId !== this.gameId;
    if (from === SCREEN.GAME_END || otherTable) {
      // The previous table's UI goes first; nothing is routed
      this._teardown(EXIT.NEW_TABLE);
    }
    if (from !== SCREEN.TABLE || otherTable) this.tableGeneration++;

    // A new table: a lobby return remembered for the last one is over
    if (from === SCREEN.GAME_END || otherTable) {
      this._lobbyReturn = null;
      this.endedGameId = null;
    }
    this._role = role;
    this._persistTable(role, gameId || (from === SCREEN.TABLE && !otherTable ? this.gameId : null));
    this._pendingSpectate = null;
    this._routeInFlight = null;
    return this.transition(SCREEN.TABLE, { role, gameId });
  }

  /**
   * allPlayersReady: this tab is one of a new table's players (the server
   * sends it to the table's humans only, never an extra). Its id is kept for
   * a reload before the deal: the server writes activeGameId only at seating
   * for a lobby game, so without it a reload during the countdown or the
   * draw had nothing to rejoin and landed in the main room (live check
   * 2026-11-26). rejoinGame then takes the entrant over
   * (seatLifecycle.reconnectEntrant); a game gone meanwhile answers
   * rejoinFailed and the restore routes on as before. On a score screen
   * (a tournament's next round, also for someone who watched that table) it
   * is the next table's id, which exitTable keeps.
   */
  noteTableGame(gameId) {
    if (!gameId || (this.isSpectator && this._screen !== SCREEN.GAME_END)) return;
    this._storage.removeItem(STORAGE.SPECTATE);
    this._socketManager?.setGameId?.(gameId);
  }

  /** Change the role at the current table (/lazy, /active). */
  setRole(role) {
    if (this._screen !== SCREEN.TABLE) return false;
    return this.enterTable(role, this.gameId);
  }

  /** gameEnd: the table stays on screen (score modal) but there is nothing to rejoin. */
  endGame() {
    if (!this.can(SCREEN.GAME_END)) return this._illegal(this._screen, SCREEN.GAME_END);
    // Kept for the score modal's Return (a lobbyReturn names this game)
    this.endedGameId = this.gameId || this.endedGameId;
    this._clearPersistedIds();
    this.rejoinAttempted = false;
    this.rejoinSucceeded = false;
    return this.transition(SCREEN.GAME_END);
  }

  /**
   * Leave the table: tear everything down, then route out.
   * @param {string} reason - EXIT.*
   * @param {Object} [options]
   * @param {string} [options.to] - SCREEN to land on (default: the tournament lobby for a tournament player, else the main room)
   * @param {boolean} [options.route=true] - false: tear down only, stay on the current screen
   * @param {Object} [options.data] - the destination's screen data (LOBBY: the lobby to show)
   * @returns {string|null} the screen it routed to
   */
  exitTable(reason, { to = null, route = true, data = undefined } = {}) {
    this.tableGeneration++;
    // An id stored while a score screen is up is the next table's (endGame
    // cleared the finished game's; noteTableGame): kept for its draw
    const next = this._screen === SCREEN.GAME_END && (reason === EXIT.NEW_TABLE || reason === EXIT.GAME_END_RETURN)
      ? this.persistedGameId : null;
    this._teardown(reason);
    this._role = null;
    this._pendingSpectate = null;
    this.rejoinAttempted = false;
    this.rejoinSucceeded = false;
    this._rejoinSucceededFor = null;
    // Per-game state only: username and tournamentId are session identity
    this._gameState?.reset?.();
    this._clearPersistedIds();
    this.noteTableGame(next);

    if (!route) return null;
    // A tab that watches a tournament goes back to watching it, also after
    // a reload (gameState.tournamentId is gone then; the key is not)
    if (!this.tournamentId && this.watchedTournamentId && this._gameState) {
      this._gameState.tournamentId = this.watchedTournamentId;
    }
    const dest = to || (this.tournamentId ? SCREEN.TOURNAMENT_LOBBY : SCREEN.MAIN_ROOM);
    if (!this.transition(dest, data)) return null;
    if (dest === SCREEN.MAIN_ROOM) this.requestMainRoom();
    else if (dest === SCREEN.TOURNAMENT_LOBBY) this.requestTournament();
    return dest;
  }

  // ============================================
  // Play again (lobbyReturn; owner 2026-11-16)
  // ============================================

  /**
   * lobbyReturn: the server moved this socket into the lobby the finished
   * game came from. Remembered (never shown) while this game's table or
   * score modal is up; the modal's Return to Lobby uses it.
   * @param {Object} data - the lobbyReturn payload
   * @returns {boolean} false when it is not for the table on screen
   */
  noteLobbyReturn(data) {
    const gameId = data?.lastGame?.gameId || null;
    if (!data?.lobbyId || !this.hasTable) return false;
    const current = this._screen === SCREEN.GAME_END ? this.endedGameId : this.gameId;
    // (a table entered before its first deal may not know its id yet)
    if (gameId && current && gameId !== current) return false;
    this._lobbyReturn = { data, gameId, startedGameId: null };
    return true;
  }

  /** The remembered lobby return (null: none, or not for this table). */
  get lobbyReturn() {
    const r = this._lobbyReturn;
    if (!r || !this.hasTable) return null;
    if (this._screen === SCREEN.GAME_END && r.gameId && this.endedGameId && r.gameId !== this.endedGameId) return null;
    return r;
  }

  /** The server took this socket out of that lobby (leftLobby): Return goes to the main room. */
  forgetLobbyReturn() {
    this._lobbyReturn = null;
  }

  /**
   * The reopened lobby started its next game while this player was still
   * on the score modal (they were not ready, so they would watch it): the
   * modal stays; Return asks for that lobby again, which the server answers
   * with the game to watch (or 'Lobby not found' once it is over).
   */
  noteLobbyStarted(gameId) {
    if (this._lobbyReturn) this._lobbyReturn.startedGameId = gameId || null;
  }

  /**
   * The score modal's Return to Lobby after a game whose lobby reopened:
   * the table goes (voice stays), then the lobby shows at once from what
   * the server last said; lobbyReturnSeen tells the server the player left
   * the score screen for it (as iOS 1.2.2 (12) does at its entry: until then the
   * server holds a dropped seat for the play-again hold and leaves the
   * player out of the lobby's next game instead of making it a watcher),
   * and joinLobby asks for it again (the server answers its own member with
   * lobbyCreated: the lobby as it is now). A lobby that started its
   * next game meanwhile: the main room (joinMainRoom draws it, so nothing
   * stands blank) until that joinLobby's answer (the game to watch, or the
   * error); nothing to tell then (joinMainRoom took the socket out of it).
   * @param {Object} lobbyData - the LOBBY screen's data
   * @returns {string|null} the screen it routed to (null: no lobby return)
   */
  returnToReopenedLobby(lobbyData) {
    const r = this.lobbyReturn;
    if (!r) return null;
    const lobbyId = r.data.lobbyId;
    if (r.startedGameId) {
      // joinMainRoom first (the server answers in order: the main room,
      // then the redirect's spectatorJoined, which a table ignores it for)
      if (this.exitTable(EXIT.GAME_END_RETURN, { to: SCREEN.MAIN_ROOM }) !== SCREEN.MAIN_ROOM) return null;
      this._reenterLobby(lobbyId, { afterGame: true });
      return SCREEN.MAIN_ROOM;
    }
    if (this.exitTable(EXIT.LOBBY_RETURN, { to: SCREEN.LOBBY, data: lobbyData }) !== SCREEN.LOBBY) return null;
    this.noteLobby(lobbyId);
    // (no payload; a socket that is no member any more, e.g. a new one
    // after a reconnect on the modal, changes nothing: its joinLobby below
    // takes the seat over)
    this._emit(CLIENT_EVENTS.LOBBY_RETURN_SEEN, {});
    this._reenterLobby(lobbyId, { afterGame: true });
    return SCREEN.LOBBY;
  }

  _teardown(reason) {
    if (!this._teardownTable) return;
    try {
      this._teardownTable(reason);
    } catch (err) {
      if (this._strict) throw err;
      this._log.error?.('ClientSession: table teardown failed', err);
    }
  }

  _persistTable(role, gameId) {
    if (this._gameState) this._gameState.gameId = gameId || null;
    if (role === ROLE.SPECTATOR) {
      // A spectator reconnect re-spectates; rejoinGame would be refused
      this._socketManager?.clearGameId?.();
      this._storage.removeItem(STORAGE.GAME);
      if (gameId) this._storage.setItem(STORAGE.SPECTATE, gameId);
    } else {
      this._storage.removeItem(STORAGE.SPECTATE);
      if (gameId) this._socketManager?.setGameId?.(gameId);
    }
  }

  /** Every copy: sessionStorage, SocketManager._gameId, gameState.gameId. */
  _clearPersistedIds() {
    this._socketManager?.clearGameId?.();
    this._storage.removeItem(STORAGE.GAME);
    this._storage.removeItem(STORAGE.SPECTATE);
    if (this._gameState) this._gameState.gameId = null;
  }

  /** A deal's gameStart: a seat's carries a position, a spectator's none. */
  noteDeal(data) {
    if (!data?.gameId) return;
    if (data.position && this._role !== ROLE.SPECTATOR) {
      this._persistTable(this._role || ROLE.PLAYER, data.gameId);
    } else if (this._gameState) {
      this._gameState.gameId = data.gameId;
    }
  }

  // ============================================
  // Routes out (joinMainRoom / returnToTournament)
  // ============================================

  _routeBusy() {
    return !!this._routeInFlight && Date.now() - this._routeInFlight.at < ROUTE_TIMEOUT_MS;
  }

  _emit(event, data) {
    this._socketManager?.emit?.(event, data);
  }

  /** @returns {boolean} whether joinMainRoom went out (one route request at a time) */
  requestMainRoom() {
    if (this._routeBusy()) {
      this._log.log?.(`ClientSession: joinMainRoom skipped, ${this._routeInFlight.kind} in flight`);
      return false;
    }
    this._routeInFlight = { kind: 'mainRoom', at: Date.now() };
    this._emit(CLIENT_EVENTS.JOIN_MAIN_ROOM);
    return true;
  }

  requestTournament() {
    if (this._routeBusy()) return false;
    this._routeInFlight = { kind: 'tournament', at: Date.now() };
    const tournamentId = this.tournamentId;
    // Only watching it, from a socket the server does not know as its
    // spectator (a reload or reconnect since): watch again.
    // returnToTournament would find nothing and land in the main room
    if (this.isTournamentSpectator(tournamentId) && this._tournamentWatchSocket !== (this._socketManager?.id || null)) {
      this._pendingTournamentRejoin = { tournamentId, spectator: true };
      this._emit(CLIENT_EVENTS.SPECTATE_TOURNAMENT, { tournamentId });
      return true;
    }
    this._emit(CLIENT_EVENTS.RETURN_TO_TOURNAMENT);
    return true;
  }

  /** The server put this socket somewhere (main room, a lobby, a tournament, a table). */
  routeArrived() {
    this._routeInFlight = null;
    this._pendingTournamentRejoin = null;
  }

  // ============================================
  // Session resume (restoreSession first, then the rest)
  // ============================================

  credentials() {
    const username = this._storage.getItem(STORAGE.USER);
    const sessionToken = this._storage.getItem(STORAGE.TOKEN);
    return username && sessionToken ? { username, sessionToken } : null;
  }

  get sessionRestored() {
    const id = this._socketManager?.id;
    return !!id && this._restoredSocketId === id;
  }

  /**
   * On every connect of a started page: restore the session once per
   * socket. @returns {boolean} whether restoreSession went out
   */
  resume() {
    if (!this._started || this._superseded) return false;
    const id = this._socketManager?.id;
    if (!id) return false;
    this._routeInFlight = null;
    const creds = this.credentials();
    if (!creds) return false;
    if (this._restoreSentFor === id) return false;
    this._restoreSentFor = id;
    this._emit(CLIENT_EVENTS.RESTORE_SESSION, creds);
    return true;
  }

  /**
   * Send restoreSession again on the same socket: a restoreSessionResponse
   * failure marked retryable (a database error, a name an admin action
   * holds for a moment). main.js schedules it with backoff and keeps the
   * saved token. @returns {boolean} whether restoreSession went out
   */
  retryResume() {
    const id = this._socketManager?.id;
    if (!id || this._restoreSentFor !== id) return false;
    this._restoreSentFor = null;
    return this.resume();
  }

  /** Signed in by password on this socket (signInResponse / signUp auto-login). */
  noteSignedIn(username) {
    this._markRestored(username);
    this._socketManager?.flushHeld?.();
  }

  _markRestored(username) {
    this._restoredSocketId = this._socketManager?.id || null;
    this._restoreSentFor = this._restoredSocketId;
    if (this._gameState && username) this._gameState.username = username;
  }

  /**
   * restoreSessionResponse {success: true}: rejoin, re-spectate, or
   * re-enter the current screen, then send what the emit gate held while
   * the socket was down. After a rejoin the gate stays shut until its
   * answer: the server's rejoinGame awaits an auth check before seating
   * this socket, so a table chat or draw sent in the same tick ran first
   * and was dropped as "not in a game" (review 2026-11-15).
   * @returns {string} what it did: 'rejoin' | 'spectate' | 'tournament' | 'tournamentSpectate' | 'lobby' | 'mainRoom' | 'stay' | 'none'
   */
  onSessionRestored(data) {
    this._markRestored(data.username);
    this._clearRejoinHold();
    let route = 'none';
    try {
      route = this._routeAfterRestore(data);
      return route;
    } finally {
      if (route === 'rejoin') this._holdForRejoin();
      else this._socketManager?.flushHeld?.();
    }
  }

  /** The gate waits for this socket's rejoin answer. */
  get awaitingRejoin() {
    const id = this._socketManager?.id;
    return !!this._rejoinHold && !!id && this._rejoinHold.socketId === id;
  }

  _holdForRejoin() {
    const socketId = this._socketManager?.id || null;
    if (!socketId) return;
    const timer = setTimeout(() => {
      if (this._rejoinHold?.timer !== timer) return;
      this._log.warn?.('ClientSession: no answer to rejoinGame; sending what was held');
      this._endRejoinHold();
    }, REJOIN_HOLD_MS);
    this._rejoinHold = { socketId, timer };
  }

  _clearRejoinHold() {
    if (this._rejoinHold) clearTimeout(this._rejoinHold.timer);
    this._rejoinHold = null;
  }

  /** The rejoin was answered: open the gate; a failed one drops what needed the seat. */
  _endRejoinHold({ failed = false } = {}) {
    if (!this.awaitingRejoin) {
      this._clearRejoinHold();
      return;
    }
    this._clearRejoinHold();
    this._socketManager?.flushHeld?.(Date.now(), failed ? { drop: TABLE_EVENTS } : undefined);
  }

  /**
   * rejoinFailed. 'Already connected': this socket holds the seat, send
   * what was held. Otherwise the game is gone: the table events held for it
   * are dropped with the notice (their drafts were cleared), the rest go.
   */
  noteRejoinFailed(reason) {
    this._endRejoinHold({ failed: reason !== 'Already connected' });
  }

  _routeAfterRestore(data) {
    // The server's pointer to a tournament this player is in (one that has
    // begun) first: a rejoin below that fails, or a table with nothing to
    // rejoin, then routes back to it (returnToTournament reattaches by
    // username), not to the main room
    const activeTournamentId = data.activeTournamentId || null;
    if (activeTournamentId && this._gameState) this._gameState.tournamentId = activeTournamentId;
    const activeGameId = data.activeGameId || null;
    if (activeGameId) return this.rejoin(activeGameId) ? 'rejoin' : 'none';
    const seatedGameId = this.persistedGameId;
    if (seatedGameId) return this.rejoin(seatedGameId) ? 'rejoin' : 'none';
    const watching = this.persistedSpectateId;
    if (watching) return this.spectate(watching) ? 'spectate' : 'none';
    if (this._screen === SCREEN.TABLE) {
      // Nothing to rejoin (a draw before seating, a lost pointer): the
      // tournament lobby for a tournament player, else the main room
      return this.exitTable(EXIT.TABLE_LOST) === SCREEN.TOURNAMENT_LOBBY ? 'tournament' : 'mainRoom';
    }
    // The server's pointer, else the tournament lobby this tab was showing
    // (a reload or a reconnect)
    const showingTournament = this._screen === SCREEN.BOOT || this._screen === SCREEN.TOURNAMENT_LOBBY;
    const tournamentId = activeTournamentId ||
      (showingTournament ? this.persistedTournamentId || this.tournamentId : null);
    if (tournamentId) {
      if (this._gameState) this._gameState.tournamentId = tournamentId;
      // Only watching it (and not a player the server knows of): watch
      // again; joinTournament would make this tab an entrant
      const spectator = !activeTournamentId && this.isTournamentSpectator(tournamentId);
      this._pendingTournamentRejoin = { tournamentId, spectator };
      this._emit(spectator ? CLIENT_EVENTS.SPECTATE_TOURNAMENT : CLIENT_EVENTS.JOIN_TOURNAMENT, { tournamentId });
      return spectator ? 'tournamentSpectate' : 'tournament';
    }
    switch (this._screen) {
      case SCREEN.GAME_END:
        // The score modal stays; its Return button routes
        return 'stay';
      case SCREEN.LOBBY:
        if (this.lobbyId) return this._reenterLobby(this.lobbyId);
        break;
      case SCREEN.BOOT: {
        // A reload in a game lobby: the server holds the seat for a while
        const lobbyId = this.persistedLobbyId;
        if (lobbyId) {
          // A screen to stand on until lobbyCreated (or the error) answers
          this.transition(SCREEN.MAIN_ROOM);
          return this._reenterLobby(lobbyId);
        }
        break;
      }
      default:
        break;
    }
    if (this._screen !== SCREEN.MAIN_ROOM && this.can(SCREEN.MAIN_ROOM)) this.transition(SCREEN.MAIN_ROOM);
    this.requestMainRoom();
    return 'mainRoom';
  }

  _reenterLobby(lobbyId, { afterGame = false } = {}) {
    this._pendingLobbyRejoin = lobbyId;
    this._lobbyRejoinAfterGame = afterGame;
    this._emit(CLIENT_EVENTS.JOIN_LOBBY, { lobbyId });
    return 'lobby';
  }

  /** Exactly one rejoinGame per socket. @returns {boolean} whether it went out */
  rejoin(gameId) {
    const id = this._socketManager?.id || null;
    if (!gameId) return false;
    if (id && this._rejoinSentFor === id) {
      this._log.log?.('ClientSession: rejoinGame already sent on this socket');
      return false;
    }
    this._rejoinSentFor = id;
    this.rejoinAttempted = true;
    const creds = this.credentials();
    const username = creds?.username || this.username;
    this._socketManager?.setGameId?.(gameId);
    this._storage.removeItem(STORAGE.SPECTATE);
    this._emit(CLIENT_EVENTS.REJOIN_GAME, { gameId, username, sessionToken: creds?.sessionToken || undefined });
    return true;
  }

  spectate(gameId) {
    if (!gameId) return false;
    this._pendingSpectate = gameId;
    this._emit(CLIENT_EVENTS.JOIN_AS_SPECTATOR, { gameId });
    return true;
  }

  /**
   * rejoinSuccess. @returns {boolean} false for a repeat on the same socket
   * (the server answers a repeated lazy rejoin again; processing it twice
   * would replay the game log twice)
   */
  noteRejoinSuccess(gameId) {
    // Seated: what the gate held for the table can go now
    this._endRejoinHold();
    const key = `${this._socketManager?.id || ''}:${gameId || ''}`;
    if (this._rejoinSucceededFor === key && this._screen === SCREEN.TABLE) return false;
    this._rejoinSucceededFor = key;
    this.rejoinSucceeded = true;
    this._routeInFlight = null;
    // This rejoin rebuilds the table: an earlier rebuild still waiting for
    // the scene (a rejoin on a previous socket of this same game) stops
    this.supersedeTableWork();
    return true;
  }

  /**
   * A rebuild of the current table (rejoin, re-spectate, restorePlayerState):
   * every deferred rebuild still waiting for the scene stops, so two
   * reconnects while the scene is restarting never replay the table twice.
   */
  supersedeTableWork() {
    this.tableGeneration++;
  }

  noteLobby(lobbyId) {
    this.lobbyId = lobbyId || null;
    if (this.lobbyId && this._screen === SCREEN.LOBBY) this._storage.setItem(STORAGE.LOBBY, this.lobbyId);
    else this._storage.removeItem(STORAGE.LOBBY);
    this._pendingLobbyRejoin = null;
    this._routeInFlight = null;
  }

  /** An error while re-entering a lobby after a reconnect: the lobby is gone. */
  takePendingLobbyRejoin() {
    const id = this._pendingLobbyRejoin;
    this._pendingLobbyRejoin = null;
    return id;
  }

  /**
   * An error while re-entering a tournament after a reload or reconnect: it
   * is gone. The tournament route it was is over too, so a requestMainRoom
   * after it goes out (a failed spectateTournament gets only the error: a
   * route still "in flight" left a blank main room, review 2026-11-12).
   * @returns {{tournamentId: string, spectator: boolean}|null}
   */
  takePendingTournamentRejoin() {
    const id = this._pendingTournamentRejoin;
    this._pendingTournamentRejoin = null;
    if (id && this._routeInFlight?.kind === 'tournament') this._routeInFlight = null;
    return id;
  }

  takePendingSpectate() {
    const id = this._pendingSpectate;
    this._pendingSpectate = null;
    return id;
  }

  /** Sign-out / forceLogout: forget the identity too. */
  clearIdentity() {
    this._superseded = false;
    this._gameState?.resetSession?.();
    this._forgetTournamentLobby();
    this._storage.removeItem(STORAGE.LOBBY);
    this._lobbyReturn = null;
    this._restoredSocketId = null;
    this._restoreSentFor = null;
    this._rejoinSentFor = null;
    this._clearRejoinHold();
    // Nothing held for the old identity may go out under the next one
    this._socketManager?.dropHeld?.();
  }

  // ============================================
  // Connection region
  // ============================================

  onConnectionChange(callback) {
    this._connectionListeners.add(callback);
    return () => this._connectionListeners.delete(callback);
  }

  _setConnection(next) {
    if (this._connection === next) return;
    const prev = this._connection;
    this._connection = next;
    this._connectionListeners.forEach((cb) => {
      try {
        cb(next, prev);
      } catch (err) {
        this._log.error?.('ClientSession: connection listener failed', err);
      }
    });
  }

  _onSocketState(event, data = {}) {
    if (event === 'reconnectFailed') {
      this._setConnection(CONNECTION.OFFLINE);
      return;
    }
    if (event === 'disconnect') {
      this._routeInFlight = null;
      this._pendingLobbyRejoin = null;
      this._pendingTournamentRejoin = null;
      // The server closed it: Socket.IO never reconnects by itself
      if (data.reason === 'io server disconnect') this._setConnection(CONNECTION.OFFLINE);
      return;
    }
    if (event !== 'stateChanged') return;
    if (data.newState === 'connected') {
      this._setConnection(CONNECTION.CONNECTED);
      this.resume();
    } else if (this._connection !== CONNECTION.OFFLINE || data.newState === 'reconnecting') {
      this._setConnection(CONNECTION.RECONNECTING);
    }
  }
}

let instance = null;

export function getClientSession() {
  if (!instance) instance = new ClientSession();
  return instance;
}

/** For tests. */
export function resetClientSession(options) {
  instance?._unsubscribeSocket?.();
  instance = options ? new ClientSession(options) : null;
  return instance;
}
