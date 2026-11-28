/**
 * The component kit's element factories (roadmap item 18a): small
 * functions that build DOM with the kit classes of styles/kit.css. Every
 * look (hover, focus, disabled, pressed) is CSS (:hover, :focus-visible,
 * :disabled); nothing here sets inline colors or hover handlers.
 */

/** document.createElement with classes, attributes and children. */
export function el(tag, { className = '', attrs = {}, text = null, children = [], dataset = {} } = {}) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  for (const [k, v] of Object.entries(attrs)) {
    if (v === false || v === null || v === undefined) continue;
    node.setAttribute(k, v === true ? '' : String(v));
  }
  for (const [k, v] of Object.entries(dataset)) node.dataset[k] = String(v);
  if (text !== null && text !== undefined) node.textContent = String(text);
  for (const c of children) if (c) node.appendChild(c);
  return node;
}

export const BUTTON_VARIANTS = ['primary', 'secondary', 'ghost', 'danger'];

/**
 * Button. A primary action is never red: 'danger' is for destructive
 * actions only (Return to Lobby is primary).
 * @param {Object} o
 * @param {string} o.label
 * @param {'primary'|'secondary'|'ghost'|'danger'} [o.variant='secondary']
 * @param {'md'|'sm'|'lg'} [o.size='md']
 * @param {Function} [o.onClick]
 */
export function createButton({ label, variant = 'secondary', size = 'md', onClick = null, type = 'button', className = '', attrs = {} } = {}) {
  if (!BUTTON_VARIANTS.includes(variant)) throw new Error(`unknown button variant ${variant}`);
  const btn = el('button', {
    className: ['kit-btn', `kit-btn--${variant}`, size !== 'md' ? `kit-btn--${size}` : '', className].filter(Boolean).join(' '),
    attrs: { type, ...attrs },
    text: label,
  });
  if (onClick) btn.addEventListener('click', onClick);
  return btn;
}

/**
 * Icon button: a 44 x 44 hit target at least (HIG), whatever its drawn
 * size (--icon-btn-size); the label is its accessible name.
 */
export function createIconButton({ icon, label, onClick = null, className = '', pressed = null } = {}) {
  const btn = el('button', {
    className: ['kit-icon-btn', className].filter(Boolean).join(' '),
    attrs: { type: 'button', 'aria-label': label, title: label, 'aria-pressed': pressed === null ? null : String(!!pressed) },
  });
  btn.innerHTML = icon || '';
  if (onClick) btn.addEventListener('click', onClick);
  return btn;
}

/**
 * Switch: a `<button role="switch" aria-checked>` with a drawn track and
 * thumb and its visible label (the accessible name). A click does NOT flip
 * it: `onChange(next)` asks for the new value and the caller shows it once
 * it holds (setSwitch), e.g. after the server's echo; meanwhile the caller
 * marks it pending (setSwitch {pending}: aria-disabled, clicks ignored,
 * focus kept; `disabled` would blur a focused switch and drop a keyboard or
 * screen-reader user's focus onto the page) or disables it (setSwitch
 * {disabled}: a switch the viewer may not change).
 * @param {Object} o
 * @param {string} o.label
 * @param {boolean} [o.checked=false]
 * @param {(next: boolean) => void} [o.onChange]
 */
export function createSwitch({ label, checked = false, onChange = null, className = '', id = null } = {}) {
  const btn = el('button', {
    className: ['kit-switch', className].filter(Boolean).join(' '),
    attrs: { type: 'button', role: 'switch', 'aria-checked': String(!!checked), id },
    children: [
      el('span', { className: 'kit-switch__track', attrs: { 'aria-hidden': 'true' }, children: [el('span', { className: 'kit-switch__thumb' })] }),
      el('span', { className: 'kit-switch__label', text: label }),
    ],
  });
  btn.addEventListener('click', () => {
    if (btn.disabled || btn.getAttribute('aria-disabled') === 'true') return;
    onChange?.(btn.getAttribute('aria-checked') !== 'true');
  });
  return btn;
}

/**
 * Show a switch's value and / or enabled state. `pending` (waiting for the
 * answer to a change): announced as unavailable and deaf to clicks, but
 * still focusable, so the focus stays on it.
 */
export function setSwitch(btn, { checked, disabled, pending } = {}) {
  if (!btn) return;
  if (typeof checked === 'boolean') btn.setAttribute('aria-checked', String(checked));
  if (typeof disabled === 'boolean') btn.disabled = disabled;
  if (typeof pending === 'boolean') {
    btn.classList.toggle('is-pending', pending);
    if (pending) btn.setAttribute('aria-disabled', 'true');
    else btn.removeAttribute('aria-disabled');
  }
}

/** Text input. */
export function createInput({ type = 'text', placeholder = '', value = '', label = null, id = null, className = '' } = {}) {
  const input = el('input', {
    className: ['kit-input', className].filter(Boolean).join(' '),
    attrs: { type, placeholder, id, 'aria-label': label || placeholder || null, autocomplete: 'off' },
  });
  input.value = value;
  return input;
}

/** Panel: a surface with a radius and an elevation (1-3). */
export function createPanel({ tag = 'div', elevation = 2, className = '', children = [] } = {}) {
  return el(tag, { className: ['kit-panel', `kit-elev-${elevation}`, className].filter(Boolean).join(' '), children });
}

/** Chip: a small pill label (tabular numerals). tone: neutral | team-a | team-b | gold | success | danger. */
export function createChip({ label = '', tone = 'neutral', className = '' } = {}) {
  return el('span', { className: ['kit-chip', `kit-chip--${tone}`, className].filter(Boolean).join(' '), text: label });
}

/**
 * Avatar with a ring (team color via data-team a|b) and a turn ring
 * (setAvatarTurn: the opacity-only glow layer of kit.css).
 */
export function createAvatar({ src = '', alt = '', team = null, className = '', imgClassName = '' } = {}) {
  const img = el('img', { className: ['kit-avatar__img', imgClassName].filter(Boolean).join(' '), attrs: { alt, decoding: 'async' } });
  if (src) img.src = src;
  const ring = el('div', { className: ['kit-avatar', className].filter(Boolean).join(' '), children: [img] });
  if (team) ring.dataset.team = team;
  return { ring, img };
}

/** Turn the turn ring on or off. */
export function setAvatarTurn(node, on) {
  node?.classList.toggle('turn-glow', !!on);
}
