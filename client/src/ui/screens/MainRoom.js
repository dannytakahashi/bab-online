/**
 * Main Room Screen
 *
 * One header (New Game, Leaderboard, who is online, my profile), the rooms
 * on the left as grouped rows (Lobbies, In Progress, Tournaments) and the
 * chat on the right (owner-approved mockup, 2026-11-28). Records is the
 * Leaderboard page's second view; Game History, the sound switch and Admin
 * are in the own profile (Game History in its Profile view, the others in Settings). Kit classes and tokens only
 * (styles/screens.css, item 18b); every user string (names, chat, lobby and
 * tournament names) goes in as text.
 */

import { generateDistinctColor } from '../../utils/colors.js';
import { profileAvatarSrc, applyAvatarImg } from '../../utils/avatar.js';
import { el, createButton, createPanel, openModal, createInput } from '../kit/index.js';
import { GYB_MODE, GYB_NAME, GYB_BLURB } from '../../state/gyb.js';
import { myPicture, onMyPictureChange } from '../../state/myPicture.js';
import { chatLine, chatForm, appendChatLine, scrollChatToEnd, followChatOnResize, setButtonVariant, formatChatTime, isChatAtEnd, syncChildren } from './common.js';
import { addChatDivider, keepDividersFresh } from './chatDividers.js';
import { showPlayerSearchPage, refreshPlayerSearchOnline } from './PlayerSearchPage.js';
import { removeAdminPanel } from './AdminPanel.js';
import { scopePayload } from '../../state/statsScope.js';

/**
 * Module state - tracks user colors for consistent display.
 */
let mainRoomUserColors = {};
let currentOnlineUsers = [];
/** The signed-in player: a full lobby that seats them offers Rejoin (PR 205). */
let currentUsername = null;
/** The socket of the screen's controls (a rebuild in place keeps them). */
let currentSocket = null;
/** Stops the chat's midnight relabel. */
let stopDividers = null;

function colorFor(username) {
  if (!mainRoomUserColors[username]) {
    mainRoomUserColors[username] = generateDistinctColor(username, Object.values(mainRoomUserColors));
  }
  return mainRoomUserColors[username];
}

/**
 * Create a chat message element: the name in its color, then the message;
 * the time is the divider's (chatDividers.js), the exact one the tooltip's.
 *
 * @param {string} username - Message author
 * @param {string} message - Message content
 * @returns {HTMLElement} Message div element
 */
function createChatMessageElement(username, message, timestamp) {
  const line = chatLine({ username, message, color: mainRoomUserColors[username] || null, quietColon: true });
  if (timestamp) line.title = formatChatTime(timestamp);
  return line;
}

/**
 * A lobby row's numbers: members and capacity. A family lobby (the wide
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
 * The lobby row's action: Join (open place), Rejoin (a full lobby that
 * already has me, members 5-8 of a family lobby too: the server moves my
 * seat to this socket, PR 205), else a disabled Full.
 */
export function lobbyAction(lobby, username = currentUsername) {
  const { full, names } = lobbyCounts(lobby);
  const seated = !!username && names.includes(username);
  if (full && !seated) return { label: 'Full', variant: 'secondary', disabled: true };
  return {
    label: full ? 'Rejoin' : 'Join',
    variant: 'primary',
    rejoin: full,
    send: (socket) => socket.emit('joinLobby', { lobbyId: lobby.id }),
  };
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

// ---------- "Join private game" ----------

export const JOIN_PRIVATE_LABEL = 'Join private game';
export const JOIN_PRIVATE_PROMPT = 'Enter the password the host gave you.';
/** What the dialog says when the server gives no reason. */
export const JOIN_PRIVATE_FAILED = 'Could not join that game.';

/** The dialog on screen: {modal, input, error, join} (closed with the main room). */
let privateDialog = null;

/**
 * "Join private game" (owner 2026-12-08): a private lobby is in no list;
 * the password its host gave out opens it (joinPrivateLobby {password}).
 * The server's answer comes through joinPrivateAnswered: accepted, the
 * lobby (or its running game) takes the screen and the dialog goes with
 * the main room; refused, its message shows under the box and the dialog
 * stays for another try.
 * @param {Object} socket
 * @returns {Object} the modal
 */
export function showJoinPrivateDialog(socket) {
  privateDialog?.modal.close('api');
  // shown as typed, as the host's box shows it
  const input = createInput({ placeholder: 'Password', id: 'joinPrivatePassword', className: 'join-private__password' });
  input.maxLength = 32;
  input.setAttribute('aria-describedby', 'joinPrivateError');
  const error = el('p', { className: 'join-private__error', attrs: { id: 'joinPrivateError', role: 'alert' } });
  const cancel = createButton({ label: 'Cancel', variant: 'secondary' });
  const join = createButton({ label: 'Join', variant: 'primary', attrs: { id: 'joinPrivateSubmit' } });
  const form = el('form', {
    className: 'join-private',
    attrs: { novalidate: '' },
    children: [el('label', { className: 'join-private__prompt', attrs: { for: 'joinPrivatePassword' }, text: JOIN_PRIVATE_PROMPT }), input, error],
  });
  const entry = { input, error, join, waiting: false };
  const submit = (event) => {
    event?.preventDefault();
    const password = input.value.trim();
    if (!password || entry.waiting) return;
    // (the emit gate refused it, offline: nothing waits)
    if (socket.emit('joinPrivateLobby', { password }) === false) return;
    entry.waiting = true;
    join.disabled = true;
    error.textContent = '';
  };
  form.addEventListener('submit', submit);
  join.addEventListener('click', submit);
  input.addEventListener('input', () => { if (error.textContent) error.textContent = ''; });
  const modal = openModal({
    id: 'joinPrivateDialog',
    title: JOIN_PRIVATE_LABEL,
    body: [form],
    actions: [cancel, join],
    initialFocus: input,
    className: 'join-private-modal',
    onClose: () => { if (privateDialog === entry) privateDialog = null; },
  });
  cancel.addEventListener('click', () => modal.close('button'));
  entry.modal = modal;
  privateDialog = entry;
  return modal;
}

/** A joinPrivateLobbyResponse (main.js): a refusal shows in the open dialog. */
export function joinPrivateAnswered(data) {
  const entry = privateDialog;
  if (!entry) return;
  entry.waiting = false;
  entry.join.disabled = false;
  if (data?.success) {
    entry.modal.close('action');
    return;
  }
  entry.error.textContent = typeof data?.message === 'string' && data.message ? data.message : JOIN_PRIVATE_FAILED;
  entry.input.focus();
  entry.input.select?.();
}

// ---------- the rooms: grouped rows ----------

const text = (value) => document.createTextNode(value);
const span = (className, value) => el('span', { className, text: value });

/** The parts of a row's second line, with " · " between them. */
function joined(parts) {
  return parts.filter(Boolean).flatMap((part, i) => [...(i > 0 ? [text(' · ')] : []), ...(Array.isArray(part) ? part : [part])]);
}

/** Scores in their seats' team colours: "112 – 98", or three for Get Your Bid. */
function scoreLine(scores) {
  return scores.flatMap((value, i) => [...(i > 0 ? [text(' – ')] : []), span(`team-${['a', 'b', 'c'][i]}`, String(value))]);
}

function lobbyRow(lobby) {
  const { count, capacity, names, full } = lobbyCounts(lobby);
  return {
    key: `lobby:${lobby.id}`,
    name: lobby.name || `Lobby ${lobby.id.slice(0, 6)}`,
    dataset: { lobbyId: lobby.id, ...(lobby.mode === GYB_MODE ? { mode: GYB_MODE } : {}) },
    meta: joined([
      span(`room-row__count ${full ? 'is-full' : 'is-open'}`, `${count}/${capacity}`),
      // a Get Your Bid lobby says so (3 players, no teams)
      lobby.mode === GYB_MODE ? span('room-row__mode', GYB_NAME) : null,
      names.length > 0 ? span('room-row__names', names.join(', ')) : null,
    ]),
    action: lobbyAction(lobby),
  };
}

/**
 * Who is watching a game, by name (owner 2026-12-26): "ann watching", "ann
 * and bob watching", "ann, bob and 2 more watching" (three names at most); a
 * server without the names gives the count; null when nobody is.
 */
export function watchingText({ watchers, spectatorCount }) {
  if (!Array.isArray(watchers)) return spectatorCount > 0 ? `${spectatorCount} watching` : null;
  if (watchers.length === 0) return null;
  const shown = watchers.length > 3 ? [...watchers.slice(0, 2), `${watchers.length - 2} more`] : watchers;
  const last = shown[shown.length - 1];
  return `${shown.length > 1 ? `${shown.slice(0, -1).join(', ')} and ${last}` : last} watching`;
}

function gameRow(game) {
  const solo = game.mode === GYB_MODE;
  const at = (position) => game.players.find((p) => p.position === position)?.username;
  const seats = [...game.players].sort((a, b) => a.position - b.position);
  // partners sit across: positions 1 & 3 vs 2 & 4; Get Your Bid has no teams
  const name = solo
    ? seats.slice(0, 3).map((p) => p.username).join(' vs ')
    : [[1, 3], [2, 4]].map((team) => team.map(at).filter(Boolean).join(' & ')).join(' vs ');
  const watching = watchingText(game);
  const scores = solo ? seats.slice(0, 3).map((p) => game.scores?.[p.position - 1] ?? 0) : [game.score.team1, game.score.team2];
  return {
    key: `game:${game.gameId}`,
    name,
    dataset: { gameId: game.gameId, ...(solo ? { mode: GYB_MODE } : {}) },
    meta: joined([
      el('span', { className: 'room-row__score', children: scoreLine(scores) }),
      solo ? span('room-row__mode', GYB_NAME) : null,
      span('room-row__hand', `Hand: ${game.currentHand}`),
      watching ? span('room-row__watching', watching) : null,
    ]),
    action: { label: 'Spectate', variant: 'secondary', send: (socket) => socket.emit('joinAsSpectator', { gameId: game.gameId }) },
  };
}

/** A tournament's phase as its row says it. */
export function tournamentStatus(tournament) {
  // Cut for a buck (2026-11-25: the summary's phase reads round_active)
  if (tournament.cut === true) return 'Cut for a buck!';
  if (tournament.phase === 'lobby') {
    // the host's pick, 1 to 5 (2026-11-25)
    const n = tournament.totalRounds;
    return Number.isInteger(n) ? `Waiting to start · ${n} round${n === 1 ? '' : 's'}` : 'Waiting to start';
  }
  if (tournament.phase === 'starting') return 'Starting';
  if (tournament.phase === 'between_rounds') return `Between rounds (${tournament.currentRound}/${tournament.totalRounds})`;
  if (tournament.phase === 'round_active') return `Round ${tournament.currentRound} of ${tournament.totalRounds} in progress`;
  return 'Complete';
}

/**
 * A tournament row's buttons, the main one first. Anybody new may join until
 * the rounds are over (the server's acceptsPlayers); returning members are
 * re-attached automatically at sign-in. The cut takes nobody new. seat: a
 * bot's seat in the round being played, which a reconnect never asks for.
 */
export function tournamentActions({ id, phase, cut }) {
  const join = { label: 'Join', variant: 'primary', send: (socket) => socket.emit('joinTournament', { tournamentId: id, seat: true }) };
  const spectate = { label: 'Spectate', variant: 'secondary', send: (socket) => socket.emit('spectateTournament', { tournamentId: id }) };
  if (phase === 'lobby') return [join];
  if (cut === true) return [spectate];
  if (phase === 'starting' || phase === 'round_active' || phase === 'between_rounds') return [join, spectate];
  return [{ label: 'Finished', variant: 'secondary', disabled: true }];
}

function tournamentRow(tournament) {
  const [action, second] = tournamentActions(tournament);
  const n = tournament.playerCount;
  return {
    key: `tournament:${tournament.id}`,
    name: tournament.name || 'Tournament',
    dataset: { tournamentId: tournament.id },
    meta: joined([span('room-row__count', `${n} player${n === 1 ? '' : 's'}`), text(tournamentStatus(tournament))]),
    action,
    second,
  };
}

/** A row's element: its name and second line on the left, its action (or two) on the right. */
function createRow() {
  const name = el('div', { className: 'room-row__name' });
  const meta = el('div', { className: 'room-row__meta' });
  const button = createButton({ label: '', className: 'room-row__action' });
  const row = el('li', { className: 'room-row', children: [el('div', { className: 'room-row__text', children: [name, meta] }), button] });
  button.addEventListener('click', () => row.__action?.send?.(currentSocket));
  return row;
}

/** A running tournament's second button, before the main one; gone otherwise. */
function drawSecond(row, second, name) {
  let button = row.querySelector('.room-row__second');
  row.__second = second;
  if (!second) {
    button?.remove();
    return;
  }
  if (!button) {
    const main = row.querySelector('.room-row__action');
    button = createButton({ label: '', variant: second.variant, className: 'room-row__action room-row__second' });
    button.addEventListener('click', () => row.__second?.send?.(currentSocket));
    main.before(button);
  }
  if (button.textContent !== second.label) button.textContent = second.label;
  button.setAttribute('aria-label', `${second.label} ${name}`);
}

/** Draw a row's model into its element; what did not change is left alone. */
function drawRow(row, model) {
  const name = row.querySelector('.room-row__name');
  if (name.textContent !== model.name) name.textContent = model.name;
  for (const key of ['lobbyId', 'gameId', 'tournamentId', 'mode']) {
    if (model.dataset[key] === undefined) delete row.dataset[key];
    else row.dataset[key] = model.dataset[key];
  }
  const meta = row.querySelector('.room-row__meta');
  const next = el('div', { children: model.meta });
  if (meta.innerHTML !== next.innerHTML) meta.replaceChildren(...next.childNodes);
  const { action } = model;
  const button = row.querySelector('.room-row__action:not(.room-row__second)');
  drawSecond(row, model.second, model.name);
  row.__action = action;
  if (button.textContent !== action.label) button.textContent = action.label;
  // every row has the same few words: the name says which room
  button.setAttribute('aria-label', `${action.label} ${model.name}`);
  setButtonVariant(button, action.variant);
  button.disabled = !!action.disabled;
  if (action.rejoin) button.dataset.rejoin = 'true';
  else delete button.dataset.rejoin;
}

function createGroup(key, title) {
  const id = `roomGroup-${key}`;
  return el('section', {
    className: `room-group room-group--${key}`,
    attrs: { 'aria-labelledby': id },
    dataset: { key },
    children: [
      el('h2', { className: 'room-group__title', attrs: { id }, text: title }),
      el('ul', { className: 'room-rows' }),
    ],
  });
}

/** The list itself, focusable only while it holds a lost row's focus (never a tab stop). */
function focusList(list) {
  list.tabIndex = -1;
  list.focus({ preventScroll: true });
  list.addEventListener('blur', () => list.removeAttribute('tabindex'), { once: true });
}

/**
 * No games at all: the four suits over a line, as on iOS, in the four-colour
 * deck's inks on dark (screens.css .room-list__suits .is-<suit>: spades white,
 * hearts red, diamonds blue, clubs green).
 */
function createEmptyNote() {
  // U+FE0E: text, never the emoji
  const suits = [['\u2660', 'is-spades'], ['\u2665', 'is-hearts'], ['\u2666', 'is-diamonds'], ['\u2663', 'is-clubs']];
  return el('div', {
    className: 'muted-note room-list__empty',
    children: [
      el('div', {
        className: 'room-list__suits',
        attrs: { 'aria-hidden': 'true' },
        children: suits.map(([glyph, className]) => el('span', { className, text: `${glyph}\uFE0E` })),
      }),
      el('p', { className: 'room-list__note', text: 'No games yet. Start one with New Game.' }),
    ],
  });
}

/**
 * Draw the rooms. In place: a group or a row still there keeps its element,
 * so an update takes neither the focus nor the scroll position. When the
 * focused row itself goes (or its button is no longer one to press), the
 * list keeps the focus.
 *
 * @param {HTMLElement} container - Container element
 * @param {Array} lobbies - Array of lobby data
 * @param {Array} inProgressGames - Array of in-progress game data for spectating
 */
function updateLobbyListContent(container, lobbies, inProgressGames, tournaments) {
  const groups = [
    ['lobbies', 'Lobbies', (lobbies || []).map(lobbyRow)],
    ['games', 'In Progress', (inProgressGames || []).map(gameRow)],
    ['tournaments', 'Tournaments', (tournaments || []).map(tournamentRow)],
  ].filter(([, , rows]) => rows.length > 0);
  const focused = document.activeElement;
  const hadFocus = focused !== container && container.contains(focused);

  if (groups.length === 0) {
    const note = container.querySelector('.room-list__empty')
      || createEmptyNote();
    syncChildren(container, [note]);
  } else {
    syncChildren(container, groups.map(([key, title, rows]) => {
      const group = container.querySelector(`.room-group--${key}`) || createGroup(key, title);
      const list = group.querySelector('.room-rows');
      const known = new Map([...list.children].map((row) => [row.__key, row]));
      syncChildren(list, rows.map((model) => {
        const row = known.get(model.key) || createRow();
        row.__key = model.key;
        drawRow(row, model);
        return row;
      }));
      return group;
    }));
  }
  if (hadFocus && (!container.contains(focused) || focused.disabled)) focusList(container);
}

// ---------- the header ----------

/** My picture in the header: the image once known, else my initial. */
function drawMyPicture() {
  const slot = document.querySelector('#mainRoomProfileButton .profile-btn__avatar');
  if (!slot) return;
  const pic = currentUsername ? myPicture(currentUsername) : null;
  if (!pic) {
    slot.replaceChildren(el('span', { className: 'profile-btn__initial', text: [...(currentUsername || '')][0]?.toUpperCase() || '' }));
    return;
  }
  let img = slot.querySelector('img');
  if (!img) {
    img = el('img', { attrs: { alt: '' } });
    slot.replaceChildren(img);
  }
  applyAvatarImg(img, profileAvatarSrc(pic, 'assets/default_avatar.png'), { fallback: 'assets/default_avatar.png' });
}

onMyPictureChange(drawMyPicture);

function drawProfileButton() {
  const btn = document.getElementById('mainRoomProfileButton');
  if (!btn) return;
  btn.setAttribute('aria-label', currentUsername ? `Profile, ${currentUsername}` : 'Profile');
  btn.querySelector('.profile-btn__name').textContent = currentUsername || 'Profile';
  drawMyPicture();
}

function drawOnlineCount(count) {
  const btn = document.getElementById('mainRoomOnlineCount');
  if (!btn) return;
  const label = `${count || 0} online`;
  const node = btn.querySelector('.online-btn__text');
  if (node.textContent !== label) node.textContent = label;
  btn.setAttribute('aria-label', `${label}, players`);
}

function createHeader() {
  const button = (o) => createButton({ variant: 'secondary', className: 'main-nav__btn', ...o });
  const online = button({ label: '', attrs: { id: 'mainRoomOnlineCount' }, onClick: () => showPlayerSearchPage(currentSocket, { getOnlineUsers: () => currentOnlineUsers, me: currentUsername }) });
  online.append(el('span', { className: 'online-btn__dot', attrs: { 'aria-hidden': 'true' } }), span('online-btn__text', ''));
  const profile = button({ label: '', attrs: { id: 'mainRoomProfileButton' }, onClick: () => currentSocket.emit('getProfile', scopePayload()) });
  profile.classList.add('profile-btn');
  profile.append(el('span', { className: 'profile-btn__avatar', attrs: { 'aria-hidden': 'true' } }), span('profile-btn__name', ''));
  const nav = el('nav', {
    className: 'screen-nav main-nav',
    attrs: { 'aria-label': 'Main room' },
    children: [
      // (what to start is chosen in a dialog: Back Alley Bridge, Get Your
      // Bid or a tournament; the web keeps labelled text buttons)
      button({ label: 'New Game', variant: 'primary', attrs: { id: 'createGameBtn' }, onClick: () => showCreateGameDialog(currentSocket) }),
      // Stats pages ask for the device's stats scope (state/statsScope.js)
      button({ label: 'Leaderboard', attrs: { id: 'mainRoomLeaderboardButton' }, onClick: () => currentSocket.emit('getLeaderboard', scopePayload()) }),
      // Players: search, and who is online while the box is empty
      online,
      profile,
    ],
  });
  return el('header', {
    className: 'screen-header',
    children: [
      el('h1', {
        className: 'screen-title screen-title--brand',
        children: [el('img', { className: 'brand-icon', attrs: { src: 'assets/app-icon.webp', alt: '', width: '40', height: '40' } }), el('span', { text: 'BAB Online' })],
      }),
      nav,
    ],
  });
}

/** The chat column: a heading, the messages, the composer. */
function createChatPanel(data) {
  const chatPanel = el('section', { className: 'screen-chat', attrs: { 'aria-label': 'Chat' } });
  chatPanel.appendChild(el('h2', { className: 'room-chat__title', text: 'Chat' }));
  const log = el('div', { className: 'chat-log', attrs: { id: 'mainRoomChatMessages', role: 'log', 'aria-live': 'polite', 'aria-label': 'Messages' } });
  const messages = data.messages || [];
  // Pre-populate colors for historical message authors
  messages.forEach((msg) => colorFor(msg.username));
  messages.forEach((msg) => {
    addChatDivider(log, msg.timestamp);
    log.appendChild(createChatMessageElement(msg.username, msg.message, msg.timestamp));
  });
  const { row, input } = chatForm({
    inputId: 'mainRoomChatInput',
    label: 'Message the main room',
    onSend: (message) => currentSocket.emit('mainRoomChat', { message }),
  });
  chatPanel.append(log, row);
  return { chatPanel, log, input };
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
  // the header and the rooms keep their elements (their focus, and where an
  // open page's focus goes back to), the admin panel stays open (a one-time
  // reset link it shows is not shown again) and the chat, whose history is
  // the server's again, carries its draft over, focus and caret too
  const draft = takeChatDraft();
  const existing = document.getElementById('mainRoomContainer');
  createDialog?.close('api');
  createDialog = null;
  privateDialog?.modal.close('api');
  privateDialog = null;
  if (!existing) removeMainRoom();

  // Fresh color assignments for new main room session
  mainRoomUserColors = {};
  currentUsername = username;
  currentSocket = socket;

  // Store online users from initial data
  currentOnlineUsers = data.onlineUsers || [];

  let container = existing;
  let lobbyList = document.getElementById('mainRoomLobbyList');
  if (!container) {
    container = createPanel({ elevation: 3, className: 'screen screen--full screen--main-room' });
    container.id = 'mainRoomContainer';
    // Reading and focus order follow the window's two columns
    // (styles/screens.css .screen--full): header, rooms, chat
    const roomsPanel = el('section', { className: 'screen-main', attrs: { 'aria-label': 'Game lobbies' } });
    // The rooms scroll inside themselves; the page never does
    lobbyList = el('div', { className: 'room-list', attrs: { id: 'mainRoomLobbyList' } });
    roomsPanel.appendChild(lobbyList);
    // Under the rooms, always in view: a private lobby is in no list
    roomsPanel.appendChild(el('div', {
      className: 'room-list__foot',
      children: [createButton({
        label: JOIN_PRIVATE_LABEL,
        variant: 'secondary',
        className: 'room-list__private',
        attrs: { id: 'joinPrivateBtn' },
        onClick: () => showJoinPrivateDialog(currentSocket),
      })],
    }));
    container.append(createHeader(), roomsPanel);
    document.body.appendChild(container);
  }
  drawProfileButton();
  drawOnlineCount(data.onlineCount);
  updateLobbyListContent(lobbyList, data.lobbies, data.inProgressGames, data.tournaments);
  // an open Players page follows the fresh online list (a no-op when it is
  // closed or a search shows), and the names whose cards never came back
  // (lost with the old connection) are asked again
  refreshPlayerSearchOnline({ rejoined: true });

  const { chatPanel, log, input } = createChatPanel(data);
  container.querySelector('.screen-chat')?.remove();
  container.appendChild(chatPanel);
  restoreChatDraft(input, draft);
  // Open on the newest message and stay there through resizes
  scrollChatToEnd(log);
  followChatOnResize(log);
  stopDividers?.();
  stopDividers = keepDividersFresh(log);
}

/** The main room chat input's text, caret and focus, or null. */
function takeChatDraft() {
  const input = document.getElementById('mainRoomChatInput');
  if (!input) return null;
  const focused = document.activeElement === input;
  if (!input.value && !focused) return null;
  return {
    value: input.value,
    focused,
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
  const atEnd = isChatAtEnd(chatMessages);
  addChatDivider(chatMessages, timestamp);
  if (atEnd) scrollChatToEnd(chatMessages);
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

  currentSocket = socket;
  updateLobbyListContent(lobbyList, lobbies, inProgressGames, tournaments);
}

/**
 * Remove the main room screen (and what belongs to it: the New Game dialog,
 * the admin panel).
 */
export function removeMainRoom() {
  createDialog?.close('api');
  createDialog = null;
  privateDialog?.modal.close('api');
  privateDialog = null;
  removeAdminPanel();
  stopDividers?.();
  stopDividers = null;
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
    refreshPlayerSearchOnline();
  }
  drawOnlineCount(count);
}

/**
 * Get the current user colors map (for external access).
 *
 * @returns {Object} Map of username to color
 */
export function getMainRoomUserColors() {
  return mainRoomUserColors;
}
