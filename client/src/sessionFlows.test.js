/**
 * Screen and reconnect flows of the real page (main.js + every handler
 * module) on a fake socket and scene: server events in, the screen, the
 * DOM and the emits out (roadmap item 15). The client session
 * (state/ClientSession.js) is the one owner of the screen and the table.
 */
import { describe, it, expect, beforeAll, beforeEach, vi } from 'vitest';
import {
  loadPage, tick, mainRoomPayload, clientState, spectatorState, seatDeal,
  tournamentPayload, litterTableDom, tableLeftovers, CLEAN,
} from './testing/fakePage.js';

vi.mock('./vendor.js', () => ({}));
vi.mock('./socket/createSocket.js', () => ({ createSocket: () => globalThis.__fakeSocket }));
vi.mock('./voice/VoiceChatManager.js', () => ({ getVoiceChatManager: () => globalThis.__fakeVoice }));

let page;
let socket;
let SCREEN;
let ROLE;
let socketCount = 1;
const nextSocketId = () => `sock-${++socketCount}`;

beforeAll(async () => {
  page = await loadPage({ connected: false });
  socket = page.socket;
  ({ SCREEN, ROLE } = await import('./state/ClientSession.js'));
});

/** A known start: signed in on a fresh socket, in the main room. */
async function signIn(name = 'me') {
  // forceLogout is the page's own full reset: every screen and table goes
  socket.fire('forceLogout');
  await tick();
  socket.reconnect(nextSocketId());
  socket.clearEmits();
  socket.fire('signInResponse', { success: true, username: name, sessionToken: `tok-${name}`, blockedUsers: [] });
  expect(socket.emitted('joinMainRoom')).toHaveLength(1);
  socket.fire('mainRoomJoined', mainRoomPayload());
  expect(page.session.screen).toBe(SCREEN.MAIN_ROOM);
  socket.clearEmits();
  page.voice.shutdown.mockClear();
}

/** Lobby -> draw -> first deal at seat 1. */
async function playGame({ gameId = 'g1', tournament = false } = {}) {
  if (!tournament) socket.fire('lobbyCreated', { lobbyId: 'L1', players: [{ username: 'me', isReady: true }], messages: [] });
  socket.fire('allPlayersReady', { gameId });
  socket.fire('startDraw', { start: true });
  socket.fire('createUI', {});
  socket.fire('gameStart', seatDeal({ gameId }));
}

/** Seated through a rejoin (gameId persisted the way a reload needs it). */
async function rejoinSeat({ gameId = 'g1', isLazy, tournamentId = null } = {}) {
  socket.reconnect(nextSocketId());
  expect(socket.emitted('restoreSession')).toHaveLength(1);
  socket.fire('restoreSessionResponse', { success: true, username: 'me', activeGameId: gameId, blockedUsers: [] });
  expect(socket.emitted('rejoinGame')).toEqual([{ gameId, username: 'me', sessionToken: 'tok-me' }]);
  socket.fire('rejoinSuccess', clientState({ gameId, isLazy, tournamentId }));
  await vi.waitFor(() => expect(document.getElementById('gameFeed')).not.toBeNull());
  socket.clearEmits();
}

function gameEndPayload(tournamentId = null) {
  return { score: { team1: 300, team2: 120 }, playerStats: {}, tournamentId };
}

function returnButton() {
  return document.querySelector('#finalScoreOverlay .kit-modal__actions button, #finalScore button');
}

beforeEach(async () => {
  await signIn();
});

describe('rejoin and /leave', () => {
  it('rejoin then /leave shows the main room, and a later reconnect does not rejoin the left game', async () => {
    await rejoinSeat();
    expect(page.session.screen).toBe(SCREEN.TABLE);
    expect(sessionStorage.getItem('gameId')).toBe('g1');

    socket.fire('leftGame');
    expect(socket.emitted('joinMainRoom')).toHaveLength(1);
    socket.fire('mainRoomJoined', mainRoomPayload());

    expect(page.session.screen).toBe(SCREEN.MAIN_ROOM);
    expect(document.getElementById('mainRoomContainer')).not.toBeNull();
    expect(tableLeftovers(page)).toEqual(CLEAN);

    socket.clearEmits();
    socket.reconnect(nextSocketId());
    socket.fire('restoreSessionResponse', { success: true, username: 'me', blockedUsers: [] });
    expect(socket.emitted('rejoinGame')).toHaveLength(0);
    expect(socket.emitted('joinMainRoom')).toHaveLength(1);
  });

  it("a rejoinFailed 'Already connected' keeps the table and the gameId", async () => {
    await rejoinSeat();
    socket.fire('rejoinFailed', { reason: 'Already connected' });
    expect(page.session.screen).toBe(SCREEN.TABLE);
    expect(sessionStorage.getItem('gameId')).toBe('g1');
    expect(socket.emitted('joinMainRoom')).toHaveLength(0);
  });
});

describe('reconnect order: restoreSession first, then rejoin / re-spectate / re-enter', () => {
  it('a reconnect while in the main room re-registers (restoreSession) and receives chat', () => {
    socket.reconnect(nextSocketId());
    // restoreSession is the first thing the new socket sends
    expect(socket.emittedNames()[0]).toBe('restoreSession');
    expect(socket.emitted('restoreSession')).toEqual([{ username: 'me', sessionToken: 'tok-me' }]);

    socket.fire('restoreSessionResponse', { success: true, username: 'me', blockedUsers: [] });
    expect(socket.emitted('joinMainRoom')).toHaveLength(1);
    socket.fire('mainRoomJoined', mainRoomPayload());
    socket.fire('mainRoomMessage', { username: 'bob', message: 'back again', timestamp: Date.now() });

    // (the chat writes textContent: the line's text is in the DOM)
    const spans = [...document.querySelectorAll('#mainRoomChatMessages span')];
    expect(spans.map((s) => s.textContent)).toContain('back again');
  });

  it('restoreSession goes out once per socket id', () => {
    const id = nextSocketId();
    socket.reconnect(id);
    socket.fire('connect');
    expect(socket.emitted('restoreSession')).toHaveLength(1);
  });

  it('a spectator reconnect re-spectates (spectators never persist gameId)', async () => {
    socket.fire('spectatorJoined', spectatorState({ gameId: 'g2' }));
    expect(page.session.screen).toBe(SCREEN.TABLE);
    expect(page.session.role).toBe(ROLE.SPECTATOR);
    expect(sessionStorage.getItem('spectatingGameId')).toBe('g2');
    // the spectator's deal: gameId but no position
    socket.fire('gameStart', { gameId: 'g2', trump: { suit: 'clubs', rank: '5' }, score1: 0, score2: 0, dealer: 1, currentHand: 1, hand: [], playerInfo: [] });
    expect(sessionStorage.getItem('gameId')).toBeNull();
    expect(page.socketManager._gameId).toBeNull();
    await vi.waitFor(() => expect(document.getElementById('gameFeed')).not.toBeNull());

    socket.clearEmits();
    socket.reconnect(nextSocketId());
    socket.fire('restoreSessionResponse', { success: true, username: 'me', blockedUsers: [] });
    expect(socket.emitted('rejoinGame')).toHaveLength(0);
    expect(socket.emitted('joinAsSpectator')).toEqual([{ gameId: 'g2' }]);

    socket.fire('spectatorJoined', spectatorState({ gameId: 'g2' }));
    await vi.waitFor(() => expect(document.getElementById('gameFeed')).not.toBeNull());
    expect(page.session.role).toBe(ROLE.SPECTATOR);
    expect(document.querySelectorAll('#gameFeed')).toHaveLength(1);
    expect(document.querySelectorAll('#spectating-indicator')).toHaveLength(1);
  });

  it('a re-spectate of a game that ended meanwhile lands in the main room and says why (info, iOS\'s words)', async () => {
    const { clearToasts } = await import('./ui/kit/toast.js');
    socket.fire('spectatorJoined', spectatorState({ gameId: 'g2' }));
    socket.reconnect(nextSocketId());
    socket.fire('restoreSessionResponse', { success: true, username: 'me', blockedUsers: [] });
    socket.clearEmits();
    clearToasts();
    socket.fire('serverError', { code: 'rejected', message: 'Game not found', handler: null });
    expect(socket.emitted('joinMainRoom')).toHaveLength(1);
    expect(page.session.screen).toBe(SCREEN.MAIN_ROOM);
    expect(tableLeftovers(page)).toEqual(CLEAN);
    expect(document.querySelector('.kit-toast.toast-info').textContent).toBe('The game ended while you were offline');
    clearToasts();
  });

  it('a reconnect in a lobby re-enters it, or lands in the main room when it closed', () => {
    socket.fire('lobbyCreated', { lobbyId: 'L9', players: [{ username: 'me', isReady: false }], messages: [] });
    expect(page.session.screen).toBe(SCREEN.LOBBY);

    socket.reconnect(nextSocketId());
    socket.fire('restoreSessionResponse', { success: true, username: 'me', blockedUsers: [] });
    expect(socket.emitted('joinLobby')).toEqual([{ lobbyId: 'L9' }]);
    socket.fire('lobbyCreated', { lobbyId: 'L9', players: [{ username: 'me', isReady: false }], messages: [] });
    expect(page.session.screen).toBe(SCREEN.LOBBY);
    expect(document.getElementById('gameLobbyContainer')).not.toBeNull();

    socket.clearEmits();
    socket.reconnect(nextSocketId());
    socket.fire('restoreSessionResponse', { success: true, username: 'me', blockedUsers: [] });
    socket.fire('serverError', { code: 'rejected', message: 'Lobby not found', handler: null });
    expect(socket.emitted('joinMainRoom')).toHaveLength(1);
    expect(page.session.screen).toBe(SCREEN.MAIN_ROOM);
    expect(document.getElementById('gameLobbyContainer')).toBeNull();
    // a refusal, amber (not red)
    const closed = [...document.querySelectorAll('.kit-toast')].find((t) => t.textContent === 'The lobby closed while you were offline');
    expect(closed.classList.contains('toast-warning')).toBe(true);
  });

  it('a reconnect in the tournament lobby rejoins the tournament', () => {
    socket.fire('tournamentJoined', tournamentPayload());
    socket.reconnect(nextSocketId());
    socket.fire('restoreSessionResponse', { success: true, username: 'me', blockedUsers: [] });
    expect(socket.emitted('joinTournament')).toEqual([{ tournamentId: 't1' }]);
    expect(socket.emitted('joinMainRoom')).toHaveLength(0);
  });
});

describe('table entry and exit', () => {
  it('game end as a lazy player removes the spectating pill', async () => {
    await rejoinSeat({ isLazy: true });
    expect(page.session.role).toBe(ROLE.LAZY);
    await vi.waitFor(() => expect(document.getElementById('spectating-indicator')).not.toBeNull());

    socket.fire('gameEnd', gameEndPayload());
    expect(page.session.screen).toBe(SCREEN.GAME_END);
    expect(document.getElementById('spectating-indicator')).toBeNull();
    // nothing to rejoin from the score modal
    expect(sessionStorage.getItem('gameId')).toBeNull();

    returnButton().click();
    expect(socket.emitted('joinMainRoom')).toHaveLength(1);
    socket.fire('mainRoomJoined', mainRoomPayload());
    expect(document.getElementById('mainRoomContainer')).not.toBeNull();
    expect(tableLeftovers(page)).toEqual(CLEAN);
  });

  it('signing in twice in one tab still creates a game log', async () => {
    await playGame();
    expect(document.getElementById('gameFeed')).not.toBeNull();

    // The saved session is refused on a reconnect: the sign-in screen
    socket.reconnect(nextSocketId());
    socket.fire('restoreSessionResponse', { success: false, message: 'Invalid session token' });
    expect(page.session.screen).toBe(SCREEN.SIGN_IN);
    expect(document.getElementById('sign-in-container')).not.toBeNull();
    expect(document.getElementById('gameFeed')).toBeNull();
    await tick();

    socket.fire('signInResponse', { success: true, username: 'me', sessionToken: 'tok-me', blockedUsers: [] });
    socket.fire('mainRoomJoined', mainRoomPayload());
    await playGame({ gameId: 'g9' });
    expect(document.getElementById('gameFeed')).not.toBeNull();
    expect(document.getElementById('gameFeed').textContent).toContain('Game started!');
  });

  it('spectate then /leave, then a new game, shows the own box and the bid grid', async () => {
    socket.fire('spectatorJoined', spectatorState({ gameId: 'g2' }));
    await vi.waitFor(() => expect(document.getElementById('gameFeed')).not.toBeNull());
    expect(page.gameState.isSpectator).toBe(true);

    socket.fire('chatMessage', { message: '/leave' }); // nothing: the server answers
    socket.fire('leftGame');
    expect(page.gameState.isSpectator).toBe(false);
    expect(socket.emitted('joinMainRoom')).toHaveLength(1);
    socket.fire('mainRoomJoined', mainRoomPayload());
    await tick();

    await playGame({ gameId: 'g3' });
    const { scene } = page;
    expect(scene.createPlayerInfoBox).toHaveBeenCalled();
    expect(scene.layoutManager.createDomBackgrounds).toHaveBeenLastCalledWith({ skipHandArea: false });
    // the bid grid comes with this deal's trump flip (no window event)
    expect(scene.bidManager.showBidUI).not.toHaveBeenCalled();
    const [, { onFlipped }] = scene.displayTrumpCard.mock.calls.at(-1);
    onFlipped();
    expect(scene.bidManager.showBidUI).toHaveBeenCalledWith(1, expect.any(Function));
    expect(sessionStorage.getItem('gameId')).toBe('g3');
    expect(sessionStorage.getItem('spectatingGameId')).toBeNull();
  });

  it('/leave from a tournament game returns to the tournament lobby', async () => {
    socket.fire('tournamentJoined', tournamentPayload());
    socket.fire('tournamentGameAssignment', { gameId: 'g7', tournamentId: 't1', roundNumber: 1 });
    await playGame({ gameId: 'g7', tournament: true });
    expect(document.getElementById('tournamentLobbyContainer')).toBeNull();
    socket.clearEmits();

    socket.fire('leftGame');
    expect(socket.emitted('returnToTournament')).toHaveLength(1);
    expect(socket.emitted('joinMainRoom')).toHaveLength(0);
    expect(page.session.screen).toBe(SCREEN.TOURNAMENT_LOBBY);

    socket.fire('tournamentJoined', tournamentPayload({ phase: 'round_active' }));
    expect(document.getElementById('tournamentLobbyContainer')).not.toBeNull();
    expect(tableLeftovers(page)).toEqual(CLEAN);
  });

  it('abortGame then tournamentCancelled sends one joinMainRoom at most', async () => {
    socket.fire('tournamentJoined', tournamentPayload());
    socket.fire('tournamentGameAssignment', { gameId: 'g7', tournamentId: 't1', roundNumber: 1 });
    await playGame({ gameId: 'g7', tournament: true });
    socket.clearEmits();

    socket.fire('abortGame', { reason: 'Tournament cancelled' });
    socket.fire('tournamentCancelled', {});
    const routes = socket.emitted('joinMainRoom').length + socket.emitted('returnToTournament').length;
    expect(socket.emitted('joinMainRoom').length).toBeLessThanOrEqual(1);
    expect(routes).toBe(1);

    // The server answers the returnToTournament of a cancelled tournament
    socket.fire('tournamentLeft', {});
    socket.fire('mainRoomJoined', mainRoomPayload());
    expect(page.session.screen).toBe(SCREEN.MAIN_ROOM);
    expect(document.getElementById('mainRoomContainer')).not.toBeNull();
    expect(page.gameState.tournamentId).toBeNull();
  });

  it('abortGame then tournamentCancelled before the draw (still in the tournament lobby) sends one route', () => {
    socket.fire('tournamentJoined', tournamentPayload());
    socket.fire('tournamentGameAssignment', { gameId: 'g7', tournamentId: 't1', roundNumber: 1 });
    socket.fire('allPlayersReady', { gameId: 'g7' });
    socket.clearEmits();

    socket.fire('abortGame', { reason: 'Tournament cancelled' });
    socket.fire('tournamentCancelled', {});
    expect(socket.emitted('joinMainRoom').length + socket.emitted('returnToTournament').length).toBe(1);
  });

  it('a reconnect at a tournament draw whose table ended offline returns to the tournament lobby', async () => {
    socket.fire('tournamentJoined', tournamentPayload());
    socket.fire('tournamentGameAssignment', { gameId: 'g7', tournamentId: 't1', roundNumber: 1 });
    socket.fire('allPlayersReady', { gameId: 'g7' });
    socket.fire('startDraw', { start: true });
    expect(page.session.screen).toBe(SCREEN.TABLE);
    // kept from allPlayersReady on (a reload before the deal rejoins the draw)
    expect(sessionStorage.getItem('gameId')).toBe('g7');

    socket.reconnect(nextSocketId());
    socket.fire('restoreSessionResponse', { success: true, username: 'me', activeTournamentId: 't1', blockedUsers: [] });
    // the table it drew at: asked for first, gone, then back to the tournament
    expect(socket.emitted('rejoinGame').at(-1)).toMatchObject({ gameId: 'g7' });
    socket.fire('rejoinFailed', { reason: 'Game no longer exists' });
    expect(socket.emitted('joinTournament')).toHaveLength(0);
    expect(socket.emitted('returnToTournament')).toHaveLength(1);
    expect(page.session.screen).toBe(SCREEN.TOURNAMENT_LOBBY);
    socket.fire('tournamentJoined', tournamentPayload({ phase: 'round_active' }));
    expect(document.getElementById('tournamentLobbyContainer')).not.toBeNull();
    expect(tableLeftovers(page)).toEqual(CLEAN);
  });

  it('a tournament spectator who watches a table and types /leave gets the lobby without player controls', async () => {
    socket.fire('tournamentJoined', { ...tournamentPayload({ creator: 'bob' }), players: [{ username: 'bob', isReady: false, isCreator: true }], isSpectator: true });
    expect(document.getElementById('tournamentMainBtn').dataset.action).toBe('join');
    socket.fire('spectatorJoined', spectatorState({ gameId: 'g7' }));
    await vi.waitFor(() => expect(document.getElementById('gameFeed')).not.toBeNull());
    socket.clearEmits();

    socket.fire('leftGame');
    expect(socket.emitted('returnToTournament')).toHaveLength(1);
    // the server's reply to returnToTournament carries no isSpectator flag
    socket.fire('tournamentJoined', { ...tournamentPayload({ creator: 'bob', phase: 'round_active' }), players: [{ username: 'bob', isReady: false, isCreator: true }] });
    expect(document.getElementById('tournamentLobbyContainer')).not.toBeNull();
    expect(document.getElementById('tournamentMainBtn').dataset.action).toBe('join');

    // leaving it forgets the spectator flag: a later real join is a player's
    socket.fire('tournamentLeft', {});
    socket.fire('mainRoomJoined', mainRoomPayload());
    expect(sessionStorage.getItem('tournamentSpectate')).toBeNull();
    socket.fire('tournamentJoined', tournamentPayload({ creator: 'bob' }));
    expect(document.getElementById('tournamentMainBtn').dataset.action).toBe('ready');
  });

  it('a tournament spectator who joins it is a player from then on', () => {
    const others = [{ username: 'bob', isReady: false, isCreator: true }];
    socket.fire('tournamentJoined', { ...tournamentPayload({ creator: 'bob', phase: 'between_rounds' }), players: others, isSpectator: true });
    document.getElementById('tournamentMainBtn').click();
    expect(socket.emitted('joinTournament')).toEqual([{ tournamentId: 't1', seat: true }]);
    socket.fire('tournamentJoined', tournamentPayload({ creator: 'bob', phase: 'between_rounds' }));
    expect(document.getElementById('tournamentMainBtn').dataset.action).toBe('ready');
    expect(document.getElementById('tournamentLeaveBtn').textContent).toBe('Leave');
    expect(sessionStorage.getItem('tournamentSpectate')).toBeNull();
  });

  it('tournamentCancelled in the tournament lobby sends exactly one joinMainRoom', () => {
    socket.fire('tournamentJoined', tournamentPayload());
    socket.fire('tournamentCancelled', {});
    expect(socket.emitted('joinMainRoom')).toHaveLength(1);
    expect(page.session.screen).toBe(SCREEN.MAIN_ROOM);
    expect(document.getElementById('tournamentLobbyContainer')).toBeNull();
  });

  it('a new tournament round while the score modal is up tears the finished table down first', async () => {
    socket.fire('tournamentJoined', tournamentPayload());
    socket.fire('tournamentGameAssignment', { gameId: 'g7', tournamentId: 't1', roundNumber: 1 });
    await playGame({ gameId: 'g7', tournament: true });
    socket.fire('gameEnd', gameEndPayload('t1'));
    expect(returnButton().textContent).toBe('Return to Tournament');

    socket.fire('tournamentGameAssignment', { gameId: 'g8', tournamentId: 't1', roundNumber: 2 });
    socket.fire('allPlayersReady', { gameId: 'g8' });
    socket.fire('startDraw', { start: true });
    expect(page.session.screen).toBe(SCREEN.TABLE);
    expect(returnButton()).toBeNull();
    // the draw reaches the restarted scene
    await vi.waitFor(() => expect(page.scene.handleStartDraw).toHaveBeenCalled());
    expect(page.gameState.tournamentId).toBe('t1');
  });

  it('playerReconnected dismisses that seat\'s resignation dialog', async () => {
    await rejoinSeat();
    socket.fire('resignationAvailable', { position: 2, username: 'bob' });
    expect(document.getElementById('resignation-dialog')).not.toBeNull();
    socket.fire('playerReconnected', { position: 3, username: 'cat' });
    expect(document.getElementById('resignation-dialog')).not.toBeNull();
    socket.fire('playerReconnected', { position: 2, username: 'bob' });
    expect(document.getElementById('resignation-dialog')).toBeNull();
  });

  it('Replace with Bot is offered only to a seat owner: a spectator never sees it, a seated or lazy owner does', async () => {
    // a pure spectator gets the room-wide broadcast too, but the server
    // refuses its forceResign ("Not a player in this game")
    socket.fire('spectatorJoined', spectatorState({ gameId: 'g2' }));
    expect(page.session.isSpectator).toBe(true);
    socket.clearEmits();
    socket.fire('resignationAvailable', { position: 2, username: 'bob' });
    socket.fire('resignationAvailable', { position: 3, username: 'cat', idle: true });
    expect(document.getElementById('resignation-dialog')).toBeNull();
    expect(socket.emitted('forceResign')).toHaveLength(0);

    await signIn();
    await rejoinSeat();
    socket.fire('resignationAvailable', { position: 2, username: 'bob' });
    expect(document.getElementById('resignation-dialog')).not.toBeNull();
    document.getElementById('resign-confirm-btn').click();
    expect(socket.emitted('forceResign')).toEqual([{ position: 2 }]);

    await signIn();
    await rejoinSeat({ isLazy: true });
    expect(page.session.role).toBe(ROLE.LAZY);
    socket.fire('resignationAvailable', { position: 2, username: 'bob' });
    expect(document.getElementById('resignation-dialog')).not.toBeNull();
  });

  it('restorePlayerState rebuilds the table in place: same seat, gameId kept, the open offer stays', async () => {
    await rejoinSeat();
    socket.fire('resignationAvailable', { position: 2, username: 'bob' });
    page.voice.shutdown.mockClear();
    socket.fire('restorePlayerState', clientState({ gameId: 'g1' }));
    expect(page.session.screen).toBe(SCREEN.TABLE);
    expect(page.session.role).toBe(ROLE.PLAYER);
    expect(sessionStorage.getItem('gameId')).toBe('g1');
    expect(document.getElementById('resignation-dialog')).not.toBeNull();
    expect(page.voice.shutdown).not.toHaveBeenCalled();
    await vi.waitFor(() => expect(document.getElementById('gameFeed')).not.toBeNull());
  });

  it('a stale mainRoomJoined at the table is ignored', async () => {
    await rejoinSeat();
    socket.fire('mainRoomJoined', mainRoomPayload());
    expect(page.session.screen).toBe(SCREEN.TABLE);
    expect(document.getElementById('mainRoomContainer')).toBeNull();
  });
});

describe('each exit path leaves no table DOM and no gameId copy', () => {
  const exits = [
    ['game end Return to Lobby', async () => {
      socket.fire('gameEnd', gameEndPayload());
      litterTableDom();
      returnButton().click();
      return { route: 'joinMainRoom' };
    }],
    ['/leave (leftGame)', async () => {
      socket.fire('leftGame');
      return { route: 'joinMainRoom' };
    }],
    ['abortGame', async () => {
      socket.fire('abortGame', { reason: 'All players left' });
      return { route: 'joinMainRoom' };
    }],
    ['rejoinFailed', async () => {
      socket.reconnect(nextSocketId());
      socket.fire('restoreSessionResponse', { success: true, username: 'me', activeGameId: 'g1', blockedUsers: [] });
      socket.fire('rejoinFailed', { reason: 'Game no longer exists' });
      return { route: 'joinMainRoom' };
    }],
    ['forceLogout (sign-in screen)', async () => {
      socket.fire('forceLogout');
      return { route: null, screen: 'signIn' };
    }],
    ['a refused session restore (sign-in screen)', async () => {
      socket.reconnect(nextSocketId());
      socket.fire('restoreSessionResponse', { success: false, message: 'Invalid session token' });
      return { route: null, screen: 'signIn' };
    }],
    ['reconnect_failed (sign-in screen)', async () => {
      socket.fireIo('reconnect_failed');
      return { route: null, screen: 'signIn' };
    }],
    ['tournamentCancelled on the score modal', async () => {
      page.gameState.tournamentId = 't1';
      socket.fire('gameEnd', gameEndPayload('t1'));
      litterTableDom();
      socket.fire('tournamentCancelled', {});
      return { route: 'joinMainRoom' };
    }],
    ['returnToTournament (game end in a tournament)', async () => {
      socket.fire('gameEnd', gameEndPayload('t1'));
      litterTableDom();
      returnButton().click();
      return { route: 'returnToTournament', screen: 'tournamentLobby' };
    }],
  ];

  it.each(exits)('%s', async (_name, exit) => {
    await rejoinSeat();
    litterTableDom();
    sessionStorage.setItem('spectatingGameId', 'stale');
    expect(tableLeftovers(page)).not.toEqual(CLEAN);
    socket.clearEmits();

    const { route, screen = 'mainRoom' } = await exit();

    expect(tableLeftovers(page)).toEqual(CLEAN);
    expect(page.session.screen).toBe(screen);
    expect(page.voice.shutdown).toHaveBeenCalled();
    if (route) expect(socket.emitted(route)).toHaveLength(1);
    else expect(socket.emitted('joinMainRoom')).toHaveLength(0);
    // the scene restarts and registers again
    await tick();
    expect(window.gameScene).toBe(page.scene);
  });
});

describe('identity and errors', () => {
  it('the username survives a game (lobby ready state and voice read it)', async () => {
    await playGame();
    socket.fire('leftGame');
    expect(page.gameState.username).toBe('me');
    const { getUIManager } = await import('./ui/UIManager.js');
    expect(getUIManager()._username).toBe('me');
  });

  it('UIManager reads the screen from the client session', async () => {
    const { getUIManager, SCREENS } = await import('./ui/UIManager.js');
    expect(getUIManager().getCurrentScreen()).toBe(SCREENS.MAIN_ROOM);
    socket.fire('lobbyCreated', { lobbyId: 'L1', players: [], messages: [] });
    expect(getUIManager().isScreen(SCREENS.GAME_LOBBY)).toBe(true);
  });

  it('a specific server error message reaches the player, as a refusal (amber, not red)', async () => {
    const { clearToasts } = await import('./ui/kit/toast.js');
    clearToasts();
    socket.fire('serverError', { code: 'rejected', message: 'Not all players are ready', handler: null });
    // (the page's one toast queue, ui/kit/toast.js)
    const toast = document.querySelector('.kit-toast.toast-warning');
    expect(toast.textContent).toBe('Not all players are ready');
    clearToasts();
  });

  describe('severity routing of serverError (owner 2026-11-19: amber refusals, red real errors)', () => {
    let clearToasts;
    beforeAll(async () => {
      ({ clearToasts } = await import('./ui/kit/toast.js'));
    });
    const shown = () => {
      const t = document.querySelector('.kit-toast');
      return t && { text: t.textContent, type: ['info', 'success', 'warning', 'error'].find((k) => t.classList.contains(`toast-${k}`)) };
    };
    const fire = (payload) => {
      clearToasts();
      socket.fire('serverError', payload);
      const out = shown();
      clearToasts();
      return out;
    };

    it('the table is full in a bigger lobby: information (you watch this game)', () => {
      expect(fire({ code: 'rejected', message: "The table is full — you'll watch this game", handler: 'playerReady' }))
        .toEqual({ text: "The table is full — you'll watch this game", type: 'info' });
      expect(fire({ code: 'rejected', message: 'Lobby is full', handler: 'joinLobby' })).toEqual({ text: 'Lobby is full', type: 'warning' });
    });

    it('validation: never Joi\'s text; chat says the limit, anything else "That wasn\'t accepted"', () => {
      const joi = 'Validation failed: "message" length must be less than or equal to 500 characters long';
      for (const handler of ['chatMessage', 'lobbyChat', 'mainRoomChat', 'tournamentChat']) {
        expect(fire({ code: 'validation', message: joi, handler })).toEqual({ text: 'That message is too long (500 characters max).', type: 'warning' });
      }
      expect(fire({ code: 'validation', message: 'Validation failed: "lobbyId" is required', handler: 'joinLobby' }))
        .toEqual({ text: "That wasn't accepted. Try again.", type: 'warning' });
    });

    it('the Players page\'s picture requests (playerCards) never toast: a refusal keeps the initials', () => {
      expect(fire({ code: 'rateLimit', message: 'Too many requests, please slow down', handler: 'playerCards' })).toBeNull();
      expect(fire({ code: 'validation', message: 'Validation failed', handler: 'playerCards' })).toBeNull();
    });

    it('a rate limit is a nudge (amber); a server failure is red', () => {
      expect(fire({ code: 'rateLimit', message: 'Too many requests, please slow down', handler: 'chatMessage' }))
        .toEqual({ text: 'Too many requests. Please slow down.', type: 'warning' });
      expect(fire({ code: 'server', message: 'An error occurred processing your request', handler: 'createLobby' }))
        .toEqual({ text: 'Something went wrong. Try again.', type: 'error' });
      expect(fire({ code: 'rejected', handler: null })).toEqual({ text: 'Something went wrong. Try again.', type: 'error' });
    });

    it('a refused tournament re-entry says which (iOS\'s words)', async () => {
      const cases = [
        ['Tournament not found', 'The tournament closed while you were offline'],
        ['Tournament is not accepting players', 'The tournament started without you'],
        ['Already in a lobby', "Couldn't get back into the tournament"],
      ];
      for (const [refusal, text] of cases) {
        await signIn();
        socket.fire('tournamentJoined', tournamentPayload());
        socket.reconnect(nextSocketId());
        socket.fire('restoreSessionResponse', { success: true, username: 'me', blockedUsers: [] });
        expect(socket.emitted('joinTournament')).toEqual([{ tournamentId: 't1' }]);
        clearToasts();
        socket.fire('serverError', { code: 'rejected', message: refusal, handler: 'joinTournament' });
        expect(shown()).toEqual({ text, type: 'warning' });
        clearToasts();
      }
    });

    it('my refused bid or play at the table: iOS\'s words, amber, for 3 s', async () => {
      await playGame();
      clearToasts();
      vi.useFakeTimers();
      try {
        socket.fire('actionRejected', { action: 'play', reason: 'not_your_turn' });
        expect(shown()).toEqual({ text: 'Not your turn', type: 'warning' });
        vi.advanceTimersByTime(3200);
        expect(shown()).toBeNull();
      } finally {
        vi.useRealTimers();
        clearToasts();
      }
    });
  });

  it('the Players page\'s pictures: a refused playerCards is asked once more after the window, and a reconnect asks again for what never came (review of PR #454)', async () => {
    const { clearToasts } = await import('./ui/kit/toast.js');
    const { removePlayerSearchPage } = await import('./ui/screens/PlayerSearchPage.js');
    await signIn();
    socket.fire('mainRoomJoined', mainRoomPayload({ onlineCount: 3, onlineUsers: ['me', 'bob', 'cat'] }));
    socket.clearEmits();
    vi.useFakeTimers();
    try {
      document.getElementById('mainRoomOnlineCount').click();
      expect(socket.emitted('playerCards')).toEqual([{ usernames: ['me', 'bob', 'cat'] }]);
      clearToasts();
      socket.fire('serverError', { code: 'rateLimit', message: 'Too many requests, please slow down', handler: 'playerCards' });
      expect(document.querySelector('.kit-toast')).toBeNull();
      vi.advanceTimersByTime(9999);
      expect(socket.emitted('playerCards')).toHaveLength(1);
      vi.advanceTimersByTime(1);
      expect(socket.emitted('playerCards')).toHaveLength(2);
      socket.fire('playerCardsResponse', { success: true, players: [{ username: 'me', profilePic: 3, customProfilePic: null, gamesPlayed: 1, wins: 0 }] });
      // the socket drops before bob's and cat's answer: the reconnect's main room asks again
      socket.reconnect(nextSocketId());
      socket.fire('restoreSessionResponse', { success: true, username: 'me', blockedUsers: [] });
      socket.fire('mainRoomJoined', mainRoomPayload({ onlineCount: 3, onlineUsers: ['me', 'bob', 'cat'] }));
      vi.advanceTimersByTime(300);
      expect(socket.emitted('playerCards').at(-1)).toEqual({ usernames: ['bob', 'cat'] });
    } finally {
      vi.useRealTimers();
      removePlayerSearchPage();
      clearToasts();
    }
  });

  it('my picture in the header: asked for once on entering the main room, drawn from its card, updated by a change; no toast for a refusal', async () => {
    const { clearToasts } = await import('./ui/kit/toast.js');
    const { _resetMyPictureForTests } = await import('./state/myPicture.js');
    _resetMyPictureForTests();
    await signIn();
    socket.clearEmits();
    const src = () => document.querySelector('#mainRoomProfileButton img')?.getAttribute('src') ?? null;
    socket.fire('mainRoomJoined', mainRoomPayload({ onlineCount: 1, onlineUsers: ['me'] }));
    expect(socket.emitted('playerCards')).toEqual([{ usernames: ['me'] }]);
    clearToasts();
    socket.fire('serverError', { code: 'rateLimit', message: 'Too many requests, please slow down', handler: 'playerCards' });
    expect(document.querySelector('.kit-toast')).toBeNull();
    expect(src()).toBeNull();
    // still unknown on the next entry: asked again, then never
    socket.fire('mainRoomJoined', mainRoomPayload({ onlineCount: 1, onlineUsers: ['me'] }));
    expect(socket.emitted('playerCards')).toHaveLength(2);
    socket.fire('playerCardsResponse', { success: true, players: [{ username: 'me', profilePic: 3, customProfilePic: null, gamesPlayed: 1, wins: 0 }] });
    expect(src()).toBe('assets/avatars/v1/profile3.webp');
    socket.fire('mainRoomJoined', mainRoomPayload({ onlineCount: 1, onlineUsers: ['me'] }));
    expect(socket.emitted('playerCards')).toHaveLength(2);
    expect(src()).toBe('assets/avatars/v1/profile3.webp');
    socket.fire('profilePicUpdateResponse', { success: true, profilePic: 8 });
    expect(src()).toBe('assets/avatars/v1/profile8.webp');
    socket.fire('profilePicUploadResponse', { success: true, customProfilePic: 'data:image/png;base64,AA' });
    expect(src()).toBe('data:image/png;base64,AA');
    // another player's card is never mine
    socket.fire('playerCardsResponse', { success: true, players: [{ username: 'bob', profilePic: 1, customProfilePic: null }] });
    expect(src()).toBe('data:image/png;base64,AA');
    clearToasts();
  });

  it('Records on the page: the tab asks, a stale reply is dropped, a refused request offers Try again, a late one opens nothing', async () => {
    const { clearToasts } = await import('./ui/kit/toast.js');
    const { removeLeaderboardPage } = await import('./ui/screens/LeaderboardPage.js');
    await signIn();
    socket.fire('mainRoomJoined', mainRoomPayload({ onlineCount: 1, onlineUsers: ['me'] }));
    socket.clearEmits();
    const records = { allTime: null, thisYear: null, thisMonth: null };
    try {
      document.getElementById('mainRoomLeaderboardButton').click();
      socket.fire('leaderboardResponse', { success: true, leaderboard: [], scope: 'all' });
      document.querySelector('#leaderboardPageModal [data-tab="records"]').click();
      expect(socket.emitted('getRecords')).toEqual([{ scope: 'all' }]);
      socket.fire('recordsResponse', { success: true, records, totalGames: 4, scope: 'bots' }); // not the choice
      expect(document.querySelector('.records-grid')).toBeNull();
      socket.fire('serverError', { code: 'rateLimit', message: 'Too many requests, please slow down', handler: 'getRecords' });
      document.getElementById('recordsRetryButton').click();
      expect(socket.emitted('getRecords')).toHaveLength(2);
      socket.fire('recordsResponse', { success: true, records, totalGames: 4, scope: 'all' });
      expect(document.querySelector('.records-total').textContent).toBe('4 games played');
      removeLeaderboardPage();
      socket.fire('recordsResponse', { success: true, records, totalGames: 4, scope: 'all' });
      expect(document.querySelector('.kit-modal')).toBeNull();
    } finally {
      removeLeaderboardPage();
      clearToasts();
    }
  });

  it('Game History, on the page: the profile\'s row asks, the server\'s replies draw the list, a game and a hand (the whole wiring)', async () => {
    const { closeGameHistoryPage } = await import('./ui/screens/GameHistoryPage.js');
    const { removeProfilePage } = await import('./ui/screens/ProfilePage.js');
    const { historyGame, historyRow } = await import('./testing/historyGame.js');
    await signIn();
    socket.fire('mainRoomJoined', mainRoomPayload({ onlineCount: 1, onlineUsers: ['me'] }));
    socket.clearEmits();
    try {
      document.getElementById('mainRoomProfileButton').click();
      expect(socket.emitted('getProfile')).toEqual([{ scope: 'all' }]);
      socket.fire('profileResponse', { success: true, profile: { username: 'me', profilePic: 3, stats: {} }, scope: 'all' });
      document.getElementById('profileGameHistoryButton').click();
      expect(socket.emitted('getGameHistory')).toEqual([{}]);
      expect(document.querySelector('.history-note').textContent).toBe('Loading…');
      socket.fire('gameHistoryResponse', { success: true, games: [historyRow()], more: false });
      expect(document.querySelectorAll('.history-game')).toHaveLength(1);
      document.querySelector('.history-game').click();
      expect(socket.emitted('getGameDetail')).toEqual([{ gameId: 'g-1' }]);
      socket.fire('gameDetailResponse', { success: true, gameId: 'g-1', game: historyGame() });
      expect(document.querySelectorAll('.scorecard__row:not(.is-redeal)')).toHaveLength(2);
      document.querySelector('.scorecard__open').click();
      expect(document.querySelectorAll('.history-tricks__row')).toHaveLength(2);
      // a refused request shows in the page
      document.querySelector('.history-back').click();
      document.querySelector('.history-back').click();
      socket.fire('serverError', { code: 'rateLimit', message: 'Too many requests, please slow down', handler: 'getGameHistory' });
      expect(document.querySelector('.history-note.is-error')).not.toBeNull();
    } finally {
      closeGameHistoryPage();
      removeProfilePage();
    }
  });

  it('a block list the server pushes after an admin rename (silent) updates without a toast; a player\'s own block still toasts', async () => {
    const { clearToasts } = await import('./ui/kit/toast.js');
    const { isUserBlocked } = await import('./main.js');
    clearToasts();
    socket.fire('blockListUpdated', { success: true, blockedUsers: ['Cyrus'], silent: true });
    expect(isUserBlocked('Cyrus')).toBe(true);
    expect(document.querySelector('.kit-toast')).toBeNull();
    socket.fire('blockListUpdated', { success: true, blockedUsers: ['Cyrus', 'Zed'] });
    expect(isUserBlocked('Zed')).toBe(true);
    expect(document.querySelector('.kit-toast').textContent).toBe('Block list updated');
    clearToasts();
  });

  it('the own profile\'s Settings lists the block list and follows blockListUpdated; a refused unblock is usable again (the whole wiring)', async () => {
    const { clearToasts } = await import('./ui/kit/toast.js');
    const { removeProfilePage } = await import('./ui/screens/ProfilePage.js');
    const names = () => [...document.querySelectorAll('#blockedPlayersList .blocked-list__name')].map((n) => n.textContent);
    try {
      socket.fire('blockListUpdated', { success: true, blockedUsers: ['Cyrus', 'Zed'], silent: true });
      socket.fire('profileResponse', { success: true, profile: { username: 'me', profilePic: 3, stats: {} }, scope: 'all' });
      expect(names()).toEqual(['Cyrus', 'Zed']);
      socket.clearEmits();
      document.querySelector('#blockedPlayersList button').click();
      expect(socket.emitted('unblockUser')).toEqual([{ username: 'Cyrus' }]);
      socket.fire('blockListUpdated', { success: false, message: 'Nope' });
      expect(names()).toEqual(['Cyrus', 'Zed']);
      expect(document.querySelector('#blockedPlayersList button').disabled).toBe(false);
      socket.fire('blockListUpdated', { success: true, blockedUsers: ['Zed'] });
      expect(names()).toEqual(['Zed']);
      expect(document.getElementById('blockedPlayersCount').textContent).toBe('1');
    } finally {
      removeProfilePage();
      socket.fire('blockListUpdated', { success: true, blockedUsers: [], silent: true });
      clearToasts();
    }
  });

  it('a failed restore says why when the server says something to act on (a renamed account), not for an expired session', async () => {
    const { clearToasts } = await import('./ui/kit/toast.js');
    clearToasts();
    socket.reconnect(nextSocketId());
    socket.fire('restoreSessionResponse', { success: false, message: 'Invalid session token' });
    expect(page.session.screen).toBe(SCREEN.SIGN_IN);
    expect(document.querySelector('.kit-toast')).toBeNull();
    await signIn();
    socket.reconnect(nextSocketId());
    socket.fire('restoreSessionResponse', { success: false, message: 'This account is now called Cyrus. Sign in as Cyrus.' });
    expect(page.session.screen).toBe(SCREEN.SIGN_IN);
    expect(document.querySelector('.kit-toast').textContent).toBe('This account is now called Cyrus. Sign in as Cyrus.');
    clearToasts();
    await signIn();
  });

  it("a spectator's score header names the seats, not '<me>/null'", async () => {
    socket.fire('spectatorJoined', spectatorState({ gameId: 'g2' }));
    // a spectator deal names the seats (setPlayerData at view seat 1)
    socket.fire('gameStart', {
      gameId: 'g2', trump: { suit: 'clubs', rank: '5' }, score1: 0, score2: 0, dealer: 1, currentHand: 1, hand: [],
      playerInfo: spectatorState().players.map(({ position, username, pic }) => ({ position, username, pic })),
    });
    // the spectator's view seat is someone else's: the identity stays
    expect(page.gameState.username).toBe('me');
    const { GameScene } = await import('./phaser/scenes/GameScene.js');
    const spy = vi.spyOn(window, 'updateGameLogScoreFromLegacy');
    GameScene.prototype.renderScoreHeader.call({ state: page.gameState });
    const [teamNames, oppNames] = spy.mock.calls.at(-1);
    expect(teamNames).toBe('ann/cat');
    expect(oppNames).toBe('bob/dan');
    spy.mockRestore();
  });
});

describe('main room: re-entering my own full lobby (PR 205 follow-up)', () => {
  const lobby = (id, names) => ({
    id, name: `${id} game`, playerCount: names.length, maxPlayers: 4, createdAt: 1,
    players: names.map((username) => ({ username, ready: false })),
  });
  const cardButton = (id) => document.querySelector(`#mainRoomLobbyList [data-lobby-id="${id}"] button`);

  it('a full lobby that seats me shows an enabled Rejoin that sends joinLobby; another full lobby stays Full', () => {
    socket.fire('mainRoomJoined', mainRoomPayload({
      lobbies: [lobby('mine', ['me', 'ann', 'bob', 'cat']), lobby('theirs', ['dan', 'eve', 'fay', 'gus']), lobby('open', ['hal'])],
    }));
    const rejoin = cardButton('mine');
    expect(rejoin.textContent).toBe('Rejoin');
    expect(rejoin.disabled).toBe(false);
    const full = cardButton('theirs');
    expect(full.textContent).toBe('Full');
    expect(full.disabled).toBe(true);
    expect(cardButton('open').textContent).toBe('Join');

    socket.clearEmits();
    rejoin.click();
    expect(socket.emitted('joinLobby')).toEqual([{ lobbyId: 'mine' }]);
    full.click();
    expect(socket.emitted('joinLobby')).toHaveLength(1);
  });

  it('lobbiesUpdated keeps it: Rejoin while my seat is there, Full once it is not', () => {
    socket.fire('mainRoomJoined', mainRoomPayload());
    socket.fire('lobbiesUpdated', { lobbies: [lobby('mine', ['ann', 'me', 'bob', 'cat'])], inProgressGames: [], tournaments: [] });
    expect(cardButton('mine').textContent).toBe('Rejoin');
    socket.fire('lobbiesUpdated', { lobbies: [lobby('mine', ['ann', 'dan', 'bob', 'cat'])], inProgressGames: [], tournaments: [] });
    expect(cardButton('mine').textContent).toBe('Full');
    expect(cardButton('mine').disabled).toBe(true);
  });

  it('only a seat with my name counts (not the lobby name, not another player)', () => {
    const named = { ...lobby('x', ['ann', 'bob', 'cat', 'dan']), name: 'me' };
    socket.fire('mainRoomJoined', mainRoomPayload({ lobbies: [named, lobby('y', ['mee', 'ann', 'bob', 'cat'])] }));
    expect(cardButton('x').textContent).toBe('Full');
    expect(cardButton('y').textContent).toBe('Full');
  });
});
