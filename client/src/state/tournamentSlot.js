/**
 * The tournament lobby's one main button (owner 2026-11-28, the web lobby as
 * a sibling of the main room): Ready, then Unready; for the host, once Begin
 * is allowed (the server's TournamentState.canBegin: every connected member
 * ready, or between rounds past the ready deadline), the same button is
 * Begin Tournament / Begin Next Round / Start with ready players. Pure, and
 * the same rules and words as iOS (TournamentLobbySlot.swift): phase x role x
 * ready x canBegin. The button is a fixed anchor: only its words and style
 * change, its caption sits above it and nothing is laid out below it.
 *
 * My own ready mark in the player list is a button for my flag exactly where
 * there is a slot (myMark), host and member alike, so a host whose button
 * reads Begin can still go back to not ready.
 */

/** What a press of the main button does. */
export const SLOT = { READY: 'ready', UNREADY: 'unready', BEGIN: 'begin' };

export const SLOT_COPY = {
  ready: 'Ready',
  unready: 'Unready',
  notReady: 'Not ready',
  beginTournament: 'Begin Tournament',
  beginNextRound: 'Begin Next Round',
  startWithReady: 'Start with ready players',
  readyHint: 'Marks you ready for the round',
  unreadyHint: 'Marks you not ready',
  sitOutNote: "Players who aren't ready sit this round out.",
  waitingForAll: 'Waiting for everyone to be ready',
  waitingForTheHost: 'Waiting for the host to begin',
};

export const playersWord = (n) => (n === 1 ? '1 player' : `${n} players`);

/** Disconnected members sit rounds out and never ready up: they gate nothing. */
const isConnected = (p) => p.connected !== false;

/** Every connected member ready, at least one (the server's allPlayersReady). */
export function allConnectedReady(players) {
  const connected = (players || []).filter(isConnected);
  return connected.length > 0 && connected.every((p) => p.ready);
}

/** The phases with ready marks and a slot. */
export function isReadyPhase(phase) {
  return phase === 'lobby' || phase === 'between_rounds';
}

/** The players with my own row's ready as I see it (my press shows at once, before the server's row). */
export function withMyReady(players, me, isReady) {
  return (players || []).map((p) => (p.username === me && !!p.ready !== isReady ? { ...p, ready: isReady } : p));
}

/** Past the deadline with someone not ready: Begin leaves them out. */
export function startsWithReadyOnly(phase, deadlinePassed, players) {
  return phase === 'between_rounds' && !!deadlinePassed && !allConnectedReady(players);
}

/** May the host begin (pressing Begin past the deadline puts the host in the round). */
export function canBegin(phase, deadlinePassed, players) {
  return isReadyPhase(phase) && (allConnectedReady(players) || startsWithReadyOnly(phase, deadlinePassed, players));
}

export function beginLabel(phase, deadlinePassed, players) {
  if (phase !== 'between_rounds') return SLOT_COPY.beginTournament;
  return startsWithReadyOnly(phase, deadlinePassed, players) ? SLOT_COPY.startWithReady : SLOT_COPY.beginNextRound;
}

/**
 * The slot, or null: no button (a round in play, the cut, the results, a
 * spectator, an unknown phase).
 * @param {Object} o
 * @param {string} o.phase
 * @param {boolean} o.isHost
 * @param {boolean} o.isSpectator
 * @param {boolean} o.isReady - my ready flag as shown
 * @param {boolean} o.deadlinePassed - the server's readyDeadlinePassed
 * @param {Array} o.players
 * @param {string} o.me
 * @param {string|null} [o.host] - the host's name
 * @returns {{action: string, label: string, caption: string|null}|null}
 */
export function tournamentSlot({ phase, isHost = false, isSpectator = false, isReady = false, deadlinePassed = false, players = [], me = null, host = null }) {
  if (!isReadyPhase(phase) || isSpectator) return null;
  const rows = withMyReady(players, me, isReady);
  if (isHost && canBegin(phase, deadlinePassed, rows)) {
    return {
      action: SLOT.BEGIN,
      label: beginLabel(phase, deadlinePassed, rows),
      caption: startsWithReadyOnly(phase, deadlinePassed, rows) ? SLOT_COPY.sitOutNote : null,
    };
  }
  if (!isReady) return { action: SLOT.READY, label: SLOT_COPY.ready, caption: null };
  const waiting = rows.filter((p) => isConnected(p) && !p.ready && p.username !== me).length;
  let caption;
  if (waiting > 0) caption = `Waiting for ${playersWord(waiting)} to ready up${isHost ? ', then you can begin' : ''}`;
  else if (isHost) caption = SLOT_COPY.waitingForAll; // my own row not in the list yet
  else caption = host ? `Waiting for ${host} to begin` : SLOT_COPY.waitingForTheHost;
  return { action: SLOT.UNREADY, label: SLOT_COPY.unready, caption };
}

/** My mark as a button ({label, pressed, hint}), or null (status only): exactly where there is a slot. */
export function myMark(slot, isReady) {
  if (!slot) return null;
  return {
    label: isReady ? SLOT_COPY.ready : SLOT_COPY.notReady,
    pressed: isReady,
    hint: isReady ? SLOT_COPY.unreadyHint : SLOT_COPY.readyHint,
  };
}

/**
 * A row's small status text, or null: "Disconnected", or past the ready
 * deadline a connected member who is not ready "Sitting out" (never the
 * host, who plays the round their Begin starts).
 */
export function rowStatus(player, { phase, deadlinePassed }) {
  if (!isConnected(player)) return 'Disconnected';
  if (phase === 'between_rounds' && deadlinePassed && !player.ready && !player.isCreator) return 'Sitting out';
  return null;
}
