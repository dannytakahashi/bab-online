/**
 * Shared pieces of the DOM screens (item 18b): a chat line, a chat form,
 * button variants. Classes from styles/screens.css and the kit; no inline
 * style but the one per-user value, the chat name hue (--name-hue).
 * User text (names, messages) always goes in as text, never as markup.
 */
import { el, createButton, BUTTON_VARIANTS } from '../kit/index.js';
import { extractHue, hashToHue } from '../../utils/colors.js';

/**
 * The username's hue on a chat name: the ONE per-user dynamic value on the
 * screens (a number; screens.css draws hsl(var(--name-hue) 70% 72%), which
 * keeps every hue at 4.5:1 on the chat well: screenStyles.test.js).
 */
export function setNameHue(node, color, username = '') {
  const parsed = typeof color === 'string' ? extractHue(color) : null;
  const hue = parsed ?? hashToHue(String(username));
  node.style.setProperty('--name-hue', String(hue));
}

/** mm/dd hh:mm of a chat timestamp. */
export function formatChatTime(timestamp) {
  const date = new Date(timestamp);
  const two = (n) => String(n).padStart(2, '0');
  return `${two(date.getMonth() + 1)}/${two(date.getDate())} ${two(date.getHours())}:${two(date.getMinutes())}`;
}

/**
 * One chat line: [time] name: message.
 * @param {Object} o
 * @param {string} o.username
 * @param {string} o.message
 * @param {number} [o.timestamp]
 * @param {string} [o.color] - the session's distinct color (hsl string) for this name
 * @param {boolean} [o.isSpectator]
 * @param {boolean} [o.isSystem] - a server notice (the wire's `system: true`):
 *   the message alone, never a player's name, as iOS shows one
 * @param {boolean} [o.quietColon] - the colon after the name is read out but
 *   not drawn (the main room's lines: the name's own color sets it apart)
 */
export function chatLine({ username, message, timestamp = null, color = null, isSpectator = false, isSystem = false, quietColon = false }) {
  const line = el('div', { className: `chat-line${isSpectator ? ' is-spectator' : ''}${isSystem ? ' is-system' : ''}` });
  if (timestamp) line.appendChild(el('span', { className: 'chat-line__time', text: `${formatChatTime(timestamp)} ` }));
  if (isSystem) {
    line.appendChild(el('span', { className: 'chat-line__text', text: message }));
    return line;
  }
  const name = quietColon
    ? el('span', { className: 'chat-line__name', children: [document.createTextNode(username), el('span', { className: 'visually-hidden', text: ':' }), document.createTextNode(' ')] })
    : el('span', { className: 'chat-line__name', text: `${username}: ` });
  setNameHue(name, color, username);
  line.appendChild(name);
  line.appendChild(el('span', { className: 'chat-line__text', text: message }));
  return line;
}

/**
 * A chat input with its Send button; Enter or Send emits the trimmed text.
 * onSend returning false (the emit gate refused it: offline) keeps the
 * draft in the input, so nothing typed is lost.
 * @returns {{row: HTMLElement, input: HTMLInputElement, send: HTMLButtonElement}}
 */
export function chatForm({ inputId, label = 'Chat message', onSend }) {
  const input = el('input', {
    className: 'kit-input',
    attrs: { id: inputId, type: 'text', placeholder: 'Type a message...', 'aria-label': label, autocomplete: 'off' },
  });
  const submit = () => {
    const text = input.value.trim();
    if (!text) return;
    if (onSend(text) === false) return;
    input.value = '';
  };
  input.addEventListener('keydown', (e) => {
    if (e.key === 'Enter') submit();
  });
  const send = createButton({ label: 'Send', variant: 'primary', onClick: submit });
  return { row: el('div', { className: 'chat-form', children: [input, send] }), input, send };
}

/**
 * A chat log follows the newest message while the reader is at (or within
 * this many px of) the bottom; scrolled further up, a new message or a
 * resize keeps their place.
 */
export const CHAT_STICK_SLACK_PX = 24;

/** Is the log scrolled to (about) its newest message? */
export function isChatAtEnd(log) {
  return log.scrollHeight - log.scrollTop - log.clientHeight <= CHAT_STICK_SLACK_PX;
}

/** Scroll the log to its newest message. */
export function scrollChatToEnd(log) {
  log.scrollTop = log.scrollHeight;
}

/** Append one line; the log follows it only if the reader was at the end. */
export function appendChatLine(log, line) {
  const atEnd = isChatAtEnd(log);
  log.appendChild(line);
  if (atEnd) scrollChatToEnd(log);
}

/**
 * Keep a chat log that fills its column on its newest message when the
 * column changes height (a window resize, the compact breakpoint): the log
 * remembers whether the reader was at the end (on every scroll) and, if so,
 * goes back there after the resize. Stops itself once the log leaves the
 * page. Returns the stop function.
 */
export function followChatOnResize(log) {
  let atEnd = true;
  const onScroll = () => { atEnd = isChatAtEnd(log); };
  log.addEventListener('scroll', onScroll, { passive: true });
  if (typeof ResizeObserver === 'undefined') {
    return () => log.removeEventListener('scroll', onScroll);
  }
  const observer = new ResizeObserver(() => {
    if (!log.isConnected) {
      stop();
      return;
    }
    if (atEnd) scrollChatToEnd(log);
  });
  function stop() {
    observer.disconnect();
    log.removeEventListener('scroll', onScroll);
  }
  observer.observe(log);
  return stop;
}

/** Switch a kit button's variant in place. */
export function setButtonVariant(btn, variant) {
  if (!btn) return;
  for (const v of BUTTON_VARIANTS) btn.classList.remove(`kit-btn--${v}`);
  btn.classList.add(`kit-btn--${variant}`);
}

/** Make `parent`'s children exactly `nodes`, moving none that keeps its place. */
export function syncChildren(parent, nodes) {
  for (const child of [...parent.children]) if (!nodes.includes(child)) child.remove();
  nodes.forEach((node, i) => {
    if (parent.children[i] !== node) parent.insertBefore(node, parent.children[i] || null);
  });
}
