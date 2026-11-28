/**
 * Game history (owner 2026-11-28): the player's own finished games, read
 * back down to the card. A kit modal opened from the own profile's "Game
 * History" button and the main room's "Game History" nav button, with three views swapped in place (the models are
 * state/gameHistory.js; the page computes no score):
 *
 *   list   the games, newest first, 20 at a time ("Show more")
 *          c2s getGameHistory {before?} -> gameHistoryResponse
 *   game   one game's score sheet, a row per hand, in the owner's columns:
 *          Hand | Trump | Dealer | my team's two bids, tricks and points |
 *          the opponents' two bids, tricks and points | the game score
 *          c2s getGameDetail {gameId} -> gameDetailResponse
 *   hand   one hand: the four dealt hands, then a row per trick with a
 *          column per seat (who led, who won, a card a bot played)
 *
 * Only games the server kept plays for are listed: four people at the
 * start (never a game with a bot seat from the lobby), played since the
 * feature shipped; the empty list says so. Only a player of a game can
 * read it (the server answers anyone else "Game not found").
 *
 * A plain page, never the felt table (owner). Cards and trump marks are a
 * four-colour deck (owner 2026-11-28): spades light, hearts red, diamonds
 * blue, clubs green, the jokers light. Colours by meaning, as the
 * scorecard: red for a fault or a set, green outline for a bore, gold for
 * the trick's winner. Names are text, never markup. Each row carries one
 * spoken sentence; the drawn cells are hidden from screen readers.
 */

import { el, createButton, openModal } from '../kit/index.js';
import { listRow, sheetModel, handModel, validGame, validDetail, scoreText } from '../../state/gameHistory.js';

export const HISTORY_EMPTY_NOTE = 'No games here yet. Games you finish with four players are kept from now on.';
const LOAD_ERROR = 'Could not load your games. Try again.';
const DETAIL_ERROR = 'Could not load that game. Try again.';

/** The open page, or null. */
let page = null;

const hidden = { 'aria-hidden': 'true' };
const span = (className, text, attrs = {}) => el('span', { className, text, attrs });

/** "312 – 248": my team's score in its colour, then the opponents' in theirs. */
function scorePair(mine, theirs) {
  return [span('history-score is-mine', scoreText(mine)), span('history-score__sep', ' – '), span('history-score is-theirs', scoreText(theirs))];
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

const BY_MARK = { bot: 'bot', timeout: 'time' };
const BY_TITLE = { bot: 'A bot bid for them', timeout: 'Out of time: the bid clock bid 0' };

/** A bid: bore and fault as the scorecard colours them, plus who really made it. */
function bidNode(c) {
  const classes = ['history-bid'];
  if (c.boreSet) classes.push('is-bore', 'is-fault');
  else if (c.bore) classes.push('is-bore');
  else if (c.fault) classes.push('is-fault');
  const children = [span('history-bid__value', c.bid ?? '–')];
  if (BY_MARK[c.by]) children.push(span('history-mark', BY_MARK[c.by], { title: BY_TITLE[c.by] }));
  return el('span', { className: classes.join(' '), attrs: hidden, children });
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
        el('span', { className: 'history-game__score', attrs: hidden, children: scorePair(r.mine, r.theirs) }),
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
  // the redraw replaces Show more: keep the focus on it while it loads
  const onMore = document.activeElement?.id === 'gameHistoryMore';
  draw();
  if (onMore) page.body.querySelector('#gameHistoryMore')?.focus();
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
  const model = sheetModel(game);
  bar.appendChild(el('div', {
    className: 'history-title',
    children: [
      el('h3', { className: 'history-title__main', children: [span('', `${head.resultLabel} `), ...scorePair(head.mine, head.theirs)] }),
      span('history-title__sub', [head.date, `with ${head.partner}`, `vs ${head.opponents[0]} & ${head.opponents[1]}`].filter(Boolean).join(' · ')),
    ],
  }));

  const table = el('table', { className: 'history-sheet', attrs: { role: 'presentation' } });
  const thead = el('thead', { attrs: hidden });
  thead.appendChild(el('tr', {
    className: 'history-sheet__groups',
    children: [
      el('th', { attrs: { colspan: '3' } }),
      el('th', { className: 'history-sheet__group is-mine', attrs: { colspan: '4' }, text: 'Your team' }),
      el('th', { className: 'history-sheet__group is-theirs', attrs: { colspan: '4' }, text: 'Opponents' }),
      el('th'),
    ],
  }));
  const nameHead = (p, cls) => el('th', { className: `history-sheet__name ${cls}`, attrs: { title: p.name }, text: p.name });
  thead.appendChild(el('tr', {
    className: 'history-sheet__head',
    children: [
      el('th', { text: 'Hand' }), el('th', { text: 'Trump' }), el('th', { className: 'history-sheet__dealer', text: 'Dealer' }),
      nameHead(model.players[0], 'is-mine'), nameHead(model.players[1], 'is-mine'),
      el('th', { className: 'is-mine', text: 'Took' }), el('th', { className: 'is-mine', text: 'Pts' }),
      nameHead(model.players[2], 'is-theirs'), nameHead(model.players[3], 'is-theirs'),
      el('th', { className: 'is-theirs', text: 'Took' }), el('th', { className: 'is-theirs', text: 'Pts' }),
      el('th', { text: 'Score' }),
    ],
  }));
  table.appendChild(thead);

  const tbody = el('tbody');
  for (const r of model.rows) {
    for (const rd of r.redeals) {
      // an all-zero deal thrown away before this hand: its bids, greyed
      const tr = el('tr', { className: 'history-sheet__row is-redeal', attrs: hidden });
      tr.append(el('td', { text: String(r.size) }), el('td'), el('td'));
      rd.cells.slice(0, 2).forEach((c) => tr.appendChild(el('td', { children: [bidNode({ ...c, bore: false, fault: false, boreSet: false })] })));
      tr.appendChild(el('td', { className: 'history-sheet__redealt', attrs: { colspan: '2' }, text: 'Redealt' }));
      rd.cells.slice(2).forEach((c) => tr.appendChild(el('td', { children: [bidNode({ ...c, bore: false, fault: false, boreSet: false })] })));
      tr.append(el('td', { attrs: { colspan: '2' } }), el('td'));
      tbody.appendChild(tr);
    }
    const tr = el('tr', { className: 'history-sheet__row', dataset: { hand: String(r.handNo) } });
    const open = el('button', {
      className: 'history-sheet__open',
      attrs: { type: 'button', 'aria-label': `${r.spoken}${r.redeals.length ? ` Redealt ${r.redeals.length === 1 ? 'once' : `${r.redeals.length} times`} first.` : ''} Open hand` },
      text: String(r.size),
    });
    open.addEventListener('click', (e) => { e.stopPropagation(); showHand(r.index); });
    tr.addEventListener('click', () => showHand(r.index));
    tr.appendChild(el('td', { className: 'history-sheet__hand', children: [open] }));
    tr.appendChild(el('td', {
      attrs: hidden,
      children: [span(`history-suit${r.trump.suit ? ` is-${r.trump.suit}` : ''}${r.trump.joker ? ' is-joker' : ''}`, r.trump.symbol || '–')],
    }));
    tr.appendChild(el('td', { className: 'history-sheet__dealer', attrs: { ...hidden, title: r.dealerName }, text: r.dealerName }));
    for (const s of [r.mine, r.theirs]) {
      for (const c of s.cells) tr.appendChild(el('td', { children: [bidNode(c)] }));
      tr.appendChild(el('td', { attrs: hidden, text: String(s.took) }));
      tr.appendChild(el('td', { className: `history-sheet__pts${s.points < 0 ? ' is-set' : ''}`, attrs: hidden, text: s.pointsLabel }));
    }
    tr.appendChild(el('td', { className: 'history-sheet__score', attrs: hidden, children: scorePair(r.score[0], r.score[1]) }));
    tbody.appendChild(tr);
  }
  table.appendChild(tbody);
  wrap.appendChild(el('div', { className: 'history-scroll', children: [table] }));
  wrap.appendChild(el('p', { className: 'history-legend', text: 'Select a hand to see every trick.' }));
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
  const bar = el('div', { className: 'history-bar', children: [backButton('Score sheet', () => showSheet())] });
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
    const said = `${p.name}: bid ${p.bid}, took ${p.took}${p.fault ? ', at fault' : ''}. Dealt ${p.dealt.map((f) => f.spoken).join(', ')}.`;
    dealt.appendChild(el('div', {
      className: 'history-dealt__row',
      attrs: { role: 'listitem' },
      children: [
        span('visually-hidden', said),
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

function showHand(index, focus = 'back') {
  if (!page) return;
  page.view = 'hand';
  page.handIndex = index;
  draw({ focus });
}

function showSheet() {
  if (!page) return;
  const from = page.handIndex;
  page.view = 'game';
  draw();
  const rows = page.body.querySelectorAll('.history-sheet__open');
  (rows[from] || page.modal.dialog).focus();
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
    details: new Map(), gameId: null, handIndex: 0, detailError: '', modal: null,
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
