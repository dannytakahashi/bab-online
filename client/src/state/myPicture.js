/**
 * My own picture, for the main room header's profile button (2026-11-28).
 * Sign-in does not say it, so main.js asks for my card once (the Players
 * page's c2s playerCards with my name) on entering the main room and keeps
 * asking on later entries only while it is unknown; the own profile's reply,
 * a Players page card and a picture change update it. Kept for the page's
 * session, per account.
 */

let mine = null; // {username, profilePic, customProfilePic}
const listeners = new Set();

/** My picture fields when known for `username`, else null. */
export function myPicture(username) {
  return mine && mine.username === username ? mine : null;
}

/**
 * Remember my picture (a playerCards / profile row, or a change: fields
 * left out keep their value).
 */
export function rememberMyPicture(username, fields = {}) {
  if (typeof username !== 'string' || !username) return;
  const before = myPicture(username);
  const next = {
    username,
    profilePic: fields.profilePic !== undefined ? fields.profilePic : before?.profilePic ?? null,
    customProfilePic: fields.customProfilePic !== undefined ? fields.customProfilePic : before?.customProfilePic ?? null,
  };
  if (before && before.profilePic === next.profilePic && before.customProfilePic === next.customProfilePic) return;
  mine = next;
  for (const fn of listeners) fn(mine);
}

/** Subscribe to changes; returns the unsubscribe. */
export function onMyPictureChange(fn) {
  listeners.add(fn);
  return () => listeners.delete(fn);
}

/** Tests: forget it. */
export function _resetMyPictureForTests() {
  mine = null;
}
