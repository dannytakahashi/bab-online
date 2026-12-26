/**
 * The player rows of the game lobby and the tournament lobby: picture, name,
 * "(you)", small texts and the ready mark. Rows are kept and changed in
 * place, so a live update takes neither the focus nor the scroll position.
 * Classes from styles/screens.css (.player-row); user text goes in as text.
 */
import { el } from '../kit/index.js';
import { profileAvatarSrc, applyAvatarImg } from '../../utils/avatar.js';
import { PLAYER_CARDS_MAX, PLAYER_CARDS_DEBOUNCE_MS, PLAYER_CARDS_RETRY_MS } from './PlayerSearchPage.js';

// ---------- the members' pictures (c2s playerCards, as the Players page) ----------

/** username -> {profilePic, customProfilePic}; kept, so a redraw shows them at once. */
const pictures = new Map();
/** The lobby on screen: its socket, and the names last wanted. */
let picturesSocket = null;
let picturesNames = [];
/** The names asked for since the lobby was drawn (each once), and answered. */
let picturesAsked = new Set();
let picturesRetried = false;
let picturesTimer = null;
/** Told when pictures came in (a view that draws people without rows). */
let picturesChanged = null;

/** A lobby is drawn: its rows may ask for pictures on this socket. */
export function startPictures(socket, onChange = null) {
  stopPictures();
  picturesSocket = socket;
  picturesChanged = onChange;
}

/** The lobby went. */
export function stopPictures() {
  clearTimeout(picturesTimer);
  picturesTimer = null;
  picturesSocket = null;
  picturesChanged = null;
  picturesNames = [];
  picturesAsked = new Set();
  picturesRetried = false;
}

/** The lobby's people (no bots): each name is asked for once. */
export function wantPictures(names) {
  picturesNames = names.filter(Boolean);
  if (picturesNames.some((u) => !picturesAsked.has(u))) askForPictures();
}

function askForPictures(delay = PLAYER_CARDS_DEBOUNCE_MS) {
  if (picturesTimer) return;
  picturesTimer = setTimeout(() => {
    picturesTimer = null;
    if (!picturesSocket) return;
    const names = picturesNames.filter((u) => !picturesAsked.has(u));
    for (let i = 0; i < names.length; i += PLAYER_CARDS_MAX) {
      const usernames = names.slice(i, i + PLAYER_CARDS_MAX);
      usernames.forEach((u) => picturesAsked.add(u));
      picturesSocket.emit('playerCards', { usernames });
    }
  }, delay);
}

/** A person's picture once known ({profilePic, customProfilePic}), else null. */
export function lobbyPicture(username) {
  return pictures.get(username) || null;
}

/** A playerCardsResponse (main.js): the lobby's rows get their pictures in place. */
export function updateLobbyCards(players) {
  if (!Array.isArray(players) || !picturesSocket) return;
  for (const p of players) {
    if (typeof p?.username === 'string' && p.username) pictures.set(p.username, { profilePic: p.profilePic, customProfilePic: p.customProfilePic ?? null });
  }
  for (const row of document.querySelectorAll('.player-row[data-username]')) drawPicture(row);
  picturesChanged?.();
}

/** A playerCards refused (the rate limit): the missing names once more after the server's window. */
export function lobbyCardsRefused() {
  if (!picturesSocket || picturesRetried) return;
  picturesRetried = true;
  clearTimeout(picturesTimer);
  picturesTimer = null;
  picturesAsked = new Set([...picturesAsked].filter((u) => pictures.has(u)));
  askForPictures(PLAYER_CARDS_RETRY_MS);
}

/** A row's picture once known, else the initial. */
function drawPicture(row) {
  const slot = row.querySelector('.player-row__avatar');
  const { username } = row.dataset;
  const pic = pictures.get(username);
  if (!pic) {
    if (!slot.firstChild) slot.appendChild(el('span', { className: 'profile-btn__initial', text: [...username][0]?.toUpperCase() || '' }));
    return;
  }
  let img = slot.querySelector('img');
  if (!img) {
    img = el('img', { attrs: { alt: '' } });
    slot.replaceChildren(img);
  }
  applyAvatarImg(img, profileAvatarSrc(pic, 'assets/default_avatar.png'), { lazy: true, fallback: 'assets/default_avatar.png' });
}

// ---------- the rows ----------

/** A player's row; `mine` is marked "(you)". */
export function createPlayerRow(username, { mine = false } = {}) {
  const row = el('li', {
    className: `room-row player-row${mine ? ' is-me' : ''}`,
    dataset: { username },
    children: [
      el('span', { className: 'player-row__avatar', attrs: { 'aria-hidden': 'true' } }),
      el('div', {
        className: 'room-row__text player-row__text',
        children: [
          el('span', { className: 'room-row__name player-row__name', attrs: { title: username }, text: username }),
          ...(mine ? [el('span', { className: 'player-row__you', text: '(you)' })] : []),
        ],
      }),
    ],
  });
  drawPicture(row);
  return row;
}

/** Add, change or remove one optional part of a row in place; returns it (null: gone). */
export function syncPart(parent, selector, value, create, before = null) {
  let node = parent.querySelector(selector);
  if (value == null) {
    node?.remove();
    return null;
  }
  if (!node) {
    node = create();
    parent.insertBefore(node, before);
  }
  if (node.textContent !== value) node.textContent = value;
  return node;
}

/**
 * A row's ready mark: `mark` (tournamentSlot.js myMark) makes it a button
 * (id, onToggle), else status only; `shown` false: none.
 */
export function syncMark(row, { ready, mark = null, shown = true, id, onToggle }) {
  let node = row.querySelector('.ready-mark');
  if (!shown) {
    node?.remove();
    return;
  }
  const tag = mark ? 'BUTTON' : 'SPAN';
  if (node && node.tagName !== tag) {
    node.remove();
    node = null;
  }
  if (!node) {
    node = el(mark ? 'button' : 'span', { className: 'ready-mark', attrs: mark ? { type: 'button', id } : {} });
    if (mark) node.addEventListener('click', onToggle);
    else node.appendChild(el('span', { className: 'visually-hidden' }));
    row.appendChild(node);
  }
  node.classList.toggle('is-ready', ready);
  if (mark) {
    node.setAttribute('aria-label', mark.label);
    node.setAttribute('aria-pressed', String(mark.pressed));
    node.title = mark.hint;
  } else {
    const word = ready ? 'Ready' : 'Not ready';
    if (node.textContent !== word) node.firstChild.textContent = word;
  }
}
