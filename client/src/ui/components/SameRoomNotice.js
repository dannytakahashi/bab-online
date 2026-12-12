/**
 * Same room's two-button notices (docs/claude/voice.md "Same room"): the
 * note "Mom marked you as in the same room." [Undo] and the hint "You and
 * Dad look like you're on the same Wi-Fi. Sitting together?" [Same room]
 * [No thanks]. Not a kit modal (the table's bid clock keeps running and
 * the table stays usable) and not a toast (a toast is one action, the
 * whole pill): a pill in the kit toast column (top centre, under the
 * connection banner while it shows), after any toast there.
 *
 * One at a time, the rest queued. It never takes focus (a Space typed in
 * chat never presses one of its buttons); a screen reader hears each one
 * once through its polite live region, which exists, empty, from the app's
 * start (prepareSameRoomNotices): one made with its first words is often
 * not read. Each hides by itself after `duration` (onTimeout runs then) or
 * after one of its buttons.
 */

import { createButton } from '../kit/elements.js';
import { toastRegion } from '../kit/toast.js';

export const NOTE_MS = 10000;
export const HINT_MS = 30000;

const queue = [];
let current = null; // {item, el, timer}
let region = null;

function ensureRegion() {
  if (region && region.isConnected) return region;
  region = document.createElement('div');
  region.className = 'same-room-notice-region';
  region.setAttribute('role', 'status');
  region.setAttribute('aria-live', 'polite');
  toastRegion().appendChild(region);
  return region;
}

/** The empty live region, made at the app's start so the first notice is announced. */
export function prepareSameRoomNotices() {
  ensureRegion();
}

function finish(run) {
  if (!current) return;
  const { item, el, timer } = current;
  clearTimeout(timer);
  current = null;
  el.remove();
  try {
    run?.(item);
  } finally {
    showNext();
  }
}

function showNext() {
  if (current || queue.length === 0) return;
  const item = queue.shift();
  const el = document.createElement('div');
  el.className = 'same-room-notice';
  el.dataset.key = item.key || '';
  const text = document.createElement('span');
  text.className = 'same-room-notice__text';
  text.textContent = item.text;
  el.appendChild(text);
  const buttons = document.createElement('span');
  buttons.className = 'same-room-notice__actions';
  for (const a of item.actions) {
    const btn = createButton({
      label: a.label,
      variant: a.variant || 'secondary',
      size: 'sm',
      onClick: () => finish(() => a.onClick?.()),
    });
    // a click must not leave focus on a button that is about to go
    btn.addEventListener('mousedown', (e) => e.preventDefault());
    buttons.appendChild(btn);
  }
  el.appendChild(buttons);
  ensureRegion().appendChild(el);
  const timer = setTimeout(() => finish(() => item.onTimeout?.()), item.duration);
  current = { item, el, timer };
}

/**
 * Queue a notice.
 * @param {{text: string, actions: Array<{label: string, variant?: string, onClick?: () => void}>, duration?: number, onTimeout?: () => void, key?: string}} item
 */
export function showSameRoomNotice(item) {
  queue.push({ duration: NOTE_MS, ...item });
  showNext();
}

/** Drop the notices (queued and shown) a predicate picks, or all of them; no onTimeout. */
export function dropSameRoomNotices(pick = () => true) {
  for (let i = queue.length - 1; i >= 0; i--) if (pick(queue[i])) queue.splice(i, 1);
  if (current && pick(current.item)) finish(null);
}

/** Is a notice with this key shown or queued? */
export function hasSameRoomNotice(key) {
  return (current && current.item.key === key) || queue.some((q) => q.key === key);
}
