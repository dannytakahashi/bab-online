/**
 * Client -> server events, from server/socket/index.js registrations.
 *
 * Per event:
 *   payload          JSON Schema of what a client may send (open objects:
 *                    Joi stripUnknown drops extras, and the clients send some)
 *   optionalPayload  true when the client may send no payload at all
 *   status           active | unsent (handled, no client sends it) | deprecated
 *   joi              validators.schemas key the handler is wrapped with, or null
 *   joiInHandler     validators.schemas key the handler checks itself (voice
 *                    relays: a bad payload is dropped silently, never answered
 *                    with error), when `joi` is null
 *   rateLimit        rateLimiter.limits key that applies, or null
 *   sentBy           which shipped clients emit it
 *   examples         payloads real clients send (validated by contract.test.js)
 *   invalid          payloads the server rejects: each must fail BOTH this
 *                    schema and Joi (`joi` or `joiInHandler`), so a client
 *                    built from the schema never sends something Joi refuses
 */

'use strict';

const { str, int, bool, nul, enm, ref, anyOf, obj, arr, orNull } = require('./defs');
const { ADMIN_ACTIONS } = require('../../server/admin/actions');

const open = (props, o = {}) => obj(props, { ...o, open: true });
const none = open({});
const noPayload = { payload: none, optionalPayload: true };
// Stats scope (server/utils/statsScope.js, owner 2026-11-13): optional on the
// stats readers; missing, non-object or unknown = 'human' (today's reply)
const statsScope = () => enm('human', 'bots', 'all');
// getProfile / getLeaderboard / getRecords keep the open, property-less
// payload (like addBot): they have no Joi schema (joi null is frozen by the
// baseline, and every c2s payload WITH properties must have one: V1_REMOVALS
// #18), and the handler normalizes whatever comes, so `scope` is documented
// by the examples and notes rather than as a schema property
const scopePayload = noPayload;
const SCOPE_NOTE = 'Optional {scope: human | bots | all} (additive 2026-11-13): human = games with no bot or resign-bot seat at the end (users.stats, today\'s reply), bots = games with one (users.botStats, gameRecords withBots), all = both summed field by field. Missing, non-object or unknown = human, never refused. The reply echoes `scope` only when the request carried the key. iOS sends no payload (human).';
// Cloudflare SFU voice (2026-11-26)
const sfuReq = () => str({ minLength: 1, maxLength: 64 });
const sfuSdp = () => str({ minLength: 1, maxLength: 262144 });
const konstStr = (v) => ({ const: v });
const SFU_NOTE = 'Cloudflare SFU voice (2026-11-26, server PR 1; sent by the web since PR 2 and iOS since PR 3). Only from an admitted member of a tournament\'s SFU room (VOICE_SFU=tournament; the clientHello cap sfuVoice, on the tournament lobby screen, inside the room\'s ceiling) or, with the cap sfuTables too, of a tournament table\'s (2026-12-25), on its own current session; no request names the room, the server knows it from the socket. Each is answered by exactly one sfuReply with the same requestId (a payload without a usable requestId is dropped silently); a refusal is sfuReply ok false {error: {code, retryable, retryAfterMs}}, never serverError. Per-socket limit rateLimiter.sfuCall (300 / 10 s, every op but sfuSession together), checked in the handler like the Joi schema (joiInHandler). Every Cloudflare call of a session runs on its serial queue. docs/claude/voice.md "SFU voice (server)".';
const both = { web: true, ios: true };
const webOnly = { web: true, ios: false };
const iosOnly = { web: false, ios: true };
const nobody = { web: false, ios: false };
// Bounds mirror server/socket/validators.js (Joi); a payload valid here is
// valid for Joi (contract.test.js checks negative examples against both)
const uname = () => str({ minLength: 1, maxLength: 50 });
const password = () => str({ minLength: 1, maxLength: 100 });
const message = () => str({ minLength: 1, maxLength: 500 });
// Joi .uuid(): versions 1-8, RFC variant (a subset of what Joi accepts)
const uuid = () => str({ pattern: '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$' });
// '13' / 13 is legal on the 13-card hand only: Joi takes it, the handler's
// rules.isValidBid refuses it on a smaller hand (actionRejected invalid_bid)
const bidIn = anyOf(int({ minimum: 0, maximum: 13 }), enm('0', '1', '2', '3', '4', '5', '6', '7', '8', '9', '10', '11', '12', '13', 'B', '2B', '3B', '4B'));

const c2s = {
    // Auth
    signIn: { payload: open({ username: uname(), password: password() }), status: 'active', joi: 'signIn', rateLimit: 'signIn', sentBy: both, examples: [{ username: 'alan', password: 'pw' }], invalid: [{ username: '', password: 'pw' }, { username: 'a'.repeat(51), password: 'pw' }, { username: 'alan' }] },
    signUp: { payload: open({ username: uname(), password: password() }), status: 'active', joi: 'signUp', rateLimit: 'signUp', sentBy: both, examples: [{ username: 'alan', password: 'pw' }], invalid: [{ username: 'alan', password: '' }, { username: 'alan', password: 'p'.repeat(101) }], notes: 'Two per-socket budgets. The wrapper limit rateLimiter.signUp (20 / 5 min) counts every attempt and over it replies error {type:\'rateLimit\'}. Refusals by the new-name rules, the profanity filter and the taken check spend only that; an attempt past them (bcrypt hash + insert) also spends rateLimiter.signUpAccount (3 / 5 min), checked in-handler, and over it gets signUpResponse {success:false, message}. The same attempt also spends budgets a reconnect does not reset (rateLimiter.buckets, all checked before any is spent, and before signUpAccount): signUpIp per client IP, an IPv6 address by its /64 (5 at once, then 5 an hour; skipped when the IP is unknown), signUpNet48 per IPv6 /48 (10 at once, then 10 an hour) and signUpGlobal for the whole server (20 at once, then 60 an hour); over any of them it gets signUpResponse {success:false, message} too.' },
    restoreSession: { payload: open({ username: uname(), sessionToken: uuid() }), status: 'active', joi: 'restoreSession', rateLimit: 'restoreSession', sentBy: both, examples: [{ username: 'alan', sessionToken: '6f1c2b8e-7f0a-4c55-9d3e-2a1b0c9d8e7f' }], invalid: [{ username: 'alan', sessionToken: 'not-a-uuid' }, { username: 'alan' }], notes: 'Wrapper limit 10 / min per socket (every reconnect is a new socket, so it never meets a flaky network); over it serverError {code:\'rateLimit\'}, never a restoreSessionResponse failure, which makes iOS forget its saved token.' },
    clientHello: {
        payload: open({
            client: str({ minLength: 1, maxLength: 16, pattern: '^[a-z0-9-]+$' }),
            version: str({ minLength: 1, maxLength: 32 }),
            build: str({ maxLength: 64 }),
            caps: arr(str({ minLength: 1, maxLength: 32 }), { maxItems: 32 }),
        }, { optional: ['build'] }),
        status: 'active', joi: 'clientHello', rateLimit: 'clientHello', sentBy: both,
        examples: [{ client: 'web', version: '1.0.0', build: 'abc1234', caps: ['avatarUrl'] }, { client: 'ios', version: '1.2.0', build: '3', caps: ['avatarUrl'] }, { client: 'ios', version: '1.1.0', caps: [] }, { client: 'macos', version: '1.2.10', build: '64', caps: ['avatarUrl', 'casualSpectators', 'playAgain', 'assist', 'tutorial', 'shoulderView', 'tournamentVoice', 'tournamentPairings', 'tournamentVoiceStatus', 'badges', 'cutForABuck', 'getYourBid', 'sfuVoice', 'rotatePartners'] }],
        invalid: [{ client: 'web', version: '1.0.0' }, { client: 'web', version: '1', caps: 'avatarUrl' }, { client: '', version: '1', caps: [] }, { client: 'Web!', version: '1', caps: [] }, { client: 'web', version: '1', caps: Array(33).fill('x') }],
        notes: 'Sent on every connect by clients that read avatarUrl / avatarUrls ($defs.clientCap). No reply. Absent = legacy shape (iOS 1.1.0, cached old web bundles); iOS sends it from 1.2.0 (SocketService, on every connect before restoreSession). Unknown caps are ignored; the last hello wins (one without avatarUrl downgrades the socket). Over the rate limit it is dropped silently. Logged with the client version (telemetry for V1_REMOVALS). client is web, ios or, from the native macOS app (Mac PR3, the same App Store record and build numbers as iOS), macos with every iOS cap: the server reads only the caps (and tournamentVoice.tableCapable the name, where the cap tournamentVoice decides first), and the upgrade gate reads the Mac app\'s build from its User-Agent, which CFNetwork sends in the iOS app\'s form. Caps the server acts on: avatarUrl, casualSpectators, playAgain, assist, tutorial (2026-11-19: the client renders the tutorial\'s tips and assistState, and only such a socket gets the tutorial\'s auto-start; $defs.clientCapTutorial), shoulderView (2026-11-21: the over-the-shoulder view, watchHand and every shoulder key; without it none is sent, and a hello that drops it ends the socket\'s watch; $defs.clientCapShoulderView), and tournamentVoice (2026-11-24: the client starts voice on its tournament lobby screen and at a tournament table, so it is a peer of the tournament\'s voice room and announced at its table\'s seating; without it a socket is never listed in the tournament room; $defs.clientCapTournamentVoice), and tournamentPairings (2026-11-25: the client shows the tournament events\' pairings and, at a tournament table, startDraw.teams / snapshot draw.teams as a draw for first deal; every tournament table draws honestly, each player the card they picked, whoever is there (no staged draw once the upgrade gate requires iOS build 41); $defs.clientCapTournamentPairings), getYourBid (2026-11-24: the Get Your Bid mode; $defs.clientCapGetYourBid) and tournamentVoiceStatus (2026-11-25: the client renders the over-cap notice s2c tournamentVoiceStatus for a member waiting in line for a full tournament voice room; $defs.clientCapTournamentVoiceStatus), and rotatePartners (2026-11-28: the client shows the game lobby\'s "Rotate partners" switch; when the host role lands on a connected member without it the option turns off, since that host could neither see nor change it; web and iOS from the build after 1.2.8 (54); $defs.clientCapRotatePartners), and sameRoom (2026-12-11: Same room voice, getVoiceSameRoom / setVoiceSameRoom and voiceSameRoom / voiceSameRoomHint; $defs.clientCapSameRoom), and newGamePush (2026-12-17: game notifications, setPushDevice / pushDevice; the caps are stored with each device, and a Get Your Bid lobby is announced only to devices that also sent getYourBid; $defs.clientCapNewGamePush), and sfuVoice (2026-11-26: Cloudflare SFU voice, the sfu* requests; $defs.clientCapSfuVoice) with sfuTables (2026-12-25, only together with sfuVoice: the client handles sfuRoster / sfuMember with a gameId, a tournament table\'s SFU room; without it a socket never gets one and its table stays on the mesh; $defs.clientCapSfuTables), and lateJoin (2026-12-26: the client has the buttons for joining a running tournament; without it the server names the chat line /join in a private system tournamentMessage; $defs.clientCapLateJoin). caps holds at most 32 (16 until 2026-12-11; the web sends 16).',
    },
    changePassword: {
        payload: open({ current: password(), next: password() }), status: 'active', joi: 'changePassword', rateLimit: 'changePassword', sentBy: webOnly,
        examples: [{ current: 'old password', next: 'new password 1' }],
        invalid: [{ current: 'old password' }, { current: '', next: 'new password 1' }, { current: 'old password', next: 'n'.repeat(101) }],
        notes: 'New (2026-11-15). The signed-in socket\'s own account only. Answered by changePasswordResponse {success, message}. next must be 8-100 characters and differ from current (checked in the handler, so Joi stays 1-100 and a short one gets the rule message); the current-password check counts in the failed-sign-in throttle like deleteAccount\'s. On success every saved session but this device\'s is revoked, every other live socket of the account gets forceLogout, and open reset links are cancelled. Rate limit 5 / 5 min per socket. Web: profile page, Change password. iOS: Account sheet, Change Password, from the next build after 1.2.1 build 9 (sentBy says what shipped clients send).',
    },
    clientError: {
        payload: open({
            kind: str({ pattern: '^[A-Za-z][A-Za-z0-9_.-]{0,31}$' }),
            message: str({ minLength: 1, maxLength: 500 }),
            stack: str({ maxLength: 4000 }),
            where: str({ maxLength: 200 }),
            build: str({ maxLength: 64 }),
            page: str({ maxLength: 32, pattern: '^[A-Za-z0-9_.:-]*$' }),
        }, { optional: ['stack', 'where', 'build', 'page'] }),
        status: 'active', joi: null, joiInHandler: 'clientError', rateLimit: null, sentBy: both,
        examples: [
            { kind: 'error', message: "TypeError: Cannot read properties of undefined (reading 'x')", stack: 'at f (https://babonline.io/dist/assets/main-AbCd1234.js:1:23456)', where: 'main-AbCd1234.js:1:23456', build: 'abc1234', page: 'TABLE' },
            { kind: 'unhandledrejection', message: 'NotAllowedError: play() failed', build: 'abc1234', page: 'MAIN_ROOM' },
            { kind: 'decode', message: 'stateSnapshot undecodable: keyNotFound snapshot.watching', where: 'stateSnapshot', build: '10', page: 'game' },
            { kind: 'seqGap', message: 'expected 12, got 14' },
        ],
        invalid: [{ message: 'x' }, { kind: 'error' }, { kind: 'error', message: '' }, { kind: 'bad kind!', message: 'x' }, { kind: 'error', message: 'x'.repeat(501) }, { kind: 'error', message: 'x', stack: 's'.repeat(4001) }, { kind: 'error', message: 'x', page: 'a/b?c' }, { kind: 'error', message: 'x', where: 7 }],
        notes: 'Additive 2026-11-15: a short technical report of a client-side error (server/socket/clientErrorHandlers.js). Never answered, never serverError: a payload Joi refuses, a report over a limit and every report while CLIENT_ERRORS=off are dropped silently. Limits: 5 a minute and 50 a day per socket, plus per-IP and server-wide buckets (rateLimiter.buckets clientErrorIp / clientErrorGlobal). Logged at warn with the signed-in username and every text field scrubbed (URL queries and fragments, emails, ids, long digit runs, IPs, quoted text), never chat. Web sends it (client/src/telemetry/clientErrors.js: uncaught errors, unhandled rejections, SeqGate gaps, TableDirector failures, illegal screen transitions; once per kind per session, only while connected, a few buffered before). iOS sends it from the build after 1.2.1 build 9 (ErrorReporter.swift: undecodable table events and snapshots, the unreadable table, seq gaps, unexpected socket errors, an uncaught exception saved and sent on the next launch); 1.2.0 through 1.2.1 build 9 never send it.',
    },
    deleteAccount: { payload: open({ password: password() }), status: 'active', joi: 'deleteAccount', rateLimit: 'deleteAccount', sentBy: both, examples: [{ password: 'pw' }], invalid: [{ password: '' }, {}], notes: 'The password check also counts in the failed-sign-in throttle (server/socket/signInThrottle.js: per username / IP across sockets); throttled, it answers deleteAccountResponse {success:false, message} before any hash.' },

    // (joinQueue / leaveQueue / getLobbies, the matchmaking queue no client
    // sent, were removed: V1_REMOVALS #2, 2026-11-11)

    // Main room
    joinMainRoom: { ...noPayload, status: 'active', joi: null, rateLimit: 'joinMainRoom', sentBy: both, examples: [{}] },
    mainRoomChat: { payload: open({ message: message() }), status: 'active', joi: 'chatMessage', rateLimit: 'chatMessage', sentBy: both, examples: [{ message: 'hi all' }], invalid: [{ message: '' }, { message: 'x'.repeat(501) }] },
    createLobby: { payload: open({ name: { type: ['string', 'null'], maxLength: 50 }, mode: enm('classic', 'gyb') }, { optional: ['name', 'mode'] }), optionalPayload: true, status: 'active', joi: 'createLobby', rateLimit: 'createLobby', sentBy: both, notes: 'mode (additive 2026-11-24; the web sends it, and iOS from 1.2.7 (42)): gyb opens a Get Your Bid lobby (3 seats, no teams; server/game/gameMode.js), only from a socket that sent the clientHello cap getYourBid (else serverError); absent or classic is the base game.', examples: [{ name: 'Family night' }, {}, { name: 'Three of us', mode: 'gyb' }], invalid: [{ name: 'x'.repeat(51) }, { name: 7 }] },
    joinLobby: { payload: open({ lobbyId: uuid() }), status: 'active', joi: 'joinLobby', rateLimit: 'joinLobby', sentBy: both, examples: [{ lobbyId: '6f1c2b8e-7f0a-4c55-9d3e-2a1b0c9d8e7f' }], invalid: [{ lobbyId: 'x' }, {}, { lobbyId: 7 }], notes: 'Joi since V1_REMOVALS #18 (2026-11-11): lobby ids are uuids (web MainRoom / ClientSession re-entry and iOS 1.1.0 LobbyEmitter.joinLobby send {lobbyId}).' },
    joinAsSpectator: { payload: open({ gameId: uuid() }), status: 'active', joi: 'joinAsSpectator', rateLimit: 'joinAsSpectator', sentBy: both, examples: [{ gameId: '6f1c2b8e-7f0a-4c55-9d3e-2a1b0c9d8e7f' }], invalid: [{ gameId: 'x' }, {}] },

    // Lobby
    playerReady: { ...noPayload, status: 'active', joi: null, rateLimit: 'playerReady', sentBy: both, examples: [{}] },
    playerUnready: { ...noPayload, status: 'active', joi: null, rateLimit: 'playerUnready', sentBy: both, examples: [{}] },
    lobbyChat: { payload: open({ message: message() }), status: 'active', joi: 'chatMessage', rateLimit: 'chatMessage', sentBy: both, examples: [{ message: 'ready?' }], invalid: [{ message: '' }] },
    leaveLobby: { ...noPayload, status: 'active', joi: null, rateLimit: 'leaveLobby', sentBy: both, examples: [{}] },
    addBot: { ...noPayload, status: 'active', joi: null, rateLimit: 'addBot', sentBy: both, examples: [{}, { personality: 'mary' }], notes: 'The handler ignores the payload; iOS sends {personality}.' },
    setSpectatorsCanTalk: {
        payload: open({ spectatorsCanTalk: bool() }), status: 'active', joi: 'setSpectatorsCanTalk', rateLimit: 'setSpectatorsCanTalk', sentBy: iosOnly,
        examples: [{ spectatorsCanTalk: false }, { spectatorsCanTalk: true }],
        invalid: [{}, { spectatorsCanTalk: 'no' }, { spectatorsCanTalk: 1 }],
        notes: 'New (2026-11-16, family lobbies); IGNORED since 2026-11-18 (owner: "we don\'t need the spectator voice host toggle, just having it default on is good"): spectators always may talk, so nothing changes it. Sent by iOS 1.2.2 (build 12) to 1.2.3 (build 15) (the lobby host\'s Toggle, GameLobbyView, and the in-game switch in the voice panel while voiceSettings.canChange, VoicePanelSheet; LobbyEmitter.setSpectatorsCanTalk) and by web bundles cached from before that day; neither the web nor later iOS builds have the switch. Accepted from anyone and answered with the unchanged settings, never an error (that echo repeats the value the client already holds, which those builds do not take as the answer: an old lobby Toggle switched off shows Off, disabled, until its own 5 s echo timeout puts it back On; sending false first would only flash it): in a lobby a playerReadyUpdate (the plain variant, settings {spectatorsCanTalk: true}) to the sender only (it still counts as acting in the lobby: play again settles it); in a casual game the sender\'s voiceSettings (spectatorsCanTalk true, canChange false); anywhere else nothing (debug log). Wrapper limit 4 / 30 s per socket (an over-limit send still gets serverError rateLimit).',
    },
    releaseLobbyHold: {
        payload: open({ username: str({ minLength: 1, maxLength: 32 }) }), status: 'active', joi: 'releaseLobbyHold', rateLimit: 'releaseLobbyHold', sentBy: both,
        examples: [{ username: 'grandma' }],
        invalid: [{}, { username: '' }, { username: 'x'.repeat(33) }, { username: 7 }],
        notes: 'New (2026-11-16, play again). Web sends it (GameLobby: "Don\'t wait" on a row marked members[].returning or an expected name, shown to the host, or to anyone present while the host is away); iOS from 1.2.2 (build 12): "Don\'t wait for <name>" on a returning row or an expected name of the lobby (GameLobbyView; LobbyEmitter.releaseLobbyHold), shown to the host, or to anyone present while the host is held. "Don\'t wait for <name>" in a lobby reopened after a game (server/socket/playAgain.js): releases that user\'s hold (a row marked members[].returning) or reservation (expected) at once, as its expiry would: a leave that keeps everyone\'s ready flags. The lobby host only; while the host is away (held), any present member. Anyone else, a socket in no lobby, or a name with nothing held: serverError {code: \'rejected\'}. Wrapper limit 10 / 30 s per socket.',
    },
    setRotatePartners: {
        payload: open({ on: bool() }), status: 'active', joi: 'setRotatePartners', rateLimit: 'setRotatePartners', sentBy: both,
        examples: [{ on: true }, { on: false }],
        invalid: [{}, { on: 'yes' }, { on: 1 }],
        notes: 'New (2026-11-28, owner): the lobby host turns "Rotate partners" on or off in a regular (base-game) lobby (server/socket/lobbyRotation.js). Off by default. With it on, each game from the lobby gets the pairing of its four players played least recently there (never played counts as least recent; ties at random), shown in the draw as planned teams (startDraw.teams with rotate: true); the draw still decides the seats and who deals first. No history yet (the first game, or a change of the four players) is a normal draw. Accepted: playerReadyUpdate (the plain variant) to every member, rotatePartners: true on the capable copies while it is on; the same value again: that list to the sender only. Refused with serverError: \'Not in a lobby\', \'Only the host can change the partners option\', \'Rotate partners is only for a regular game\' (Get Your Bid). Ready flags are kept; it counts as acting in the lobby (play again). Web sends it (GameLobby\'s "Rotate partners" switch, host only); iOS from the build after 1.2.8 (54) (GameLobbyView, LobbyEmitter.setRotatePartners). Wrapper limit 10 / 30 s per socket. When the host role lands on a connected member whose clientHello lacks the cap rotatePartners (shipped iOS, an old web tab: no switch), the option turns off (the history is kept) and that lobby event carries no rotatePartners; a held host (a reload) keeps it. When it is on but a human at the table lacks tournamentPairings the game is an ordinary draw and the room gets one stored system gameLogEntry "Partners don\'t rotate this game: <name>\'s app needs a refresh.".',
    },
    setLobbyPrivate: {
        payload: open({ on: bool(), password: str({ maxLength: 32 }) }, { optional: ['password'] }), status: 'active', joi: 'setLobbyPrivate', rateLimit: 'setLobbyPrivate', sentBy: webOnly,
        examples: [{ on: true }, { on: true, password: 'felt42' }, { on: true, password: '' }, { on: false }],
        invalid: [{}, { on: 'yes' }, { on: true, password: 'x'.repeat(33) }, { on: true, password: 7 }],
        notes: 'New (2026-12-08, owner; private lobbies, server/socket/lobbyPrivacy.js; the web only): the lobby host turns "Make lobby private" on or off and sets the password (any lobby, Get Your Bid too). On: the lobby leaves every main-room list at once, the game it starts is never listed in In Progress, and the lobby it reopens after that game is private again with the same password. password (trimmed, at most 32 characters; absent: the one in effect is kept; empty: none, and then nobody new can get in): people join with it through joinPrivateLobby. It must be unique among the live private lobbies and games (compared exactly). Accepted with a change: playerReadyUpdate (the plain variant) to every member, private: true on the capable copies and privatePassword on the host\'s, and lobbiesUpdated when the lobby went private or public. No change, or a password that is taken: that list to the sender only, with the password still in effect (no serverError: the web reads "taken" from the difference). Refused with serverError: \'Not in a lobby\', \'Only the host can make the lobby private\'. Ready flags are kept; it counts as acting in the lobby (play again). Wrapper limit 30 / 30 s per socket (the web sends the password as it is typed, debounced).',
    },
    joinPrivateLobby: {
        payload: open({ password: str({ minLength: 1, maxLength: 32 }) }), status: 'active', joi: 'joinPrivateLobby', rateLimit: 'joinPrivateLobby', sentBy: webOnly,
        examples: [{ password: 'felt42' }],
        invalid: [{}, { password: '' }, { password: 'x'.repeat(33) }, { password: 7 }],
        notes: 'New (2026-12-08, private lobbies; the web only: the main room\'s "Join private game"). The password (trimmed) of a live private lobby: the sender joins it exactly as by joinLobby (lobbyCreated and the rest); of a private lobby whose game is running: the sender watches that game exactly as by joinAsSpectator, and may come back to it after a reload. Always answered with joinPrivateLobbyResponse; no match: "No private game with this password exists." Wrapper limit 10 / min per socket.',
    },
    renameLobby: {
        payload: open({ name: str({ minLength: 1, maxLength: 50 }) }), status: 'active', joi: 'renameLobby', rateLimit: 'renameLobby', sentBy: webOnly,
        examples: [{ name: 'Friday night' }],
        invalid: [{}, { name: '' }, { name: 'x'.repeat(51) }, { name: 7 }],
        notes: 'New (2026-12-08, owner; server/socket/lobbyNaming.js; the web only): the lobby host renames the game lobby (trimmed, profanity-filtered like the name typed at creation). Accepted: playerReadyUpdate (the plain variant) to every member, the capable copies carrying renamedTo (the name now) from then on, and lobbiesUpdated; the same name again: that list to the sender only. Refused with serverError: \'Not in a lobby\', \'Only the host can rename the lobby\', \'The name cannot be empty\' (only spaces). Ready flags are kept; it counts as acting in the lobby (play again). Wrapper limit 10 / 30 s per socket.',
    },
    watchOnline: {
        payload: open({ on: bool() }), status: 'active', joi: 'watchOnline', rateLimit: 'watchOnline', sentBy: webOnly,
        examples: [{ on: true }, { on: false }],
        invalid: [{}, { on: 'yes' }, { on: 1 }],
        notes: 'New (2026-12-08, owner; server/socket/onlinePresence.js watchOnline; the web only): the online list for a socket that is not in the main room (the Players button in the game and tournament lobbies). on: the private onlineList now and again at every change of who is online; off (or joinMainRoom): no more. A socket that is not signed in gets nothing. Wrapper limit 30 / 30 s per socket.',
    },
    lobbyReturnSeen: {
        ...noPayload, status: 'active', joi: null, rateLimit: 'lobbyReturnSeen', sentBy: both,
        examples: [{}],
        notes: 'New (2026-11-16, play again; additive). Sent when the person leaves the last game\'s results for the lobby lobbyReturn kept behind them, i.e. whenever the client puts that lobby on screen. iOS from 1.2.2 (build 12): LobbyReturn.enter, from GameEndView\'s Return to Lobby, its own entry when that game\'s gameEnd never applied within 5 s, and a lobbyReturn that arrived off the table (main room, lobby screen). Web (main.js returnToReopenedLobby -> ClientSession.returnToReopenedLobby, then its joinLobby): the score modal\'s Return to Lobby landing in that lobby, its only entry (its seq gate applies a held gameEnd within 5 s, GAP_TIMEOUT_MS, so the modal always comes; a lobbyReturn in the main room leaves that lobby instead; one that started its next game meanwhile lands in the main room, already out of it). The results stay up until that tap (owner 2026-11-16), so without it the server cannot tell the score screen from the lobby screen: the socket stays in lobby.afterGame.unsettled until it acts in the lobby. Settles it (server/socket/playAgain.js lobbyReturnSeen -> settle): a later drop is the ordinary 30 s reload grace (no "Not back yet" hold), another socket of the same user no longer takes the seat on its joinMainRoom (autoClaimTarget), and at the next start it is an extra like any member (an unsettled one gets leftLobby instead of spectatorJoined: GameManager.startGameFromLobby onResults, playAgain.leftOnResults). No reply; when it settled the socket, the lobby\'s other capable members get a playerReadyUpdate (neither) whose members no longer mark its row onResults ("Still on the results", additive 2026-11-16: playAgain.announceSettled); a socket in no lobby, or already settled, changes nothing. Wrapper limit 10 / 30 s per socket.',
    },
    removeBot: { payload: open({ botSocketId: str({ minLength: 5, maxLength: 200, pattern: '^bot:' }) }), status: 'active', joi: 'removeBot', rateLimit: null, sentBy: both, examples: [{ botSocketId: 'bot:Bot:1' }, { botSocketId: 'bot:🤖 bot 2:00000000-0000-4000-8000-000000000003' }], invalid: [{}, { botSocketId: 'AbCdEfGhIjKlMnOpQrSt' }, { botSocketId: 'bot:' + 'x'.repeat(200) }], notes: 'Joi since V1_REMOVALS #18 (2026-11-11): a payload is required and only a bot id (bot:...) passes; GameManager.removeBotFromLobby also refuses a human member. Web (GameLobby) and iOS 1.1.0 (LobbyEmitter.removeBot) send {botSocketId}; only the gated 1.0.0 sent no payload.' },

    // Game
    draw: { payload: open({ num: int({ minimum: 0, maximum: 53 }) }), status: 'active', joi: 'draw', rateLimit: 'draw', sentBy: both, examples: [{ num: 0 }, { num: 53 }], invalid: [{ num: -1 }, { num: 54 }, { num: 99 }, { num: 1.5 }, {}] },
    playerBid: { payload: open({ bid: bidIn, position: ref('position') }), status: 'active', joi: 'playerBid', rateLimit: 'playerBid', sentBy: both, examples: [{ bid: '3', position: 2 }, { bid: 3, position: 2 }, { bid: 'B', position: 2 }, { bid: '13', position: 1 }, { bid: 13, position: 1 }], invalid: [{ bid: '3' }, { bid: 14, position: 1 }, { bid: '14', position: 1 }, { bid: '5B', position: 1 }, { bid: '3', position: 5 }, { bid: 2.5, position: 1 }], notes: 'Web sends a string; iOS an Int for numeric bids and a string for bores. 13 / \'13\' passes Joi (both clients offer 0...hand size) and is refused by the handler (actionRejected invalid_bid) unless the hand has 13 cards.' },
    playCard: { payload: open({ card: ref('cardIn'), position: ref('position') }), status: 'active', joi: 'playCard', rateLimit: 'playCard', sentBy: both, examples: [{ card: { suit: 'hearts', rank: 'A' }, position: 1 }, { card: { suit: 'joker', rank: 'HI', id: 'x', selected: true }, position: 3 }], invalid: [{ card: { suit: 'hearts', rank: 'A' } }, { card: { suit: 'hearts' }, position: 1 }, { card: { suit: 'stars', rank: 'A' }, position: 1 }, { card: { suit: 'hearts', rank: 'A' }, position: 0 }] },
    forceResign: { payload: open({ position: ref('position') }), status: 'active', joi: 'forceResign', rateLimit: null, sentBy: both, examples: [{ position: 2 }], invalid: [{ position: 0 }, { position: 5 }, {}] },
    chatMessage: { payload: open({ message: message() }), status: 'active', joi: 'chatMessage', rateLimit: 'chatMessage', sentBy: both, examples: [{ message: 'nice' }, { message: '/lazy' }, { message: '/active' }, { message: '/leave' }, { message: '/help' }, { message: '?help' }], invalid: [{ message: '' }, { message: 'x'.repeat(501) }, {}], notes: '/lazy, /active and /leave are seat commands. /help (2026-11-18) and the exact line ?help (any case, surrounding spaces ignored: the only way shipped iOS builds can ask, since they refuse unknown / commands on the device) ask for a suggestion (server/socket/assistHandlers.js): never broadcast or stored as chat; the reply is private (s2c assistHint with the clientHello cap assist, else private gameLogEntry lines), and a counted use posts the room line "<name> used /help.". "?help me" is ordinary chat.' },
    rejoinGame: { payload: open({ gameId: uuid(), username: uname(), sessionToken: str({ minLength: 1, maxLength: 200 }) }, { optional: ['sessionToken'] }), status: 'active', joi: 'rejoinGame', rateLimit: 'rejoinGame', sentBy: both, examples: [{ gameId: '6f1c2b8e-7f0a-4c55-9d3e-2a1b0c9d8e7f', username: 'alan', sessionToken: 'tok' }, { gameId: '6f1c2b8e-7f0a-4c55-9d3e-2a1b0c9d8e7f', username: 'alan' }], invalid: [{ gameId: 'x', username: 'alan' }, { gameId: '6f1c2b8e-7f0a-4c55-9d3e-2a1b0c9d8e7f' }, { gameId: '6f1c2b8e-7f0a-4c55-9d3e-2a1b0c9d8e7f', username: 'alan', sessionToken: 't'.repeat(201) }, { gameId: '6f1c2b8e-7f0a-4c55-9d3e-2a1b0c9d8e7f', username: 'alan', sessionToken: '' }] },

    // Over-the-shoulder view (2026-11-21)
    watchHand: {
        payload: open({ gameId: uuid(), position: orNull(ref('position')), requestId: anyOf(str({ minLength: 1, maxLength: 64 }), int()) }, { optional: ['requestId'] }),
        status: 'active', joi: 'watchHand', rateLimit: 'watchHand', sentBy: { web: true, ios: true },
        examples: [{ gameId: '6f1c2b8e-7f0a-4c55-9d3e-2a1b0c9d8e7f', position: 2 }, { gameId: '6f1c2b8e-7f0a-4c55-9d3e-2a1b0c9d8e7f', position: null }, { gameId: '6f1c2b8e-7f0a-4c55-9d3e-2a1b0c9d8e7f', position: 4, requestId: 'w1' }],
        invalid: [{ gameId: '6f1c2b8e-7f0a-4c55-9d3e-2a1b0c9d8e7f', position: 0 }, { gameId: '6f1c2b8e-7f0a-4c55-9d3e-2a1b0c9d8e7f', position: 5 }, { gameId: '6f1c2b8e-7f0a-4c55-9d3e-2a1b0c9d8e7f', position: '2' }, { gameId: '6f1c2b8e-7f0a-4c55-9d3e-2a1b0c9d8e7f' }, { gameId: 'x', position: 1 }, { position: 1 }],
        notes: 'New (2026-11-21, the over-the-shoulder view). Web sends it from 2026-11-21 (client/src/state/shoulder.js: the default watch after each full state, an avatar click, Table view; iOS from the build after 1.2.3 (30): State/Table/Shoulder.swift, the same rules, ActionCoordinator sends it). A pure spectator with the clientHello cap shoulderView watches seat `position` (1-4) read-only, or stops (null). Accepted: stateSnapshot {snapshot, reason: \'watchHand\', requestId?} (viewer.shoulder while watching), then the table\'s coalesced spectatorsUpdated; every later deal\'s spectator gameStart carries shoulder, and the watched seat\'s hints come as assistHint {watched}. Refused: watchHandRefused {gameId, position, reason, message, ownPosition?}. From a socket without the cap it is dropped silently (no reply). The watch is never saved and goes with the socket\'s spectator entry: re-send it after a spectatorJoined full state without viewer.shoulder (a reconnect on a new socket, spectating another game and back, a deploy-survival adoption); re-spectating the same game from the same socket keeps it, and re-sending watchHand is idempotent. A stop (null) is always done (no reply while the table is suspended or frozen); after an unavailable refusal keep the selection and re-send after "Game resumed." or the next full state. docs/claude/spectators.md "Over-the-shoulder view".',
    },

    // Snapshot v2
    requestSnapshot: {
        payload: open({ requestId: anyOf(str({ minLength: 1, maxLength: 64 }), int()), customPics: { type: 'boolean' }, log: { type: 'boolean' } }, { optional: ['requestId', 'customPics', 'log'] }),
        optionalPayload: true, status: 'active', joi: 'requestSnapshot', rateLimit: 'requestSnapshot', sentBy: { web: true, ios: false },
        examples: [{}, { requestId: 'r1' }, { requestId: 7, customPics: false, log: false }], invalid: [{ requestId: 'x'.repeat(65) }, { requestId: '' }, { requestId: 1.5 }, { customPics: 'yes' }],
        notes: 'New in snapshot v2. Answered by stateSnapshot to this socket only. customPics is accepted and ignored since V1_REMOVALS #19 C (no snapshot carries an inline picture; web and iOS 1.2.0 send customPics:false). Web always sends {requestId, customPics:false, log:false}: "ping-*" its liveness ping after the tab was hidden > 5 s (item 15; a reconnect only when no reply arrives), "gap-*" on a seq gap (debounced: one in flight), "ack-*" when its bid/play got no answer for 5 s (item 16); every reply with a snapshot of its table is applied and rendered.',
    },

    // Profile
    getProfile: { ...scopePayload, status: 'active', joi: null, rateLimit: null, sentBy: both, examples: [{}, { scope: 'bots' }, { scope: 'all' }], notes: 'iOS from 1.2.2 (build 10): the own profile in the Account sheet; it always sends {scope} (human included), so every success carries the echo. Throttled in-handler (rateLimiter key getProfile, 20 / 10 s per socket); over the limit serverError {code:\'rateLimit\', handler:\'getProfile\'}, as the wrappers answer. ' + SCOPE_NOTE },
    updateProfilePic: { payload: open({ profilePic: int({ minimum: 1, maximum: 82 }) }), status: 'active', joi: 'updateProfilePic', rateLimit: 'updateProfilePic', sentBy: both, examples: [{ profilePic: 12 }], invalid: [{ profilePic: 0 }, { profilePic: 83 }, { profilePic: 500 }, {}], notes: 'iOS from 1.2.2 (build 10): Account sheet, Choose Avatar. Answered by profilePicUpdateResponse.' },
    uploadProfilePic: { payload: open({ imageData: str({ minLength: 1, maxLength: 682700 }) }), status: 'active', joi: 'uploadProfilePic', rateLimit: 'uploadProfilePic', notes: 'iOS from 1.2.2 (build 10): Account sheet, Upload Photo (a 200 px PNG data URL, cropped to a circle with 16% padding like the web\'s). Pipeline on (docs/avatars.md): decoded and re-encoded server-side; stored as a WebP data URL <= 256 px; undecodable or unsafe images are refused with the usual {success:false, message}.', sentBy: both, examples: [{ imageData: 'data:image/png;base64,iVBORw0KGgo=' }], invalid: [{}, { imageData: 5 }, { imageData: '' }] },
    getLeaderboard: { ...scopePayload, status: 'active', joi: null, rateLimit: null, sentBy: both, examples: [{}, { scope: 'bots' }, { scope: 'all' }], notes: 'Throttled in-handler (rateLimiter key getLeaderboard, one budget for every scope); over the limit replies leaderboardResponse with that scope\'s cached (possibly stale) result, else its fill in flight, else the existing {success:false, message} reply; never error. Served from a 60 s cache per scope, every scope invalidated on stats/picture/account changes. ' + SCOPE_NOTE },
    getRecords: { ...scopePayload, status: 'active', joi: null, rateLimit: null, sentBy: both, examples: [{}, { scope: 'bots' }, { scope: 'all' }], notes: 'Throttled in-handler (rateLimiter key getRecords, one budget for every scope); over the limit replies recordsResponse with that scope\'s cached (possibly stale) result, else its fill in flight, else the existing {success:false, message} reply; never error. Served from a 60 s cache per scope (per month), every scope invalidated when a game is recorded or an account deleted. ' + SCOPE_NOTE },
    searchPlayers: { payload: open({ query: str({ maxLength: 500 }) }), status: 'active', joi: 'searchPlayers', rateLimit: 'searchPlayers', sentBy: both, examples: [{ query: 'al' }, { query: '' }], invalid: [{}, { query: 5 }, { query: 'x'.repeat(501) }], notes: 'Web: the Players page, search as you type. iOS from the build after 1.2.8 (49): the main room Players sheet (owner 2026-11-27), the same {query} (trimmed, never blank), debounced 300 ms; neither sends a scope. Joi since V1_REMOVALS #18 (2026-11-11). A blank query answers {success:false} and a trimmed query longer than 50 (the username max) an empty list, in the handler.' },
    playerCards: { payload: open({ usernames: arr(str({ minLength: 1, maxLength: 50 }), { minItems: 1, maxItems: 100 }) }), status: 'active', joi: 'playerCards', rateLimit: 'playerCards', sentBy: both, examples: [{ usernames: ['alan'] }, { usernames: ['alan', 'kim', 'alan'] }], invalid: [{}, { usernames: [] }, { usernames: 'alan' }, { usernames: [''] }, { usernames: [5] }, { usernames: ['x'.repeat(51)] }, { usernames: Array.from({ length: 101 }, (_, i) => `p${i}`) }], notes: 'New (2026-11-27): the pictures of the Players page\'s online list (web PlayerSearchPage, iOS from the build after 1.2.8 (49): the Players sheet), whose names come from the presence events (onlineUsers, names only). Sent while the list shows (an empty search box): once when the page opens for every listed name, then (debounced 300 ms) for the names a change of the list adds; at most 100 names a request (more go in further requests), each name asked at most once per opening of the page, so a server that never answers (one before this event) costs one request per change and nothing else. Answered by playerCardsResponse to this socket only. Repeats are answered once; an unknown name is simply absent. No clientHello cap: a client that never sends it never gets the reply.' },
    getGameHistory: { payload: open({ before: int({ minimum: 1 }) }, { optional: ['before'] }), status: 'active', joi: 'getGameHistory', rateLimit: 'getGameHistory', sentBy: both, examples: [{}, { before: 1795000000000 }], invalid: [{ before: 'x' }, { before: 0 }, { before: 1.5 }], notes: 'New (2026-11-28, the hand history viewer; iOS from the build after 1.2.9 (58): the Account sheet\'s Game History): the asker\'s own finished games that kept their plays (gameRecords with `plays`: a base game that started with four people, never one with a native bot seat, never Get Your Bid, never an aborted game), newest first, 20 at a time. `before` (the last listed game\'s completedAt, ms) asks for the next page. Answered by gameHistoryResponse to this socket only. The profile\'s Game history button sends it. No clientHello cap: a client that never sends it never gets the reply.' },
    getGameDetail: { payload: open({ gameId: str({ minLength: 1, maxLength: 100 }) }), status: 'active', joi: 'getGameDetail', rateLimit: 'getGameDetail', sentBy: both, examples: [{ gameId: 'a1b2' }], invalid: [{}, { gameId: '' }, { gameId: 5 }, { gameId: 'x'.repeat(101) }], notes: 'New (2026-11-28, the hand history viewer; iOS from the build after 1.2.9 (58): the Account sheet\'s Game History): one game of the asker\'s history, with every hand\'s tricks. Answered by gameDetailResponse to this socket only; a game the asker did not play in answers exactly as one that does not exist (Game not found).' },
    addGameNote: { payload: open({ gameId: str({ minLength: 1, maxLength: 100 }), text: str({ minLength: 1, maxLength: 200 }) }), status: 'active', joi: 'addGameNote', rateLimit: 'addGameNote', sentBy: webOnly, examples: [{ gameId: 'a1b2', text: 'Great comeback on the 9.' }], invalid: [{}, { gameId: 'a1b2' }, { gameId: 'a1b2', text: '' }, { gameId: '', text: 'x' }, { gameId: 'a1b2', text: 'x'.repeat(201) }, { gameId: 5, text: 'x' }], notes: 'New (2026-12-06, game notes; server/socket/gameNotes.js; the web only): a player of a finished game adds a note to it from the results screen (the Victory / Defeat modal\'s Notes field). Only a game kept in Game History takes notes (a gameRecords entry with plays), only from one of its players, for 24 hours after it ended, at most 40 notes a game; the text is trimmed and profanity-filtered like chat. Answered by addGameNoteResponse to this socket; accepted, every player of the game who is online with the clientHello cap gameNotes (the sender too) then gets gameNotes with the whole list. Rate limit 10 / 30 s.' },
    getPlayerProfile: { payload: open({ username: str({ minLength: 1, maxLength: 100 }), scope: statsScope() }, { optional: ['scope'] }), status: 'active', joi: 'getPlayerProfile', rateLimit: 'getPlayerProfile', sentBy: both, examples: [{ username: 'alan' }, { username: '🤖 Mary' }, { username: 'alan', scope: 'all' }], invalid: [{}, { username: '' }, { username: 'x'.repeat(101) }], notes: 'iOS from 1.2.2 (build 10): the player profile sheet (chat long-press View Profile, a seat avatar tap, the online list), always with {scope}; a bot name is asked too and answers Player not found. Joi since V1_REMOVALS #18 (2026-11-11). Web asks from search rows, seat avatars and opponent plates (dataset.username, a bot name included). ' + SCOPE_NOTE + ' Joi accepts any scope value (lenient: the handler normalizes a non-string, null or unknown scope to human, echoed).' },

    // Tournament
    createTournament: { ...noPayload, status: 'active', joi: 'createTournament', rateLimit: 'createTournament', sentBy: both, examples: [{}] },
    joinTournament: {
        payload: open({ tournamentId: uuid(), seat: bool() }, { optional: ['seat'] }),
        status: 'active', joi: 'joinTournament', rateLimit: 'joinTournament', sentBy: both,
        examples: [{ tournamentId: '6f1c2b8e-7f0a-4c55-9d3e-2a1b0c9d8e7f' }, { tournamentId: '6f1c2b8e-7f0a-4c55-9d3e-2a1b0c9d8e7f', seat: true }],
        invalid: [{ tournamentId: 'x' }, {}, { tournamentId: '6f1c2b8e-7f0a-4c55-9d3e-2a1b0c9d8e7f', seat: 'x' }],
        notes: 'Since 2026-12-26 somebody new may join while the rounds are played too (phases starting, round_active, between_rounds; refused in the cut and once complete): tournamentJoined, the rounds they missed on the scoreboard (roundDetails missed: true; since 2026-12-27 a random score of that round without its best and worst fifth, before that its lowest), and the others on the roster. seat (additive 2026-12-26): asks for a bot\'s seat in the round being played too, for somebody new and for a member at none of its tables; answered by tournamentGameAssignment, then rejoinSuccess (server/socket/tournamentLateJoin.js), or by a private system tournamentMessage when there is none or it comes with the next hand (they have seen another seat\'s cards of this deal). A button sends it, never a reconnect: a restore\'s plain joinTournament takes no seat. The chat line /join (tournamentChat) does both for a client without the cap lateJoin.',
    },
    leaveTournament: { ...noPayload, status: 'active', joi: 'leaveTournament', rateLimit: 'leaveTournament', sentBy: both, examples: [{}] },
    tournamentReady: { ...noPayload, status: 'active', joi: 'tournamentReady', rateLimit: 'tournamentReady', sentBy: both, examples: [{}] },
    tournamentUnready: { ...noPayload, status: 'active', joi: 'tournamentUnready', rateLimit: 'tournamentUnready', sentBy: both, examples: [{}] },
    setTournamentRounds: {
        payload: open({ totalRounds: int({ minimum: 1, maximum: 5 }) }),
        status: 'active', joi: 'setTournamentRounds', rateLimit: 'setTournamentRounds', sentBy: both,
        examples: [{ totalRounds: 1 }, { totalRounds: 4 }, { totalRounds: 5 }],
        invalid: [{ totalRounds: 0 }, { totalRounds: 6 }, { totalRounds: 2.5 }, { totalRounds: '3' }, {}],
        notes: 'New (2026-11-25): the host picks the number of rounds, 1 to 5 (default 4), in the tournament lobby before Begin. Accepted: tournamentSettingsUpdated {totalRounds, by} and an unstored system tournamentMessage "<host> set the tournament to 3 rounds." to the room, then lobbiesUpdated; ready flags are kept; the same count again sends nothing. Refused with serverError: \'Not in a tournament\', \'Only the host can change the number of rounds\', \'Rounds can only change before the tournament begins\'. Web sends it from the lobby\'s Rounds picker (ui/screens/TournamentLobby.js); iOS from build 41 (the host\'s Rounds picker above Begin, Views/Tournament/TournamentRoundsPicker.swift, TournamentEmitter.setTournamentRounds).',
    },
    renameTournament: {
        payload: open({ name: str({ minLength: 1, maxLength: 50 }) }), status: 'active', joi: 'renameTournament', rateLimit: 'renameTournament', sentBy: both,
        examples: [{ name: 'Friday night' }],
        invalid: [{}, { name: '' }, { name: 'x'.repeat(51) }, { name: 7 }],
        notes: 'New (2026-12-08, owner; server/socket/lobbyNaming.js; the pencil on the web, and in the apps from iOS build 114, Views/Tournament/TournamentRenameAlert.swift): the tournament host renames it, lobby phase only (trimmed, profanity-filtered). Accepted: tournamentSettingsUpdated {totalRounds, by, name} and an unstored system tournamentMessage "<host> renamed the tournament to "<name>"." to the room, then lobbiesUpdated; the same name again sends nothing. Refused with serverError: \'Not in a tournament\', \'Only the host can rename the tournament\', \'The name can only change before the tournament begins\', \'The name cannot be empty\'. Wrapper limit 10 / 30 s per socket.',
    },
    cutForABuckDraw: {
        payload: open({ round: int({ minimum: 1, maximum: 10000 }), slot: { type: ['integer', 'null'], minimum: 0, maximum: 107 } }, { optional: ['slot'] }),
        status: 'active', joi: 'cutForABuckDraw', rateLimit: 'cutForABuckDraw', sentBy: both,
        examples: [{ round: 1, slot: 7 }, { round: 3, slot: null }, { round: 2 }],
        invalid: [{ round: 0, slot: 1 }, { round: 1, slot: -1 }, { round: 1, slot: 108 }, { round: 1, slot: 2.5 }, { round: '1', slot: 1 }, { slot: 1 }],
        notes: 'New (2026-11-25, Cut for a buck; server/socket/cutForABuck.js draw): a draw for the open round (the round of the last cutForABuckRound), the slot clicked in the face-down fan, or null for a random one. Answered by the room\'s cutForABuckDrew. Anything out of turn (no tournament, not phase cut, no open round, a stale round, not a player still in, a repeat, a spectator) is dropped silently (no serverError); a malformed payload gets the wrapper\'s serverError {code: \'validation\'}. Rate limit 10 / 10 s. Sent by the web (ui/cut/CutForABuck.js: a click on the fan sends the slot under the pointer, Enter / Space on the deck null) and iOS from build 41 (TournamentEmitter.cutForABuckDraw: a tap on the fan sends the slot under the finger, VoiceOver\'s Draw a card and the list\'s button null, and a tap after the server drew for me (away) null once a round, so the next round waits for me).',
    },
    beginTournament: { ...noPayload, status: 'active', joi: 'beginTournament', rateLimit: 'beginTournament', sentBy: both, examples: [{}] },
    beginNextRound: { ...noPayload, status: 'active', joi: 'beginNextRound', rateLimit: 'beginNextRound', sentBy: both, examples: [{}] },
    tournamentChat: { payload: open({ message: message() }), status: 'active', joi: 'chatMessage', rateLimit: 'chatMessage', sentBy: both, examples: [{ message: 'gl' }], invalid: [{ message: '' }], notes: 'Two lines are commands, never chat (exact, any case): /join (see joinTournament) and /start (the host, in the lobby phase: round 1 begins with the host and the ready members; the others sit it out).' },
    spectateTournament: { payload: open({ tournamentId: uuid() }), status: 'active', joi: 'spectateTournament', rateLimit: 'spectateTournament', sentBy: both, examples: [{ tournamentId: '6f1c2b8e-7f0a-4c55-9d3e-2a1b0c9d8e7f' }], invalid: [{ tournamentId: 'x' }] },
    spectateTournamentGame: { payload: open({ gameId: uuid() }), status: 'active', joi: 'spectateTournamentGame', rateLimit: 'spectateTournamentGame', sentBy: both, examples: [{ gameId: '6f1c2b8e-7f0a-4c55-9d3e-2a1b0c9d8e7f' }], invalid: [{ gameId: 'x' }] },
    returnToTournament: { ...noPayload, status: 'active', joi: 'returnToTournament', rateLimit: 'returnToTournament', sentBy: both, examples: [{}] },
    cancelTournament: { ...noPayload, status: 'active', joi: 'cancelTournament', rateLimit: 'cancelTournament', sentBy: both, examples: [{}] },

    // Safety
    reportUser: { payload: open({ username: uname(), reason: message(), context: str({ maxLength: 1000 }) }, { optional: ['context'] }), status: 'active', joi: 'reportUser', rateLimit: 'reportUser', sentBy: both, examples: [{ username: 'x', reason: 'spam', context: '' }, { username: 'x', reason: 'spam' }], invalid: [{ username: 'x', reason: '' }, { username: 'x', reason: 'spam', context: 'c'.repeat(1001) }, { reason: 'spam' }] },
    blockUser: { payload: open({ username: uname() }), status: 'active', joi: 'blockUser', rateLimit: 'blockUser', sentBy: both, examples: [{ username: 'x' }], invalid: [{ username: '' }, {}] },
    unblockUser: { payload: open({ username: uname() }), status: 'active', joi: 'unblockUser', rateLimit: 'unblockUser', sentBy: both, examples: [{ username: 'x' }], invalid: [{ username: 'x'.repeat(51) }] },

    // Game notifications (2026-12-17; server/socket/pushHandlers.js): a
    // device's push address for "Notify me when someone starts a game".
    // Joi in the handler (joiInHandler) so a bad payload is answered
    // pushDevice {on: false, refused}, never serverError; the wrapper's limit
    setPushDevice: {
        payload: open({ platform: enm('ios', 'macos', 'android'), token: str({ minLength: 1, maxLength: 512 }), environment: enm('sandbox', 'production'), on: bool() }, { optional: ['environment'] }),
        status: 'active', joi: null, joiInHandler: 'setPushDevice', rateLimit: 'setPushDevice', sentBy: iosOnly,
        examples: [
            { platform: 'ios', token: '0123456789abcdef'.repeat(4), environment: 'production', on: true },
            { platform: 'macos', token: '0123456789abcdef'.repeat(4), environment: 'sandbox', on: true },
            { platform: 'ios', token: '0123456789abcdef'.repeat(4), environment: 'production', on: false },
            { platform: 'android', token: 'fcm-device-token-example', on: true },
        ],
        invalid: [
            {}, { platform: 'ios', token: 'ab' }, { platform: 'web', token: 'ab', on: true }, { platform: 'ios', token: '', on: true },
            { platform: 'ios', token: 'a'.repeat(513), on: true }, { platform: 'ios', token: 'ab', environment: 'staging', on: true },
            { platform: 'ios', token: 'ab', on: 'yes' }, { platform: 'ios', token: 7, on: true }, { token: 'ab', on: true },
        ],
        notes: 'New (2026-12-17, game notifications: the per-device Settings switch "Notify me when someone starts a game", off by default; the clientHello cap newGamePush, $defs.clientCapNewGamePush). Sent by the iOS / iPadOS app (platform ios) and the Mac app (macos) when the switch turns on (after the OS permission is granted), again on every signed-in connect while it is on (tokens change), and with on false for the current token before the switch turns off, a sign-out or an account switch; Android (platform android, an FCM registration token) is accepted for the Android app to come; the web never sends it. token: an APNs device token as hex for ios / macos (refused otherwise), an opaque FCM registration token for android. environment (Apple only, ignored for android): sandbox from Debug builds, production from Release builds; absent on an Apple platform = production. Only from a signed-in socket. on true: the device is stored for this account (a token belongs to one username: one already stored for another account moves here; the switch stays per device); on false: the device row with this token is removed if it belongs to this account (otherwise nothing happens; still acked on false). Always answered by pushDevice to this socket only: {on} = whether the device is now registered for this account; {on: false, refused} when not signed in (refused "Sign in first"), the payload is invalid (schema, or an Apple token that is not hex: refused "Invalid device") or the database cannot take it now (refused "Try again later"). An Apple token is stored lowercase. An account keeps its 10 most recently registered devices. Over rateLimiter.setPushDevice (10 / 60 s): serverError rateLimit, as the wrapped events. With NEW_GAME_PUSH=false the server still stores and acks (it only stops sending notifications).',
    },

    testPush: {
        payload: open({ token: str({ minLength: 1, maxLength: 512 }), id: int({ minimum: 0, maximum: 2147483647 }) }, { optional: ['token', 'id'] }),
        optionalPayload: true,
        status: 'active', joi: null, joiInHandler: 'testPush', rateLimit: null, sentBy: iosOnly,
        examples: [{ token: '0123456789abcdef'.repeat(4), id: 1 }, { token: '0123456789abcdef'.repeat(4) }, {}],
        invalid: [{ token: '' }, { token: 7 }, { token: 'a'.repeat(513) }, { id: -1 }, { id: 1.5 }, { id: '1' }],
        notes: 'New (2026-12-18, the Settings button "Send a test notification" under "Notify me when someone starts a game"): one test notification to the signing-in account\'s own registered devices, so a player can see that game notifications reach a device without a second account. With token (this device\'s push token; an Apple token in either case), only that device\'s row of this account; without, every device of the account. The press is the opt-in: no online rule, no 5-minute gap, no block or Get Your Bid check; it still needs NEW_GAME_PUSH on and APNs / FCM credentials. Always answered by testPushResult to this socket only. A client offers the button only when pushDevice.caps carries testPush (the server cap; an older server never answers). The iOS / iPadOS and Mac apps send it; the web never does; Android later. id (additive, optional): the number of the press, echoed in testPushResult so a client can drop an answer to an older press (one that came after its own timeout, or after the switch went off). Joi in the handler (a bad payload is answered refused "Invalid device"); rateLimiter.testPush (3 / 60 s per socket) and, after the sign-in check, the account bucket testPushAccount (5 at once, then 5 a minute; a reconnect gets no fresh budget) are checked in the handler, so an extra press is answered refused "Try again in a minute", never serverError. Payload on the device: title "BAB Online", body "Test notification: game notifications work on this device.", kind "test" (contract/README.md "Game notifications (push)").',
    },

    // Voice relays (Joi checked in-handler since V1_REMOVALS #18: joiInHandler)
    voiceOffer: { payload: open({ targetSocketId: str({ minLength: 1, maxLength: 64 }), offer: open({ type: enm('offer', 'pranswer', 'answer', 'rollback'), sdp: str({ maxLength: 65536 }) }), username: { type: ['string', 'null'], maxLength: 100 } }, { optional: ['username'] }), status: 'active', joi: null, joiInHandler: 'voiceOffer', rateLimit: null, sentBy: both, examples: [{ targetSocketId: 's1', offer: { type: 'offer', sdp: 'v=0' }, username: 'alan' }, { targetSocketId: 's1', offer: { type: 'offer', sdp: 'v=0' }, username: '' }], invalid: [{ targetSocketId: '', offer: { type: 'offer', sdp: 'v=0' } }, { targetSocketId: 's1', offer: { type: 'bogus', sdp: 'v=0' } }, { targetSocketId: 's1', offer: { type: 'offer' } }, { targetSocketId: 's1', offer: { type: 'offer', sdp: 'x'.repeat(65537) } }, { targetSocketId: 'x'.repeat(65), offer: { type: 'offer', sdp: 'v=0' } }], notes: 'Forwarded only to a connected socket id (never a room) of a signed-in peer in the sender\'s lobby or game (entrant / seat owner; not a pure spectator), when neither user blocked the other, within the per-socket limit rateLimiter.voiceOffer (30 / 10 s), and when the payload passes validators.schemas.voiceOffer (joiInHandler, V1_REMOVALS #18), all checked in-handler; anything else is dropped silently (no reply, never error). iOS 1.1.0 sends username "" when it has none; the server forwards its own name.' },
    voiceAnswer: { payload: open({ targetSocketId: str({ minLength: 1, maxLength: 64 }), answer: open({ type: enm('offer', 'pranswer', 'answer', 'rollback'), sdp: str({ maxLength: 65536 }) }) }), status: 'active', joi: null, joiInHandler: 'voiceAnswer', rateLimit: null, sentBy: both, examples: [{ targetSocketId: 's1', answer: { type: 'answer', sdp: 'v=0' } }], invalid: [{ targetSocketId: 's1' }, { targetSocketId: 's1', answer: { type: 'answer', sdp: 7 } }, { targetSocketId: 7, answer: { type: 'answer', sdp: 'v=0' } }], notes: 'Forwarded only to a connected socket id (never a room) of a signed-in peer in the sender\'s lobby or game (entrant / seat owner; not a pure spectator), when neither user blocked the other, within the per-socket limit rateLimiter.voiceAnswer (30 / 10 s), and when the payload passes validators.schemas.voiceAnswer (joiInHandler, V1_REMOVALS #18), all checked in-handler; anything else is dropped silently (no reply, never error).' },
    voiceIceCandidate: { payload: open({ targetSocketId: str({ minLength: 1, maxLength: 64 }), candidate: open({ candidate: str({ maxLength: 4096 }), sdpMLineIndex: { type: ['integer', 'null'], minimum: 0, maximum: 1024 }, sdpMid: { type: ['string', 'null'], maxLength: 256 }, usernameFragment: { type: ['string', 'null'], maxLength: 256 } }, { optional: ['sdpMLineIndex', 'sdpMid', 'usernameFragment'] }) }), status: 'active', joi: null, joiInHandler: 'voiceIceCandidate', rateLimit: null, sentBy: both, examples: [{ targetSocketId: 's1', candidate: { candidate: 'candidate:1', sdpMLineIndex: 0, sdpMid: '0' } }, { targetSocketId: 's1', candidate: { candidate: 'candidate:1', sdpMLineIndex: 0, sdpMid: '0', usernameFragment: 'abcd' } }, { targetSocketId: 's1', candidate: { candidate: '', sdpMLineIndex: null, sdpMid: null } }], invalid: [{ targetSocketId: 's1', candidate: {} }, { targetSocketId: 's1', candidate: { candidate: 'c', sdpMLineIndex: -1 } }, { targetSocketId: 's1', candidate: { candidate: 'x'.repeat(4097) } }], notes: 'Forwarded only to a connected socket id (never a room) of a signed-in peer in the sender\'s lobby or game (entrant / seat owner; not a pure spectator), when neither user blocked the other, within the per-socket limit rateLimiter.voiceIceCandidate (300 / 10 s), and when the payload passes validators.schemas.voiceIceCandidate (joiInHandler, V1_REMOVALS #18), all checked in-handler; anything else is dropped silently (no reply, never error). Web sends RTCIceCandidate.toJSON() (usernameFragment, nulls), iOS 1.1.0 {candidate, sdpMLineIndex, sdpMid} ("" for a nil sdpMid).' },
    getVoiceIceServers: {
        payload: open({ requestId: str({ minLength: 1, maxLength: 64 }) }, { optional: ['requestId'] }),
        optionalPayload: true, status: 'active', joi: 'getVoiceIceServers', rateLimit: 'getVoiceIceServers', sentBy: both,
        examples: [{}, { requestId: 'ice-1' }],
        invalid: [{ requestId: '' }, { requestId: 'x'.repeat(65) }, { requestId: 7 }],
        notes: 'Answered by voiceIceServers to this socket only (requestId echoed). Web asks before its first peer connection of a voice session and again before the credentials expire. TURN credentials (Cloudflare Realtime, minted server-side, cached per user) only for a signed-in socket that is a voice peer now (in a lobby, or an entrant / seat owner of a game); everyone else, and every failure (env unset, Cloudflare timeout or error), gets the public STUN servers. iOS 1.1.0 does not send it (it hard-codes STUN); iOS 1.2.0 asks on every voice start and before its restart (Voice/IceServerStore.swift; V1_REMOVALS "iOS TURN").',
    },

    // Same room voice (2026-12-11; server/voice/sameRoom.js, docs/claude/voice.md
    // "Same room"). Joi, the limit, the cap and SAME_ROOM in the handler
    // (joiInHandler): a refused or invalid one is dropped silently, never error
    getVoiceSameRoom: {
        ...noPayload, status: 'active', joi: null, joiInHandler: 'getVoiceSameRoom', rateLimit: null, sentBy: both,
        examples: [{}],
        notes: 'New (2026-12-11, Same room; the clientHello cap sameRoom). Answered by voiceSameRoom {bootId, group, peers} to this socket when it has the cap, is signed in and SAME_ROOM is not off; peers are the people of its voice room (gameVoice.voiceRoomOf: a lobby, a game incl. an admitted voice spectator, a tournament table, a tournament\'s mesh or SFU room), [] outside voice. Anything else, or over rateLimiter.getVoiceSameRoom (30 / 10 s, in the handler), is dropped silently. Clients send it after voicePeerList, voicePeerJoined, sfuRoster and an sfuMember naming someone new (a page\'s first at once, then debounced 500 ms), and treat no answer within about 5 s on the same live socket as the feature being off. The same call checks the same-network hint (voiceSameRoomHint).',
    },
    setVoiceSameRoom: {
        payload: open({ username: uname(), on: bool(), restore: bool(), link: bool() }, { optional: ['restore', 'link'] }),
        status: 'active', joi: null, joiInHandler: 'setVoiceSameRoom', rateLimit: null, sentBy: both,
        examples: [{ username: 'grandma', on: true }, { username: 'grandma', on: false }, { username: 'grandma', on: false, link: true }, { username: 'grandma', on: true, restore: true }],
        invalid: [{}, { username: 'grandma' }, { username: '', on: true }, { username: 'x'.repeat(51), on: true }, { username: 'grandma', on: 'yes' }, { username: 'grandma', on: true, restore: 1 }, { username: 'grandma', on: false, link: 'yes' }],
        notes: 'New (2026-12-11, Same room; the clientHello cap sameRoom). Groups are the connected components of marked pairs (edges), at most 20 people. on true: an edge between me and username, only when username has a live socket in my exact voice room, is not me, neither side blocks the other, the merged group would hold no blocked pair and at most 20 people; otherwise refused. restore true: a re-assertion after a server restart (a new bootId), never refused (one let go is answered by a plain ack): only within the apart-grace of the process\'s first same-room call and never toward someone whose sockets are all in another voice context; the edge is made when the other end restored me too (no change notes), or its app in my room lacks the cap; otherwise it waits up to the grace, unseen, and the answer has no ack. on false: username me = I leave my group ("I am not in this room"); link true = only the edge between me and username (a note\'s Undo); otherwise username leaves the group (a panel tap), when username is in my group and neither blocks the other; the rest of the group stays one group (its pieces are linked again); already apart is a no-op, never refused. Answered by voiceSameRoom {bootId, group, ack} to the sender (refused: true when refused); everyone whose group changed gets voiceSameRoom on each capable socket, with change {by, on, with?} on those in the sender\'s voice context (not for a restore, a no-op or the sender). Over rateLimiter.setVoiceSameRoom (20 / 30 s), invalid, from a socket without the cap, or SAME_ROOM=off: dropped silently. Not a lobby act (no playAgain.settle).',
    },

    // Cloudflare SFU voice (2026-11-26; server/socket/sfuHandlers.js, the
    // client protocol in docs/claude/voice.md "SFU voice (server)"). Joi in
    // the handler (joiInHandler): every refusal is an sfuReply, never error
    sfuSession: {
        payload: open({ requestId: sfuReq() }), status: 'active', joi: null, joiInHandler: 'sfuSession', rateLimit: null, sentBy: both,
        examples: [{ requestId: 'sfu-1' }],
        invalid: [{}, { requestId: '' }, { requestId: 'x'.repeat(65) }],
        notes: SFU_NOTE + ' A new Cloudflare session for this member (replaces any it had: the old one\'s queued work answers superseded, and the room hears sfuMember session). Answered sfuReply op session {sessionId, sessionToken}; keep the token for sfuResume. Make one only when there is something to pull or to push (a muted listener in a room where nobody publishes needs none). Limit rateLimiter.sfuSession (12 / min).',
    },
    sfuPush: {
        payload: open({ requestId: sfuReq(), sessionId: ref('sfuSessionId'), offer: open({ type: konstStr('offer'), sdp: sfuSdp() }), mid: ref('sfuMid'), trackName: ref('sfuTrackName') }),
        status: 'active', joi: null, joiInHandler: 'sfuPush', rateLimit: null, sentBy: both,
        examples: [{ requestId: 'sfu-2', sessionId: 'abc123', offer: { type: 'offer', sdp: 'v=0' }, mid: '0', trackName: 'mic' }],
        invalid: [{ requestId: 'sfu-2', sessionId: 'abc123', offer: { type: 'answer', sdp: 'v=0' }, mid: '0', trackName: 'mic' }, { requestId: 'sfu-2', sessionId: 'a b', offer: { type: 'offer', sdp: 'v=0' }, mid: '0', trackName: 'mic' }, { requestId: 'sfu-2', sessionId: 'abc123', offer: { type: 'offer', sdp: 'v=0' }, mid: '0' }],
        notes: SFU_NOTE + ' Publish my one audio track (on my first unmute; a muted-at-start member pushes nothing): my offer with the sendonly transceiver\'s mid and a trackName ("mic"). Answered sfuReply op push {answer, tracks}; when my track has no errorCode the room hears sfuMember published. Another trackName / mid while one is published: already_published.',
    },
    sfuPull: {
        payload: open({ requestId: sfuReq(), sessionId: ref('sfuSessionId'), tracks: arr(obj({ sessionId: ref('sfuSessionId'), trackName: ref('sfuTrackName') }, { open: true }), { minItems: 1, maxItems: 64 }) }),
        status: 'active', joi: null, joiInHandler: 'sfuPull', rateLimit: null, sentBy: both,
        examples: [{ requestId: 'sfu-3', sessionId: 'abc123', tracks: [{ sessionId: 'def456', trackName: 'mic' }] }],
        invalid: [{ requestId: 'sfu-3', sessionId: 'abc123', tracks: [] }, { requestId: 'sfu-3', sessionId: 'abc123', tracks: [{ sessionId: 'def456', trackName: 'a b' }] }, { requestId: 'sfu-3', sessionId: 'abc123', tracks: [{ sessionId: 'def456' }] }],
        notes: SFU_NOTE + ' Pull other members\' published tracks (their roster sessionId + trackName), at most 64 per ask (Cloudflare\'s per-request limit). Only another member\'s CURRENT published track in my room is pulled, never one of a blocked pair, never one this session already pulls or is asking for (duplicate: close the mid you hold first); each track of the answer (sfuReply op pull) carries its mid or an errorCode, and a pull with failed tracks may still carry the SFU\'s offer, which must be answered (sfuRenegotiate).',
    },
    sfuRenegotiate: {
        payload: open({ requestId: sfuReq(), sessionId: ref('sfuSessionId'), answer: open({ type: konstStr('answer'), sdp: sfuSdp() }) }),
        status: 'active', joi: null, joiInHandler: 'sfuRenegotiate', rateLimit: null, sentBy: both,
        examples: [{ requestId: 'sfu-4', sessionId: 'abc123', answer: { type: 'answer', sdp: 'v=0' } }],
        invalid: [{ requestId: 'sfu-4', sessionId: 'abc123', answer: { type: 'offer', sdp: 'v=0' } }, { requestId: 'sfu-4', sessionId: 'abc123', answer: { type: 'answer', sdp: '' } }, { requestId: 'sfu-4', sessionId: 'abc123' }],
        notes: SFU_NOTE + ' My answer to the SFU\'s offer (from a pull, or a close that renegotiates). Answered sfuReply op renegotiate.',
    },
    sfuClose: {
        payload: open({ requestId: sfuReq(), sessionId: ref('sfuSessionId'), mids: arr(ref('sfuMid'), { minItems: 1, maxItems: 64 }), force: bool(), offer: open({ type: konstStr('offer'), sdp: sfuSdp() }) }, { optional: ['force', 'offer'] }),
        status: 'active', joi: null, joiInHandler: 'sfuClose', rateLimit: null, sentBy: both,
        examples: [{ requestId: 'sfu-5', sessionId: 'abc123', mids: ['1'], offer: { type: 'offer', sdp: 'v=0' } }, { requestId: 'sfu-5', sessionId: 'abc123', mids: ['1', '2'], force: true }],
        invalid: [{ requestId: 'sfu-5', sessionId: 'abc123', mids: [], force: true }, { requestId: 'sfu-5', sessionId: 'abc123', mids: ['a b'], force: true }, { requestId: 'sfu-5', sessionId: 'abc123', mids: ['1'], force: 'yes' }],
        notes: SFU_NOTE + ' Close tracks on my session by mid: negotiated (stop the transceivers, my offer; the answer comes back in sfuReply op close) or force: true (no SDP). Joi also requires the offer unless force is true. Closing my own published track unpublishes it (the room hears sfuMember unpublished).',
    },
    sfuIceRestart: {
        payload: open({ requestId: sfuReq(), sessionId: ref('sfuSessionId'), offer: open({ type: konstStr('offer'), sdp: sfuSdp() }) }),
        status: 'active', joi: null, joiInHandler: 'sfuIceRestart', rateLimit: null, sentBy: both,
        examples: [{ requestId: 'sfu-6', sessionId: 'abc123', offer: { type: 'offer', sdp: 'v=0' } }],
        invalid: [{ requestId: 'sfu-6', sessionId: 'abc123' }, { requestId: 'sfu-6', sessionId: 'abc123', offer: { type: 'answer', sdp: 'v=0' } }],
        notes: SFU_NOTE + ' An ICE restart on the same session (createOffer({iceRestart: true})): the server sends it through tracks/new re-declaring my published track (the undocumented form the 2026-11-26 spike found; PUT renegotiate with an offer answers 406). Answered sfuReply op iceRestart {answer}. A session that published nothing has no track to re-declare: no_local_track, make a new session instead.',
    },
    sfuResume: {
        payload: open({ requestId: sfuReq(), sessionId: ref('sfuSessionId'), sessionToken: str({ pattern: '^[A-Za-z0-9_-]{43}$' }), trackName: orNull(ref('sfuTrackName')), mid: orNull(ref('sfuMid')), pulls: arr(obj({ mid: ref('sfuMid'), sessionId: ref('sfuSessionId'), trackName: ref('sfuTrackName') }, { open: true }), { maxItems: 512 }) }, { optional: ['pulls'] }),
        status: 'active', joi: null, joiInHandler: 'sfuResume', rateLimit: null, sentBy: both,
        examples: [{ requestId: 'sfu-7', sessionId: 'abc123', sessionToken: 'a'.repeat(43), trackName: 'mic', mid: '0', pulls: [{ mid: '1', sessionId: 'def456', trackName: 'mic' }] }, { requestId: 'sfu-7', sessionId: 'abc123', sessionToken: 'a'.repeat(43), trackName: null, mid: null }],
        invalid: [{ requestId: 'sfu-7', sessionId: 'abc123', sessionToken: 'short', trackName: null, mid: null }, { requestId: 'sfu-7', sessionId: 'abc123', trackName: null, mid: null }, { requestId: 'sfu-7', sessionId: 'abc123', sessionToken: 'a'.repeat(43), mid: null }],
        notes: SFU_NOTE + ' Re-register a session I still hold (its PeerConnection alive) after my socket reconnected or the server restarted (a new bootId): the sessionToken sfuSession gave, my published track (both null when none; one null alone is invalid) and what I pull (so the server can enforce a later block). A token that does not prove the session is mine: bad_token. A session this server ended (I left the room, replaced it, sent sfuLeave, or my reconnect grace ran out; its pulls were closed at Cloudflare): session_gone, make a new one. Answered sfuReply op resume; the room hears sfuMember resumed (same session and track) or session.',
    },
    sfuLeave: {
        payload: open({ requestId: sfuReq(), sessionId: orNull(ref('sfuSessionId')) }, { optional: ['sessionId'] }),
        status: 'active', joi: null, joiInHandler: 'sfuLeave', rateLimit: null, sentBy: both,
        examples: [{ requestId: 'sfu-8', sessionId: 'abc123' }, { requestId: 'sfu-8' }],
        invalid: [{ requestId: 'sfu-8', sessionId: 'a b' }, { sessionId: 'abc123' }],
        notes: SFU_NOTE + ' I am done with my session (voice stops on this screen: no company, a page hide): the room hears sfuMember session (null) at once, instead of waiting for the reconnect grace, and the server closes what the session pulls at Cloudflare. Idempotent (a session that is not mine is ignored). Answered sfuReply op leave. Then close the PeerConnection; Cloudflare drops the session.',
    },

    // Admin panel (web; iOS from 1.2.2 build 10)
    adminRequest: {
        payload: open({
            requestId: str({ minLength: 1, maxLength: 64 }),
            action: enm(...ADMIN_ACTIONS),
            args: open({}),
        }, { optional: ['args'] }),
        status: 'active', joi: 'adminRequest', rateLimit: 'adminRequest', sentBy: both,
        examples: [
            { requestId: 'adm-1', action: 'searchPlayers', args: { query: 'alan' } },
            { requestId: 'adm-2', action: 'listAdmins' },
            { requestId: 'adm-4', action: 'listPlayers', args: {} },
            { requestId: 'adm-5', action: 'deleteAccount', args: { username: 'keyprobe00001', confirm: 'keyprobe00001' } },
            { requestId: 'adm-6', action: 'renameAccount', args: { username: 'alan2', newName: 'Alan T', confirm: 'Alan T' } },
            { requestId: 'adm-3', action: 'applyMerge', args: { target: 'Alan', sources: ['alan2'], planHash: 'a'.repeat(64), confirm: 'Alan' } },
        ],
        invalid: [{ requestId: '', action: 'listAdmins' }, { requestId: 'a', action: 'dropDatabase' }, { action: 'listAdmins' }, { requestId: 'a', action: 'listAdmins', args: 'x' }, { requestId: 'x'.repeat(65), action: 'listAdmins' }],
        notes: 'The admin panel (server/socket/adminHandlers.js). Answered by adminResponse to this socket only (requestId and action echoed). Authorized on EVERY request against the database (signed in, the account\'s current socket, its session still live, not a merged tombstone, isAdmin true); anyone else gets {ok:false, error:\'forbidden\'} for every action and target, before args are read, so a non-admin learns nothing. args are validated per action after that (adminHandlers ACTION_SCHEMAS; invalid -> {ok:false, error:\'invalid\'}). Each request writes one adminAudit entry (listAudit excepted). Wrapper limit 60/min (serverError {code:\'rateLimit\', handler:\'adminRequest\'}, never an adminResponse). Sent by the web panel and, from iOS 1.2.2 build 10, by the iOS admin panel (Networking/AdminApi.swift: the same requestId matching, 15 s timeout and 3 s rate-limit fail-fast; only on a connected socket whose sign-in or restore was answered, so a forbidden answer always means the access is gone). iOS 1.2.0 / 1.2.1 never send it. No platform check on the server: every socket is authorized the same way.',
    },
};

// Silence an unused-import lint in editors
void bool; void iosOnly;

module.exports = { c2s };
