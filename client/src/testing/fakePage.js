/**
 * Test harness: the real web client entry (main.js) on a fake socket, a
 * fake Phaser scene and a fake voice manager, so tests can drive server
 * events through every registered handler and assert the screen, the DOM
 * and what the page emits. Each test file is one page load (Vitest isolates
 * modules per file); a "reload" test sets sessionStorage before loadPage().
 *
 * Every test file using it must mock, at its top level:
 *   vi.mock('../vendor.js', () => ({}));
 *   vi.mock('../socket/createSocket.js', () => ({ createSocket: () => globalThis.__fakeSocket }));
 *   vi.mock('../voice/VoiceChatManager.js', () => ({ getVoiceChatManager: () => globalThis.__fakeVoice }));
 * (paths relative to the test file).
 */
import { vi } from 'vitest';

export function createFakeSocket({ id = 'sock-1', connected = false } = {}) {
  const listeners = new Map();
  const ioListeners = new Map();
  const add = (map, event, fn) => {
    if (!map.has(event)) map.set(event, []);
    map.get(event).push(fn);
  };
  const socket = {
    id,
    connected,
    emits: [],
    on(event, fn) {
      add(listeners, event, fn);
      return socket;
    },
    once(event, fn) {
      const wrapped = (...args) => {
        socket.off(event, wrapped);
        fn(...args);
      };
      return socket.on(event, wrapped);
    },
    off(event, fn) {
      listeners.set(event, (listeners.get(event) || []).filter((f) => f !== fn));
      return socket;
    },
    onAny() {},
    emit(event, data) {
      socket.emits.push([event, data]);
      return socket;
    },
    connect: vi.fn(),
    disconnect: vi.fn(),
    io: {
      on(event, fn) {
        add(ioListeners, event, fn);
      },
      off() {},
    },
    /** Deliver a server event to every listener. */
    fire(event, data) {
      for (const fn of [...(listeners.get(event) || [])]) fn(data);
    },
    fireIo(event, data) {
      for (const fn of [...(ioListeners.get(event) || [])]) fn(data);
    },
    /** Payloads the page emitted for an event. */
    emitted(event) {
      return socket.emits.filter(([e]) => e === event).map(([, d]) => d);
    },
    emittedNames() {
      return socket.emits.map(([e]) => e).filter((e) => e !== 'clientHello' && e !== 'clientError');
    },
    clearEmits() {
      socket.emits.length = 0;
    },
    /** A new transport connection (a reconnect gets a new socket id). */
    reconnect(newId) {
      socket.connected = false;
      socket.fire('disconnect', 'transport close');
      socket.id = newId;
      socket.connected = true;
      socket.fire('connect');
    },
  };
  return socket;
}

export function createFakeVoice() {
  return {
    active: false,
    peers: new Map(),
    // the microphone (VoiceChatManager: none until the first unmute;
    // setTalk), the mute (muted at the start, owner 2026-11-18)
    talking: false,
    wantTalk: false,
    micDenied: false,
    // the next getUserMedia is refused (tests set it)
    refuseMic: false,
    // the microphone prompt stays up until answerMic() (tests set it)
    holdMic: false,
    micAnswer: null,
    micRequests: 0,
    get micRequestInFlight() { return this.micRequests > 0; },
    answerMic() { const a = this.micAnswer; this.micAnswer = null; a?.(); },
    selfMuted: true,
    localStream: null,
    modeCallbacks: [],
    get wantsTalk() { return this.wantTalk; },
    initialize: vi.fn(async function initialize(_sm, { talk } = {}) {
      if (typeof talk === 'boolean') this.wantTalk = talk;
      this.active = true;
      this.talking = this.wantTalk && !this.refuseMic;
      if (this.wantTalk && this.refuseMic) this.micDenied = true;
      this.localStream = this.talking ? {} : null;
      this.selfMuted = !this.talking;
    }),
    shutdown: vi.fn(function shutdown() {
      this.active = false;
      this.talking = false;
      this.wantTalk = false;
      this.micDenied = false;
      this.selfMuted = true;
      this.localStream = null;
      this.modeCallbacks = [];
    }),
    setTalk: vi.fn(async function setTalk(talk) {
      this.wantTalk = !!talk;
      if (!this.active) return false;
      const was = this.talking;
      if (talk && !this.talking && this.holdMic) await new Promise((r) => { this.micAnswer = r; });
      if (!this.active) return false;
      if (talk && !this.talking) {
        if (this.refuseMic) this.micDenied = true;
        else { this.micDenied = false; this.talking = true; }
      } else if (!talk) {
        this.talking = false;
      }
      this.localStream = this.talking ? {} : null;
      if (!this.talking) this.selfMuted = true;
      if (was !== this.talking || (talk && this.micDenied)) this.modeCallbacks.forEach((cb) => cb({ talking: this.talking, micDenied: this.micDenied }));
      return this.talking;
    }),
    isTalking() { return this.active && this.talking; },
    isListenOnly() { return this.active && !this.talking; },
    isMuted() { return this.selfMuted || !this.talking; },
    setMuted: vi.fn(async function setMuted(muted) {
      if (muted) {
        this.selfMuted = true;
        return true;
      }
      this.selfMuted = false;
      if (!this.talking) {
        this.micRequests++;
        try { await this.setTalk(true); } finally { this.micRequests--; }
      }
      if (!this.talking) this.selfMuted = true;
      return this.isMuted();
    }),
    onModeChange: vi.fn(function onModeChange(cb) { this.modeCallbacks.push(cb); }),
    onAutoplayBlocked: vi.fn(),
    onSpeakingChange: vi.fn(),
    // as VoiceChatManager: a toggle while the prompt is up flips the pending choice
    toggleSelfMute: vi.fn(function toggleSelfMute() { return this.setMuted(this.micRequestInFlight ? !this.selfMuted : !this.isMuted()); }),
    connectToPeer: vi.fn(),
    removePeer: vi.fn(),
    closeMeshCalls: vi.fn(),
    handleOffer: vi.fn(),
    handleAnswer: vi.fn(),
    handleIceCandidate: vi.fn(),
    onIceServers: vi.fn(),
    isUnavailable: vi.fn(() => false),
    getPeers: vi.fn(() => []),
    isSpeaking: vi.fn(() => false),
    isPeerMuted: vi.fn(() => false),
    getPeerVolume: vi.fn(() => 1),
    setPeerVolume: vi.fn(),
    mutePeer: vi.fn(),
    unmutePeer: vi.fn(),
    peerUsername: vi.fn(function peerUsername(id) {
      return this.peers.get(id)?.username || (typeof id === 'string' && id.startsWith('sfu:') ? id.slice(4) : null);
    }),
    setSignalSocket: vi.fn(),
    // Same room (VoiceChatManager.setSameRoom): who is turned down, by username
    sameRoom: null,
    setSameRoom: vi.fn(function setSameRoom(who) {
      this.sameRoom = who instanceof Set ? (u) => who.has(u) : (typeof who === 'function' ? who : null);
    }),
    isPeerSameRoom: vi.fn(function isPeerSameRoom(id) {
      const u = this.peerUsername(id);
      return !!u && !!this.sameRoom?.(u);
    }),
    sfu: createFakeSfu(),
  };
}

/**
 * The SFU room as the page sees it (voice/sfu/SfuTransport.js's page-facing
 * part): the mode an sfuRoster or a mesh event decides, the roster's status
 * and members, the change callbacks; only the roster of the room on screen
 * is used (the lobby's, or with a gameId this table's: enterRoom ..
 * exitRoom), as the real one. No PeerConnection.
 */
export function createFakeSfu() {
  const sfu = {
    place: null,
    gameId: null,
    table: {},
    mode: null,
    status: null,
    cap: null,
    roster: new Map(),
    callbacks: [],
    meshEvents: 0,
    onChange: vi.fn((cb) => { sfu.callbacks.push(cb); }),
    notify() { sfu.callbacks.forEach((cb) => cb()); },
    hasCompany: vi.fn(() => sfu.mode === 'sfu' && sfu.status === 'admitted' && sfu.roster.size > 0),
    members: vi.fn(() => [...sfu.roster.keys()].map((username) => ({ username, state: 'live' }))),
    bindTable: vi.fn((o) => { sfu.table = o; }),
    enterRoom: vi.fn((place = 'lobby') => { sfu.place = place; sfu.mode = null; sfu.notify(); }),
    awaitRoster: vi.fn(),
    exitRoom: vi.fn(() => { sfu.place = null; sfu.gameId = null; sfu.mode = null; sfu.status = null; sfu.roster = new Map(); sfu.notify(); }),
    onMeshEvent: vi.fn(() => { sfu.meshEvents++; sfu.mode = 'mesh'; sfu.gameId = null; sfu.status = null; sfu.roster = new Map(); sfu.notify(); }),
    onRoster: vi.fn((d) => {
      const gameId = d.gameId ?? null;
      const here = gameId === null ? sfu.place === 'lobby' : sfu.place === 'table' && sfu.table.getTableGameId() === gameId;
      if (!here) {
        if (gameId === null && sfu.place === 'table' && sfu.mode === 'sfu' && sfu.gameId !== null && d.status !== 'out') sfu.table.onTableRoomLost();
        return false;
      }
      sfu.gameId = gameId;
      sfu.mode = 'sfu';
      sfu.status = d.status;
      sfu.cap = d.cap ?? null;
      sfu.roster = new Map((d.members || []).map((m) => [m.username, m]));
      sfu.notify();
      return d.status !== 'out';
    }),
    onMember: vi.fn((d) => {
      if (sfu.mode !== 'sfu' || sfu.status !== 'admitted' || (d.gameId ?? null) !== sfu.gameId) return;
      if (d.event === 'left') sfu.roster.delete(d.member.username);
      else sfu.roster.set(d.member.username, d.member);
      sfu.notify();
    }),
    onReply: vi.fn(),
    start: vi.fn(),
    stop: vi.fn(),
  };
  return sfu;
}

// Any property is a (cached) vi.fn: stands in for a scene manager
function autoMock() {
  const cache = {};
  return new Proxy(cache, {
    get(target, key) {
      if (key === 'then' || typeof key === 'symbol') return undefined;
      if (!(key in target)) target[key] = vi.fn();
      return target[key];
    },
  });
}

/**
 * A fake GameScene: every method is a vi.fn (handleCreateUI runs its UI
 * callback, as the real fade does), the managers are auto-mocks, and
 * scene.restart re-registers the same object with fresh managers on the
 * next tick (Phaser restarts a scene on its next step and create() calls
 * setGameScene).
 */
export function createFakeScene() {
  const freshManagers = () => ({
    cardManager: autoMock(),
    bidManager: autoMock(),
    trickManager: autoMock(),
    opponentManager: autoMock(),
    layoutManager: autoMock(),
    effectsManager: autoMock(),
    drawManager: autoMock(),
  });
  const base = {
    _playerInfo: null,
    restarts: 0,
    game: null,
    children: { removeAll: vi.fn() },
    ...freshManagers(),
  };
  const scene = new Proxy(base, {
    get(target, key) {
      if (key === 'then' || typeof key === 'symbol') return undefined;
      if (!(key in target)) target[key] = vi.fn();
      return target[key];
    },
  });
  base.handleCreateUI = vi.fn((data, onUIReady) => onUIReady?.());
  base.createPlayerInfoBox = vi.fn(() => {
    base._playerInfo = { avatarContainer: null };
  });
  base.clearPlayerInfo = vi.fn(() => {
    base._playerInfo = null;
  });
  base.scene = {
    restart: vi.fn(() => {
      base.restarts++;
      setTimeout(() => {
        Object.assign(base, freshManagers());
        base._playerInfo = null;
        window.ModernUtils.setGameScene(scene);
      }, 0);
    }),
  };
  return scene;
}

export const tick = (ms = 0) => new Promise((resolve) => setTimeout(resolve, ms));

/**
 * Make window.sessionStorage and window.localStorage throw on access (a
 * browser with site data blocked: a SecurityError). Returns the undo.
 */
export function blockWebStorage() {
  const saved = ['sessionStorage', 'localStorage'].map((name) => [name, Object.getOwnPropertyDescriptor(globalThis, name)]);
  for (const [name] of saved) {
    Object.defineProperty(globalThis, name, {
      configurable: true,
      get() { throw new DOMException(`The operation is insecure (${name})`, 'SecurityError'); },
    });
  }
  return () => {
    for (const [name, desc] of saved) {
      if (desc) Object.defineProperty(globalThis, name, desc);
      else delete globalThis[name];
    }
  };
}

/**
 * Load the page: sessionStorage first (a reload; with a session, the
 * device's saved copy in localStorage too unless `savedSession: false`),
 * then main.js and the window load event. Returns the page's handles.
 */
export async function loadPage({ session = {}, connected = true, socketId = 'sock-1', realScene = false, createScene = true, savedSession = true, blockStorage = false } = {}) {
  if (realScene) {
    // The real GameScene and managers on testing/fakePhaser.js
    const { installFakePhaser } = await import('./fakePhaser.js');
    installFakePhaser();
  } else {
    globalThis.Phaser = { Scene: class {}, Game: class {}, AUTO: 0, Scale: {} };
  }
  sessionStorage.clear();
  try { globalThis.localStorage?.clear(); } catch { /* no storage in this environment */ }
  for (const [k, v] of Object.entries(session)) sessionStorage.setItem(k, v);
  // A signed-in tab's session is the device's saved one too (every sign-in
  // writes it, a new tab adopts it), unless the test says otherwise. (Node
  // 25+ shadows jsdom's localStorage with an unusable one: a test that
  // needs it stubs a plain one before loadPage.)
  if (savedSession && session.username && session.sessionToken) {
    try {
      globalThis.localStorage?.setItem('bab.savedSession', JSON.stringify({ username: session.username, sessionToken: session.sessionToken }));
    } catch { /* no storage in this environment */ }
  }
  const socket = createFakeSocket({ id: socketId, connected });
  const voice = createFakeVoice();
  globalThis.__fakeSocket = socket;
  globalThis.__fakeVoice = voice;
  // jsdom has no WebRTC/getUserMedia: the voice manager is faked
  window.alert = vi.fn();
  // Site data blocked: reading either storage throws, as browsers do
  if (blockStorage) blockWebStorage();

  // The boot entry runs startApp after the load event (boot/boot.js)
  (await import('../main.js')).startApp();

  const { getClientSession } = await import('../state/ClientSession.js');
  const { getGameState } = await import('../state/GameState.js');
  const { getSocketManager } = await import('../socket/SocketManager.js');
  let scene;
  let makeScene = () => scene;
  if (realScene) {
    const { GameScene } = await import('../phaser/scenes/GameScene.js');
    scene = new GameScene();
    // Phaser runs create() once its preload is done (createScene: false: later)
    makeScene = () => {
      scene.create();
      return scene;
    };
    if (createScene) makeScene();
  } else {
    scene = createFakeScene();
    window.ModernUtils.setGameScene(scene);
  }

  return {
    socket,
    voice,
    scene,
    createScene: makeScene,
    session: getClientSession(),
    gameState: getGameState(),
    socketManager: getSocketManager(),
  };
}

// ---------- payload builders (the server's shapes, trimmed) ----------

export function players(names = ['me', 'bob', 'cat', 'dan']) {
  return names.map((username, i) => ({ position: i + 1, username, socketId: `s-${username}`, pic: 1 }));
}

export function mainRoomPayload(extra = {}) {
  return { messages: [], recentMessages: [], lobbies: [], onlineCount: 1, onlineUsers: ['me'], inProgressGames: [], tournaments: [], ...extra };
}

export function clientState({ gameId = 'g1', position = 1, names, isLazy, tournamentId, gameLog } = {}) {
  const state = {
    gameId,
    position,
    hand: [{ suit: 'spades', rank: 'A' }, { suit: 'hearts', rank: '2' }],
    trump: { suit: 'clubs', rank: '5' },
    dealer: 2,
    currentTurn: 3,
    bidding: false,
    playedCards: [null, null, null, null],
    score: { team1: 10, team2: 20 },
    tricks: { team1: 0, team2: 0 },
    playerBids: ['1', '1', '1', '1'],
    currentHand: 2,
    gameLog: gameLog || [{ message: 'Hand 1 started' }, { message: 'Hand 2 started' }],
    players: players(names),
  };
  if (isLazy !== undefined) state.isLazy = isLazy;
  if (tournamentId !== undefined) state.tournamentId = tournamentId;
  return state;
}

export function spectatorState({ gameId = 'g2', names = ['ann', 'bob', 'cat', 'dan'] } = {}) {
  return {
    gameId,
    players: players(names),
    trump: { suit: 'clubs', rank: '5' },
    score: { team1: 0, team2: 0 },
    tricks: { team1: 0, team2: 0 },
    playerBids: [],
    bidding: true,
    currentHand: 1,
    dealer: 1,
    playedCards: [null, null, null, null],
    gameLog: [{ message: 'Game started!' }],
  };
}

export function seatDeal({ gameId = 'g1', position = 1 } = {}) {
  return {
    gameId,
    players: ['s-me', 's-bob', 's-cat', 's-dan'],
    hand: [{ suit: 'spades', rank: 'A' }],
    trump: { suit: 'clubs', rank: '5' },
    score1: 0,
    score2: 0,
    dealer: 2,
    position,
    currentHand: 1,
    hsiValues: { 1: 1, 2: 1, 3: 1, 4: 1 },
    playerInfo: players().map(({ position: p, username, pic }) => ({ position: p, username, pic })),
  };
}

export function tournamentPayload({ tournamentId = 't1', creator = 'me', phase = 'lobby' } = {}) {
  return {
    tournamentId,
    creatorUsername: creator,
    phase,
    players: [{ username: 'me', isReady: false, isCreator: creator === 'me', connected: true }],
    messages: [],
    scoreboard: [],
    currentRound: 0,
    totalRounds: 4,
  };
}

/** Litter the page with every piece of game-owned DOM an exit must remove. */
export function litterTableDom() {
  const make = (id, cls) => {
    const el = document.createElement('div');
    if (id) el.id = id;
    if (cls) el.className = cls;
    document.body.appendChild(el);
    return el;
  };
  make('transition-overlay');
  make('spectating-indicator');
  make('resignation-dialog').dataset.position = '2';
  make(null, 'chat-bubble');
  make(null, 'chat-bubble bid');
}

/** What an exit must leave: no table DOM, no gameId copy anywhere. */
export function tableLeftovers(page) {
  return {
    transitionOverlay: !!document.getElementById('transition-overlay'),
    spectatingIndicator: !!document.getElementById('spectating-indicator'),
    resignationDialog: !!document.getElementById('resignation-dialog'),
    bubbles: document.querySelectorAll('.chat-bubble').length,
    gameFeed: !!document.getElementById('gameFeed'),
    storageGameId: sessionStorage.getItem('gameId'),
    storageSpectatingGameId: sessionStorage.getItem('spectatingGameId'),
    socketManagerGameId: page.socketManager._gameId,
    gameStateGameId: page.gameState.gameId,
  };
}

export const CLEAN = {
  transitionOverlay: false,
  spectatingIndicator: false,
  resignationDialog: false,
  bubbles: 0,
  gameFeed: false,
  storageGameId: null,
  storageSpectatingGameId: null,
  socketManagerGameId: null,
  gameStateGameId: null,
};
