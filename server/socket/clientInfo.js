/**
 * Client capabilities (c2s clientHello; contract/README.md "Client
 * capabilities").
 *
 * A client that can render avatar URLs (`avatarUrl` / `avatarUrls` payload
 * fields, GET /avatar/:username) says so on every connect:
 *   clientHello {client, version, build?, caps: ['avatarUrl']}
 * The server keeps it on `socket.data.client`, which dies with the socket
 * (no map, nothing to clean up on disconnect). Sockets that never say hello
 * (both iOS App Store builds, 1.0.0 and 1.1.0, and web bundles cached before
 * this change) get exactly the legacy payload shapes. The iOS build number
 * comes from the handshake User-Agent instead (upgradeGate.js,
 * socket.data.appBuild; the Android app's versionCode is socket.data.androidBuild). The last hello wins: one without
 * 'avatarUrl' downgrades the socket again. Unknown caps are dropped.
 *
 * Over its rate limit (rateLimiter.limits.clientHello) a hello is dropped
 * silently; there is never a reply. The log line is the V1_REMOVALS step-0
 * telemetry (how many sockets still lack the cap, which app versions are
 * out there); nothing acts on the version yet.
 */

'use strict';

const rateLimiter = require('./rateLimiter');
const { socketLogger } = require('../utils/logger');

/**
 * Capabilities this server acts on ($defs.clientCap and
 * $defs.clientCapCasualSpectators in contract/src/defs.js):
 *   avatarUrl         renders avatar URLs (above)
 *   casualSpectators  family lobbies of up to 8 (more than 4 only while
 *                     every human in it says so), voiceSettings and
 *                     spectator voice (GameManager.lobbyCapacity,
 *                     server/voice/gameVoice.js)
 *   playAgain         at the end of a lobby-born casual game the socket is
 *                     moved back into that lobby (lobbyReturn), a place is
 *                     held if it is away, its offline hold is claimed on
 *                     joinMainRoom (server/socket/playAgain.js)
 *   assist            renders the private s2c assistHint (/help answers);
 *                     without it the answer comes as private system lines
 *                     (server/socket/assistHandlers.js)
 *   tutorial          renders the tutorial's tips (assistHint kind tip,
 *                     tipId, actions Keep / Turn off) and s2c assistState;
 *                     only such a socket gets the tutorial's auto-start in
 *                     a new account's first game (assistHandlers.autoStart);
 *                     without it tips come as private "Tip: ..." lines
 *   shoulderView      the over-the-shoulder view (owner 2026-11-21): a pure
 *                     spectator may watch one seat's hand (c2s watchHand,
 *                     s2c watchHandRefused, gameStart / snapshot `shoulder`,
 *                     mirrored assistHint `watched`, `shoulder` on the
 *                     spectator list's entries); a socket without it gets
 *                     none of that (server/socket/shoulderView.js). A hello
 *                     that drops it ends the socket's watch
 *   tournamentVoice   tournament voice (2026-11-24): the client starts voice
 *                     on its tournament lobby screen, so it may be put in
 *                     the tournament's voice room (tournament:<id>) and
 *                     listed there, and it starts voice at a tournament
 *                     table, so it is announced at seating; a socket
 *                     without it is never a tournament-room peer (shipped
 *                     iOS 1.2.5 (39) and older start no voice on that
 *                     screen); at a table casualSpectators from iOS that
 *                     starts voice muted also counts (with assist, or
 *                     build 18 and later; server/voice/tournamentVoice.js)
 *   tournamentVoiceStatus  renders the over-cap notice (2026-11-25): a
 *                     member waiting in line for a full tournament voice
 *                     room gets the private s2c tournamentVoiceStatus
 *                     {admitted: false, cap} ("Voice is full (N people)")
 *                     and {admitted: true, cap} once it is let in; a
 *                     socket without it gets nothing (it waits silently,
 *                     as before; server/voice/tournamentVoice.js)
 *   getYourBid        can show a Get Your Bid lobby and table (3 seats, no
 *                     teams; server/game/gameMode.js): only such a socket
 *                     is listed, may create, join, rejoin or watch one
 *                     (the web; no iOS build)
 *   tournamentPairings the round pairings and "Partners so far" (the
 *                     tournament events' `pairings`), and at a tournament
 *                     table startDraw.teams / snapshot draw.teams shown as a
 *                     draw for first deal (2026-11-25). A tournament table
 *                     always draws honestly (each player the card they
 *                     picked; the draw decides only seats and the first
 *                     deal): every iOS build the upgrade gate lets in has
 *                     it, and a cached web tab without it gets the room's
 *                     "Partners this round" log line (gameLifecycle.beginDraw,
 *                     PAIRINGS_CAP in game/tournamentPartners.js)
 *   badges            shows badges (owner 2026-11-24): the player's earned
 *                     ones as `badges` on profileResponse /
 *                     playerProfileResponse, and the private s2c
 *                     badgesAwarded after a game that earned one
 *                     (server/socket/badgeAwards.js); a socket without it
 *                     gets neither (the web; no iOS build)
 *   cutForABuck       Cut for a buck (2026-11-25): the client shows the
 *                     tournament's finale (the cutForABuck* events, phase
 *                     'cut' and tournamentJoined.cut, the complete phase's
 *                     cutForABuck) and its voice room stays open in the
 *                     complete phase. The cut runs only when a connected
 *                     member has it; a socket without it sees phase
 *                     'round_active' during a cut, is drawn for every round
 *                     and gets the rounds as private chat lines
 *                     (server/socket/cutForABuck.js)
 *   badges            shows badges (owner 2026-11-24): the player's earned
 *                     ones as `badges` on profileResponse /
 *                     playerProfileResponse, and the private s2c
 *                     badgesAwarded after a game that earned one
 *                     (server/socket/badgeAwards.js); a socket without it
 *                     gets neither (the web and iOS 1.2.7 (41))
 *   sfuVoice          the client speaks the Cloudflare SFU voice protocol
 *                     (2026-11-26; docs/claude/voice.md "SFU voice
 *                     (server)"): in a tournament's SFU room
 *                     (VOICE_SFU=tournament) only such a member gets voice
 *                     (sfuRoster / sfuMember, the sfu* requests); without
 *                     it a member there gets no voice and never a mesh peer
 *                     (server/voice/sfu/sfuRoom.js) and is told once how to
 *                     get it (tournamentVoice.noteOldClient). The web sends
 *                     it, and iOS from build 58
 *   sfuTables         the client handles sfuRoster / sfuMember with a gameId,
 *                     a tournament table's own SFU room (2026-12-25;
 *                     voice/tableVoice.js). It counts only with sfuVoice; a
 *                     socket without both never gets a payload with a gameId
 *                     (shipped iOS would take it for its lobby's room)
 *   rotatePartners    the client shows the game lobby's "Rotate partners"
 *                     switch (2026-11-28; the web and iOS from the build
 *                     after 1.2.8 (54)): when the host role lands on a
 *                     connected member without it, the option turns off,
 *                     since that host could neither see nor change it
 *                     (socket/lobbyRotation.js settleHost)
 *   gameNotes       - the client shows a finished game's notes (2026-12-06;
 *                     the web): it gets the private s2c gameNotes after a
 *                     game kept in Game History (socket/gameNotes.js)
 *   sameRoom          "Same room" voice (2026-12-11): the client stops
 *                     playing the people it is grouped with (same physical
 *                     room: no howl) and shows the Same room button, the
 *                     notes and the same-network hint. Only such a socket
 *                     may send getVoiceSameRoom / setVoiceSameRoom and gets
 *                     voiceSameRoom / voiceSameRoomHint; a peer is
 *                     `capable` only when every socket of theirs in the
 *                     voice room has it (server/voice/sameRoom.js)
 *   newGamePush       game notifications (2026-12-17; the iOS and Mac apps):
 *                     the client has the Settings switch "Notify me when
 *                     someone starts a game" and sends setPushDevice
 *                     (socket/pushHandlers.js); the caps are stored with
 *                     each device, so a Get Your Bid lobby is announced
 *                     only to devices whose app also sent getYourBid
 *   lateJoin          joining a running tournament (2026-12-26): the client
 *                     has the buttons for it, so it gets no private line
 *                     about typing /join (socket/tournamentLateJoin.js)
 */
const KNOWN_CAPS = ['avatarUrl', 'casualSpectators', 'playAgain', 'assist', 'tutorial', 'shoulderView', 'tournamentVoice', 'getYourBid', 'tournamentPairings', 'tournamentVoiceStatus', 'badges', 'cutForABuck', 'sfuVoice', 'sfuTables', 'rotatePartners', 'gameNotes', 'sameRoom', 'newGamePush', 'lateJoin'];

/** clientHello (Joi-validated by syncHandler('clientHello')). */
function handle(socket, io, data) {
    if (!rateLimiter.check(socket.id, 'clientHello')) return;
    const caps = [...new Set((data.caps || []).filter((c) => KNOWN_CAPS.includes(c)))];
    const info = { client: data.client, version: data.version, build: data.build || null, caps };
    if (socket.data) socket.data.client = info;
    socketLogger.info('clientHello', { socketId: socket.id, ...info });
    // lazy: shoulderView requires this module
    if (!caps.includes('shoulderView')) require('./shoulderView').capDropped(io, socket);
}

/** Has `socket` announced `cap`? */
function hasCap(socket, cap) {
    return socket?.data?.client?.caps?.includes(cap) === true;
}

/** Has the live socket `socketId` announced `cap`? Bots, null and unknown ids: false. */
function socketHasCap(io, socketId, cap) {
    if (!socketId || typeof socketId !== 'string' || socketId.startsWith('bot:')) return false;
    return hasCap(io?.sockets?.sockets?.get(socketId), cap);
}

/**
 * What the main room's lists hold for `socket` (GameManager.getAllLobbies /
 * getInProgressGames / joinMainRoom): `wide` lobby entries with the cap
 * casualSpectators, Get Your Bid lobbies and tables with getYourBid.
 */
function listOpts(socket) {
    return { wide: hasCap(socket, 'casualSpectators'), gyb: hasCap(socket, 'getYourBid') };
}

module.exports = { KNOWN_CAPS, handle, hasCap, socketHasCap, listOpts };
