/**
 * The main room chat's time dividers, as on iOS (Utils/ChatTimestamps.swift):
 * a centred "Today 2:14 PM" above a message that is the first one shown or
 * that came more than 15 minutes after the one before it, instead of a time
 * on every line. The dates are the server's timestamps; a message without
 * one gets no divider.
 */
import { el } from '../kit/index.js';

export const CHAT_DIVIDER_GAP_MS = 15 * 60 * 1000;

const startOfDay = (date) => new Date(date.getFullYear(), date.getMonth(), date.getDate());

/** "Today 2:14 PM", "Yesterday 9:03 PM", "Mon 4:10 PM" within 7 days, else "Nov 3, 4:10 PM" (with the year when it is not this one). */
export function chatDividerLabel(timestamp, now = new Date()) {
  const date = new Date(timestamp);
  const time = date.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });
  // calendar days between (rounded: a DST day is 23 or 25 hours)
  const days = Math.round((startOfDay(now) - startOfDay(date)) / 86400000);
  if (days <= 0) return `Today ${time}`; // a clock a little behind the server's
  if (days === 1) return `Yesterday ${time}`;
  if (days < 7) return `${date.toLocaleDateString([], { weekday: 'short' })} ${time}`;
  const sameYear = date.getFullYear() === now.getFullYear();
  return `${date.toLocaleDateString([], sameYear ? { month: 'short', day: 'numeric' } : { year: 'numeric', month: 'short', day: 'numeric' })}, ${time}`;
}

/** Does a message at `timestamp` start a new divider after one at `previous`? */
export function needsDivider(timestamp, previous) {
  return Number.isFinite(timestamp) && timestamp > 0 && (!Number.isFinite(previous) || timestamp - previous > CHAT_DIVIDER_GAP_MS);
}

function relabel(log) {
  for (const node of log.querySelectorAll('.chat-divider')) {
    const text = chatDividerLabel(Number(node.dataset.at));
    if (node.textContent !== text) node.textContent = text;
  }
}

/** Put a message's divider (if it needs one) before it is added; call once per message, in order. */
export function addChatDivider(log, timestamp) {
  const previous = log.dataset.lastAt ? Number(log.dataset.lastAt) : NaN;
  const at = Number(timestamp);
  if (needsDivider(at, previous)) {
    log.appendChild(el('div', { className: 'chat-divider', dataset: { at: String(at) }, text: chatDividerLabel(at) }));
  }
  if (Number.isFinite(at) && at > 0) log.dataset.lastAt = String(at);
}

/** "Today" becomes "Yesterday" at midnight while the log is on the page; returns the stop. */
export function keepDividersFresh(log) {
  let timer = null;
  const arm = () => {
    const now = new Date();
    const next = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1, 0, 0, 1);
    timer = setTimeout(() => {
      if (!log.isConnected) return;
      relabel(log);
      arm();
    }, next - now);
  };
  arm();
  return () => clearTimeout(timer);
}
