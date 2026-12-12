/**
 * "Take back control" (owner 2026-12-11: players did not know they had to
 * TYPE /active to get their seat back from the bot): the words and rules of
 * the button under my own seat while a bot plays it, kept apart from the view
 * (ui/components/TakeBackButton.js; GameScene decides what it shows and
 * sends) so they can be tested without a table.
 *
 *  - When: my seat is bot-controlled and this socket is its owner's, i.e.
 *    GameState.isLazy (playerLazyMode for my seat, or a snapshot's viewer
 *    role 'lazyWatcher': the server's lazyBot or resignBot seat whose owner
 *    socket this is, presence connected). Those are exactly the seats the
 *    server's /active takes back (SeatState goActive: lazyBot / resignBot,
 *    connected; docs/claude/server-seats.md, "/leave, /lazy, /active" and
 *    "Rejoin as a lazy or resigned owner, and /active"): after /lazy, an AFK
 *    takeover, an idle seat replaced at a tournament table, or a rejoin onto
 *    a resigned seat. Never a /leave'd seat (gone: the table is left), a
 *    spectator, the over-the-shoulder view or a finished game.
 *  - What a press does: exactly what typing /active does, the chat line
 *    '/active' (no new c2s event). The button then waits (disabled, "Taking
 *    back…") until my seat changes (playerActiveMode / a snapshot), and comes
 *    back if nothing changed in TAKE_BACK_WAIT_MS or the server refused the
 *    line (a serverError for chatMessage). A paused table (the server's
 *    self-fence) holds the line and acknowledges it with TAKE_BACK_HELD_LINE:
 *    the button then waits, with no time limit, for the resume (my seat
 *    changes, or the thaw's refusal), a lost connection or the table's end.
 *  - The status pill says only TAKE_BACK_CAPTION; the /active command stays
 *    in the chat's command list.
 */

/** The chat line the button sends (the server's /active). */
export const TAKE_BACK_COMMAND = '/active';
/** The button's label (and its accessible name). */
export const TAKE_BACK_LABEL = 'Take back control';
/** Its label while the line waits for the server. */
export const TAKE_BACK_PENDING_LABEL = 'Taking back…';
/**
 * Its label in the status pill (the table had no spot under my seat): the
 * pill is narrow there. Its accessible name stays TAKE_BACK_LABEL.
 */
export const TAKE_BACK_SHORT_LABEL = 'Take back';
/** The status pill's words while a bot plays my seat. */
export const TAKE_BACK_CAPTION = 'A bot is playing for you.';
/** How long a press waits for my seat to change before the button is live again. */
export const TAKE_BACK_WAIT_MS = 5000;
/**
 * The server's acknowledgement of a seat command a paused table holds until
 * it resumes (a serverError for chatMessage: server/socket/seatLifecycle.js
 * HELD_LINE). Not a refusal: the /active runs at the resume.
 */
export const TAKE_BACK_HELD_LINE = 'The game is paused. This will happen when it resumes.';

/** The longest text the button shows (the layout sizes the button for it). */
export const TAKE_BACK_LONGEST = [TAKE_BACK_LABEL, TAKE_BACK_PENDING_LABEL].reduce((a, b) => (b.length > a.length ? b : a));
/**
 * Two lines (a narrow table): the most characters on a line when each label
 * breaks at its middle space ("Take back" / "control", "Taking" / "back…").
 */
export const TAKE_BACK_LONGEST_WORDS = Math.max(...[TAKE_BACK_LABEL, TAKE_BACK_PENDING_LABEL].map(longerHalf));

/** A label broken at the space nearest its middle: its longer line's length. */
function longerHalf(text) {
  let best = text.length;
  for (let i = 0; i < text.length; i++) {
    if (text[i] !== ' ') continue;
    best = Math.min(best, Math.max(i, text.length - i - 1));
  }
  return best;
}

/**
 * Does my table reserve the button's spot under my seat? A bot plays my own
 * seat and this page is its owner's (not a spectator, not a watcher).
 * @param {Object} gs - GameState (or its renderModel's viewer-shaped fields)
 */
export function takeBackSlot(gs) {
  return !!gs && !!gs.isLazy && !gs.isSpectator && !!gs.position;
}

/**
 * Is the button up: the slot, while the game runs (never once it ended:
 * the server ignores /active then).
 * @param {Object} gs - GameState
 */
export function takeBackVisible(gs) {
  if (!takeBackSlot(gs)) return false;
  return gs.phase !== 'ended' && gs.phase !== 'none' && gs.phase !== 'lobby';
}

/**
 * Was a waiting press answered by this state: the game runs and my seat is
 * mine again (not a game that ended, a table left or a spectator's view)?
 * @param {Object} gs - GameState
 */
export function takeBackAnswered(gs) {
  if (!gs || gs.isLazy || gs.isSpectator || !gs.position) return false;
  return gs.phase !== 'ended' && gs.phase !== 'none' && gs.phase !== 'lobby';
}

/**
 * The press-and-wait state of one table's button.
 *
 * @param {Object} o
 * @param {function(string): boolean} o.send - send the chat line; false when it
 *   could not go (offline: nothing waits)
 * @param {function(): void} [o.onChange] - the pending state changed (redraw)
 * @param {number} [o.waitMs]
 * @param {Function} [o.setTimer] - setTimeout
 * @param {Function} [o.clearTimer] - clearTimeout
 */
export function createTakeBack({ send, onChange = () => {}, waitMs = TAKE_BACK_WAIT_MS, setTimer = setTimeout, clearTimer = clearTimeout }) {
  let pending = false;
  let timer = null;

  const stop = () => {
    if (timer != null) clearTimer(timer);
    timer = null;
  };
  const settle = () => {
    stop();
    if (!pending) return;
    pending = false;
    onChange();
  };

  return {
    /** Is a press waiting for the server? */
    get pending() {
      return pending;
    },
    /** A press: send /active once; true when it went. */
    press() {
      if (pending) return false;
      if (send(TAKE_BACK_COMMAND) === false) return false;
      pending = true;
      stop();
      timer = setTimer(() => {
        timer = null;
        settle();
      }, waitMs);
      onChange();
      return true;
    },
    /** My seat changed (back in control, or a snapshot): nothing waits now. */
    settle,
    /** The server refused a chat line while one waited: live again. */
    refused() {
      if (pending) settle();
    },
    /**
     * The server holds the line until a paused table resumes: keep waiting,
     * with no time limit (my seat changes, the thaw refuses it, or settle /
     * reset: a lost connection, the table's end).
     */
    held() {
      if (pending) stop();
    },
    /** The table went: forget it (no redraw). */
    reset() {
      stop();
      pending = false;
    },
  };
}
