/**
 * Main Room Screen
 *
 * Displays the main lobby with global chat and game lobby browser.
 * Kit classes and tokens only (styles/screens.css, item 18b); every user
 * string (names, chat, lobby and tournament names) goes in as text.
 */

import { generateDistinctColor } from '../../utils/colors.js';
import { el, createButton, createPanel, createChip, openModal } from '../kit/index.js';
import { GYB_MODE, GYB_NAME, GYB_BLURB } from '../../state/gyb.js';
import { chatLine, chatForm, appendChatLine, scrollChatToEnd, followChatOnResize } from './common.js';
import { showPlayerSearchPage, refreshPlayerSearchOnline } from './PlayerSearchPage.js';
import { showAdminPanel, removeAdminPanel } from './AdminPanel.js';
import { showGameHistoryPage } from './GameHistoryPage.js';
import { isAdmin, onAdminChange } from '../../admin/adminApi.js';
import { scopePayload } from '../../state/statsScope.js';
import { createSoundToggle } from '../components/SoundToggle.js';

/**
 * Module state - tracks user colors for consistent display.
 */
let mainRoomUserColors = {};
let currentOnlineUsers = [];
/** The signed-in player: a full lobby that seats them offers Rejoin (PR 205). */
let currentUsername = null;

function colorFor(username) {
  if (!mainRoomUserColors[username]) {
    mainRoomUserColors[username] = generateDistinctColor(username, Object.values(mainRoomUserColors));
  }
  return mainRoomUserColors[username];
}

/**
 * Create a chat message element.
 *
 * @param {string} username - Message author
 * @param {string} message - Message content
 * @returns {HTMLElement} Message div element
 */
function createChatMessageElement(username, message, timestamp) {
  return chatLine({ username, message, timestamp, color: mainRoomUserColors[username] || null });
}

function sectionHeading(text) {
  return el('div', { className: 'room-list__heading', text });
}

function roomCard(className = '') {
  return el('div', { className: ['room-card', className].filter(Boolean).join(' ') });
}

function cardHead(name, side) {
  return el('div', { className: 'room-card__head', children: [el('span', { className: 'room-card__name', text: name }), side] });
}

/**
 * A lobby card's numbers: members and capacity. A family lobby (the wide
 * list a casualSpectators client gets, 2026-11-16) says memberCount /
 * capacity / memberUsernames (up to 8); without them, the frozen
 * playerCount / players of a lobby of 4.
 */
export function lobbyCounts(lobby) {
  const count = Number.isInteger(lobby.memberCount) ? lobby.memberCount : (lobby.playerCount || 0);
  const capacity = Number.isInteger(lobby.capacity) ? lobby.capacity : 4;
  const names = Array.isArray(lobby.memberUsernames) ? lobby.memberUsernames : (lobby.players || []).map((p) => p.username);
  return { count, capacity, names, full: count >= capacity };
}

/**
 * The lobby card's button: Join (open place), Rejoin (a full lobby that
 * already has me, members 5-8 of a family lobby too: the server moves my
 * seat to this socket, PR 205), else a disabled Full.
 */
export function lobbyActionButton(lobby, socket, username = currentUsername) {
  const { full, names } = lobbyCounts(lobby);
  const seated = !!username && names.includes(username);
  if (full && !seated) {
    const btn = createButton({ label: 'Full', variant: 'secondary', size: 'sm', className: 'is-block', attrs: { disabled: true } });
    return btn;
  }
  const label = full ? 'Rejoin' : 'Join';
  return createButton({
    label,
    variant: 'primary',
    size: 'sm',
    className: 'is-block',
    attrs: full ? { 'data-rejoin': 'true' } : {},
    onClick: () => socket.emit('joinLobby', { lobbyId: lobby.id }),
  });
}

/** The create dialog on screen (closed with the main room). */
let createDialog = null;

/** The New Game dialog's Tournament choice (iOS's spade menu says the same). */
export const TOURNAMENT_NAME = 'Tournament';
export const TOURNAMENT_BLURB = 'Several rounds, a new partner each round. The top score wins.';

/**
 * "New Game" (owner 2026-11-26, as iOS's spade menu): one dialog with every
 * way to start, each its name and a one-line blurb (owner 2026-11-24: Get
 * Your Bid "should be an option when creating a new lobby"). One click on a
 * choice creates it: the base game (createLobby {}, as the button always
 * sent), Get Your Bid (createLobby {mode: 'gyb'}) or a tournament
 * (createTournament, what the old "+ Create Tournament" button sent; the
 * server answers with tournamentJoined). Escape, the backdrop or Cancel
 * creates nothing.
 * @param {Object} socket
 * @returns {Object} the modal
 */
export function showCreateGameDialog(socket) {
  createDialog?.close('api');
  let modal = null;
  const choice = (id, title, blurb, send) => {
    const btn = el('button', {
      className: 'mode-pick__option',
      attrs: { type: 'button', id },
      children: [el('span', { className: 'mode-pick__name', text: title }), el('span', { className: 'mode-pick__blurb', text: blurb })],
    });
    btn.addEventListener('click', () => {
      modal.close('action');
      send();
    });
    return btn;
  };
  const classic = choice('createGameClassic', 'Back Alley Bridge', '4 players in two teams.', () => socket.emit('createLobby', {}));
  const gyb = choice('createGameGyb', GYB_NAME, GYB_BLURB, () => socket.emit('createLobby', { mode: GYB_MODE }));
  const tournament = choice('createGameTournament', TOURNAMENT_NAME, TOURNAMENT_BLURB, () => socket.emit('createTournament'));
  const cancel = createButton({ label: 'Cancel', variant: 'secondary' });
  modal = openModal({
    id: 'createGameDialog',
    title: 'New Game',
    body: [el('div', { className: 'mode-pick', attrs: { role: 'group', 'aria-label': 'Game mode' }, children: [classic, gyb, tournament] })],
    actions: [cancel],
    initialFocus: classic,
    className: 'mode-pick-modal',
    onClose: () => { if (createDialog === modal) createDialog = null; },
  });
  cancel.addEventListener('click', () => modal.close('button'));
  createDialog = modal;
  return modal;
}

/**
 * Update lobby list content in container.
 *
 * @param {HTMLElement} container - Container element
 * @param {Array} lobbies - Array of lobby data
 * @param {Object} socket - Socket instance for join events
 * @param {Array} inProgressGames - Array of in-progress game data for spectating
 */
function updateLobbyListContent(container, lobbies, socket, inProgressGames = [], tournaments = []) {
  container.replaceChildren();

  const hasContent = (lobbies && lobbies.length > 0) || (inProgressGames && inProgressGames.length > 0) || (tournaments && tournaments.length > 0);

  if (!hasContent) {
    container.appendChild(el('div', { className: 'muted-note', text: 'No active lobbies. Create one!' }));
    return;
  }

  // Render lobbies (waiting for players)
  if (lobbies && lobbies.length > 0) {
    lobbies.forEach((lobby) => {
      const card = roomCard();
      card.dataset.lobbyId = lobby.id;
      const { count: n, capacity, names, full } = lobbyCounts(lobby);
      const count = el('span', { className: `room-card__count ${full ? 'is-full' : 'is-open'}`, text: `${n}/${capacity}` });
      card.appendChild(cardHead(lobby.name || `Lobby ${lobby.id.slice(0, 6)}`, count));
      // a Get Your Bid lobby says so (3 players, no teams)
      if (lobby.mode === GYB_MODE) {
        card.dataset.mode = GYB_MODE;
        card.appendChild(el('div', { className: 'room-card__mode', children: [createChip({ label: GYB_NAME, tone: 'gold' })] }));
      }
      card.appendChild(el('div', { className: 'room-card__meta', text: names.join(', ') }));
      card.appendChild(lobbyActionButton(lobby, socket));
      container.appendChild(card);
    });
  }

  // Render in-progress games (spectatable)
  if (inProgressGames && inProgressGames.length > 0) {
    container.appendChild(sectionHeading('In-Progress Games'));

    inProgressGames.forEach((game) => {
      const card = roomCard();
      const solo = game.mode === GYB_MODE;
      const name = game.players.map((p) => p.username).slice(0, solo ? 3 : 2).join(' vs ');
      card.appendChild(cardHead(name, el('span', { className: 'room-card__count', text: `Hand: ${game.currentHand}` })));

      let detail;
      if (solo) {
        // Get Your Bid: three players, each their own score and colour
        card.dataset.mode = GYB_MODE;
        card.appendChild(el('div', { className: 'room-card__mode', children: [createChip({ label: GYB_NAME, tone: 'gold' })] }));
        const seats = [...game.players].sort((a, b) => a.position - b.position);
        const parts = [];
        seats.forEach((p, i) => {
          if (i > 0) parts.push(document.createTextNode(' | '));
          parts.push(el('span', { className: `team-${['a', 'b', 'c'][p.position - 1] || 'a'}`, text: `${p.username}: ${game.scores?.[p.position - 1] ?? 0}` }));
        });
        detail = el('div', { className: 'room-card__meta', children: parts });
      } else {
        // Score + player names, in the team colors (positions 1 & 3 vs 2 & 4)
        const t1Players = game.players.filter((p) => p.position === 1 || p.position === 3).map((p) => p.username).join('/');
        const t2Players = game.players.filter((p) => p.position === 2 || p.position === 4).map((p) => p.username).join('/');
        detail = el('div', {
          className: 'room-card__meta',
          children: [
            el('span', { className: 'team-a', text: `${t1Players}: ${game.score.team1}` }),
            document.createTextNode(' | '),
            el('span', { className: 'team-b', text: `${t2Players}: ${game.score.team2}` }),
          ],
        });
      }
      if (game.spectatorCount > 0) detail.appendChild(document.createTextNode(` | ${game.spectatorCount} watching`));
      card.appendChild(detail);

      card.appendChild(createButton({
        label: 'Spectate',
        variant: 'secondary',
        size: 'sm',
        className: 'is-block',
        onClick: () => socket.emit('joinAsSpectator', { gameId: game.gameId }),
      }));
      container.appendChild(card);
    });
  }

  // Render tournaments
  if (tournaments && tournaments.length > 0) {
    container.appendChild(sectionHeading('Tournaments'));

    tournaments.forEach((tournament) => {
      const card = roomCard();
      card.appendChild(cardHead(tournament.name || 'Tournament', el('span', { className: 'room-card__count', text: `${tournament.playerCount} players` })));

      let detail;
      if (tournament.cut === true) {
        // Cut for a buck (2026-11-25: the summary's phase reads round_active)
        detail = 'Cut for a buck!';
      } else if (tournament.phase === 'lobby') {
        // the host's pick, 1 to 5 (2026-11-25)
        const n = tournament.totalRounds;
        detail = Number.isInteger(n) ? `Waiting for players · ${n} round${n === 1 ? '' : 's'}` : 'Waiting for players';
      } else if (tournament.phase === 'between_rounds') {
        detail = `Between rounds (${tournament.currentRound}/${tournament.totalRounds})`;
      } else if (tournament.phase === 'round_active') {
        detail = `Round ${tournament.currentRound} of ${tournament.totalRounds} in progress`;
      } else {
        detail = 'Complete';
      }
      card.appendChild(el('div', { className: 'room-card__meta', text: detail }));

      let btn;
      if (tournament.phase === 'lobby') {
        // New entrants can only join before the tournament starts; returning
        // members are re-attached automatically at sign-in
        btn = createButton({
          label: 'Join', variant: 'primary', size: 'sm', className: 'is-block',
          onClick: () => socket.emit('joinTournament', { tournamentId: tournament.id }),
        });
      } else if (tournament.phase === 'round_active' || tournament.phase === 'between_rounds') {
        btn = createButton({
          label: 'Spectate', variant: 'secondary', size: 'sm', className: 'is-block',
          onClick: () => socket.emit('spectateTournament', { tournamentId: tournament.id }),
        });
      } else {
        btn = createButton({ label: 'Finished', variant: 'secondary', size: 'sm', className: 'is-block', attrs: { disabled: true } });
      }
      card.appendChild(btn);
      container.appendChild(card);
    });
  }
}

function renderOnlinePopover(popover) {
  if (!popover) return;
  popover.replaceChildren(...currentOnlineUsers.map((username) => el('div', { className: 'online-popover__row', text: username })));
}

/**
 * Show the main room screen.
 *
 * @param {Object} data - Main room data (onlineCount, messages, lobbies)
 * @param {Object} socket - Socket instance
 * @param {string} [username] - the signed-in player (Rejoin on their own full lobby)
 */
export function showMainRoom(data, socket, username = null) {
  console.log('Showing main room...', data);

  // Defensively clean up sign-in/register screens that may still be in the DOM
  ['sign-in-container', 'sign-in-vignette', 'signInContainer', 'SignInVignette',
    'register-container', 'register-vignette', 'registerContainer', 'RegisterVignette',
  ].forEach((id) => {
    const node = document.getElementById(id);
    if (node) node.remove();
  });

  // A rebuild in place (a reconnect's mainRoomJoined re-enters the room):
  // the admin panel stays open (a one-time reset link it shows is not
  // shown again) and the chat draft is carried over, focus and caret too
  const draft = takeChatDraft();
  const rebuilding = !!document.getElementById('mainRoomContainer');
  removeMainRoom({ keepAdmin: rebuilding });

  // Fresh color assignments for new main room session
  mainRoomUserColors = {};
  currentUsername = username;

  const container = createPanel({ elevation: 3, className: 'screen screen--full screen--main-room' });
  container.id = 'mainRoomContainer';

  // Header row: title, page buttons, online count
  const nav = el('nav', { className: 'screen-nav', attrs: { 'aria-label': 'Main room' } });
  const navButton = (label, onClick) => nav.appendChild(createButton({ label, variant: 'secondary', size: 'sm', onClick }));
  // Stats pages ask for the device's stats scope (state/statsScope.js)
  navButton('Leaderboard', () => socket.emit('getLeaderboard', scopePayload()));
  navButton('Records', () => socket.emit('getRecords', scopePayload()));
  // The player's own finished games, hand by hand (owner 2026-11-28)
  navButton('Game History', () => showGameHistoryPage(socket));
  // Players: search, and who is online while the box is empty
  navButton('Players', () => showPlayerSearchPage(socket, { getOnlineUsers: () => currentOnlineUsers, me: currentUsername }));
  navButton('Profile', () => socket.emit('getProfile', scopePayload()));
  // Admins only (display: the server checks every admin request)
  const adminButton = createButton({
    label: 'Admin', variant: 'secondary', size: 'sm', attrs: { id: 'mainRoomAdminButton', hidden: !isAdmin() },
    onClick: () => showAdminPanel(socket, { username: currentUsername }),
  });
  nav.appendChild(adminButton);
  // Sound effects on / off for this device (the table has the same toggle)
  nav.appendChild(createSoundToggle({ id: 'mainRoomSoundButton' }));

  // Store online users from initial data
  currentOnlineUsers = data.onlineUsers || [];
  // a rebuild in place (a reconnect's mainRoomJoined) keeps an open Players
  // page: its online list follows the fresh one (a no-op when it is closed
  // or a search shows), and the names whose cards never came back (lost with
  // the old connection) are asked again
  refreshPlayerSearchOnline({ rejoined: true });

  // The count is a button so the player list opens on focus as well as hover
  const onlineWrap = el('div', { className: 'online-count' });
  const onlineCount = el('button', {
    className: 'kit-btn kit-btn--ghost kit-btn--sm online-count__btn',
    attrs: { type: 'button', id: 'mainRoomOnlineCount', 'aria-describedby': 'onlinePlayersTooltip' },
    text: `${data.onlineCount || 0} players online`,
  });
  const popover = el('div', { className: 'online-popover', attrs: { id: 'onlinePlayersTooltip', role: 'tooltip' } });
  renderOnlinePopover(popover);
  onlineWrap.appendChild(onlineCount);
  onlineWrap.appendChild(popover);
  nav.appendChild(onlineWrap);

  container.appendChild(el('header', {
    className: 'screen-header',
    children: [el('h1', { className: 'screen-title screen-title--brand', text: 'BAB Online' }), nav],
  }));

  // The window's two columns (styles/screens.css .screen--full): the game
  // lobbies on the left, Global Chat full height on the right (as on iOS).
  // Reading and focus order follow it: header, lobbies, chat.
  const lobbyPanel = el('section', { className: 'screen-main screen-section', attrs: { 'aria-label': 'Game lobbies' } });
  lobbyPanel.appendChild(el('h2', { className: 'section-title', text: 'Game Lobbies' }));

  lobbyPanel.appendChild(el('div', {
    className: 'room-create',
    children: [
      // (what to start is chosen in a dialog: Back Alley Bridge, Get Your
      // Bid or a tournament; the web keeps a labelled text button)
      createButton({ label: 'New Game', variant: 'primary', className: 'is-block', attrs: { id: 'createGameBtn' }, onClick: () => showCreateGameDialog(socket) }),
    ],
  }));

  // Lobby list container (it scrolls inside itself; the page never does)
  const lobbyList = el('div', { className: 'room-list', attrs: { id: 'mainRoomLobbyList' } });

  // Populate with existing lobbies, in-progress games, and tournaments
  updateLobbyListContent(lobbyList, data.lobbies || [], socket, data.inProgressGames || [], data.tournaments || []);

  lobbyPanel.appendChild(lobbyList);
  container.appendChild(lobbyPanel);

  // Right column - Global Chat
  const chatPanel = el('section', { className: 'screen-chat screen-section', attrs: { 'aria-label': 'Global chat' } });
  chatPanel.appendChild(el('h2', { className: 'section-title', text: 'Global Chat' }));

  const chatMessages = el('div', { className: 'chat-log', attrs: { id: 'mainRoomChatMessages', role: 'log', 'aria-live': 'polite' } });

  // Add existing messages
  if (data.messages && data.messages.length > 0) {
    // Pre-populate colors for historical message authors
    data.messages.forEach((msg) => colorFor(msg.username));
    data.messages.forEach((msg) => {
      chatMessages.appendChild(createChatMessageElement(msg.username, msg.message, msg.timestamp));
    });
  }
  chatPanel.appendChild(chatMessages);

  const { row: chatInputRow, input: chatInput } = chatForm({
    inputId: 'mainRoomChatInput',
    label: 'Message the main room',
    onSend: (message) => socket.emit('mainRoomChat', { message }),
  });
  chatPanel.appendChild(chatInputRow);
  container.appendChild(chatPanel);

  document.body.appendChild(container);
  restoreChatDraft(chatInput, draft);
  // Open on the newest message and stay there through resizes
  scrollChatToEnd(chatMessages);
  followChatOnResize(chatMessages);
}

/** The main room chat input's text, caret and focus, or null. */
function takeChatDraft() {
  const input = document.getElementById('mainRoomChatInput');
  if (!input || !input.value) return null;
  return {
    value: input.value,
    focused: document.activeElement === input,
    start: input.selectionStart,
    end: input.selectionEnd,
  };
}

function restoreChatDraft(input, draft) {
  if (!draft) return;
  input.value = draft.value;
  if (!draft.focused) return;
  input.focus();
  try {
    input.setSelectionRange(draft.start ?? draft.value.length, draft.end ?? draft.value.length);
  } catch { /* the caret goes to the end */ }
}

/**
 * Add a chat message to the main room.
 *
 * @param {string} username - Message author
 * @param {string} message - Message content
 */
export function addMainRoomChatMessage(username, message, timestamp) {
  const chatMessages = document.getElementById('mainRoomChatMessages');
  if (!chatMessages) return;

  // Assign distinct color if new user
  colorFor(username);

  // Follows the newest message unless the reader scrolled up
  appendChatLine(chatMessages, createChatMessageElement(username, message, timestamp));
}

/**
 * Update the lobby list.
 *
 * @param {Array} lobbies - Array of lobby data
 * @param {Object} socket - Socket instance
 * @param {Array} inProgressGames - Array of in-progress game data
 */
export function updateLobbyList(lobbies, socket, inProgressGames = [], tournaments = []) {
  const lobbyList = document.getElementById('mainRoomLobbyList');
  if (!lobbyList) return;

  updateLobbyListContent(lobbyList, lobbies, socket, inProgressGames, tournaments);
}

/**
 * Remove the main room screen.
 */
// The Admin entry follows the flag (granted at sign-in, gone when the
// server says this connection is not an admin, or on sign-out)
onAdminChange((on) => {
  if (!on) removeAdminPanel(); // its close puts focus back on the entry
  const btn = document.getElementById('mainRoomAdminButton');
  if (!btn) return;
  const hadFocus = document.activeElement === btn;
  btn.hidden = !on;
  // A hidden button cannot keep focus: the nav button before it takes it
  if (hadFocus && !on) btn.previousElementSibling?.focus();
});

export function removeMainRoom({ keepAdmin = false } = {}) {
  // the create dialog belongs to this screen
  createDialog?.close('api');
  createDialog = null;
  if (!keepAdmin) removeAdminPanel();
  const mainRoom = document.getElementById('mainRoomContainer');
  if (mainRoom) mainRoom.remove();
  mainRoomUserColors = {};
  currentOnlineUsers = [];
}

/**
 * Update the online player count display.
 *
 * @param {number} count - Number of online players
 * @param {Array} onlineUsers - Array of online usernames
 */
export function updateMainRoomOnlineCount(count, onlineUsers) {
  if (onlineUsers) {
    currentOnlineUsers = onlineUsers;
    renderOnlinePopover(document.getElementById('onlinePlayersTooltip'));
    refreshPlayerSearchOnline();
  }
  const countEl = document.getElementById('mainRoomOnlineCount');
  if (countEl) {
    countEl.textContent = `${count} players online`;
  }
}

/**
 * Get the current user colors map (for external access).
 *
 * @returns {Object} Map of username to color
 */
export function getMainRoomUserColors() {
  return mainRoomUserColors;
}
