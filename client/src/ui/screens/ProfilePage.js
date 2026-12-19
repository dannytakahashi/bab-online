/**
 * Profile Page Screen
 *
 * The player's own profile, two views under the title (Profile | Settings,
 * components/ViewTabs.js): Profile is what there is to read (picture: upload
 * or choose an avatar, Game History, stats, badges, the tournament history);
 * Settings is the controls (This browser: Table sounds; Account: Change
 * Password, Blocked Players, Admin for an admin; About: Privacy Policy,
 * Terms of Use; Sign Out; Delete Account). And another player's profile
 * (stats, the tournament history, report, block),
 * each a kit Modal (item 18b: focus trap, Escape, focus restore); the
 * avatar picker, the report form, the block and the sign-out confirmations are kit
 * Modals stacked on top. Classes from styles/screens.css; user text
 * (usernames, report reasons) only as text.
 */

import { clearAllSessionData } from '../../utils/sessionPersistence.js';
import { avatarSrc, profileAvatarSrc, applyAvatarImg, STOCK_MAX } from '../../utils/avatar.js';
import { el, createButton, createPanel, openModal } from '../kit/index.js';
import { showError } from '../components/Toast.js';
import { createStatsScopeControl } from '../components/StatsScopeControl.js';
import { createBadgesSection } from '../components/Badges.js';
import { createTournamentHistorySection } from '../components/TournamentHistory.js';
import { createSoundSwitch } from '../components/SoundToggle.js';
import { createViewTabs } from '../components/ViewTabs.js';
import { getBlockedUsers, onBlockedUsersChange } from '../../state/blockedUsers.js';
import { showGameHistoryPage } from './GameHistoryPage.js';
import { showAdminPanel } from './AdminPanel.js';
import { isAdmin, onAdminChange } from '../../admin/adminApi.js';
import {
  getStatsScope, setStatsScope, isStatsScope, createScopeRequester, scopePayload, BOT_STATS_EMPTY_NOTE, DEFAULT_STATS_SCOPE,
} from '../../state/statsScope.js';

/**
 * Module state - tracks current profile data and UI state.
 */
let currentProfile = null;
let currentSocket = null;
/** The open kit modals (profile, player profile, avatar picker, report / block dialogs). */
let profileModal = null;
let playerProfileModal = null;
let pictureModal = null;
let safetyModal = null;
let signOutModal = null;
/** Stops the open own profile's Blocked Players list following the block list. */
let stopBlockedList = null;
/** The stats section of the open own / other profile (scope control + region). */
let ownStats = null;
let playerStats = null;

const DEFAULT_AVATAR = 'assets/default_avatar.png';
export const VALID_PICTURE_TYPES = ['image/png', 'image/jpeg', 'image/jpg', 'image/gif', 'image/webp'];
const REPORT_MAX = 500;

/**
 * Get the appropriate profile picture source.
 *
 * @param {Object} profile - Profile data
 * @returns {string} Image source (base64 or URL)
 */
function getProfilePicSrc(profile) {
  return profileAvatarSrc(profile, DEFAULT_AVATAR);
}

/**
 * Resize, crop to square, and apply circular mask to an image file.
 * Output matches default profile pic dimensions with padding for border effect.
 *
 * @param {File} file - Image file to process
 * @param {number} targetSize - Target width/height in pixels
 * @returns {Promise<string>} Base64 encoded circular image (PNG with transparency)
 */
function resizeImage(file, targetSize = 612) {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = (e) => {
      const img = new Image();
      img.onload = () => {
        const canvas = document.createElement('canvas');
        const { width, height } = img;

        // Calculate center crop for square output
        const cropSize = Math.min(width, height);
        const cropX = (width - cropSize) / 2;
        const cropY = (height - cropSize) / 2;

        // Set canvas to target size (square)
        canvas.width = targetSize;
        canvas.height = targetSize;

        const ctx = canvas.getContext('2d');

        // Add padding to match default profile pics (which have transparent border area)
        const padding = targetSize * 0.16; // 16% padding on each side
        const innerSize = targetSize - (padding * 2);
        const centerX = targetSize / 2;
        const centerY = targetSize / 2;

        // Create circular clipping path with padding
        ctx.beginPath();
        ctx.arc(centerX, centerY, innerSize / 2, 0, Math.PI * 2);
        ctx.closePath();
        ctx.clip();

        // Draw the center-cropped square, scaled to inner size (with padding)
        ctx.drawImage(
          img,
          cropX, cropY, cropSize, cropSize, // Source: center square
          padding, padding, innerSize, innerSize, // Dest: centered with padding
        );

        // Convert to base64 PNG (for transparency)
        const base64 = canvas.toDataURL('image/png');
        resolve(base64);
      };
      img.onerror = reject;
      img.src = e.target.result;
    };
    reader.onerror = reject;
    reader.readAsDataURL(file);
  });
}

/**
 * Handle file upload for custom profile picture.
 *
 * @param {Event} event - File input change event
 * @param {Object} socket - Socket instance
 */
export async function handleFileUpload(event, socket) {
  const file = event.target.files?.[0];
  if (!file) return;

  // Validate file type
  if (!VALID_PICTURE_TYPES.includes(file.type)) {
    showError('Invalid file type. Please use PNG, JPEG, GIF, or WebP.');
    event.target.value = '';
    return;
  }

  try {
    // Resize and compress image
    const resizedImage = await resizeImage(file, 200);

    // Send to server
    socket.emit('uploadProfilePic', { imageData: resizedImage });
  } catch (error) {
    console.error('Error processing image:', error);
    showError('Failed to process image. Please try again.');
  } finally {
    // the same file can be picked again
    event.target.value = '';
  }
}

/**
 * Create a stat item element.
 *
 * @param {string} label - Stat label
 * @param {string} value - Stat value
 * @returns {HTMLElement} Stat item div
 */
function createStatItem(label, value) {
  return el('div', {
    className: 'stat',
    children: [el('div', { className: 'stat__value', text: value }), el('div', { className: 'stat__label', text: label })],
  });
}

/** The 3 x 4 statistics grid (both profiles). */
function createStatsGrid(stats = {}) {
  const gamesPlayed = stats.gamesPlayed || 0;
  const per = (total, digits = 1) => (gamesPlayed > 0 ? ((total || 0) / gamesPlayed).toFixed(digits) : '0');

  const winPct = gamesPlayed > 0 ? ((stats.wins / gamesPlayed) * 100).toFixed(1) + '%' : '0%';
  const tricksPerBid = stats.totalTricksBid > 0 ? (stats.totalTricksTaken / stats.totalTricksBid).toFixed(2) : '0';
  const setRate = stats.totalHands > 0 ? ((stats.totalSets / stats.totalHands) * 100).toFixed(1) + '%' : '0%';
  const avgHSI = (stats.totalHands || 0) > 0 ? ((stats.totalHSI || 0) / stats.totalHands).toFixed(1) : '0';

  const grid = el('div', { className: 'stats-grid' });
  [
    // Row 1: Games, Wins, Losses
    ['Games Played', String(gamesPlayed)],
    ['Wins', String(stats.wins || 0)],
    ['Losses', String(stats.losses || 0)],
    // Row 2: Win %, Points/Game, Tricks Bid/Game
    ['Win Rate', winPct],
    ['Points/Game', per(stats.totalPoints)],
    ['Bids/Game', per(stats.totalTricksBid)],
    // Row 3: Tricks/Game, Tricks per Bid, Set Rate
    ['Tricks/Game', per(stats.totalTricksTaken)],
    ['Tricks/Bid', tricksPerBid],
    ['Set Rate', setRate],
    // Row 4: Drag, Faults/Game, HSI
    ['Drag', per(stats.totalSetPoints)],
    ['Faults/Game', per(stats.totalFaults, 2)],
    ['HSI', avgHSI],
  ].forEach(([label, value]) => grid.appendChild(createStatItem(label, value)));

  return grid;
}

/**
 * The statistics heading, the stats scope control (All games | Human games
 * | Bot games, state/statsScope.js) and the grid. Switching asks the server
 * again (`request(scope)`); the reply replaces only the grid (update), so
 * the picture, the buttons and focus on the control stay as they are.
 *
 * @param {Object} stats
 * @param {string} scope - the scope `stats` is for
 * @param {(scope: string) => void} request - sends the request for a new scope
 * @param {string} regionId
 */
function createStatsSection(stats, scope, request, regionId) {
  let current = isStatsScope(scope) ? scope : DEFAULT_STATS_SCOPE;
  const region = el('div', { className: 'scope-region', attrs: { id: regionId } });
  const fill = (st) => {
    const nodes = [];
    if (current === 'bots' && !(st?.gamesPlayed > 0)) nodes.push(el('p', { className: 'scope-note', text: BOT_STATS_EMPTY_NOTE }));
    nodes.push(createStatsGrid(st || {}));
    region.replaceChildren(...nodes);
  };
  fill(stats);
  const send = createScopeRequester(request);
  const control = createStatsScopeControl({
    value: current,
    label: 'Which games the statistics count',
    onChange: (next) => {
      setStatsScope(next);
      current = next;
      region.setAttribute('aria-busy', 'true');
      send.request(next);
    },
  });
  control.element.setAttribute('aria-controls', regionId);
  return {
    nodes: [el('h3', { className: 'section-title', text: 'Statistics' }), control.element, region],
    update(st, sc) {
      if (isStatsScope(sc)) {
        current = sc;
        control.setValue(sc);
      }
      fill(st);
      region.removeAttribute('aria-busy');
    },
    idle() {
      region.removeAttribute('aria-busy');
    },
    cancel() {
      send.cancel();
    },
  };
}

/** The round picture (img id for the own profile, which updates in place). */
function createAvatar(profile, imgId = null) {
  const img = el('img', { attrs: { id: imgId, alt: `${profile.username}'s profile picture` } });
  applyAvatarImg(img, getProfilePicSrc(profile), { fallback: DEFAULT_AVATAR });
  return el('div', { className: 'profile-avatar', attrs: { id: imgId ? 'profilePicContainer' : null }, children: [img] });
}

/**
 * The avatar picker: a kit Modal over the profile (Escape closes it, not
 * the profile; focus starts on the current picture).
 *
 * @param {Object} socket - Socket instance
 * @param {number} currentPic - Currently selected picture number
 */
function openPictureSelector(socket, currentPic) {
  if (pictureModal?.isOpen()) return pictureModal;

  const grid = el('div', { className: 'avatar-grid', attrs: { role: 'group', 'aria-label': 'Avatars' } });
  let current = null;
  for (let i = 1; i <= STOCK_MAX; i++) {
    const isCurrent = i === currentPic;
    const picBtn = el('button', {
      className: `avatar-option${isCurrent ? ' is-current' : ''}`,
      attrs: { type: 'button', 'aria-label': `Avatar ${i}`, 'aria-pressed': String(isCurrent) },
    });
    const img = el('img', { attrs: { alt: '' } });
    applyAvatarImg(img, avatarSrc(i), { lazy: true });
    picBtn.appendChild(img);
    picBtn.addEventListener('click', () => {
      socket.emit('updateProfilePic', { profilePic: i });
      removePictureSelector();
    });
    if (isCurrent) current = picBtn;
    grid.appendChild(picBtn);
  }

  pictureModal = openModal({
    title: 'Select Profile Picture',
    closable: true,
    closeLabel: 'Close avatar picker',
    id: 'profilePicSelector',
    className: 'page-modal page-modal--picker',
    body: grid,
    initialFocus: current,
    onClose: () => {
      pictureModal = null;
    },
  });
  return pictureModal;
}

/**
 * Remove the picture selector.
 */
function removePictureSelector() {
  pictureModal?.close('api');
  pictureModal = null;
  document.getElementById('profilePicSelector')?.remove();
}

/**
 * Show the profile page.
 *
 * @param {Object} profile - Profile data (username, profilePic, stats)
 * @param {Object} socket - Socket instance
 * @param {string} [scope] - the stats scope `profile.stats` is for (default: the device's choice)
 * @param {Array} [badges] - the badges this player has earned (below the statistics)
 */
export function showProfilePage(profile, socket, scope = getStatsScope(), badges = []) {
  console.log('Showing profile page...', profile);

  // Remove any existing profile page
  removeProfilePage();

  currentProfile = profile;
  currentSocket = socket;

  // Profile picture section
  const picInfo = el('div', { className: 'profile-hero__info' });
  picInfo.appendChild(el('div', { className: 'section-label', text: 'Profile Picture' }));

  // Hidden file input (the button opens it)
  const fileInput = el('input', {
    attrs: { type: 'file', accept: VALID_PICTURE_TYPES.join(','), hidden: true, 'aria-label': 'Upload a profile picture', id: 'profilePicFileInput' },
  });
  fileInput.addEventListener('change', (e) => handleFileUpload(e, socket));

  picInfo.appendChild(el('div', {
    className: 'btn-row',
    children: [
      createButton({ label: 'Upload Picture', variant: 'primary', size: 'sm', onClick: () => fileInput.click() }),
      fileInput,
      createButton({
        label: 'Choose Avatar',
        variant: 'secondary',
        size: 'sm',
        onClick: () => openPictureSelector(socket, currentProfile?.profilePic ?? profile.profilePic),
      }),
    ],
  }));

  const hero = createPanel({ elevation: 1, className: 'profile-hero screen-section', children: [createAvatar(profile, 'profilePicImage'), picInfo] });
  const section = createStatsSection(profile.stats, scope, (next) => socket?.emit('getProfile', { scope: next }), 'profileStatsRegion');
  ownStats = section;
  const badgeSection = createBadgesSection(badges, 'profileBadgesRegion');

  profileModal = openModal({
    title: profile.username,
    closable: true,
    closeLabel: 'Close profile',
    id: 'profilePageOverlay',
    dialogId: 'profilePageModal',
    className: 'page-modal',
    body: createProfileViews(
      [hero, createGameHistorySection(socket), ...section.nodes, ...badgeSection.nodes, ...createTournamentHistorySection(profile, 'profileTournaments').nodes],
      createSettingsView(socket, profile.username),
    ),
    onClose: () => {
      profileModal = null;
      removePictureSelector();
      closeSignOutDialog();
      stopBlockedList?.();
      stopBlockedList = null;
      currentProfile = null;
      section.cancel();
      if (ownStats === section) ownStats = null;
    },
  });
}

/**
 * New stats for the open own profile (a scope switch's reply): only the
 * grid changes.
 *
 * @returns {boolean} false when the own profile is not open (or is another account's)
 */
export function updateProfileStats(profile, scope) {
  if (!profileModal || !ownStats || !profile || profile.username !== currentProfile?.username) return false;
  ownStats.update(profile.stats, scope);
  return true;
}

/**
 * A full-width row of the own profile's lists: one size and one left edge
 * for every action. `kind` 'link' (a chevron: it goes somewhere), 'expand'
 * (a chevron that turns when its form is open) or 'plain'.
 */
function actionRow({ label, kind = 'plain', className = '', attrs = {}, onClick = null }) {
  const btn = el('button', {
    className: ['action-row', kind === 'plain' ? '' : `action-row--${kind}`, className].filter(Boolean).join(' '),
    attrs: { type: 'button', ...attrs },
    text: label,
  });
  if (onClick) btn.addEventListener('click', onClick);
  return btn;
}

/**
 * The own profile's two views under the title: the kit's two-view control
 * "Profile | Settings" and one panel each. Both panels stay in the document,
 * the one not chosen with `hidden`; every open starts on Profile.
 *
 * @param {Node[]} profileNodes
 * @param {HTMLElement} settings - createSettingsView's panel
 * @returns {Node[]} the modal's body
 */
function createProfileViews(profileNodes, settings) {
  const profilePanel = el('div', { className: 'profile-view', attrs: { id: 'profileViewProfile' }, children: profileNodes });
  const tabs = createViewTabs({
    label: 'Profile page',
    tabs: [
      { key: 'profile', label: 'Profile', panel: profilePanel },
      { key: 'settings', label: 'Settings', panel: settings },
    ],
  });
  tabs.element.id = 'profileViewTabs';
  tabs.element.classList.add('profile-view-tabs');
  return [tabs.element, profilePanel, settings];
}

/** A group of the Settings view: a small label over one list of rows. */
function settingsGroup(label, id, rows, hint = null) {
  return el('section', {
    className: 'settings-group',
    attrs: { 'aria-labelledby': id },
    children: [
      el('h3', { className: 'section-label', text: label, attrs: { id } }),
      el('div', { className: 'action-list', children: rows }),
      hint ? el('p', { className: 'settings-hint', text: hint.text, attrs: { id: hint.id } }) : null,
    ].filter(Boolean),
  });
}

export const SOUND_HINT = 'Card, turn and trick sounds. The speaker at the table is the same switch.';

/**
 * The own profile's Settings view: what is kept in this browser (Table
 * sounds), what follows the account (Change Password, Blocked Players,
 * Admin for an admin), About (the two legal pages, each in a new tab), then
 * Sign Out and, last and apart, Delete Account, quiet until it is opened.
 *
 * @param {Object} socket
 * @param {string} username - the signed-in player
 * @returns {HTMLElement}
 */
function createSettingsView(socket, username) {
  return el('div', {
    className: 'profile-view profile-settings',
    attrs: { id: 'profileViewSettings' },
    children: [
      settingsGroup('This browser', 'profileBrowserTitle', [
        // the hint is the switch's description, so a screen reader reads it too
        createSoundSwitch({ id: 'profileSoundSwitch', describedBy: 'profileSoundHint' }),
      ], { id: 'profileSoundHint', text: SOUND_HINT }),
      settingsGroup('Account', 'profileAccountTitle', [
        createPasswordChange(socket),
        createBlockedPlayers(socket),
        createAdminRow(socket, username),
      ]),
      settingsGroup('About', 'profileAboutTitle', [
        legalLink('Privacy Policy', '/privacy', 'profilePrivacyLink'),
        legalLink('Terms of Use', '/terms', 'profileTermsLink'),
      ]),
      el('div', { className: 'action-list settings-signout', children: [createSignOutButton()] }),
      createDangerZone(socket),
    ],
  });
}

export const NEW_TAB_NOTE = ' (opens in a new tab)';

/**
 * A legal page's row: a real link, opened in a new tab so the game stays.
 * It says so: an arrow out (not the in-app chevron) for the eye, and
 * NEW_TAB_NOTE in its name for a screen reader.
 */
function legalLink(label, href, id) {
  return el('a', {
    className: 'action-row action-row--external',
    attrs: { id, href, target: '_blank', rel: 'noopener' },
    children: [el('span', { text: label }), el('span', { className: 'visually-hidden', text: NEW_TAB_NOTE })],
  });
}

/**
 * Blocked Players: a row with the count that expands into the names, each
 * with Unblock (c2s unblockUser {username} -> blockListUpdated, the same
 * request as the player profile's Unblock). The list follows
 * state/blockedUsers.js while the profile is open; a pressed Unblock waits
 * for the server's answer (a refusal makes it usable again). While it waits
 * it is aria-disabled, never `disabled`: a disabled button loses the focus
 * to <body>, and the redraw could not put it back.
 *
 * @param {Object} socket
 * @returns {HTMLElement}
 */
function createBlockedPlayers(socket) {
  const count = el('span', { className: 'action-row__value', attrs: { id: 'blockedPlayersCount' } });
  const toggle = el('button', {
    className: 'action-row action-row--expand action-row--count',
    attrs: { type: 'button', id: 'blockedPlayersToggle', 'aria-expanded': 'false', 'aria-controls': 'blockedPlayersList' },
    children: [el('span', { className: 'action-row__label', text: 'Blocked Players' }), count],
  });
  const list = el('div', { className: 'blocked-list', attrs: { id: 'blockedPlayersList', hidden: true } });

  const render = (names) => {
    // The redraw makes new buttons: focus on an Unblock goes to the same
    // name's new one (a refusal), or to the heading row once the name left
    const active = document.activeElement;
    const hadFocus = list.contains(active);
    const focusedName = hadFocus ? active.dataset?.unblock ?? null : null;
    let again = null;
    count.textContent = String(names.length);
    toggle.setAttribute('aria-label', `Blocked Players, ${names.length}`);
    if (!names.length) {
      list.replaceChildren(el('p', { className: 'blocked-list__empty', text: 'No blocked players.' }));
    } else {
      const ul = el('ul', { className: 'blocked-list__rows', attrs: { 'aria-label': 'Blocked players' } });
      for (const name of names) {
        const unblock = createButton({
          label: 'Unblock',
          variant: 'secondary',
          size: 'sm',
          attrs: { 'aria-label': `Unblock ${name}` },
          onClick: () => {
            if (unblock.getAttribute('aria-disabled') === 'true') return;
            unblock.setAttribute('aria-disabled', 'true');
            socket?.emit('unblockUser', { username: name });
          },
        });
        unblock.dataset.unblock = name;
        if (name === focusedName) again = unblock;
        // a username only ever as text
        ul.appendChild(el('li', { className: 'blocked-list__row', children: [el('span', { className: 'blocked-list__name', text: name }), unblock] }));
      }
      list.replaceChildren(ul);
    }
    if (hadFocus) (again || toggle).focus();
  };
  render(getBlockedUsers());
  stopBlockedList?.();
  stopBlockedList = onBlockedUsersChange(render);

  toggle.addEventListener('click', () => {
    list.hidden = !list.hidden;
    toggle.setAttribute('aria-expanded', String(!list.hidden));
  });

  return el('section', { className: 'blocked-players', attrs: { id: 'profileBlockedPlayers', 'aria-label': 'Blocked players' }, children: [toggle, list] });
}

/**
 * The admin panel's row, for admins only (display: the server checks every
 * admin request). It follows the flag while the profile is open: granted at
 * sign-in, gone when the server says this connection is not an admin.
 */
function createAdminRow(socket, username) {
  return actionRow({
    label: 'Admin', kind: 'link', attrs: { id: 'profileAdminButton', hidden: !isAdmin() }, onClick: () => showAdminPanel(socket, { username }),
  });
}

onAdminChange((on) => {
  const row = document.getElementById('profileAdminButton');
  if (!row) return;
  const hadFocus = document.activeElement === row;
  row.hidden = !on;
  // A hidden row cannot keep focus: the row before it takes it
  if (hadFocus && !on) document.getElementById('blockedPlayersToggle')?.focus();
});

/**
 * Game history (owner 2026-11-28): the own profile's way into the player's
 * finished games, read back hand by hand (GameHistoryPage.js); the Profile
 * view's one link, right under the picture. Own profile
 * only: a game is shown to the players who were in it.
 *
 * @param {Object} socket
 * @returns {HTMLElement}
 */
export function createGameHistorySection(socket) {
  const btn = actionRow({ label: 'Game History', kind: 'link', attrs: { id: 'profileGameHistoryButton' }, onClick: () => showGameHistoryPage(socket) });
  return el('section', {
    className: 'profile-history action-list',
    attrs: { id: 'profileGameHistory', 'aria-label': 'Game History' },
    children: [btn],
  });
}

/**
 * Sign Out: the web client stays signed in across visits, so shared family
 * computers need an explicit way to switch players. It asks first
 * (openSignOutDialog).
 *
 * @returns {HTMLElement}
 */
export function createSignOutButton() {
  return actionRow({
    label: 'Sign Out',
    className: 'profile-signout',
    attrs: { id: 'profileSignOutButton' },
    onClick: () => openSignOutDialog(signOut),
  });
}

function signOut() {
  clearAllSessionData();
  // Reloading drops the socket; the server's disconnect flow cleans up
  window.location.reload();
}

function closeSignOutDialog() {
  signOutModal?.close('api');
  signOutModal = null;
}

/**
 * "Sign out?": a kit Modal confirmation over the profile, the title alone
 * with Cancel and a danger "Sign Out" (Escape / Cancel stay signed in;
 * focus starts on Cancel).
 *
 * @param {Function} onConfirm
 */
export function openSignOutDialog(onConfirm) {
  closeSignOutDialog();
  const cancel = createButton({ label: 'Cancel', variant: 'secondary', attrs: { id: 'signOutCancel' }, onClick: () => closeSignOutDialog() });
  const confirm = createButton({
    label: 'Sign Out',
    variant: 'danger',
    attrs: { id: 'signOutConfirm' },
    onClick: () => {
      closeSignOutDialog();
      onConfirm();
    },
  });
  signOutModal = openModal({
    title: 'Sign out?',
    id: 'signOutDialog',
    className: 'page-modal',
    actions: [cancel, confirm],
    initialFocus: cancel,
    onClose: () => {
      signOutModal = null;
    },
  });
  return signOutModal;
}

// The new-password rule (server setPassword.checkPasswordRule: 8-100;
// existing shorter passwords still sign in)
export const PASSWORD_MIN = 8;
export const PASSWORD_MAX = 100;

export const PASSWORD_CHANGE_COPY = Object.freeze({
  open: 'Change Password',
  submit: 'Change Password',
  busy: 'Changing…',
  current: 'Current password',
  next: `New password (at least ${PASSWORD_MIN} characters)`,
  again: 'New password again',
  empty: 'Fill in all three fields.',
  short: `The new password must be at least ${PASSWORD_MIN} characters.`,
  long: `The new password can be at most ${PASSWORD_MAX} characters.`,
  mismatch: 'The two new passwords do not match.',
  same: 'Choose a new password that is different from the current one.',
  noAnswer: 'No answer from the server. Try again.',
});
// A reply that never comes (a dropped socket): the form is usable again
const PASSWORD_CHANGE_TIMEOUT_MS = 10000;

let passwordChange = null; // { form, fields, submit, status, timer } while the profile is open

/**
 * Change password (c2s changePassword {current, next} ->
 * changePasswordResponse {success, message}): a button that expands into a
 * form with three labelled password fields, checked here first with the
 * server's rule; on success this device stays signed in and the server
 * signs out every other one.
 *
 * @param {Object} socket - Socket instance
 * @returns {HTMLElement}
 */
function createPasswordChange(socket) {
  const C = PASSWORD_CHANGE_COPY;
  const section = el('section', { className: 'password-change', attrs: { 'aria-label': 'Change password' } });
  const toggle = actionRow({
    label: C.open,
    kind: 'expand',
    attrs: { id: 'changePasswordToggle', 'aria-expanded': 'false', 'aria-controls': 'changePasswordForm' },
  });
  section.appendChild(toggle);

  const field = (id, label, autocomplete) => {
    const input = el('input', {
      className: 'kit-input',
      attrs: { id, type: 'password', name: id, autocomplete, autocapitalize: 'none', spellcheck: 'false', maxlength: String(PASSWORD_MAX), 'aria-describedby': 'changePasswordStatus' },
    });
    input.addEventListener('input', () => {
      input.classList.remove('is-invalid');
      input.removeAttribute('aria-invalid');
    });
    return {
      input,
      node: el('div', { className: 'field', children: [el('label', { className: 'field__label', attrs: { for: id }, text: label }), input] }),
    };
  };
  const current = field('changePasswordCurrent', C.current, 'current-password');
  const next = field('changePasswordNew', C.next, 'new-password');
  const again = field('changePasswordAgain', C.again, 'new-password');
  const submit = createButton({ label: C.submit, variant: 'primary', size: 'sm', type: 'submit', attrs: { id: 'changePasswordSubmit' } });
  // role=status: success and refusals are both read out politely
  const status = el('p', { className: 'password-change__status', attrs: { id: 'changePasswordStatus', role: 'status', 'aria-live': 'polite' } });
  const form = el('form', {
    className: 'password-change__form',
    attrs: { id: 'changePasswordForm', hidden: true, novalidate: true },
    children: [current.node, next.node, again.node, el('div', { className: 'btn-row', children: [submit] }), status],
  });
  section.appendChild(form);

  const say = (text, tone = '') => {
    status.textContent = text;
    status.classList.toggle('is-error', tone === 'error');
    status.classList.toggle('is-success', tone === 'success');
  };
  const invalid = (f, text) => {
    f.input.classList.add('is-invalid');
    f.input.setAttribute('aria-invalid', 'true');
    say(text, 'error');
    f.input.focus();
  };

  toggle.addEventListener('click', () => {
    form.hidden = !form.hidden;
    toggle.setAttribute('aria-expanded', String(!form.hidden));
    if (!form.hidden) current.input.focus();
  });

  form.addEventListener('submit', (e) => {
    e.preventDefault();
    if (submit.disabled) return;
    // Trimmed like the web's Sign In and Register, so the new password is
    // the one this site's sign-in will send
    const cur = current.input.value.trim();
    const pw = next.input.value.trim();
    const pw2 = again.input.value.trim();
    if (!cur) return invalid(current, C.empty);
    if (!pw) return invalid(next, C.empty);
    if (!pw2) return invalid(again, C.empty);
    if (pw.length < PASSWORD_MIN) return invalid(next, C.short);
    if (pw.length > PASSWORD_MAX) return invalid(next, C.long);
    if (pw !== pw2) return invalid(again, C.mismatch);
    if (pw === cur) return invalid(next, C.same);
    say('');
    submit.disabled = true;
    submit.textContent = C.busy;
    clearTimeout(passwordChange?.timer);
    passwordChange.timer = setTimeout(() => showChangePasswordResult({ success: false, message: C.noAnswer }), PASSWORD_CHANGE_TIMEOUT_MS);
    socket?.emit('changePassword', { current: cur, next: pw });
  });

  passwordChange = { form, fields: { current, next, again }, submit, status, say, timer: null };
  return section;
}

/**
 * changePasswordResponse {success, message}: the form says it (a success
 * clears the three fields; a wrong current password puts focus back there).
 *
 * @param {{success?: boolean, message?: string}} data
 * @returns {boolean} false when the form is not open
 */
export function showChangePasswordResult(data) {
  if (!passwordChange || !passwordChange.form.isConnected) return false;
  const { fields, submit, say } = passwordChange;
  clearTimeout(passwordChange.timer);
  passwordChange.timer = null;
  submit.disabled = false;
  submit.textContent = PASSWORD_CHANGE_COPY.submit;
  if (data.success) {
    for (const f of Object.values(fields)) f.input.value = '';
    say(data.message || 'Password changed.', 'success');
    return true;
  }
  say(data.message || 'Password change failed.', 'error');
  const target = /current password/i.test(data.message || '') ? fields.current : fields.next;
  target.input.focus();
  return true;
}

/**
 * Create the account-deletion section: a Delete Account button that expands
 * into a password-confirm form.
 *
 * @param {Object} socket - Socket instance
 * @returns {HTMLElement}
 */
function createDangerZone(socket) {
  const section = el('section', { className: 'danger-zone', attrs: { 'aria-label': 'Delete account' } });

  const confirmArea = el('div', { className: 'danger-zone__confirm', attrs: { id: 'deleteAccountConfirm', hidden: true } });
  const deleteBtn = actionRow({
    label: 'Delete Account',
    kind: 'expand',
    className: 'action-row--danger',
    attrs: { 'aria-expanded': 'false', 'aria-controls': 'deleteAccountConfirm' },
  });
  section.appendChild(deleteBtn);

  confirmArea.appendChild(el('p', {
    className: 'danger-zone__warning',
    attrs: { id: 'deleteAccountWarning' },
    text: 'This permanently deletes your account, statistics, and profile. This cannot be undone. Your username stays reserved for 30 days. Enter your password to confirm.',
  }));

  const passwordInput = el('input', {
    className: 'kit-input',
    attrs: {
      type: 'password', placeholder: 'Password', autocomplete: 'current-password',
      'aria-label': 'Password', 'aria-describedby': 'deleteAccountWarning',
    },
  });
  passwordInput.addEventListener('input', () => passwordInput.classList.remove('is-invalid'));

  const confirmBtn = createButton({
    label: 'Permanently Delete',
    variant: 'danger',
    onClick: () => {
      const password = passwordInput.value;
      if (!password) {
        passwordInput.classList.add('is-invalid');
        passwordInput.setAttribute('aria-invalid', 'true');
        passwordInput.focus();
        return;
      }
      passwordInput.removeAttribute('aria-invalid');
      confirmBtn.disabled = true;
      confirmBtn.textContent = 'Deleting…';
      socket.emit('deleteAccount', { password });
    },
  });
  confirmArea.appendChild(el('div', { className: 'danger-zone__form', children: [passwordInput, confirmBtn] }));
  confirmArea.appendChild(el('div', { className: 'danger-zone__error', attrs: { id: 'deleteAccountError', role: 'alert' } }));

  section.appendChild(confirmArea);

  deleteBtn.addEventListener('click', () => {
    confirmArea.hidden = !confirmArea.hidden;
    deleteBtn.setAttribute('aria-expanded', String(!confirmArea.hidden));
    if (!confirmArea.hidden) passwordInput.focus();
  });

  return section;
}

/**
 * Re-enable the delete-account form after a failed attempt.
 *
 * @param {string} message - Error message to display
 */
export function showDeleteAccountError(message) {
  const errorMsg = document.getElementById('deleteAccountError');
  if (errorMsg) {
    errorMsg.textContent = message;
  }
  const buttons = document.querySelectorAll('#profilePageModal button');
  buttons.forEach((btn) => {
    if (btn.textContent === 'Deleting…') {
      btn.disabled = false;
      btn.textContent = 'Permanently Delete';
    }
  });
}

/**
 * Update the profile picture display after a successful update.
 *
 * @param {number} newPic - New profile picture number
 */
export function updateProfilePicDisplay(newPic) {
  if (currentProfile) {
    currentProfile.profilePic = newPic;
    currentProfile.customProfilePic = null; // Clear custom pic when choosing avatar
  }

  const picImg = document.getElementById('profilePicImage');
  if (picImg) {
    applyAvatarImg(picImg, avatarSrc(newPic, DEFAULT_AVATAR), { fallback: DEFAULT_AVATAR });
  }
}

/**
 * Update the profile picture display after a successful custom upload.
 *
 * @param {string} customPic - Base64 encoded custom profile picture
 */
export function updateCustomProfilePicDisplay(customPic) {
  if (currentProfile) {
    currentProfile.customProfilePic = customPic;
  }

  const picImg = document.getElementById('profilePicImage');
  if (picImg) {
    applyAvatarImg(picImg, avatarSrc(customPic, DEFAULT_AVATAR), { fallback: DEFAULT_AVATAR });
  }
}

/**
 * Remove the profile page.
 */
export function removeProfilePage() {
  clearTimeout(passwordChange?.timer);
  passwordChange = null;
  removePictureSelector();
  closeSignOutDialog();
  stopBlockedList?.();
  stopBlockedList = null;
  profileModal?.close('api');
  profileModal = null;
  document.getElementById('profilePageOverlay')?.remove();
  currentProfile = null;
  ownStats?.cancel();
  ownStats = null;
}

/**
 * Check if profile page is currently visible.
 *
 * @returns {boolean} True if profile page is visible
 */
export function isProfilePageVisible() {
  return document.getElementById('profilePageOverlay') !== null;
}

function closeSafetyDialog() {
  safetyModal?.close('api');
  safetyModal = null;
}

/**
 * Report a player: a kit Modal with a labelled reason field (it replaced
 * window.prompt). Send is enabled once there is a reason.
 */
export function openReportDialog(username, socket) {
  closeSafetyDialog();
  const fieldId = 'reportReasonInput';
  const reason = el('textarea', {
    className: 'kit-input kit-textarea',
    attrs: { id: fieldId, maxlength: REPORT_MAX, rows: 4, placeholder: 'Describe what happened' },
  });
  const field = el('div', {
    className: 'field',
    children: [el('label', { className: 'field__label', attrs: { for: fieldId }, text: `What did ${username} do?` }), reason],
  });
  const cancel = createButton({ label: 'Cancel', variant: 'secondary', onClick: () => closeSafetyDialog() });
  const send = createButton({
    label: 'Send Report',
    variant: 'primary',
    attrs: { disabled: true },
    onClick: () => {
      const text = reason.value.trim();
      if (!text) return;
      socket.emit('reportUser', { username, reason: text.slice(0, REPORT_MAX), context: '' });
      closeSafetyDialog();
    },
  });
  reason.addEventListener('input', () => {
    send.disabled = !reason.value.trim();
  });
  safetyModal = openModal({
    title: `Report ${username}`,
    id: 'reportUserDialog',
    className: 'page-modal',
    body: field,
    actions: [cancel, send],
    initialFocus: reason,
    onClose: () => {
      safetyModal = null;
    },
  });
  return safetyModal;
}

/**
 * Block a player: a kit Modal confirmation (Escape / Cancel keep them).
 */
export function openBlockDialog(username, onConfirm) {
  closeSafetyDialog();
  const cancel = createButton({ label: 'Cancel', variant: 'secondary', onClick: () => closeSafetyDialog() });
  const block = createButton({
    label: 'Block',
    variant: 'danger',
    onClick: () => {
      closeSafetyDialog();
      onConfirm();
    },
  });
  safetyModal = openModal({
    title: `Block ${username}?`,
    id: 'blockUserDialog',
    className: 'page-modal',
    body: el('p', { className: 'dialog-copy', text: 'You will no longer see their chat messages. You can unblock them from their profile or from Settings on your own profile.' }),
    actions: [cancel, block],
    initialFocus: cancel,
    onClose: () => {
      safetyModal = null;
    },
  });
  return safetyModal;
}

/**
 * Show a read-only profile page for viewing another player.
 *
 * @param {Object} profile - Profile data (username, profilePic, stats)
 * @param {Object} [socket] - Socket instance (enables report/block actions)
 * @param {Object} [options] - { isBlocked } current block state for the toggle,
 *   { scope } the stats scope `profile.stats` is for (default: the device's choice),
 *   { badges } the badges that player has earned (below the statistics),
 *   { me } the signed-in player: my own name (the Players page, my seat's
 *   avatar) shows my profile as others see it, with no Report or Block
 *   (owner 2026-11-28); the Profile page stays my own, with its controls
 */
export function showPlayerProfilePage(profile, socket, options = {}) {
  socket = socket || currentSocket;
  // Remove any existing player profile page
  removePlayerProfilePage();

  // Profile picture (read-only — no upload/choose buttons)
  const hero = createPanel({
    elevation: 1,
    className: 'profile-hero screen-section',
    children: [createAvatar(profile), el('div', { className: 'profile-hero__name', text: profile.username })],
  });

  const body = [hero];

  // Report / Block actions (App Store Guideline 1.2 — UGC safety), never on my own
  if (socket && !(options.me && profile.username === options.me)) {
    const reportBtn = createButton({
      label: 'Report',
      variant: 'secondary',
      size: 'sm',
      className: 'tone-warning',
      onClick: () => openReportDialog(profile.username, socket),
    });

    let isBlocked = !!options.isBlocked;
    const blockBtn = createButton({ label: 'Block', variant: 'secondary', size: 'sm' });
    blockBtn.id = 'playerBlockButton';
    const renderBlockBtn = () => {
      blockBtn.textContent = isBlocked ? 'Unblock' : 'Block';
      blockBtn.classList.toggle('tone-danger', !isBlocked);
      blockBtn.setAttribute('aria-pressed', String(isBlocked));
    };
    renderBlockBtn();
    const toggleBlock = () => {
      socket.emit(isBlocked ? 'unblockUser' : 'blockUser', { username: profile.username });
      isBlocked = !isBlocked;
      renderBlockBtn();
    };
    blockBtn.addEventListener('click', () => {
      if (isBlocked) toggleBlock();
      else openBlockDialog(profile.username, toggleBlock);
    });

    body.push(el('div', { className: 'safety-row', children: [reportBtn, blockBtn] }));
  }

  const section = createStatsSection(
    profile.stats,
    options.scope ?? getStatsScope(),
    (next) => socket?.emit('getPlayerProfile', scopePayload({ username: profile.username }, next)),
    'playerProfileStatsRegion',
  );
  section.username = profile.username;
  playerStats = section;
  body.push(...section.nodes);
  body.push(...createBadgesSection(options.badges, 'playerProfileBadgesRegion').nodes);
  // The tournament history (every scope the same: a scope switch leaves it)
  body.push(...createTournamentHistorySection(profile, 'playerProfileTournaments').nodes);

  playerProfileModal = openModal({
    title: profile.username,
    closable: true,
    closeLabel: 'Close profile',
    id: 'playerProfilePageOverlay',
    dialogId: 'playerProfilePageModal',
    className: 'page-modal',
    body,
    onClose: () => {
      playerProfileModal = null;
      closeSafetyDialog();
      section.cancel();
      if (playerStats === section) playerStats = null;
    },
  });
}

/**
 * New stats for the open player profile of the same player (a scope
 * switch's reply): only the grid changes; report / block stay.
 *
 * @returns {boolean} false when no profile of that player is open
 */
export function updatePlayerProfileStats(profile, scope) {
  if (!playerProfileModal || !playerStats || !profile || playerStats.username !== profile.username) return false;
  playerStats.update(profile.stats, scope);
  return true;
}

/** A failed stats request: the open profiles stop waiting (the error is shown elsewhere). */
export function profileStatsRequestFailed() {
  ownStats?.idle();
  playerStats?.idle();
}

/**
 * Remove the read-only player profile page.
 */
export function removePlayerProfilePage() {
  closeSafetyDialog();
  playerProfileModal?.close('api');
  playerProfileModal = null;
  document.getElementById('playerProfilePageOverlay')?.remove();
  playerStats?.cancel();
  playerStats = null;
}

/** Whether a player profile page is open (any player). */
export function isPlayerProfilePageVisible() {
  return document.getElementById('playerProfilePageOverlay') !== null;
}
