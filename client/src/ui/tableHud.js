/**
 * The table's DOM HUD (roadmap item 17): one absolutely positioned layer
 * the size of the canvas (#table-hud inside #game-container) that holds
 * every DOM piece of the table, placed from the table layout
 * (phaser/layout/computeTableLayout.js) through CSS variables:
 *
 *   .hud-seat[data-seat]   one per seat (self, partner, opp1, opp2), at the
 *                          avatar's centre; its avatar, dealer frog and chat
 *                          or bid bubble are its children, so they follow it
 *   #spectating-indicator  the status slot (lazy / spectator pill)
 *   .hud-takeback          "Take back control" under my name plate while a
 *                          bot plays my seat (ui/components/TakeBackButton.js;
 *                          --takeback-*, only where the layout has the spot)
 *   #bidContainer          the bid sheet slot
 *   .hud-voice             the voice buttons
 *   .hud-spectators        who is watching: eye + count, its list popover
 *                          (ui/components/SpectatorBadge.js)
 *   .hud-spectator-bubble  a spectator's chat by the badge ("Zach: hello";
 *                          ChatBubble.showSpectatorChatBubble), at the
 *                          layout's spectators.bubble spot; hidden where the
 *                          layout has none
 *   .hud-draw / .hud-teams the draw for deal's words and players, then the
 *                          teams panel (ui/drawHud.js; --draw-* / --teams-*)
 *
 * applyHudLayout(layout) is the only writer of positions: a relayout
 * moves everything at once. Seats outlive a render (it redraws only the
 * avatar inside), so a bubble survives a rebuild; clearHud() is the
 * table's teardown.
 *
 * Without #game-container (page tests with a fake scene) the pieces go to
 * <body> and keep their CSS fallbacks.
 */

import { assistAskSpot, assistHandSpot, assistBidSpot, keysPillSpot } from '../phaser/layout/computeTableLayout.js';

/** OpponentManager's 'bottom' slot (a spectator's view) is the self seat. */
export const SEAT_KEYS = ['self', 'partner', 'opp1', 'opp2'];
export const seatKeyOf = (slot) => (slot === 'bottom' || slot === 'me' ? 'self' : slot);

let lastLayout = null;

/** The HUD root (created on demand), or null when there is no table container. */
export function getHud({ create = true } = {}) {
  let hud = document.getElementById('table-hud');
  if (hud && hud.isConnected) return hud;
  const container = document.getElementById('game-container');
  if (!container || !create) return null;
  hud = document.createElement('div');
  hud.id = 'table-hud';
  container.appendChild(hud);
  if (lastLayout) applyRootVars(hud, lastLayout);
  return hud;
}

/** Where table DOM goes: the HUD, else <body>. */
export function hudRoot() {
  return getHud() || document.body;
}

/**
 * A seat node with its avatar, dealer and bubble slots (created on demand).
 * @param {string} slot - self | partner | opp1 | opp2 (bottom / me: self)
 * @returns {{seat: HTMLElement, avatar: HTMLElement, dealer: HTMLElement, bubble: HTMLElement}|null}
 */
export function hudSeat(slot, { create = true } = {}) {
  const key = seatKeyOf(slot);
  if (!SEAT_KEYS.includes(key)) return null;
  const hud = getHud({ create });
  if (!hud) return null;
  let seat = hud.querySelector(`:scope > .hud-seat[data-seat="${key}"]`);
  if (!seat) {
    if (!create) return null;
    seat = document.createElement('div');
    seat.className = `hud-seat hud-seat-${key}`;
    seat.dataset.seat = key;
    for (const part of ['avatar', 'dealer', 'bubble']) {
      const el = document.createElement('div');
      el.className = `hud-${part}-slot`;
      seat.appendChild(el);
    }
    hud.appendChild(seat);
    if (lastLayout) applySeatVars(seat, lastLayout);
  }
  return {
    seat,
    avatar: seat.querySelector(':scope > .hud-avatar-slot'),
    dealer: seat.querySelector(':scope > .hud-dealer-slot'),
    bubble: seat.querySelector(':scope > .hud-bubble-slot'),
  };
}

/** The voice buttons' slot (null without a table). */
export function hudVoiceSlot({ create = true } = {}) {
  const hud = getHud({ create });
  if (!hud) return null;
  let slot = hud.querySelector(':scope > .hud-voice');
  if (!slot && create) {
    slot = document.createElement('div');
    slot.className = 'hud-voice';
    hud.appendChild(slot);
  }
  return slot;
}

/** The "Take back control" button's slot (null without a table; ui/components/TakeBackButton.js). */
export function hudTakeBackSlot({ create = true } = {}) {
  const hud = getHud({ create });
  if (!hud) return null;
  let slot = hud.querySelector(':scope > .hud-takeback');
  if (!slot && create) {
    slot = document.createElement('div');
    slot.className = 'hud-takeback';
    hud.appendChild(slot);
  }
  return slot;
}

/** The spectator badge's slot (null without a table; ui/components/SpectatorBadge.js). */
export function hudSpectatorSlot({ create = true } = {}) {
  const hud = getHud({ create });
  if (!hud) return null;
  let slot = hud.querySelector(':scope > .hud-spectators');
  if (!slot && create) {
    slot = document.createElement('div');
    slot.className = 'hud-spectators';
    hud.appendChild(slot);
  }
  return slot;
}

/**
 * The spectator badge's chat bubble slot (null without a table). Its own
 * HUD slot beside the badge's, not inside it: the badge hides at 0 and a
 * hover over it opens the list, neither of which a bubble should do.
 */
export function hudSpectatorBubbleSlot({ create = true } = {}) {
  const hud = getHud({ create });
  if (!hud) return null;
  let slot = hud.querySelector(':scope > .hud-spectator-bubble');
  if (!slot && create) {
    slot = document.createElement('div');
    slot.className = 'hud-spectator-bubble';
    hud.appendChild(slot);
    applySpectatorBubbleVars(slot, lastLayout);
  }
  return slot;
}

const BUBBLE_TAILS = ['tail-down', 'tail-left', 'tail-right'];

/**
 * The badge bubble slot from a layout: its direction (data-tail, the edge
 * it hangs from as .align-end / .align-start) and, with no layout or no
 * spot in it, hidden: it never shows at an unplaced spot. A bubble up now
 * turns with it.
 */
function applySpectatorBubbleVars(slot, L) {
  const b = L?.spectators?.bubble || null;
  slot.hidden = !b;
  if (!b) return;
  slot.dataset.tail = b.tail;
  slot.classList.toggle('align-end', b.align === 'end');
  slot.classList.toggle('align-start', b.align !== 'end');
  slot.querySelectorAll(':scope > .chat-bubble').forEach((el) => {
    el.classList.remove(...BUBBLE_TAILS);
    el.classList.add(`tail-${b.tail}`);
  });
}

const px = (v) => `${Math.round(v * 100) / 100}px`;

function applyRootVars(hud, L) {
  const st = hud.style;
  const set = (k, v) => st.setProperty(k, typeof v === 'number' ? px(v) : v);
  set('--s', String(L.s));
  set('--canvas-w', L.w);
  set('--canvas-h', L.h);
  // avatars and plates
  // (every seat's avatar, frog and badge are one size; a three-seat table has no partner)
  const anySeat = L.seats.partner || L.seats.opp1;
  const av = anySeat.avatar;
  set('--av-img', av.img);
  set('--av-border', av.border);
  set('--av', av.size);
  set('--plate-w', L.plate.w);
  set('--plate-h', L.plate.h);
  set('--plate-gap', L.plate.gap);
  set('--plate-font', L.plate.font);
  set('--plate-lh', L.plate.lh);
  set('--plate-pad', Math.max(2, 8 * L.s));
  set('--frog', anySeat.dealer.size);
  // the avatar badge (ui/seatPlates.js): its size; the ring corner's origin
  // (the eye's spot) from the ring's top left; the badge from that origin
  const badge = anySeat.seatBadge;
  set('--seat-badge', badge.size);
  set('--ring-corner-left', badge.eye.dx + av.size / 2);
  set('--ring-corner-top', badge.eye.dy + av.size / 2);
  set('--seat-badge-left', badge.dx - badge.eye.dx);
  set('--seat-badge-top', badge.dy - badge.eye.dy);
  // bubbles: the layout's box (each seat's width is on its node)
  const B = L.bubbles;
  if (B) {
    set('--bubble-font', B.font);
    set('--bubble-lh', B.lh);
    set('--bubble-pad-x', B.padX);
    set('--bubble-pad-y', B.padY);
    set('--bubble-lines', String(B.lines));
    set('--bubble-w', B.w);
  }
  // my box
  if (L.seats.self.hsi) {
    set('--hsi-w', L.seats.self.hsi.rect.w);
    set('--hsi-h', L.seats.self.hsi.rect.h);
    set('--hsi-font', L.seats.self.hsi.font);
    set('--hsi-gap', L.seats.self.hsi.rect.y - (L.seats.self.plate.y + L.plate.h));
  }
  // status, bid sheet, voice
  const sr = L.status.rect;
  set('--status-x', sr.x + sr.w / 2);
  set('--status-y', sr.y);
  set('--status-w', sr.w);
  set('--status-h', sr.h);
  set('--status-font', L.status.font);
  set('--bid-x', L.bidSheet.x);
  set('--bid-y', L.bidSheet.y);
  set('--bid-scale', String(L.bidSheet.scale));
  // the /help card (ui/components/AssistCard.js): its bottom just above my
  // hand's lifted cards, centred on the hand; a bid suggestion above the
  // bid sheet instead (the sheet covers the felt while I bid); the lightbulb
  // at the hand box's right end, clear of my seat's box (assistAskSpot; no
  // hand, a spectator: never shown)
  // The card's widest: --assist-w (380 at most), never past the HUD's sides
  // (table.css: 100% less 2 x 16 px); it reaches up no higher than just below
  // the seats its column crosses (assistRoomTop: never over an avatar)
  // (a short window: beside the bid sheet while I bid, assistBidSpot)
  const cardW = (w) => Math.max(Math.min(240, L.w - 32), Math.min(w, L.w - 32));
  const h = L.hand;
  const assistW = h?.card ? Math.min(h.rect.w, 380) : 380;
  // (above the bid sheet the hand's width does not matter: 380 at most)
  const bid = assistBidSpot(L, cardW(380));
  set('--assist-bid-x', bid.x);
  set('--assist-bid-y', bid.y);
  set('--assist-bid-top', bid.top);
  set('--assist-bid-w', bid.w);
  hud.dataset.assistBid = bid.side;
  if (h?.rect) {
    // the hand box's centre and width (the over-the-shoulder view's paused area)
    set('--hand-cx', h.cx);
    set('--hand-cy', h.y);
    set('--hand-w', h.rect.w);
  }
  if (h?.card) {
    const spot = assistHandSpot(L, cardW(assistW));
    set('--assist-x', spot.x);
    set('--assist-y', spot.y);
    set('--assist-w', assistW);
    set('--assist-top', spot.top);
    // the lightbulb (assistAskSpot): its right and bottom edges, its size,
    // its hit area's reach to the sides, above and below
    const ask = assistAskSpot(L);
    set('--assist-ask-x', ask.x);
    set('--assist-ask-y', ask.y);
    set('--assist-ask', ask.size);
    set('--assist-ask-pad', ask.pad);
    set('--assist-ask-up', ask.up);
    set('--assist-ask-down', ask.down);
  }
  // the keyboard-mode pill (ui/tableKeys.js): under my cards, centred on
  // the hand; 'none' where the table has no room for it (keysPillSpot)
  const keys = keysPillSpot(L);
  hud.dataset.keys = keys ? (keys.compact ? 'compact' : 'full') : 'none';
  if (keys) {
    set('--keys-x', keys.x);
    set('--keys-y', keys.y);
    set('--keys-h', keys.h);
    set('--keys-scale', String(Math.round(keys.scale * 1000) / 1000));
  }
  // "Take back control" (ui/components/TakeBackButton.js): its box right
  // under my name plate, only while a bot plays my seat ('none': no spot,
  // the status pill holds the button)
  const tb = L.takeBack;
  hud.dataset.takeBack = tb ? String(tb.lines) : 'none';
  if (tb) {
    set('--takeback-x', tb.rect.x);
    set('--takeback-y', tb.rect.y);
    set('--takeback-w', tb.rect.w);
    set('--takeback-h', tb.rect.h);
    set('--takeback-font', tb.font);
    set('--takeback-lh', tb.lh);
    set('--takeback-pad-x', tb.padX);
  }
  const vr = L.voice.rect;
  set('--voice-x', vr.x);
  set('--voice-y', vr.y);
  set('--voice-w', vr.w);
  set('--voice-btn', L.voice.button);
  set('--voice-gap', L.voice.gap);
  // the draw for deal (ui/drawHud.js): its column's rows, the four slots' x
  const d = L.draw;
  if (d) {
    set('--draw-title-y', d.title.y);
    set('--draw-title-w', d.title.rect.w);
    set('--draw-title-font', d.title.font);
    set('--draw-rules-y', d.rules.y);
    set('--draw-rules-w', d.rules.rect.w);
    set('--draw-rules-font', d.rules.font);
    // a tournament table's teams line (absent: the casual draw)
    if (d.teams) {
      set('--draw-teams-y', d.teams.y);
      set('--draw-teams-w', d.teams.maxW);
      set('--draw-teams-font', d.teams.font);
    }
    set('--draw-av', d.avatar.size);
    set('--draw-av-y', d.avatar.y);
    set('--draw-name-y', d.name.y);
    set('--draw-name-w', d.name.w);
    set('--draw-name-font', d.name.font);
    set('--draw-card-y', d.slots[0].y);
    set('--draw-card-w', d.slotCard.w);
    set('--draw-card-h', d.slotCard.h);
    set('--draw-card-r', (d.slotCard.w * 24) / 300);
    d.slots.forEach((p, i) => set(`--draw-x${i}`, p.x));
    set('--draw-prompt-y', d.prompt.y);
    set('--draw-prompt-w', d.prompt.rect.w);
    set('--draw-prompt-font', d.prompt.font);
  }
  const t = L.teams;
  if (t) {
    set('--teams-x', t.x);
    set('--teams-y', t.y);
    set('--teams-max-w', t.maxW);
    set('--teams-pad', t.pad);
    set('--teams-gap', t.gap);
    set('--teams-av', t.avatar);
    set('--teams-name-font', t.fonts.names);
    set('--teams-vs-font', t.fonts.vs);
  }
  // the spectator badge (who is watching)
  const sp = L.spectators;
  if (sp) {
    set('--spec-x', sp.rect.x);
    set('--spec-y', sp.rect.y);
    set('--spec-w', sp.rect.w);
    set('--spec-h', sp.rect.h);
    set('--spec-font', sp.font);
    set('--spec-icon', sp.icon);
    const bb = sp.bubble;
    if (bb) {
      set('--specbub-x', bb.x);
      set('--specbub-y', bb.y);
      set('--specbub-w', bb.w);
      set('--specbub-tail', bb.tailOffset);
      set('--specbub-min-w', bb.minW);
      set('--specbub-min-h', bb.minH);
    }
  }
}

function applySeatVars(seat, L) {
  const s = L.seats[seat.dataset.seat];
  if (!s) return;
  const st = seat.style;
  st.left = px(s.avatar.x);
  st.top = px(s.avatar.y);
  st.setProperty('--dealer-dx', px(s.dealer.dx));
  st.setProperty('--dealer-dy', px(s.dealer.dy));
  st.setProperty('--bubble-dx', px(s.bubble.dx));
  st.setProperty('--bubble-dy', px(s.bubble.dy));
  if (s.bubble.w) st.setProperty('--bubble-w', px(s.bubble.w));
  seat.dataset.tail = s.bubble.tail;
  // a bubble up now turns with its seat
  seat.querySelectorAll(':scope > .hud-bubble-slot > .chat-bubble').forEach((b) => {
    b.classList.remove('tail-down', 'tail-left', 'tail-right');
    b.classList.add(`tail-${s.bubble.tail}`);
  });
}

/** Place the whole HUD from a layout (every relayout). */
export function applyHudLayout(L) {
  if (!L) return;
  lastLayout = L;
  const hud = getHud({ create: false }) || getHud();
  if (!hud) return;
  applyRootVars(hud, L);
  hud.classList.toggle('hud-spectator', !!L.isSpectator);
  // a watcher's voice row is the corner's too (above the spectator badge)
  hud.classList.toggle('hud-watcher', !!L.watcher);
  hud.querySelectorAll(':scope > .hud-seat').forEach((seat) => applySeatVars(seat, L));
  const bubbleSlot = hud.querySelector(':scope > .hud-spectator-bubble');
  if (bubbleSlot) applySpectatorBubbleVars(bubbleSlot, L);
}

/** The layout last applied (null before the first relayout). */
export function hudLayout() {
  return lastLayout;
}

/** Remove every piece of the HUD (the table's teardown). */
export function clearHud() {
  lastLayout = null;
  const hud = document.getElementById('table-hud');
  if (hud) hud.replaceChildren();
}

/**
 * The table chrome: the shell's log column (--log-w grid) on or off. The
 * game log moves into the shell's second column.
 */
export function setTableChrome(on) {
  const shell = document.getElementById('table-shell');
  const container = document.getElementById('game-container');
  container?.classList.toggle('in-game', !!on);
  shell?.classList.toggle('in-game', !!on);
  const log = document.getElementById('gameFeed');
  if (on && shell && log && log.parentElement !== shell) shell.appendChild(log);
}

/** The log column's width in px while the table chrome is on (0 when off). */
export function logColumnWidth({ fallback } = {}) {
  const container = document.getElementById('game-container');
  if (!container?.classList.contains('in-game')) return 0;
  const shell = document.getElementById('table-shell');
  const log = document.getElementById('gameFeed');
  if (shell && log && log.parentElement === shell && log.isConnected) {
    const cols = getComputedStyle(shell).gridTemplateColumns || '';
    const parts = cols.split(' ').map(parseFloat).filter((n) => Number.isFinite(n));
    if (parts.length === 2 && parts[1] > 0) return parts[1];
  }
  const v = parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--log-w'));
  if (Number.isFinite(v) && v > 0) return v;
  return typeof fallback === 'function' ? fallback() : (fallback || 0);
}
