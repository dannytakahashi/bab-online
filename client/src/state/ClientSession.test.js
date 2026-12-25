import { describe, it, expect, beforeEach, vi } from 'vitest';
import {
  ClientSession, SCREEN, ROLE, EXIT, CONNECTION, TRANSITIONS, IllegalTransitionError, ROUTE_TIMEOUT_MS, REJOIN_HOLD_MS,
} from './ClientSession.js';
import { GameState } from './GameState.js';
import { SocketManager, CONNECTION_STATE } from '../socket/SocketManager.js';

function fakeSocket(id = 's1') {
  return { id, connected: true, on: vi.fn(), off: vi.fn(), emit: vi.fn(), io: null };
}

function setup({ strict } = {}) {
  sessionStorage.clear();
  const socket = fakeSocket();
  const socketManager = new SocketManager(socket);
  socketManager._state = CONNECTION_STATE.CONNECTED;
  const gameState = new GameState();
  const logger = { log: vi.fn(), error: vi.fn() };
  const session = new ClientSession({ ...(strict === undefined ? {} : { strict }), logger });
  const teardownTable = vi.fn();
  const hooks = {};
  for (const screen of Object.values(SCREEN)) {
    hooks[screen] = { enter: vi.fn(), exit: vi.fn() };
  }
  session.attach({ socketManager, gameState });
  session.setHooks({ screens: hooks, teardownTable });
  const emitted = (event) => socket.emit.mock.calls.filter(([e]) => e === event).map(([, d]) => d);
  return { session, socket, socketManager, gameState, teardownTable, hooks, logger, emitted };
}

describe('ClientSession screen FSM', () => {
  let t;
  beforeEach(() => {
    t = setup();
  });

  it('starts in BOOT', () => {
    expect(t.session.screen).toBe(SCREEN.BOOT);
  });

  it('an illegal transition throws under Vitest', () => {
    expect(() => t.session.transition(SCREEN.GAME_END)).toThrow(IllegalTransitionError);
    t.session.transition(SCREEN.SIGN_IN);
    expect(() => t.session.transition(SCREEN.LOBBY)).toThrow(/signIn -> lobby/);
    expect(t.session.screen).toBe(SCREEN.SIGN_IN);
  });

  it('outside tests an illegal transition logs and fails closed', () => {
    t = setup({ strict: false });
    t.session.transition(SCREEN.MAIN_ROOM);
    expect(t.session.transition(SCREEN.GAME_END)).toBe(false);
    expect(t.session.screen).toBe(SCREEN.MAIN_ROOM);
    expect(t.logger.error).toHaveBeenCalledWith(expect.stringContaining('mainRoom -> gameEnd'));
    expect(t.hooks[SCREEN.MAIN_ROOM].exit).not.toHaveBeenCalled();
  });

  it('nothing transitions back to BOOT, and every screen can reach SIGN_IN', () => {
    for (const [from, tos] of Object.entries(TRANSITIONS)) {
      expect(tos, from).not.toContain(SCREEN.BOOT);
      expect(tos, from).toContain(SCREEN.SIGN_IN);
    }
  });

  it('runs exit(from) then enter(to); a self-transition re-enters without exit', () => {
    const order = [];
    t.hooks[SCREEN.BOOT].exit.mockImplementation(() => order.push('boot.exit'));
    t.hooks[SCREEN.MAIN_ROOM].enter.mockImplementation((data, ctx) => order.push(`main.enter${ctx.reenter ? '*' : ''}:${data?.n ?? '-'}`));
    t.session.transition(SCREEN.MAIN_ROOM);
    t.session.transition(SCREEN.MAIN_ROOM, { n: 1 });
    expect(order).toEqual(['boot.exit', 'main.enter:-', 'main.enter*:1']);
    expect(t.hooks[SCREEN.MAIN_ROOM].exit).not.toHaveBeenCalled();
  });
});

describe('enterTable / exitTable', () => {
  let t;
  beforeEach(() => {
    t = setup();
    t.session.transition(SCREEN.MAIN_ROOM);
  });

  it('a seat persists gameId in sessionStorage, SocketManager and GameState', () => {
    t.session.enterTable(ROLE.PLAYER, 'g1');
    expect(t.session.screen).toBe(SCREEN.TABLE);
    expect(sessionStorage.getItem('gameId')).toBe('g1');
    expect(t.socketManager._gameId).toBe('g1');
    expect(t.gameState.gameId).toBe('g1');
    expect(sessionStorage.getItem('spectatingGameId')).toBeNull();
  });

  it('a spectator persists spectatingGameId only', () => {
    t.socketManager.setGameId('stale');
    t.session.enterTable(ROLE.SPECTATOR, 'g2');
    expect(sessionStorage.getItem('spectatingGameId')).toBe('g2');
    expect(sessionStorage.getItem('gameId')).toBeNull();
    expect(t.socketManager.gameId).toBeNull();
    // and its deals (no position) never persist one
    t.session.noteDeal({ gameId: 'g2' });
    expect(sessionStorage.getItem('gameId')).toBeNull();
  });

  it('exitTable tears down, clears every copy and the rejoin flags, keeps the identity, and routes to the main room', () => {
    t.gameState.username = 'me';
    t.session.enterTable(ROLE.LAZY, 'g1');
    t.session.rejoinAttempted = true;
    t.session.rejoinSucceeded = true;
    sessionStorage.setItem('spectatingGameId', 'x');

    expect(t.session.exitTable(EXIT.LEFT_GAME)).toBe(SCREEN.MAIN_ROOM);

    expect(t.teardownTable).toHaveBeenCalledWith(EXIT.LEFT_GAME);
    expect(sessionStorage.getItem('gameId')).toBeNull();
    expect(sessionStorage.getItem('spectatingGameId')).toBeNull();
    expect(t.socketManager._gameId).toBeNull();
    expect(t.gameState.gameId).toBeNull();
    expect(t.session.rejoinAttempted).toBe(false);
    expect(t.session.rejoinSucceeded).toBe(false);
    expect(t.session.role).toBeNull();
    expect(t.gameState.username).toBe('me');
    expect(t.emitted('joinMainRoom')).toHaveLength(1);
  });

  it('a tournament player exits to the tournament (returnToTournament), as iOS does', () => {
    t.gameState.tournamentId = 't1';
    t.session.enterTable(ROLE.PLAYER, 'g1');
    expect(t.session.exitTable(EXIT.ABORT)).toBe(SCREEN.TOURNAMENT_LOBBY);
    expect(t.emitted('returnToTournament')).toHaveLength(1);
    expect(t.emitted('joinMainRoom')).toHaveLength(0);
    expect(t.gameState.tournamentId).toBe('t1');
  });

  it('one route request at a time: a second joinMainRoom waits for the reply', () => {
    t.gameState.tournamentId = 't1';
    t.session.enterTable(ROLE.PLAYER, 'g1');
    t.session.exitTable(EXIT.ABORT);
    t.gameState.tournamentId = null;
    expect(t.session.requestMainRoom()).toBe(false);
    t.session.routeArrived();
    expect(t.session.requestMainRoom()).toBe(true);
    expect(t.emitted('joinMainRoom')).toHaveLength(1);
  });

  it('a route request in flight expires', () => {
    vi.useFakeTimers();
    try {
      t.session.requestMainRoom();
      vi.advanceTimersByTime(ROUTE_TIMEOUT_MS + 1);
      expect(t.session.requestMainRoom()).toBe(true);
    } finally {
      vi.useRealTimers();
    }
  });

  it('exitTable with route:false tears down only', () => {
    t.session.enterTable(ROLE.PLAYER, 'g1');
    t.session.endGame();
    expect(t.session.exitTable(EXIT.NEW_TABLE, { route: false })).toBeNull();
    expect(t.session.screen).toBe(SCREEN.GAME_END);
    expect(t.socket.emit).not.toHaveBeenCalled();
  });

  it('endGame keeps the table on screen but leaves nothing to rejoin', () => {
    t.session.enterTable(ROLE.SPECTATOR, 'g2');
    t.session.endGame();
    expect(t.session.screen).toBe(SCREEN.GAME_END);
    expect(sessionStorage.getItem('spectatingGameId')).toBeNull();
    expect(t.session.isSpectator).toBe(true);
  });

  it('a new table from the game-end screen tears the old one down first', () => {
    t.session.enterTable(ROLE.PLAYER, 'g1');
    t.session.endGame();
    const gen = t.session.tableGeneration;
    t.session.enterTable(ROLE.PLAYER, 'g2');
    expect(t.teardownTable).toHaveBeenCalledWith(EXIT.NEW_TABLE);
    expect(t.session.tableGeneration).toBeGreaterThan(gen);
  });

  it('tableGameId: the table on screen and its score screen; a player before gameStart by the id noted at allPlayersReady', () => {
    expect(t.session.tableGameId).toBeNull();
    t.session.noteTableGame('g1');
    expect(t.session.tableGameId).toBeNull(); // still the lobby
    t.session.enterTable(ROLE.PLAYER, null); // startDraw
    expect(t.gameState.gameId).toBeNull();
    expect(t.session.tableGameId).toBe('g1');
    t.session.noteDeal({ gameId: 'g1', position: 2 });
    expect(t.session.tableGameId).toBe('g1');
    t.session.endGame();
    expect(t.session.tableGameId).toBe('g1');
    t.session.exitTable(EXIT.GAME_END_RETURN);
    expect(t.session.tableGameId).toBeNull();
    t.session.enterTable(ROLE.SPECTATOR, 'g2');
    expect(t.session.tableGameId).toBe('g2');
  });

  it.each([['player', ROLE.PLAYER], ['watcher', ROLE.SPECTATOR]])('the next round\'s id, noted on a %s\'s score screen, survives to its draw', (_name, role) => {
    t.session.enterTable(role, 'g1');
    t.session.endGame();
    t.session.noteTableGame('g2');
    expect(t.session.tableGameId).toBe('g1'); // the score screen is still g1's
    t.session.exitTable(EXIT.NEW_TABLE, { route: false });
    t.session.enterTable(ROLE.PLAYER, null);
    expect(t.session.tableGameId).toBe('g2');
    expect(sessionStorage.getItem('gameId')).toBe('g2');
  });

  it('a watcher at a live table notes no seat of another game', () => {
    t.session.enterTable(ROLE.SPECTATOR, 'g1');
    t.session.noteTableGame('g2');
    expect(t.session.tableGameId).toBe('g1');
    expect(sessionStorage.getItem('gameId')).toBeNull();
  });

  it('setRole switches between player and lazy at the same table', () => {
    t.session.enterTable(ROLE.PLAYER, 'g1');
    const gen = t.session.tableGeneration;
    t.session.setRole(ROLE.LAZY);
    expect(t.session.role).toBe(ROLE.LAZY);
    expect(sessionStorage.getItem('gameId')).toBe('g1');
    expect(t.session.tableGeneration).toBe(gen);
    expect(t.session.setRole.call(setup().session, ROLE.LAZY)).toBe(false);
  });
});

describe('play again: the lobby a finished game reopened (lobbyReturn)', () => {
  let t;
  const ret = (extra = {}) => ({
    lobbyId: 'R1', name: 'Family', players: [], members: [], host: 'me', settings: { spectatorsCanTalk: true }, capacity: 8, messages: [],
    lastGame: { gameId: 'g1', score: { team1: 1, team2: 2 }, playerStats: {}, position: 1 },
    ...extra,
  });
  beforeEach(() => {
    t = setup();
    t.session.transition(SCREEN.MAIN_ROOM);
    t.session.enterTable(ROLE.PLAYER, 'g1');
  });

  it('GAME_END -> LOBBY is legal; TABLE -> LOBBY is not (the score modal always comes first)', () => {
    expect(TRANSITIONS[SCREEN.GAME_END]).toContain(SCREEN.LOBBY);
    expect(TRANSITIONS[SCREEN.TABLE]).not.toContain(SCREEN.LOBBY);
    expect(EXIT.LOBBY_RETURN).toBe('lobbyReturn');
  });

  it('remembered at the table or on its score modal, for that game only; nothing changes screen', () => {
    expect(t.session.noteLobbyReturn(ret({ lastGame: { gameId: 'other' } }))).toBe(false);
    expect(t.session.noteLobbyReturn(ret())).toBe(true);
    expect(t.session.screen).toBe(SCREEN.TABLE);
    t.session.endGame();
    expect(t.session.endedGameId).toBe('g1');
    expect(t.session.screen).toBe(SCREEN.GAME_END);
    expect(t.session.lobbyReturn.data.lobbyId).toBe('R1');
    expect(t.socket.emit).not.toHaveBeenCalled();
    expect(t.hooks[SCREEN.LOBBY].enter).not.toHaveBeenCalled();
  });

  it('after gameEnd too (the usual order), and never off the table', () => {
    t.session.endGame();
    expect(t.session.noteLobbyReturn(ret())).toBe(true);
    const off = setup();
    off.session.transition(SCREEN.MAIN_ROOM);
    expect(off.session.noteLobbyReturn(ret())).toBe(false);
    expect(off.session.lobbyReturn).toBeNull();
  });

  it('Return: the table goes with EXIT.LOBBY_RETURN, LOBBY shows the remembered lobby, joinLobby asks for it again', () => {
    t.session.endGame();
    t.session.noteLobbyReturn(ret());
    const data = { lobbyId: 'R1', players: [] };
    expect(t.session.returnToReopenedLobby(data)).toBe(SCREEN.LOBBY);
    expect(t.teardownTable).toHaveBeenCalledWith(EXIT.LOBBY_RETURN);
    expect(t.session.screen).toBe(SCREEN.LOBBY);
    expect(t.hooks[SCREEN.LOBBY].enter).toHaveBeenCalledWith(data, expect.objectContaining({ from: SCREEN.GAME_END }));
    expect(t.emitted('joinLobby')).toEqual([{ lobbyId: 'R1' }]);
    expect(t.emitted('joinMainRoom')).toEqual([]);
    // the server learns the score screen is left (as iOS 1.2.2 (12) tells it),
    // before the joinLobby that asks for the lobby again
    expect(t.emitted('lobbyReturnSeen')).toEqual([{}]);
    const order = t.socket.emit.mock.calls.map((c) => c[0]).filter((n) => n === 'lobbyReturnSeen' || n === 'joinLobby');
    expect(order).toEqual(['lobbyReturnSeen', 'joinLobby']);
    expect(t.session.lobbyId).toBe('R1');
    expect(sessionStorage.getItem('lobbyId')).toBe('R1');
    expect(t.session.pendingLobbyRejoin).toBe('R1');
    expect(t.session.lobbyRejoinAfterGame).toBe(true);
    // used: nothing remembered any more
    expect(t.session.lobbyReturn).toBeNull();
    expect(t.session.endedGameId).toBeNull();
    // the lobby's answer clears the re-entry
    t.session.noteLobby('R1');
    expect(t.session.pendingLobbyRejoin).toBeNull();
    expect(t.session.lobbyRejoinAfterGame).toBe(false);
  });

  it('no lobby return: returnToReopenedLobby does nothing (the caller routes to the main room as before)', () => {
    t.session.endGame();
    expect(t.session.returnToReopenedLobby({})).toBeNull();
    expect(t.session.screen).toBe(SCREEN.GAME_END);
    expect(t.socket.emit).not.toHaveBeenCalled();
  });

  it('the lobby started its next game meanwhile: the main room (joinMainRoom first, so it is drawn), then joinLobby asks for that lobby', () => {
    t.session.endGame();
    t.session.noteLobbyReturn(ret());
    t.session.noteLobbyStarted('g9');
    expect(t.session.returnToReopenedLobby({ lobbyId: 'R1' })).toBe(SCREEN.MAIN_ROOM);
    expect(t.teardownTable).toHaveBeenCalledWith(EXIT.GAME_END_RETURN);
    expect(t.session.screen).toBe(SCREEN.MAIN_ROOM);
    expect(t.emitted('joinMainRoom')).toHaveLength(1);
    expect(t.emitted('joinLobby')).toEqual([{ lobbyId: 'R1' }]);
    const names = t.socket.emit.mock.calls.map((c) => c[0]).filter((n) => n === 'joinMainRoom' || n === 'joinLobby');
    expect(names).toEqual(['joinMainRoom', 'joinLobby']);
    // its joinMainRoom took the socket out of that lobby: nothing to tell
    expect(t.emitted('lobbyReturnSeen')).toEqual([]);
    expect(t.session.lobbyRejoinAfterGame).toBe(true);
    expect(sessionStorage.getItem('lobbyId')).toBeNull();
  });

  it('forgotten on leftLobby, on a new table, on leaving the score modal and on sign-out', () => {
    t.session.endGame();
    t.session.noteLobbyReturn(ret());
    t.session.forgetLobbyReturn();
    expect(t.session.lobbyReturn).toBeNull();

    t.session.noteLobbyReturn(ret());
    t.session.enterTable(ROLE.PLAYER, 'g2');
    expect(t.session.lobbyReturn).toBeNull();

    t.session.noteLobbyReturn(ret({ lastGame: { gameId: 'g2' } }));
    t.session.endGame();
    expect(t.session.lobbyReturn).not.toBeNull();
    t.session.exitTable(EXIT.GAME_END_RETURN);
    expect(t.session.lobbyReturn).toBeNull();
    expect(t.emitted('joinMainRoom')).toHaveLength(1);

    t.session.enterTable(ROLE.PLAYER, 'g3');
    t.session.noteLobbyReturn(ret({ lastGame: { gameId: 'g3' } }));
    t.session.clearIdentity();
    expect(t.session._lobbyReturn).toBeNull();
  });
});

describe('session resume', () => {
  let t;
  beforeEach(() => {
    t = setup();
    sessionStorage.setItem('username', 'me');
    sessionStorage.setItem('sessionToken', 'tok');
  });

  it('nothing goes out before start(); restoreSession once per socket id after', () => {
    t.session.resume();
    expect(t.socket.emit).not.toHaveBeenCalled();
    t.session.start();
    t.session.resume();
    expect(t.emitted('restoreSession')).toEqual([{ username: 'me', sessionToken: 'tok' }]);
    t.socket.id = 's2';
    t.session.resume();
    expect(t.emitted('restoreSession')).toHaveLength(2);
  });

  it('the SocketManager connect resumes it', () => {
    t.session.start();
    t.socket.emit.mockClear();
    t.socket.id = 's9';
    t.socketManager._setState(CONNECTION_STATE.CONNECTED);
    expect(t.emitted('restoreSession')).toHaveLength(1);
  });

  it('restored: the server active game first, exactly one rejoinGame per socket', () => {
    t.session.start();
    expect(t.session.onSessionRestored({ username: 'me', activeGameId: 'g1' })).toBe('rejoin');
    expect(t.session.rejoin('g1')).toBe(false);
    expect(t.emitted('rejoinGame')).toEqual([{ gameId: 'g1', username: 'me', sessionToken: 'tok' }]);
    expect(t.gameState.username).toBe('me');
  });

  it('restored: a persisted seat rejoins, a persisted spectate re-spectates', () => {
    sessionStorage.setItem('gameId', 'g1');
    expect(t.session.onSessionRestored({ username: 'me' })).toBe('rejoin');
    sessionStorage.removeItem('gameId');
    sessionStorage.setItem('spectatingGameId', 'g2');
    t.socket.id = 's2';
    expect(t.session.onSessionRestored({ username: 'me' })).toBe('spectate');
    expect(t.emitted('joinAsSpectator')).toEqual([{ gameId: 'g2' }]);
    expect(t.session.pendingSpectate).toBe('g2');
  });

  it('restored: re-enters the current screen', () => {
    t.session.transition(SCREEN.MAIN_ROOM);
    expect(t.session.onSessionRestored({ username: 'me' })).toBe('mainRoom');
    expect(t.emitted('joinMainRoom')).toHaveLength(1);

    t.session.routeArrived();
    t.session.transition(SCREEN.LOBBY);
    t.session.noteLobby('L1');
    expect(t.session.onSessionRestored({ username: 'me' })).toBe('lobby');
    expect(t.emitted('joinLobby')).toEqual([{ lobbyId: 'L1' }]);
    expect(t.session.takePendingLobbyRejoin()).toBe('L1');

    t.session.transition(SCREEN.MAIN_ROOM);
    t.gameState.tournamentId = 't1';
    t.session.transition(SCREEN.TOURNAMENT_LOBBY);
    expect(t.session.onSessionRestored({ username: 'me' })).toBe('tournament');
    expect(t.emitted('joinTournament')).toEqual([{ tournamentId: 't1' }]);
  });

  it('restored after a reload of the tournament lobby: re-enters the tournament, or the main room when it is gone', () => {
    t.session.transition(SCREEN.MAIN_ROOM);
    t.session.transition(SCREEN.TOURNAMENT_LOBBY, { tournamentId: 't9' });
    expect(sessionStorage.getItem('tournamentId')).toBe('t9');
    // a fresh page: BOOT, nothing in memory
    const page = setup();
    sessionStorage.setItem('username', 'me');
    sessionStorage.setItem('sessionToken', 'tok');
    sessionStorage.setItem('tournamentId', 't9');
    expect(page.session.onSessionRestored({ username: 'me' })).toBe('tournament');
    expect(page.emitted('joinTournament')).toEqual([{ tournamentId: 't9' }]);
    expect(page.gameState.tournamentId).toBe('t9');
    expect(page.session.takePendingTournamentRejoin()).toEqual({ tournamentId: 't9', spectator: false });
    expect(page.session.takePendingTournamentRejoin()).toBeNull();
    // leaving for the main room forgets it
    page.session.transition(SCREEN.MAIN_ROOM);
    expect(sessionStorage.getItem('tournamentId')).toBeNull();
  });

  it('restored after a reload of a watched tournament lobby: watches again, never joins', () => {
    t.session.transition(SCREEN.MAIN_ROOM);
    t.session.transition(SCREEN.TOURNAMENT_LOBBY, { tournamentId: 't9', isSpectator: true });
    expect(sessionStorage.getItem('tournamentSpectate')).toBe('t9');
    // the reply to returnToTournament (no flag) keeps it
    t.session.transition(SCREEN.TOURNAMENT_LOBBY, { tournamentId: 't9' });
    expect(t.session.isTournamentSpectator('t9')).toBe(true);
    const page = setup();
    sessionStorage.setItem('username', 'me');
    sessionStorage.setItem('sessionToken', 'tok');
    sessionStorage.setItem('tournamentId', 't9');
    sessionStorage.setItem('tournamentSpectate', 't9');
    expect(page.session.onSessionRestored({ username: 'me' })).toBe('tournamentSpectate');
    expect(page.emitted('spectateTournament')).toEqual([{ tournamentId: 't9' }]);
    expect(page.emitted('joinTournament')).toEqual([]);
    expect(page.session.takePendingTournamentRejoin()).toEqual({ tournamentId: 't9', spectator: true });
    page.session.transition(SCREEN.MAIN_ROOM);
    expect(sessionStorage.getItem('tournamentSpectate')).toBeNull();
  });

  it('restored with a saved gameId and an activeTournamentId: a failed rejoin routes to the tournament', () => {
    const page = setup();
    sessionStorage.setItem('username', 'me');
    sessionStorage.setItem('sessionToken', 'tok');
    sessionStorage.setItem('gameId', 'g7');
    expect(page.session.onSessionRestored({ username: 'me', activeTournamentId: 't1' })).toBe('rejoin');
    expect(page.gameState.tournamentId).toBe('t1');
    expect(page.session.exitTable(EXIT.REJOIN_FAILED)).toBe(SCREEN.TOURNAMENT_LOBBY);
    expect(page.emitted('returnToTournament')).toHaveLength(1);
    expect(page.emitted('joinMainRoom')).toEqual([]);
  });

  it('restored in the main room never re-enters a tournament the tab left', () => {
    t.session.transition(SCREEN.MAIN_ROOM);
    sessionStorage.setItem('tournamentId', 'stale');
    expect(t.session.onSessionRestored({ username: 'me' })).toBe('mainRoom');
    expect(t.emitted('joinTournament')).toHaveLength(0);
  });

  it('restored at a table with nothing to rejoin (a draw before seating): leaves it', () => {
    t.session.transition(SCREEN.MAIN_ROOM);
    t.session.enterTable(ROLE.PLAYER, null);
    expect(t.session.onSessionRestored({ username: 'me' })).toBe('mainRoom');
    expect(t.teardownTable).toHaveBeenCalledWith(EXIT.TABLE_LOST);
    expect(t.session.screen).toBe(SCREEN.MAIN_ROOM);
  });

  it('a repeated rejoinSuccess on the same socket is a duplicate', () => {
    t.session.transition(SCREEN.MAIN_ROOM);
    expect(t.session.noteRejoinSuccess('g1')).toBe(true);
    t.session.enterTable(ROLE.LAZY, 'g1');
    expect(t.session.noteRejoinSuccess('g1')).toBe(false);
    t.socket.id = 's2';
    expect(t.session.noteRejoinSuccess('g1')).toBe(true);
  });
});

describe('connection region', () => {
  it('follows the SocketManager: connected | reconnecting | offline', () => {
    const t = setup();
    const seen = [];
    t.session.onConnectionChange((c) => seen.push(c));
    expect(t.session.connection).toBe(CONNECTION.CONNECTED);
    t.socketManager._setState(CONNECTION_STATE.DISCONNECTED);
    t.socketManager._setState(CONNECTION_STATE.RECONNECTING);
    t.socketManager._setState(CONNECTION_STATE.CONNECTED);
    t.socketManager._emitStateChange('reconnectFailed');
    expect(seen).toEqual([CONNECTION.RECONNECTING, CONNECTION.CONNECTED, CONNECTION.OFFLINE]);

    const u = setup();
    u.socketManager._emitStateChange('disconnect', { reason: 'io server disconnect' });
    expect(u.session.connection).toBe(CONNECTION.OFFLINE);
  });
});

describe('the emit gate across a rejoin', () => {
  function gated() {
    sessionStorage.clear();
    sessionStorage.setItem('username', 'me');
    sessionStorage.setItem('sessionToken', 'tok');
    const raw = vi.fn();
    const socket = { id: 's1', connected: true, on: vi.fn(), off: vi.fn(), emit: raw, io: null };
    const socketManager = new SocketManager();
    socketManager.initialize(socket);
    const session = new ClientSession({ logger: { log: vi.fn(), error: vi.fn(), warn: vi.fn() } });
    session.attach({ socketManager, gameState: new GameState() });
    const sent = () => raw.mock.calls.map(([e]) => e);
    return { session, socket, socketManager, sent };
  }

  it('a restore that rejoins keeps the gate shut until the answer; rejoinSuccess opens it', () => {
    const t = gated();
    expect(t.session.onSessionRestored({ username: 'me', activeGameId: 'g1' })).toBe('rejoin');
    expect(t.session.awaitingRejoin).toBe(true);
    t.socket.emit('chatMessage', { message: 'x' });
    expect(t.sent()).toEqual(['rejoinGame']);
    t.session.noteRejoinSuccess('g1');
    expect(t.session.awaitingRejoin).toBe(false);
    expect(t.sent()).toEqual(['rejoinGame', 'chatMessage']);
  });

  it('a restore with nothing to rejoin flushes at once', () => {
    const t = gated();
    t.socket.id = 's2'; // not restored on this socket yet: held
    t.socket.emit('getLeaderboard', {});
    t.session.onSessionRestored({ username: 'me', activeTournamentId: 't1' });
    expect(t.session.awaitingRejoin).toBe(false);
    expect(t.sent()).toEqual(['joinTournament', 'getLeaderboard']);
  });

  it('no answer to rejoinGame within REJOIN_HOLD_MS: what was held goes anyway', () => {
    vi.useFakeTimers();
    try {
      const t = gated();
      t.session.onSessionRestored({ username: 'me', activeGameId: 'g1' });
      t.socket.emit('chatMessage', { message: 'x' });
      vi.advanceTimersByTime(REJOIN_HOLD_MS - 1);
      expect(t.sent()).toEqual(['rejoinGame']);
      vi.advanceTimersByTime(1);
      expect(t.sent()).toEqual(['rejoinGame', 'chatMessage']);
      expect(t.session.awaitingRejoin).toBe(false);
    } finally {
      vi.useRealTimers();
    }
  });

  it('an engine close during the wait (deploy survival: the new instance parked the rejoin): the old wait never flushes onto the new socket; its own restore and rejoin do, once', () => {
    vi.useFakeTimers();
    try {
      const t = gated();
      t.session.onSessionRestored({ username: 'me', activeGameId: 'g1' });
      t.socket.emit('chatMessage', { message: 'x' });
      expect(t.sent()).toEqual(['rejoinGame']);
      // socket.conn.close() after the 8 s park: a new socket, not restored yet
      t.socket.id = 's2';
      expect(t.session.awaitingRejoin).toBe(false);
      vi.advanceTimersByTime(REJOIN_HOLD_MS);
      expect(t.sent()).toEqual(['rejoinGame']);
      expect(t.session.onSessionRestored({ username: 'me', activeGameId: 'g1' })).toBe('rejoin');
      expect(t.session.awaitingRejoin).toBe(true);
      expect(t.sent()).toEqual(['rejoinGame', 'rejoinGame']);
      t.session.noteRejoinSuccess('g1');
      expect(t.sent()).toEqual(['rejoinGame', 'rejoinGame', 'chatMessage']);
    } finally {
      vi.useRealTimers();
    }
  });

  it('signed out while waiting: the wait ends, nothing held goes out', () => {
    const t = gated();
    t.session.onSessionRestored({ username: 'me', activeGameId: 'g1' });
    t.socket.emit('chatMessage', { message: 'x' });
    t.session.clearIdentity();
    expect(t.session.awaitingRejoin).toBe(false);
    expect(t.socketManager.heldEvents).toEqual([]);
    expect(t.sent()).toEqual(['rejoinGame']);
  });
});
