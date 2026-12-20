/**
 * Game history (owner 2026-11-28): the player's own finished games, read
 * back down to the card. A kit modal opened from the own profile's "Game
 * History" button and the main room's "Game History" nav button, with
 * three views swapped in place (the models are state/gameHistory.js; the page computes no score):
 *
 *   list   the games, newest first, 20 at a time ("Show more")
 *          c2s getGameHistory {before?} -> gameHistoryResponse
 *   game   one game's scorecard (ui/components/Scorecard.js, the results
 *          screen's), each row opening its hand, then the coach: the
 *          player's own costliest moves beside the Mary bot's
 *          c2s getGameDetail {gameId} -> gameDetailResponse
 *   hand   one hand: the four dealt hands, the coach's moves in it, then a
 *          row per trick with a column per seat (who led, who won, a card a
 *          bot played)
 *
 * Only games the server kept plays for are listed: four people at the
 * start (never a game with a bot seat from the lobby), played since the
 * feature shipped; the empty list says so. Only a player of a game can
 * read it (the server answers anyone else "Game not found").
 *
 * A plain page, never the felt table (owner). Teams are always named by
 * their players. Cards are the four-colour deck's inks on dark (kit.css
 * --suit-*, as the table's faces): spades light, hearts red, diamonds blue,
 * clubs green, the jokers light. Colours by meaning, as the
 * scorecard: red for a fault or a set, green outline for a bore, gold for
 * the trick's winner. Names are text, never markup. Each row carries one
 * spoken sentence; the drawn cells are hidden from screen readers.
 */

import { el, createButton, openModal } from '../kit/index.js';
import { byMark, renderScorecard } from '../components/Scorecard.js';
import { listRow, sheetModel, handModel, coachModel, validGame, validDetail, scoreText } from '../../state/gameHistory.js';
import { validNotes } from '../../state/gameNotes.js';
import { createGameNotes } from '../components/GameNotes.js';

export const HISTORY_EMPTY_NOTE = 'No games here yet. Games you finish with four players are kept from now on.';
export const COACH_INTRO = "Your costliest choices, and what the Mary bot would do. The percentage is how much each one lowered your team's chance to win.";
export const COACH_EMPTY = 'None of your choices cost much in this game.';
export const COACH_PRIVATE = 'Only you can see this.';
const LOAD_ERROR = 'Could not load your games. Try again.';
const DETAIL_ERROR = 'Could not load that game. Try again.';

/** The open page, or null. */
let page = null;

const hidden = { 'aria-hidden': 'true' };
const span = (className, text, attrs = {}) => el('span', { className, text, attrs });

/** "312 – 248": my pair's score, then the other pair's, each in its team colour (by seat, as the scorecard). */
function scorePair({ mine, theirs, letters }) {
  return [span(`history-score is-team-${letters[0]}`, scoreText(mine)), span('history-score__sep', ' – '), span(`history-score is-team-${letters[1]}`, scoreText(theirs))];
}

function note(text, className = 'history-note') {
  return el('p', { className, attrs: { role: 'status' }, text });
}

/** A card: its index and suit mark. */
function cardNode(face, extra = '') {
  return el('span', {
    className: `history-card${face.suit ? ` is-${face.suit}` : ''}${extra}`,
    attrs: hidden,
    children: [span('history-card__rank', face.rank), face.symbol ? span('history-card__suit', face.symbol) : null],
  });
}

/** A bid: bore and fault as the scorecard colours them, plus who really made it. */
function bidNode(c) {
  const classes = ['history-bid'];
  if (c.boreSet) classes.push('is-bore', 'is-fault');
  else if (c.bore) classes.push('is-bore');
  else if (c.fault) classes.push('is-fault');
  return el('span', { className: classes.join(' '), attrs: hidden, children: [span('history-bid__value', c.bid ?? '–'), byMark(c.by)] });
}

/** "You led J♥.": one side of a coach row, in one piece where the row has room. */
function coachSentence(words, move) {
  let node;
  if (move.face) node = cardNode(move.face);
  else node = move.bore ? bidNode(move) : span('history-coach__bid', move.bid);
  return el('span', { className: 'history-coach__sentence', children: [span('', `${words} `), node, span('', '.')] });
}

/**
 * The coach's section: a row per move. With `onOpenHand` (the game page)
 * each row is a button that opens its hand.
 */
function coachSection(rows, { intro = '', footer = '', onOpenHand = null } = {}) {
  const section = el('section', { className: 'history-coach', children: [el('h3', { className: 'history-coach__title', text: 'Coach' })] });
  if (intro) section.appendChild(el('p', { className: 'history-coach__text', text: intro }));
  const ul = el('ul', { className: 'history-coach__list' });
  rows.forEach((r, i) => {
    const drawn = [
      span('history-coach__where', r.where, hidden),
      el('span', {
        className: 'history-coach__moves',
        attrs: hidden,
        children: [coachSentence(`You ${r.verbs[0]}`, r.own), coachSentence(`The Mary bot ${r.verbs[1]}`, r.mary)],
      }),
      span('history-coach__cost', r.cost, hidden),
    ];
    let row;
    if (onOpenHand) {
      row = el('button', { className: 'history-coach__row', attrs: { type: 'button', 'aria-label': `${r.spoken} Open hand` }, children: drawn });
      row.addEventListener('click', () => onOpenHand(r, i));
    } else {
      row = el('div', { className: 'history-coach__row', children: [span('visually-hidden', r.spoken), ...drawn] });
    }
    ul.appendChild(el('li', { children: [row] }));
  });
  if (rows.length) section.appendChild(ul);
  if (footer) section.appendChild(el('p', { className: 'history-coach__private', text: footer }));
  return section;
}

// ------------------------------------------------------------------ list

function listView() {
  const wrap = el('div', { className: 'history-view history-view--list' });
  if (page.listError && page.games.length === 0) {
    wrap.append(note(LOAD_ERROR, 'history-note is-error'), createButton({ label: 'Try again', onClick: () => requestList() }));
    return wrap;
  }
  if (!page.loaded) {
    wrap.appendChild(note('Loading…'));
    return wrap;
  }
  if (page.games.length === 0) {
    wrap.appendChild(note(HISTORY_EMPTY_NOTE));
    return wrap;
  }
  const ul = el('ul', { className: 'history-list', attrs: { 'aria-label': 'Your games' } });
  for (const g of page.games) {
    const r = listRow(g);
    const btn = el('button', {
      className: 'history-game',
      attrs: { type: 'button', 'aria-label': `${r.spoken}. Open game` },
      dataset: { gameId: r.gameId },
      children: [
        span('history-game__date', r.date, hidden),
        span(`history-game__result is-${r.result}`, r.resultLabel, hidden),
        el('span', { className: 'history-game__score', attrs: hidden, children: scorePair(r) }),
        el('span', {
          className: 'history-game__who',
          attrs: hidden,
          children: [span('history-game__with', `with ${r.partner}`), span('history-game__vs', `vs ${r.opponents[0]} & ${r.opponents[1]}`)],
        }),
      ],
    });
    btn.addEventListener('click', () => openGame(r.gameId));
    ul.appendChild(el('li', { children: [btn] }));
  }
  wrap.appendChild(ul);
  if (page.listError) wrap.appendChild(note(LOAD_ERROR, 'history-note is-error'));
  if (page.more || page.listError) {
    const more = createButton({ label: page.loadingMore ? 'Loading…' : 'Show more', className: 'history-more', onClick: () => requestList({ more: true }) });
    more.id = 'gameHistoryMore';
    if (page.loadingMore) more.setAttribute('aria-disabled', 'true');
    wrap.appendChild(more);
  }
  return wrap;
}

function requestList({ more = false } = {}) {
  if (!page || page.loadingMore) return;
  const last = page.games[page.games.length - 1];
  const payload = more && last ? { before: last.completedAt } : {};
  page.listError = false;
  if (more && last) page.loadingMore = true;
  else page.loaded = false;
  page.socket?.emit('getGameHistory', payload);
  if (page.view !== 'list') return;
  // the redraw replaces Show more (or Try again): keep the focus on it while
  // it loads, or on the dialog, never on the page behind
  const hadFocus = page.body.contains(document.activeElement);
  const onMore = document.activeElement?.id === 'gameHistoryMore';
  draw();
  if (onMore) page.body.querySelector('#gameHistoryMore')?.focus();
  else if (hadFocus) page.modal.dialog.focus();
}

// ------------------------------------------------------------------ game

function backButton(label, onClick) {
  return createButton({ label: `‹ ${label}`, variant: 'ghost', size: 'sm', className: 'history-back', onClick });
}

function gameView() {
  const wrap = el('div', { className: 'history-view history-view--game' });
  const bar = el('div', { className: 'history-bar', children: [backButton('All games', () => showList())] });
  wrap.appendChild(bar);
  const game = page.details.get(page.gameId);
  if (!game) {
    if (page.detailError) {
      wrap.append(note(page.detailError, 'history-note is-error'), createButton({ label: 'Try again', onClick: () => openGame(page.gameId) }));
    } else {
      wrap.appendChild(note('Loading…'));
    }
    return wrap;
  }
  const head = listRow(game);
  bar.appendChild(el('div', {
    className: 'history-title',
    children: [
      el('h3', { className: 'history-title__main', children: [span('', `${head.resultLabel} `), ...scorePair(head)] }),
      span('history-title__sub', [head.date, `with ${head.partner}`, `vs ${head.opponents[0]} & ${head.opponents[1]}`].filter(Boolean).join(' · ')),
    ],
  }));

  wrap.appendChild(renderScorecard(sheetModel(game), { onOpenHand: (r) => showHand(r.index) }));
  wrap.appendChild(el('p', { className: 'history-legend', text: 'Select a hand to see every trick.' }));
  const coach = coachModel(game);
  if (coach) {
    wrap.appendChild(coachSection(coach, {
      intro: coach.length ? COACH_INTRO : COACH_EMPTY,
      footer: COACH_PRIVATE,
      onOpenHand: (r, i) => showHand(r.index, 'back', i),
    }));
  }
  // the players' notes from the results screen, when the game has any
  if (validNotes(game.notes).length > 0) wrap.appendChild(createGameNotes({ names: game.names, notes: game.notes }).element);
  return wrap;
}

function openGame(gameId) {
  if (!page) return;
  page.view = 'game';
  page.gameId = gameId;
  page.detailError = '';
  if (!page.details.has(gameId)) page.socket?.emit('getGameDetail', { gameId });
  draw({ focus: 'back' });
}

function showList() {
  if (!page) return;
  const from = page.gameId;
  page.view = 'list';
  draw();
  const row = from && [...page.body.querySelectorAll('.history-game')].find((b) => b.dataset.gameId === from);
  (row || page.modal.dialog).focus();
}

// ------------------------------------------------------------------ hand

function handView() {
  const wrap = el('div', { className: 'history-view history-view--hand' });
  const game = page.details.get(page.gameId);
  const m = game ? handModel(game, page.handIndex) : null;
  const bar = el('div', { className: 'history-bar', children: [backButton('Scorecard', () => showSheet())] });
  wrap.appendChild(bar);
  if (!m) {
    wrap.appendChild(note(DETAIL_ERROR, 'history-note is-error'));
    return wrap;
  }
  const title = el('div', {
    className: 'history-title',
    children: [
      el('h3', { className: 'history-title__main', text: `Hand of ${m.size}` }),
      el('span', {
        className: 'history-title__sub',
        children: [
          span('', 'Trump '), cardNode(m.trumpCard), span('visually-hidden', m.trumpCard.spoken),
          span('', ` · Dealer ${m.dealerName} · Hand ${m.index + 1} of ${m.count}`),
        ],
      }),
    ],
  });
  const prev = createButton({ label: '‹ Previous hand', variant: 'ghost', size: 'sm', onClick: () => showHand(m.index - 1, 'prev') });
  const next = createButton({ label: 'Next hand ›', variant: 'ghost', size: 'sm', onClick: () => showHand(m.index + 1, 'next') });
  prev.dataset.nav = 'prev';
  next.dataset.nav = 'next';
  prev.disabled = m.index === 0;
  next.disabled = m.index >= m.count - 1;
  bar.append(title, el('div', { className: 'history-nav', children: [prev, next] }));

  // the four hands as dealt
  const dealt = el('div', { className: 'history-dealt', attrs: { role: 'list', 'aria-label': 'Hands as dealt' } });
  for (const p of m.players) {
    dealt.appendChild(el('div', {
      className: 'history-dealt__row',
      attrs: { role: 'listitem' },
      children: [
        span('visually-hidden', p.spoken),
        span('history-dealt__name', p.name, { ...hidden, title: p.name }),
        el('span', {
          className: 'history-dealt__bid',
          attrs: hidden,
          children: [bidNode(p), span('history-dealt__took', `took ${p.took}`)],
        }),
        el('span', { className: 'history-dealt__cards', attrs: hidden, children: p.dealt.map((f) => cardNode(f)) }),
      ],
    }));
  }
  wrap.appendChild(dealt);
  for (const f of m.faults) wrap.appendChild(el('p', { className: 'history-fault', text: f }));
  if (m.coach.length) wrap.appendChild(coachSection(m.coach));

  // a row per trick, a column per seat
  const table = el('table', { className: 'history-tricks', attrs: { role: 'presentation' } });
  table.appendChild(el('thead', {
    attrs: hidden,
    children: [el('tr', {
      children: [el('th', { text: '#' }), ...m.players.map((p) => el('th', { className: 'history-tricks__name', attrs: { title: p.name }, text: p.name })), el('th')],
    })],
  }));
  const tbody = el('tbody');
  for (const t of m.tricks) {
    const tr = el('tr', { className: 'history-tricks__row' });
    tr.appendChild(el('td', { className: 'history-tricks__no', children: [span('visually-hidden', t.spoken), span('', String(t.no), hidden)] }));
    for (const c of t.cells) {
      const cell = el('td', { className: `history-tricks__cell${c.won ? ' is-won' : ''}${c.led ? ' is-led' : ''}`, attrs: hidden });
      if (c.led) cell.appendChild(span('history-tricks__led', '▸', { title: 'Led' }));
      cell.appendChild(cardNode(c.face));
      if (c.auto) cell.appendChild(span('history-mark', 'bot', { title: 'A bot played this card' }));
      tr.appendChild(cell);
    }
    tr.appendChild(el('td', { className: 'history-tricks__note', attrs: hidden, text: t.note }));
    tbody.appendChild(tr);
  }
  table.appendChild(tbody);
  wrap.appendChild(el('div', { className: 'history-scroll', children: [table] }));
  wrap.appendChild(el('p', {
    className: 'history-legend',
    children: [
      span('history-tricks__led', '▸'), span('', ' led the trick · '),
      span('history-legend__won', 'gold'), span('', ' won it · '),
      span('history-mark', 'bot'), span('', ' a bot played or bid for the player · '),
      span('history-mark', 'time'), span('', ' the bid clock ran out'),
    ],
  }));
  return wrap;
}

/** @param {number|null} [coachRow] - the coach row that opened it, where Back returns to */
function showHand(index, focus = 'back', coachRow = null) {
  if (!page) return;
  page.view = 'hand';
  page.handIndex = index;
  page.coachRow = coachRow;
  draw({ focus });
}

function showSheet() {
  if (!page) return;
  const from = page.handIndex;
  page.view = 'game';
  draw();
  const rows = page.body.querySelectorAll('.scorecard__open');
  const coachRow = page.coachRow === null ? null : page.body.querySelectorAll('.history-coach__row')[page.coachRow];
  (coachRow || rows[from] || page.modal.dialog).focus();
}

// ------------------------------------------------------------------ page

function draw({ focus = null } = {}) {
  if (!page) return;
  const view = page.view === 'hand' ? handView() : (page.view === 'game' ? gameView() : listView());
  page.body.replaceChildren(view);
  if (!focus) return;
  let target = null;
  if (focus === 'prev' || focus === 'next') {
    const btn = view.querySelector(`[data-nav="${focus}"]`);
    target = btn && !btn.disabled ? btn : view.querySelector('[data-nav]:not([disabled])');
  }
  (target || view.querySelector('.history-back') || page.modal.dialog).focus();
}

/**
 * Open the page and ask for the first games.
 * @param {Object} socket - the page socket (emit goes through the session gate)
 */
export function showGameHistoryPage(socket) {
  closeGameHistoryPage();
  const body = el('div', { className: 'history-body' });
  const state = {
    socket, body, view: 'list', games: [], more: false, loaded: false, loadingMore: false, listError: false,
    details: new Map(), gameId: null, handIndex: 0, coachRow: null, detailError: '', modal: null,
  };
  page = state;
  state.modal = openModal({
    id: 'gameHistoryPage',
    title: 'Game History',
    body,
    closable: true,
    dismissible: true,
    initialFocus: 'dialog',
    className: 'page-modal page-modal--wide history-modal',
    onClose: () => {
      if (page === state) page = null;
    },
  });
  draw();
  socket?.emit('getGameHistory', {});
  return state.modal;
}

/** gameHistoryResponse: the first page replaces the list, a later one (its `before` echoed) extends it. */
export function updateGameHistory(data) {
  if (!page) return;
  const later = Number.isFinite(data?.before);
  if (!data?.success) {
    page.listError = true;
    page.loaded = true;
    page.loadingMore = false;
  } else {
    const games = (Array.isArray(data.games) ? data.games : []).filter(validGame);
    if (later) {
      const last = page.games[page.games.length - 1];
      // a page for another place in the list (a repeated click, a late reply): dropped
      if (!last || last.completedAt !== data.before) return;
      const have = new Set(page.games.map((g) => g.gameId));
      page.games.push(...games.filter((g) => !have.has(g.gameId)));
    } else {
      page.games = games;
    }
    page.more = data.more === true;
    page.loaded = true;
    page.loadingMore = false;
    page.listError = false;
  }
  if (page.view !== 'list') return;
  const moreHadFocus = document.activeElement?.id === 'gameHistoryMore';
  const before = page.body.querySelectorAll('.history-game').length;
  draw();
  if (later && moreHadFocus) {
    // keep the reader's place: the first of the new rows, else Show more
    const rows = page.body.querySelectorAll('.history-game');
    (rows[before] || page.body.querySelector('#gameHistoryMore') || page.modal.dialog).focus();
  }
}

/** gameDetailResponse: kept for the page's life; drawn when it is the game on screen. */
export function updateGameDetail(data) {
  if (!page || typeof data?.gameId !== 'string') return;
  if (data.success && validDetail(data.game)) {
    page.details.set(data.gameId, data.game);
  } else if (data.gameId === page.gameId) {
    page.detailError = data.success || data.message === 'Game not found' ? 'That game is no longer available.' : DETAIL_ERROR;
  }
  if (data.gameId !== page.gameId || page.view !== 'game') return;
  const hadFocus = page.body.contains(document.activeElement);
  draw(hadFocus ? { focus: 'back' } : {});
}

/** A refused request (the rate limit): the view on screen says so instead of loading forever. */
export function gameHistoryRequestFailed(handler) {
  if (!page) return;
  if (handler === 'getGameDetail') {
    if (!page.gameId || page.details.has(page.gameId)) return;
    page.detailError = DETAIL_ERROR;
    if (page.view === 'game') draw({ focus: 'back' });
    return;
  }
  page.listError = true;
  page.loaded = true;
  page.loadingMore = false;
  if (page.view === 'list') draw();
}

export function closeGameHistoryPage() {
  page?.modal.close('api');
  page = null;
}

/** Is the page open (tests, main.js)? */
export const isGameHistoryOpen = () => !!page;
