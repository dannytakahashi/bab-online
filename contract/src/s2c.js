/**
 * Server -> client events. Derived from the emit sites (emittedFrom); the
 * clients' reads (clientReads) are cited by file:function.
 *
 * Per event:
 *   payload     JSON Schema of the wire data (null = no payload: emit(event))
 *   status      active | deprecated | clientOnly | unsent
 *   to          who receives it (one or a list): room (game:<id> via
 *               game.broadcast), self (the requesting socket), socket
 *               (io.to(<socketId>)), mainRoom, tournament (tournament:<id>),
 *               all (io.emit). Enforced by the contract guard (self and
 *               socket count as the same: one client)
 *   seq         true when room broadcasts of it carry `seq` (contract/README.md)
 *   added       payload keys added since cc865b4 (wire-additive)
 *   activates   added keys a SHIPPED client already reads (lights up a dormant
 *               read path); everything else in `added` is read by nobody yet
 *   reserved    keys that must never be added (a shipped client would
 *               misread them); see schemaMeta.test.js
 * Variants (anyOf members) carry a `variant` name and are never merged.
 */

'use strict';

const {
    str, int, num, bool, nul, konst, enm, arr, ref, anyOf, orNull, obj, variant, byPosition,
} = require('./defs');

// ---------- client read sites ----------
const W = {
    auth: 'client/src/handlers/authHandlers.js:registerAuthHandlers',
    lobby: 'client/src/handlers/lobbyHandlers.js:registerLobbyHandlers',
    game: 'client/src/handlers/gameHandlers.js:registerGameHandlers',
    chat: 'client/src/handlers/chatHandlers.js:registerChatHandlers',
    tour: 'client/src/handlers/tournamentHandlers.js:registerTournamentHandlers',
    voice: 'client/src/handlers/voiceHandlers.js:registerVoiceHandlers',
    profile: 'client/src/handlers/profileHandlers.js:registerProfileHandlers',
    board: 'client/src/handlers/leaderboardHandlers.js:registerLeaderboardHandlers',
    records: 'client/src/handlers/recordsHandlers.js:registerRecordsHandlers',
    main: (fn) => `client/src/main.js:${fn}`,
};
// iOS read sites cite the App Store build's source (cc9059f), the client the
// additive-only rule protects: GameSocketHandler's handle*/register* functions
// and GameState.restoreFromRejoin no longer exist on main. The next iOS build
// (item 23, docs/ios-table-store.md) reads through Networking/Wire and
// State/Table/TableReducer*.swift and adds three reads: error.handler,
// doneBidding.mults (recomputed when absent) and chatMessage.isSpectator
// (falling back to type).
const I = {
    auth: 'iOSClient/BABOnline/Networking/Handlers/AuthSocketHandler.swift:register',
    lobby: 'iOSClient/BABOnline/Networking/Handlers/LobbySocketHandler.swift:register',
    game: (fn) => `iOSClient/BABOnline/Networking/Handlers/GameSocketHandler.swift:${fn}`,
    chat: 'iOSClient/BABOnline/Networking/Handlers/ChatSocketHandler.swift:register',
    tour: 'iOSClient/BABOnline/Networking/Handlers/TournamentSocketHandler.swift:register',
    voice: 'iOSClient/BABOnline/Networking/Handlers/VoiceSocketHandler.swift:register',
    safety: 'iOSClient/BABOnline/Networking/Handlers/SafetySocketHandler.swift:register',
    board: 'iOSClient/BABOnline/Networking/Handlers/LeaderboardSocketHandler.swift:register',
    records: 'iOSClient/BABOnline/Networking/Handlers/RecordsSocketHandler.swift:register',
    // from iOS 1.2.2 (build 10): the Account sheet's own profile and the player profile sheet
    profile: 'iOSClient/BABOnline/Networking/Handlers/ProfileSocketHandler.swift:register',
    state: (fn) => `iOSClient/BABOnline/State/GameState.swift:${fn}`,
};
const reads = (web, ios) => ({ web: [].concat(web || []), ios: [].concat(ios || []) });

// ---------- shared payload pieces ----------
const fail = (extra = {}, o = {}) => variant('failure', obj({ success: konst(false), message: str(), ...extra }, o));
// The one-time notice after a password reset (authHandlers.resetNoticeFor)
const passwordResetNotice = obj({ by: enm('link', 'admin'), at: str() });
const PASSWORD_RESET_NOTE = 'passwordReset {by: link | admin, at: ISO time} (additive 2026-11-15, success only): the password was reset since the player last signed in, by a one-time reset link or by an admin (scripts/set-password.js); sent once (the reply\'s session write clears it). Web shows one info line ("Your password was reset with a reset link on <date>. If that wasn\'t you, tell an admin."); iOS from the next build after 1.2.1 build 9; iOS 1.2.0 ignores it.';
const okFail = (okProps, { optional = [], failScope = false } = {}) => anyOf(
    variant('success', obj({ success: konst(true), ...okProps }, { optional })),
    // failScope: the stats scope echo on a failure (SCOPE_ECHO_NOTE)
    failScope
        ? variant('failure', obj({ success: konst(false), message: str(), scope: statsScope }, { optional: ['scope'] }))
        : fail(),
);
const empty = obj({});
// Additive keys of every lobby event (2026-11-16, family lobbies of up to 8;
// GameManager.lobbyWire): every member, the host, the host's settings and
// the capacity (8 while every human sent casualSpectators, else 4).
// `players` / `reconnecting` stay the first 4 a shipped client reads
const LOBBY_EXTRA_PROPS = {
    members: arr(ref('lobbyMemberV2'), { maxItems: 8 }),
    host: str(),
    settings: ref('lobbySettings'),
    capacity: int({ minimum: 4, maximum: 8 }),
    // Play again (2026-11-16): the last game's older-app players whose
    // place is saved (a reservation; they have no row)
    expected: arr(str(), { minItems: 1, maxItems: 4 }),
    // Get Your Bid (2026-11-24): the lobby's mode, on every lobby event of
    // a Get Your Bid lobby (3 seats; its members all sent the cap
    // getYourBid); absent in any other lobby
    mode: ref('gybMode'),
    // Rotate partners (2026-11-28): the host's option, present (true) only
    // while it is on in a base-game lobby; absent: off
    rotatePartners: konst(true),
    // Private lobbies (2026-12-08, server/socket/lobbyPrivacy.js): private
    // (true) only while the host has "Make lobby private" on; and, only in
    // the host's own copy of a private lobby, privatePassword: the
    // password in effect ('' while none is set)
    private: konst(true),
    privatePassword: str({ maxLength: 32 }),
    // A renamed lobby (2026-12-08, server/socket/lobbyNaming.js): its name
    // now, on every lobby event once the host renamed it; absent before.
    // (Not `name`: lobbyCreated's own required key.)
    renamedTo: str(),
};
const LOBBY_EXTRA_KEYS = Object.keys(LOBBY_EXTRA_PROPS);
const GYB_NOTE = ' gyb (additive 2026-11-24, Get Your Bid: server/game/gameMode.js): present only at a Get Your Bid table, which only clients with the clientHello cap getYourBid ever sit at or watch (the web, and iOS from 1.2.7 (42)).';
const LOBBY_EXTRA_NOTE = 'members / host / settings / capacity (additive 2026-11-16, GameManager.lobbyWire; family lobbies): members lists everyone (at most 8) with playing (seated now: in a lobby of 4 or fewer every member; in a bigger one the table bots and the first humans to ready, up to 4) and reconnecting (a held seat); host the username that sets "Spectators can talk" (passes to the first connected member when it leaves); settings {spectatorsCanTalk} (always true since 2026-11-18: spectators always may talk); capacity 8 while every human member sent the casualSpectators cap, else 4. players / reconnecting keep at most the first 4 (frozen maxItems). Shipped clients read players and ignore the new keys (iOS reads lobby payloads as dictionaries). Play again (additive 2026-11-16, server/socket/playAgain.js): members[].returning marks a place held for someone not back from the last game (a row whose socketId is away:<uuid>, never a socket; it also carries reconnecting, and its name is in the top-level reconnecting a legacy client reads); expected (only while one stands) lists the last game\'s older-app players whose place is saved without a row (a reservation: strangers and Add Bot are refused while members + expected would pass 4). members[].onResults (additive 2026-11-16) marks a member moved back at the last game\'s end whose app still shows that game\'s results (lobby.afterGame.unsettled: no lobbyReturnSeen nor any act in the lobby yet), present and connected (never on a held row: a drop makes it returning or reconnecting instead); every moved member\'s row carries it in lobbyReturn. When one settles (lobbyReturnSeen, a joinLobby re-entry, an act whose own reply sends no list: chat, a refused Ready / Unready / Add Bot / Remove Bot / talk setting / Don\'t wait) the other capable members get a playerReadyUpdate (neither) without it; a leave or drop takes it off with that event\'s list. Web and iOS 1.2.2 (12) and later show "Still on the results" on the row (never on one\'s own) where it would say Waiting..., in the "Not back yet" style, with no "Don\'t wait" (they are present). rotatePartners (additive 2026-11-28): true while the host has "Rotate partners" on (setRotatePartners; a base-game lobby only), absent otherwise; the web and iOS from the build after 1.2.8 (54) show the switch (the host) or its state (everyone else).';
// One gameEnd.playerStats entry (also lobbyReturn.lastGame.playerStats)
// username: the seat's owner (a lazy or resigned seat's too: owner rule, teams by
// player names, 2026-11-25; gameHandlers.seatName), a native bot's persona
const GAME_END_STATS = obj({
    username: str(), totalBids: int(), totalTricks: int(), setsCaused: int(), totalHSI: num(), avgHSI: num(),
});
const lobbyLists = {
    lobbies: arr(ref('lobby')),
    inProgressGames: arr(ref('inProgressGame')),
    tournaments: arr(ref('tournamentSummary')),
};
const mainRoomState = {
    messages: arr(ref('mainRoomChatLine')),
    // only in the upgrade gate's 1.0.0 payload (V1_REMOVALS #13)
    recentMessages: arr(ref('mainRoomChatLine')),
    lobbies: arr(ref('lobby')),
    onlineCount: int({ minimum: 0 }),
    onlineUsers: arr(str()),
    inProgressGames: arr(ref('inProgressGame')),
    tournaments: arr(ref('tournamentSummary')),
};

// ---------- admin panel (adminResponse) ----------
const isoOrNull = () => orNull(str());
const adminPlayerRow = obj({
    username: str(), createdAt: isoOrNull(), lastSeenAt: isoOrNull(), online: bool(),
    // gamesPlayed: human games; botGamesPlayed: games with bots (users.botStats)
    gamesPlayed: int({ minimum: 0 }), botGamesPlayed: int({ minimum: 0 }), isAdmin: bool(), mergedInto: orNull(str()), renamed: bool(),
    renameUnfinished: orNull(str()),
    // a deleted account's name hold: until when the name stays taken (2026-11-15)
    heldUntil: isoOrNull(),
}, { optional: ['heldUntil'] });
const adminStats = obj({ gamesPlayed: num(), wins: num(), losses: num(), draws: num(), totalPoints: num() });
const teams = obj({ team1: arr(str()), team2: arr(str()) });
const mergePlanView = obj({
    target: str(), sources: arr(str()), errors: arr(str()), warnings: arr(str()),
    accounts: arr(obj({ role: enm('target', 'source', 'result'), username: str(), createdAt: isoOrNull(), stats: adminStats, botStats: adminStats, note: orNull(str()) })),
    statChanges: arr(obj({ key: str(), before: num(), after: num() })),
    botStatChanges: arr(obj({ key: str(), before: num(), after: num() })),
    profilePicFrom: orNull(str()),
    targetBlockedUsers: anyOf(obj({ before: arr(str()), after: arr(str()) }), nul()),
    gameRecords: arr(obj({ gameId: str(), completedAt: isoOrNull(), before: teams, after: teams })),
    // additive 2026-11-25: the tournament records naming a source (re-pointed to the kept account)
    tournamentRecords: arr(obj({ id: str(), name: str(), completedAt: isoOrNull() })),
    reports: arr(obj({ id: str(), reporter: str(), reported: str(), newReporter: orNull(str()), newReported: orNull(str()) })),
    otherUsersBlocks: arr(obj({ username: str(), before: arr(str()), after: arr(str()) })),
    chainedTombstones: arr(obj({ username: str(), before: str() })),
    retire: arr(str()),
    changeCount: int({ minimum: 0 }),
}, { optional: ['tournamentRecords'] });
const adminReportRow = obj({
    id: str(), reporter: str(), reported: str(), reason: str(), context: str(), createdAt: isoOrNull(),
    status: enm('open', 'resolved', 'dismissed'), resolvedBy: orNull(str()), resolvedAt: isoOrNull(), note: orNull(str()),
    reporterDeleted: bool(), reportedDeleted: bool(),
});
const adminAuditRow = obj({
    id: str(), at: str(), actor: orNull(str()), action: str(), target: orNull(str()),
    result: enm('ok', 'failed', 'forbidden'), detail: orNull(str()),
});
/** One ok variant per action: {requestId, action: <const>, ok: true, ...fields}. */
const adminOk = (action, props, optional = []) => variant(action, obj({ requestId: str(), action: konst(action), ok: konst(true), ...props }, { optional }));

const scoreboard = arr(ref('scoreboardRow'));

// Stats scope echo (server/utils/statsScope.js, owner 2026-11-13)
const statsScope = enm('human', 'bots', 'all');
const SCOPE_ECHO_NOTE = 'scope (additive 2026-11-13): the stats scope the request asked for (human | bots | all; an unknown value is human), echoed ONLY when the request carried a scope key, so a payload-less request (iOS, every shipped build) gets exactly the earlier reply. leaderboardResponse and recordsResponse failures echo it too (iOS 1.2.1 build 8 keeps a request in flight per scope and files a failure under the scope that asked); profile failures do not. The web client drops a reply whose scope is not its current choice (a stale reply after a fast switch).';
const BADGES_NOTE = ' badges (additive 2026-11-25): the badges this player has earned (server/game/badges.js publicBadges: oldest first, each once, whatever the scope), ONLY for a socket with the clientHello cap badges ($defs.clientCapBadges); never an unearned one.';
const seatNotice = obj({ position: ref('position'), username: str() });

// The snapshot carriers (rejoinSuccess, restorePlayerState, the spectator
// full state) since V1_REMOVALS #9 (2026-11-12): {snapshot} plus only the v1
// keys a client still reads (server/socket/snapshotHandlers.js carrierFor).
// players[] (position, username, pic): iOS 1.2.0 reads pic (a stock number
// or null since #19 A; a custom picture is only avatarUrls), web lets it win
// for names / pictures; its socketId (an iOS voice glow fallback) went with
// #14. gameId (and isLazy on
// rejoinSuccess, trump on the spectator state): what a web page from before
// #233 routes on. avatarUrls: iOS 1.2.0's hints. tournamentId: rejoinSuccess.
const CARRIER_PROPS = {
    gameId: str(),
    players: arr(ref('playerInfoV1'), { maxItems: 4 }),
};
const CARRIER_READS = reads(
    [W.game, 'client/src/state/tableSync.js:applyTableSnapshot'],
    ['iOSClient/BABOnline/Networking/Wire/WirePayloads.swift:RejoinEnvelope', 'iOSClient/BABOnline/State/Table/TableReducer+Snapshot.swift:seatState'],
);

const s2c = {
    // ==================== Auth ====================
    signInResponse: {
        payload: anyOf(
            variant('success', obj({
                success: konst(true), username: str(), sessionToken: str(), blockedUsers: arr(str()),
                activeGameId: str(), activeTournamentId: str(), isAdmin: konst(true), passwordReset: passwordResetNotice,
            }, { optional: ['activeGameId', 'activeTournamentId', 'isAdmin', 'passwordReset'] })),
            fail(),
        ),
        status: 'active', to: 'self',
        added: ['isAdmin', 'passwordReset'],
        notes: 'isAdmin (additive, 2026-11-11; present only when true): the web menu shows its Admin entry. Display only: the server re-checks the database on every adminRequest. iOS up to 1.2.1 reads the reply as a dictionary and ignores the key; from 1.2.2 build 10 it shows the Account sheet\'s Admin entry (AuthState.isAdmin). ' + PASSWORD_RESET_NOTE,
        clientReads: reads(W.auth, I.auth),
        emittedFrom: ['server/socket/authHandlers.js:signIn', 'server/socket/upgradeGate.js:sendUpdateMessage'],
    },
    updateRequired: {
        payload: anyOf(
            variant('ios', obj({ message: str(), url: str({ pattern: '^https://apps\\.apple\\.com/' }) })),
            variant('android', obj({ message: str(), url: str({ pattern: '^https://play\\.google\\.com/store/apps/details\\?id=' }) })),
        ),
        status: 'active', to: 'self',
        clientReads: reads([], []),
        emittedFrom: ['server/socket/upgradeGate.js:sendUpdateRequired'],
        notes: 'New (2026-11-25, private, unsequenced): only an upgrade-gated app. ios: an iOS socket of build 41 or later (User-Agent build below the gate: MIN_IOS_BUILD, 58 since 1.2.9 is live, so builds 41 to 57; raised and never lowered by the env BAB_MIN_IOS_BUILD) gets it, with the gate\'s main push (2 s after connect, beside mainRoomJoined), then once a minute (every 10th REPEAT_MS repeat), so the timed pushes stay within the gate\'s 21 emits per minute, and as the reply to the taps a stale screen allows (upgradeGate.js TOAST_REPLIES). message is the gate\'s update text, url the App Store page. iOS from build 41 shows it as a full-screen update screen with an App Store button and keeps the saved session. The gated builds 1 to 40 have no handler and never get it (1.2.x builds 3 to 40 get the serverError toast in its place). android (2026-12-01): a gated Android socket, any build (User-Agent "BABOnlineAndroid/<versionName> (build <versionCode>)" with a versionCode below the Android gate: MIN_ANDROID_BUILD, 0 = none gated today; raised and never lowered by the env BAB_MIN_ANDROID_BUILD), at the same moments and on the same budget; message is the gate\'s Google Play text, url the Google Play page (a constant; the listing does not exist yet). No iOS socket ever gets the android form, nor the reverse.',
    },
    signUpResponse: {
        payload: anyOf(
            variant('success', obj({ success: konst(true), username: str(), sessionToken: str(), autoLoggedIn: konst(true) })),
            fail(),
        ),
        status: 'active', to: 'self',
        clientReads: reads(W.auth, I.auth),
        emittedFrom: ['server/socket/authHandlers.js:signUp', 'server/socket/upgradeGate.js:replySignUp'],
    },
    restoreSessionResponse: {
        payload: anyOf(
            variant('success', obj({
                success: konst(true), username: str(), blockedUsers: arr(str()),
                activeGameId: str(), activeTournamentId: str(), isAdmin: konst(true), passwordReset: passwordResetNotice,
            }, { optional: ['activeGameId', 'activeTournamentId', 'isAdmin', 'passwordReset'] })),
            fail({ retryable: konst(true) }, { optional: ['retryable'] }),
        ),
        status: 'active', to: 'self',
        added: ['isAdmin', 'passwordReset', 'retryable'],
        notes: 'isAdmin: as on signInResponse (display only, present only when true; iOS up to 1.2.1 ignores it, 1.2.2 shows its Admin entry). ' + PASSWORD_RESET_NOTE + ' retryable: true (additive 2026-11-15, failure only) when the failure is passing and the saved token may still be good: a database error (also the session re-check\'s failed read) or a name an admin merge / rename / delete holds for a moment ("This account is being updated..."). Web keeps the saved token, shows Reconnecting... and sends restoreSession again with backoff (1 s doubling to 30 s, within the 10 / min limit); iOS the same from the next build after 1.2.1 build 9. iOS 1.2.0 and 1.2.1 up to build 9 ignore the key and forget the token on any failure (sign-in screen), as before. Every other failure (no such user, a deleted name, a bad or revoked token) has no retryable and both clients forget the token.',
        clientReads: reads(W.main('restoreSessionResponse'), I.auth),
        emittedFrom: ['server/socket/authHandlers.js:restoreSession'],
    },
    forceLogout: {
        payload: null,
        status: 'active', to: 'socket',
        clientReads: reads(W.auth, I.auth),
        emittedFrom: ['server/socket/authHandlers.js:disconnectPreviousSocket', 'server/socket/authHandlers.js:deleteAccount'],
    },
    sessionSuperseded: {
        payload: obj({ reason: enm('newerConnection', 'otherClosed'), refused: str({ maxLength: 64 }) }, { optional: ['refused'] }),
        status: 'active', to: 'socket',
        clientReads: reads([W.auth, W.main('onSessionSuperseded#reads:reason,refused')], []),
        emittedFrom: [
            'server/socket/sessionIdentity.js:confirmSupersede', 'server/socket/sessionIdentity.js:supersededGate',
            'server/socket/sessionIdentity.js:tellOtherClosed', 'server/socket/sessionIdentity.js:reparkClosedNotices',
        ],
        notes: 'New (2026-11-11). One live connection per user: a newer socket of the SAME saved session (another web tab adopting it, or a reload whose old socket the server still holds) took over; this socket is parked. Sent once when it happens and again (refused: the event name, at most once a second, with the reason it was last told) for every event the parked socket sends other than signIn / signUp / restoreSession / clientHello, which are dropped, never answered with error. Web: a full-screen notice, "Use here" reconnects and restores, which parks the other tab. reason \'otherClosed\' (additive, 2026-11-11): the user\'s LIVE socket disconnected and, 2 s later (OTHER_CLOSED_DELAY_MS: a reload of that tab re-takes the session first and nothing is sent), no socket holds the session; only that user\'s parked sockets are told, and nothing is taken back by itself (web: "The other BAB Online tab was closed. Use here to continue."). A socket that takes the session after that sends \'newerConnection\' again to the parked sockets told \'otherClosed\' (reparkClosedNotices). Limitation: a parked socket never restores, so one that reconnected (a deploy, a network blip) is anonymous to the server and told nothing more; the web notice then says only that the other tab may still be open. Web Sign Out revokes no token: a parked web tab signs itself out when the device\'s saved session is gone (the storage event, \'otherClosed\', Use here). iOS 1.1.0 has no handler (unknown events are ignored) and never shares a token between live sockets, so it never has a parked socket; a different session gets forceLogout as before.',
    },
    deleteAccountResponse: {
        payload: anyOf(variant('success', obj({ success: konst(true) })), fail()),
        status: 'active', to: 'self',
        notes: 'Refused (success false, the message says why) while the player is in a live game (its draw included, a /leave\'d seat until the game ends) or a tournament that is not complete (2026-11-15). On success the name is held for 30 days (a deleted-name tombstone: sign-up says it is taken; an admin can free it in the panel). The upgrade gate answers a gated iOS 1.2.x socket (builds 3 to 57) or a gated Android one with {success: false, message: the update text} and deletes nothing (upgradeGate.js replyAccount).',
        clientReads: reads(W.main('deleteAccountResponse'), I.auth),
        emittedFrom: ['server/socket/authHandlers.js:deleteAccount', 'server/socket/upgradeGate.js:replyAccount'],
    },
    changePasswordResponse: {
        payload: obj({ success: bool(), message: str() }),
        status: 'active', to: 'self',
        notes: 'New (2026-11-15): the reply to changePassword. success true: the password changed, every other device was signed out (forceLogout to its live sockets, its saved session revoked); this device stays signed in. success false: message says why (the 8-100 rule, the same password, a wrong current password (counted in the failed-sign-in throttle), throttled, busy, a database error). Web: the profile page\'s Change password form; iOS from the next build after 1.2.1 build 9 (Account sheet). Shipped iOS builds never send changePassword, so never get it. The upgrade gate answers a gated iOS 1.2.x socket (builds 3 to 57) or a gated Android one with {success: false, message: the update text} and changes nothing (upgradeGate.js replyAccount).',
        clientReads: reads(W.main('changePasswordResponse'), []),
        emittedFrom: ['server/socket/authHandlers.js:changePassword', 'server/socket/upgradeGate.js:replyAccount'],
    },
    activeGameFound: {
        payload: obj({ gameId: str() }, { open: true }),
        status: 'clientOnly', to: 'self',
        clientReads: reads(W.auth, I.auth),
        emittedFrom: [],
        notes: 'Never emitted (signInResponse.activeGameId replaced it). CAUTION: the only event that makes the shipped iOS app emit rejoinGame by itself (AuthSocketHandler.handleActiveGameFound); see V1_REMOVALS.md.',
    },

    // ==================== Safety ====================
    reportUserResponse: {
        payload: anyOf(variant('success', obj({ success: konst(true) })), fail()),
        status: 'active', to: 'self',
        clientReads: reads(W.main('reportUserResponse'), I.safety),
        emittedFrom: ['server/socket/safetyHandlers.js:reportUser'],
    },
    blockListUpdated: {
        payload: okFail({ blockedUsers: arr(str()), silent: konst(true) }, { optional: ['silent'] }),
        status: 'active', to: 'self',
        clientReads: reads(W.main('blockListUpdated'), I.safety),
        emittedFrom: ['server/socket/safetyHandlers.js:updateBlockList', 'server/admin/accountDelete.js:refreshBlockLists'],
        notes: 'Also sent unasked (success, with silent: true) to a player whose saved block list an admin RENAME re-pointed (accountDelete.refreshBlockLists), so the renamed player\'s chat stays hidden; both clients replace their list. Web shows its "Block list updated" info toast only without silent. The App Store iOS build (1.1.0, f05d264) ignores silent and shows its "Block list updated." alert (SafetySocketHandler / .safetyAlerts) wherever the player is: accepted for renames, which are rare and owner-run; so do 1.2.0 through 1.2.1 build 9. iOS reads silent from 1.2.2 (build 10; SafetySocketHandler.applyBlockListUpdated: list replaced, no alert). An admin DELETE sends nothing (the dead name stays in the client list, harmless, until the next sign-in; only the voice list is refreshed), and a player\'s own Delete account leaves other players\' lists alone.',
    },

    // ==================== Main room ====================
    mainRoomJoined: {
        payload: obj(mainRoomState, { optional: ['recentMessages'] }),
        status: 'active', to: 'self',
        clientReads: reads(W.lobby, I.lobby),
        emittedFrom: ['server/socket/mainRoomHandlers.js:joinMainRoom', 'server/socket/lobbyHandlers.js:leaveLobby', 'server/socket/tournamentHandlers.js:sendToMainRoom', 'server/socket/upgradeGate.js:sendMainRoom'],
        notes: 'recentMessages (a copy of messages) is sent only by upgradeGate.sendMainRoom, to the gated iOS 1.0.0, which reads it first. The main-room handlers dropped it (V1_REMOVALS #13, 2026-11-11): web reads messages and iOS 1.1.0 recentMessages ?? messages (LobbySocketHandler, f05d264). inProgressGames is the joiner\'s own list (GameManager.getInProgressGames(username)): the ambient demo game only for the AMBIENT_CHAT_USERS accounts (owner, 2026-11-14), like the bot lines in messages.',
    },
    mainRoomMessage: {
        payload: ref('mainRoomChatLine'),
        status: 'active', to: ['mainRoom', 'socket'],
        clientReads: reads(W.lobby, I.lobby),
        emittedFrom: ['server/socket/mainRoomHandlers.js:mainRoomChat', 'server/demo/ambientBots.js:postAmbientChat'],
        notes: 'mainRoom: a human line (and an ambient bot line when AMBIENT_CHAT_USERS=*); socket: an ambient bot line, or a line one of those accounts wrote (nobody else sees it; owner 2026-12-28), to each main-room socket of an AMBIENT_CHAT_USERS account (default test1; server/utils/ambientChatUsers.js).',
    },
    mainRoomPlayerJoined: {
        payload: obj({ username: str(), onlineCount: int({ minimum: 0 }), onlineUsers: arr(str()) }),
        status: 'active', to: 'mainRoom',
        clientReads: reads(W.lobby, I.lobby),
        emittedFrom: ['server/socket/mainRoomHandlers.js:joinMainRoom', 'server/socket/onlinePresence.js:announceOnline'],
        notes: 'A refresh of the online count and list (both clients: no chat line). Sent (1) on joinMainRoom, socket.to(mainRoom): everyone in the main room but the joiner; (2) since 2026-11-20, io.to(mainRoom) when a sign-in, sign-up, restoreSession or token rejoin brings a name online that was not (a player reconnecting straight into a game or tournament never sends joinMainRoom); a second socket of a user already online sends none. A client that then joins the main room causes (1) too: one more identical refresh.',
    },
    mainRoomPlayerLeft: {
        payload: obj({ username: str(), onlineCount: int({ minimum: 0 }), onlineUsers: arr(str()) }),
        status: 'active', to: 'mainRoom',
        clientReads: reads(W.lobby, I.lobby),
        emittedFrom: ['server/socket/onlinePresence.js:announceOffline'],
        notes: "New: a name went offline (the online list shrank): its last socket disconnected (queueHandlers.handleDisconnect, also an account switch on the socket) or it was signed out (authHandlers.signOutSocket: sign out everywhere, a password reset, an admin action). Counterpart of mainRoomPlayerJoined. Both clients replace the online count and list from it, as for mainRoomPlayerJoined: the web from 2026-11-20, iOS from the build after 1.2.3 (24) (LobbySocketHandler.applyOnlineList); iOS 1.2.3 (24) and older ignore it and keep a stale list until the next join.",
    },
    lobbiesUpdated: {
        payload: obj(lobbyLists),
        status: 'active', to: ['mainRoom', 'socket'],
        reserved: [{ key: 'lobbyName', why: 'iOS reads lobbyName ?? name' }, { key: 'inProgress', why: 'reserved lobby key (iOS Lobby.from)' }],
        clientReads: reads(W.lobby, I.lobby),
        emittedFrom: ['server/socket/gameLifecycle.js:emitLobbiesUpdated', 'server/socket/gameLifecycle.js:emitLobbiesUpdatedWide', 'server/socket/lobbyHandlers.js:startLobbyIfAllReady', 'server/socket/mainRoomHandlers.js:createLobby', 'server/socket/mainRoomHandlers.js:joinLobby', 'server/socket/lobbyHandlers.js:leaveLobby', 'server/socket/lobbyHandlers.js:addBot', 'server/socket/lobbyHandlers.js:removeBot', 'server/socket/lobbyHandlers.js:lobbySeatExpired', 'server/socket/tournamentHandlers.js:createTournament', 'server/socket/tournamentHandlers.js:joinTournament', 'server/socket/tournamentHandlers.js:leaveTournament', 'server/socket/tournamentHandlers.js:scheduleTournamentCleanup'],
        notes: 'Only to the main room since getLobbies (its one reply to a single socket) went with the matchmaking queue (V1_REMOVALS #2, 2026-11-11). Every send goes through gameLifecycle.emitLobbiesUpdated (the other sites call it). mainRoom: one broadcast while every member gets the same lists; socket: while the ambient demo game is listed and an AMBIENT_CHAT_USERS account (default test1; server/utils/ambientChatUsers.js) is in the main room, each main-room socket gets its own copy, with the demo game in inProgressGames for that audience only (owner, 2026-11-14). Same shape either way.',
    },

    // ==================== Lobby ====================
    lobbyCreated: {
        payload: anyOf(
            variant('withName', obj({ lobbyId: str(), players: arr(ref('lobbyMember'), { maxItems: 4 }), messages: arr(ref('lobbyChatLine')), name: str(), reconnecting: arr(str(), { minItems: 1, maxItems: 4 }), ...LOBBY_EXTRA_PROPS }, { optional: ['reconnecting', ...LOBBY_EXTRA_KEYS] })),
        ),
        status: 'active', to: 'self',
        added: ['reconnecting', ...LOBBY_EXTRA_KEYS],
        reserved: [{ key: 'lobbyName', why: 'iOS reads lobbyName ?? name' }],
        clientReads: reads(W.lobby, I.lobby),
        emittedFrom: ['server/socket/mainRoomHandlers.js:createLobby', 'server/socket/mainRoomHandlers.js:joinLobby'],
        notes: 'The withoutName variant went with the matchmaking queue (V1_REMOVALS #2, 2026-11-11): every lobby a player can open or join is named. ' + LOBBY_EXTRA_NOTE,
    },
    lobbyReturn: {
        payload: obj({
            lobbyId: str(),
            players: arr(ref('lobbyMember'), { maxItems: 4 }),
            messages: arr(ref('lobbyChatLine')),
            name: str(),
            reconnecting: arr(str(), { minItems: 1, maxItems: 4 }),
            ...LOBBY_EXTRA_PROPS,
            lastGame: obj({
                gameId: str(),
                score: ref('teamPair'),
                playerStats: byPosition(GAME_END_STATS),
                position: orNull(ref('position')),
                // additive (2026-11-24): a Get Your Bid game's result
                gyb: ref('gybEnd'),
            }, { optional: ['gyb'] }),
        }, { optional: ['reconnecting', 'expected', 'mode', 'rotatePartners', 'private', 'privatePassword', 'renamedTo'] }),
        status: 'active', to: 'socket',
        clientReads: reads(W.lobby, I.lobby),
        emittedFrom: ['server/socket/playAgain.js:openLobby'],
        notes: 'New (2026-11-16, play again; private, unsequenced, read by no shipped iOS build). Read by the web (handlers/lobbyHandlers.js -> main.js onLobbyReturn) and iOS from 1.2.2 (build 12) (LobbySocketHandler -> LobbyReturn.receive). Neither changes screen on it (owner 2026-11-16: the score screen stays exactly as it was until the player taps Return to Lobby): each remembers the lobby, follows its lobby events meanwhile, and Return shows it and sends lobbyReturnSeen (the web also joinLobby for it, which the server answers its own member with lobbyCreated). Only to a socket that sent the clientHello cap playAgain, at the end of a casual game a lobby started (never a tournament table, the ambient demo or an aborted game), in the same tick as its gameEnd and after it on that socket: the server moved it into a recreated copy of that lobby (a new lobbyId; the same name, host, settings, chat and lobby bots; nobody ready) and it is a mapped lobby member now. The lobby part is lobbyCreated\'s (withName) plus members / host / settings / capacity / expected, which it always carries. lastGame: the game that just ended (gameId, score and playerStats as in its gameEnd; position: this player\'s seat, null for a lobby extra or a pure spectator who watched it: since 2026-12-07 a pure spectator with the caps is moved too, up to the lobby capacity; one left out gets, on the joinMainRoom of its Return, lobbyCreated if a place opened, else mainRoomJoined and a serverError (handler joinMainRoom) "The lobby is full, so you\'re in the main room."). gameEnd is sequenced and can be held in a client\'s seq gate while this is not: a client applies it once it has applied gameEnd for lastGame.gameId (or after its gap timeout). Voice: the moved members\' calls are kept; r_i gets voicePeerList of the moved members before it in row order (a client skips a peer it is connected to). ' + LOBBY_EXTRA_NOTE,
    },
    joinPrivateLobbyResponse: {
        payload: anyOf(
            variant('success', obj({ success: konst(true) })),
            variant('failure', obj({ success: konst(false), message: str() }, { optional: ['message'] })),
        ),
        status: 'active', to: 'self',
        notes: 'New (2026-12-08, private lobbies; server/socket/lobbyPrivacy.js; the web only): the answer to joinPrivateLobby, to the asking socket only. Success: the socket is in the private lobby with that password (its lobbyCreated went out first, the joinLobby flow) or watches the game that lobby started (the joinAsSpectator flow). Failure messages: "No private game with this password exists." (no live private lobby or game has it), the joinLobby refusals (Lobby is full, Already in a lobby, ...), User not found; a refused spectate was told by its own serverError and carries no message here.',
        clientReads: reads(W.lobby, []),
        emittedFrom: ['server/socket/lobbyPrivacy.js:joinPrivateLobby'],
    },
    lobbyPlayerJoined: {
        payload: obj({
            lobbyId: str(),
            players: arr(ref('lobbyMember'), { maxItems: 4 }),
            newPlayer: obj({ socketId: str(), username: str(), ready: bool() }, { optional: ['ready'] }),
            ...LOBBY_EXTRA_PROPS,
        }, { optional: LOBBY_EXTRA_KEYS }),
        status: 'active', to: 'socket',
        added: LOBBY_EXTRA_KEYS,
        notes: LOBBY_EXTRA_NOTE,
        clientReads: reads(W.lobby, I.lobby),
        emittedFrom: ['server/socket/mainRoomHandlers.js:joinLobby'],
    },
    lobbyPlayerLeft: {
        payload: obj({ lobbyId: str(), players: arr(ref('lobbyMember'), { maxItems: 4 }), leftUsername: str(), needsMorePlayers: bool(), ...LOBBY_EXTRA_PROPS }, { optional: LOBBY_EXTRA_KEYS }),
        status: 'active', to: 'socket',
        added: LOBBY_EXTRA_KEYS,
        notes: LOBBY_EXTRA_NOTE + ' needsMorePlayers stays "fewer than 4 members".',
        clientReads: reads(W.lobby, I.lobby),
        emittedFrom: ['server/socket/lobbyHandlers.js:leaveLobby', 'server/socket/lobbyHandlers.js:releaseStaleLobbySeat'],
    },
    leftLobby: {
        payload: empty,
        status: 'active', to: 'self',
        clientReads: reads(W.lobby, I.lobby),
        emittedFrom: ['server/socket/lobbyHandlers.js:leaveLobby', 'server/socket/lobbyHandlers.js:releaseStaleLobbySeat', 'server/socket/upgradeGate.js:replyLeave', 'server/socket/playAgain.js:leftOnResults'],
    },
    playerReadyUpdate: {
        payload: anyOf(
            variant('readySocketId', obj({ lobbyId: str(), players: arr(ref('lobbyMember'), { maxItems: 4 }), readySocketId: str(), reconnecting: arr(str(), { minItems: 1, maxItems: 4 }), ...LOBBY_EXTRA_PROPS }, { optional: ['reconnecting', ...LOBBY_EXTRA_KEYS] })),
            variant('unreadySocketId', obj({ lobbyId: str(), players: arr(ref('lobbyMember'), { maxItems: 4 }), unreadySocketId: str(), reconnecting: arr(str(), { minItems: 1, maxItems: 4 }), ...LOBBY_EXTRA_PROPS }, { optional: ['reconnecting', ...LOBBY_EXTRA_KEYS] })),
            variant('neither', obj({ lobbyId: str(), players: arr(ref('lobbyMember'), { maxItems: 4 }), reconnecting: arr(str(), { minItems: 1, maxItems: 4 }), ...LOBBY_EXTRA_PROPS }, { optional: ['reconnecting', ...LOBBY_EXTRA_KEYS] })),
        ),
        status: 'active', to: 'socket',
        added: ['reconnecting', ...LOBBY_EXTRA_KEYS],
        notes: LOBBY_EXTRA_NOTE + ' The neither variant also answers a setSpectatorsCanTalk (to its sender only, settings unchanged: always on since 2026-11-18) and goes back to a member whose Ready was refused because the table filled first ("The table is full — you\'ll watch this game"). reconnecting (additive, 2026-11-11; present only while a seat is held): the usernames whose lobby seat waits for its player to come back (GameManager.suspendLobbySeat, LOBBY_SEAT_GRACE_MS 30 s after a disconnect or a newer tab taking over). Every playerReadyUpdate carries it while one is held, lobbyCreated from joinLobby too; web shows "Reconnecting…" on those seats, iOS from 1.2.2 (build 10) too (LobbyState.applyPlayers: the list replaces the kept set, absent means none; lobbyPlayerJoined.newPlayer and a name no longer in players drop out). iOS up to 1.2.1 reads the reply as a dictionary and ignores it.',
        clientReads: reads(W.lobby, I.lobby),
        emittedFrom: ['server/socket/lobbyHandlers.js:playerReady', 'server/socket/lobbyHandlers.js:playerUnready', 'server/socket/lobbyHandlers.js:sendLobbyState', 'server/socket/lobbyHandlers.js:addBot', 'server/socket/lobbyHandlers.js:removeBot', 'server/socket/lobbyHandlers.js:lobbySeatSuspended', 'server/socket/lobbyHandlers.js:lobbySeatResumed', 'server/socket/lobbyHandlers.js:setLobbySpectatorsCanTalk', 'server/socket/playAgain.js:sendExpected'],
    },
    allPlayersReady: {
        // mode (additive 2026-11-24): only for a Get Your Bid table (3 seats)
        payload: obj({ gameId: str(), mode: ref('gybMode') }, { optional: ['mode'] }),
        status: 'active', to: 'socket',
        added: ['mode'],
        notes: 'To the table\'s humans only. A family lobby\'s extras (members who did not get a seat) never get it (every client would open the draw as an entrant): they get spectatorJoined (fullState at CREATED, no room notice) in the same tick, then voiceSettings when capable (lobbyHandlers.startExtras).',
        clientReads: reads(W.lobby, I.lobby),
        emittedFrom: ['server/socket/lobbyHandlers.js:startLobbyIfAllReady', 'server/socket/tournamentHandlers.js:startTournamentRound'],
    },
    lobbyMessage: {
        payload: obj({ lobbyId: str(), username: str(), message: str(), timestamp: int() }),
        status: 'active', to: 'socket',
        clientReads: reads(W.lobby, I.lobby),
        emittedFrom: ['server/socket/lobbyHandlers.js:lobbyChat'],
        notes: 'Sent to every lobby member, bots included (bot: ids never reach a wire).',
    },

    // ==================== Draw ====================
    startDraw: {
        payload: obj({ start: konst(true), teams: arr(arr(ref('plannedTeamPlayer'), { minItems: 2, maxItems: 2 }), { minItems: 2, maxItems: 2 }), rotate: konst(true) }, { optional: ['teams', 'rotate'] }),
        status: 'active', to: 'room', seq: false,
        added: ['teams', 'rotate'],
        reserved: [{ key: 'numCards', why: 'iOS sets drawCardCount from it (GameSocketHandler.registerSetupPhase)' }],
        clientReads: reads(W.game, I.game('registerSetupPhase')),
        emittedFrom: ['server/socket/gameLifecycle.js:beginDraw'],
        notes: 'teams (additive 2026-11-25, optional): a tournament table with planned teams (two or more members; gameLifecycle.beginDraw), the two teams in plan order by name, bots by their persona name with isBot true; always 2 x 2. Sent at every planned table, so a client with the clientHello cap tournamentPairings shows the draw for first deal there ("Partners are set for this round. The highest card deals first.") with the teams under the title; the draw is honest (each player the card they picked) and decides only seats and who deals first (the highest card\'s team at 1 & 3, that card at 1), and one stored system gameLogEntry "Partners this round: A & B vs C & D. The draw decides who deals first." follows. There is no staged draw any more: the upgrade gate lets in no iOS build without the cap (41 and later have it). A cached web tab from before 2026-11-25 ignores the key and keeps its casual "The two highest cards are partners" copy over the honest draw; the log line and teamsAnnounced name the real partners. Read by web from 2026-11-25 (handlers/gameHandlers.js startDraw, ui/drawCopy.js), iOS from build 41. rotate (additive 2026-11-28, optional, only with teams): the teams came from a regular lobby\'s "Rotate partners" (server/socket/lobbyRotation.js), not a tournament round; the log line then reads "Partners rotate: A & B vs C & D. The draw decides who deals first." The web and iOS from the build after 1.2.8 (54) word the draw "Partners rotate each game. The highest card deals first."; shipped iOS builds (41 to 54) ignore the key and show the planned teams with their tournament words ("Partners are set for this round."), the right partners. Only sent when every human at the table sent the cap tournamentPairings (else that game is an ordinary draw).',
    },
    youDrew: {
        payload: obj({ card: ref('card'), drawOrder: int({ minimum: 1, maximum: 4 }) }),
        status: 'active', to: 'self',
        reserved: [{ key: 'position', why: 'iOS would read it as a seat before seats exist' }],
        clientReads: reads(W.game, I.game('registerSetupPhase')),
        emittedFrom: ['server/socket/gameHandlers.js:draw', 'server/socket/seatLifecycle.js:startDrawWatchdog'],
        notes: 'The watchdog variant goes through game.sendToPlayer (io.to(socketId)).',
    },
    playerDrew: {
        payload: obj({ username: str(), card: ref('card'), drawOrder: int({ minimum: 1, maximum: 4 }) }),
        status: 'active', to: 'room', seq: false,
        reserved: [{ key: 'cardIndex', why: 'iOS DrawResult reads cardIndex (defaults to 0 today)' }],
        notes: 'No socketId since 2026-11-12 (V1_REMOVALS #14): read by neither web nor iOS 1.2.0 (WirePayloads.PlayerDrew has no such field).',
        clientReads: reads(W.game, I.game('registerSetupPhase')),
        emittedFrom: ['server/socket/gameHandlers.js:draw', 'server/socket/gameHandlers.js:autoDraw', 'server/game/bot/BotController.js:processBotDraw'],
    },
    teamsAnnounced: {
        payload: obj({
            team1: arr(str(), { minItems: 2, maxItems: 2 }),
            team2: arr(str(), { minItems: 2, maxItems: 2 }),
            resumeInMs: int({ minimum: 0, description: 'TEAMS_MS: the server holds the announcement this long before createUI/gameStart' }),
        }),
        status: 'active', to: 'room', seq: false,
        added: ['resumeInMs'],
        notes: 'resumeInMs (additive, relative; contract/README.md "Resume holds"): web sizes its fade to it; the shipped iOS app ignores it.',
        clientReads: reads(W.game, I.game('registerSetupPhase')),
        emittedFrom: ['server/socket/gameHandlers.js:handleDrawComplete'],
    },

    // ==================== Game ====================
    positionUpdate: {
        payload: obj({
            positions: arr(ref('position'), { maxItems: 4 }),
            sockets: arr(str(), { maxItems: 4 }),
            usernames: arr(obj({ username: str() }), { maxItems: 4 }),
            pics: arr(ref('pic'), { maxItems: 4 }),
            avatarUrls: ref('avatarUrlsByPosition'),
            isBot: arr(bool(), { maxItems: 4, description: 'Per seat, in positions order: a bot holds the seat (its seat socket id starts with bot:). A native bot, or a draw-phase leaver\'s resign bot (controller resignBot): use nativeBot to tell them apart' }),
            nativeBot: arr(bool(), { maxItems: 4, description: 'Per seat, in positions order: the seat\'s controller is a native bot (bot: lobby Add Bot, tournament filler, solo game), never a resign bot. Additive 2026-11-19: what clients read for /help having no limit in this game (assistState.isFreeHelpGame); absent from an older server' }),
            owners: arr(orNull(str()), { maxItems: 4, description: 'Per seat, in positions order: the seat\'s owner (SeatState ownerUsername, the snapshot\'s seats[].ownerUsername), null for a native bot. Additive 2026-11-26: a draw-phase leaver is seated as a resign bot, so usernames[] names the bot while the seat is the leaver\'s; clients name the seat\'s owner labels from owners[] (web GameState.seatOwners, iOS SeatState.ownerUsername) and fall back to usernames[] when it is absent (an older server)' }),
        }, { optional: ['avatarUrls', 'nativeBot', 'owners'] }),
        status: 'active', to: 'room', seq: false,
        added: ['avatarUrls', 'isBot', 'nativeBot', 'owners'],
        notes: 'pics: a stock number or null for every recipient (one room broadcast); since V1_REMOVALS #19 A (2026-11-12) a custom picture is null here and travels only in avatarUrls (additive, only when a rendition exists): {position: /avatar URL} (docs/avatars.md). V1_REMOVALS #14 (2026-11-12): usernames[] has no socketId (read by neither client); isBot (additive) is the bot: prefix of each seat socket id as a flag; iOS 1.2.0 build 5 reads it first (TableReducer.positionUpdate); the web reads it since 2026-11-19 (GameState positionUpdate: which seats are human, for the no-voice-alone rule, docs/claude/voice.md). sockets stays for now: build 5 reads it only as fallbacks (the prefix when isBot is absent or short, my seat before the username, the voice glow after the username), web only after yourPosition / the username and for the bot: prefix when isBot is absent or not a boolean, and the never-shipped TestFlight builds 3-4 tell a bot only by the prefix (V1_REMOVALS #14). nativeBot (additive 2026-11-19): isBot is also true for a draw-phase leaver\'s resign bot, so web (GameState.nativeBotSeat) and iOS 1.2.3 (19) (seat controller .bot vs .resignBot) read nativeBot for a native bot seat (docs/claude/assist.md, Games with a native bot seat). owners (additive 2026-11-26): each seat\'s owner, null for a native bot; usernames[] is who the seat shows, so a draw-phase leaver\'s resign bot was named by the bot on the owner labels of every client present at seating while a snapshot named the leaver. Web GameState.applyPositionUpdate reads it into seatOwners (getSeatOwnerName, teamPlayerData), iOS from 1.2.8 (43) into SeatState.ownerUsername (lenient; ownerName, teamName); both fall back to usernames[] without it. Shipped iOS builds decode positionUpdate with unknown keys ignored.',
        reserved: [{ key: 'yourPosition', why: 'iOS reads yourPosition as the viewer seat' }],
        clientReads: reads(W.game, I.game('registerSetupPhase')),
        emittedFrom: ['server/socket/gameHandlers.js:handleDrawComplete'],
    },
    createUI: {
        payload: empty,
        status: 'active', to: 'room', seq: false,
        clientReads: reads(W.game, I.game('registerSetupPhase')),
        emittedFrom: ['server/socket/gameHandlers.js:handleDrawComplete'],
        notes: 'Always before the first gameStart.',
    },
    gameStart: {
        payload: anyOf(
            variant('seat', obj({
                gameId: str(),
                hand: arr(ref('card'), { maxItems: 13 }),
                trump: ref('card'),
                score1: int(),
                score2: int(),
                dealer: ref('position'),
                position: ref('position'),
                currentHand: int({ minimum: 1, maximum: 13 }),
                hsiValues: ref('hsiValues'),
                playerInfo: arr(ref('playerInfoGameStart'), { maxItems: 4 }),
                avatarUrls: ref('avatarUrlsByPosition'),
                // additive (2026-11-24): a Get Your Bid table's scores
                gyb: obj({ scores: ref('gybBySeat') }),
                // additive (2026-11-27): how many scorecard rows the game has
                scorecardRows: int({ minimum: 0, maximum: 13 }),
            }, { optional: ['avatarUrls', 'gyb', 'scorecardRows'] })),
            variant('spectator', obj({
                gameId: str(),
                trump: ref('card'),
                score1: int(),
                score2: int(),
                dealer: ref('position'),
                currentHand: int({ minimum: 1, maximum: 13 }),
                hand: arr(ref('card'), { maxItems: 0 }),
                playerInfo: arr(ref('playerInfoGameStart'), { maxItems: 4 }),
                avatarUrls: ref('avatarUrlsByPosition'),
                // additive (2026-11-21): the watched seat's new hand (cap shoulderView)
                shoulder: ref('shoulderHand'),
                // additive (2026-11-24): a Get Your Bid table's scores
                gyb: obj({ scores: ref('gybBySeat') }),
                // additive (2026-11-27): how many scorecard rows the game has
                scorecardRows: int({ minimum: 0, maximum: 13 }),
            }, { optional: ['avatarUrls', 'shoulder', 'gyb', 'scorecardRows'] })),
        ),
        status: 'active', to: 'socket', seq: false,
        added: ['avatarUrls', 'shoulder', 'gyb', 'scorecardRows'],
        clientReads: reads([W.game, 'client/src/state/GameState.js:applyDeal'], I.game('handleGameStart')),
        emittedFrom: ['server/socket/gameHandlers.js:dealHand'],
        notes: 'One per connected seat owner (seat) and per spectator (spectator), each deal. The seat variant\'s players (seat socket ids in deal order) went with V1_REMOVALS #6 (2026-11-12): web maps a voice peer to a seat by username (voice/speakingSlot.js) and keeps the ids positionUpdate gave (GameState.applyDeal); iOS 1.2.0 decodes it optionally and never reads it. playerInfo: web reads it only when present; iOS 1.2.0 needs it (its loop is what clears, each deal, the owner custom-picture avatarUrl a lazy / resign bot keeps, and its only read of gameStart avatarUrls), so it stays (V1_REMOVALS #5). scorecardRows (additive 2026-11-27, the scorecard; server/game/scorecard.js): how many hands the game\'s scorecard holds (0 on the first deal); its presence tells a client the server keeps a scorecard (the score bar opens it from the first deal; the rows come as handComplete.scorecardRow and in every snapshot), and the rows themselves are never on it: a handComplete the client missed is a seq gap, whose resync snapshot carries every row.',
    },
    bidReceived: {
        payload: obj({ bid: ref('bidString'), position: ref('position'), bidArray: ref('bidArray') }),
        status: 'active', to: 'room', seq: false,
        reserved: [
            { key: 'team1Mult', why: 'deferred: the shipped iOS app resets mults only in reset(), so a bore badge would persist into the next deal (V1_REMOVALS.md "Deferred additive")' },
            { key: 'team2Mult', why: 'deferred: same as team1Mult' },
        ],
        clientReads: reads(W.game, I.game('registerBiddingPhase')),
        emittedFrom: ['server/socket/gameHandlers.js:playerBid', 'server/game/bot/BotController.js:processBotBid'],
        notes: 'bid is always the normalized string (bidString), also for an iOS numeric bid sent as an Int (c2s playerBid keeps accepting Int: iOS 1.1.0 sends one). Until 2026-11-11 it echoed the client value ($defs.bidWire, Int | string; V1_REMOVALS #11); 1.1.0 decodes either (BidWire) and web applyBid calls String(data.bid).',
    },
    doneBidding: {
        payload: obj({ bids: ref('bidArray'), lead: ref('position'), teamBids: ref('teamPair'), mults: obj({ team1: int({ minimum: 1 }), team2: int({ minimum: 1 }) }), gyb: obj({ forbidden: orNull(ref('gybForbidden')) }) }, { optional: ['gyb'] }),
        status: 'active', to: 'room', seq: false,
        added: ['teamBids', 'mults', 'gyb'],
        clientReads: reads(W.game, I.game('registerBiddingPhase')),
        emittedFrom: ['server/socket/gameHandlers.js:handlePostBid'],
        notes: 'Web reads bids and lead; iOS reads lead. teamBids (capped at the hand size) and mults (bore multipliers) are additive and read by neither shipped client. Not sent for an all-zero redeal.',
    },
    updateTurn: {
        payload: anyOf(
            variant('room', obj({ currentTurn: ref('position') })),
            variant('private', obj({ currentTurn: ref('position') })),
        ),
        status: 'active', to: ['room', 'socket'], seq: false,
        reserved: [{ key: 'turn', why: 'iOS reads currentTurn ?? turn' }],
        clientReads: reads(W.game, I.game('registerBiddingPhase')),
        emittedFrom: ['server/socket/gameHandlers.js:handlePostBid', 'server/socket/gameHandlers.js:handlePostPlay', 'server/socket/gameHandlers.js:resumeTrick', 'server/socket/gameHandlers.js:dealHand', 'server/socket/seatLifecycle.js:goActive', 'server/game/persist/restoreGame.js:kick'],
        notes: 'private: goActive re-sends it to the returning owner socket only.',
    },
    rainbow: {
        payload: obj({ position: ref('position') }),
        status: 'active', to: 'room', seq: false,
        clientReads: reads(W.game, I.game('registerSpecialEvents')),
        emittedFrom: ['server/socket/gameHandlers.js:handlePostBid'],
    },
    destroyHands: {
        payload: empty,
        status: 'active', to: 'room', seq: false,
        clientReads: reads(W.game, I.game('registerSpecialEvents')),
        emittedFrom: ['server/socket/gameHandlers.js:handlePostBid'],
    },
    cardPlayed: {
        payload: obj({
            card: ref('card'), position: ref('position'),
            trumpBroken: bool({ description: 'trump is broken after this card' }),
            resumeInMs: int({ minimum: 0, description: 'Only on the card that completes a trick: TRICK_VIEW_MS until trickComplete' }),
        }, { optional: ['resumeInMs'] }),
        status: 'active', to: 'room', seq: false,
        added: ['resumeInMs', 'trumpBroken'],
        activates: ['trumpBroken'],
        notes: 'resumeInMs (additive, relative; contract/README.md "Resume holds") only on the 4th card of a trick; built by GameState.cardPlayedPayload for both emit sites. trumpBroken (V1_REMOVALS #10, 2026-11-11): its reservation was for iOS 1.0.0 only (gated); 1.1.0 decodes trumpBroken ?? trump (WirePayloads.CardPlayed, TableReducer+Events) and web GameState.applyCardPlayed reads either. The `trump` Bool it replaced and `playerId` (a socket id read by neither client) were dropped the same day.',
        clientReads: reads([W.game, 'client/src/state/GameState.js:applyCardPlayed#reads:trumpBroken'], [I.game('handleCardPlayed'), 'iOSClient/BABOnline/State/Table/TableReducer+Events.swift:cardPlayed#reads:trumpBroken']),
        emittedFrom: ['server/socket/gameHandlers.js:playCard', 'server/game/bot/BotController.js:processBotPlay'],
    },
    actionRejected: {
        payload: obj({
            action: enm('bid', 'play'),
            reason: enm('not_your_turn', 'already_bid', 'invalid_bid', 'invalid_play', 'already_played', 'illegal_card'),
            snapshot: ref('snapshotV2'),
            // additive (2026-11-24): beside the snapshot of a Get Your Bid table
            gyb: ref('gybSnapshot'),
        }, { optional: ['gyb'] }),
        status: 'active', to: 'self',
        added: ['snapshot', 'gyb'],
        clientReads: reads([W.game, W.main('onActionRejected')], [I.game('registerPlayingPhase'), 'iOSClient/BABOnline/State/Table/TableReducer+Events.swift:apply']),
        emittedFrom: ['server/socket/gameHandlers.js:rejectAction'],
        notes: 'iOS reads action == "play" (rollbackCardPlay); web (item 16) rolls its pending bid/play back (state/MyAction.js) and renders the snapshot (the card returns to the hand; partial log: the log is kept). Always BEFORE the restorePlayerState of a "Card not in hand" play. reason: web toasts it in words (main.js onActionRejected); iOS 1.2.2 shows the same words (RejectReason, the server-error toast), an unknown reason as "Action not accepted"; earlier iOS builds decode it and show nothing.',
    },
    trickComplete: {
        payload: obj({
            winner: ref('position'),
            resumeInMs: int({ minimum: 0, description: 'Only on the last trick of a hand: HAND_END_MS (GAME_END_MS on hand 13) until handComplete' }),
        }, { optional: ['resumeInMs'] }),
        status: 'active', to: 'room', seq: false,
        added: ['resumeInMs'],
        notes: 'Absent resumeInMs: the next trick is open now (updateTurn follows in the same tick).',
        clientReads: reads(W.game, I.game('registerPlayingPhase')),
        emittedFrom: ['server/socket/gameHandlers.js:resumeTrick'],
    },
    handComplete: {
        payload: obj({ score: ref('teamPair'), team1Tricks: int({ minimum: 0 }), team2Tricks: int({ minimum: 0 }), team1OldScore: int(), team2OldScore: int(), gyb: ref('gybHand'), scorecardRow: ref('scorecardHand') }, { optional: ['gyb', 'scorecardRow'] }),
        status: 'active', to: 'room', seq: false,
        added: ['gyb', 'scorecardRow'],
        notes: 'At a Get Your Bid table the team keys keep their shape and carry nothing: the hand is gyb (each seat\'s bid, tricks and points, the scores before and after, the Forbidden Bid).' + GYB_NOTE + ' scorecardRow (additive 2026-11-27, the scorecard; server/game/scorecard.js): the row of the hand just scored, built from the values the hand was scored with; clients append it to the rows gameStart / the snapshot gave (by handNo). Every game, both modes; old clients ignore it.',
        clientReads: reads(W.game, I.game('handleHandComplete')),
        emittedFrom: ['server/socket/gameHandlers.js:handleHandComplete'],
    },
    gameEnd: {
        payload: obj({
            score: ref('teamPair'),
            playerStats: byPosition(GAME_END_STATS),
            tournamentId: orNull(str()),
            // additive (2026-11-24): a Get Your Bid game's result (score
            // then carries nothing; playerStats has its three seats)
            gyb: ref('gybEnd'),
            // additive (2026-11-27): every hand's scorecard row (the
            // results' Scorecard tab). Its own key, not the reserved
            // handHistory, which shipped iOS reads as its own opaque list
            scorecard: arr(ref('scorecardHand'), { maxItems: 13 }),
        }, { optional: ['gyb', 'scorecard'] }),
        status: 'active', to: 'room', seq: false,
        added: ['gyb', 'scorecard'],
        reserved: ['winner', 'winningTeam', 'team1Score', 'team1Players', 'team2Players', 'handHistory']
            .map((key) => ({ key, why: 'the iOS game-end screen reads it ahead of score/playerStats' })),
        clientReads: reads([W.game, W.main('onGameEnd')], I.game('registerGameEnd')),
        emittedFrom: ['server/socket/gameHandlers.js:handleHandComplete (via GameState.terminate)'],
    },
    abortGame: {
        payload: obj({ reason: str() }),
        status: 'active', to: 'room', seq: false,
        clientReads: reads(W.game, I.game('registerSpecialEvents')),
        emittedFrom: ['server/socket/gameLifecycle.js:abortGame (via GameState.terminate)'],
    },

    // ==================== Chat ====================
    chatMessage: {
        payload: anyOf(
            variant('humanOrSpectator', obj({
                position: orNull(ref('position')), message: str(), username: str(), isSpectator: bool(),
            })),
            variant('bot', obj({ position: ref('position'), message: str(), username: str(), isSpectator: konst(false) })),
        ),
        status: 'active', to: 'room', seq: false,
        added: ['isSpectator'],
        clientReads: reads([W.chat, W.main('onChatMessage')], 'iOSClient/BABOnline/State/Table/TableReducer+Events.swift:chatMessage'),
        emittedFrom: ['server/socket/chatHandlers.js:chatMessage', 'server/game/bot/BotController.js:sendBotChat'],
        notes: "isSpectator labels spectator chat: web (onChatMessage, the spectator bubble) and iOS 1.1.0 (TableReducer+Events: isSpectator ?? type == 'spectator', f05d264) read it; bot chat sends false. The `type` ('player' | 'spectator') copy, read only by the gated iOS 1.0.0, was dropped (V1_REMOVALS #12, 2026-11-11).",
    },
    gameLogEntry: {
        payload: anyOf(
            variant('room', obj({ message: str(), type: konst('system'), fault: ref('logFault'), help: ref('logHelp'), tutorial: ref('logTutorial') }, { optional: ['fault', 'help', 'tutorial'] })),
            variant('private', obj({ message: str(), type: konst('system') })),
        ),
        status: 'active', to: ['room', 'socket'], seq: false,
        clientReads: reads(W.game, I.game('registerSpecialEvents')),
        emittedFrom: ['server/socket/seatLifecycle.js:logEntry', 'server/socket/gameHandlers.js:handlePostBid', 'server/socket/gameHandlers.js:handleDrawComplete', 'server/socket/gameHandlers.js:handleHandComplete', 'server/socket/chatHandlers.js:handleDrawPhaseLeave', 'server/socket/queueHandlers.js:routeGameDisconnect', 'server/utils/shutdown.js:noticeGames', 'server/socket/assistHandlers.js:help', 'server/socket/assistHandlers.js:sendLine', 'server/socket/assistHandlers.js:gameEndLines', 'server/socket/assistHandlers.js:roomLine', 'server/game/persist/restoreGame.js:adoptGame', 'server/game/GameState.js:unsavedNotice'],
        notes: "Reserved: a type other than 'system' must carry playerPosition (schemaMeta.test.js pins type to 'system' unless playerPosition is required). room: a system line stored in the game log and broadcast (sequenced). Two room senders are sequenced but NEVER stored, so no snapshot.log, rejoin or saved doc replays them (their seq is the next one, ++eventSeq, and every later snapshot's seq counts it): noticeGames to a frozen table (the deploy handoff notice) and GameState.unsavedNotice, the LIVE_PERSIST=on holder self-fence's \"Game paused: the server is reconnecting. It will resume on its own.\" / \"Game resumed.\" (persist/liveStore.js, owner 2026-11-19). fault (additive 2026-11-19, owner): a hand's fault line \"Fault: <name> (bid N, took M)\", one per player on a set team who took fewer tricks than they bid (a bore bids the hand, 2026-12-06: its line reads \"bid B\" and fault.bid is the hand size; before, a bore never faulted; server/game/rules.js handFaults, the setsCaused rule), sent after handComplete and stored after the hand's lines, so snapshot.log[] carries the same fault and a rejoin, reload or spectator replays it in place; web draws it red (GameLog is-fault); iOS from the build after 1.2.3 (17) (WirePayload.GameLogEntry.fault, decoded leniently: a fault it cannot read is a plain row; ChatMessage.isFault, GameLogEntryView in danger.text, upright), live and from the snapshot log; builds <= 17 ignore the key and show the line as a plain system row. Among the room lines are the /help notices \"<name> used /help.\" and, on the use that crosses the free limit, \"<name> used /help. This game now counts as bot-assisted for <name>.\" (2026-11-18). private (2026-11-18, /help; unsequenced, NEVER stored, so no snapshot or rejoin has it): a /help answer, refusal or status line for a socket without the clientHello cap assist (at most 2 per ask: the answer and, on the last free use, the warning), the 'players only' / 'once the game starts' line for a spectator or entrant, and the end-of-game line to a player the game counted as bot-assisted for. In a game with a native bot seat (2026-11-19, owner \"Unlimited, keep notice\"; assistState.isFreeHelpGame: lobby Add Bot, tournament filler, solo, never a lazy or resign bot) /help has no limit and the lines say nothing about free uses or limits: the answer has no count tail (only \"(Not counted.)\" for an answer not counted, a forced move), and there is never a warning, crossing notice or end-of-game line; the notice \"<name> used /help.\" stays. Split from the one room shape (additiveOnly S2C_SPLIT): the room variant is the old payload plus the optional additive fault (2026-11-19); every shipped iOS build decodes seq as optional and applies an event without seq at once (TableReducer: guard let seq = ev.seq else apply), as the web SeqGate does.",
    },

    // ==================== Reconnection ====================
    rejoinSuccess: {
        payload: anyOf(
            variant('withTournament', obj({ ...CARRIER_PROPS, avatarUrls: ref('avatarUrlsByPosition'), isLazy: bool(), tournamentId: orNull(str()), gyb: ref('gybSnapshot'), snapshot: ref('snapshotV2') }, { optional: ['avatarUrls', 'gyb'] })),
            variant('watchViaSpectate', obj({ ...CARRIER_PROPS, avatarUrls: ref('avatarUrlsByPosition'), isLazy: bool(), gyb: ref('gybSnapshot'), snapshot: ref('snapshotV2') }, { optional: ['avatarUrls', 'gyb'] })),
        ),
        status: 'active', to: 'self',
        added: ['snapshot', 'avatarUrls', 'gyb'],
        reserved: ['teamTricks', 'oppTricks', 'teamScore', 'oppScore', 'isBidding', 'leadCard', 'playedCardIndex', 'trumpBroken']
            .map((key) => ({ key, why: 'iOS restoreFromRejoin reads it ahead of the legacy key and would take it as the viewer-relative value' })),
        clientReads: { ...CARRIER_READS, web: [...CARRIER_READS.web, W.main('onRejoinSuccess')] },
        emittedFrom: ['server/socket/seatLifecycle.js:reconnectOwner', 'server/socket/seatLifecycle.js:watchSeat', 'server/socket/seatLifecycle.js:takeBotSeat', 'server/socket/reconnectHandlers.js:rejoinGame'],
        notes: 'A snapshot carrier (V1_REMOVALS #9, 2026-11-12: the 22 getClientState keys went; the table is the snapshot): gameId, players, avatarUrls (capable sockets with a URL), isLazy, tournamentId (string|null) on a rejoin; watchSeat via joinAsSpectator sends no tournamentId (web reads tournamentId !== undefined). Before playerReconnected and the presence replays.',
    },
    restorePlayerState: {
        payload: obj({ ...CARRIER_PROPS, avatarUrls: ref('avatarUrlsByPosition'), gyb: ref('gybSnapshot'), snapshot: ref('snapshotV2') }, { optional: ['avatarUrls', 'gyb'] }),
        status: 'active', to: 'self',
        added: ['snapshot', 'avatarUrls', 'gyb'],
        reserved: ['tournamentId', 'teamTricks', 'oppTricks', 'teamScore', 'oppScore', 'isBidding', 'leadCard', 'playedCardIndex', 'trumpBroken']
            .map((key) => ({ key, why: key === 'tournamentId' ? 'web routes a payload with tournamentId as a rejoin' : 'iOS restoreFromRejoin reads it ahead of the legacy key' })),
        clientReads: { ...CARRIER_READS, web: [...CARRIER_READS.web, W.main('onRestorePlayerState')] },
        emittedFrom: ['server/socket/gameHandlers.js:playCard', 'server/socket/seatLifecycle.js:goActive'],
        notes: 'A snapshot carrier (V1_REMOVALS #9, 2026-11-12): gameId, players, avatarUrls (capable sockets with a URL), snapshot. After actionRejected on a "Card not in hand" play (#183), and on /active from the watch view.',
    },
    stateSnapshot: {
        payload: anyOf(
            variant('found', obj({
                snapshot: ref('snapshotV2'),
                requestId: anyOf(str({ maxLength: 64 }), int()),
                // additive (2026-11-21): the reply to an accepted c2s watchHand
                reason: konst('watchHand'),
                // additive (2026-11-24): beside the snapshot of a Get Your Bid table
                gyb: ref('gybSnapshot'),
            }, { optional: ['requestId', 'reason', 'gyb'] })),
            variant('notInGame', obj({
                snapshot: nul(),
                requestId: anyOf(str({ maxLength: 64 }), int()),
                reason: konst('not_in_game'),
            }, { optional: ['requestId'] })),
        ),
        status: 'active', to: 'self',
        clientReads: reads([W.game, W.main('onStateSnapshot'), 'client/src/socket/SocketManager.js:probeConnection'], []),
        added: ['reason'],
        emittedFrom: ['server/socket/snapshotHandlers.js:requestSnapshot', 'server/socket/shoulderView.js:watchHand'],
        notes: 'found with reason watchHand (additive 2026-11-21, the over-the-shoulder view; only to a socket with the clientHello cap shoulderView): the reply to an accepted c2s watchHand, a full snapshot (log left out: partial [\'log\']) whose viewer.shoulder is the watched seat {position, hand, hsi}, absent after a stop (position null); docs/claude/spectators.md "Over-the-shoulder view". New in snapshot v2: the reply to requestSnapshot. The log is included unless the request sends log:false; no seat carries a picture inline (V1_REMOVALS #19 C: customPic always null, a custom picture is the seat\'s avatarUrl; customPics in the request is ignored and partial never lists \'customPics\'). notInGame: the socket is in no live game - also once its game ENDED or ABORTED (the terminal state arrives as gameEnd / abortGame, never as a snapshot).',
    },
    rejoinFailed: {
        payload: obj({ reason: str() }),
        status: 'active', to: 'self',
        clientReads: reads([W.game, W.main('onRejoinFailed')], I.game('registerReconnection')),
        emittedFrom: ['server/socket/reconnectHandlers.js:rejoinGame'],
        notes: 'Web drops its game on ANY rejoinFailed. debug {lookingFor, playersInGame} was dropped (V1_REMOVALS #15, 2026-11-11: it told the table\'s usernames to whoever asked; no client read it).',
    },
    playerDisconnected: {
        payload: anyOf(variant('room', seatNotice), variant('private', seatNotice)),
        status: 'active', to: ['room', 'socket'], seq: false,
        clientReads: reads(W.game, I.game('registerReconnection')),
        emittedFrom: ['server/socket/seatLifecycle.js:disconnectOwner', 'server/socket/gameHandlers.js:handleDrawComplete', 'server/socket/seatLifecycle.js:replayPresenceTo'],
        notes: 'private: the replay to a returning socket.',
    },
    playerReconnected: {
        payload: seatNotice,
        status: 'active', to: 'room', seq: false,
        clientReads: reads([W.game, W.main('onPlayerReconnected')], I.game('registerReconnection')),
        emittedFrom: ['server/socket/seatLifecycle.js:reconnectOwner', 'server/socket/seatLifecycle.js:watchSeat', 'server/socket/seatLifecycle.js:withdrawIdleOffer'],
        notes: 'withdrawIdleOffer: also sent for a seat that never left, to take an idle-seat offer down (both clients drop the offer on it and show nothing else).',
    },
    leftGame: {
        payload: null,
        status: 'active', to: 'self',
        clientReads: reads(W.game, I.game('registerSpectatorAndLazy')),
        emittedFrom: ['server/socket/seatLifecycle.js:leaveSeat', 'server/socket/chatHandlers.js:spectatorCommand', 'server/socket/chatHandlers.js:handleDrawPhaseLeave', 'server/socket/upgradeGate.js:replyLeave'],
    },

    // ==================== Presence ====================
    resignationAvailable: {
        payload: anyOf(
            variant('room', seatNotice),
            variant('private', obj({ position: ref('position'), username: str(), idle: konst(true) }, { optional: ['idle'] }))
        ),
        status: 'active', to: ['room', 'socket'], seq: false,
        added: ['idle'],
        clientReads: reads([W.game, W.main('onResignationAvailable')], [I.game('registerSpecialEvents'), 'iOSClient/BABOnline/State/Table/TableReducer+Events.swift:apply']),
        emittedFrom: ['server/socket/seatLifecycle.js:offer', 'server/socket/seatLifecycle.js:replayPresenceTo', 'server/socket/seatLifecycle.js:offerIdle'],
        notes: 'private: the replay to a returning socket, and the idle-seat offer at a tournament table (owner 2026-11-15; to the other present owners only, with idle: true, additive: web words its dialog by it; iOS 1.2.0 through 1.2.1 ignore it and show the seat as disconnected; iOS 1.2.2 reads it (WirePayload.ResignationAvailable, an optional Bool), keeps the seat connected and words its banner "<name> seems idle" / "Replace with a bot?" with Wait).',
    },
    playerResigned: {
        payload: obj({ position: ref('position'), oldUsername: str(), botUsername: str(), botPic: ref('pic') }),
        status: 'active', to: 'room', seq: false,
        clientReads: reads(W.game, I.game('registerSpecialEvents')),
        emittedFrom: ['server/socket/seatLifecycle.js:resignSeat'],
    },
    playerLazyMode: {
        payload: obj({ position: ref('position'), botUsername: str(), botPic: ref('pic'), originalUsername: str() }),
        status: 'active', to: 'room', seq: false,
        clientReads: reads(W.game, I.game('registerSpectatorAndLazy')),
        emittedFrom: ['server/socket/seatLifecycle.js:goLazy'],
    },
    playerActiveMode: {
        payload: obj({ position: ref('position'), username: str(), pic: ref('pic'), avatarUrl: ref('avatarUrl') }, { optional: ['avatarUrl'] }),
        status: 'active', to: 'room', seq: false,
        added: ['avatarUrl'],
        notes: 'One room broadcast: pic is a stock number or null; a custom picture is only avatarUrl (additive, only with a rendition; V1_REMOVALS #19 A). Also when somebody takes a native bot\'s seat over (2026-12-26, a late arrival at a tournament table): username is the new owner.',
        clientReads: reads(W.game, I.game('registerSpectatorAndLazy')),
        emittedFrom: ['server/socket/seatLifecycle.js:goActive', 'server/socket/seatLifecycle.js:takeBotSeat'],
    },
    spectatorJoined: {
        payload: anyOf(
            variant('fullState', obj({
                ...CARRIER_PROPS,
                avatarUrls: ref('avatarUrlsByPosition'),
                trump: orNull(ref('card')),
                gyb: ref('gybSnapshot'),
                snapshot: ref('snapshotV2'),
            }, { optional: ['avatarUrls', 'gyb'] })),
            variant('notice', obj({ username: str(), spectatorCount: int({ minimum: 0 }) })),
        ),
        status: 'active', to: ['room', 'self'], seq: false,
        added: ['snapshot', 'avatarUrls', 'gyb'],
        reserved: [
            { key: 'players', why: 'notice only: both clients route a payload with players + trump as the full state' },
            { key: 'trump', why: 'notice only: both clients route a payload with players + trump as the full state' },
        ],
        clientReads: reads([W.lobby, W.main('onSpectatorJoined'), ...CARRIER_READS.web], ['iOSClient/BABOnline/Networking/Wire/ServerEvent.swift:decode', ...CARRIER_READS.ios]),
        emittedFrom: ['server/socket/snapshotHandlers.js:sendSpectatorJoin'],
        notes: 'Split (V1_REMOVALS #8, 2026-11-12; sendSpectatorJoin, from joinAsSpectator and spectateTournamentGame): the notice goes to the room EXCEPT the joiner (socket.to(room), sequenced) and is sent first; then fullState to the joining socket only (socket.emit), whose snapshot is built after the notice, so snapshot.seq counts it and the joiner\'s next room event is snapshot.seq + 1. The joiner no longer gets its own notice (ctr-17). An owner watching their own lazy / resigned seat via joinAsSpectator (watchSeat \'spectate\') gets rejoinSuccess and sends no notice. Web and iOS 1.2.0 route a payload with a snapshot (or players + trump) as the full state, anything else as the notice, so neither changed. fullState is a snapshot carrier (V1_REMOVALS #9, 2026-11-12): gameId, players, avatarUrls (capable sockets with a URL), trump, snapshot; the cc865b4 legacy keys and the leadPosition / trumpBroken / teamTricks / oppTricks aliases (read only by the gated iOS builds) went.',
    },

    spectatorsUpdated: {
        payload: obj({
            gameId: str(),
            spectators: arr(ref('spectatorEntry'), { maxItems: 50 }),
            count: int({ minimum: 0 }),
        }),
        status: 'active', to: ['room', 'socket'], seq: false,
        clientReads: reads(W.game, I.game('register')),
        emittedFrom: ['server/game/spectatorRoster.js:flush'],
        notes: "Over-the-shoulder view (2026-11-21): while somebody watches a hand, each socket of the table with the clientHello cap shoulderView also gets, privately and right after the room's copy (or alone, when only who watches which hand changed), the same whole list with `shoulder` (the watched position) on the watchers' entries: apply the last one received. Without the cap the room copy is all a socket ever gets, unchanged. Who is watching (owner, 2026-11-11: the table's spectator badge), the WHOLE list each time: GameState.spectatorList() (pure spectators, one per username in join order, never a seat owner or entrant), at most 50 entries, count the true total (the same as snapshot v2 `watching`; the older spectatorCount fields stay the spectator SOCKET count, cc865b4's meaning). Sent to the game room on every change (join, leave, disconnect, spectating another game, a round start, a reclaim), coalesced to one emit per game per 250 ms, skipped when unchanged, never after end/abort. UNSEQUENCED (no seq, no bump; GameState.emitUnsequenced): an absolute display state, and the App Store build (f05d264) registers no handler for it, so a sequenced form would open a gap in its seq gate on every change. The snapshot's `watching` carries the same {spectators, count}. iOS 1.1.0 reads nothing; iOS 1.2.0 routes it around its seq gate (ServerEvent.spectators) and shows the badge (V1_REMOVALS \"iOS spectator badge\").",
    },

    bidClock: {
        payload: anyOf(
            variant('running', obj({
                gameId: str(),
                position: ref('position'),
                running: konst(true),
                inMs: int({ minimum: 0, description: 'ms from emission until the server bids 0 for the seat (relative: measure from receipt with a monotonic clock, never compare with a wall clock)' }),
                durationMs: int({ minimum: 1, description: "the clock's full length (30000 by default), the countdown's scale" }),
            })),
            variant('stopped', obj({
                gameId: str(),
                position: ref('position'),
                running: konst(false),
                reason: enm('bid', 'timeout', 'turn', 'controller'),
            })),
        ),
        status: 'active', to: 'room', seq: false,
        clientReads: reads(W.game, I.game('register')),
        emittedFrom: ['server/socket/bidClock.js:start', 'server/socket/bidClock.js:stop', 'server/socket/bidClock.js:resume'],
        notes: "The bid clock (owner 2026-11-18, every game; contract/README.md \"Bid clock\"): a human-controlled seat that has not bid 10 s (SeatState.BID_CLOCK_DELAY_MS) after its bid turn opened gets a 30 s clock (BID_CLOCK_MS, the length of bidclock.m4a, the tune the table plays); when it runs out the server bids '0' for the seat through the normal bid path, after the room log line \"<name> ran out of time.\". `running` carries the time left from emission (inMs) and the full length (durationMs): clients END-align the tune with the deadline and show the bidder a countdown with a small safety margin. `stopped` reasons: bid (the seat bid), timeout (the server is bidding 0 right after: let the tune's end cue ring), turn (the turn moved some other way, e.g. a new deal), controller (a bot took the seat: /lazy, AFK, resign, /leave). No stopped on gameEnd / abortGame (terminal games emit nothing): clients clear the clock on those and on every bidReceived / updateTurn / doneBidding / gameStart / destroyHands / snapshot without bidClock. A `running` is never sent before the 10 s pre-wait except on a same-turn resume (/active, reclaimSeat), which a client-side seq-gap replay of older events cannot clear. Bots never get one. UNSEQUENCED (no seq, no bump; GameState.emitUnsequenced), like spectatorsUpdated: the payload is absolute and every shipped iOS build (<= 1.2.3 (14)) registers no handler for it, so a sequenced form would open a gap in their seq gate on every clock start and stop; no clientHello cap (unknown unsequenced events are invisible to old clients). Timeouts in a row (BID_TIMEOUT_AFK_STRIKES, default 2): when a timeout is a connected seat's Nth in a row (casual tables, and tournament tables with no other owner present; not solo / AFK-exempt games, not with AFK_TIMEOUT_MS=0), a bot takes the seat in the same run: playerLazyMode and its \"was idle\" log line come after that bidReceived '0' and before the updateTurn / doneBidding / redeal it triggers. Shipped builds see only the log line and the ordinary bidReceived '0'; the next iOS build after 1.2.3 (14) registers it and routes it around its seq gate (ServerEvent.bidClock, decoded with seq nil: the tune, the bidder's countdown, the timeout toast). Snapshot v2 carries the running clock as the optional `bidClock`.",
    },

    watchHandRefused: {
        payload: obj({
            gameId: str({ description: 'the gameId the watchHand named' }),
            position: orNull(ref('position')),
            reason: enm('not_spectating', 'unavailable', 'tournament', 'not_dealt', 'own_seat'),
            message: str(),
            ownPosition: ref('position'),
        }, { optional: ['ownPosition'] }),
        status: 'active', to: 'self',
        clientReads: reads(W.game, I.game('register')),
        emittedFrom: ['server/socket/shoulderView.js:watchHand'],
        notes: "New (2026-11-21, the over-the-shoulder view; private, unsequenced): c2s watchHand refused (read by the web from 2026-11-21: client/src/state/shoulder.js onRefused; iOS from the build after 1.2.3 (30): TableReducer.watchRefused, State/Table/Shoulder.swift); nothing changed (a hand already watched stays watched). Only ever sent to a socket with the clientHello cap shoulderView: a watchHand from a socket without it is dropped silently (no reply at all). Reasons, checked in this order: not_spectating (not a pure spectator of that game: unknown or other game, a seat owner, a lazy watcher, an entrant), unavailable (the table is suspended by the LIVE_PERSIST self-fence, frozen by a handoff, or over: try again after the resume), not_dealt (before the first gameStart: CREATED, the draw, the teams), own_seat (the socket's user owns a seat at this table, gone included: it may watch only that seat, ownPosition). The value tournament is no longer sent (tournament tables have the same rules as casual ones; it stays in the enum because the wire is additive-only and shipped clients handle it). Stopping (position null) is refused only for not_spectating: a stop exposes nothing, so it is always done, and on a suspended, frozen or ended table it gets no reply at all (no snapshot leaves such a table). Clients: after unavailable keep the selected seat (the server keeps a watch across a suspension, it just serves nothing meanwhile) and send watchHand again after the room's 'Game resumed.' line or the next full state. message is short English a client may show. A malformed payload (position not 1-4 or null, a bad gameId) is the wrapper's serverError {code: 'validation'} instead, and the rate limit's serverError {code: 'rateLimit'}. docs/claude/spectators.md \"Over-the-shoulder view\".",
    },

    seatLeft: {
        payload: obj({ gameId: str(), position: ref('position'), username: str() }),
        status: 'active', to: 'room', seq: false,
        clientReads: reads(W.game, I.game('register')),
        emittedFrom: ['server/socket/seatLifecycle.js:leaveSeat'],
        notes: "New (2026-11-19, additive): a seat's owner left the game for good (/leave from the seat or from watching a lazy / resigned seat: presence gone, absorbing; the bot keeps the seat). Before it the room heard a /leave from a human seat only as playerLazyMode (an already-lazy owner's not at all), the same as a /lazy owner still watching, and only a snapshot (seats[].presence gone) told them apart. Read by the web (state: GameState.applySeatLeft) and by iOS 1.2.3 (18), the first upload of the build 17 source (TestFlight's 1.2.3 (17) is build 16's code, renumbered by Organizer; GameSocketHandler, ServerEvent.seatLeft decoded with seq nil around its seq gate; TableReducer.seatLeft sets the seat's presence gone): voice runs only while another human is present (owner 2026-11-19, docs/claude/voice.md \"No voice alone\"; a gone owner no longer counts). UNSEQUENCED (no seq, no bump; GameState.emitUnsequenced): the fact is absorbing and a later snapshot shows it, and every shipped iOS build (<= 17: TestFlight's 1.2.3 (17) is build 16's code, renumbered by Organizer) registers no handler for it, so a sequenced form would open a gap in their seq gate; no clientHello cap (unknown unsequenced events are invisible to old clients). Never sent from a terminal game; when the /leave ends the game (no owner left who could return) abortGame follows it in the same tick. Sent after the leaver's socket left the room, so the leaver never gets it.",
    },
    // ==================== /help ====================
    assistHint: {
        payload: obj({
            v: konst(1),
            source: enm('help', 'tutorial'),
            kind: enm('bid', 'card', 'tip', 'status'),
            turnKey: str({ description: 'game.turnKey() when it was answered: a client drops a hint whose turnKey is not the current turn' }),
            headline: str({ description: 'the suggestion ("Bid 4", "Lead A♣") or, for kind status, the whole reply (a refusal, the off-turn status line)' }),
            reasons: arr(str(), { maxItems: 2 }),
            uses: int({ minimum: 0, description: 'counted /help uses of this player this game, this one included' }),
            freeUses: int({ minimum: 0, description: 'free uses per game (3); more makes the game bot-assisted for the player' }),
            assisted: bool(),
            counted: bool({ description: 'this answer was counted (false: a forced move, a re-ask on a turn already counted, a status reply)' }),
            details: arr(str(), { maxItems: 4 }),
            confidence: enm('only', 'certain', 'clear', 'close', 'any', 'quick'),
            suggest: anyOf(obj({ bid: str() }), obj({ card: ref('card') })),
            codes: arr(str()),
            tipId: str(),
            actions: arr(enm('keep', 'off')),
            note: str(),
            // additive (2026-11-21, the over-the-shoulder view)
            watched: ref('position'),
            // additive (2026-11-19, owner): a game with a native bot seat
            unlimited: bool({ description: 'true only in a game with a native bot seat (lobby Add Bot, tournament filler, solo; never a lazy or resign bot: assistState.isFreeHelpGame): /help has no limit there (the game is in the bot-game stats anyway), assisted is always false, no warning or crossing note is sent, and clients show no count or free/limit words. Absent otherwise. Internal: never shown' }),
        }, { optional: ['details', 'confidence', 'suggest', 'codes', 'tipId', 'actions', 'note', 'unlimited', 'watched'] }),
        status: 'active', to: 'socket', seq: false,
        added: ['watched'],
        clientReads: reads(W.game, I.game('register')),
        emittedFrom: ['server/socket/assistHandlers.js:help', 'server/socket/assistHandlers.js:sendStatus', 'server/socket/assistHandlers.js:sendTip', 'server/socket/assistHandlers.js:sendAdvice', 'server/socket/shoulderView.js:mirrorHint'],
        notes: "watched (additive 2026-11-21, the over-the-shoulder view): a copy of the hint the watched seat's owner just got, sent to each over-the-shoulder watcher of that seat (a pure spectator with the clientHello cap shoulderView whose watchHand stands): kind bid / card (its /help answers and its tutorial advice) and kind tip (rule tips only: never T.welcome, T.graduate or T.done), never kind status; without `note` and `actions` (the asker's own warning and buttons); uses / freeUses / assisted / counted / unlimited describe the WATCHED player (clients show no count on it). Mirrored whatever the owner's client renders (its cap assist / tutorial) and only as hints come: nothing is replayed to a new watcher. Watchers never ask (/help stays 'for players only'). New (2026-11-18, /help plan H2c; private, unsequenced. Web reads it from 2026-11-19 (H3: the clientHello cap assist, client/src/ui/components/AssistCard.js above the hand, the suggested card or bid ringed, cleared on the events below; a reply whose turnKey's stage, seat or bid count is not the current turn's is dropped); iOS from the build after 1.2.3 (17) (H4)). Only to a socket that sent the clientHello cap assist ($defs.clientCapAssist), as the reply to its own /help or ?help (chatMessage); every other socket gets the same reply as private gameLogEntry lines. kind bid / card: the bid or card a Mary bot would choose in that seat (server/game/assist), with up to 2 reasons, up to 4 details (a 'Why?' expander), the confidence (UI labels: Only legal card, Sure thing, Clear choice, Close call, Any card works, Quick suggestion) and suggest; note carries the warning on the last free use or 'This game now counts as bot-assisted for you.' on the use that crosses it. kind status: no suggestion (headline is the whole reply: a bot plays the seat, the rate limit, nothing to suggest, the off-turn status line, an error, players only, once the game starts), never counted. The tutorial (2026-11-19, the LEAN scope with the fade-out; docs/claude/assist.md, The tutorial): source tutorial with kind bid / card is the same answer pushed on the seat's own non-forced decision while its tutorial is on (counted always false, never a room notice; from the end of the 2-card hand only for tricky choices); source tutorial with kind tip is a rule tip (headline = a short title, reasons = [the tip's text], tipId 'T.welcome' | 'T.trump' | 'T.noTrump' | 'T.bid' | 'T.set' | 'T.bore' | 'T.zero' | 'T.lead' | 'T.follow' | 'T.void' | 'T.partnerWins' | 'T.hiJoker' | 'T.broken' | 'T.made' | 'T.handScore' | 'T.rainbow' | 'T.oneCard' | 'T.graduate' | 'T.done', counted false), sent only to a socket with the clientHello cap tutorial ($defs.clientCapTutorial; others get the private line 'Tip: <text>'); actions ['keep', 'off'] only on T.welcome (Keep / Turn off: the client sends chatMessage '/tutorial keep' or '/tutorial off'; closing it with its x sends '/tutorial close', which, unlike keep, dismisses an auto-started tutorial for the account); source tutorial with kind status answers a /tutorial command privately (e.g. 'Tips off. /help still works any time.'). A tip and the advice of the same decision arrive tip first. Every text is at most 280 characters. Clear it on the next updateTurn, the player's own bidReceived / cardPlayed, hand end, or a turnKey that is not the current turn's. iOS (the build after 1.2.3 (17)) sends the cap and reads it (GameSocketHandler; ServerEvent.assistHint decoded with seq nil, every field optional but kind and headline; TableReducer+Assist: AssistCardView above the hand or the bid panel, the suggested card's glow, the suggested bid's ring, the lightbulb by the hand); builds <= 17 never send the cap, so they keep the private lines. unlimited (additive 2026-11-19, owner \"Unlimited, keep notice\"): true in a game with a native bot seat (assistState.isFreeHelpGame), where /help has no limit: uses still counts (the room notice \"<name> used /help.\" stays, once per counted turn; the game-end record still marks more than 3 counted uses, profileHandlers.buildGameEndRecord), freeUses stays 3 so shipped decoders keep working, assisted is never true, note never carries the warning or the crossing. Owner wording rule (say nothing): clients show no count and never the words free, unlimited or bot-assisted in such a game (footer just 'What our strongest bot would play', /help described as just 'Ask a bot for advice'); the flag name is internal. Clients also know such a game before any hint or snapshot from their own table state (a seat whose controller is a native bot, snapshot seats[].controller 'bot': web GameState, iOS PlayersSlice; never a lazy or resign bot). The ask's label (the lightbulb, /help in the chat list) is 'Ask a bot for advice' in every game (owner 2026-11-19).",
    },

    assistState: {
        payload: obj({
            tutorial: bool({ description: 'the tutorial is on for this player now' }),
            auto: bool({ description: 'it was turned on by the auto-start (a new account\'s first game), not by the player' }),
            uses: int({ minimum: 0, description: 'counted /help uses of this player this game' }),
            freeUses: int({ minimum: 0, description: 'free uses per game (3)' }),
            assisted: bool({ description: 'this game counts as bot-assisted for the player (more than 3 counted /help uses, or the tutorial); always false in a game with a native bot seat' }),
            unlimited: bool({ description: 'as assistHint.unlimited: true only in a game with a native bot seat; absent otherwise' }),
        }, { optional: ['unlimited'] }),
        status: 'active', to: 'socket', seq: false,
        clientReads: reads(W.game, []),
        emittedFrom: ['server/socket/assistHandlers.js:sendAssistState'],
        notes: "New (2026-11-19, the tutorial; private, unsequenced): the seat owner's /help and tutorial state, sent ONLY to a socket with the clientHello cap tutorial ($defs.clientCapTutorial): on every change (/tutorial on / off, the auto-start, the first own decision of an auto-started tutorial making the game bot-assisted, a counted /help) and after rejoinSuccess / restorePlayerState (and a lazy owner's watch). A client shows the 'Tutorial on' chip with its off switch while tutorial is true (the off switch sends chatMessage '/tutorial off'); after a reload snapshot v2's viewer.assist carries tutorial / auto too. Shipped iOS builds never send the cap, so never get it. Owner wording rule in a game with a native bot seat (unlimited): no count, free, limit or bot-assisted words.",
    },

    // ==================== Profile ====================
    badgesAwarded: {
        payload: obj({ gameId: str(), badges: arr(ref('earnedBadge'), { minItems: 1 }) }),
        status: 'active', to: 'socket', seq: false,
        clientReads: reads(W.profile, []),
        emittedFrom: ['server/socket/badgeAwards.js:notify'],
        notes: 'New (2026-11-25, badges; private, unsequenced): the badges this player newly earned in the game that just ended (or a lifetime badge its stats reached), sent after the game\'s stats are written, so shortly after gameEnd, ONLY to the player\'s live socket when it has the clientHello cap badges ($defs.clientCapBadges; the web, no iOS build). Each badge once, the first time it is earned. A player who is offline gets no event and finds the badge on their profile.',
    },
    profileResponse: {
        payload: okFail({ profile: ref('profile'), avatarUrl: ref('avatarUrl'), scope: statsScope, badges: arr(ref('earnedBadge')) }, { optional: ['avatarUrl', 'scope', 'badges'] }),
        status: 'active', to: 'self',
        added: ['avatarUrl', 'scope', 'badges'],
        notes: SCOPE_ECHO_NOTE + BADGES_NOTE,
        clientReads: reads(W.profile, I.profile),
        emittedFrom: ['server/socket/profileHandlers.js:getProfile'],
    },
    profilePicUpdateResponse: {
        payload: okFail({ profilePic: int({ minimum: 1, maximum: 82 }) }),
        status: 'active', to: 'self',
        clientReads: reads(W.profile, I.profile),
        emittedFrom: ['server/socket/profileHandlers.js:updateProfilePic'],
    },
    profilePicUploadResponse: {
        payload: okFail({ customProfilePic: str(), avatarUrl: ref('avatarUrl') }, { optional: ['avatarUrl'] }),
        status: 'active', to: 'self',
        added: ['avatarUrl'],
        clientReads: reads(W.profile, I.profile),
        emittedFrom: ['server/socket/profileHandlers.js:uploadProfilePic'],
    },
    searchPlayersResponse: {
        // query: the request's query as sent, on every answer to a non-blank
        // one (additive 2026-11-15): web drops a reply to an older query
        payload: anyOf(
            variant('success', obj({ success: konst(true), players: arr(ref('playerSearchRow')), avatarUrls: ref('avatarUrlsByUsername'), query: str() }, { optional: ['avatarUrls', 'query'] })),
            variant('failure', obj({ success: konst(false), message: str(), query: str() }, { optional: ['query'] })),
        ),
        status: 'active', to: 'self',
        added: ['avatarUrls', 'query'],
        notes: 'query (2026-11-15) echoes the request\'s query so search as you type (web; iOS from the build after 1.2.8 (49), the Players sheet) ignores a stale reply.',
        clientReads: reads(W.profile, I.profile),
        emittedFrom: ['server/socket/profileHandlers.js:searchPlayers'],
    },
    playerCardsResponse: {
        payload: anyOf(
            variant('success', obj({ success: konst(true), players: arr(ref('playerSearchRow')), avatarUrls: ref('avatarUrlsByUsername') }, { optional: ['avatarUrls'] })),
            fail(),
        ),
        status: 'active', to: 'self',
        notes: 'New (2026-11-27): the answer to playerCards, to the asking socket only: searchPlayersResponse\'s rows (the same projection and mapping: customProfilePic null, a custom picture\'s URL in avatarUrls) for the named players that have an account, in the order asked, each once; merged accounts are left out as search leaves them out. Web folds avatarUrls into the rows (utils/avatar.js foldAvatarPayload) and draws the online list\'s pictures (PlayerSearchPage); iOS reads it in ProfileSocketHandler (PlayerSearchState.applyCards). A failure ({success:false, message}) leaves the initials.',
        clientReads: reads(W.profile, I.profile),
        emittedFrom: ['server/socket/profileHandlers.js:playerCards'],
    },
    gameHistoryResponse: {
        payload: anyOf(
            variant('success', obj({ success: konst(true), games: arr(ref('historyGame'), { maxItems: 20 }), more: bool(), before: int({ minimum: 1 }) }, { optional: ['before'] })),
            fail({ before: int({ minimum: 1 }) }, { optional: ['before'] }),
        ),
        status: 'active', to: 'self',
        notes: 'New (2026-11-28, the hand history viewer): the answer to getGameHistory, to the asking socket only: the asker\'s games that kept their plays, newest first, at most 20; `more` when older ones exist (ask again with `before` = the last row\'s completedAt); `before` echoes the request\'s, so the page tells a first page from a later one. Each game: the four seats\' names by position - 1 (a deleted account\'s is [deleted]), the asker\'s own position (null if the record\'s seat names no longer show it) and the final scores [team1, team2] (team1 = positions 1 and 3). Web: ui/screens/GameHistoryPage.js. iOS (from the build after 1.2.9 (58)): ProfileSocketHandler -> GameHistoryState, read leniently (a row it cannot draw is dropped).',
        clientReads: reads(W.profile, I.profile),
        emittedFrom: ['server/socket/historyHandlers.js:getGameHistory'],
    },
    gameDetailResponse: {
        payload: anyOf(
            variant('success', obj({ success: konst(true), gameId: str(), game: ref('historyGameDetail') })),
            fail({ gameId: str() }),
        ),
        status: 'active', to: 'self',
        notes: 'New (2026-11-28, the hand history viewer): the answer to getGameDetail, to the asking socket only, `gameId` echoed on both variants. `game` is the list row plus `scorecard` (the scorecard rows, $defs.scorecardHand: trump, dealer, bids, tricks taken, points, running scores, faults) and `hands` (one per scorecard row, the same order and handNo: every trick\'s lead, winner and the four cards by position - 1; `auto` lists the positions whose card the seat\'s human did not play (a lazy, AFK or resign bot); botBids / timeoutBids the positions whose bid a bot made or the bid clock\'s timeout made; `redeals` the bids of the all-zero deals thrown away before the hand). The dealt hands are not sent: every dealt card is played, so each seat\'s hand is its cards in `tricks`. `coach` (additive, 2026-12-19): the ASKER\'S OWN up to three costliest moves and what the Mary bot does there ($defs.coachMove), the worst first; empty when none cost much; absent until the game is graded or when the asker made no move alone; another player\'s is never sent. iOS (from the build after 1.2.9 (58)): ProfileSocketHandler -> GameHistoryState.',
        clientReads: reads(W.profile, I.profile),
        emittedFrom: ['server/socket/historyHandlers.js:getGameDetail'],
    },
    gameNotes: {
        payload: obj({ gameId: str(), notes: arr(ref('gameNote'), { maxItems: 40 }) }),
        status: 'active', to: 'socket', seq: false,
        clientReads: reads(W.profile, []),
        emittedFrom: ['server/socket/gameNotes.js:broadcast'],
        notes: 'New (2026-12-06, game notes; private, unsequenced): a finished game\'s notes so far, oldest first, ONLY to a player of that game whose live socket has the clientHello cap gameNotes ($defs.clientCapGameNotes; the web, no iOS build). Sent once the game\'s record is written, so shortly after gameEnd, with an empty list (it says "this game takes notes": only a game kept in Game History does, and the web then shows the Notes field on its results screen), and again with the whole list after every accepted addGameNote. A note whose author the receiver blocked is left out of that socket\'s copy. Web: handlers/profileHandlers.js -> main.js onGameNotes -> the score modal\'s notes (ui/components/GameNotes.js), only for the game whose results are up.',
    },
    addGameNoteResponse: {
        payload: anyOf(
            variant('success', obj({ success: konst(true), gameId: str() })),
            fail({ gameId: str() }),
        ),
        status: 'active', to: 'self',
        notes: 'New (2026-12-06, game notes): the answer to addGameNote, to the asking socket only, `gameId` echoed on both variants. Success: the note is stored (the list itself comes in gameNotes). Failure messages: Game not found (no such game, not a player of it, or a game not kept in Game History), Notes are closed for this game (more than 24 hours after it ended), This game has all the notes it can hold (40), Write a note first (blank after trimming), User not found, Database error.',
        clientReads: reads(W.profile, []),
        emittedFrom: ['server/socket/gameNotes.js:addGameNote'],
    },
    playerProfileResponse: {
        payload: okFail({ profile: ref('profile'), avatarUrl: ref('avatarUrl'), scope: statsScope, badges: arr(ref('earnedBadge')) }, { optional: ['avatarUrl', 'scope', 'badges'] }),
        status: 'active', to: 'self',
        added: ['avatarUrl', 'scope', 'badges'],
        notes: SCOPE_ECHO_NOTE + BADGES_NOTE,
        clientReads: reads(W.profile, I.profile),
        emittedFrom: ['server/socket/profileHandlers.js:getPlayerProfile'],
    },
    leaderboardResponse: {
        payload: okFail({ leaderboard: arr(ref('leaderboardRow')), avatarUrls: ref('avatarUrlsByUsername'), scope: statsScope }, { optional: ['avatarUrls', 'scope'], failScope: true }),
        status: 'active', to: 'self',
        added: ['avatarUrls', 'scope'],
        notes: 'Skill rating (additive 2026-12-19; a player row, the same in every scope; never the Population row): ratingGames is the whole games graded so far (absent with none); rating (Mary, the strongest bot, is 1500) and ratingError (95% sure within that much either way) are present only from 30 of them on. Every row has customProfilePic null; custom pictures are avatarUrls {username: url} (V1_REMOVALS #19 B, docs/avatars.md). iOS 1.2.0 (build 6, the App Store build) shows no leaderboard picture; the next iOS build (after 1.2.0 build 6) shows avatarUrls[username], else the stock profilePic, in Stats. ' + SCOPE_ECHO_NOTE,
        clientReads: reads(W.board, I.board),
        emittedFrom: ['server/socket/profileHandlers.js:getLeaderboard'],
    },
    recordsResponse: {
        payload: okFail({
            records: obj({ allTime: ref('recordsPeriod'), thisYear: ref('recordsPeriod'), thisMonth: ref('recordsPeriod') }, { open: true }),
            totalGames: int({ minimum: 0 }),
            periodGames: obj({ allTime: int({ minimum: 0 }), thisYear: int({ minimum: 0 }), thisMonth: int({ minimum: 0 }) }),
            scope: statsScope,
        }, { optional: ['scope'], failScope: true }),
        status: 'active', to: 'self',
        added: ['scope', 'periodGames'],
        notes: 'iOS reads it from the next iOS build (after 1.2.0 build 6: the Records tab of Stats); every field optional there (a missing period or record shows "No games yet"). In the bots / all scopes a record\'s `players` lists the humans, then the bot personas (\'🤖 Mary\'); a team of two bots never holds a team record. totalGames is the scope\'s ALL-TIME game count (unchanged for shipped clients); periodGames (additive 2026-11-14) is the game count of each period, the same scope filter and period boundaries (server-local year / month) as that period\'s records, so periodGames.allTime equals totalGames. The web shows each period\'s count on its column; iOS 1.2.1 build 9 shows the selected period\'s (falling back to totalGames for All Time only, against a server without periodGames). Each non-null period carries superlatives (additive 2026-11-20, $defs.recordsSuperlative): player titles from the same records (same scope filter and period boundaries), each won by the human player(s) with the best value among players with at least 5 games there whose seats the record names (statsDeltas.byPosition with statsDeltas.names, or an unambiguous teamNPlayers match for 2026-11-15..20 records); never a bot persona or [deleted]. The web shows a Superlatives list in each period box; clients ignore an absent or empty list. ' + SCOPE_ECHO_NOTE,
        clientReads: reads(W.records, I.records),
        emittedFrom: ['server/socket/profileHandlers.js:getRecords'],
    },

    // ==================== Tournament ====================
    tournamentCreated: {
        payload: ref('tournamentClientState'),
        status: 'active', to: 'self',
        clientReads: reads(W.tour, I.tour),
        emittedFrom: ['server/socket/tournamentHandlers.js:createTournament'],
    },
    tournamentJoined: {
        payload: anyOf(
            variant('member', ref('tournamentClientState')),
            variant('spectator', obj({ ...tournamentStateProps(), isSpectator: konst(true) }, { optional: ['winners', 'readyDeadlinePassed', 'pairings', 'cut', 'cutForABuck'] })),
        ),
        status: 'active', to: 'self',
        clientReads: reads(W.tour, I.tour),
        emittedFrom: ['server/socket/tournamentHandlers.js:joinTournament', 'server/socket/tournamentHandlers.js:spectateTournament', 'server/socket/tournamentHandlers.js:returnToTournament', 'server/socket/tournamentHandlers.js:rollbackRound'],
        notes: 'isSpectator false to a member (additive 2026-12-26): a spectator may become one (late arrivals), and the Android app keeps its flag when the key is absent. Also sent to everybody still there when round 1 could not start (rollbackRound): the waiting lobby again.',
    },
    tournamentPlayerJoined: {
        payload: obj({ username: str(), players: arr(ref('tournamentPlayer')), scoreboard }),
        status: 'active', to: 'tournament',
        clientReads: reads(W.tour, I.tour),
        emittedFrom: ['server/socket/tournamentHandlers.js:joinTournament', 'server/socket/seatLifecycle.js:reattachTournament'],
        notes: 'scoreboard (additive, 2026-11-11): the whole sorted scoreboard, the joiner\'s new row included; web redraws the lobby\'s table from it, iOS from 1.2.2 (build 10) replaces its scoreboard with it when present; iOS up to 1.2.1 reads only players.',
    },
    tournamentPlayerLeft: {
        payload: obj({ username: str(), players: arr(ref('tournamentPlayer')), newCreator: orNull(str()), reason: konst('hostIdle') }, { optional: ['username', 'reason'] }),
        status: 'active', to: 'tournament',
        added: ['reason'],
        clientReads: reads(W.tour, I.tour),
        emittedFrom: ['server/socket/tournamentHandlers.js:leaveTournament', 'server/socket/queueHandlers.js:handleDisconnect', 'server/socket/tournamentHandlers.js:releaseStaleTournamentSeat', 'server/socket/tournamentLiveness.js:handOffHost', 'server/socket/tournamentLiveness.js:announceHostChange'],
        notes: 'username is absent when the leaver had no registered user (user?.username), and when nobody left: a member came back and the host role moved with it (2026-12-25, the host who had dropped is host again: announceHostChange). reason \'hostIdle\' (additive 2026-11-15): nobody left; the idle host (username, still a member) handed the role to newCreator (tournamentLiveness.handOffHost). Web and iOS 1.2.0 read only players and newCreator, which is what moves Begin / Cancel: web toasts "X is now the tournament host" and drops the old host\'s controls, iOS 1.2.0 sets creatorUsername (the old host\'s buttons go, the new host\'s appear); iOS from 1.2.2 (build 10) also shows the web\'s toast when newCreator differs from the host it had (reason is still not read: the idle hand-off\'s tournamentMessage notice says why).',
    },
    tournamentReadyUpdate: {
        payload: obj({ players: arr(ref('tournamentPlayer')), allReady: bool(), readyDeadlinePassed: bool() }, { optional: ['readyDeadlinePassed'] }),
        status: 'active', to: 'tournament',
        added: ['readyDeadlinePassed'],
        clientReads: reads(W.tour, I.tour),
        emittedFrom: ['server/socket/tournamentHandlers.js:tournamentReady', 'server/socket/tournamentHandlers.js:tournamentUnready', 'server/socket/tournamentHandlers.js:rollbackRound', 'server/socket/tournamentLiveness.js:onReadyDeadline'],
        notes: 'readyDeadlinePassed (additive 2026-11-15, between rounds only): the ready deadline passed, so the host\'s Begin starts the round with the host and the ready members and the rest sit out; sent at the deadline and after a rolled-back start too. allReady keeps its meaning (every connected member ready). Web enables Begin as "Start with ready players"; iOS up to 1.2.1 ignores it and keeps Begin disabled until all are ready (the idle host hands the role on once, and the next idle spell gets the round started by the server: tournamentLiveness); iOS from 1.2.2 (build 10) reads it optionally here and on tournamentJoined (absent: unchanged / not passed), enables Begin as "Start with ready players" and marks the members who would sit out (TournamentBegin).',
    },
    tournamentMessage: {
        payload: ref('tournamentChatLine'),
        status: 'active', to: ['tournament', 'socket'],
        clientReads: reads(W.tour, I.tour),
        emittedFrom: ['server/socket/tournamentHandlers.js:tournamentChat', 'server/socket/tournamentHandlers.js:spectateTournament', 'server/socket/tournamentHandlers.js:setTournamentRounds', 'server/socket/tournamentHandlers.js:rollbackRound', 'server/socket/tournamentLiveness.js:onReadyDeadline', 'server/socket/tournamentLiveness.js:handOffHost', 'server/socket/tournamentLiveness.js:startForIdleHost', 'server/socket/cutForABuck.js:roomLine', 'server/socket/cutForABuck.js:legacyLines', 'server/voice/tournamentVoice.js:noteOldClient', 'server/socket/tournamentLateJoin.js:arrived', 'server/socket/tournamentLateJoin.js:tell'],
        notes: 'Late arrivals (2026-12-26; server/socket/tournamentLateJoin.js): the room line "<name> joined the tournament.", and private, unstored system lines to the one it concerns (missed rounds, no seat to take, and, without the clientHello cap lateJoin, that /join may be typed here). SFU voice (2026-12-01; VOICE_SFU=tournament only): one private, unstored system line to a member WITHOUT the clientHello cap sfuVoice entering a tournament\'s SFU voice room, once per user per tournament per process: iOS "Update BAB Online in the App Store to use voice in this tournament lobby.", web "Reload this page to use voice in this tournament lobby.", Android "Update BAB Online in Google Play to use voice in this tournament lobby.", any other client "Update the app to use voice in this tournament lobby.". Each line keeps the words "voice in this tournament lobby" (any case): the Android app knows the line by them, to keep it as the lobby\'s banner. Cut for a buck (2026-11-25; server/socket/cutForABuck.js): room system lines at the start ("Cut for a buck! Everyone still here draws a card. ..."), the begin ("Cut for a buck: 9 players." plus "al and cy were not back in time."), "Not enough players for cut for a buck.", "<host> ended cut for a buck.", "<winner> won cut for a buck." and, after a deploy, "Cut for a buck continues in 30 s after a server update."; and private (to: socket, unstored) lines to each member and spectator WITHOUT the clientHello cap cutForABuck, which shows the round in chat: "Round 2: alice 9♥, bob 3♠, carol 3♦. bob and carol are out.", "Round 4: everyone tied on 7s, so draw again.", "Reshuffling: the deck ran out." (names only, never team words; jokers "HI joker" / "LO joker"). system: true and type: \'system\' (additive, 2026-11-15) mark a server notice (spectateTournament, rollbackRound, the ready deadline, the idle-host hand-off and the server start past the deadline); a player line has neither, so a player who registered "System" before it was reserved cannot pass for one. Web styles by system; iOS 1.2.0 (ChatMessage.from reads type) shows type \'system\' as a dim line without the name and without the report/block menu. username stays \'System\'; iOS 1.2.0 filters lines by blocked username before reading type, so blocking a legacy "System" account hides notices there.',
    },
    tournamentSettingsUpdated: {
        payload: obj({ totalRounds: int({ minimum: 1, maximum: 5 }), by: orNull(str()), name: str() }, { optional: ['name'] }),
        status: 'active', to: 'tournament',
        added: ['name'],
        clientReads: reads(W.tour, []),
        emittedFrom: ['server/socket/tournamentHandlers.js:setTournamentRounds', 'server/socket/lobbyNaming.js:renameTournament'],
        notes: 'New (2026-11-25): the host (by) set the number of rounds (setTournamentRounds), lobby phase only. Web redraws the scoreboard columns, the host\'s Rounds picker and the round line ("Waiting to start · 3 rounds"; ui/screens/TournamentLobby.js setTournamentTotalRounds); iOS from build 41. name is there after a rename (renameTournament): the title follows it on the web, and on iOS from build 114 (TournamentState.applyName). Shipped iOS builds ignore it and see the system tournamentMessage that follows; their empty lobby scoreboard keeps its columns until round 1\'s tournamentRoundStart (totalRounds) corrects them. Every tournament event and tournamentClientState already carries totalRounds.',
    },
    onlineList: {
        payload: obj({ onlineCount: int({ minimum: 0 }), onlineUsers: arr(str()) }),
        status: 'active', to: 'socket',
        clientReads: reads(W.lobby, []),
        emittedFrom: ['server/socket/onlinePresence.js:watchOnline', 'server/socket/onlinePresence.js:emitList'],
        notes: 'New (2026-12-08; the web only): who is online, for a socket that asked with watchOnline {on: true} (the Players button in the game and tournament lobbies): once in answer, then at every change of the list (a name coming online or going offline), the same count and names the main room reads from mainRoomPlayerJoined / mainRoomPlayerLeft. Unsequenced.',
    },
    tournamentRoundStart: {
        payload: obj({ roundNumber: int({ minimum: 1 }), totalRounds: int(), assignments: arr(obj({ humanCount: int({ minimum: 0 }), botCount: int({ minimum: 0 }) })), pairings: arr(ref('roundPairings')) }, { optional: ['pairings'] }),
        status: 'active', to: 'tournament',
        added: ['pairings'],
        clientReads: reads(W.tour, I.tour),
        emittedFrom: ['server/socket/tournamentHandlers.js:startTournamentRound'],
        notes: 'pairings (additive 2026-11-25, optional; TournamentState.pairingsWire): every round so far, {roundNumber, tables: [{gameId, teams: [[username | null, username | null] x 2]}]} (null: a bot; a table that never seated is left out); absent while no table anywhere has two members (the lobby phase, a 1-member tournament). Web shows the round\'s pairings and "Partners so far" from it (ui/screens/tournamentPairings.js); iOS from build 41; shipped clients ignore it. Here the round just planned is included with gameId null (its tables are created after the announce); a member who leaves during the announce is still shown in it until the next tournament event.',
    },
    tournamentGames: {
        payload: obj({ activeGames: arr(ref('tournamentActiveGame')), pairings: arr(ref('roundPairings')) }, { optional: ['pairings'] }),
        status: 'active', to: 'tournament',
        clientReads: reads(W.tour, I.tour),
        emittedFrom: ['server/socket/tournamentLateJoin.js:sendGames'],
        notes: 'New (2026-12-26): the round\'s tables as they are now, for the tournament lobby\'s list of games: when a round\'s tables are made (before it only tournamentJoined and tournamentGameComplete named them, so a spectator or a member sitting out saw no table until one finished) and when a late arrival takes a bot\'s seat (humanPlayers and botCount follow). pairings as on tournamentGameComplete. Read by the web, and by iOS and the Mac from build 109; older builds ignore it.',
    },
    tournamentGameAssignment: {
        payload: obj({ gameId: str(), tournamentId: str(), roundNumber: int({ minimum: 1 }) }),
        status: 'active', to: 'socket',
        clientReads: reads(W.tour, I.tour),
        emittedFrom: ['server/socket/tournamentHandlers.js:startTournamentRound', 'server/socket/tournamentLateJoin.js:seat', 'server/socket/upgradeGate.js:sendVoiceEnd'],
        notes: 'Also (2026-12-01) once per upgrade-gated iOS socket of build 41 or later, right after the main push\'s updateRequired, with gameId and tournamentId "updateRequired" (no game or tournament has that id): iOS ends every voice call on this event without leaving the screen (VoiceChatManager.changeRoom, builds 41 to 60), and the update screen covers its mute and Leave. Never to a gated Android socket: its handler would move whatever screen it is on to the table.',
    },
    tournamentGameComplete: {
        payload: obj({
            gameId: str(), score: ref('teamPair'), aborted: konst(true),
            activeGames: arr(ref('tournamentActiveGame')), scoreboard, currentRound: int({ minimum: 0 }), totalRounds: int(),
            pairings: arr(ref('roundPairings')),
        }, { optional: ['aborted', 'pairings'] }),
        status: 'active', to: 'tournament',
        added: ['pairings'],
        clientReads: reads(W.tour, I.tour),
        emittedFrom: ['server/socket/gameHandlers.js:handleHandComplete', 'server/socket/tournamentHandlers.js:handleAbortedTournamentGame'],
        notes: 'pairings (additive 2026-11-25, optional; TournamentState.pairingsWire): every round so far, {roundNumber, tables: [{gameId, teams: [[username | null, username | null] x 2]}]} (null: a bot; a table that never seated is left out); absent while no table anywhere has two members (the lobby phase, a 1-member tournament). Web shows the round\'s pairings and "Partners so far" from it (ui/screens/tournamentPairings.js); iOS from build 41; shipped clients ignore it.',
    },
    tournamentRoundComplete: {
        payload: obj({ scoreboard, currentRound: int({ minimum: 0 }), totalRounds: int(), pairings: arr(ref('roundPairings')) }, { optional: ['pairings'] }),
        status: 'active', to: 'tournament',
        added: ['pairings'],
        clientReads: reads(W.tour, I.tour),
        emittedFrom: ['server/socket/tournamentHandlers.js:broadcastRoundOutcome', 'server/socket/tournamentHandlers.js:rollbackRound'],
        notes: 'rollbackRound (2026-11-15) sends it again, unchanged in shape, when a start past the ready deadline got no table: the members who sat out had gone to the round screen on tournamentRoundStart, and this puts both clients (web setTournamentPhase, iOS 1.2.0 phase / isReady) back between rounds, ready cleared as on the server. pairings (additive 2026-11-25, optional; TournamentState.pairingsWire): every round so far, {roundNumber, tables: [{gameId, teams: [[username | null, username | null] x 2]}]} (null: a bot; a table that never seated is left out); absent while no table anywhere has two members (the lobby phase, a 1-member tournament). Web shows the round\'s pairings and "Partners so far" from it (ui/screens/tournamentPairings.js); iOS from build 41; shipped clients ignore it. After a rollback the rolled-back round is gone from it.',
    },
    tournamentComplete: {
        payload: obj({ scoreboard, winners: arr(str()), cutForABuck: ref('cutResult'), pairings: arr(ref('roundPairings')) }, { optional: ['pairings', 'cutForABuck'] }),
        status: 'active', to: 'tournament',
        added: ['pairings', 'cutForABuck'],
        clientReads: reads(W.tour, I.tour),
        emittedFrom: ['server/socket/tournamentHandlers.js:finishTournament'],
        notes: 'Sent exactly once per tournament (tournamentHandlers.finishTournament). winners: the top scorers among the members when the last round completed (TournamentState.finalWinners, so a top scorer who leaves during Cut for a buck still wins). cutForABuck (additive 2026-11-25, optional): the result of Cut for a buck {winner, participants, rounds}, present only when a cut ran to a winner (absent when none ran, or the host\'s Cancel or the last member leaving ended it before a winner, so a tournament with no cut sends exactly the payload of before; once cutForABuckWinner is out, a Cancel, a leave or a deploy in the hold completes with that result); shipped clients ignore it and show their results overlay. pairings (additive 2026-11-25, optional; TournamentState.pairingsWire): every round so far, {roundNumber, tables: [{gameId, teams: [[username | null, username | null] x 2]}]} (null: a bot; a table that never seated is left out); absent while no table anywhere has two members (the lobby phase, a 1-member tournament). Web shows the round\'s pairings and "Partners so far" from it (ui/screens/tournamentPairings.js); iOS from build 41; shipped clients ignore it.',
    },
    // ==================== Cut for a buck (2026-11-25) ====================
    cutForABuckStart: {
        payload: obj({ candidates: arr(str()), startsInMs: int({ minimum: 0 }), deckCount: int({ minimum: 1 }) }),
        status: 'active', to: 'tournament',
        clientReads: reads(W.tour, []),
        emittedFrom: ['server/socket/cutForABuck.js:startGather'],
        notes: 'New (2026-11-25; contract/README.md "Cut for a buck"): the last table\'s result came in and Cut for a buck starts in startsInMs (the gather, CUT_GATHER_MS 15 s: people come back from their score screens; CUT_GATHER_AWAY_MS 60 s while a member is disconnected). Only when CUT_FOR_A_BUCK is not off, 2 or more members are connected and one of them has the clientHello cap cutForABuck; then the tournament is in phase \'cut\' (sockets without the cap see \'round_active\'). candidates: the members connected now; the participants are fixed at the gather\'s end (cutForABuckRound). deckCount: the full deck(s), 54 per 54 players. Followed by a room system line and lobbiesUpdated (the summary\'s cut: true). Read by the web and iOS from build 41; shipped clients ignore it.',
    },
    cutForABuckRound: {
        payload: obj({ round: int({ minimum: 1 }), participants: arr(str()), alive: arr(str()), deckCount: int({ minimum: 1 }), reshuffled: bool(), closesInMs: int({ minimum: 0 }) }),
        status: 'active', to: 'tournament',
        clientReads: reads(W.tour, []),
        emittedFrom: ['server/socket/cutForABuck.js:openRound'],
        notes: 'A round opens: everyone in alive draws one card from the deckCount face-down slots (0..deckCount-1, c2s cutForABuckDraw) within closesInMs (CUT_DRAW_MS, 15 s); then the server draws for whoever has not (cutForABuckDrew auto). A player still in who is disconnected, on a socket without the cap, or away (2 timeouts in a row, until a draw of their own (any cutForABuckDraw from them, one dropped as a repeat included) or a return to the lobby) is drawn for at once. reshuffled: fewer cards were left than players, so the full deck(s) were shuffled back (the table cleared). participants is the same list every round.',
    },
    cutForABuckDrew: {
        payload: obj({ round: int({ minimum: 1 }), username: str(), slot: int({ minimum: 0 }), auto: bool() }),
        status: 'active', to: 'tournament',
        clientReads: reads(W.tour, []),
        emittedFrom: ['server/socket/cutForABuck.js:draw', 'server/socket/cutForABuck.js:autoDraw'],
        notes: 'A player drew the card in slot (a taken slot went to the nearest free one; a null slot drew a random one). Never the card: every card stays secret until cutForABuckReveal. auto: the server drew for them (disconnected, no cap, away, or the window closed).',
    },
    cutForABuckLeft: {
        payload: obj({ round: int({ minimum: 0 }), username: str(), alive: arr(str()), freedSlot: int({ minimum: 0 }) }, { optional: ['freedSlot'] }),
        status: 'active', to: 'tournament',
        clientReads: reads(W.tour, []),
        emittedFrom: ['server/socket/cutForABuck.js:memberLeft'],
        notes: 'A player still in left the tournament: out (as left). freedSlot: the slot of their unrevealed draw this round, free again. Then, as it falls, cutForABuckWinner (one player left) or cutForABuckReveal (everyone left has drawn).',
    },
    cutForABuckReveal: {
        payload: obj({ round: int({ minimum: 1 }), draws: arr(ref('cutDraw')), eliminated: arr(str()), redraw: bool(), alive: arr(str()), nextInMs: int({ minimum: 0 }) }),
        status: 'active', to: 'tournament',
        clientReads: reads(W.tour, []),
        emittedFrom: ['server/socket/cutForABuck.js:reveal'],
        notes: 'Every card of the round, flipped together (draws in participant order). The lowest rank is out (suits never count; 2..A, then LO, then HI): eliminated, everyone tied on it. redraw: every player still in tied, nobody is out. Drawn cards never go back in the deck until a reshuffle. nextInMs: the next cutForABuckRound (CUT_REVEAL_MS, 4 s), or with one player left the time until tournamentComplete (CUT_WINNER_MS, 6 s; cutForABuckWinner follows at once). Members and spectators without the cap get the round as a private system tournamentMessage.',
    },
    cutForABuckWinner: {
        payload: ref('cutResult'),
        status: 'active', to: 'tournament',
        clientReads: reads(W.tour, []),
        emittedFrom: ['server/socket/cutForABuck.js:declareWinner'],
        notes: 'One player is left: the winner of Cut for a buck, with every participant and the rounds drawn. A room system line "<winner> won cut for a buck." follows; tournamentComplete (with the same cutForABuck) comes CUT_WINNER_MS later.',
    },
    tournamentLeft: {
        payload: empty,
        status: 'active', to: 'self',
        clientReads: reads(W.tour, I.tour),
        emittedFrom: ['server/socket/tournamentHandlers.js:leaveTournament', 'server/socket/tournamentHandlers.js:returnToTournament', 'server/socket/upgradeGate.js:replyLeave', 'server/socket/tournamentHandlers.js:releaseStaleTournamentSeat'],
    },
    tournamentCancelled: {
        payload: empty,
        status: 'active', to: 'tournament',
        clientReads: reads(W.tour, I.tour),
        emittedFrom: ['server/socket/tournamentHandlers.js:cancelTournament'],
    },


    // ==================== Admin panel (web; iOS from 1.2.2 build 10) ====================
    adminResponse: {
        payload: anyOf(
            variant('failure', obj({
                requestId: str(), action: str(), ok: konst(false),
                error: enm('forbidden', 'invalid', 'not_found', 'refused', 'last_admin', 'stale_plan', 'server'),
                message: str(),
            })),
            adminOk('searchPlayers', { players: arr(adminPlayerRow) }),
            adminOk('createResetLink', { username: str(), token: str({ pattern: '^[A-Za-z0-9_-]{43}$' }), expiresAt: str() }),
            adminOk('signOutEverywhere', { username: str(), revokedSessions: int({ minimum: 0 }), disconnected: int({ minimum: 0 }) }),
            adminOk('findDuplicates', { groups: arr(arr(obj({ username: str(), gamesPlayed: num(), botGamesPlayed: num(), createdAt: isoOrNull() }))) }),
            adminOk('planMerge', { plan: mergePlanView, planHash: str({ pattern: '^[0-9a-f]{64}$' }) }),
            adminOk('applyMerge', {
                result: obj({
                    target: str(), statsMerged: arr(str()), retired: arr(str()), gameRecords: int({ minimum: 0 }),
                    reports: int({ minimum: 0 }), otherUsersBlocks: int({ minimum: 0 }), chainedTombstones: int({ minimum: 0 }),
                    profilePic: bool(), signedOut: int({ minimum: 0 }),
                    // additive 2026-11-25: the tournament records re-pointed
                    tournamentRecords: int({ minimum: 0 }),
                }, { optional: ['tournamentRecords'] }),
            }),
            adminOk('listReports', { reports: arr(adminReportRow) }),
            adminOk('resolveReport', { report: adminReportRow }),
            adminOk('listAdmins', { admins: arr(obj({ username: str(), adminSince: isoOrNull() })) }),
            adminOk('setAdmin', { username: str(), isAdmin: bool(), changed: bool() }),
            adminOk('listAudit', { entries: arr(adminAuditRow), hasMore: bool() }),
            adminOk('listPlayers', { players: arr(adminPlayerRow), total: int({ minimum: 0 }), limit: int({ minimum: 1 }) }),
            adminOk('renameAccount', {
                username: str(), newName: str(), resumed: bool(), oldNameKept: bool(),
                gameRecords: int({ minimum: 0 }), reports: int({ minimum: 0 }), otherUsersBlocks: int({ minimum: 0 }),
                chainedTombstones: int({ minimum: 0 }), adminSetBy: int({ minimum: 0 }), resetLinks: int({ minimum: 0 }),
                revokedSessions: int({ minimum: 0 }), signedOut: int({ minimum: 0 }),
                tournamentRecords: int({ minimum: 0 }),
            }, ['tournamentRecords']),
            adminOk('deleteAccount', {
                username: str(), kind: enm('account', 'tombstone'), mergedInto: orNull(str()),
                gameRecords: int({ minimum: 0 }), reports: int({ minimum: 0 }), blockLists: int({ minimum: 0 }),
                resetLinks: int({ minimum: 0 }), tombstones: int({ minimum: 0 }), signedOut: int({ minimum: 0 }),
                tournamentRecords: int({ minimum: 0 }),
            }, ['tournamentRecords']),
        ),
        status: 'active', to: 'self',
        clientReads: reads('client/src/admin/adminApi.js:createAdminApi', 'iOSClient/BABOnline/Networking/Handlers/AdminSocketHandler.swift:register'),
        emittedFrom: ['server/socket/adminHandlers.js:adminRequest'],
        notes: 'The reply to adminRequest, to the requesting socket only (requestId and action echoed). failure: forbidden = not an admin right now (the one uniform refusal for every action and target: no account information), invalid = bad args or a wrong typed confirmation, not_found / refused / last_admin / stale_plan (the merge changed since its preview: preview again) / server; message is for the admin. createResetLink.token is the one-time link secret (/reset#<token>): shown to the admin once, never logged or audited. planMerge.plan is formatPlan\'s content as data (no picture bytes); planHash fingerprints the whole plan and applyMerge applies only when a fresh plan has the same hash. listPlayers: every account newest first, at most `limit` (500) rows; `total` is the true count (the panel says when the list is capped). deleteAccount: kind \'account\' = the player\'s own deletion (server/admin/accountDelete.js; counts of what changed), \'tombstone\' = only that merged / renamed name was removed (mergedInto names the account it pointed at, which is unchanged). renameAccount: username is the old name, newName the new; every saved session was revoked (the player signs in once with the new name); the old name became a redirect (oldNameKept; mergedInto + renamedAt, so sign-in with the old name and the account\'s password says "This account is now called X"; nobody else is told the new name); resumed = a second rename with the same names finished a partial one (also when the redirect was never written: oldNameKept then says whether it is now); a player row\'s renamed = that redirect, renameUnfinished = on a live account, the old name of its rename that stopped partway (the panel\'s Finish rename sends renameAccount {username: old, newName: the row}); an admin cannot rename their own account (refused). applyMerge / deleteAccount / renameAccount wait in one queue and are authorized again when their turn comes (forbidden if the admin lost the flag or was signed out meanwhile). iOS (from 1.2.2 build 10): AdminSocketHandler hands the reply to AdminApi by requestId (a dictionary read: unknown keys ignored, missing ones defaulted; State/Admin/AdminModels.swift); the reset token is kept in memory only while its sheet is open and never logged. iOS 1.2.0 / 1.2.1 register no handler and never get one (the reply goes only to the requesting socket).',
    },

    // ==================== Voice (relays) ====================
    voiceOffer: {
        payload: obj({ fromSocketId: str(), offer: obj({}, { open: true }), username: str() }, { optional: ['username'] }),
        status: 'active', to: 'socket',
        clientReads: reads(W.voice, I.voice),
        emittedFrom: ['server/socket/voiceHandlers.js:voiceOffer'],
        notes: 'username is the server-side name of the sender; absent if the sender is not signed in.',
    },
    voiceAnswer: {
        payload: obj({ fromSocketId: str(), answer: obj({}, { open: true }) }),
        status: 'active', to: 'socket',
        clientReads: reads(W.voice, I.voice),
        emittedFrom: ['server/socket/voiceHandlers.js:voiceAnswer'],
    },
    voiceIceCandidate: {
        payload: obj({ fromSocketId: str(), candidate: obj({}, { open: true }) }),
        status: 'active', to: 'socket',
        clientReads: reads(W.voice, I.voice),
        emittedFrom: ['server/socket/voiceHandlers.js:voiceIceCandidate'],
    },
    voicePeerList: {
        payload: obj({ peers: arr(ref('voicePeer')) }),
        status: 'active', to: 'self',
        clientReads: reads(W.voice, I.voice),
        emittedFrom: ['server/socket/mainRoomHandlers.js:joinLobby', 'server/socket/seatLifecycle.js:announceOwnerVoice', 'server/voice/gameVoice.js:announceSpectator', 'server/socket/playAgain.js:voiceAtReturn', 'server/voice/tournamentVoice.js:announceTable', 'server/voice/tournamentVoice.js:change', 'server/voice/tournamentVoice.js:relist'],
        notes: 'Since 2026-11-16 joinLobby lists (and voicePeerJoined goes to) mapped lobby members only: a seat held for its reload grace has a dead socket and a play-again hold none. At a play-again return (server/socket/playAgain.js) each moved member gets the moved members before it in row order (playAgain cap only). The receiver offers to every listed peer. A casual game\'s voice room (2026-11-16, server/voice/gameVoice.js) adds capable spectators: a newly admitted one gets the players (and, while spectators may talk, the spectators admitted before it), a returning owner (reconnect, /active reclaim) gets the voice spectators too; a block list that is loaded leaves a pair out. Tournament voice (2026-11-24, server/voice/tournamentVoice.js): at a tournament table\'s seating (right after positionUpdate) each connected human owner gets the owners before it in seat order (sockets with the cap tournamentVoice, or casualSpectators from iOS that starts voice muted: with assist, or build 18 and later; a reconnect there lists the same sockets, never during the seating\'s reveal hold); in a tournament\'s voice room (tournament:<id>: members on its lobby screen with the cap tournamentVoice, at most tournamentVoice.maxRoom(): env TOURNAMENT_VOICE_MAX, 2..20, default 20; the rest wait in line unlisted, see tournamentVoiceStatus) a member entering (tournamentCreated / tournamentJoined) gets the admitted members before it, and a member already in it gets every other one again.',
    },
    tournamentVoiceStatus: {
        payload: obj({
            admitted: bool({ description: 'false: waiting in line for a full room; true: let in (its voicePeerList follows)' }),
            cap: int({ minimum: 2, maximum: 20, description: 'the room\'s size limit now (tournamentVoice.maxRoom())' }),
        }),
        status: 'active', to: 'socket',
        clientReads: reads(W.voice, []),
        emittedFrom: ['server/voice/tournamentVoice.js:sendStatus'],
        notes: 'New (2026-11-25, the over-cap notice; private, unsequenced): a tournament\'s voice room (tournament:<id>) admits the first tournamentVoice.maxRoom() members on its lobby screen (env TOURNAMENT_VOICE_MAX, clamped 2..20, default 20) and the rest wait in line, unlisted. Only to a socket that sent the clientHello cap tournamentVoiceStatus ($defs.clientCapTournamentVoiceStatus): admitted false when it enters the record past the cap (and again when its lobby screen is drawn again while it still waits: a tournamentJoined to a member already in line), admitted true when an admitted member leaves and it moves into the room (its voicePeerList and the others\' voicePeerJoined come in the same tick). Nothing is sent when it leaves the line (seated at a table, a leave, a disconnect): a client forgets it with the screen. The web shows "Voice is full (N people)" in the tournament lobby\'s voice slot while it waits (client/src/main.js, Tournament voice); iOS reads it from 1.2.7 (listed for Swift in that release). Shipped clients never send the cap, so they never get it (they wait silently, as before).',
    },
    voicePeerJoined: {
        payload: ref('voicePeer'),
        status: 'active', to: 'socket',
        clientReads: reads(W.voice, I.voice),
        emittedFrom: ['server/socket/mainRoomHandlers.js:joinLobby', 'server/socket/lobbyHandlers.js:lobbySeatResumed', 'server/socket/seatLifecycle.js:announceOwnerVoice', 'server/voice/gameVoice.js:announceSpectator', 'server/socket/playAgain.js:voiceAtReturn', 'server/voice/tournamentVoice.js:announceTable', 'server/voice/tournamentVoice.js:change', 'server/voice/tournamentVoice.js:relist'],
    },
    voicePeerLeft: {
        payload: anyOf(variant('room', obj({ socketId: str() })), variant('private', obj({ socketId: str() }))),
        status: 'active', to: ['room', 'socket'], seq: false,
        clientReads: reads(W.voice, I.voice),
        emittedFrom: ['server/socket/seatLifecycle.js:disconnectOwner', 'server/socket/seatLifecycle.js:watchSeat', 'server/socket/lobbyHandlers.js:leaveLobby', 'server/socket/lobbyHandlers.js:releaseStaleLobbySeat', 'server/socket/queueHandlers.js:handleDisconnect', 'server/socket/lobbyHandlers.js:lobbySeatSuspended', 'server/socket/lobbyHandlers.js:startExtras', 'server/voice/gameVoice.js:removeVoiceSpectator', 'server/voice/gameVoice.js:playerLeftVoice', 'server/voice/gameVoice.js:endBlockedCall', 'server/socket/playAgain.js:voiceAtReturn', 'server/socket/playAgain.js:endLingeringEntry', 'server/socket/playAgain.js:leftOnResults', 'server/voice/tournamentVoice.js:change'],
        notes: 'room: a game seat owner dropped (game.broadcast); private: lobby peers (io.to(socketId)) and, since 2026-11-16, a game\'s voice peers: a voice spectator leaving (to the members, never the room), an entrant dropping or leaving during the draw, a demoted owner socket (watchSeat, both ways), a blocked pair (both ways), the spectator talk switch and its backstop (server/voice/gameVoice.js). Play again (2026-11-16, server/socket/playAgain.js), private, both ways: at a lobby-born game\'s end between the members moved back to the lobby and every other socket of the game\'s voice room (main-room spectators, owners not moved) except an older-app owner still on the score screen, whose calls with them linger until it leaves that screen (joinMainRoom, another entry point, a disconnect) or the lobby starts or goes. Every shipped iOS build only drops the peer on a private one.',
    },
    voiceSettings: {
        payload: obj({
            gameId: str(),
            host: orNull(str()),
            spectatorsCanTalk: bool(),
            role: enm('player', 'spectator', 'none'),
            canTalk: bool(),
            canChange: bool(),
        }),
        status: 'active', to: 'socket',
        clientReads: reads(W.voice, I.voice),
        emittedFrom: ['server/voice/gameVoice.js:sendVoiceSettings'],
        notes: 'New (2026-11-16, family lobbies; private, unsequenced, read by no shipped iOS build). Read by the web (handlers/voiceHandlers.js -> main.js onVoiceSettings) and iOS from 1.2.2 (build 12) (VoiceSocketHandler.applyVoiceSettings). Only to a socket that sent the casualSpectators cap, in a casual game (one started from a lobby; never the ambient demo; a tournament table: the end of this note): at the start (the table\'s players and the extras), on spectating or admission, as the answer to a setSpectatorsCanTalk from the game, when an owner drops, returns or reclaims a seat, and when an entrant leaves. role: player (a seat owner / entrant in voice), spectator (admitted to the voice room), none (a capable spectator refused: voice is full, 8 people). Since 2026-11-18 (owner: no spectator talk switch) spectatorsCanTalk is always true, canTalk is true for a player and a spectator (false only with role none) and canChange is always false (iOS 12-15 then hide their in-game switch); every field stays for the builds that read them. Until then canTalk could be false for a spectator (the switch off, or a main-room stranger at an all-legacy table), whose listen-only SDP the server gated, and canChange named who could send setSpectatorsCanTalk. host: the lobby host\'s username. Tournament tables (2026-12-25, tournament table voice): in a table\'s SFU room (sfuRoster with a gameId) every member gets it (role spectator for a tournament member watching and for an owner whose seat a bot plays, else player); at a mesh table only while a tournament member who watches is in its voice (that watcher, and every player with casualSpectators whose app has voice at a tournament table), and a watcher past 8 people gets role none (voice is full); an owner whose seat a bot plays has no voice at a mesh table and gets role none there (when the table leaves its SFU room, and after its rejoinSuccess), only on a client with the cap sfuTables: its voice stops until /active, and nothing says voice is full; otherwise a mesh table without such a watcher sends none, as before. host is null there. It never mutes or unmutes anyone: the client\'s own mute carries.',
    },
    voiceIceServers: {
        payload: obj({
            iceServers: arr(ref('iceServer'), { minItems: 1 }),
            turn: bool(),
            expiresInSec: orNull(int({ minimum: 0 })),
            requestId: str(),
        }, { optional: ['requestId'] }),
        status: 'active', to: 'self',
        clientReads: reads('client/src/voice/VoiceChatManager.js:fetchIceServers', I.voice),
        emittedFrom: ['server/socket/voiceHandlers.js:getVoiceIceServers'],
        notes: 'The reply to getVoiceIceServers. iceServers is an RTCPeerConnection iceServers list: turn true = Cloudflare TURN (username / credential on the turn: / turns: entry, valid expiresInSec more seconds; port-53 URLs dropped), false = the public STUN servers both clients used before (expiresInSec null). requestId echoes the request\'s. Never the API token.',
    },

    // ==================== Same room voice (2026-12-11) ====================
    // server/voice/sameRoom.js, docs/claude/voice.md "Same room". Only to a
    // socket with the cap sameRoom: a socket without it never gets either
    voiceSameRoom: {
        payload: obj({
            bootId: str({ description: 'the server process (utils/instanceId.bootId, as sfuRoster): a new one means the groups were lost; re-send yours with restore: true' }),
            group: arr(str(), { maxItems: 20, description: 'the other members of my group (in their apart-grace too), never one either side blocks; [] = none' }),
            peers: arr(ref('voiceSameRoomPeer'), { description: 'only in the reply to getVoiceSameRoom: the other signed-in people of my voice room (blocked pairs left out), capable = every socket of theirs in the room has the cap sameRoom' }),
            change: obj({
                by: str(),
                on: bool(),
                with: arr(str(), { minItems: 1, description: 'absent: by marked or unmarked me myself; present: the people who joined (on) or left (off) my group by that act' }),
            }, { optional: ['with'] }),
            ack: obj({ username: str(), on: bool() }),
            refused: konst(true),
        }, { optional: ['peers', 'change', 'ack', 'refused'] }),
        status: 'active', to: 'socket', seq: false,
        clientReads: reads(W.voice, I.voice),
        emittedFrom: ['server/voice/sameRoom.js:emitState'],
        notes: 'New (2026-12-11, Same room; private, unsequenced; only to a socket that sent the clientHello cap sameRoom, never a capless one, so their wire is byte-identical). The client stops playing every username in group (its manual mutes and saved volumes untouched), shows the Same room button only once one arrived for its room, and keeps applying its last group after a new bootId until its restore marks are answered. Sent: in reply to getVoiceSameRoom (with peers; [] outside voice), in reply to setVoiceSameRoom (with ack {username, on}, the request\'s; refused: true when refused; no ack while a restore waits for the other end\'s), to every capable socket of everyone whose group a setVoiceSameRoom changed (change {by, on, with?} only on sockets in the sender\'s voice context, never for a restore both ends made, a no-op, or across a block), and when the sweep drops a pair (apart for max(90 s, VOICE_SFU_GRACE_MS + 10 s), or a new block) to everyone whose group changed. iOS (and the Mac app) reads it from the build after 1.2.13 (82) (Voice/SameRoomSync.swift).',
    },
    voiceSameRoomHint: {
        payload: obj({ username: str() }),
        status: 'active', to: 'socket', seq: false,
        clientReads: reads(W.voice, I.voice),
        emittedFrom: ['server/voice/sameRoom.js:hint'],
        notes: 'New (2026-12-11, Same room; private, unsequenced; cap sameRoom only): username may be on the same network as me (the same public IPv4 address, or the same IPv6 /64). It carries no address and nothing derived from one, and never mutes anything: the client asks "You and <name> look like you\'re on the same Wi-Fi. Sitting together?" [Same room] [No thanks]. Sent during a getVoiceSameRoom of either side, to both sides\' capable sockets in that voice room, once per pair per 12 h per server process; only in a lobby, a casual game (its voice spectators too) or a tournament\'s voice of at most 8 people; never to a grouped or blocked pair or with SAME_ROOM=nohint.',
    },

    // ==================== Cloudflare SFU voice (2026-11-26) ====================
    // server/socket/sfuHandlers.js, server/voice/sfu/sfuRoom.js; the client
    // protocol is docs/claude/voice.md "SFU voice (server)". Nothing reads
    // them yet (web PR 2, iOS PR 3), and only a socket with the cap sfuVoice
    // in a tournament's SFU room (VOICE_SFU=tournament), or with sfuTables too
    // in one of its tables' SFU rooms, ever gets one
    sfuReply: {
        payload: anyOf(
            variant('session', obj({ requestId: str(), op: konst('session'), ok: konst(true), sessionId: ref('sfuSessionId'), sessionToken: str({ pattern: '^[A-Za-z0-9_-]{43}$' }) })),
            variant('push', obj({ requestId: str(), op: konst('push'), ok: konst(true), sessionId: str(), answer: ref('sfuAnswer'), tracks: arr(ref('sfuTrackResult')) })),
            variant('pull', obj({ requestId: str(), op: konst('pull'), ok: konst(true), sessionId: str(), requiresImmediateRenegotiation: bool(), offer: orNull(ref('sfuOffer')), tracks: arr(ref('sfuPulledTrack')) })),
            variant('renegotiate', obj({ requestId: str(), op: konst('renegotiate'), ok: konst(true), sessionId: str() })),
            variant('close', obj({ requestId: str(), op: konst('close'), ok: konst(true), sessionId: str(), answer: orNull(ref('sfuAnswer')), tracks: arr(ref('sfuTrackResult')) })),
            variant('iceRestart', obj({ requestId: str(), op: konst('iceRestart'), ok: konst(true), sessionId: str(), answer: ref('sfuAnswer'), tracks: arr(ref('sfuTrackResult')) })),
            variant('resume', obj({ requestId: str(), op: konst('resume'), ok: konst(true), sessionId: str() })),
            variant('leave', obj({ requestId: str(), op: konst('leave'), ok: konst(true) })),
            variant('error', obj({
                requestId: str(),
                op: enm('session', 'push', 'pull', 'renegotiate', 'close', 'iceRestart', 'resume', 'leave'),
                ok: konst(false),
                sessionId: orNull(str()),
                error: ref('sfuError'),
            })),
        ),
        status: 'active', to: 'self',
        clientReads: reads([], []),
        emittedFrom: ['server/socket/sfuHandlers.js:handle'],
        notes: 'New (2026-11-26; private, unsequenced): the one answer to each c2s sfu* request, matched by requestId (op names the request). ok true carries the op\'s result; ok false the error: code (invalid, rate_limited, not_in_room, not_your_session, already_published, no_local_track, bad_token, busy, superseded, session_gone, timeout, cloudflare_unreachable, cloudflare_error, unavailable, server_error), retryable and retryAfterMs (when to try again), and for cloudflare_error the HTTP status and Cloudflare\'s errorCode. session_gone (Cloudflare 410: the session is dead, about 35 s after its peer lost connectivity): never retry on it, make a new session (sfuSession). superseded: the session was replaced or ended while the request waited. busy: the session\'s queue is full, or the request did not start within 3 s behind earlier calls (it was never sent to Cloudflare): retry after retryAfterMs, so every reply comes within about 11 s (3 s plus one 8 s Cloudflare call). A pull answer is ok true even when tracks failed: read every tracks[i].errorCode (Cloudflare\'s empty_track_error / not_found_track_error: retry that track every 1 s up to 10 times; the server\'s not_in_room / own_track / blocked / duplicate (this session pulls that track already, or a pull of it is in flight) / too_many_pulls / no_result: do not retry until the roster changes), and answer its offer whenever there is one. sessionToken (op session) proves the session is this member\'s in this room (the tournament\'s lobby room or one table\'s) across a server restart (sfuResume); in another room it answers bad_token; never log it.',
    },
    sfuRoster: {
        payload: obj({
            tournamentId: str(),
            gameId: str({ description: 'the room of this table of the tournament; absent = the tournament lobby\'s room. Only to a socket with the cap sfuTables' }),
            bootId: str({ description: 'the server process; a new one means it restarted: re-register with sfuResume and hold every pull for 10 s' }),
            rev: int({ minimum: 0 }),
            status: enm('admitted', 'waiting', 'out'),
            cap: int({ minimum: 2, description: 'the SFU room\'s safety ceiling (VOICE_SFU_ROOM_MAX)' }),
            graceMs: int({ minimum: 0, description: 'how long a dropped member stays listed as reconnecting' }),
            self: orNull(obj({ sessionId: orNull(str()), trackName: orNull(str()), state: enm('live', 'reconnecting') })),
            members: arr(ref('sfuMemberEntry')),
        }, { optional: ['gameId'] }),
        status: 'active', to: 'socket',
        clientReads: reads([], []),
        emittedFrom: ['server/voice/sfu/sfuRoom.js:sendRoster'],
        notes: 'New (2026-11-26; private, unsequenced): a tournament\'s SFU room as one member sees it, to a socket with the cap sfuVoice: when it enters (tournamentCreated / tournamentJoined), comes back on a new socket, draws its lobby screen again, is let in from the line, or leaves. status admitted: self is my record as the server knows it (sessionId null after a server restart until I resume; state reconnecting: resume my session with sfuResume or make a new one), members every other member (a blocked pair is never listed); waiting: the room is at its ceiling (cap), I am in line with no voice ("Voice is full (N people)"); out: I am not in an SFU room now: end my session. An SFU room never sends voicePeerList / voicePeerJoined / voicePeerLeft or tournamentVoiceStatus. gameId (additive 2026-12-25, tournament table voice; only to a socket with the caps sfuVoice and sfuTables, $defs.clientCapSfuTables): the SFU room of that table, for its players and the tournament members watching it, sent after rejoinSuccess / restorePlayerState / spectatorJoined and at seating; a room is the pair (tournamentId, gameId), each with its own members, rev, session and sessionToken (a token of one is bad_token in another). A table room outlives its game for the score screen. A table room that gives way to the peer-to-peer mesh (a player there needs it) sends out first, then the mesh lists. Without gameId it is the tournament lobby\'s room, byte for byte as before.',
    },
    sfuMember: {
        payload: obj({
            tournamentId: str(),
            gameId: str({ description: 'the table\'s room, as sfuRoster\'s; absent = the tournament lobby\'s room' }),
            bootId: str(),
            rev: int({ minimum: 1 }),
            event: enm('joined', 'session', 'published', 'unpublished', 'reconnecting', 'resumed', 'left'),
            member: ref('sfuMemberEntry'),
        }, { optional: ['gameId'] }),
        status: 'active', to: 'socket',
        clientReads: reads([], []),
        emittedFrom: ['server/voice/sfu/sfuRoom.js:announce', 'server/voice/sfu/sfuRoom.js:tellOne'],
        notes: 'New (2026-11-26; private, unsequenced): one member\'s new record to every other admitted member of the SFU room (a blocked pair never hears of each other; a block mid-call sends each a left for the other and the server force-closes any pull still open between them 5 s later). member is the whole record, so applying it is an upsert (left: remove), and a record for a member I do not know is a join. What to do: a new (sessionId, trackName) pair: pull it (after closing a pull of the same member\'s older track); trackName null or a new sessionId: close my pull of the old one; reconnecting: keep its pull (it may come back on the same session within graceMs); left: close its pull. rev grows per room; within one socket the events arrive in order after its sfuRoster. gameId (additive 2026-12-25; only to a socket with the cap sfuTables): the change is in that table\'s room; ignore one whose (tournamentId, gameId) is not the room I hold.',
    },

    // ==================== Game notifications (2026-12-17) ====================
    // server/socket/pushHandlers.js: the answer to setPushDevice
    pushDevice: {
        payload: obj({
            on: bool({ description: 'whether this device is registered for this account now (false whenever refused)' }),
            refused: str({ description: 'a short reason the request was not applied: "Sign in first", "Invalid device", "Try again later"; clients need not show it' }),
            caps: arr(enm('testPush'), { maxItems: 16, description: 'the server\'s game-notification features (additive 2026-12-18): testPush = it answers c2s testPush' }),
        }, { optional: ['refused', 'caps'] }),
        status: 'active', to: 'self',
        clientReads: reads([], []),
        emittedFrom: ['server/socket/pushHandlers.js:setPushDevice'],
        notes: 'New (2026-12-17, game notifications; private, unsequenced): the answer to every setPushDevice, to the sending socket only. {on: true}: the device is stored for this account; {on: false}: it is not (removed, or it was never this account\'s); {on: false, refused}: nothing was changed (not signed in, an invalid payload, the database unavailable). The notification itself goes through APNs / FCM, never the socket: "<host> is starting a game!" with kind "newGame" and lobbyId (both payloads: contract/README.md "Game notifications"). Excluded from the web (no web notifications); the Apple apps read it from their game-notifications PR (listed for Swift now). caps (additive 2026-12-18, on every answer): the server\'s game-notification features; testPush says the server answers c2s testPush, so the apps show "Send a test notification" only then (builds before it ignore the key).',
    },
    testPushResult: {
        payload: obj({
            // tried: devices says what each service answered; noDevice: no
            // device of this account (or none with that token); off:
            // NEW_GAME_PUSH is false; notConfigured: no APNs and no FCM
            // credentials; refused: see refused
            result: enm('tried', 'noDevice', 'off', 'notConfigured', 'refused'),
            devices: arr(obj({
                platform: enm('ios', 'macos', 'android'),
                environment: enm('sandbox', 'production'),
                outcome: enm('sent', 'rejected', 'failed', 'noSender'),
                reason: str({ maxLength: 64, pattern: '^[A-Za-z0-9 _.:-]*$' }),
                removed: konst(true),
            }, { optional: ['environment', 'reason', 'removed'] }), { minItems: 1, maxItems: 10 }),
            refused: str({ description: '"Sign in first", "Invalid device", "Try again in a minute", "Try again later"' }),
            id: int({ minimum: 0, maximum: 2147483647, description: 'the id of the testPush this answers, when that press carried a valid one' }),
        }, { optional: ['devices', 'refused', 'id'] }),
        status: 'active', to: 'self',
        clientReads: reads([], []),
        emittedFrom: ['server/socket/pushHandlers.js:testPush'],
        notes: 'New (2026-12-18, the Settings button "Send a test notification"; private, unsequenced): the answer to every testPush, to the sending socket only (server/push/testPush.js). result tried carries devices, one entry per device tried (never a token): outcome sent (APNs / FCM took it), rejected (the service said no about the device: APNs 400 / 410, FCM UNREGISTERED / SENDER_ID_MISMATCH or a 400 / 404 naming the token; reason is its code: BadDeviceToken, Unregistered, DeviceTokenNotForTopic, UNREGISTERED, or HTTP <status>; removed: true when that token was dead and its row deleted, as for a new-game notification), failed (the service did not take it now, nothing about the device: reason timeout, a connection error, or an answer about the server or the service such as InvalidProviderToken, ExpiredProviderToken, THIRD_PARTY_AUTH_ERROR, TooManyRequests, a 5xx; the server logs a warn line for those) or noSender (no credentials for that platform). id: the id of the press, when the testPush carried a valid one. A press that fails inside the server is answered refused "Try again later". environment: the Apple row\'s APNs environment. Nothing secret is ever in it. Read by the iOS / iPadOS and Mac apps (GamePushSettings.testAnswered); not the web.',
    },

    // ==================== Connection ====================
    serverShutdown: {
        payload: obj({ message: str() }),
        status: 'active', to: 'all',
        clientReads: reads([W.auth, W.main('onServerShutdown')], ['iOSClient/BABOnline/Networking/SocketService.swift:handleServerShutdown']),
        emittedFrom: ['server/utils/shutdown.js:gracefulShutdown'],
        notes: 'Every deploy (SIGTERM -> gracefulShutdown): sent to every socket, which is closed about 1 s later (a transport close, so the clients reconnect by themselves). Kept (owner 2026-11-11, V1_REMOVALS #17): web shows a restart banner and, after reconnect, what ended (the game, the watched game, the lobby or the tournament the player was in; nothing for the main room); the message text is not read. iOS 1.1.0 ignores it (no handler); iOS 1.2 shows a "Restarting for an update" toast and, after the restore, one alert for what ended (RestartNotice.swift; the message text is not read).',
    },
    serverError: {
        payload: obj({ code: ref('serverErrorCode'), message: str(), handler: orNull(str()) }),
        status: 'active', to: 'self',
        clientReads: reads([W.main('onServerFailure'), 'client/src/admin/adminApi.js:createAdminApi#reads:code,handler'], ['iOSClient/BABOnline/Networking/SocketService.swift:handleServerError']),
        emittedFrom: ['server/socket/serverError.js:emitError', 'server/socket/chatHandlers.js:sendError', 'server/socket/upgradeGate.js:sendToast'],
        notes: "Every app-level server error (V1_REMOVALS #1): the wrappers' rate limit / Joi validation / unexpected exception, a handler's refusal, a chat command error. Phase A (2026-11-11) added it as the twin of the v1 `error`; phase B (2026-11-12, once iOS 1.1.0 was gated) dropped `error`, so this is the only copy. code: rateLimit / validation / server, or rejected (a handler's {message} refusal); handler: the c2s event it answers (the registered socket.on name: errorHandler options.event, else the schema; or the handler that refused; the chat events: mainRoomChat / lobbyChat / tournamentChat, in-game chat chatMessage), null when unknown. Read by web (main.js onServerFailure: a toast, and a table resync for playCard / playerBid / requestSnapshot; adminApi.js fails a dropped admin request fast as rate_limited on {code:'rateLimit', handler:'adminRequest'}) and iOS 1.2.0 (SocketService handleServerError: toast + routeTableError); its own name because Socket.IO-Client-Swift reserves 'error' for transport errors (clientEvent .error, which 1.2.0 still listens to for those). The upgrade gate (MIN_IOS_BUILD 58) also sends it to a gated iOS socket of builds 3 to 40 as the update toast over any screen: {code: 'rejected', message: the update text, handler: null} (null: no screen claims it, no table resync), with the main push, once a minute and as the reply to the taps a stale screen allows (upgradeGate.js sendToast); gated builds 1 and 2 never get it, nor does a gated build 41 or later or a gated Android app (updateRequired instead).",
    },
};

function tournamentStateProps() {
    // tournamentClientState's properties (spectator variant extends them)
    const { defs } = require('./defs');
    return defs.tournamentClientState.properties;
}

// ---------- seq (contract/README.md R1-R5) ----------
// Every room broadcast (GameState.broadcast / terminate) carries a required
// top-level `seq`, and so does gameStart (one value per deal). Where an
// event also has a private form, only the room variant has it. Derived from
// observation: these are exactly the events emitted to game:<id> rooms.
const SEQ_EVENTS = {
    startDraw: null, playerDrew: null, positionUpdate: null, teamsAnnounced: null, createUI: null,
    bidReceived: null, doneBidding: null, destroyHands: null, rainbow: null, cardPlayed: null,
    trickComplete: null, handComplete: null, gameEnd: null, abortGame: null, gameLogEntry: ['room'],
    playerReconnected: null, playerResigned: null, playerLazyMode: null, playerActiveMode: null,
    chatMessage: ['humanOrSpectator', 'bot'],
    gameStart: ['seat', 'spectator'],
    updateTurn: ['room'],
    playerDisconnected: ['room'],
    resignationAvailable: ['room'],
    spectatorJoined: ['notice'],
    voicePeerLeft: ['room'],
};

const withSeq = (s) => ({
    ...s,
    properties: { ...s.properties, seq: ref('seq') },
    required: [...(s.required || []), 'seq'],
});

for (const [event, variants] of Object.entries(SEQ_EVENTS)) {
    const entry = s2c[event];
    if (variants === null) {
        entry.payload = withSeq(entry.payload);
    } else {
        entry.payload = { ...entry.payload, anyOf: entry.payload.anyOf.map((v) => (variants.includes(v.variant) ? withSeq(v) : v)) };
    }
    entry.seq = true;
    entry.added = [...(entry.added || []), 'seq'];
}

module.exports = { s2c, SEQ_EVENTS };
