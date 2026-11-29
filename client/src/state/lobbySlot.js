/**
 * The game lobby's one main button (owner 2026-11-28, the sibling of the
 * tournament lobby's tournamentSlot.js): Ready, then Unready; while the table
 * is short of players, or already full with others, the same button says so,
 * disabled. Pure. Only its words and style change; its caption sits above it.
 */
import { SLOT, SLOT_COPY, playersWord } from './tournamentSlot.js';

/**
 * @param {Object} o
 * @param {Array} o.members - the lobby's rows, mine with my ready flag as shown
 * @param {number} o.seats - the table's size (4; Get Your Bid 3)
 * @param {boolean} o.isReady - my ready flag as shown
 * @param {boolean} [o.watching] - a family lobby whose table filled with others
 * @returns {{action: string|null, label: string, caption: string|null}} action null: disabled
 */
export function lobbySlot({ members = [], seats = 4, isReady = false, watching = false }) {
  if (members.length < seats) {
    return { action: null, label: `Waiting for ${seats - members.length} more...`, caption: null };
  }
  if (watching && !isReady) {
    return {
      action: null,
      label: 'Table full — you\'ll watch',
      caption: `The first ${seats} to tap Ready play; you will watch this game and can join its voice chat`,
    };
  }
  if (!isReady) return { action: SLOT.READY, label: SLOT_COPY.ready, caption: null };
  // the people the table still needs (bots only fill what they leave)
  const people = members.filter((m) => !m.isBot);
  const waiting = Math.min(seats, people.length) - people.filter((m) => m.ready).length;
  return {
    action: SLOT.UNREADY,
    label: SLOT_COPY.unready,
    caption: waiting > 0 ? `Waiting for ${playersWord(waiting)} to ready up` : null,
  };
}
