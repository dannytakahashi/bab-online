/**
 * The Records view of the Leaderboard page (LeaderboardPage.js, its second
 * tab since 2026-11-28; a page of its own before).
 *
 * Game records (highest score, lowest score, biggest win, most / least bags)
 * across three time periods: All Time, This Year, This Month. Classes from
 * styles/screens.css (item 18b): success / danger / warning by meaning;
 * player names as text. The page's stats scope control (Human games | Bot
 * games | All games, state/statsScope.js) re-asks the server and swaps this
 * body in place when the reply comes (main.js updateRecordsPage). In the
 * bot / all scopes a record's players include bot personas ('🤖 Mary'),
 * plain strings like the rest.
 *
 * Game counts (owner 2026-11-14: the one "N games played" line was the
 * all-time count whatever column you read): each box says how many games
 * its period holds, from the reply's periodGames. The overall line is shown
 * only without periodGames (a reply from before it), where it is the
 * all-time count it always was; with them it would only repeat All Time's.
 *
 * Superlatives (owner-approved 2026-11-20): each box ends with the
 * period's player titles from the reply (records.<period>.superlatives:
 * [{id, title, names, detail}]), drawn GENERICALLY (title, the names
 * joined with ", ", detail) whatever the id, so a new title needs no web
 * release. Nothing is drawn for an absent or empty list; an entry without
 * a title or a name is skipped.
 */

import { el, createButton } from '../kit/index.js';
import { BOT_STATS_EMPTY_NOTE } from '../../state/statsScope.js';

/**
 * Create a single record entry element.
 *
 * @param {string} label - Record label
 * @param {string} tone - Label tone: 'success' | 'danger' | 'warning' | 'neutral'
 * @param {Object|null} data - Record data
 * @param {string} type - 'score', 'bags' or 'win'
 * @returns {HTMLElement} Record entry element
 */
function createRecordEntry(label, tone, data, type) {
  const entry = el('div', { className: 'record' });
  entry.appendChild(el('div', { className: `record__label tone-${tone}`, text: label }));

  if (!data) {
    entry.appendChild(el('div', { className: 'record__none', text: 'No games yet' }));
    return entry;
  }

  if (type === 'score') {
    entry.appendChild(el('div', { className: 'record__value', text: `${data.score} pts` }));
    entry.appendChild(el('div', { className: 'record__sub', text: data.players.join(' & ') }));
  } else if (type === 'bags') {
    entry.appendChild(el('div', { className: 'record__value', text: `${data.bags} ${data.bags === 1 ? 'bag' : 'bags'}` }));
    entry.appendChild(el('div', { className: 'record__sub', text: data.players.join(' & ') }));
  } else if (type === 'win') {
    entry.appendChild(el('div', { className: 'record__value', text: `${data.margin} pt margin` }));
    entry.appendChild(el('div', { className: 'record__sub', text: `${data.winnerScore} - ${data.loserScore}` }));
    entry.appendChild(el('div', { className: 'record__sub is-winner', text: `W: ${data.winnerPlayers.join(' & ')}` }));
    entry.appendChild(el('div', { className: 'record__sub is-loser', text: `L: ${data.loserPlayers.join(' & ')}` }));
  }

  return entry;
}

/**
 * The entries of a superlatives list the page can draw: a non-empty title
 * and at least one name (strings); detail optional.
 */
export function drawableSuperlatives(list) {
  if (!Array.isArray(list)) return [];
  const out = [];
  for (const s of list) {
    if (!s || typeof s !== 'object' || typeof s.title !== 'string' || !s.title) continue;
    const names = Array.isArray(s.names) ? s.names.filter((n) => typeof n === 'string' && n.length > 0) : [];
    if (names.length === 0) continue;
    out.push({ id: typeof s.id === 'string' ? s.id : '', title: s.title, names, detail: typeof s.detail === 'string' ? s.detail : '' });
  }
  return out;
}

/** The period's "Superlatives" section, or null when it has none to draw. */
function createSuperlatives(list) {
  const entries = drawableSuperlatives(list);
  if (entries.length === 0) return null;
  const items = entries.map((s) => el('li', {
    className: 'superlative',
    dataset: s.id ? { id: s.id } : {},
    children: [
      el('div', { className: 'record__label', text: s.title }),
      el('div', { className: 'superlative__names', text: s.names.join(', ') }),
      s.detail ? el('div', { className: 'record__sub', text: s.detail }) : null,
    ],
  }));
  return el('div', {
    className: 'records-superlatives',
    children: [
      el('h4', { className: 'records-superlatives__title', text: 'Superlatives' }),
      el('ul', { className: 'records-superlatives__list', children: items }),
    ],
  });
}

/** A game count as the page writes it: the bold number, then "game(s) played". */
function gamesPlayed(count) {
  return [el('strong', { text: count.toLocaleString() }), document.createTextNode(count === 1 ? ' game played' : ' games played')];
}

/** A count the page can show: a non-negative integer, else null (not known). */
function countOrNull(n) {
  return Number.isInteger(n) && n >= 0 ? n : null;
}

/**
 * Create a time period box.
 *
 * @param {string} title - Box title
 * @param {Object|null} periodData - Record data for this period
 * @param {number|null} games - the period's game count (periodGames), null when not known
 * @returns {HTMLElement} Period box element
 */
function createPeriodBox(title, periodData, games = null) {
  const box = el('section', { className: 'screen-section records-box' });
  const head = el('div', { className: 'records-box__head' });
  head.appendChild(el('h3', { className: 'records-box__title', text: title }));
  if (games != null) head.appendChild(el('p', { className: 'records-box__count', children: gamesPlayed(games) }));
  box.appendChild(head);

  if (!periodData) {
    box.appendChild(el('div', { className: 'muted-note', text: 'No games yet' }));
    return box;
  }

  box.appendChild(createRecordEntry('Highest Score', 'success', periodData.highestScore, 'score'));
  box.appendChild(createRecordEntry('Lowest Score', 'danger', periodData.lowestScore, 'score'));
  box.appendChild(createRecordEntry('Biggest Win', 'warning', periodData.biggestWin, 'win'));
  box.appendChild(createRecordEntry('Most Bags', 'neutral', periodData.mostBags, 'bags'));
  box.appendChild(createRecordEntry('Least Bags', 'neutral', periodData.leastBags, 'bags'));
  const superlatives = createSuperlatives(periodData.superlatives);
  if (superlatives) box.appendChild(superlatives);

  return box;
}

/**
 * Each period's game count from the reply's periodGames (null when the
 * reply has none or a count is not a non-negative integer).
 */
export function periodCounts(periodGames) {
  const p = periodGames && typeof periodGames === 'object' ? periodGames : {};
  return {
    allTime: countOrNull(p.allTime),
    thisYear: countOrNull(p.thisYear),
    thisMonth: countOrNull(p.thisMonth),
  };
}

/**
 * The bot-games note when there are none yet, the overall line (only for a
 * reply without periodGames) and the three boxes, each with its count.
 */
function renderRecordsBody(records, totalGames, scope, periodGames) {
  const body = [];
  const counts = periodCounts(periodGames);
  const hasCounts = counts.allTime != null || counts.thisYear != null || counts.thisMonth != null;
  // the scope's all-time count: periodGames.allTime, else totalGames (the same number)
  const allTime = counts.allTime ?? countOrNull(totalGames);

  if (scope === 'bots' && !allTime) {
    body.push(el('p', { className: 'scope-note', text: BOT_STATS_EMPTY_NOTE }));
  }

  // A reply without periodGames: the one all-time total, as before
  if (!hasCounts && allTime != null) {
    body.push(el('div', { className: 'records-total', children: gamesPlayed(allTime) }));
  }

  // Three boxes row
  const periods = records || {};
  body.push(el('div', {
    className: 'records-grid',
    children: [
      createPeriodBox('All Time', periods.allTime, hasCounts ? allTime : null),
      createPeriodBox('This Year', periods.thisYear, counts.thisYear),
      createPeriodBox('This Month', periods.thisMonth, counts.thisMonth),
    ],
  }));
  return body;
}

/** The view's texts before there is anything to show. */
export const RECORDS_LOADING = 'Loading…';
export const RECORDS_FAILED = 'Could not load the records.';

/**
 * The Records panel: empty ("Loading…") until its first reply; a first
 * request that failed says so with Try again. Later ones (a scope switch)
 * dim the region and swap it in place.
 *
 * @param {Object} o
 * @param {Function} o.onRetry - ask again
 * @returns {{element: HTMLElement, region: HTMLElement, show: Function, wait: Function, fail: Function}}
 */
export function createRecordsPanel({ onRetry }) {
  const region = el('div', { className: 'scope-region', attrs: { id: 'recordsRegion' } });
  const element = el('div', { className: 'view-panel view-panel--records', attrs: { id: 'recordsPanel' }, children: [region] });
  let loaded = false;
  return {
    element,
    region,
    /** A reply: its records, counts and superlatives. */
    show(records, totalGames, scope, periodGames) {
      loaded = true;
      region.replaceChildren(...renderRecordsBody(records, totalGames, scope, periodGames));
      region.removeAttribute('aria-busy');
    },
    /** A request is out. */
    wait() {
      region.setAttribute('aria-busy', 'true');
      if (loaded) return;
      const hadFocus = region.contains(document.activeElement);
      const note = el('p', { className: 'muted-note', attrs: { role: 'status', tabindex: '-1' }, text: RECORDS_LOADING });
      region.replaceChildren(note);
      if (hadFocus) note.focus(); // Try again was pressed: the page keeps the focus
    },
    /** It failed (the error itself is a toast). */
    fail() {
      region.removeAttribute('aria-busy');
      if (loaded) return;
      const hadFocus = region.contains(document.activeElement);
      const again = createButton({ label: 'Try again', variant: 'secondary', attrs: { id: 'recordsRetryButton' }, onClick: () => onRetry() });
      region.replaceChildren(el('div', {
        className: 'records-failed',
        children: [el('p', { className: 'muted-note', attrs: { role: 'alert' }, text: RECORDS_FAILED }), again],
      }));
      if (hadFocus) again.focus();
    },
  };
}
