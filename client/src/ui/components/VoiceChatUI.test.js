import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';

// The manager as the buttons read it: muted at the start (owner 2026-11-18)
const fakeVoice = {
  active: true,
  selfMuted: true,
  localStream: null,
  isMuted() { return this.selfMuted || !this.localStream; },
  toggleSelfMute: vi.fn(async function toggleSelfMute() {
    this.localStream = this.localStream || {};
    this.selfMuted = !this.selfMuted;
    return this.isMuted();
  }),
  getAudioDevices: async () => [],
  getActiveDeviceId: () => null,
  getPeers: () => [],
  isSpeaking: () => false,
  isPeerMuted: () => false,
  isUnavailable: () => false,
  getPeerVolume: () => 1,
};
vi.mock('../../voice/VoiceChatManager.js', () => ({ getVoiceChatManager: () => fakeVoice }));

const { createMuteButton, removeMuteButton, reattachMuteButton, setVoiceTalkView, resetVoiceTalkView, listenOnlyLabel, showVoiceOverlay, removeVoiceOverlay, createDeviceButton, setMicNotice, MIC_SILENT_TOAST, MIC_SILENT_LINE } = await import('./VoiceChatUI.js');
const { clearToasts, openModal, toast, toastQueueLength } = await import('../kit/index.js');
const { applyHudLayout, clearHud } = await import('../tableHud.js');
const { computeTableLayout, contains } = await import('../../phaser/layout/computeTableLayout.js');
const { getClientSession, resetClientSession, SCREEN, ROLE } = await import('../../state/ClientSession.js');
const { readClientFile } = await import('../../testing/files.js');
const { showGameLobby, removeGameLobby } = await import('../screens/GameLobby.js');

/** The session at a table (as gameStart / a rejoin leaves it). */
function sitDown(role = ROLE.PLAYER) {
  resetClientSession();
  getClientSession().enterTable(role);
}

describe('voice buttons (ui-20)', () => {
  let container;
  beforeEach(() => {
    container = document.createElement('div');
    container.id = 'game-container';
    document.body.appendChild(container);
  });
  afterEach(() => {
    removeMuteButton();
    clearHud();
    container.remove();
    resetClientSession();
  });

  it('at a table: in the HUD voice slot under my HSI (device, then mute), sized by the layout, not the global 44 px rule', () => {
    sitDown();
    const L = computeTableLayout({ w: 1120, h: 790 });
    applyHudLayout(L);
    createMuteButton();
    const slot = document.querySelector('#table-hud > .hud-voice');
    expect([...slot.children].map((b) => b.id)).toEqual(['voice-device-btn', 'voice-mute-btn']);
    const hud = document.getElementById('table-hud');
    expect(hud.style.getPropertyValue('--voice-x')).toBe(`${L.voice.rect.x}px`);
    expect(hud.style.getPropertyValue('--voice-y')).toBe(`${L.voice.rect.y}px`);
    // the slot is my box's last row, inside the canvas, clear of the log column
    expect(contains(L.seats.self.block, L.voice.rect)).toBe(true);
    expect(L.voice.rect.x + L.voice.rect.w).toBeLessThanOrEqual(L.w);
    // a kit icon button drawn at the layout's size (--voice-btn: table.css), with a 44 px hit target
    const mute = document.getElementById('voice-mute-btn');
    expect(mute.classList.contains('kit-icon-btn')).toBe(true);
    expect(mute.classList.contains('voice-btn')).toBe(true);
    expect(mute.dataset.place).toBe('hud');
    // muted at the start (owner 2026-11-18)
    expect(mute.getAttribute('aria-label')).toBe('Unmute microphone (M)');
    expect(mute.getAttribute('aria-pressed')).toBe('true');
    const css = readClientFile('styles/table.css');
    expect(css).toMatch(/\.voice-btn\.kit-icon-btn \{\s*--icon-btn-size: var\(--voice-btn/);
    // positioned (not static), so each button's 44 px hit extension stays on it
    expect(css).toMatch(/\.hud-voice > \.voice-btn \{[^}]*position: relative;/);
    expect(Array.from({ length: mute.style.length }, (_, i) => mute.style[i]).filter((k) => !k.startsWith('--'))).toEqual([]);
  });

  it('a spectator\'s slot is the table\'s bottom-right corner; a relayout moves it', () => {
    sitDown(ROLE.SPECTATOR);
    applyHudLayout(computeTableLayout({ w: 1120, h: 790, isSpectator: true }));
    createMuteButton();
    const hud = document.getElementById('table-hud');
    const before = hud.style.getPropertyValue('--voice-x');
    const L = computeTableLayout({ w: 800, h: 600, isSpectator: true });
    applyHudLayout(L);
    reattachMuteButton();
    expect(hud.style.getPropertyValue('--voice-x')).not.toBe(before);
    expect(hud.style.getPropertyValue('--voice-x')).toBe(`${L.voice.rect.x}px`);
    expect(document.getElementById('voice-mute-btn').parentElement.className).toBe('hud-voice');
  });

  it('with no table (the lobby): the page\'s bottom-right corner', () => {
    createMuteButton();
    const mute = document.getElementById('voice-mute-btn');
    const device = document.getElementById('voice-device-btn');
    expect(mute.parentElement).toBe(document.body);
    // (table.css: body > .voice-btn at the page's bottom right, --voice-right from the edge)
    expect([mute.dataset.place, mute.style.getPropertyValue('--voice-right')]).toEqual(['page', '20px']);
    expect([device.dataset.place, device.style.getPropertyValue('--voice-right')]).toEqual(['page', '62px']);
    expect(document.getElementById('table-hud')).toBeNull();
  });

  it('in the lobby a relayout (a resize, a tab return) leaves them at the page\'s bottom right', () => {
    // voice runs in the lobby; GameScene.relayout() runs on every resize
    // and tab return whatever the screen, and lays a HUD out
    resetClientSession();
    getClientSession().transition(SCREEN.MAIN_ROOM);
    getClientSession().transition(SCREEN.LOBBY);
    createMuteButton();
    applyHudLayout(computeTableLayout({ w: 1440, h: 900 }));
    reattachMuteButton();
    const mute = document.getElementById('voice-mute-btn');
    const device = document.getElementById('voice-device-btn');
    expect(mute.parentElement).toBe(document.body);
    expect(device.parentElement).toBe(document.body);
    expect([mute.dataset.place, mute.style.getPropertyValue('--voice-right')]).toEqual(['page', '20px']);
    expect([device.dataset.place, device.style.getPropertyValue('--voice-right')]).toEqual(['page', '62px']);
    expect(document.querySelector('.hud-voice')).toBeNull();
    // ...and they move into the slot once the table is up
    getClientSession().enterTable(ROLE.PLAYER);
    reattachMuteButton();
    expect(mute.parentElement.className).toBe('hud-voice');
  });

  it('under the score modal (game end) they stay in the table\'s slot', () => {
    sitDown();
    applyHudLayout(computeTableLayout({ w: 1120, h: 790 }));
    createMuteButton();
    getClientSession().transition(SCREEN.GAME_END);
    applyHudLayout(computeTableLayout({ w: 1000, h: 700 }));
    reattachMuteButton();
    expect(document.getElementById('voice-mute-btn').parentElement.className).toBe('hud-voice');
  });
});

describe('voice buttons in the full-window game lobby (its header, clear of Send)', () => {
  const socket = { emit: () => {} };
  const openLobby = () => showGameLobby({ lobbyId: 'L1', players: [{ username: 'me', ready: false }], messages: [] }, socket, 'me');
  const ids = (node) => [...node.children].map((b) => b.id);
  beforeEach(() => {
    resetClientSession();
    getClientSession().transition(SCREEN.MAIN_ROOM);
    getClientSession().transition(SCREEN.LOBBY);
  });
  afterEach(() => {
    removeMuteButton();
    removeGameLobby();
    clearHud();
    document.body.replaceChildren();
    resetClientSession();
  });

  it('voice started in the lobby: in the lobby header\'s slot (device, then mute), not the window corner over the chat\'s Send', () => {
    openLobby();
    createMuteButton(); // startVoice resolves after the lobby is shown
    const slot = document.querySelector('#gameLobbyContainer > .screen-header #lobbyVoiceSlot');
    expect(slot).not.toBeNull();
    expect(ids(slot)).toEqual(['voice-device-btn', 'voice-mute-btn']);
    expect(document.querySelector('body > .voice-btn')).toBeNull();
    expect(document.getElementById('voice-mute-btn').dataset.place).toBe('lobby');
    // nowhere near the chat column (and so its Send)
    expect(document.querySelector('#gameLobbyContainer .screen-chat .voice-btn')).toBeNull();
    // a relayout (GameScene runs it on every resize) leaves them there
    applyHudLayout(computeTableLayout({ w: 1440, h: 900 }));
    reattachMuteButton();
    expect(ids(slot)).toEqual(['voice-device-btn', 'voice-mute-btn']);
  });

  it('a re-render (a reconnect\'s lobbyJoined) carries them into the new lobby, not behind it', () => {
    openLobby();
    createMuteButton();
    const mute = document.getElementById('voice-mute-btn');
    openLobby();
    const containers = document.querySelectorAll('#gameLobbyContainer');
    expect(containers.length).toBe(1);
    expect(ids(document.getElementById('lobbyVoiceSlot'))).toEqual(['voice-device-btn', 'voice-mute-btn']);
    expect(document.getElementById('voice-mute-btn')).toBe(mute);
    expect(containers[0].contains(mute)).toBe(true);
  });

  it('the lobby gives way to its game: they outlive it and move into the table\'s HUD slot', () => {
    openLobby();
    createMuteButton();
    removeGameLobby(); // the LOBBY exit hook; voice carries on into the game
    const mute = document.getElementById('voice-mute-btn');
    const device = document.getElementById('voice-device-btn');
    expect([mute?.parentElement, device?.parentElement]).toEqual([document.body, document.body]);
    expect([mute.style.getPropertyValue('--voice-right'), device.style.getPropertyValue('--voice-right')]).toEqual(['20px', '62px']);
    const table = document.createElement('div');
    table.id = 'game-container';
    document.body.appendChild(table);
    getClientSession().enterTable(ROLE.PLAYER);
    applyHudLayout(computeTableLayout({ w: 1120, h: 790 }));
    reattachMuteButton();
    expect(ids(document.querySelector('#table-hud > .hud-voice'))).toEqual(['voice-device-btn', 'voice-mute-btn']);
  });

  it('table.css: the slot\'s buttons sit in the header row (not the window-corner absolute rule)', () => {
    const css = readClientFile('styles/table.css').replace(/\/\*[\s\S]*?\*\//g, '');
    const slotRule = css.match(/\.lobby-voice > \.voice-btn\s*\{([^}]*)\}/)?.[1] || '';
    expect(slotRule).toMatch(/position:\s*relative/);
    expect(css).toMatch(/\.lobby-voice\s*\{[^}]*display:\s*flex/);
  });
});

describe('the mic button: muted at the start, a click unmutes (owner 2026-11-18)', () => {
  const flush = async () => { for (let i = 0; i < 5; i++) await Promise.resolve(); };
  afterEach(() => {
    removeVoiceOverlay();
    removeMuteButton();
    resetVoiceTalkView();
    fakeVoice.toggleSelfMute.mockClear();
    fakeVoice.selfMuted = true;
    fakeVoice.localStream = null;
  });

  it('a new button shows the muted microphone ("Unmute microphone (M)", pressed), not the listen-only headphones', () => {
    createMuteButton();
    const mute = document.getElementById('voice-mute-btn');
    expect(mute.getAttribute('aria-label')).toBe('Unmute microphone (M)');
    expect(mute.getAttribute('aria-pressed')).toBe('true');
    expect(mute.hasAttribute('aria-disabled')).toBe(false);
    expect(mute.classList.contains('is-listen-only')).toBe(false);
    expect(mute.querySelector('line').getAttribute('x1')).toBe('1'); // the slashed mic
  });

  it('a click runs main.js\'s onToggleMute (it asks for the mic) and the button follows its answer', async () => {
    const onToggleMute = vi.fn(async () => false);
    createMuteButton();
    setVoiceTalkView({ onToggleMute });
    const mute = document.getElementById('voice-mute-btn');
    mute.click();
    await flush();
    expect(onToggleMute).toHaveBeenCalledTimes(1);
    expect(fakeVoice.toggleSelfMute).not.toHaveBeenCalled();
    expect(mute.getAttribute('aria-label')).toBe('Mute microphone (M)');
    expect(mute.getAttribute('aria-pressed')).toBe('false');
  });

  it('without onToggleMute the manager\'s own toggle runs', async () => {
    createMuteButton();
    document.getElementById('voice-mute-btn').click();
    await flush();
    expect(fakeVoice.toggleSelfMute).toHaveBeenCalledTimes(1);
    expect(document.getElementById('voice-mute-btn').getAttribute('aria-label')).toBe('Mute microphone (M)');
  });

  it('a refused microphone: headphones, aria-disabled (never disabled: it stays clickable), "Tap to talk (no mic access yet)"; a click asks again', async () => {
    const onToggleMute = vi.fn(async () => true);
    createMuteButton();
    setVoiceTalkView({ micDenied: true, onToggleMute });
    const mute = document.getElementById('voice-mute-btn');
    expect(mute.getAttribute('aria-disabled')).toBe('true');
    expect(mute.disabled).toBe(false);
    expect(mute.hasAttribute('aria-pressed')).toBe(false);
    expect(mute.getAttribute('aria-label')).toBe('Tap to talk (no mic access yet) (M)');
    expect(listenOnlyLabel()).toBe('Tap to talk (no mic access yet)');
    expect(mute.querySelector('svg path').getAttribute('d')).toMatch(/^M3 18v-6a9 9 0 0 1 18 0v6/); // the headphones
    mute.click();
    await flush();
    expect(onToggleMute).toHaveBeenCalledTimes(1);
    // granted later: the microphone button again
    fakeVoice.localStream = {};
    fakeVoice.selfMuted = false;
    setVoiceTalkView({ micDenied: false });
    expect(mute.hasAttribute('aria-disabled')).toBe(false);
    expect(mute.getAttribute('aria-label')).toBe('Mute microphone (M)');
  });

  it('a button made after a refusal is drawn listen-only from the start', () => {
    setVoiceTalkView({ micDenied: true });
    createMuteButton();
    expect(document.getElementById('voice-mute-btn').getAttribute('aria-label')).toBe('Tap to talk (no mic access yet) (M)');
  });

  it('the overlay\'s own row reads Unmute while muted and toggles through onToggleMute; no "Spectators can talk" switch anywhere', async () => {
    const onToggleMute = vi.fn(async () => false);
    createMuteButton();
    setVoiceTalkView({ onToggleMute });
    showVoiceOverlay({ byClick: true });
    const selfBtn = document.querySelector('#voice-overlay-players .voice-row .kit-btn');
    expect(selfBtn.textContent).toBe('Unmute');
    selfBtn.click();
    await flush();
    expect(onToggleMute).toHaveBeenCalledTimes(1);
    expect(document.getElementById('voice-overlay-settings')).toBeNull();
    expect(document.getElementById('voice-spectators-can-talk')).toBeNull();
    removeVoiceOverlay();
    // the gear menu: devices, Test Speakers, the panel; no switch
    createDeviceButton();
    document.getElementById('voice-device-btn').click();
    await flush();
    expect(document.getElementById('voice-device-popover')).not.toBeNull();
    expect(document.getElementById('voice-popover-settings')).toBeNull();
    expect(document.getElementById('voice-popover-spectators-can-talk')).toBeNull();
    expect(document.getElementById('voice-panel-item')).not.toBeNull();
  });
});

describe('Same room in the voice panel (voice/sameRoom.js)', () => {
  const realPeers = fakeVoice.getPeers;
  afterEach(() => {
    removeVoiceOverlay();
    resetVoiceTalkView();
    fakeVoice.getPeers = realPeers;
  });

  function openWith(peers, view) {
    fakeVoice.getPeers = () => peers;
    setVoiceTalkView(view);
    showVoiceOverlay({ byClick: true });
    return [...document.querySelectorAll('#voice-overlay-players .voice-row')];
  }

  it('hidden until the server answered; then on other people\'s rows with a real name only, never mine', () => {
    let rows = openWith([{ socketId: 'b', username: 'Dad' }, { socketId: 'u', username: null }], { sameRoomAvailable: false });
    expect(rows.map((r) => r.querySelector('.voice-row__same-room')?.hidden ?? 'none')).toEqual(['none', true, true]);
    setVoiceTalkView({ sameRoomAvailable: true, isSameRoom: () => false });
    rows = [...document.querySelectorAll('#voice-overlay-players .voice-row')];
    expect(rows.map((r) => r.querySelector('.voice-row__same-room')?.hidden ?? 'none')).toEqual(['none', false, true]);
    const btn = rows[1].querySelector('.voice-row__same-room');
    expect(btn.textContent).toBe('Same room');
    expect(btn.getAttribute('aria-label')).toBe('Same room as Dad');
    expect(btn.getAttribute('aria-pressed')).toBe('false');
    expect(btn.classList.contains('kit-btn')).toBe(true);
  });

  it('pressed, the tag and the old-client line; a click asks main.js with the name', () => {
    const onSameRoom = vi.fn();
    const grouped = new Set(['Gma']);
    const rows = openWith([{ socketId: 'b', username: 'Dad' }, { socketId: 'g', username: 'Gma' }], {
      sameRoomAvailable: true,
      isSameRoom: (u) => grouped.has(u),
      sameRoomCapable: (u) => u !== 'Gma',
      onSameRoom,
    });
    const [dad, gma] = [rows[1], rows[2]];
    expect(gma.querySelector('.voice-row__same-room').getAttribute('aria-pressed')).toBe('true');
    expect(gma.querySelector('.voice-row__tags').textContent).toBe('Same room');
    expect(gma.classList.contains('is-same-room')).toBe(true);
    const line = gma.querySelector('.voice-row__old-client');
    expect(line.hidden).toBe(false);
    expect(line.textContent).toBe("Ask Gma to mute you. Their app can't do this yet.");
    expect(dad.querySelector('.voice-row__old-client').hidden).toBe(true);
    expect(dad.querySelector('.voice-row__tags').textContent).toBe('');
    dad.querySelector('.voice-row__same-room').click();
    expect(onSameRoom).toHaveBeenCalledWith('Dad');
    grouped.add('Dad');
    setVoiceTalkView({});
    expect(dad.querySelector('.voice-row__same-room').getAttribute('aria-pressed')).toBe('true');
    // the manual Mute is a separate button, untouched
    expect(dad.querySelector('.kit-btn:not(.voice-row__same-room)').textContent).toBe('Mute');
  });
});

describe('the gear menu before the first unmute (review 2026-11-18)', () => {
  const flush = async () => { for (let i = 0; i < 5; i++) await Promise.resolve(); };
  const realDevices = fakeVoice.getAudioDevices;
  afterEach(() => {
    document.getElementById('voice-device-popover')?.remove();
    document.getElementById('voice-device-btn')?.remove();
    fakeVoice.getAudioDevices = realDevices;
    delete fakeVoice.switchAudioDevice;
  });

  it('no microphone granted yet (one nameless input, no id): one disabled "Unmute to choose a microphone" row, nothing to pick', async () => {
    fakeVoice.getAudioDevices = async () => [{ deviceId: '', label: 'Microphone ()' }];
    createDeviceButton();
    document.getElementById('voice-device-btn').click();
    await flush();
    const pop = document.getElementById('voice-device-popover');
    expect(pop.querySelectorAll('[role="menuitemradio"]')).toHaveLength(0);
    const none = document.getElementById('voice-device-none');
    expect(none.textContent).toBe('Unmute to choose a microphone');
    expect(none.getAttribute('aria-disabled')).toBe('true');
    expect(pop.textContent).not.toMatch(/Microphone \(\)/);
    expect(document.getElementById('voice-panel-item')).not.toBeNull();
  });

  it('named microphones (granted before): listed, and a pick goes to the manager (remembered for the first unmute)', async () => {
    fakeVoice.getAudioDevices = async () => [{ deviceId: 'a1', label: 'Built-in' }, { deviceId: 'b2', label: 'USB' }];
    fakeVoice.switchAudioDevice = vi.fn(async () => {});
    createDeviceButton();
    document.getElementById('voice-device-btn').click();
    await flush();
    const items = [...document.querySelectorAll('#voice-device-popover [role="menuitemradio"]')];
    expect(items.map((i) => i.textContent.trim())).toEqual(['Built-in', 'USB']);
    expect(document.getElementById('voice-device-none')).toBeNull();
    items[1].click();
    await flush();
    expect(fakeVoice.switchAudioDevice).toHaveBeenCalledWith('b2');
  });
});

describe('the silent-microphone notice (owner 2026-11-29)', () => {
  const flush = async () => { for (let i = 0; i < 8; i++) await Promise.resolve(); };
  const realDevices = fakeVoice.getAudioDevices;
  const gear = () => document.getElementById('voice-device-btn');
  const popover = () => document.getElementById('voice-device-popover');
  const line = () => document.getElementById('voice-mic-silent');
  const cards = () => [...document.querySelectorAll('.kit-toast')];
  const key = (node, k) => node.dispatchEvent(new KeyboardEvent('keydown', { key: k, bubbles: true, cancelable: true }));
  beforeEach(() => {
    fakeVoice.getAudioDevices = async () => [{ deviceId: 'a1', label: 'Built-in' }, { deviceId: 'b2', label: 'USB' }];
    fakeVoice.getActiveDeviceId = () => 'a1';
    fakeVoice.switchAudioDevice = vi.fn(async () => {});
  });
  afterEach(() => {
    removeMuteButton();
    clearToasts();
    fakeVoice.getAudioDevices = realDevices;
    fakeVoice.getActiveDeviceId = () => null;
    delete fakeVoice.switchAudioDevice;
    delete fakeVoice.micNotice;
  });
  const on = () => { fakeVoice.micNotice = true; setMicNotice({ on: true, announce: true }); };
  const off = () => { fakeVoice.micNotice = false; setMicNotice({ on: false, announce: false }); };

  it('the gear carries the mark and says it in its accessible name; both go', () => {
    createMuteButton();
    expect(gear().getAttribute('aria-label')).toBe('Voice settings');
    on();
    expect(gear().classList.contains('is-mic-silent')).toBe(true);
    expect(gear().getAttribute('aria-label')).toBe(`Voice settings. ${MIC_SILENT_LINE}`);
    // a rebuilt button (Return to Lobby) keeps it
    createMuteButton();
    expect(gear().classList.contains('is-mic-silent')).toBe(true);
    off();
    expect(gear().classList.contains('is-mic-silent')).toBe(false);
    expect(gear().getAttribute('aria-label')).toBe('Voice settings');
    expect(readClientFile('styles/table.css')).toMatch(/\.voice-btn\.kit-icon-btn\.is-mic-silent::after \{[^}]*background: var\(--warning\);/);
  });

  it('a warning toast once, whose tap opens the menu with the line on top and the focus on the open microphone', async () => {
    createMuteButton();
    on();
    expect(cards().map((c) => c.textContent)).toEqual([MIC_SILENT_TOAST]);
    expect(cards()[0].classList.contains('toast-warning')).toBe(true);
    expect(MIC_SILENT_TOAST).toBe("We can't hear your microphone. Tap to choose another.");
    cards()[0].click();
    await flush();
    expect(popover().firstElementChild).toBe(line());
    expect(line().textContent).toContain('No sound from this microphone');
    expect(document.activeElement.textContent).toContain('Built-in');
    off();
    expect(line()).toBeNull();
    expect(popover()).not.toBeNull();
    // it came back without `announce`: the mark and the line, no second toast
    clearToasts();
    fakeVoice.micNotice = true;
    setMicNotice({ on: true, announce: false });
    expect(line()).not.toBeNull();
    expect(cards()).toHaveLength(0);
  });

  it('the tap with the menu open already (and a double click on the toast) leaves it open', async () => {
    createMuteButton();
    gear().click();
    await flush();
    await new Promise((r) => { setTimeout(r, 5); }); // its outside-click listener is on
    on();
    const card = cards()[0];
    card.click();
    await flush();
    expect(popover()).not.toBeNull();
    expect(document.activeElement.textContent).toContain('Built-in');
    expect(card.isConnected).toBe(true); // fading still: the second click of a double click
    card.click();
    expect(popover()).not.toBeNull();
    document.body.click();
    expect(popover()).toBeNull();
  });

  it('the words go with the notice, shown or still waiting, and the focus on them goes to the gear', () => {
    createMuteButton();
    on();
    cards()[0].focus();
    off();
    expect(cards()[0].classList.contains('is-leaving')).toBe(true);
    expect(document.activeElement).toBe(gear());
    clearToasts();
    toast('Bad', { type: 'error' });
    on();
    expect(toastQueueLength()).toBe(2);
    off();
    expect(toastQueueLength()).toBe(1);
  });

  it('with a dialog up the tap opens the menu over it, and the dialog keeps the focus', async () => {
    createMuteButton();
    const modal = openModal({ title: 'Score', body: document.createElement('p') });
    on();
    cards()[0].click();
    await flush();
    expect(popover().classList.contains('voice-popover--over')).toBe(true);
    expect(modal.dialog.contains(document.activeElement)).toBe(true);
    modal.close();
    expect(readClientFile('styles/table.css')).toMatch(/\.voice-popover--over \{ z-index: var\(--z-toast\); \}/);
  });

  it('the ticked microphone clicked goes to the manager too (it remembers it)', async () => {
    createMuteButton();
    gear().click();
    await flush();
    popover().querySelector('[aria-checked="true"]').click();
    await flush();
    expect(fakeVoice.switchAudioDevice).toHaveBeenCalledWith('a1');
    expect(popover()).toBeNull();
  });

  it('a pick that settles late closes its own menu only', async () => {
    let settle;
    fakeVoice.switchAudioDevice = vi.fn(() => new Promise((r) => { settle = r; }));
    createMuteButton();
    gear().click();
    await flush();
    popover().querySelectorAll('[role="menuitemradio"]')[1].click();
    gear().click(); // closed by hand
    expect(popover()).toBeNull();
    gear().click();
    await flush();
    settle();
    await flush();
    expect(popover()).not.toBeNull();
  });

  it('the gear by keyboard puts the focus in the menu, a mouse click does not; Test Speakers keeps it there', async () => {
    createMuteButton();
    gear().focus();
    gear().dispatchEvent(new MouseEvent('click', { bubbles: true, detail: 1 }));
    await flush();
    expect(document.activeElement).toBe(gear());
    gear().dispatchEvent(new MouseEvent('click', { bubbles: true, detail: 1 }));
    expect(popover()).toBeNull();
    gear().click(); // Enter: no pointer count
    await flush();
    expect(document.activeElement.textContent).toContain('Built-in');
    fakeVoice.playTestTone = vi.fn();
    const speakers = [...popover().querySelectorAll('[role="menuitem"]')].find((i) => i.textContent.includes('Test Speakers'));
    speakers.focus();
    key(speakers, 'Enter');
    key(speakers, 'Enter');
    expect(fakeVoice.playTestTone).toHaveBeenCalledTimes(2);
    expect(document.activeElement).toBe(speakers);
    delete fakeVoice.playTestTone;
  });

  it('the toast by keyboard, then the menu: Enter picks, Escape closes back to the gear', async () => {
    createMuteButton();
    on();
    cards()[0].focus();
    key(cards()[0], 'Enter');
    await flush();
    const items = [...popover().querySelectorAll('[role="menuitemradio"]')];
    key(items[1], 'Enter');
    await flush();
    expect(fakeVoice.switchAudioDevice).toHaveBeenCalledWith('b2');
    expect(popover()).toBeNull();
    expect(document.activeElement).toBe(gear());
    gear().click();
    await flush();
    key(popover().querySelector('[role="menuitemradio"]'), 'Escape');
    expect(popover()).toBeNull();
    expect(document.activeElement).toBe(gear());
  });

  it('a menu closed by a pick leaves no listener that closes the next one', async () => {
    createMuteButton();
    gear().click();
    await flush();
    await new Promise((r) => { setTimeout(r, 5); });
    popover().querySelectorAll('[role="menuitemradio"]')[1].click();
    await flush();
    expect(popover()).toBeNull();
    gear().click();
    await flush();
    document.body.click(); // the new menu's own listener is not on yet
    expect(popover()).not.toBeNull();
  });

  it('a tap after voice stopped opens nothing; the ticked microphone that ended meanwhile can be picked', async () => {
    createMuteButton();
    on();
    removeMuteButton();
    cards()[0].click();
    await flush();
    expect(popover()).toBeNull();
    createMuteButton();
    gear().click();
    await flush();
    const ticked = popover().querySelector('[aria-checked="true"]');
    fakeVoice.getActiveDeviceId = () => null;
    ticked.click();
    expect(fakeVoice.switchAudioDevice).toHaveBeenCalledWith('a1');
  });
});
