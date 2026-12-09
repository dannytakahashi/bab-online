/**
 * Game Lobby Screen
 *
 * Pre-game lobby where players gather, chat, and ready up before starting.
 * Kit classes and tokens only (styles/screens.css, item 18b). The tournament
 * lobby's sibling (owner 2026-11-28): one header (Leave, the name, voice), the
 * players as rows over ONE main button (state/lobbySlot.js) on the left, my
 * own row's mark toggling ready too; the chat on the right.
 *
 * Family lobbies (owner 2026-11-16; docs/claude/web-client.md, Game lobby):
 * a lobby holds up to 8 people while every member's app can (`capacity` 8;
 * else 4). The first 4 to tap Ready play and everyone else watches the
 * game, in its chat and voice. Every lobby payload this bundle gets carries
 * `members` (everyone, with `playing` and `reconnecting`), `host`,
 * `settings` {spectatorsCanTalk} and `capacity` next to the frozen 4-entry
 * `players`; a payload without `members` (an older server) renders as
 * before. Spectators always may talk (owner 2026-11-18: the host's
 * "Spectators can talk" switch is gone, `settings` is always on), so the
 * family lobby's voice section is one line saying so.
 *
 * Play again (owner 2026-11-16): a lobby reopened after its game keeps a
 * place for the last game's players who are not back yet. A held row
 * (`members[].returning`) shows "Not back yet"; the older-app players whose
 * place is saved without a row (`expected`) are listed under the rows the
 * same way; the host (anyone present while the host is away) may give
 * either up with "Don't wait" (releaseLobbyHold). Add Bot stays hidden
 * while members + expected fill the table (the server refuses it then).
 * A member back in the lobby whose app still shows the last game's results
 * (`members[].onResults`: no Return to Lobby yet) reads "Still on the
 * results" in the same style, never on one's own row and with no "Don't
 * wait" (they are present and connected, and voice reaches them).
 *
 * Private lobby (owner 2026-12-08; server/socket/lobbyPrivacy.js): under
 * "Rotate partners" the host has a "Make lobby private" switch
 * (setLobbyPrivate {on}); while on, a password box beside it (sent as it is
 * typed, debounced: setLobbyPrivate {on: true, password}) and a line saying
 * where things stand. The lobby is off the main room's list from the
 * moment the switch is on; people join with the password ("Join private
 * game"). The payload's `private: true` means on, and the host's copy
 * carries `privatePassword`, the password in effect: one the server refused
 * (another private game uses it) shows as "already in use". Everyone else
 * sees "This lobby is private." and "Private" in the header's status.
 *
 * Rotate partners (owner 2026-11-28; server/socket/lobbyRotation.js): in a
 * regular lobby the host has a "Rotate partners" switch under the players
 * (setRotatePartners {on}). Everyone else gets no switch (a player reported
 * 2026-12-06 that the disabled one "didn't do anything"): only the line
 * "Partners rotate each game." while it is on, nothing while it is off. The
 * payload's `rotatePartners: true` means on (absent: off). With it on, each
 * game after the first gets the pairing played least recently here; the
 * draw then names the partners ("Partners rotate each game.").
 */

import { generateDistinctColor } from '../../utils/colors.js';
import { createLobbyNav, stopLobbyNav, createRenameButton, openRenameDialog } from '../components/LobbyNav.js';
import { createChip, el, createButton, createIconButton, createPanel, createSwitch, setSwitch, createInput } from '../kit/index.js';
import { GYB_MODE, GYB_SEATS, GYB_NAME, GYB_BLURB } from '../../state/gyb.js';
import { SLOT, myMark } from '../../state/tournamentSlot.js';
import { lobbySlot } from '../../state/lobbySlot.js';
import { chatLine, chatForm, setButtonVariant, appendChatLine, scrollChatToEnd, followChatOnResize, isChatAtEnd, formatChatTime, syncChildren } from './common.js';
import { addChatDivider, keepDividersFresh } from './chatDividers.js';
import { startPictures, stopPictures, wantPictures, createPlayerRow, syncPart, syncMark } from './lobbyRows.js';

/** The lobby header's voice slot (VoiceChatUI.js places the voice buttons in it). */
export const LOBBY_VOICE_SLOT_ID = 'lobbyVoiceSlot';

/**
 * The table's size: the first 4 to tap Ready play; 3 in a Get Your Bid
 * lobby (lobbyMode: the payload's `mode`, set when the lobby is shown).
 */
let lobbyMode = null;
const tableSize = () => (lobbyMode === GYB_MODE ? GYB_SEATS : 4);

/**
 * Module state.
 */
let lobbyUserColors = {};
let currentLobbyId = null;
let isPlayerReady = false;
// Players whose seat the server holds while they reconnect (a reload or a
// short drop: GameManager.LOBBY_SEAT_GRACE_MS). playerReadyUpdate and
// lobbyCreated carry the list while one is held (absent: none);
// lobbyPlayerJoined / lobbyPlayerLeft drop the player who came back or left
let reconnecting = new Set();
// Play again: held rows of the last game's players not back yet
// (members[].returning), and its older-app players with a saved place
// (expected, no row)
let returning = new Set();
let expected = [];
// Members back in the lobby whose app still shows the last game's results
// (members[].onResults)
let onResults = new Set();
// The family-lobby view of the last payload with `members` (null: a payload
// without them, drawn as before): capacity, host, settings, and the counts
// the Ready button reads
let lobbyView = null;
// The lobby's name as shown (a rename's events update it)
let lobbyName = '';
// Rotate partners: the lobby's option (payload rotatePartners), the socket
// the host's switch sends on, and the send waiting for the server's list
let rotatePartners = false;
// A private lobby: the payload's `private`, the host's password in effect
// (null: not the host's copy), the switch's send waiting for the server's
// list, the password box's debounce, and what it last sent (null: nothing
// waits for an answer)
let lobbyPrivate = false;
let lobbyPassword = null;
let privatePending = null;
let passwordTimer = null;
let passwordSent = null;
let lobbySocket = null;
let rotatePending = null;
let tableFullForMe = false;
// The rows as last drawn (my ready flag aside), and my username
let lobbyMembers = [];
let lobbyUsername = null;
// Stops the chat's midnight relabel
let stopDividers = null;

const REMOVE_ICON = '<svg viewBox="0 0 24 24" aria-hidden="true" focusable="false"><path d="M6 6l12 12M18 6L6 18" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" fill="none"/></svg>';

function colorFor(username) {
  if (!lobbyUserColors[username]) {
    lobbyUserColors[username] = generateDistinctColor(username, Object.values(lobbyUserColors));
  }
  return lobbyUserColors[username];
}

/** The rows, mine with my ready flag as I see it (my press shows at once). */
function shownMembers() {
  return lobbyMembers.map((m) => (m.username === lobbyUsername && !m.isBot && !!m.ready !== isPlayerReady ? { ...m, ready: isPlayerReady } : m));
}

/** The main button as it stands (state/lobbySlot.js). */
function slotNow() {
  return lobbySlot({ members: shownMembers(), seats: tableSize(), isReady: isPlayerReady, watching: tableFullForMe });
}

/** My ready flag, from the main button or my own row's mark (both only where the slot allows). */
function toggleMyReady() {
  if (!slotNow().action) return;
  // (the emit gate refused it, offline: the flag stays)
  if (lobbySocket?.emit(isPlayerReady ? 'playerUnready' : 'playerReady') === false) return;
  isPlayerReady = !isPlayerReady;
  drawMembers();
  syncStatus();
}

/** The lobby's name (a renamed lobby's events carry it) and the host's pencil. */
function syncRename(currentUsername, lobby) {
  if (lobby && typeof lobby.renamedTo === 'string' && lobby.renamedTo && lobby.renamedTo !== lobbyName) {
    lobbyName = lobby.renamedTo;
    const title = document.getElementById('lobbyTitle');
    if (title) {
      title.textContent = lobbyName;
      title.title = lobbyName;
    }
  }
  const btn = document.getElementById('lobbyRenameBtn');
  if (btn) btn.hidden = !(currentUsername && lobbyView && lobbyView.host === currentUsername);
}

/** The header's status line, the main button and the caption above it. */
function syncStatus() {
  const status = document.getElementById('lobbyStatus');
  if (status) {
    const ready = Math.min(tableSize(), shownMembers().filter((m) => m.ready).length);
    const text = `${lobbyPrivate ? 'Private · ' : ''}${lobbyMode === GYB_MODE ? `${GYB_NAME} · ` : ''}Ready ${ready}/${tableSize()}`;
    if (status.textContent !== text) status.textContent = text;
  }
  const btn = document.getElementById('lobbyReadyBtn');
  const caption = document.getElementById('lobbyCaption');
  if (!btn || !caption) return;
  const slot = slotNow();
  if (caption.textContent !== (slot.caption || '')) caption.textContent = slot.caption || '';
  if (btn.textContent !== slot.label) btn.textContent = slot.label;
  btn.disabled = !slot.action;
  setButtonVariant(btn, slot.action === SLOT.READY ? 'primary' : 'secondary');
}

/**
 * The members a payload lists: `members` (a family lobby: everyone, up to
 * 8), else the frozen `players` (at most 4). Also records the lobby's
 * capacity / host / settings for the header, the rows and the switch.
 */
function membersOf(players, lobby) {
  if (lobby && Array.isArray(lobby.members)) {
    lobbyView = {
      capacity: Number.isInteger(lobby.capacity) ? lobby.capacity : tableSize(),
      host: typeof lobby.host === 'string' ? lobby.host : null,
      members: lobby.members.length,
      settings: lobby.settings && typeof lobby.settings === 'object' ? { spectatorsCanTalk: lobby.settings.spectatorsCanTalk !== false } : null,
    };
    // present only while one stands: absent means none
    expected = Array.isArray(lobby.expected) ? lobby.expected.filter((n) => typeof n === 'string' && n) : [];
    // present (true) only while the host has it on
    rotatePartners = lobby.rotatePartners === true;
    lobbyPrivate = lobby.private === true;
    lobbyPassword = lobbyPrivate && typeof lobby.privatePassword === 'string' ? lobby.privatePassword : null;
    return lobby.members;
  }
  lobbyView = null;
  expected = [];
  rotatePartners = false;
  lobbyPrivate = false;
  lobbyPassword = null;
  return Array.isArray(players) ? players : [];
}

/**
 * "Don't wait for <name>" (play again: a held row or an expected player):
 * the host's, or anyone's present while the host is away. The visible
 * label is short (the row names the player); the accessible name is whole.
 */
function releaseButton(username) {
  return createButton({
    label: 'Don\'t wait',
    variant: 'ghost',
    size: 'sm',
    className: 'seat-release',
    attrs: { 'aria-label': `Don't wait for ${username}`, title: `Don't wait for ${username}`, 'data-release-hold': username },
  });
}

/** "Playing" / "Will watch" / "Sitting out" for a family lobby of more than 4; null otherwise. */
function roleOf(member, { wide, tableFull }) {
  if (!wide) return null;
  if (member.isBot && !member.playing) return 'Sitting out';
  if (member.playing && tableFull) return 'Playing';
  if (!member.playing && tableFull) return 'Will watch';
  return null;
}

/**
 * Update the players list in the lobby.
 *
 * @param {HTMLElement|null} container - Container element (or null to find by ID)
 * @param {Array} players - The payload's `players` (the first 4)
 * @param {string} currentUsername - The current player's username
 * @param {Object} [held] - the seats held for a reconnect, and the payload
 * @param {string[]} [held.reconnecting] - the event's list (replaces the one kept)
 * @param {string} [held.returned] - a player back in their held seat
 * @param {Object} [held.lobby] - the whole payload: its members / host / settings / capacity
 */
export function updateLobbyPlayersList(container, players, currentUsername, { reconnecting: list, returned, lobby = null } = {}) {
  const members = membersOf(players, lobby);
  if (lobbyView) {
    // every member carries its own held mark
    reconnecting = new Set(members.filter((m) => m.reconnecting).map((m) => m.username));
    returning = new Set(members.filter((m) => m.returning && !m.isBot).map((m) => m.username));
    onResults = new Set(members.filter((m) => m.onResults && !m.isBot).map((m) => m.username));
  } else {
    returning = new Set();
    onResults = new Set();
    if (Array.isArray(list)) reconnecting = new Set(list);
    if (returned) reconnecting.delete(returned);
  }
  const present = new Set(members.map((p) => p.username));
  for (const name of [...reconnecting]) if (!present.has(name)) reconnecting.delete(name);

  if (!container) {
    container = document.getElementById('lobbyPlayersList');
  }
  if (!container) return;

  // Assign colors to new players - existing players keep their color for the session
  members.forEach((player) => colorFor(player.username));
  lobbyMembers = members;
  lobbyUsername = currentUsername;

  // Sync local ready state with server data
  const myPlayer = members.find((p) => p.username === currentUsername);
  if (myPlayer) isPlayerReady = !!myPlayer.ready;
  tableFullForMe = isTableFull() && !!myPlayer && !myPlayer.playing;

  drawMembers(container);
  syncStatus();
  renderVoiceSettings();
  renderRotatePartners(currentUsername);
  renderPrivate(currentUsername);
  syncRename(currentUsername, lobby);
  const settings = document.getElementById('lobbySettings');
  if (settings) settings.hidden = [...settings.children].every((node) => node.hidden);
}

/** A family lobby of more than a table's people. */
const isWide = () => !!lobbyView && lobbyMembers.length > tableSize();
const isTableFull = () => isWide() && lobbyMembers.filter((m) => m.playing).length >= tableSize();

/** A row's "Not back yet" / "Reconnecting…" / "Still on the results", or null. */
function statusOf(player) {
  if (player.ready || player.isBot) return null;
  // play again: a place held for someone not back from the last game
  if (returning.has(player.username)) return 'Not back yet';
  if (reconnecting.has(player.username)) return 'Reconnecting…';
  // play again: back in the lobby, still reading the last game's results
  // (never one's own row: this client is on the lobby screen)
  if (player.username !== lobbyUsername && onResults.has(player.username)) return 'Still on the results';
  return null;
}

/** Add, keep or remove a row's status text. */
function syncStatusText(row, text, before) {
  const node = syncPart(row, '.player-row__status', text, () => el('span', { className: 'player-row__status' }), before);
  node?.classList.add('is-reconnecting');
  node?.classList.toggle('is-returning', text !== 'Reconnecting…');
}

/** A row's one control: "Don't wait" or the bot's remove; kept while it stays the same. */
function syncAction(row, kind, player, before) {
  let node = row.querySelector('[data-release-hold], [data-bot-socket-id]');
  const has = node ? (node.dataset.releaseHold ? 'release' : 'remove') : null;
  if (has !== kind) {
    node?.remove();
    node = null;
    if (kind === 'release') node = releaseButton(player.username);
    else if (kind === 'remove') {
      node = createIconButton({ icon: REMOVE_ICON, label: `Remove ${player.username}`, className: 'seat-remove' });
      node.title = 'Remove bot';
    }
    if (node) row.insertBefore(node, before);
  }
  if (kind === 'remove') node.dataset.botSocketId = player.socketId;
  // a refused "Don't wait": the server's update offers it again
  if (kind === 'release') node.disabled = false;
}

/**
 * The rows, in place: a row still there keeps its element, so an update
 * takes neither the focus nor the scroll position.
 */
function drawMembers(container = document.getElementById('lobbyPlayersList')) {
  const list = container?.querySelector('#lobbyMemberRows');
  if (!list) return;
  const members = shownMembers();
  const seats = tableSize();
  const wide = isWide();
  const tableFull = isTableFull();
  const present = new Set(members.map((p) => p.username));
  const host = lobbyView?.host ?? null;
  // "Don't wait": the host, or anyone present while the host is away
  const hostAway = !host || reconnecting.has(host) || returning.has(host) || !present.has(host);
  const mayRelease = !!lobbyUsername && (host === lobbyUsername || hostAway);
  const slot = slotNow();

  const title = container.querySelector('#lobbyPlayersTitle');
  const heading = `Players · ${members.length}`;
  if (title.textContent !== heading) title.textContent = heading;

  const known = new Map([...list.querySelectorAll('.player-row[data-username]')].map((row) => [row.dataset.username, row]));
  const rows = members.map((player) => {
    const mine = player.username === lobbyUsername && !player.isBot;
    const row = known.get(player.username) || createPlayerRow(player.username, { mine });
    row.querySelector('.player-row__name').classList.toggle('is-bot', !!player.isBot);
    const isHost = !!host && !player.isBot && player.username === host;
    syncPart(row.querySelector('.player-row__text'), '.player-row__host', isHost ? 'Host' : null, () => el('span', { className: 'player-row__host' }));

    const role = roleOf(player, { wide, tableFull });
    const status = statusOf(player);
    if (role) row.dataset.role = role === 'Playing' ? 'playing' : role === 'Will watch' ? 'watching' : 'sittingOut';
    else delete row.dataset.role;
    for (const [key, on] of [['returning', status === 'Not back yet'], ['onResults', status === 'Still on the results']]) {
      if (on) row.dataset[key] = 'true';
      else delete row.dataset[key];
    }
    const release = status === 'Not back yet' && mayRelease && !mine;

    // (the mark is each row's last part; the others go before it, in order)
    syncMark(row, {
      ready: !!player.ready,
      mark: mine && slot.action ? myMark(slot, !!player.ready) : null,
      // a bot that cannot play has nothing to ready for
      shown: role !== 'Sitting out',
      id: 'lobbyMyReady',
      onToggle: toggleMyReady,
    });
    const mark = row.querySelector('.ready-mark');
    syncAction(row, release ? 'release' : player.isBot && !player.ready ? 'remove' : null, player, mark);
    const action = row.querySelector('[data-release-hold], [data-bot-socket-id]') || mark;
    syncStatusText(row, role === 'Sitting out' ? null : status, action);
    const roleNode = syncPart(row, '.player-row__role', role, () => el('span', { className: 'player-row__role' }), row.querySelector('.player-row__status') || action);
    roleNode?.classList.toggle('is-playing', role === 'Playing');
    return row;
  });

  // Play again: the last game's older-app players whose place is saved
  // (no row of their own; they come back with Join on the main room's card)
  const saved = expected.filter((name) => !present.has(name));
  // Empty slots (a table's seats, less the saved places; a family lobby's
  // further places need no row)
  const empty = [...list.querySelectorAll('.player-row--empty')];
  for (let i = 0; i < seats - members.length - saved.length; i++) {
    rows.push(empty[i] || el('li', {
      className: 'room-row player-row player-row--empty',
      children: [el('span', { className: 'player-row__avatar', attrs: { 'aria-hidden': 'true' } }), el('span', { className: 'player-row__name', text: 'Empty Slot' })],
    }));
  }
  // Add Bot, the list's last row (a bot only fills a table seat; while
  // places are saved for the last game's players, members + saved count)
  const addRow = list.querySelector('.player-row-add');
  const addBot = addRow.firstElementChild;
  addBot.hidden = members.length + saved.length >= seats;
  addRow.hidden = addBot.hidden;
  syncChildren(list, [...rows, addRow]);

  const expectedSection = container.querySelector('#lobbyExpected');
  expectedSection.hidden = saved.length === 0;
  const savedList = expectedSection.querySelector('.room-rows');
  const knownSaved = new Map([...savedList.children].map((row) => [row.dataset.username, row]));
  syncChildren(savedList, saved.map((name) => {
    const row = knownSaved.get(name) || createPlayerRow(name);
    row.classList.add('player-row--expected');
    syncStatusText(row, 'Not back yet', row.querySelector('[data-release-hold]'));
    syncAction(row, mayRelease ? 'release' : null, { username: name }, null);
    return row;
  }));

  wantPictures([...members.filter((m) => !m.isBot).map((m) => m.username), ...saved]);
}

/**
 * The "Rotate partners" switch's words: the label alone, nothing shown under it
 * (owner 2026-12-02: "least recently" confused people). A non-host sees no
 * switch, only ROTATE_ON_NOTE while it is on (2026-12-06).
 */
export const ROTATE_LABEL = 'Rotate partners';
export const ROTATE_ON_NOTE = 'Partners rotate each game.';

/**
 * Rotate partners (a regular lobby on a server that sends the family keys): the
 * host's switch; for everyone else the note while it is on, else nothing.
 */
function renderRotatePartners(currentUsername) {
  const section = document.getElementById('lobbyRotatePartners');
  if (!section) return;
  const isHost = !!currentUsername && !!lobbyView && lobbyView.host === currentUsername;
  if (!lobbyView || lobbyMode === GYB_MODE || (!isHost && !rotatePartners)) {
    clearTimeout(rotatePending);
    rotatePending = null;
    section.hidden = true;
    section.replaceChildren();
    return;
  }
  section.hidden = false;
  if (!isHost) {
    clearTimeout(rotatePending);
    rotatePending = null;
    if (!section.querySelector('#lobbyRotateNote')) {
      section.replaceChildren(el('p', {
        className: 'lobby-rotate-note',
        attrs: { id: 'lobbyRotateNote' },
        text: ROTATE_ON_NOTE,
      }));
    }
    return;
  }
  let sw = section.querySelector('#lobbyRotateSwitch');
  if (!sw) {
    sw = createSwitch({
      label: ROTATE_LABEL,
      id: 'lobbyRotateSwitch',
      onChange: (on) => {
        if (!lobbySocket) return;
        lobbySocket.emit('setRotatePartners', { on });
        // until the server's list answers (or 5 s: a refusal sends none);
        // pending, not disabled, so a keyboard user's focus stays here
        setSwitch(sw, { checked: on, pending: true });
        clearTimeout(rotatePending);
        rotatePending = setTimeout(() => {
          rotatePending = null;
          setSwitch(sw, { checked: rotatePartners, pending: false });
        }, 5000);
      },
    });
    section.replaceChildren(sw);
  }
  clearTimeout(rotatePending);
  rotatePending = null;
  setSwitch(sw, { checked: rotatePartners, disabled: false, pending: false });
}

export const PRIVATE_LABEL = 'Make lobby private';
export const PRIVATE_NOTE = 'This lobby is private.';
export const PRIVATE_HINTS = Object.freeze({
  none: 'Hidden from the game list. Type a password so players can join.',
  set: 'Hidden from the game list. Players join with this password.',
  taken: 'That password is already in use. Try another.',
});
/** The password box waits this long after the last key before it sends. */
export const PRIVATE_DEBOUNCE_MS = 400;
const PRIVATE_MAX = 32;

function clearPrivateTimers() {
  clearTimeout(privatePending);
  privatePending = null;
  clearTimeout(passwordTimer);
  passwordTimer = null;
  passwordSent = null;
}

/**
 * Private lobby (a server that sends the family keys): the host's switch
 * and, while on, the password box and its line; for everyone else the note
 * while it is on, else nothing.
 */
function renderPrivate(currentUsername) {
  const section = document.getElementById('lobbyPrivate');
  if (!section) return;
  const isHost = !!currentUsername && !!lobbyView && lobbyView.host === currentUsername;
  if (!lobbyView || (!isHost && !lobbyPrivate)) {
    clearPrivateTimers();
    section.hidden = true;
    section.replaceChildren();
    return;
  }
  section.hidden = false;
  if (!isHost) {
    clearPrivateTimers();
    if (!section.querySelector('#lobbyPrivateNote')) {
      section.replaceChildren(el('p', { className: 'lobby-rotate-note', attrs: { id: 'lobbyPrivateNote' }, text: PRIVATE_NOTE }));
    }
    return;
  }
  let sw = section.querySelector('#lobbyPrivateSwitch');
  if (!sw) {
    sw = createSwitch({
      label: PRIVATE_LABEL,
      id: 'lobbyPrivateSwitch',
      onChange: (on) => {
        if (!lobbySocket) return;
        clearTimeout(passwordTimer);
        passwordTimer = null;
        passwordSent = null;
        lobbySocket.emit('setLobbyPrivate', { on });
        // until the server's list answers (or 5 s), as the partners switch
        setSwitch(sw, { checked: on, pending: true });
        clearTimeout(privatePending);
        privatePending = setTimeout(() => {
          privatePending = null;
          setSwitch(sw, { checked: lobbyPrivate, pending: false });
        }, 5000);
      },
    });
    section.replaceChildren(sw);
  }
  clearTimeout(privatePending);
  privatePending = null;
  setSwitch(sw, { checked: lobbyPrivate, disabled: false, pending: false });

  let input = section.querySelector('#lobbyPrivatePassword');
  let hint = section.querySelector('#lobbyPrivateHint');
  if (!lobbyPrivate) {
    clearTimeout(passwordTimer);
    passwordTimer = null;
    passwordSent = null;
    input?.remove();
    hint?.remove();
    return;
  }
  const inEffect = lobbyPassword || '';
  if (!input) {
    // shown as typed: the host reads it out to the people they invite
    input = createInput({ placeholder: 'Password', label: 'Lobby password', id: 'lobbyPrivatePassword', className: 'lobby-private__password', value: inEffect });
    input.maxLength = PRIVATE_MAX;
    input.setAttribute('aria-describedby', 'lobbyPrivateHint');
    input.addEventListener('input', () => {
      clearTimeout(passwordTimer);
      passwordTimer = setTimeout(() => {
        passwordTimer = null;
        if (!lobbySocket || !lobbyPrivate) return;
        passwordSent = input.value.trim();
        lobbySocket.emit('setLobbyPrivate', { on: true, password: passwordSent });
      }, PRIVATE_DEBOUNCE_MS);
    });
    hint = el('p', { className: 'lobby-rotate-note lobby-private__hint', attrs: { id: 'lobbyPrivateHint', role: 'status' } });
    section.append(input, hint);
  }
  const typing = passwordTimer !== null;
  // the answer to what the box sent: the same password in effect, else taken
  const answered = passwordSent !== null;
  const typed = input.value.trim();
  if (!typing && document.activeElement !== input && !(answered && typed !== inEffect)) {
    if (input.value !== inEffect) input.value = inEffect;
  }
  if (typing) return;
  passwordSent = null;
  const shown = input.value.trim();
  const state = shown !== inEffect ? 'taken' : inEffect ? 'set' : 'none';
  hint.classList.toggle('is-error', state === 'taken');
  if (hint.textContent !== PRIVATE_HINTS[state]) hint.textContent = PRIVATE_HINTS[state];
}

/**
 * The lobby's voice line (a family-lobby payload with more members than the
 * table seats): everyone who does
 * not get a seat watches the game and is in its voice chat, and may talk
 * (owner 2026-11-18: no host switch).
 */
function renderVoiceSettings() {
  const section = document.getElementById('lobbyVoiceSettings');
  if (!section) return;
  // only while more people are in the lobby than the table seats (owner
  // 2026-12-02: to a lobby of four it said nothing)
  if (!lobbyView || !lobbyView.settings || !(lobbyView.members > tableSize())) {
    section.hidden = true;
    section.replaceChildren();
    return;
  }
  section.hidden = false;
  if (!section.querySelector('#lobbyVoiceHint')) {
    section.replaceChildren(el('p', { className: 'lobby-voice-hint', attrs: { id: 'lobbyVoiceHint' } }));
  }
  section.querySelector('#lobbyVoiceHint').textContent = `The first ${tableSize()} to tap Ready play; everyone else watches and can talk.`;
}

/**
 * Show the game lobby screen.
 *
 * @param {Object} lobbyData - Lobby data (lobbyId, players, messages; members, host, settings, capacity)
 * @param {Object} socket - Socket instance
 * @param {string} username - Current player's username
 */
export function showGameLobby(lobbyData, socket, username) {
  console.log('Showing game lobby...', lobbyData);
  currentLobbyId = lobbyData.lobbyId;
  isPlayerReady = false;
  lobbySocket = socket;
  startPictures(socket);
  // the lobby's game mode (fixed for the lobby's life; absent: the base game)
  lobbyMode = lobbyData.mode === GYB_MODE ? GYB_MODE : null;

  // Remove any existing game lobby (a re-render: a reconnect's lobbyJoined
  // keeps the voice running, so its buttons move to the new header)
  const oldGameLobby = document.getElementById('gameLobbyContainer');
  const voiceButtons = oldGameLobby ? [...(oldGameLobby.querySelector(`#${LOBBY_VOICE_SLOT_ID}`)?.children || [])] : [];
  // A re-render (the server's lobbyCreated for its own member: a reconnect,
  // the play-again re-entry) keeps where the keyboard was and a chat draft
  const active = oldGameLobby && oldGameLobby.contains(document.activeElement) ? document.activeElement : null;
  const keepFocus = active ? (active.id || 'lobbyReadyBtn') : null;
  const chatDraft = oldGameLobby?.querySelector('#lobbyChatInput')?.value || '';
  if (oldGameLobby) oldGameLobby.remove();
  stopDividers?.();

  const container = createPanel({ elevation: 3, className: 'screen screen--full screen--lobby' });
  container.id = 'gameLobbyContainer';

  // The voice slot (VoiceChatUI.js puts the mute and microphone buttons in
  // it while voice runs): in the header, clear of the chat's Send in the
  // window's bottom-right corner
  const voiceSlot = el('div', { className: 'lobby-voice', attrs: { id: LOBBY_VOICE_SLOT_ID, role: 'group', 'aria-label': 'Voice chat' } });
  voiceSlot.append(...voiceButtons);
  const leaveBtn = createButton({ label: 'Leave', variant: 'ghost', className: 'tournament-back', onClick: () => socket.emit('leaveLobby') });
  leaveBtn.id = 'lobbyLeaveBtn';
  lobbyName = lobbyData.renamedTo || lobbyData.name || 'Game Lobby';
  // The host's pencil beside the name (syncRename shows it to the host only)
  const renameBtn = createRenameButton({
    id: 'lobbyRenameBtn',
    onClick: () => openRenameDialog({ title: 'Rename lobby', current: lobbyName, onSave: (name) => socket.emit('renameLobby', { name }) }),
  });
  renameBtn.hidden = true;
  container.appendChild(el('header', {
    className: 'screen-header',
    children: [
      leaveBtn,
      el('div', {
        className: 'tournament-heading',
        children: [
          el('div', {
            className: 'lobby-title-row',
            children: [el('h1', { className: 'screen-title', attrs: { id: 'lobbyTitle', title: lobbyName }, text: lobbyName }), renameBtn],
          }),
          el('div', { className: 'screen-subtitle', attrs: { id: 'lobbyStatus' } }),
        ],
      }),
      // voice, then the pages the main room has (Leaderboard, Players, my profile)
      el('div', { className: 'tournament-header-end lobby-header-end', children: [voiceSlot, createLobbyNav(socket, username)] }),
    ],
  }));

  // The window's two columns (styles/screens.css .screen--full): the players
  // and the lobby's settings over the one main button on the left, the lobby
  // chat full height on the right. Reading and focus order follow it.
  const mainColumn = el('section', { className: 'screen-main', attrs: { 'aria-label': 'Players' } });
  container.appendChild(mainColumn);
  // What grows scrolls here, above the main button
  const roster = el('div', { className: 'tournament-roster lobby-roster' });
  mainColumn.appendChild(roster);

  // Add Bot (hidden once the table's places are taken): the list's last row
  const addBotBtn = createButton({ label: '+ Add Bot', variant: 'ghost', className: 'lobby-add-bot', onClick: () => socket.emit('addBot') });
  addBotBtn.id = 'lobbyAddBotBtn';
  const playersDiv = el('section', {
    className: 'room-group',
    attrs: { id: 'lobbyPlayersList', 'aria-labelledby': 'lobbyPlayersTitle' },
    children: [
      el('h2', { className: 'room-group__title', attrs: { id: 'lobbyPlayersTitle' } }),
      el('ul', { className: 'room-rows', attrs: { id: 'lobbyMemberRows' }, children: [el('li', { className: 'room-row player-row-add', children: [addBotBtn] })] }),
      el('section', {
        className: 'lobby-expected',
        attrs: { id: 'lobbyExpected', 'aria-labelledby': 'lobbyExpectedTitle' },
        children: [el('h2', { className: 'room-group__title', attrs: { id: 'lobbyExpectedTitle' }, text: 'Expected' }), el('ul', { className: 'room-rows' })],
      }),
    ],
  });
  // Delegated click handler for bot remove buttons and "Don't wait"
  playersDiv.addEventListener('click', (e) => {
    const removeBtn = e.target.closest('[data-bot-socket-id]');
    if (removeBtn) {
      socket.emit('removeBot', { botSocketId: removeBtn.dataset.botSocketId });
      return;
    }
    const releaseBtn = e.target.closest('[data-release-hold]');
    if (releaseBtn && !releaseBtn.disabled) {
      // once: the server's update removes the row (or puts it back on a refusal)
      releaseBtn.disabled = true;
      socket.emit('releaseLobbyHold', { username: releaseBtn.dataset.releaseHold });
    }
  });
  roster.appendChild(playersDiv);

  // The lobby's settings, under the players
  const settings = el('div', { className: 'room-rows lobby-settings', attrs: { id: 'lobbySettings' } });
  // A Get Your Bid lobby says so: the mode and its rules in a line
  if (lobbyMode === GYB_MODE) {
    settings.appendChild(el('div', {
      className: 'lobby-mode',
      attrs: { id: 'lobbyMode' },
      children: [createChip({ label: GYB_NAME }), el('span', { className: 'lobby-mode__blurb', text: GYB_BLURB })],
    }));
  }
  // The family lobby's voice line (hidden without one)
  const voiceSettings = el('div', { className: 'lobby-voice-settings', attrs: { id: 'lobbyVoiceSettings', role: 'note', 'aria-label': 'Voice' } });
  voiceSettings.hidden = true;
  settings.appendChild(voiceSettings);
  // The host's "Rotate partners" switch (a regular lobby; hidden otherwise)
  const rotateSection = el('div', { className: 'lobby-rotate', attrs: { id: 'lobbyRotatePartners', role: 'group', 'aria-label': 'Partners' } });
  rotateSection.hidden = true;
  settings.appendChild(rotateSection);
  // The host's "Make lobby private" switch and password (under it)
  const privateSection = el('div', { className: 'lobby-private', attrs: { id: 'lobbyPrivate', role: 'group', 'aria-label': 'Private lobby' } });
  privateSection.hidden = true;
  settings.appendChild(privateSection);
  roster.appendChild(settings);

  // The caption, then the main button: nothing is ever laid out below it
  const readyBtn = createButton({ label: 'Ready', variant: 'primary', className: 'tournament-main-btn', onClick: toggleMyReady });
  readyBtn.id = 'lobbyReadyBtn';
  mainColumn.appendChild(el('div', {
    className: 'tournament-foot',
    children: [el('p', { className: 'tournament-caption', attrs: { id: 'lobbyCaption', role: 'status' } }), readyBtn],
  }));

  // Right column - the lobby chat
  const chatPanel = el('section', { className: 'screen-chat', attrs: { 'aria-label': 'Lobby chat' } });
  chatPanel.appendChild(el('h2', { className: 'room-chat__title', text: 'Chat' }));
  const chatArea = el('div', { className: 'chat-log', attrs: { id: 'lobbyChatArea', role: 'log', 'aria-live': 'polite', 'aria-label': 'Messages' } });

  // Add any existing messages
  if (lobbyData.messages) {
    // Pre-populate colors for historical message authors
    lobbyData.messages.forEach((msg) => colorFor(msg.username));
    lobbyData.messages.forEach((msg) => appendMessage(chatArea, msg.username, msg.message, msg.timestamp));
  }
  chatPanel.appendChild(chatArea);

  const { row: chatInputRow, input: chatInput } = chatForm({
    inputId: 'lobbyChatInput',
    label: 'Message the lobby',
    onSend: (message) => socket.emit('lobbyChat', { message }),
  });
  if (chatDraft) chatInput.value = chatDraft;
  chatPanel.appendChild(chatInputRow);

  container.appendChild(chatPanel);

  document.body.appendChild(container);
  // The rows, the Ready / Add Bot state and the voice section, from the payload
  updateLobbyPlayersList(playersDiv, lobbyData.players, username, { reconnecting: lobbyData.reconnecting || [], lobby: lobbyData });
  // Open on the newest message and stay there through resizes
  scrollChatToEnd(chatArea);
  followChatOnResize(chatArea);
  stopDividers = keepDividersFresh(chatArea);
  if (keepFocus) {
    const target = document.getElementById(keepFocus);
    if (target && container.contains(target) && !target.disabled && !target.hidden) target.focus();
    else focusLobbyStart();
  }
}

/**
 * Put the keyboard where a lobby starts: the Ready button, or the chat
 * input while Ready is disabled (waiting for players, the table full).
 * Play again: Return to Lobby lands here (the score modal's button, which
 * had focus, is gone with the table).
 * @returns {boolean} something took focus
 */
export function focusLobbyStart() {
  const ready = document.getElementById('lobbyReadyBtn');
  const target = ready && !ready.disabled ? ready : document.getElementById('lobbyChatInput');
  if (!target) return false;
  target.focus();
  return document.activeElement === target;
}

/**
 * This member will watch the next game: a family lobby of more than 4
 * whose table is already full with others (the Ready button reads "Table
 * full — you'll watch"). From the last rendered payload.
 */
export function isLobbyTableFullForMe() {
  return tableFullForMe;
}

/**
 * Add a chat message to the lobby.
 *
 * @param {string} username - Message author
 * @param {string} message - Message content
 * @param {number} [timestamp] - the server's
 */
export function addLobbyChatMessage(username, message, timestamp = null) {
  const chatArea = document.getElementById('lobbyChatArea');
  if (!chatArea) return;

  // Assign distinct color if new user
  colorFor(username);

  appendMessage(chatArea, username, message, timestamp);
}

/** One line; its time is the divider's, as in the main room. The log follows it unless the reader scrolled up. */
function appendMessage(chatArea, username, message, timestamp) {
  const line = chatLine({ username, message, color: lobbyUserColors[username], quietColon: true });
  if (timestamp) line.title = formatChatTime(timestamp);
  const atEnd = isChatAtEnd(chatArea);
  addChatDivider(chatArea, timestamp);
  appendChatLine(chatArea, line);
  if (atEnd) scrollChatToEnd(chatArea);
}

/**
 * Remove the game lobby screen.
 */
export function removeGameLobby() {
  const gameLobby = document.getElementById('gameLobbyContainer');
  if (gameLobby) {
    // Lobby voice carries on into its game: its buttons outlive the lobby
    // (back to the page, until the table's HUD slot takes them, or stopVoice
    // removes them)
    const voiceSlot = gameLobby.querySelector(`#${LOBBY_VOICE_SLOT_ID}`);
    if (voiceSlot) {
      for (const btn of [...voiceSlot.children]) {
        btn.dataset.place = 'page';
        document.body.appendChild(btn);
      }
    }
    gameLobby.remove();
  }
  currentLobbyId = null;
  isPlayerReady = false;
  lobbyUserColors = {};
  reconnecting = new Set();
  returning = new Set();
  onResults = new Set();
  expected = [];
  lobbyView = null;
  lobbyName = '';
  stopLobbyNav();
  rotatePartners = false;
  lobbyPrivate = false;
  lobbyPassword = null;
  clearPrivateTimers();
  lobbySocket = null;
  clearTimeout(rotatePending);
  rotatePending = null;
  tableFullForMe = false;
  lobbyMembers = [];
  lobbyUsername = null;
  stopPictures();
  stopDividers?.();
  stopDividers = null;
}

/**
 * Get the current lobby ID.
 *
 * @returns {string|null} Current lobby ID
 */
export function getCurrentLobbyId() {
  return currentLobbyId;
}

/**
 * Check if the player is ready.
 *
 * @returns {boolean} Ready status
 */
export function getIsPlayerReady() {
  return isPlayerReady;
}

/**
 * Get the lobby user colors map (for external access).
 *
 * @returns {Object} Map of username to color
 */
export function getLobbyUserColors() {
  return lobbyUserColors;
}
