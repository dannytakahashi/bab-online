/**
 * Tournament Lobby Screen
 *
 * Lobby for tournament players to gather, chat, ready up, and view scoreboard.
 * Supports unbounded player count (unlike the 4-player GameLobby).
 * The main room's sibling (owner-approved mockup, 2026-11-28): one header
 * (Leave, the name, voice, the host's End Tournament), the players as rows
 * on the left over ONE main button (state/tournamentSlot.js), the scoreboard
 * over the chat on the right. Kit classes and tokens only
 * (styles/screens.css, item 18b); user text goes in as text.
 */

import { generateDistinctColor } from '../../utils/colors.js';
import { el, createButton, createPanel, openModal } from '../kit/index.js';
import { createTournamentScoreboard } from '../components/TournamentScoreboard.js';
import { chatLine, chatForm, setButtonVariant, appendChatLine, scrollChatToEnd, followChatOnResize, isChatAtEnd, formatChatTime, syncChildren } from './common.js';
import { addChatDivider, keepDividersFresh } from './chatDividers.js';
import { profileAvatarSrc, applyAvatarImg } from '../../utils/avatar.js';
import { SLOT, tournamentSlot, myMark, rowStatus, withMyReady, isReadyPhase } from '../../state/tournamentSlot.js';
import { LOBBY_VOICE_SLOT_ID } from './GameLobby.js';
import { renderPairings } from './tournamentPairings.js';
import { createRoundsPicker, isRoundCount, roundsLabel, DEFAULT_ROUNDS } from '../components/RoundsPicker.js';
import { PLAYER_CARDS_MAX, PLAYER_CARDS_DEBOUNCE_MS, PLAYER_CARDS_RETRY_MS } from './PlayerSearchPage.js';
import { createCutView } from '../cut/CutForABuck.js';
import { getCutState } from '../cut/cutStore.js';
import { STAGE as CUT_STAGE } from '../../state/cutForABuck.js';
import { createFinalResultsCard } from '../components/FinalResultsCard.js';
import { CHOICE, CHOICE_EVENT, stillOffers, confirmWords, confirmMessage, otherMembers } from './tournamentConfirm.js';

/**
 * Module state
 */
let tournamentUserColors = {};
let currentTournamentId = null;
let isPlayerReady = false;
/**
 * My press the server's row does not show yet (true / false), or null: until
 * it does, an older tournamentReadyUpdate never flips my flag back.
 */
let pendingReady = null;
/** Begin was pressed: no second press until the lobby changes. */
let beginSent = false;
/** Stops the chat's midnight relabel. */
let stopDividers = null;
/** The lobby's socket, for controls built after the first render. */
let lobbySocket = null;
/** My username. */
let lobbyUsername = null;
/** Players as the server last sent them. */
let lobbyPlayers = [];
/**
 * Between rounds, past the server's ready deadline (readyDeadlinePassed):
 * Begin starts with the ready members and the others sit the round out.
 */
let readyDeadlinePassed = false;
/** The rounds' pairings as the server last sent them (2026-11-25), and whether I only watch. */
let lobbyPairings = [];
let lobbySpectator = false;
/** The scoreboard as last drawn (the columns follow totalRounds). */
let lobbyScoreboard = [];
/** The host's Rounds picker while it is shown (lobby phase only). */
let roundsPicker = null;
/** Cut for a buck's view while the cut runs (phase 'cut'; ui/cut/CutForABuck.js). */
let cutView = null;
/** The page's hooks (main.js configureTournamentLobby). */
const hooks = { onReturnToMainRoom: null, onViewProfile: null };
/** The intro plays only when at least this much of the gather is left (ms). */
const INTRO_MIN_LEFT_MS = 3000;

/**
 * The page's hooks: Return to Main Room in the final lobby (main.js routes
 * it as the results modal's Return did) and a player's profile.
 */
export function configureTournamentLobby({ onReturnToMainRoom = null, onViewProfile = null } = {}) {
  hooks.onReturnToMainRoom = onReturnToMainRoom;
  hooks.onViewProfile = onViewProfile;
}

/**
 * The header's round line: "Round 2 of 3" once begun, else "Waiting to
 * start · 3 rounds" (the host's pick, 2026-11-25).
 */
function roundLine(currentRound, totalRounds) {
  if (currentPhase === 'cut') return 'Cut for a buck';
  if (currentPhase === 'complete') return 'Final results';
  return currentRound > 0 ? `Round ${currentRound} of ${totalRounds}` : `Waiting to start · ${roundsLabel(totalRounds)}`;
}

/** The host's name (the server's isCreator row). */
function hostName() {
  return lobbyPlayers.find((p) => p.isCreator)?.username || null;
}

/** Do I hold the host role (never a spectator)? */
function iAmHost() {
  return !lobbySpectator && document.getElementById('tournamentLobbyContainer')?.dataset.isCreator === 'true';
}

/** The main button as it stands (state/tournamentSlot.js), or null. */
function slotNow() {
  return tournamentSlot({
    phase: currentPhase,
    isHost: iAmHost(),
    isSpectator: lobbySpectator,
    isReady: isPlayerReady,
    deadlinePassed: readyDeadlinePassed,
    players: lobbyPlayers,
    me: lobbyUsername,
    host: hostName(),
  });
}

/** My ready flag, from the main button or my own row's mark. */
function setMyReady(ready) {
  // (the emit gate refused it, offline: the flag stays)
  if (lobbySocket?.emit(ready ? 'tournamentReady' : 'tournamentUnready') === false) return;
  isPlayerReady = ready;
  pendingReady = ready;
  beginSent = false;
  syncLobby();
}

/** Follow the server's word on my ready flag, unless my own press is on its way. */
function adoptMyReady(players) {
  const mine = players?.find((p) => p.username === lobbyUsername);
  if (!mine) return;
  if (pendingReady !== null && !!mine.ready !== pendingReady) return;
  pendingReady = null;
  isPlayerReady = !!mine.ready;
}

/** A press of the main button. */
function pressSlot(event) {
  const slot = slotNow();
  if (!slot) return;
  if (slot.action !== SLOT.BEGIN) {
    setMyReady(slot.action === SLOT.READY);
    return;
  }
  // the second click of a double-click on Ready must not begin the
  // tournament where the last Ready turned the button into Begin
  if (beginSent || event?.detail > 1) return;
  beginSent = true;
  // currentPhase tracks the latest server state (set on lobby render
  // and by setTournamentPhase) — round 1 starts from 'lobby', later
  // rounds from 'between_rounds'
  lobbySocket?.emit(currentPhase === 'between_rounds' ? 'beginNextRound' : 'beginTournament');
  syncSlot();
}

/** The main button and the caption above it; the button itself never changes place or size. */
function syncSlot() {
  const foot = document.getElementById('tournamentButtonRow');
  const btn = document.getElementById('tournamentMainBtn');
  if (!foot || !btn) return;
  const slot = slotNow();
  foot.hidden = !slot;
  if (!slot) return;
  const caption = document.getElementById('tournamentCaption');
  if (caption.textContent !== (slot.caption || '')) caption.textContent = slot.caption || '';
  if (btn.textContent !== slot.label) btn.textContent = slot.label;
  btn.dataset.action = slot.action;
  const begin = slot.action === SLOT.BEGIN;
  setButtonVariant(btn, slot.action === SLOT.UNREADY ? 'secondary' : 'primary');
  btn.classList.toggle('is-begin', begin);
  btn.disabled = begin && beginSent;
}

/** The header's buttons: Leave / Stop Watching, End Tournament, Main Room (same rules as their confirms). */
function syncHeader() {
  const container = document.getElementById('tournamentLobbyContainer');
  const end = container?.querySelector('.tournament-header-end');
  if (!end) return;
  const leave = document.getElementById('tournamentLeaveBtn');
  const over = currentPhase === 'complete';
  // (the cut's view has its own Leave)
  leave.hidden = over || !!cutView;
  let back = document.getElementById('tournamentReturnBtn');
  if (over && !back) {
    back = createButton({ label: 'Main Room', variant: 'ghost', className: 'tournament-back', onClick: () => hooks.onReturnToMainRoom?.() });
    back.id = 'tournamentReturnBtn';
    leave.after(back);
  }
  // End Tournament (owner 2026-11-26, iOS's word; the event stays
  // cancelTournament) asks first: openTournamentConfirm
  let endBtn = document.getElementById('tournamentCancelBtn');
  const offersEnd = stillOffers(CHOICE.END, choiceState());
  if (offersEnd && !endBtn) {
    endBtn = createButton({ label: 'End Tournament', variant: 'danger', className: 'tournament-end', onClick: () => openTournamentConfirm(CHOICE.END) });
    endBtn.id = 'tournamentCancelBtn';
    end.appendChild(endBtn);
  } else if (!offersEnd) {
    endBtn?.remove();
  }
}

/** The host's Rounds picker: there for the host in the lobby phase, gone otherwise. */
function syncRoundsPicker() {
  if (currentPhase === 'lobby' && iAmHost()) addRoundsPicker(lobbySocket);
  else removeRoundsPicker();
}

/** Everything that follows the role, the phase and the ready flags, in place. */
function syncLobby() {
  syncHeader();
  syncRoundsPicker();
  drawPlayers();
  syncSlot();
}

/**
 * Am I the host: the creator the server named (creatorUsername, or
 * tournamentPlayerLeft's newCreator) or my players[] entry's isCreator.
 */
function isHost(players, username, creatorUsername) {
  if (creatorUsername && creatorUsername === username) return true;
  return !!players?.some((p) => p.username === username && p.isCreator);
}

/**
 * The host's Rounds picker (1 to 5), on top of the left column, in the lobby
 * phase only; it follows host hand-offs like Begin and End. A pick is sent at
 * once (setTournamentRounds) and shown at once; the server's
 * tournamentSettingsUpdated confirms it for everyone.
 */
function addRoundsPicker(socket) {
  if (roundsPicker || currentPhase !== 'lobby') return;
  const roster = document.getElementById('tournamentRoster');
  if (!roster) return;
  roundsPicker = createRoundsPicker({
    value: rounds.totalRounds,
    onChange: (n) => {
      socket?.emit('setTournamentRounds', { totalRounds: n });
      setTournamentTotalRounds(n);
    },
  });
  roster.before(roundsPicker.element);
}

function removeRoundsPicker() {
  roundsPicker?.element.remove();
  roundsPicker = null;
}

const VOICE_FULL_ID = 'tournamentVoiceFull';

/**
 * The over-cap notice (2026-11-25; s2c tournamentVoiceStatus): this member
 * waits in line for the tournament's full voice room (`cap` people, the
 * server's TOURNAMENT_VOICE_MAX), shown beside the voice slot; null clears
 * it (let in, or the screen left). A redraw of the lobby keeps it.
 * @param {number|null} cap
 */
export function setTournamentVoiceFull(cap) {
  const end = document.querySelector('#tournamentLobbyContainer .tournament-header-end');
  let note = document.getElementById(VOICE_FULL_ID);
  if (cap === null || cap === undefined || !end) {
    note?.remove();
    return;
  }
  if (!note) {
    note = el('div', { className: 'screen-subtitle tournament-voice-full', attrs: { id: VOICE_FULL_ID, role: 'status' } });
    end.insertBefore(note, end.querySelector(`#${LOBBY_VOICE_SLOT_ID}`));
  }
  note.textContent = Number.isInteger(cap) && cap > 0 ? `Voice is full (${cap} people)` : 'Voice is full';
  note.title = "You'll join voice when someone leaves it.";
}

/**
 * Show the tournament lobby screen.
 *
 * @param {Object} data - Tournament state from server
 * @param {Object} socket - Socket instance
 * @param {string} username - Current player's username
 */
export function showTournamentLobby(data, socket, username) {
  console.log('Showing tournament lobby...', data);

  // Tournament voice (2026-11-24) runs on across a re-render (every
  // tournamentJoined draws the lobby again): its buttons move to the new header
  const oldLobby = document.getElementById('tournamentLobbyContainer');
  const voiceButtons = oldLobby ? [...(oldLobby.querySelector(`#${LOBBY_VOICE_SLOT_ID}`)?.children || [])] : [];
  // and so does the over-cap notice (still waiting in line)
  const voiceFullNote = oldLobby?.querySelector(`#${VOICE_FULL_ID}`) || null;
  // and so does a chat draft (the same tournament's)
  const oldInput = currentTournamentId === data.tournamentId ? oldLobby?.querySelector('#tournamentChatInput') : null;
  const draft = oldInput?.value || '';
  const wasTyping = !!oldInput && document.activeElement === oldInput;

  // Remove any existing tournament lobby (this resets module state, so the
  // server-provided phase must be applied afterwards — otherwise Begin
  // emits beginTournament instead of beginNextRound after round 1)
  removeTournamentLobby();

  currentTournamentId = data.tournamentId;
  lobbySocket = socket;
  lobbyUsername = username;
  lobbyPlayers = data.players || [];
  isPlayerReady = !!lobbyPlayers.find((p) => p.username === username)?.ready;
  currentPhase = data.phase || 'lobby';
  readyDeadlinePassed = data.readyDeadlinePassed === true;
  rounds = { currentRound: data.currentRound || 0, totalRounds: isRoundCount(data.totalRounds) ? data.totalRounds : DEFAULT_ROUNDS };
  lobbyScoreboard = data.scoreboard || [];

  const isSpectator = data.isSpectator || false;
  const isCreator = isHost(data.players, username, data.creatorUsername);
  lobbySpectator = isSpectator;
  lobbyPairings = Array.isArray(data.pairings) ? data.pairings : [];

  const container = createPanel({ elevation: 3, className: 'screen screen--full screen--tournament' });
  container.id = 'tournamentLobbyContainer';
  container.dataset.isCreator = String(isCreator);

  // Header: Leave (players) / Stop Watching (spectators, iOS's word), which
  // ask first; the name over the round; then voice and the host's End
  const leaveChoice = isSpectator ? CHOICE.STOP_WATCHING : CHOICE.LEAVE;
  const leaveBtn = createButton({
    label: isSpectator ? 'Stop Watching' : 'Leave',
    variant: 'ghost',
    className: 'tournament-back',
    onClick: () => openTournamentConfirm(leaveChoice),
  });
  leaveBtn.id = 'tournamentLeaveBtn';
  const roundIndicator = el('div', {
    className: 'screen-subtitle',
    attrs: { id: 'tournamentRoundIndicator' },
    text: roundLine(rounds.currentRound, rounds.totalRounds),
  });
  // The voice slot (VoiceChatUI.js puts the mute and microphone buttons in
  // it while the tournament's voice runs), in the header, clear of the
  // chat's Send in the window's bottom-right corner (as the game lobby's)
  const voiceSlot = el('div', { className: 'lobby-voice', attrs: { id: LOBBY_VOICE_SLOT_ID, role: 'group', 'aria-label': 'Voice chat' } });
  voiceSlot.append(...voiceButtons);
  container.appendChild(el('header', {
    className: 'screen-header',
    children: [
      leaveBtn,
      el('div', {
        className: 'tournament-heading',
        children: [el('h1', { className: 'screen-title', attrs: { title: data.name || 'Tournament' }, text: data.name || 'Tournament' }), roundIndicator],
      }),
      el('div', { className: 'tournament-header-end', children: [...(voiceFullNote ? [voiceFullNote] : []), voiceSlot] }),
    ],
  }));

  // The window's two columns (styles/screens.css .screen--full): the
  // host's Rounds, the round's tables, the players and the pairings on the
  // left over the one main button; the scoreboard over the tournament chat
  // on the right. Reading and focus order follow it.
  const mainColumn = el('section', { className: 'screen-main', attrs: { 'aria-label': 'Players' } });

  // What grows scrolls here, above the main button
  const roster = el('div', { className: 'tournament-roster', attrs: { id: 'tournamentRoster' } });

  // The round's tables (visible during round_active)
  const activeGamesContainer = el('section', { className: 'room-group tournament-games', attrs: { id: 'tournamentActiveGames', 'aria-label': 'Active games' } });
  updateActiveGames(activeGamesContainer, data.activeGames || [], socket);
  roster.appendChild(activeGamesContainer);

  const playersDiv = el('section', {
    className: 'room-group tournament-players',
    attrs: { id: 'tournamentPlayersList', 'aria-labelledby': 'tournamentPlayersTitle' },
    children: [
      el('h2', { className: 'room-group__title', attrs: { id: 'tournamentPlayersTitle' } }),
      el('ul', { className: 'room-rows' }),
    ],
  });
  roster.appendChild(playersDiv);

  // The round's pairings and "Partners so far" (shown openly, owner
  // 2026-11-25; hidden until a table has two members), beside the players
  const pairingsContainer = el('section', { className: 'tournament-pairings', attrs: { id: 'tournamentPairings', 'aria-label': 'Pairings' } });
  renderPairings(pairingsContainer, { pairings: lobbyPairings, me: username, spectator: isSpectator });
  roster.appendChild(pairingsContainer);
  mainColumn.appendChild(roster);

  // The caption, then the main button: nothing is ever laid out below it
  if (!isSpectator) {
    const mainBtn = createButton({ label: '', variant: 'primary', className: 'tournament-main-btn', onClick: pressSlot });
    mainBtn.id = 'tournamentMainBtn';
    mainColumn.appendChild(el('div', {
      className: 'tournament-foot',
      attrs: { id: 'tournamentButtonRow' },
      children: [el('p', { className: 'tournament-caption', attrs: { id: 'tournamentCaption', role: 'status' } }), mainBtn],
    }));
  }
  container.appendChild(mainColumn);

  // Right column - the scoreboard, then the tournament chat
  const chatPanel = el('section', { className: 'screen-chat', attrs: { 'aria-label': 'Scoreboard and chat' } });
  chatPanel.appendChild(el('section', {
    className: 'tournament-scores',
    attrs: { id: 'tournamentScores', 'aria-labelledby': 'tournamentScoresTitle' },
    children: [
      el('h2', { className: 'tournament-scores__title', attrs: { id: 'tournamentScoresTitle' }, text: 'Scoreboard' }),
      el('div', { className: 'tournament-scoreboard-wrap', attrs: { id: 'tournamentScoreboardContainer' }, children: [drawScoreboard()] }),
    ],
  }));
  chatPanel.appendChild(el('h2', { className: 'room-chat__title', text: 'Chat' }));
  const chatArea = el('div', { className: 'chat-log', attrs: { id: 'tournamentChatArea', role: 'log', 'aria-live': 'polite', 'aria-label': 'Messages' } });

  // Add existing messages
  if (data.messages) {
    data.messages.forEach((msg) => colorFor(msg.username));
    data.messages.forEach((msg) => {
      appendChatMessage(chatArea, msg.username, msg.message, msg.isSpectator, msg.system === true, msg.timestamp);
    });
  }
  chatPanel.appendChild(chatArea);

  const { row: chatInputRow, input: chatInput } = chatForm({
    inputId: 'tournamentChatInput',
    label: 'Message the tournament',
    onSend: (message) => socket.emit('tournamentChat', { message }),
  });
  chatInput.value = draft;
  chatPanel.appendChild(chatInputRow);

  container.appendChild(chatPanel);
  document.body.appendChild(container);
  syncLobby();
  if (wasTyping) chatInput.focus({ preventScroll: true });
  // Open on the newest message and stay there through resizes
  scrollChatToEnd(chatArea);
  followChatOnResize(chatArea);
  stopDividers = keepDividersFresh(chatArea);

  // Store phase for the styles and the tests
  container.dataset.phase = data.phase;

  // Cut for a buck (2026-11-25): the cut in place of the players, and the
  // complete phase's final results (no results modal on this client)
  if (currentPhase === 'cut' && getCutState()) {
    const st = getCutState();
    enterCut({ intro: st.stage === CUT_STAGE.GATHER && st.endsAt != null && st.endsAt - Date.now() > INTRO_MIN_LEFT_MS });
  } else if (currentPhase === 'complete') {
    showTournamentFinal({ scoreboard: lobbyScoreboard, winners: data.winners, cut: data.cutForABuck ?? null, totalRounds: rounds.totalRounds });
  }
}

/** The lobby's main column. */
function mainColumnOf() {
  return document.querySelector('#tournamentLobbyContainer > .screen-main');
}

/** The right column's scoreboard: not during the cut, nor over the final results (whose card has it). */
function showScores(on) {
  const scores = document.getElementById('tournamentScores');
  if (scores) scores.hidden = !on;
}

/** The scoreboard as the lobby draws it: no rank column (the rows are sorted), my row marked. */
function drawScoreboard() {
  return createTournamentScoreboard(lobbyScoreboard, rounds.currentRound, rounds.totalRounds, { rank: false, me: lobbyUsername });
}

/**
 * Cut for a buck starts (or is under way) on this screen: its view takes
 * the main column (the header with voice and the chat stay); the controls
 * go (no Ready, Begin or Cancel during the gather and the cut).
 */
function enterCut({ intro = false } = {}) {
  const main = mainColumnOf();
  const state = getCutState();
  if (!main || !state) return;
  currentPhase = 'cut';
  const container = document.getElementById('tournamentLobbyContainer');
  if (container) container.dataset.phase = 'cut';
  removeRoundsPicker();
  if (!cutView) {
    cutView = createCutView({
      me: lobbyUsername,
      spectator: lobbySpectator,
      socket: lobbySocket,
      players: lobbyPlayers,
      onViewProfile: hooks.onViewProfile,
      // the cut's Leave / Stop Watching asks first, as the lobby's
      onLeave: () => openTournamentConfirm(lobbySpectator ? CHOICE.STOP_WATCHING : CHOICE.LEAVE),
    });
    main.replaceChildren(cutView.element);
    main.classList.add('has-cut');
  }
  showScores(false);
  syncHeader();
  updateTournamentRoundIndicator(rounds.currentRound, rounds.totalRounds);
  cutView.update(state, { intro });
  // End is not offered in the cut (Leave is, in the cut's view)
  syncTournamentConfirm();
}

/**
 * A cut event came in (main.js, after cutStore took it): the view follows;
 * the cut's start on this screen brings the view in with its intro.
 * @param {string} type - the store's change ('start', 'round', ...)
 */
export function syncTournamentCut(type) {
  if (!document.getElementById('tournamentLobbyContainer')) return;
  const state = getCutState();
  if (!state) return;
  if (!cutView) enterCut({ intro: type === 'start' });
  else cutView.update(state);
}

/** A voice peer talking (by username): the ring's speaking ring. */
export function setTournamentCutTalking(username, on) {
  cutView?.setTalking(username, on);
}

/**
 * Is the lobby on screen showing a finished tournament (the complete
 * phase's final results)? A host hand-off then changes nothing anyone can
 * do: main.js says nothing about it.
 */
export function isTournamentFinished() {
  return currentPhase === 'complete' && !!document.getElementById('tournamentLobbyContainer');
}

/** Is the cut's view up (sound plays there: main.js). */
export function isTournamentCutShowing() {
  return !!cutView && cutView.element.isConnected;
}

/**
 * The tournament is over (tournamentComplete, or tournamentJoined in the
 * complete phase): the lobby shows the final results in place of the
 * standings: the score winners, the Cut for a buck winner, the players with
 * their chips and the final scoreboard; Ready, Begin and End are gone and
 * the header's Leave reads "Main Room". The chat and voice stay.
 */
export function showTournamentFinal({ scoreboard = lobbyScoreboard, winners = [], cut = null, totalRounds = rounds.totalRounds } = {}) {
  const main = mainColumnOf();
  if (!main) return;
  currentPhase = 'complete';
  const container = document.getElementById('tournamentLobbyContainer');
  if (container) container.dataset.phase = 'complete';
  if (Array.isArray(scoreboard)) lobbyScoreboard = scoreboard;
  cutView?.destroy();
  cutView = null;
  removeRoundsPicker();
  main.classList.remove('has-cut');
  const card = createFinalResultsCard({ scoreboard: lobbyScoreboard, winners, cut, totalRounds, me: lobbyUsername });
  const note = el('p', { className: 'muted-note final-results__note', text: 'This lobby stays open for about 10 minutes' });
  main.replaceChildren(card, note);
  // the card has the final scoreboard: the right column is the chat's
  showScores(false);
  syncHeader();
  updateTournamentRoundIndicator(rounds.currentRound, totalRounds);
  // nothing to leave or end once it is over
  syncTournamentConfirm();
}

// Track current phase at module level for begin button handler
let currentPhase = 'lobby';
/** The round the scoreboard shows (an update without one keeps it). */
let rounds = { currentRound: 0, totalRounds: DEFAULT_ROUNDS };

function colorFor(username) {
  if (!tournamentUserColors[username]) {
    tournamentUserColors[username] = generateDistinctColor(username, Object.values(tournamentUserColors));
  }
  return tournamentUserColors[username];
}

// ---------- the members' pictures (c2s playerCards, as the Players page) ----------

/** username -> {profilePic, customProfilePic}; kept, so a redraw shows them at once. */
const pictures = new Map();
/** The names asked for since the lobby was drawn (each once), and answered. */
let picturesAsked = new Set();
let picturesRetried = false;
let picturesTimer = null;

function askForPictures(delay = PLAYER_CARDS_DEBOUNCE_MS) {
  if (picturesTimer) return;
  picturesTimer = setTimeout(() => {
    picturesTimer = null;
    if (!lobbySocket) return;
    const names = lobbyPlayers.map((p) => p.username).filter((u) => u && !picturesAsked.has(u));
    for (let i = 0; i < names.length; i += PLAYER_CARDS_MAX) {
      const usernames = names.slice(i, i + PLAYER_CARDS_MAX);
      usernames.forEach((u) => picturesAsked.add(u));
      lobbySocket.emit('playerCards', { usernames });
    }
  }, delay);
}

/** A playerCardsResponse (main.js): the lobby's rows get their pictures in place. */
export function updateTournamentCards(players) {
  if (!Array.isArray(players) || !lobbySocket) return;
  for (const p of players) {
    if (typeof p?.username === 'string' && p.username) pictures.set(p.username, { profilePic: p.profilePic, customProfilePic: p.customProfilePic ?? null });
  }
  for (const row of document.querySelectorAll('#tournamentPlayersList .player-row')) drawPicture(row);
}

/** A playerCards refused (the rate limit): the missing names once more after the server's window. */
export function tournamentCardsRefused() {
  if (!lobbySocket || picturesRetried) return;
  picturesRetried = true;
  clearTimeout(picturesTimer);
  picturesTimer = null;
  picturesAsked = new Set([...picturesAsked].filter((u) => pictures.has(u)));
  askForPictures(PLAYER_CARDS_RETRY_MS);
}

/** A row's picture once known, else the initial. */
function drawPicture(row) {
  const slot = row.querySelector('.player-row__avatar');
  const { username } = row.dataset;
  const pic = pictures.get(username);
  if (!pic) {
    if (!slot.firstChild) slot.appendChild(el('span', { className: 'profile-btn__initial', text: [...username][0]?.toUpperCase() || '' }));
    return;
  }
  let img = slot.querySelector('img');
  if (!img) {
    img = el('img', { attrs: { alt: '' } });
    slot.replaceChildren(img);
  }
  applyAvatarImg(img, profileAvatarSrc(pic, 'assets/default_avatar.png'), { lazy: true, fallback: 'assets/default_avatar.png' });
}

// ---------- the players ----------

function createPlayerRow(username) {
  const mine = !!username && username === lobbyUsername && !lobbySpectator;
  const row = el('li', {
    className: `room-row player-row${mine ? ' is-me' : ''}`,
    dataset: { username },
    children: [
      el('span', { className: 'player-row__avatar', attrs: { 'aria-hidden': 'true' } }),
      el('div', {
        className: 'room-row__text player-row__text',
        children: [
          el('span', { className: 'room-row__name player-row__name', attrs: { title: username }, text: username }),
          ...(mine ? [el('span', { className: 'player-row__you', text: '(you)' })] : []),
        ],
      }),
    ],
  });
  drawPicture(row);
  return row;
}

/** Add, change or remove one optional part of a row in place. */
function syncPart(parent, selector, value, create, before = null) {
  let node = parent.querySelector(selector);
  if (value == null) {
    node?.remove();
    return;
  }
  if (!node) {
    node = create();
    parent.insertBefore(node, before);
  }
  if (node.textContent !== value) node.textContent = value;
}

/** A row's ready mark: my own a button where the slot allows, everyone else's status only. */
function syncMark(row, ready, mark) {
  let node = row.querySelector('.ready-mark');
  if (!isReadyPhase(currentPhase)) {
    node?.remove();
    return;
  }
  const tag = mark ? 'BUTTON' : 'SPAN';
  if (node && node.tagName !== tag) {
    node.remove();
    node = null;
  }
  if (!node) {
    node = el(mark ? 'button' : 'span', { className: 'ready-mark', attrs: mark ? { type: 'button', id: 'tournamentMyReady' } : {} });
    if (mark) node.addEventListener('click', () => setMyReady(!isPlayerReady));
    else node.appendChild(el('span', { className: 'visually-hidden' }));
    row.appendChild(node);
  }
  node.classList.toggle('is-ready', ready);
  if (mark) {
    node.setAttribute('aria-label', mark.label);
    node.setAttribute('aria-pressed', String(mark.pressed));
    node.title = mark.hint;
  } else {
    const word = ready ? 'Ready' : 'Not ready';
    if (node.textContent !== word) node.firstChild.textContent = word;
  }
}

/**
 * The players, in place: a row still there keeps its element, so an update
 * takes neither the focus nor the scroll position.
 */
function drawPlayers() {
  const section = document.getElementById('tournamentPlayersList');
  if (!section) return;
  const title = section.querySelector('.room-group__title');
  const heading = `Players · ${lobbyPlayers.length}`;
  if (title.textContent !== heading) title.textContent = heading;
  const list = section.querySelector('.room-rows');
  const known = new Map([...list.children].map((row) => [row.dataset.username, row]));
  const slot = slotNow();
  // my own row as I see it, everyone else's as the server last sent it
  const players = lobbySpectator || !slot ? lobbyPlayers : withMyReady(lobbyPlayers, lobbyUsername, isPlayerReady);
  syncChildren(list, players.map((player) => {
    const row = known.get(player.username) || createPlayerRow(player.username);
    const text = row.querySelector('.player-row__text');
    syncPart(text, '.player-row__host', player.isCreator ? 'Host' : null, () => el('span', { className: 'player-row__host' }));
    syncPart(row, '.player-row__status', rowStatus(player, { phase: currentPhase, deadlinePassed: readyDeadlinePassed }),
      () => el('span', { className: 'player-row__status' }), row.querySelector('.ready-mark'));
    syncMark(row, !!player.ready, row.classList.contains('is-me') ? myMark(slot, !!player.ready) : null);
    return row;
  }));
  if (lobbyPlayers.some((p) => p.username && !picturesAsked.has(p.username))) askForPictures();
}

/**
 * Update the active games panel.
 */
function updateActiveGames(container, activeGames, socket) {
  if (!container) {
    container = document.getElementById('tournamentActiveGames');
  }
  if (!container) return;

  // only the tables still playing: a round's finished tables left an empty
  // "Active Games" box between rounds
  const live = (activeGames || []).filter((game) => game?.status === 'active');
  container.hidden = live.length === 0;
  if (live.length === 0) {
    container.replaceChildren();
    return;
  }

  let list = container.querySelector('.room-rows');
  if (!list) {
    list = el('ul', { className: 'room-rows' });
    container.replaceChildren(el('h2', { className: 'room-group__title', text: 'Active Games' }), list);
  }
  const known = new Map([...list.children].map((row) => [row.dataset.gameId, row]));
  syncChildren(list, live.map((game) => {
    let row = known.get(String(game.gameId));
    if (!row) {
      row = el('li', {
        className: 'room-row game-row',
        dataset: { gameId: String(game.gameId) },
        children: [
          el('span', { className: 'room-row__text game-row__info' }),
          createButton({
            label: 'Watch',
            variant: 'secondary',
            className: 'room-row__action',
            onClick: () => socket.emit('spectateTournamentGame', { gameId: game.gameId }),
          }),
        ],
      });
    }
    const bots = game.botCount > 0 ? ` +${game.botCount} bot${game.botCount > 1 ? 's' : ''}` : '';
    const info = `${game.humanPlayers.join(', ')}${bots}`;
    const node = row.querySelector('.game-row__info');
    if (node.textContent !== info) node.textContent = info;
    row.querySelector('button').setAttribute('aria-label', `Watch ${info}`);
    return row;
  }));
}

/**
 * Append a chat message to the chat area.
 */
function appendChatMessage(chatArea, username, message, isSpectator, isSystem = false, timestamp = null) {
  if (!chatArea) {
    chatArea = document.getElementById('tournamentChatArea');
  }
  if (!chatArea) return;

  // Follows the newest message unless the reader scrolled up
  // A notice is styled by the server's flag, never by the name "System"
  // (a player may hold that name from before it was reserved)
  const line = isSystem
    ? chatLine({ username, message, isSystem: true })
    : chatLine({ username, message, color: colorFor(username), isSpectator: !!isSpectator, quietColon: true });
  if (timestamp) line.title = formatChatTime(timestamp);
  // the time is the divider's (chatDividers.js), as in the main room
  const atEnd = isChatAtEnd(chatArea);
  addChatDivider(chatArea, timestamp);
  appendChatLine(chatArea, line);
  if (atEnd) scrollChatToEnd(chatArea);
}

/**
 * Add a chat message to the tournament lobby. isSystem: the line's
 * `system: true` (a server notice).
 */
export function addTournamentChatMessage(username, message, isSpectator, isSystem = false, timestamp = null) {
  appendChatMessage(null, username, message, isSpectator, isSystem, timestamp);
}

/**
 * Update the tournament player list from external event. newCreator is
 * tournamentPlayerLeft's: the host left and the role passed on.
 */
export function updateTournamentPlayers(players, currentUsername, newCreator = null) {
  const lobbyContainer = document.getElementById('tournamentLobbyContainer');
  const isCreator = lobbyContainer?.dataset?.isCreator === 'true';
  if (players) lobbyPlayers = players;
  // Promoted: only the host's socket may begin or cancel, so without the
  // controls the tournament would be stuck until a reload.
  // Spectators are never the host. The flag follows the role even where
  // the controls are gone (the cut's view): Leave's words say so.
  if (!isCreator && lobbyContainer && !lobbySpectator && isHost(players, currentUsername, newCreator)) {
    lobbyContainer.dataset.isCreator = 'true';
  } else if (isCreator && lobbyContainer && someoneElseHosts(players, currentUsername, newCreator)) {
    // An idle host loses the role while still here (server hand-off,
    // 2026-11-15); a dropped one comes back through a full render
    lobbyContainer.dataset.isCreator = 'false';
  }
  if (!lobbySpectator) adoptMyReady(players);
  beginSent = false;
  syncLobby();
  if (players) cutView?.setPlayers(players);
  // a host hand-off drops an open End; a Leave's words follow who is here
  syncTournamentConfirm();
}

/** The server named another host (newCreator, or another isCreator entry). */
function someoneElseHosts(players, username, newCreator) {
  if (newCreator) return newCreator !== username;
  return !!players?.some((p) => p.isCreator && p.username !== username);
}

/**
 * tournamentReadyUpdate / tournamentJoined's readyDeadlinePassed: Begin may
 * start with the ready members (only sent between rounds).
 */
export function setReadyDeadlinePassed(passed) {
  readyDeadlinePassed = passed === true;
  beginSent = false;
  syncLobby();
}

/**
 * Update scoreboard from external event.
 */
export function updateTournamentScoreboardUI(scoreboard, currentRound = rounds.currentRound, totalRounds = rounds.totalRounds) {
  rounds = { currentRound, totalRounds };
  lobbyScoreboard = scoreboard || [];
  const container = document.getElementById('tournamentScoreboardContainer');
  if (!container) return;
  container.replaceChildren(drawScoreboard());
}

/**
 * The rounds' pairings from a tournament event (tournamentRoundStart /
 * GameComplete / RoundComplete / Complete `pairings`).
 */
export function updateTournamentPairings(pairings) {
  if (!Array.isArray(pairings)) return;
  lobbyPairings = pairings;
  renderPairings(document.getElementById('tournamentPairings'), { pairings, me: lobbyUsername, spectator: lobbySpectator });
}

/**
 * Update round indicator.
 */
export function updateTournamentRoundIndicator(currentRound, totalRounds) {
  rounds = { currentRound, totalRounds };
  const indicator = document.getElementById('tournamentRoundIndicator');
  if (indicator) {
    indicator.textContent = roundLine(currentRound, totalRounds);
  }
}

/**
 * The host's round count (tournamentSettingsUpdated, or my own pick): the
 * round line, the scoreboard's columns and the picker follow it.
 */
export function setTournamentTotalRounds(totalRounds) {
  if (!isRoundCount(totalRounds)) return;
  updateTournamentRoundIndicator(rounds.currentRound, totalRounds);
  updateTournamentScoreboardUI(lobbyScoreboard, rounds.currentRound, totalRounds);
  roundsPicker?.setValue(totalRounds);
}

/** The round count the lobby shows (the results modal's columns). */
export function getTournamentTotalRounds() {
  return rounds.totalRounds;
}

/**
 * Update active games list from external event.
 */
export function updateTournamentActiveGames(activeGames, socket) {
  updateActiveGames(null, activeGames, socket);
}

/**
 * Set the phase state (the main button, the marks and the header follow it).
 */
export function setTournamentPhase(phase) {
  currentPhase = phase;
  // A new between-rounds wait starts its own deadline
  readyDeadlinePassed = false;
  const lobbyContainer = document.getElementById('tournamentLobbyContainer');
  if (lobbyContainer) {
    lobbyContainer.dataset.phase = phase;
  }

  // a round starts or ends with nobody ready (the server clears the flags)
  beginSent = false;
  pendingReady = null;
  isPlayerReady = false;
  if (phase === 'between_rounds') lobbyPlayers = lobbyPlayers.map((p) => (p.ready ? { ...p, ready: false } : p));
  // (the Rounds picker goes: the count is fixed once the tournament begins)
  syncLobby();
  syncTournamentConfirm();
}

/**
 * Remove the tournament lobby screen.
 */
export function removeTournamentLobby() {
  cutView?.destroy();
  cutView = null;
  const lobby = document.getElementById('tournamentLobbyContainer');
  if (lobby) lobby.remove();
  // the screen went (the tournament cancelled, left, a table, a redraw):
  // an open confirm goes with it, as if kept
  closeTournamentConfirm();
  stopDividers?.();
  stopDividers = null;
  clearTimeout(picturesTimer);
  picturesTimer = null;
  picturesAsked = new Set();
  picturesRetried = false;
  currentTournamentId = null;
  isPlayerReady = false;
  pendingReady = null;
  beginSent = false;
  lobbySocket = null;
  lobbyUsername = null;
  lobbyPlayers = [];
  readyDeadlinePassed = false;
  lobbyPairings = [];
  lobbySpectator = false;
  lobbyScoreboard = [];
  roundsPicker = null;
  tournamentUserColors = {};
  currentPhase = 'lobby';
}

/**
 * Get current tournament ID.
 */
export function getCurrentTournamentId() {
  return currentTournamentId;
}

/** The confirm on screen: {choice, modal, message, tournamentId, socket}, or null. */
let confirmDialog = null;
const CONFIRM_ID = 'tournamentConfirmDialog';

/** What the lobby offers right now (tournamentConfirm.tournamentChoices' input). */
function choiceState() {
  const container = document.getElementById('tournamentLobbyContainer');
  return {
    phase: currentPhase,
    isHost: !lobbySpectator && container?.dataset.isCreator === 'true',
    isSpectator: lobbySpectator,
  };
}

/** The lobby is up and still offers the choice. */
function offered(choice) {
  return !!document.getElementById('tournamentLobbyContainer') && stillOffers(choice, choiceState());
}

/** The dialog's message for the lobby as it is now. */
function messageNow(choice) {
  return confirmMessage(choice, { ...choiceState(), ...otherMembers(lobbyPlayers, lobbyUsername) });
}

/**
 * The button that opens the choice where it is on screen now, else Leave
 * (End went with a hand-off), else Main Room: focus after a close.
 */
function triggerFor(choice) {
  const leaveId = cutView ? 'cutLeaveBtn' : 'tournamentLeaveBtn';
  const ids = choice === CHOICE.END ? ['tournamentCancelBtn', leaveId] : [leaveId];
  for (const id of [...ids, 'tournamentReturnBtn']) {
    const btn = document.getElementById(id);
    if (btn && !btn.hidden && btn.isConnected) return btn;
  }
  return null;
}

/**
 * Leave, Stop Watching or End Tournament asks first (owner 2026-11-26, iOS's
 * words: tournamentConfirm.js): the kit's modal with the message, a danger
 * confirm and a keep button (initial focus: these are destructive). Escape,
 * the backdrop and the keep button send nothing. The dialog closes by
 * itself, as if kept, once its choice stops applying while it is open (the
 * host role passes on, the cut starts for End, the results show, the screen
 * goes: syncTournamentConfirm / removeTournamentLobby), and its message
 * follows the lobby while it is open (who is still here, the phase), as
 * iOS's menu header is drawn from the live state: the words read are the
 * outcome of a click now. The confirm checks again before it sends.
 * @param {string} choice - CHOICE
 * @returns {Object|null} the modal
 */
export function openTournamentConfirm(choice) {
  closeTournamentConfirm();
  if (!offered(choice)) return null;
  const words = confirmWords(choice);
  const tournamentId = currentTournamentId;
  const socket = lobbySocket;
  const message = el('p', { className: 'dialog-copy', attrs: { id: 'tournamentConfirmMessage' }, text: messageNow(choice) });
  const keep = createButton({ label: words.keep, variant: 'secondary' });
  keep.id = 'tournamentConfirmKeep';
  const ok = createButton({ label: words.confirm, variant: 'danger', attrs: { 'data-confirm': 'yes' } });
  ok.id = 'tournamentConfirmOk';
  let modal = null;
  modal = openModal({
    title: words.title,
    id: CONFIRM_ID,
    className: 'page-modal tournament-confirm',
    body: message,
    actions: [keep, ok],
    initialFocus: keep,
    onClose: () => {
      if (confirmDialog?.modal === modal) confirmDialog = null;
      // the button it came from may have gone (the cut's view took the
      // column): focus goes to where the choice is now, never the page
      if (!document.activeElement || document.activeElement === document.body) triggerFor(choice)?.focus({ preventScroll: true });
    },
  });
  modal.dialog.setAttribute('aria-describedby', 'tournamentConfirmMessage');
  modal.dialog.dataset.choice = choice;
  keep.addEventListener('click', () => modal.close('button'));
  ok.addEventListener('click', () => {
    // checked again: still this tournament, still offered (a late click
    // after a hand-off or the results sends nothing)
    const go = currentTournamentId === tournamentId && lobbySocket === socket && offered(choice);
    modal.close('action');
    if (go) socket?.emit(CHOICE_EVENT[choice]);
  });
  confirmDialog = { choice, modal, message };
  return modal;
}

/** Take the confirm down, nothing sent. */
export function closeTournamentConfirm() {
  const open = confirmDialog;
  confirmDialog = null;
  open?.modal.close('api');
}

/** Is a confirm up (and which choice)? */
export function tournamentConfirmChoice() {
  return confirmDialog?.modal.isOpen() ? confirmDialog.choice : null;
}

/**
 * The lobby changed under an open confirm: dropped when its choice is no
 * longer offered, else its message follows the lobby.
 */
function syncTournamentConfirm() {
  if (!confirmDialog) return;
  if (!confirmDialog.modal.isOpen()) {
    confirmDialog = null;
    return;
  }
  if (!offered(confirmDialog.choice)) {
    closeTournamentConfirm();
    return;
  }
  const text = messageNow(confirmDialog.choice);
  if (confirmDialog.message.textContent !== text) confirmDialog.message.textContent = text;
}
