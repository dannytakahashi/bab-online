/**
 * Update screen for the old App Store iOS builds: 1.0.0 (build 1, source
 * cc9059f; gated since 2026-11-11), 1.1.0 (build 2, source f05d264; gated
 * once 1.2.0 was live, MIN_IOS_BUILD 3), once 1.2.7 (build 41) was live
 * (owner decision 2026-11-25: hard-block the old versions; MIN_IOS_BUILD
 * 41), every 1.2.x build before it: 1.2.0 (3 to 6) to 1.2.6 (40, source
 * 51463a5), and since 1.2.9 (60) is live (2026-11-30; owner decision
 * 2026-11-30: everyone on 1.2.9 before VOICE_SFU=tournament goes on, whose
 * clientHello cap sfuVoice builds 58 and later send; MIN_IOS_BUILD 58) 1.2.7
 * (41, 42) and 1.2.8 (43 to 57, source 815cddb4). All a player on an old
 * build should see is "please update the app", while the app keeps its saved
 * session so the update finds the player signed in.
 *
 * Detection: positive identification only, fail open. Every iOS build opens
 * with HTTP long-polling through URLSession (Socket.IO-Client-Swift
 * `.forceWebsockets(false)`), whose default User-Agent is
 * `<CFBundleName>/<CFBundleVersion> CFNetwork/<v> Darwin/<v>`. Captured from
 * simulator builds of cc9059f and f05d264 (2026-11-11):
 *   1.0.0  "BAB%20Online/1 CFNetwork/3896.200.61 Darwin/27.2.0"
 *   1.1.0  "BAB%20Online/2 CFNetwork/3896.200.61 Darwin/27.2.0"
 *   1.2.0  "BAB%20Online/6 ..." (the App Store build since 2026-11-13: build 5
 *          + the new app icon; build 3 was uploaded, never submitted; build 4
 *          was pulled from review)
 *   1.2.1  "BAB%20Online/7 ..." on TestFlight; every later build the same
 *          form up to 1.2.8 "BAB%20Online/57 ..." and 1.2.9 ".../58 ..."
 *          (CFBundleName and the URLSession transport never changed)
 * The websocket upgrade request (Starscream) carries no User-Agent, but
 * socket.handshake keeps the polling handshake's headers for the socket's
 * life. A socket is gated only when that header parses as the iOS app with a
 * build number below MIN_IOS_BUILD (or as the Android app with one below its
 * own gate: "Android" below); a browser, a missing or unparseable header, and
 * iOS build 58 or later are never gated. `clientHello` cannot be the
 * signal: 1.0.0 and 1.1.0 never send it (and the gate registers no handler
 * for it, so a gated 1.2.x build's caps are never read).
 *
 * What 1.0.0 and 1.1.0 do with what they get (AuthSocketHandler.swift at
 * cc9059f and f05d264; the handlers below read the same keys in both):
 *   restoreSessionResponse {success:false}  CLEARS its saved token. Never sent.
 *   signInResponse {success:false, message} sets authState.error, which
 *       SignInView (and RegisterView) shows in red; credentials untouched.
 *       A plain socket.on, so an unrequested one is shown too.
 *   signUpResponse {success:false, message} the same on RegisterView.
 *   mainRoomJoined                            replaces the main room's chat
 *       (1.0.0 reads recentMessages, 1.1.0 recentMessages ?? messages),
 *       lobbies, games and tournaments (no navigation).
 *   leftGame / leftLobby / tournamentLeft     navigate to the main room
 *       (1.1.0 also sends joinMainRoom after leftGame / tournamentLeft, and
 *       MainRoomView.onAppear sends it; a leftGame inside a tournament game
 *       sends returnToTournament, which gets tournamentLeft).
 *   app-level `error`                         never sent (1.1.0 would toast it).
 * So a gated socket gets the update message on every screen it can be on:
 *   - sign-in / register (every cold start: SplashView 1.5 s, then SignInView;
 *     both SignInView.onAppear and RegisterView.onAppear clear
 *     authState.error, and switching between them sends nothing): signInResponse
 *     pushed PUSH_DELAYS_MS after connect, then every REPEAT_MS while the
 *     socket stays connected (so a trip to Register and back shows it again
 *     within REPEAT_MS), and as the reply to restoreSession, signIn and signUp
 *     (signUpResponse);
 *   - main room (a warm reconnect after a deploy or a long background):
 *     a mainRoomJoined whose only content is the message, pushed once and
 *     sent again on joinMainRoom;
 *   - game table / lobby (warm reconnect): the app's in-game Leave (`/leave`)
 *     gets leftGame, a lobby's Leave gets leftLobby, a tournament's leave /
 *     return gets tournamentLeft, so every way out lands in that main room.
 *     (No game-log copy: gameLogEntry is a room broadcast that carries seq.)
 *   - the draw (warm reconnect while "Draw for Deal" is up): 1.1.0's Leave
 *     cannot be reached during the draw (found in the 2026-11-12 live check;
 *     f05d264 GameContainerView). On a phone the corner Leave stays ENABLED
 *     but DrawPhaseView's full-screen `Color.black.opacity(0.7)` overlay sits
 *     above tablePane in gameContent's ZStack and takes every tap; on the
 *     Duo's vertical bar `leaveBarButton` is `.disabled(gameState.phase ==
 *     .draw)`. So do not audit this by searching for `.disabled`: what makes
 *     Leave unreachable on most devices is the overlay. Tap to Draw (`draw`)
 *     is the only way out and gets leftGame too (both builds send `draw`
 *     only from DrawPhaseView). A player who had
 *     already drawn before the deploy has no button left: force-quitting
 *     lands on sign-in with the message.
 *
 * iOS 1.2.0 to 1.2.6 (builds 3 to 40; read at 29f3536 (3), 83a3f8f (6),
 * ae9a95c (9), 523a1f9 (13), 6f29409 (30), 3c30c932 (39) and 51463a5 (40)):
 * every reply above lands the same way (the same AuthSocketHandler failure
 * branches setting authState.error, SignInView / RegisterView showing it in
 * red and clearing it onAppear, LobbySocketHandler's `recentMessages ??
 * messages`, leftGame -> joinMainRoom or returnToTournament, tournamentLeft ->
 * joinMainRoom, leftLobby -> MainRoomView.onAppear's joinMainRoom, the draw
 * overlay over Leave with Tap to Draw sending `draw`), and the gate never
 * answers restoreSession, so nothing clears the token: a cold start is
 * AppState's default .signIn under the splash (no restore timeout anywhere)
 * with the username pre-filled and the message under the password; a warm
 * reconnect keeps the screen it was on with isSessionReady false (from about
 * 1.2.1: New Game / Tournament / Join / Ready greyed) and a foreground after
 * the keep-alive always rebuilds the socket (its requestSnapshot probe is
 * never answered). They differ from 1.0.0 / 1.1.0 in one useful way: every
 * one shows `serverError {message}` as a 3 s toast on top of any screen it
 * is signed in on (SocketService.handleServerError; ContentView mounts the
 * toast layer while isAuthenticated, and from about 1.2.3 (30) on the
 * sign-in / register too; code 'rejected' with handler null is claimed by
 * no screen: the lobby / tournament re-entry claims want joinLobby /
 * joinAsSpectator / joinTournament, the profile and admin ones rateLimit;
 * routeTableError needs a table handler), so a table, a lobby, a tournament
 * lobby or the Account sheet says "update" before any Leave. So builds 3 to
 * 40 also get (`noticeKind` 'toast'):
 *   - that toast (`sendNotice`) with the main push and then once a minute, in
 *     updateRequired's slot (so the timed budget is unchanged), and as the
 *     reply to the taps a stale screen still allows (TOAST_REPLIES: chat on
 *     every screen, a bid or a card, Ready, Add Bot, New Game, Join, Spectate,
 *     a tournament's create / join), which otherwise go unanswered;
 *   - `deleteAccountResponse` / `changePasswordResponse {success:false,
 *     message}` for the Account sheet's Delete Account / Change Password
 *     (read by hand from 1.2.0 / 1.2.2 (10); never acted on).
 * Build 41 and later read `updateRequired` instead (`noticeKind` 'screen':
 * the full-screen update screen, which also answers their taps); 1.0.0 and
 * 1.1.0 get neither (noticeKind null: exactly their replies above).
 *
 * iOS 1.2.7 and 1.2.8 (builds 41 to 57; read at every build's archive commit,
 * 34014b99 (41) to 815cddb4 (57). UpdateRequired.swift, UpdateRequiredView,
 * ContentView, AuthState (the Keychain), AppState, LobbySocketHandler and
 * GameSocketHandler are the same file in all 17 (and in 1.2.9);
 * AuthSocketHandler and SocketService are the same in 41 to 49 (but for a
 * DEBUG line from 43) and in 50 to 57; TournamentSocketHandler changes only a
 * host toast from 43):
 *   updateRequired    ContentView draws UpdateRequiredView (opaque, zIndex 2, no
 *       dismiss, VoiceOver modal) over every screen: sign-in, main room, lobby,
 *       tournament lobby, table, spectator. The notice is process-wide and never
 *       cleared (a reconnect keeps it), so the first one settles the whole run;
 *       under the 1.3 s splash it shows at the hand-off. Its button opens
 *       `url` (accepted: https://apps.apple.com/, else the app's own link).
 *       Only a modal already up (a sheet, an alert) stays over it: every one
 *       can be closed (the admin sheets once their 15 s request times out).
 *   signInResponse / signUpResponse {success:false}  authState.error only (red
 *       on SignInView / RegisterView, under the update screen); token and
 *       screen untouched.
 *   restoreSessionResponse  never sent, so nothing clears the token. A cold start
 *       is the sign-in for 2 s, then the update screen. Builds 50 to 57 rebuild the
 *       connection when a restore goes unanswered (SocketService.restoreSent,
 *       #453: after 5, 10, 20, then every 30 s, no limit): the main push (2 s)
 *       comes before the first one, each new socket is gated again, and nothing
 *       else happens (the report it files is a clientError, ignored here). 41 to 49
 *       just stay connected.
 *   mainRoomJoined    the main room's lists and chat; no navigation.
 *   leftGame / leftLobby / tournamentLeft  as in 1.2.6: only as the reply to a Leave
 *       (the UIKit leave alert can be up over the update screen); they land in
 *       the main room, whose joinMainRoom gets the update-only room, under the
 *       update screen.
 *   deleteAccountResponse / changePasswordResponse {success:false, message}  the
 *       Account sheet, the one place a request can be made over the update
 *       screen: the message in red, as in 1.2.6 (unanswered they would spin 5 s /
 *       10 s and say nothing / "No answer from the server").
 *   serverError       never sent to them.
 *   tournamentGameAssignment  how a live call ends (`sendVoiceEnd`, 2026-12-01).
 *       Calls are peer to peer: nothing in the reconnect after a deploy ends one,
 *       and the update screen covers the table's, the lobby's and the tournament
 *       lobby's mute and Leave, so an unmuted player's mic would stay live with no
 *       way to mute (and a foreground would turn it on again). This is the one
 *       event that ends voice with no navigation: its handler is the same lines in
 *       every build 41 to 60 (read at each archive commit): changeRoom (every call
 *       closed, the mic track off, the audio session released, the gate's company
 *       forgotten, so nothing starts again: no peer is announced to a gated socket),
 *       then enterGameContext of a game that does not exist
 *       (VOICE_END_ID): the table under the update screen is emptied, the screen,
 *       the token and the rest stay. Sent once per socket, right after the main
 *       push's updateRequired, so a call is never cut without its reason on screen.
 *       With no call it only sets that table id (a cold start included). The empty
 *       table counts as a tournament's: a Leave alert already up over the update
 *       screen gets leftGame, so returnToTournament, so tournamentLeft, and within
 *       2 minutes of a serverShutdown its "Server restarted" alert (OK closes it).
 *       leftGame / leftLobby / tournamentLeft unasked would end voice too, but they
 *       move a sign-in screen to the main room and always bring that alert. Builds
 *       3 to 40 do not need it: their mute and Leave stay reachable under the toast.
 *       A build after 60 that changes its tournamentGameAssignment handler must be
 *       checked here before BAB_MIN_IOS_BUILD or MIN_IOS_BUILD passes it.
 *       Checked: the builds with clientHello cap sfuTables. Their handler also wants
 *       voice after changeRoom (ensureStarted: a seat's screen can be up already),
 *       and the table's screen says again who is there after every room change. Voice
 *       still ends, an SFU session too, and nothing starts it: the emptied table names
 *       nobody and the tournament lobby's lists are cleared (SfuVoiceTests.swift,
 *       testTheUpgradeGatesVoiceEnd...). Read, not tested: a game lobby does not say
 *       its company again, and on the main room voice is left wanted with nobody there.
 *
 * Nothing else is registered for a gated socket (setupSocketHandlers returns
 * before its handlers), so every other event is ignored: it never signs in,
 * is never registered as online, never joins a room, never touches a game,
 * lobby or tournament. Every emit is rate limited per socket.
 *
 * "You'll stay signed in": sessions expire SESSION_TTL_MS after lastUsedAt
 * (utils/sessionTokens.js), and before the gate every launch of an old build
 * refreshed it through restoreSession. So the first restoreSession of a gated
 * socket does the one database touch the gate makes: it reads the user's
 * sessions and, for a token verifySession accepts, moves that one entry's
 * lastUsedAt to now (an atomic arrayFilters $set; nothing else on the user
 * changes: no socketId, no registerUser, no restoreSessionResponse). A player
 * who keeps opening an old build therefore keeps the session the update
 * restores (every build keeps it in the Keychain service com.bab-online.auth
 * under the same accounts). A token that is
 * not accepted (expired, evicted by MAX_SESSIONS, a merged account) gets the
 * signed-out message from then on. A database error changes nothing.
 *
 * updateRequired {message, url} (2026-11-25, additive, private): to a gated
 * iOS build 41 or later, or a gated Android app, only (41 to 57 since MIN_IOS_BUILD 58; later ones when
 * BAB_MIN_IOS_BUILD passes them), pushed with the main push and then once a
 * minute (it counts toward the same per-socket emit limit, and the timed
 * pushes stay under it). From build 41 the app shows it as a full-screen
 * update screen with an App Store button (keeping its session), so it is told
 * on every screen, not only on sign-in. Builds 1 to 40 have no handler for it.
 *
 * Android (owner 2026-12-01; the app is PR #490, not in Google Play yet).
 * Same rules: positive identification, fail open. The app's OkHttp client sets
 *   "BABOnlineAndroid/<versionName> (build <versionCode>)"
 * (ServerConfig.userAgent) in an application interceptor, which OkHttp runs for
 * the polling requests and for the websocket upgrade, and engine.io keeps the
 * request that opened the connection (Socket.request; socket.handshake.headers),
 * so the header is there for a polling handshake (kept through the upgrade) and
 * for a websocket-only one (both tested). That form is frozen: anything that is
 * not exactly it, a versionCode of 0 included, is not the Android app and is
 * never gated. Its versionCode is socket.data.androidBuild, never
 * socket.data.appBuild (iOS only): the two count separately, so an iOS rule
 * (tournamentVoice.iosBuild, the client error log) never reads an Android number.
 * MIN_ANDROID_BUILD is 0: nothing is gated today. BAB_MIN_ANDROID_BUILD (env,
 * read at each connection) raises the gate, never lowers it (minAndroidBuild).
 * It must be a plain whole number at most MAX_ENV_STEP above the constant;
 * anything else ('abc', '-5', '5x', '1e9', a date, 999999) is ignored and
 * warned about at startup, so a typo gates nobody instead of everybody. (A
 * wrong number inside that range still gates every app below it, as it must:
 * take the variable out, or UPGRADE_GATE=off.) BAB_MIN_IOS_BUILD is parsed
 * more loosely (parseInt, no ceiling): letters and negatives are ignored there
 * too, but '5x' reads as 5 and a huge number does gate every iOS build.
 * A gated Android socket is handled as a gated iOS build 41 or later ('screen'):
 * the same replies and pushes but one (sendVoiceEnd, below), with the Google Play
 * texts and url (ANDROID_UPDATE_MESSAGE, PLAY_STORE_URL). Read in the app at ffb60c66: it
 * has handlers for updateRequired (an update box over the screen, memory only),
 * signInResponse / signUpResponse {success:false} (the red line), mainRoomJoined
 * (lists and chat, no navigation), leftGame / leftLobby / tournamentLeft (to the
 * main room, then joinMainRoom) and the two Account refusals; of what a server
 * sends on its own only restoreSessionResponse {success:false} and forceLogout
 * clear its saved token, and the gate sends neither. It rebuilds a connection
 * whose restore goes unanswered (5, 10, 20, then every 30 s), as iOS 50 to 57 do.
 * It never gets sendVoiceEnd: what tournamentGameAssignment does there (read at
 * 72f1bb18, SocketService.kt) is not what iOS does. voice.changeRoom() closes
 * every peer call and leaves an SFU session, as on iOS, but the handler then
 * builds an empty entrant's table for the id and always calls setScreen(GAME):
 * from the sign-in, the main room or a lobby the app, signed in or not, lands on
 * an empty table (which also shuts the open sheets and drops the tournament lobby's
 * voice notice), and refreshVoiceCompany there keeps voice wanted. Its update box
 * lets Back through to that table's Leave dialog (leftGame, returnToTournament,
 * tournamentLeft, and within 2 minutes of a serverShutdown the "Server Restarted"
 * alert over the box). So the server never ends an Android app's voice: the app must,
 * when its update screen shows (72f1bb18 does not yet: a requirement on PR #490 before
 * its first release).
 *
 * BAB_MIN_IOS_BUILD (env, read at each connection) raises the gate without a
 * deploy (release day: the new build is live, the old ones are gated from
 * Railway's environment); it can never lower it below MIN_IOS_BUILD
 * (minIosBuild). Logged at startup when set. At or below this constant (58)
 * the env var does nothing and can be removed from Railway (or left: it
 * cannot lower the gate).
 *
 * Kill switch: UPGRADE_GATE=off (also false / 0 / disabled / no), read at each
 * connection. Telemetry: one info line per gated connection (build, the
 * username it sent if any; never a token or password), plus the parsed build
 * of every iOS and Android socket (adoption).
 */

'use strict';

const { socketLogger } = require('../utils/logger');
const { safeTimeout, safeInterval } = require('../utils/safeTimer');
const { getUsersCollection } = require('../database');
const { verifySession } = require('../utils/sessionTokens');
// The kill switch, shared with server/game/pacing.js (the solo overlay)
const { gateEnabled } = require('../utils/upgradeGateSwitch');

/**
 * First iOS build number that is never gated: 58, the first 1.2.9 build (58
 * and 59 were TestFlight builds, 60 is live since 2026-11-30; owner decision
 * 2026-11-30). Gated: 1.0.0 (1), 1.1.0 (2) and every 1.2.x build before
 * 1.2.9: 1.2.0 (3 to 6) to 1.2.8 (43 to 57).
 */
const MIN_IOS_BUILD = 58;

/** First build that shows a `serverError` as a toast (1.2.0 build 3, 29f3536). */
const TOAST_MIN_BUILD = 3;
/** First build with the full-screen update screen for `updateRequired` (1.2.7, 41). */
const UPDATE_SCREEN_BUILD = 41;

/**
 * What a gated iOS build can be told on any screen (Android: always 'screen'): 'screen' (updateRequired),
 * 'toast' (serverError) or null (1.0.0 / 1.1.0: only the replies they read).
 */
function noticeKind(build) {
    if (build >= UPDATE_SCREEN_BUILD) return 'screen';
    if (build >= TOAST_MIN_BUILD) return 'toast';
    return null;
}

/**
 * The taps a stale 1.2.x screen still allows that the gate otherwise leaves
 * unanswered; each gets the build's notice (the toast, or the update screen).
 * chatMessage is handled with /leave (anything but /leave gets it too).
 */
const TOAST_REPLIES = Object.freeze([
    'mainRoomChat', 'lobbyChat', 'tournamentChat', 'playerBid', 'playCard', 'playerReady', 'addBot',
    'createLobby', 'joinLobby', 'joinAsSpectator', 'createTournament', 'joinTournament',
]);

/**
 * The gate in force: MIN_IOS_BUILD, or BAB_MIN_IOS_BUILD when that is higher
 * (an env override can only raise the gate: a lower value never un-gates
 * builds 1 to 57). Read per connection.
 */
function minIosBuild() {
    return Math.max(MIN_IOS_BUILD, Number.parseInt(process.env.BAB_MIN_IOS_BUILD, 10) || 0);
}
if (process.env.BAB_MIN_IOS_BUILD) {
    socketLogger.info('Upgrade gate: BAB_MIN_IOS_BUILD set', { env: String(process.env.BAB_MIN_IOS_BUILD).slice(0, 16), minIosBuild: minIosBuild() });
}

/**
 * First Android versionCode that is never gated: 0, nothing is gated (owner
 * 2026-12-01). Raise it only once the build that becomes the floor is live in
 * Google Play.
 */
const MIN_ANDROID_BUILD = 0;
/** How far above MIN_ANDROID_BUILD the env may go; a higher value is taken for a typo. */
const MAX_ENV_STEP = 100;

/**
 * BAB_MIN_ANDROID_BUILD as a number, or null when unset or not usable: not a
 * plain whole number, or more than MAX_ENV_STEP above the constant (`floor`,
 * a parameter so the tests can use one above 0).
 */
function androidEnvBuild(env = process.env, floor = MIN_ANDROID_BUILD) {
    const raw = env.BAB_MIN_ANDROID_BUILD;
    if (typeof raw !== 'string' || !/^\s*\d{1,9}\s*$/.test(raw)) return null;
    const n = Number(raw);
    return n <= floor + MAX_ENV_STEP ? n : null;
}

/**
 * The Android gate in force: MIN_ANDROID_BUILD, or BAB_MIN_ANDROID_BUILD when
 * that is higher (the env can only raise the gate, and a value androidEnvBuild
 * refuses changes nothing). Read per connection.
 */
function minAndroidBuild(env = process.env, floor = MIN_ANDROID_BUILD) {
    return Math.max(floor, androidEnvBuild(env, floor) ?? 0);
}
if (process.env.BAB_MIN_ANDROID_BUILD) {
    const fields = { env: String(process.env.BAB_MIN_ANDROID_BUILD).slice(0, 16), minAndroidBuild: minAndroidBuild() };
    if (androidEnvBuild() === null) socketLogger.warn('Upgrade gate: BAB_MIN_ANDROID_BUILD ignored (not a whole number, or too high)', fields);
    else socketLogger.info('Upgrade gate: BAB_MIN_ANDROID_BUILD set', fields);
}

/** updateRequired.url: the App Store page (client/src/boot/deviceGate.js APP_STORE_URL). */
const APP_STORE_URL = 'https://apps.apple.com/app/id6759510890';
/** sendVoiceEnd's game and tournament id: no game ever has it. */
const VOICE_END_ID = 'updateRequired';

// Short: SignInView shows it as a caption that truncates once the keyboard
// is up (measured: about 2 lines at 375 pt wide), and as one main-room chat line
const UPDATE_MESSAGE = "Update required. Please update BAB Online in the App Store. You'll stay signed in.";
/** For a socket that sent no restoreSession (no saved session to keep). */
const UPDATE_MESSAGE_SIGNED_OUT = 'Update required. Please update BAB Online in the App Store.';
/**
 * The same for the Android app. The Google Play listing does not exist yet
 * (2026-12-01): the link is the one its applicationId will have.
 */
const PLAY_STORE_URL = 'https://play.google.com/store/apps/details?id=com.babonline.android';
const ANDROID_UPDATE_MESSAGE = "Update required. Please update BAB Online in Google Play. You'll stay signed in.";
const ANDROID_UPDATE_MESSAGE_SIGNED_OUT = 'Update required. Please update BAB Online in Google Play.';
/** What a gated app is told, by its platform. */
const APPS = Object.freeze({
    ios: { label: 'iOS', url: APP_STORE_URL, signedIn: UPDATE_MESSAGE, signedOut: UPDATE_MESSAGE_SIGNED_OUT },
    android: { label: 'Android', url: PLAY_STORE_URL, signedIn: ANDROID_UPDATE_MESSAGE, signedOut: ANDROID_UPDATE_MESSAGE_SIGNED_OUT },
});
const SENDER = 'BAB Online';

// Unsolicited signInResponse pushes after connect (ms). Not game pacing: the
// first can land under the 1.5 s splash (SignInView.onAppear clears it), the
// later ones after it.
const PUSH_DELAYS_MS = Object.freeze([300, 2000, 5000]);
/** The push that also carries the main-room copy and the log line. */
const MAIN_PUSH = 1;
// After the last of those, signInResponse again every REPEAT_MS while the
// socket is connected: the app's screen changes send nothing, so this is the
// only way to put the message back after Register -> Sign In clears it.
const REPEAT_MS = 6000;
// At most EMIT_LIMIT gate emits per socket per EMIT_WINDOW_MS (taps on Sign In,
// a client looping on something); over it, emits are dropped silently. The
// timed pushes stop at EMIT_LIMIT - REPLY_RESERVE, so replies always have room.
const EMIT_LIMIT = 21;
const REPLY_RESERVE = 6;
const EMIT_WINDOW_MS = 60 * 1000;
// updateRequired again with every UPDATE_EVERY-th repeat (once a minute)
const UPDATE_EVERY = 10;

const UA_MAX = 512;
// "BAB%20Online/<digits> ... CFNetwork/<v> ... Darwin/<v>": the product token
// must lead and the build must be a plain integer (a dotted or other
// CFBundleVersion fails to parse and is never gated)
const IOS_UA = /^BAB(?:%20| )Online\/(\d{1,9}) (?:.* )?CFNetwork\/\d[\d.]* (?:.* )?Darwin\/\d[\d.]*(?: |$)/;

/**
 * Parse the iOS app's URLSession User-Agent.
 * @returns {{client: 'ios', build: number} | null} null for anything else
 */
function parseIosUserAgent(ua) {
    if (typeof ua !== 'string' || ua.length === 0 || ua.length > UA_MAX) return null;
    const m = IOS_UA.exec(ua);
    if (!m) return null;
    const build = Number(m[1]);
    if (!Number.isSafeInteger(build)) return null;
    return { client: 'ios', build };
}

// "BABOnlineAndroid/<versionName> (build <versionCode>)" and nothing else: a
// positive versionCode, no leading zero (Play's highest is 2100000000)
const ANDROID_UA = /^BABOnlineAndroid\/([\w.+-]{1,32}) \(build ([1-9]\d{0,9})\)$/;
const ANDROID_BUILD_MAX = 2147483647; // versionCode is an int

/**
 * Parse the Android app's User-Agent.
 * @returns {{client: 'android', build: number, version: string} | null} null for anything else
 */
function parseAndroidUserAgent(ua) {
    if (typeof ua !== 'string' || ua.length === 0 || ua.length > UA_MAX) return null;
    const m = ANDROID_UA.exec(ua);
    if (!m) return null;
    const build = Number(m[2]);
    if (build > ANDROID_BUILD_MAX) return null;
    return { client: 'android', build, version: m[1] };
}

/** The handshake's User-Agent, or undefined (never throws). */
function handshakeUserAgent(socket) {
    try {
        const ua = socket?.handshake?.headers?.['user-agent'];
        return typeof ua === 'string' ? ua : undefined;
    } catch {
        return undefined;
    }
}


/** Is this the old iOS build? Positive identification only. */
function isOutdatedIosApp(ua) {
    const app = parseIosUserAgent(ua);
    return app !== null && app.build < minIosBuild();
}

/** Is this an outdated Android app? Positive identification only. */
function isOutdatedAndroidApp(ua) {
    const app = parseAndroidUserAgent(ua);
    return app !== null && app.build < minAndroidBuild();
}

/** Below its own platform's gate? (`app`: either parser's result) */
function outdated(app) {
    return app.build < (app.client === 'android' ? minAndroidBuild() : minIosBuild());
}

const str = (v, max = 64) => (typeof v === 'string' ? v.slice(0, max) : null);

/**
 * Called first for every connection (setupSocketHandlers). Records the
 * parsed iOS build on socket.data.appBuild, the Android one on
 * socket.data.androidBuild (never in each other's place); gates the socket
 * when it is an old build and the gate is on.
 * @returns {boolean} true when the socket is gated (register nothing else)
 */
function gate(socket) {
    const ua = handshakeUserAgent(socket);
    const app = parseIosUserAgent(ua) || parseAndroidUserAgent(ua);
    if (!app) return false;
    if (app.client === 'android') {
        if (socket.data) socket.data.androidBuild = app.build;
        socketLogger.info('Android app connected', { socketId: socket.id, build: app.build, version: app.version });
    } else {
        if (socket.data) socket.data.appBuild = app.build;
        socketLogger.info('iOS app connected', { socketId: socket.id, build: app.build });
    }
    if (!outdated(app)) return false;
    if (!gateEnabled()) return false;
    if (typeof socket.on !== 'function' || typeof socket.emit !== 'function') return false;
    attach(socket, app);
    return true;
}

function attach(socket, app) {
    const texts = APPS[app.client];
    const st = {
        username: null, restored: false, sessionValid: null, refreshTried: false,
        logged: false, emits: [], timers: [], interval: null, connected: true,
    };

    const send = (event, payload, reserve = 0) => {
        if (!st.connected) return;
        const now = Date.now();
        while (st.emits.length && now - st.emits[0] >= EMIT_WINDOW_MS) st.emits.shift();
        if (st.emits.length >= EMIT_LIMIT - reserve) return;
        st.emits.push(now);
        if (payload === undefined) socket.emit(event); else socket.emit(event, payload);
    };
    // "You'll stay signed in" only while the saved session is (or may be) valid
    const message = () => (st.restored && st.sessionValid !== false ? texts.signedIn : texts.signedOut);
    const note = (data) => {
        const u = str(data?.username);
        if (u) st.username = u;
    };
    // One info line per gated connection that lived to the main push or sent
    // a username; a socket the app dropped at once (its foreground
    // forceReconnect replaces the launch socket) is debug only
    const logOnce = (quiet = false) => {
        if (st.logged) return;
        st.logged = true;
        const fields = { socketId: socket.id, build: app.build, username: st.username, savedSession: st.restored };
        if (quiet && !st.username) socketLogger.debug(`Upgrade gate: outdated ${texts.label} app (dropped at once)`, fields);
        else socketLogger.info(`Upgrade gate: outdated ${texts.label} app`, fields);
    };

    function sendUpdateMessage(reserve = 0) {
        send('signInResponse', { success: false, message: message() }, reserve);
    }
    // The notice this build shows on any screen: iOS 41 and later and every
    // Android build the full-screen update screen (updateRequired), iOS 3 to 40 a toast
    // (serverError), 1.0.0 / 1.1.0 nothing. Timed: with the main push, then
    // once a minute (every UPDATE_EVERY-th repeat), so the timed pushes stay
    // within EMIT_LIMIT - REPLY_RESERVE in any window (13 signInResponse /
    // mainRoomJoined + 1 in the first minute, + 1 voice end on iOS 41+, never on Android); as a reply, from the budget
    // every reply shares
    const kind = app.client === 'android' ? 'screen' : noticeKind(app.build);
    function sendNotice(reserve = 0) {
        if (kind === 'screen') sendUpdateRequired(reserve);
        else if (kind === 'toast') sendToast(reserve);
    }
    function sendUpdateRequired(reserve) {
        send('updateRequired', { message: message(), url: texts.url }, reserve);
    }
    // ends an iOS 41+ app's calls (its mute and Leave are under the update screen; see the
    // header). Never Android: it would move the app to an empty table ("Android" there)
    function sendVoiceEnd(reserve) {
        send('tournamentGameAssignment', { gameId: VOICE_END_ID, tournamentId: VOICE_END_ID, roundNumber: 1 }, reserve);
    }
    // code 'rejected' and handler null: no screen claims it and no table
    // resyncs for it (see the header), so it is only the toast
    function sendToast(reserve) {
        send('serverError', { code: 'rejected', message: message(), handler: null }, reserve);
    }
    // Delete Account / Change Password in the Account sheet (builds 3 to 57
    // read these by hand; nothing is deleted or changed). On 41 and later the
    // sheet stays up over the update screen, so this is what tells its user
    function replyAccount(event) {
        send(event, { success: false, message: message() });
    }
    function replySignUp() {
        send('signUpResponse', { success: false, message: message() });
    }
    function sendMainRoom() {
        const line = [{ username: SENDER, message: message(), timestamp: Date.now() }];
        send('mainRoomJoined', {
            // recentMessages: the key 1.0.0 reads first (the main-room
            // handlers no longer send it: V1_REMOVALS #13)
            messages: line, recentMessages: line, lobbies: [], onlineCount: 0, onlineUsers: [], inProgressGames: [], tournaments: [],
        });
    }
    function replyLeave(event) {
        send(event, event === 'leftGame' ? undefined : {});
    }

    socket.on('restoreSession', (data) => {
        st.restored = true;
        note(data);
        sendUpdateMessage();
        if (!st.refreshTried) {
            st.refreshTried = true;
            refreshSession(data).then((valid) => {
                if (valid !== null) st.sessionValid = valid;
            });
        }
    });
    socket.on('signIn', (data) => { note(data); sendUpdateMessage(); });
    socket.on('signUp', (data) => { note(data); replySignUp(); });
    socket.on('joinMainRoom', () => sendMainRoom());
    // The in-game Leave button sends the /leave chat command; any other line
    // gets the notice (a 1.2.x build's typed chat would vanish otherwise)
    socket.on('chatMessage', (data) => {
        if (typeof data?.message === 'string' && data.message.trim().toLowerCase() === '/leave') replyLeave('leftGame');
        else sendNotice();
    });
    if (kind) {
        for (const event of TOAST_REPLIES) socket.on(event, () => sendNotice());
        socket.on('deleteAccount', () => replyAccount('deleteAccountResponse'));
        socket.on('changePassword', () => replyAccount('changePasswordResponse'));
    }
    // Tap to Draw: the only control a stale draw screen leaves (1.1.0's Leave
    // is covered by the draw overlay on phones, disabled on the Duo's bar)
    socket.on('draw', () => replyLeave('leftGame'));
    socket.on('leaveLobby', () => replyLeave('leftLobby'));
    socket.on('leaveTournament', () => replyLeave('tournamentLeft'));
    socket.on('returnToTournament', () => replyLeave('tournamentLeft'));
    socket.on('disconnect', () => {
        st.connected = false;
        for (const t of st.timers) clearTimeout(t);
        st.timers = [];
        if (st.interval) clearInterval(st.interval);
        st.interval = null;
        logOnce(true);
    });

    const last = PUSH_DELAYS_MS.length - 1;
    let repeats = 0;
    PUSH_DELAYS_MS.forEach((ms, i) => {
        const t = safeTimeout(() => {
            sendUpdateMessage(REPLY_RESERVE);
            if (i === MAIN_PUSH) {
                sendMainRoom();
                sendNotice(REPLY_RESERVE);
                if (kind === 'screen' && app.client === 'ios') sendVoiceEnd(REPLY_RESERVE);
                logOnce();
            }
            if (i === last && st.connected) {
                st.interval = safeInterval(() => {
                    sendUpdateMessage(REPLY_RESERVE);
                    if (++repeats % UPDATE_EVERY === 0) sendNotice(REPLY_RESERVE);
                }, REPEAT_MS, 'upgradeGateRepeat');
                if (typeof st.interval?.unref === 'function') st.interval.unref();
            }
        }, ms, 'upgradeGatePush');
        if (typeof t?.unref === 'function') t.unref();
        st.timers.push(t);
    });
}

/**
 * Keep a gated device's saved session alive: for a token verifySession
 * accepts, set that one entry's lastUsedAt to now. Never throws.
 * @returns {Promise<boolean|null>} true: refreshed; false: not a live session
 *   (expired, evicted, unknown user, merged account); null: not checked
 *   (bad payload, no database, a database error)
 */
async function refreshSession(data) {
    const username = typeof data?.username === 'string' ? data.username : null;
    const token = typeof data?.sessionToken === 'string' ? data.sessionToken : null;
    if (!username || !token || username.length > 64 || token.length > 128) return null;
    try {
        const users = getUsersCollection();
        if (!users) return null;
        const user = await users.findOne({ username }, { projection: { sessionTokens: 1, sessionToken: 1, mergedInto: 1 } });
        if (!user || user.mergedInto) return false;
        const now = new Date();
        const session = verifySession(user, token, now);
        if (!session) return false;
        // a legacy plaintext sessionToken has no expiry: nothing to refresh
        if (!(user.sessionTokens || []).some((e) => e && e.hash === session.hash)) return true;
        await users.updateOne(
            { username, 'sessionTokens.hash': session.hash },
            { $set: { 'sessionTokens.$[s].lastUsedAt': now } },
            { arrayFilters: [{ 's.hash': session.hash }] },
        );
        return true;
    } catch (err) {
        socketLogger.debug('Upgrade gate: session refresh failed', { error: err?.message });
        return null;
    }
}

module.exports = {
    MIN_IOS_BUILD,
    TOAST_MIN_BUILD,
    UPDATE_SCREEN_BUILD,
    TOAST_REPLIES,
    noticeKind,
    APP_STORE_URL,
    VOICE_END_ID,
    minIosBuild,
    UPDATE_MESSAGE,
    UPDATE_MESSAGE_SIGNED_OUT,
    PUSH_DELAYS_MS,
    REPEAT_MS,
    EMIT_LIMIT,
    REPLY_RESERVE,
    EMIT_WINDOW_MS,
    UPDATE_EVERY,
    parseIosUserAgent,
    isOutdatedIosApp,
    MIN_ANDROID_BUILD,
    MAX_ENV_STEP,
    minAndroidBuild,
    PLAY_STORE_URL,
    ANDROID_UPDATE_MESSAGE,
    ANDROID_UPDATE_MESSAGE_SIGNED_OUT,
    parseAndroidUserAgent,
    isOutdatedAndroidApp,
    gateEnabled,
    gate,
};
