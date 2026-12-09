/**
 * The pages a lobby's header opens (owner 2026-12-08: "leaderboard/record,
 * players, and your own profile visible from the lobby"; the game lobby
 * and the tournament lobby): the main room's Leaderboard, "N online" and
 * profile buttons, at the header's end after the voice buttons. Each opens
 * the page the main room opens, over the lobby (a modal: the seat is kept).
 *
 * Who is online: a socket off the main room gets no mainRoomPlayerJoined,
 * so the nav asks with watchOnline {on: true} and reads the private
 * onlineList (main.js -> setLobbyOnline) until stopLobbyNav.
 *
 * Also the host's rename dialog (openRenameDialog), shared by both lobbies.
 */

import { el, createButton, createIconButton, createInput, openModal } from '../kit/index.js';
import { profileAvatarSrc, applyAvatarImg } from '../../utils/avatar.js';
import { myPicture, onMyPictureChange } from '../../state/myPicture.js';
import { scopePayload } from '../../state/statsScope.js';
import { showPlayerSearchPage, refreshPlayerSearchOnline } from '../screens/PlayerSearchPage.js';

export const LOBBY_NAV_ID = 'lobbyNav';
export const RENAME_LABEL = 'Rename';
export const RENAME_MAX = 50;

const PENCIL_ICON = '<svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 20h9"/><path d="M16.5 3.5a2.1 2.1 0 0 1 3 3L7 19l-4 1 1-4z"/></svg>';

let onlineUsers = [];
let onlineCount = null;
let navUsername = null;
let watching = null;
let renameModal = null;

const span = (className, text) => el('span', { className, text });

function drawOnline() {
  const btn = document.querySelector(`#${LOBBY_NAV_ID} .lobby-nav__online`);
  if (!btn) return;
  const label = onlineCount === null ? 'Players' : `${onlineCount} online`;
  const node = btn.querySelector('.online-btn__text');
  if (node.textContent !== label) node.textContent = label;
  btn.setAttribute('aria-label', onlineCount === null ? 'Players' : `${label}, players`);
}

function drawPicture() {
  const slot = document.querySelector(`#${LOBBY_NAV_ID} .profile-btn__avatar`);
  if (!slot) return;
  const pic = navUsername ? myPicture(navUsername) : null;
  if (!pic) {
    slot.replaceChildren(span('profile-btn__initial', [...(navUsername || '')][0]?.toUpperCase() || ''));
    return;
  }
  let img = slot.querySelector('img');
  if (!img) {
    img = el('img', { attrs: { alt: '' } });
    slot.replaceChildren(img);
  }
  applyAvatarImg(img, profileAvatarSrc(pic, 'assets/default_avatar.png'), { fallback: 'assets/default_avatar.png' });
}

onMyPictureChange(drawPicture);

/**
 * The nav for a lobby's header. One at a time (a lobby's re-render makes a
 * new one; the old node goes with its screen).
 * @param {Object} socket
 * @param {string} username - mine
 */
export function createLobbyNav(socket, username) {
  navUsername = username || null;
  const button = (o) => createButton({ variant: 'secondary', className: 'main-nav__btn', ...o });
  const online = button({ label: '', onClick: () => showPlayerSearchPage(socket, { getOnlineUsers: () => onlineUsers, me: navUsername }) });
  online.classList.add('lobby-nav__online');
  online.append(el('span', { className: 'online-btn__dot', attrs: { 'aria-hidden': 'true' } }), span('online-btn__text', ''));
  const profile = button({ label: '', attrs: { 'aria-label': navUsername ? `Profile, ${navUsername}` : 'Profile' }, onClick: () => socket.emit('getProfile', scopePayload()) });
  profile.classList.add('profile-btn', 'lobby-nav__profile');
  profile.append(el('span', { className: 'profile-btn__avatar', attrs: { 'aria-hidden': 'true' } }), span('profile-btn__name', navUsername || 'Profile'));
  const leaderboard = button({ label: 'Leaderboard', onClick: () => socket.emit('getLeaderboard', scopePayload()) });
  leaderboard.classList.add('lobby-nav__leaderboard');
  // the old lobby's node is still in the page during a re-render: one id
  document.getElementById(LOBBY_NAV_ID)?.removeAttribute('id');
  const nav = el('nav', {
    className: 'screen-nav main-nav lobby-nav',
    attrs: { id: LOBBY_NAV_ID, 'aria-label': 'Pages' },
    children: [leaderboard, online, profile],
  });
  // at every draw: a lobby is drawn again after a reconnect, whose new
  // connection the server has not heard this from (asking twice is harmless)
  watching = socket;
  socket.emit('watchOnline', { on: true });
  // drawn once it is in the page (the caller appends it)
  queueMicrotask(() => { drawOnline(); drawPicture(); });
  return nav;
}

/** An online list (onlineList, or the main room's own events): the count and an open Players page. */
export function setLobbyOnline(count, users) {
  if (Array.isArray(users)) {
    onlineUsers = users;
    refreshPlayerSearchOnline();
  }
  if (Number.isInteger(count)) onlineCount = count;
  drawOnline();
}

/** The lobby went (a game, the main room, a sign-out): no more lists. */
export function stopLobbyNav() {
  closeRenameDialog();
  if (!watching) return;
  // (a refused emit, offline: the server dropped the socket's rooms anyway)
  watching.emit('watchOnline', { on: false });
  watching = null;
}

/** The pencil beside a lobby's title (the host's). */
export function createRenameButton({ id, onClick }) {
  const btn = createIconButton({ icon: PENCIL_ICON, label: RENAME_LABEL, className: 'lobby-rename-btn', onClick });
  btn.id = id;
  return btn;
}

/**
 * The host's rename dialog: one box with the name, Cancel, Save (Enter saves).
 * @param {Object} o
 * @param {string} o.title - "Rename lobby" / "Rename tournament"
 * @param {string} o.current - the name now
 * @param {(name: string) => void} o.onSave - a changed, non-empty name
 */
export function openRenameDialog({ title, current, onSave }) {
  closeRenameDialog();
  const input = createInput({ id: 'renameInput', className: 'join-private__password' });
  input.maxLength = RENAME_MAX;
  input.value = current || '';
  const cancel = createButton({ label: 'Cancel', variant: 'secondary' });
  const save = createButton({ label: 'Save', variant: 'primary', attrs: { id: 'renameSave' } });
  const form = el('form', {
    className: 'join-private',
    attrs: { novalidate: '' },
    children: [el('label', { className: 'join-private__prompt', attrs: { for: 'renameInput' }, text: 'Name' }), input],
  });
  const sync = () => { save.disabled = !input.value.trim(); };
  let modal = null;
  const submit = (event) => {
    event?.preventDefault();
    const name = input.value.trim();
    if (!name) return;
    if (name !== (current || '')) onSave(name);
    modal.close('action');
  };
  form.addEventListener('submit', submit);
  save.addEventListener('click', submit);
  input.addEventListener('input', sync);
  sync();
  modal = openModal({
    id: 'renameDialog',
    title,
    body: [form],
    actions: [cancel, save],
    initialFocus: input,
    className: 'join-private-modal',
    onClose: () => { if (renameModal === modal) renameModal = null; },
  });
  cancel.addEventListener('click', () => modal.close('button'));
  input.select();
  renameModal = modal;
  return modal;
}

export function closeRenameDialog() {
  renameModal?.close('api');
  renameModal = null;
}

/** Tests: forget the feed and the list. */
export function _resetLobbyNavForTests() {
  onlineUsers = [];
  onlineCount = null;
  navUsername = null;
  watching = null;
  renameModal = null;
}
