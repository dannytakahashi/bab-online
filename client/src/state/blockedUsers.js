/**
 * The signed-in player's block list (usernames), as the server last sent it:
 * `signInResponse` / `restoreSessionResponse` `blockedUsers`, then every
 * `blockListUpdated`. main.js is the one writer; chat filters ask
 * `isUserBlocked`, and the own profile's Settings view lists the names
 * (ProfilePage createBlockedPlayers) and follows `onBlockedUsersChange`.
 */

const blocked = new Set();
const listeners = new Set();

function emit() {
  for (const fn of [...listeners]) {
    try {
      fn(getBlockedUsers());
    } catch (err) {
      console.warn('[Blocked] listener failed:', err?.message || err);
    }
  }
}

/** @returns {boolean} */
export function isUserBlocked(username) {
  return blocked.has(username);
}

/** The names, in the server's order. @returns {string[]} */
export function getBlockedUsers() {
  return [...blocked];
}

/** Replace the list (anything that is not a list of names = empty). */
export function setBlockedUsers(list) {
  blocked.clear();
  (Array.isArray(list) ? list : []).forEach((u) => {
    if (typeof u === 'string' && u) blocked.add(u);
  });
  emit();
}

/**
 * Tell the listeners again without a change: a refused block / unblock, so a
 * row waiting on the server's answer is usable again.
 */
export function blockedUsersSettled() {
  emit();
}

/**
 * @param {(names: string[]) => void} fn - called after every set (and settle)
 * @returns {() => void} unsubscribe
 */
export function onBlockedUsersChange(fn) {
  listeners.add(fn);
  return () => listeners.delete(fn);
}
