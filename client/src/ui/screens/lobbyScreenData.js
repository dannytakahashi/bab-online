/**
 * The game lobby screen's data from a lobby payload (lobbyCreated, and
 * lobbyReturn's lobby part: main.js onLobbyCreated / returnToReopenedLobby),
 * and the keys a later lobby event updates on the remembered lobbyReturn
 * while the score modal is up (main.js followReturnedLobby).
 *
 * Every key GameLobby.js reads from the first payload must be here: a key
 * left out renders as absent until the next lobby event (Rotate partners,
 * 2026-11-28 review: the switch read off on every lobbyCreated / Return to
 * Lobby while the option was on).
 */

/** The lobby-state keys GameLobby reads (the top level of a lobby payload). */
export const LOBBY_STATE_KEYS = Object.freeze([
  'players', 'reconnecting',
  // a family lobby (up to 8): everyone, the host, its settings, its size
  'members', 'host', 'settings', 'capacity',
  // play again: the last game's older-app players whose place is saved
  'expected',
  // Rotate partners (2026-11-28): true while the host has it on
  'rotatePartners',
  // A private lobby (2026-12-08): true while the host has it on, and for
  // the host the password in effect
  'private', 'privatePassword',
  // A renamed lobby (2026-12-08): its name now, on every event after the rename
  'renamedTo',
]);

/** The keys present only while they stand: absent from an event means none / off. */
const ABSENT_MEANS_NONE = new Set(['reconnecting', 'expected', 'rotatePartners', 'private', 'privatePassword']);
/** Of those, the ones only a payload with the family keys (`members`) speaks of. */
const FAMILY_ONLY = new Set(['rotatePartners', 'private', 'privatePassword']);

/**
 * @param {Object} data - the lobby payload
 * @param {(username: string) => boolean} [isBlocked] - a blocked sender's chat is left out
 */
export function lobbyScreenData(data, isBlocked = () => false) {
  const out = { lobbyId: data.lobbyId };
  for (const key of LOBBY_STATE_KEYS) out[key] = data[key];
  // the lobby's game mode ('gyb': Get Your Bid, three seats; absent: the base game)
  out.mode = data.mode;
  out.name = data.name;
  out.messages = (data.messages || []).filter(m => !isBlocked(m.username));
  return out;
}

/**
 * A lobby event onto the remembered lobby (`target`, mutated): each state
 * key it carries replaces the one kept; one present only while it stands
 * goes when the event lacks it. An event without the family keys (`members`)
 * says nothing of rotatePartners or the private keys, so they are kept then.
 */
export function followLobbyState(target, data) {
  for (const key of LOBBY_STATE_KEYS) {
    if (key in data) target[key] = data[key];
    else if (ABSENT_MEANS_NONE.has(key) && (!FAMILY_ONLY.has(key) || Array.isArray(data.members))) delete target[key];
  }
  return target;
}
