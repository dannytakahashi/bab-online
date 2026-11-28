/**
 * Room lines that come before the table's game log is up (main.js
 * addToGameFeedFromLegacy / flushEarlyLogLines): kept and written after the
 * log's 'Game started!', never dropped.
 *
 * Open from the draw (startDraw: the server's draw-time lines, e.g.
 * "Partners rotate: ...", "Partners this round: ..." or "Partners don't
 * rotate this game: Ed's app needs a refresh.", review 2026-11-28; before,
 * the web dropped them, "Game log not initialized") and from createUI (the
 * tutorial's auto-start notice right after it). Opening again keeps what is
 * held: createUI never wipes the draw's lines. A replay of the server's log
 * (a rejoin) brings them itself, so the caller closes it there.
 */
export const EARLY_LOG_MAX = 20;

export function createEarlyLog(max = EARLY_LOG_MAX) {
  let lines = null;
  return {
    /** Start holding lines (kept when already open). */
    open() {
      if (!lines) lines = [];
    },
    /** Forget what is held and stop holding. */
    close() {
      lines = null;
    },
    get isOpen() {
      return lines !== null;
    },
    /** Hold one line while open and not full; false: not held. */
    push(entry) {
      if (!lines || lines.length >= max) return false;
      lines.push(entry);
      return true;
    },
    /** The held lines, in order; closes. */
    take() {
      const out = lines || [];
      lines = null;
      return out;
    },
  };
}
