/**
 * Leaderboard Page Screen
 *
 * A kit Modal with two views, Leaderboard and Records (2026-11-28: one page,
 * as iOS's Stats sheet; components/ViewTabs.js). Leaderboard is the player
 * stats in a sortable table (item 18b: classes from styles/screens.css,
 * usernames as text); Records is RecordsPage.js, asked for the first time it
 * is chosen. The view tabs are the modal's header (no title; the dialog is
 * named "Stats"), beside one "games counted" filter button
 * (components/StatsScopeMenu.js: All games | Human games | Bot games,
 * state/statsScope.js), so the header is one row at every width (Stats
 * screen redesign, owner-approved 2026-12-18). All games is the
 * default; any other choice fills the button, and nothing else repeats it
 * (owner 2026-12-19). The choice is shared: a switch re-asks the view on
 * screen and swaps it in place when the reply comes (main.js updateLeaderboardPage /
 * updateRecordsPage), focus back on the filter button; the other view is
 * asked when it is next chosen.
 *
 * A player's avatar opens their profile over this page (owner 2026-11-28, as
 * iOS), mine included; a row that stays through a redraw keeps its avatar
 * button, so focus is kept and comes back to it when the profile closes.
 */

import { profileAvatarSrc, applyAvatarImg } from '../../utils/avatar.js';
import { el, openModal } from '../kit/index.js';
import { createStatsScopeMenu } from '../components/StatsScopeMenu.js';
import { createRatingButton, explainRating, hideRatingTip, RATED_GAMES } from '../components/RatingTip.js';
import { createViewTabs } from '../components/ViewTabs.js';
import { createRecordsPanel } from './RecordsPage.js';
import {
  getStatsScope, setStatsScope, onStatsScopeChange, isStatsScope, scopePayload, createScopeRequester, BOT_STATS_EMPTY_NOTE, DEFAULT_STATS_SCOPE,
} from '../../state/statsScope.js';

/**
 * Module state - tracks current sort configuration.
 */
let currentSort = { column: 'winRate', ascending: false };
let currentLeaderboard = null;
let leaderboardModal = null;
/** The open page's scope, its filter menu, and the table body (in-place updates). */
let currentScope = DEFAULT_STATS_SCOPE;
let scopeControl = null;
let tableBody = null;
/** username -> their player cell (avatar button + name) on the open page; a redraw moves it. */
let playerCells = new Map();
/** The open page's socket and the signed-in player. */
let pageSocket = null;
let pageMe = null;
let stopHearingScope = null;
/** The open page's tabs and its two views ({leaderboard, records}: createView), or null. */
let tabs = null;
let views = null;

/** A request whose reply never comes (a dropped connection) stops waiting after this. */
export const STATS_REQUEST_TIMEOUT_MS = 10000;

/**
 * One view's requests: what scope it shows, what it is waiting for.
 * `wait` / `fail` draw that.
 */
function createView({ send, wait, fail }) {
  let loadedScope = null;
  let pendingScope = null;
  let timer = null;
  const settle = () => {
    clearTimeout(timer);
    timer = null;
    pendingScope = null;
  };
  const failed = () => {
    if (pendingScope === null) return;
    settle();
    fail();
  };
  const go = (scope) => {
    pendingScope = scope;
    clearTimeout(timer);
    timer = setTimeout(failed, STATS_REQUEST_TIMEOUT_MS);
    if (send(scope) === false) failed(); // the emit gate refused it (offline)
  };
  const requester = createScopeRequester(go);
  return {
    /** Ask for `scope` (a switch: after the pause; a choice of the view: at once). */
    ask(scope, { debounced = false } = {}) {
      settle();
      requester.cancel();
      pendingScope = scope;
      wait();
      if (debounced) requester.request(scope);
      else go(scope);
    },
    /** The view shows another scope (or nothing yet) and no request for this one is out. */
    needs: (scope) => loadedScope !== scope && pendingScope !== scope,
    loaded(scope) {
      settle();
      loadedScope = scope;
    },
    failed,
    cancel() {
      requester.cancel();
      settle();
    },
  };
}

/**
 * Get the appropriate profile picture source.
 *
 * @param {Object} player - Player data
 * @returns {string} Image source (base64 or URL)
 */
function getProfilePicSrc(player) {
  return profileAvatarSrc(player, 'assets/profile1.png');
}

/**
 * Format a stat value for display.
 *
 * @param {number} value - Raw stat value
 * @param {string} type - Type of stat ('percent', 'decimal', 'ratio')
 * @returns {string} Formatted stat string
 */
function formatStatValue(value, type) {
  if (type === 'integer') {
    return String(value);
  }
  if (type === 'percent') {
    return value.toFixed(1) + '%';
  }
  if (type === 'ratio') {
    return value.toFixed(2);
  }
  return value.toFixed(1);
}

const isRated = (player) => Number.isFinite(player.rating);

/** Rated players by rating, either way round; then the others, the nearest to a rating first. */
function compareRatings(a, b) {
  if (isRated(a) !== isRated(b)) return isRated(a) ? -1 : 1;
  if (!isRated(a)) return (b.ratingGames ?? -1) - (a.ratingGames ?? -1);
  return currentSort.ascending ? a.rating - b.rating : b.rating - a.rating;
}

/**
 * The skill rating's cell: "1464 ±41" once rated, "8 to go" (the
 * games left to a first rating) before that, a dash with none graded (or for the Population row).
 * Each says what it means in a tip (RatingTip.js).
 */
function ratingCell(player) {
  if (player.isPopulation) return '—';
  const text = explainRating(player, pageMe);
  if (isRated(player)) {
    return createRatingButton({
      className: 'lb-rating',
      text,
      children: [
        el('span', { text: String(player.rating) }),
        ...(Number.isFinite(player.ratingError) ? [el('span', { className: 'lb-rating-error', text: ` ±${player.ratingError}` })] : []),
      ],
    });
  }
  if (player.ratingGames > 0) {
    const left = Math.max(1, RATED_GAMES - player.ratingGames);
    return createRatingButton({ className: 'lb-rating--waiting', text, children: [el('span', { text: `${left} to go` })] });
  }
  return '—';
}

/**
 * Sort the leaderboard data based on current sort settings.
 *
 * @param {Array} data - Leaderboard data
 * @returns {Array} Sorted data
 */
function sortLeaderboard(data) {
  const sorted = [...data];
  sorted.sort((a, b) => {
    if (currentSort.column === 'rating') return compareRatings(a, b);
    const aVal = a[currentSort.column];
    const bVal = b[currentSort.column];
    const diff = currentSort.ascending ? aVal - bVal : bVal - aVal;
    return diff;
  });
  return sorted;
}

/**
 * Column configuration for the leaderboard table (widths: .lb-col--<key>
 * in styles/screens.css).
 */
const COLUMNS = [
  { key: 'rank', label: '#', sortable: false },
  { key: 'player', label: 'Player', sortable: false },
  { key: 'gamesPlayed', label: 'Games', sortable: true, type: 'integer', defaultAscending: false },
  { key: 'winRate', label: 'Win %', sortable: true, type: 'percent', defaultAscending: false },
  { key: 'rating', label: 'Rating', sortable: true, type: 'rating', defaultAscending: false },
  { key: 'pointsPerGame', label: 'Pts/Game', sortable: true, type: 'decimal', defaultAscending: false },
  { key: 'bidsPerGame', label: 'Bids/Game', sortable: true, type: 'decimal', defaultAscending: false },
  { key: 'tricksPerBid', label: 'Tricks/Bid', sortable: true, type: 'ratio', defaultAscending: true },
  { key: 'setRate', label: 'Set %', sortable: true, type: 'percent', defaultAscending: true },
  { key: 'drag', label: 'Drag', sortable: true, type: 'decimal', defaultAscending: true },
  { key: 'avgHSI', label: 'HSI', sortable: true, type: 'decimal', defaultAscending: false },
];

/**
 * Create a table header cell. A sortable column's label is a button (a
 * keyboard can sort too); the sorted column carries aria-sort.
 *
 * @param {Object} column - Column configuration
 * @param {Function} onSort - Sort handler
 * @returns {HTMLElement} Header cell element
 */
function createHeaderCell(column, onSort) {
  const th = el('th', {
    className: [`lb-col--${column.key}`, column.key === 'player' ? 'is-left' : '', column.sortable ? '' : 'is-static'].filter(Boolean).join(' '),
    attrs: { scope: 'col' },
  });

  if (column.sortable) {
    const isActive = currentSort.column === column.key;
    if (isActive) th.setAttribute('aria-sort', currentSort.ascending ? 'ascending' : 'descending');
    const btn = el('button', {
      className: 'lb-sort',
      attrs: { type: 'button', title: `Sort by ${column.label}` },
      children: [el('span', { text: column.label })],
    });
    if (isActive) {
      btn.appendChild(el('span', { attrs: { 'aria-hidden': 'true' }, text: currentSort.ascending ? ' ▲' : ' ▼' }));
    }
    btn.addEventListener('click', () => onSort(column.key));
    th.appendChild(btn);
  } else {
    th.textContent = column.label;
  }

  return th;
}

/**
 * Create a table data cell.
 *
 * @param {string|number|Node} value - Cell value (a string goes in as text)
 * @param {string} align - Text alignment
 * @returns {HTMLElement} Data cell element
 */
function createDataCell(value, align = 'center') {
  const td = el('td', { className: align === 'left' ? 'is-left' : '' });
  if (typeof value === 'string' || typeof value === 'number') {
    td.textContent = String(value);
  } else {
    td.appendChild(value);
  }
  return td;
}

/**
 * A player's cell: the avatar (a button: their profile opens over this page,
 * through the Players page's request) and the username. The same player's
 * cell is reused by every redraw of the open page.
 *
 * @param {Object} player - Player data
 * @returns {HTMLElement} Player cell content
 */
function playerCell(player) {
  const { username } = player;
  let cell = playerCells.get(username);
  if (!cell) {
    const button = el('button', {
      className: 'lb-avatar',
      attrs: { type: 'button', 'aria-label': pageMe && username === pageMe ? 'Your profile' : `${username}'s profile` },
      children: [el('img', { attrs: { alt: '' } })],
    });
    button.addEventListener('click', () => {
      button.focus(); // Safari does not focus a clicked button: the profile gives focus back here
      pageSocket?.emit('getPlayerProfile', scopePayload({ username }));
    });
    cell = el('div', { className: 'lb-player', children: [button, el('span', { text: username })] });
    playerCells.set(username, cell);
  }
  applyAvatarImg(cell.querySelector('img'), getProfilePicSrc(player), { lazy: true });
  return cell;
}

/**
 * Render the table body with sorted data. Focus on an avatar stays on it; a
 * player no longer listed leaves it to the filter button.
 *
 * @param {HTMLElement} tbody - Table body element
 * @param {Array} data - Leaderboard data
 */
function renderTableBody(tbody, data) {
  const focused = tbody.contains(document.activeElement) ? document.activeElement : null;
  const sortedData = sortLeaderboard(data);
  const rows = [];

  let rank = 0;
  sortedData.forEach((player) => {
    const isPopulation = player.isPopulation;
    if (!isPopulation) rank++;

    const tr = el('tr', { className: `lb-row${isPopulation ? ' lb-row--population' : ''}` });

    // Rank
    tr.appendChild(createDataCell(isPopulation ? '—' : rank));

    // Player (avatar + username, or "Population" label)
    tr.appendChild(createDataCell(isPopulation ? el('span', { text: 'Population' }) : playerCell(player), 'left'));

    // Stats columns
    tr.appendChild(createDataCell(formatStatValue(player.gamesPlayed, 'integer')));
    tr.appendChild(createDataCell(formatStatValue(player.winRate, 'percent')));
    tr.appendChild(createDataCell(ratingCell(player)));
    tr.appendChild(createDataCell(formatStatValue(player.pointsPerGame, 'decimal')));
    tr.appendChild(createDataCell(formatStatValue(player.bidsPerGame, 'decimal')));
    tr.appendChild(createDataCell(formatStatValue(player.tricksPerBid, 'ratio')));
    tr.appendChild(createDataCell(formatStatValue(player.setRate, 'percent')));
    tr.appendChild(createDataCell(formatStatValue(player.drag, 'decimal')));
    tr.appendChild(createDataCell(formatStatValue(player.avgHSI, 'decimal')));

    rows.push(tr);
  });

  // If no players, show message
  if (sortedData.length === 0) {
    const text = currentScope === 'bots' ? BOT_STATS_EMPTY_NOTE : 'No players have completed games yet.';
    const td = el('td', { className: 'lb-empty', attrs: { colspan: COLUMNS.length }, text });
    rows.push(el('tr', { children: [td] }));
  }

  hideRatingTip(); // its cell is going
  tbody.replaceChildren(...rows);
  if (!focused) return;
  if (focused.isConnected) focused.focus({ preventScroll: true });
  else scopeControl?.button.focus();
}

/** Under the table: the server ranks a player from 5 games in the chosen scope (profileHandlers LEADERBOARD_MIN_GAMES). */
export const LEADERBOARD_MIN_NOTE = 'Players appear in the standings after 5 games.';
export const RATING_NOTE = `Rating compares your bids and plays with Mary's, our strongest bot (1500). A first rating takes ${RATED_GAMES} games.`;

/**
 * Show the leaderboard page (a kit Modal: Escape and the close button
 * close it, focus comes back to the Leaderboard button), on its Leaderboard
 * view.
 *
 * @param {Array} leaderboard - Leaderboard data
 * @param {Object} socket - Socket instance
 * @param {string} [scope] - the stats scope these rows are for (default: the device's choice)
 * @param {Object} [options]
 * @param {string} [options.me] - the signed-in player (names my own avatar "Your profile")
 */
export function showLeaderboardPage(leaderboard, socket, scope = getStatsScope(), { me = null } = {}) {
  console.log('Showing leaderboard page...', leaderboard.length, 'players');

  // Remove any existing leaderboard page
  removeLeaderboardPage();

  currentLeaderboard = leaderboard;
  pageSocket = socket;
  pageMe = me;
  currentScope = isStatsScope(scope) ? scope : DEFAULT_STATS_SCOPE;
  currentSort = { column: 'winRate', ascending: false };

  // Table container with vertical scroll only (dimmed and aria-busy while
  // a scope switch waits for its reply)
  const tableContainer = el('div', { className: 'lb-scroll scope-region', attrs: { id: 'leaderboardRegion' } });
  const records = createRecordsPanel({ onRetry: () => views?.records.ask(currentScope) });
  views = {
    leaderboard: createView({
      send: (next) => socket?.emit('getLeaderboard', { scope: next }),
      wait: () => tableContainer.setAttribute('aria-busy', 'true'),
      fail: () => tableContainer.removeAttribute('aria-busy'),
    }),
    records: createView({
      send: (next) => socket?.emit('getRecords', { scope: next }),
      wait: records.wait,
      fail: records.fail,
    }),
  };
  views.leaderboard.loaded(currentScope);
  views.leaderboard.show = (rows) => {
    renderTableBody(tableBody, rows);
    tableContainer.removeAttribute('aria-busy');
  };
  views.records.show = records.show;

  scopeControl = createStatsScopeMenu({
    value: currentScope,
    onChange: (next) => {
      setStatsScope(next);
    },
  });
  // chosen here, or on a profile open over this page: the view on screen
  // now; the other one when it is next chosen
  stopHearingScope = onStatsScopeChange((next) => {
    if (next === currentScope) return;
    currentScope = next;
    scopeControl.setValue(next);
    views[tabs.getValue()].ask(next, { debounced: true });
  });
  const table = el('table', { className: 'lb-table' });

  const thead = el('thead');
  const headerTr = el('tr');
  const tbody = el('tbody');
  tableBody = tbody;

  // Sort handler
  const handleSort = (columnKey) => {
    if (currentSort.column === columnKey) {
      currentSort.ascending = !currentSort.ascending;
    } else {
      currentSort.column = columnKey;
      // Use column's preferred default sort direction
      const column = COLUMNS.find((c) => c.key === columnKey);
      currentSort.ascending = column?.defaultAscending ?? false;
    }

    // Re-render header to update sort indicators (focus stays on the column)
    headerTr.replaceChildren(...COLUMNS.map((col) => createHeaderCell(col, handleSort)));
    headerTr.querySelector(`.lb-col--${columnKey} .lb-sort`)?.focus();

    // Re-render table body with new sort
    renderTableBody(tbody, currentLeaderboard);
  };

  // Build header
  COLUMNS.forEach((col) => headerTr.appendChild(createHeaderCell(col, handleSort)));
  thead.appendChild(headerTr);
  table.appendChild(thead);

  // Build body
  renderTableBody(tbody, leaderboard);
  table.appendChild(tbody);

  tableContainer.appendChild(table);

  const leaderboardPanel = el('div', {
    className: 'view-panel view-panel--leaderboard',
    attrs: { id: 'leaderboardPanel' },
    children: [
      tableContainer,
      el('div', {
        className: 'lb-notes',
        children: [
          el('p', { className: 'scope-note lb-min-note', text: LEADERBOARD_MIN_NOTE }),
          el('p', { className: 'scope-note lb-rating-note', text: RATING_NOTE }),
        ],
      }),
    ],
  });
  tabs = createViewTabs({
    label: 'Statistics view',
    tabs: [
      { key: 'leaderboard', label: 'Leaderboard', panel: leaderboardPanel },
      { key: 'records', label: 'Records', panel: records.element },
    ],
    onChoose: (key) => {
      scopeControl.menu.setAttribute('aria-controls', key === 'records' ? 'recordsRegion' : 'leaderboardRegion');
      // the first choice, a scope switched on the other view, or a request
      // that failed: ask
      if (views[key].needs(currentScope)) views[key].ask(currentScope);
    },
  });
  scopeControl.menu.setAttribute('aria-controls', 'leaderboardRegion');

  leaderboardModal = openModal({
    header: [tabs.element, scopeControl.element],
    label: 'Stats',
    closable: true,
    closeLabel: 'Close stats',
    // Escape with the filter menu open closes the menu only (it takes the key first)
    dismissible: () => !scopeControl?.isOpen(),
    id: 'leaderboardPageOverlay',
    dialogId: 'leaderboardPageModal',
    className: 'page-modal page-modal--wide stats-modal',
    body: [leaderboardPanel, records.element],
    onClose: () => {
      hideRatingTip();
      leaderboardModal = null;
      currentLeaderboard = null;
      forgetScopeUi();
    },
  });
}

function forgetScopeUi() {
  views?.leaderboard.cancel();
  views?.records.cancel();
  views = null;
  tabs = null;
  scopeControl?.close();
  scopeControl = null;
  tableBody = null;
  playerCells = new Map();
  pageSocket = null;
  pageMe = null;
  stopHearingScope?.();
  stopHearingScope = null;
}

/** A reply's scope becomes the page's (a reply without one is for the current one). */
function adoptScope(scope) {
  if (!isStatsScope(scope)) return;
  currentScope = scope;
  scopeControl?.setValue(scope);
}

/**
 * New rows for the open page (a scope switch's reply): the body is
 * re-rendered in place with the current sort; the modal, the control and
 * focus stay as they are.
 *
 * @param {Array} leaderboard
 * @param {string} [scope]
 * @returns {boolean} false when no leaderboard page is open
 */
export function updateLeaderboardPage(leaderboard, scope) {
  if (!leaderboardModal || !views) return false;
  currentLeaderboard = leaderboard;
  adoptScope(scope);
  views.leaderboard.loaded(currentScope);
  views.leaderboard.show(leaderboard);
  return true;
}

/** A failed request: the open page stops waiting (the error is a toast). */
export function leaderboardRequestFailed() {
  views?.leaderboard.failed();
}

/**
 * A recordsResponse for the open page's Records view (its first request, a
 * retry or a scope switch), swapped in below the control; the modal and
 * focus stay. Late, with the page closed, it draws nothing.
 *
 * @returns {boolean} false when no page is open
 */
export function updateRecordsPage(records, totalGames, scope, periodGames = undefined) {
  if (!leaderboardModal || !views) return false;
  adoptScope(scope);
  views.records.loaded(currentScope);
  views.records.show(records, totalGames, currentScope, periodGames);
  return true;
}

/** A failed records request: the view stops waiting (the error is a toast), a first one offers Try again. */
export function recordsRequestFailed() {
  views?.records.failed();
}

/**
 * Remove the leaderboard page.
 */
export function removeLeaderboardPage() {
  leaderboardModal?.close('api');
  leaderboardModal = null;
  document.getElementById('leaderboardPageOverlay')?.remove();
  currentLeaderboard = null;
  forgetScopeUi();
}

/**
 * Check if leaderboard page is currently visible.
 *
 * @returns {boolean} True if leaderboard page is visible
 */
export function isLeaderboardPageVisible() {
  return document.getElementById('leaderboardPageOverlay') !== null;
}
