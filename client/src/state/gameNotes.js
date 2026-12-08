/**
 * Game notes (owner 2026-12-06): the model of a finished game's notes, pure.
 * The players write them on the results screen (ui/components/GameNotes.js
 * in the score modal) and Game History shows them under the game's
 * scorecard. Each player has their own colour, the chat's kind (a hue from
 * the username, utils/colors.js), kept apart from the other three's, and a
 * legend says who is which.
 */
import { extractHue, generateDistinctColor } from '../utils/colors.js';

export const MAX_NOTE_LENGTH = 200;

const isPos = (p) => Number.isInteger(p) && p >= 1 && p <= 4;

const nameAt = (names, pos) => {
  const n = Array.isArray(names) ? names[pos - 1] : null;
  return typeof n === 'string' && n ? n : `Player ${pos}`;
};

/**
 * The four players' hues by position - 1: each from its username, moved
 * away from the ones before it (so the same four always get the same
 * colours, on the results screen and in Game History).
 * @param {string[]} names - by position - 1
 * @returns {number[]}
 */
export function noteHues(names) {
  const colors = [];
  for (let pos = 1; pos <= 4; pos++) colors.push(generateDistinctColor(nameAt(names, pos), colors));
  return colors.map((c) => extractHue(c) ?? 0);
}

/** The server's notes that can be drawn (gameNotes / gameDetailResponse.game.notes). */
export function validNotes(notes) {
  return (Array.isArray(notes) ? notes : [])
    .filter((n) => n && isPos(n.position) && typeof n.text === 'string' && n.text !== '');
}

/**
 * @param {Object} o
 * @param {string[]} o.names - the four seats' names by position - 1
 * @param {Array<{position, text, at}>} o.notes - oldest first
 * @returns {{players: Array<{position, name, hue}>, notes: Array<{position, name, hue, text}>}}
 */
export function notesModel({ names, notes }) {
  const hues = noteHues(names);
  const players = [1, 2, 3, 4].map((position) => ({ position, name: nameAt(names, position), hue: hues[position - 1] }));
  return {
    players,
    notes: validNotes(notes).map((n) => ({ ...players[n.position - 1], text: n.text })),
  };
}
