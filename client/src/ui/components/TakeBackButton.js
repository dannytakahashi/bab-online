/**
 * "Take back control" (owner 2026-12-11: players got confused that they had
 * to TYPE /active to get their seat back from the bot): a real button right
 * under my own seat's name plate, which shows the bot playing for me, only
 * while a bot plays my seat (state/takeBack.js: GameState.isLazy, the seats
 * the server's /active takes back). A press sends exactly what typing
 * /active sends (chatMessage '/active').
 *
 *   button#take-back-btn.kit-btn.kit-btn--primary.take-back-btn   in the HUD's .hud-takeback
 *
 * Its box is the layout's (computeTableLayout `takeBack`: under the plate,
 * above my HSI and voice row; on two lines at the narrowest tables). Where a
 * table has no spot for it (a canvas about 270 x 440 or smaller) the status
 * pill holds it instead, as the over-the-shoulder pill holds its Table view
 * control (.spectating-indicator__action).
 *
 * After a press it waits: aria-disabled (still focusable) and aria-busy,
 * "Taking back…", until my seat changes (takeBackSeatChanged) or the server
 * refuses a chat line (takeBackRefused); with neither in TAKE_BACK_WAIT_MS it
 * is live again. Offline (or while the session is restored) a press only
 * says so (the reconnecting notice), as the /help lightbulb's does.
 */
import { createButton } from '../kit/index.js';
import { hudLayout, hudTakeBackSlot } from '../tableHud.js';
import { announce } from '../handA11y.js';
import { showNotice } from './Toast.js';
import { NOTICE } from '../../state/noticeText.js';
import { getSocketManager } from '../../socket/SocketManager.js';
import { createTakeBack, takeBackVisible, TAKE_BACK_LABEL, TAKE_BACK_PENDING_LABEL } from '../../state/takeBack.js';

export const TAKE_BACK_BUTTON_ID = 'take-back-btn';
/** The tooltip (the words a screen reader gets from the label itself). */
export const TAKE_BACK_TITLE = 'Play your own seat again (the same as /active)';
/** Said once my seat is mine again after a press. */
export const TAKE_BACK_DONE = 'You are back in control.';

let btn = null;
let lastState = null;
let take = null;

/** Send /active as the chat would; false when it could not go (said so). */
function sendLine(line) {
  const socket = typeof window !== 'undefined' ? window.socket : null;
  let canSend = true;
  try { canSend = getSocketManager().canSend('chatMessage') !== false; } catch { canSend = true; }
  if (!socket || socket.connected === false || !canSend) {
    showNotice(NOTICE.RECONNECTING);
    return false;
  }
  // (a false here: the emit gate refused it and said so itself)
  return socket.emit('chatMessage', { message: line }) !== false;
}

function controller() {
  if (!take) take = createTakeBack({ send: sendLine, onChange: () => syncTakeBackButton(lastState) });
  return take;
}

function build() {
  const b = createButton({ label: TAKE_BACK_LABEL, variant: 'primary', className: 'take-back-btn' });
  b.id = TAKE_BACK_BUTTON_ID;
  b.title = TAKE_BACK_TITLE;
  b.addEventListener('click', () => {
    if (b.getAttribute('aria-disabled') === 'true') return;
    controller().press();
  });
  return b;
}

/**
 * Where it goes now: its HUD slot where the layout has the spot; the lazy
 * status pill where the layout asked for one and the table had no room
 * (`takeBack: null`); else nowhere yet (the layout of my lazy seat is still
 * to come: the scene's relayout syncs it again).
 */
function host() {
  if (typeof document === 'undefined') return null;
  const L = hudLayout();
  if (L?.takeBack) return hudTakeBackSlot({ create: true });
  if (L && L.takeBack === null) return document.querySelector('#spectating-indicator[data-kind="lazy"]');
  return null;
}

/**
 * Show, update or hide the button from the table state.
 * @param {Object} state - GameState
 * @returns {HTMLButtonElement|null}
 */
export function syncTakeBackButton(state) {
  if (typeof document === 'undefined') return null;
  lastState = state || null;
  if (btn && !btn.isConnected) btn = null;
  const visible = takeBackVisible(state);
  if (!visible) controller().reset();
  const where = visible ? host() : null;
  if (!where) {
    btn?.remove();
    btn = null;
    return null;
  }
  if (!btn) btn = document.getElementById(TAKE_BACK_BUTTON_ID) || build();
  if (btn.parentElement !== where) where.appendChild(btn);
  // in the pill: drawn as its action control
  const inPill = where.id === 'spectating-indicator';
  btn.classList.toggle('spectating-indicator__action', inPill);
  btn.classList.toggle('kit-btn', !inPill);
  btn.classList.toggle('kit-btn--primary', !inPill);
  where.classList.toggle('has-action', inPill);
  const pending = controller().pending;
  btn.textContent = pending ? TAKE_BACK_PENDING_LABEL : TAKE_BACK_LABEL;
  if (pending) {
    btn.setAttribute('aria-disabled', 'true');
    btn.setAttribute('aria-busy', 'true');
  } else {
    btn.removeAttribute('aria-disabled');
    btn.removeAttribute('aria-busy');
  }
  return btn;
}

/**
 * My seat changed hands (playerLazyMode / playerActiveMode for my seat): a
 * press is answered. Back in control after one: said once.
 * @param {Object} state - GameState
 */
export function takeBackSeatChanged(state) {
  const answered = controller().pending && !state?.isLazy;
  controller().reset();
  syncTakeBackButton(state);
  if (answered) announce(TAKE_BACK_DONE);
}

/** The server refused a chat line (serverError for chatMessage): a waiting press is live again. */
export function takeBackRefused() {
  controller().refused();
}

/** Is a press waiting for the server? */
export function takeBackPending() {
  return !!take?.pending;
}

/** The table went (or tests): forget the button and any wait. */
export function resetTakeBackButton() {
  take?.reset();
  take = null;
  lastState = null;
  btn?.remove();
  btn = null;
  if (typeof document !== 'undefined') document.querySelector('#spectating-indicator.has-action')?.classList.remove('has-action');
}
