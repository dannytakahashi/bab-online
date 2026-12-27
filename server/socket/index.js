/**
 * Socket.IO setup and event routing
 * All handlers are wrapped with validation and error handling
 */

const authHandlers = require('./authHandlers');
const queueHandlers = require('./queueHandlers');
const lobbyHandlers = require('./lobbyHandlers');
const mainRoomHandlers = require('./mainRoomHandlers');
const gameHandlers = require('./gameHandlers');
const chatHandlers = require('./chatHandlers');
const reconnectHandlers = require('./reconnectHandlers');
const profileHandlers = require('./profileHandlers');
const historyHandlers = require('./historyHandlers');
const gameNotes = require('./gameNotes');
const tournamentHandlers = require('./tournamentHandlers');
const voiceHandlers = require('./voiceHandlers');
const sfuHandlers = require('./sfuHandlers');
const playAgain = require('./playAgain');
const safetyHandlers = require('./safetyHandlers');
const pushHandlers = require('./pushHandlers');
const snapshotHandlers = require('./snapshotHandlers');
const shoulderView = require('./shoulderView');
const adminHandlers = require('./adminHandlers');
const clientErrorHandlers = require('./clientErrorHandlers');
const clientInfo = require('./clientInfo');
const sessionIdentity = require('./sessionIdentity');
const upgradeGate = require('./upgradeGate');
const { asyncHandler, syncHandler, safeHandler, rateLimiter } = require('./errorHandler');
const { socketLogger } = require('../utils/logger');
const { getClientIp } = require('../utils/clientIp');
const { noteConnection } = require('../utils/connectionStats');
const widgetPush = require('../push/widgetPush');

function setupSocketHandlers(io) {
    // Rotate partners: the host's app must show the switch (lobbyRotation.settleHost)
    require('./lobbyRotation').attach(io);
    io.on('connection', (socket) => {
        socketLogger.debug('Player connected', { socketId: socket.id });
        // Deploy measurement (docs/claude/server-infra.md, Deploys): when
        // this instance first got a client, and the arrivals the SIGTERM
        // line reports
        if (noteConnection()) {
            socketLogger.info('First socket connection', { at: new Date().toISOString() });
            // The widgets still show the last process's lobbies
            widgetPush.firstClient();
        }

        // Client IP for the failed-sign-in throttle, from the handshake
        // (Railway edge: X-Real-IP behind a proxy peer; see utils/clientIp)
        if (socket.data) socket.data.clientIp = getClientIp(socket);

        // An old iOS or Android app (its build, read from the handshake
        // User-Agent, is below the gate) gets only the update message and no
        // handler at all: nothing below is registered for it (upgradeGate.js;
        // kill switch UPGRADE_GATE=off). Also records socket.data.appBuild
        // (iOS) / androidBuild
        if (upgradeGate.gate(socket)) return;

        // A connection a newer one of the same session replaced (another
        // tab): its events are refused with sessionSuperseded until it
        // takes the session back (sessionIdentity.supersededGate)
        socket.use?.(sessionIdentity.supersededGate(socket)); // (stub sockets in tests have no use)

        // Client capabilities (avatarUrl): socket.data.client, no reply.
        // Rate limited inside the handler (silently dropped over the limit)
        socket.on('clientHello', (data) =>
            syncHandler('clientHello', clientInfo.handle, { rateLimit: false, event: 'clientHello' })(socket, io, data)
        );

        // Client error reports: no reply, ever. Joi, the per-socket / per-IP /
        // server-wide limits and the CLIENT_ERRORS=off switch are checked in
        // the handler, which drops a refused report silently
        socket.on('clientError', (data) =>
            safeHandler(clientErrorHandlers.clientError)(socket, io, data)
        );

        // Auth events - with validation
        socket.on('signIn', (data) =>
            asyncHandler('signIn', authHandlers.signIn)(socket, io, data)
        );
        socket.on('signUp', (data) =>
            asyncHandler('signUp', authHandlers.signUp)(socket, io, data)
        );
        socket.on('restoreSession', (data) =>
            asyncHandler('restoreSession', authHandlers.restoreSession)(socket, io, data)
        );
        socket.on('deleteAccount', (data) =>
            asyncHandler('deleteAccount', authHandlers.deleteAccount)(socket, io, data)
        );
        socket.on('changePassword', (data) =>
            asyncHandler('changePassword', authHandlers.changePassword)(socket, io, data)
        );

        // Main room events
        socket.on('joinMainRoom', () =>
            safeHandler(mainRoomHandlers.joinMainRoom, { limit: 'joinMainRoom' })(socket, io, {})
        );
        socket.on('mainRoomChat', (data) =>
            syncHandler('chatMessage', mainRoomHandlers.mainRoomChat, { event: 'mainRoomChat' })(socket, io, data)
        );
        socket.on('createLobby', (data) =>
            asyncHandler('createLobby', mainRoomHandlers.createLobby)(socket, io, data || {})
        );
        socket.on('joinLobby', (data) =>
            syncHandler('joinLobby', mainRoomHandlers.joinLobby)(socket, io, data)
        );
        socket.on('joinAsSpectator', (data) =>
            asyncHandler('joinAsSpectator', mainRoomHandlers.joinAsSpectator)(socket, io, data)
        );

        // Lobby events
        socket.on('playerReady', () =>
            safeHandler(lobbyHandlers.playerReady, { limit: 'playerReady' })(socket, io, {})
        );
        socket.on('playerUnready', () =>
            safeHandler(lobbyHandlers.playerUnready, { limit: 'playerUnready' })(socket, io, {})
        );
        socket.on('lobbyChat', (data) =>
            syncHandler('chatMessage', lobbyHandlers.lobbyChat, { event: 'lobbyChat' })(socket, io, data)
        );
        socket.on('leaveLobby', () =>
            safeHandler(lobbyHandlers.leaveLobby, { limit: 'leaveLobby' })(socket, io, {})
        );
        socket.on('addBot', () =>
            safeHandler(lobbyHandlers.addBot, { limit: 'addBot' })(socket, io, {})
        );
        socket.on('removeBot', (data) =>
            syncHandler('removeBot', lobbyHandlers.removeBot)(socket, io, data)
        );

        // Game events - with validation
        socket.on('draw', (data) =>
            asyncHandler('draw', gameHandlers.draw)(socket, io, data)
        );
        socket.on('playerBid', (data) =>
            asyncHandler('playerBid', gameHandlers.playerBid)(socket, io, data)
        );
        socket.on('playCard', (data) =>
            asyncHandler('playCard', gameHandlers.playCard)(socket, io, data)
        );
        socket.on('forceResign', (data) =>
            asyncHandler('forceResign', gameHandlers.forceResign)(socket, io, data)
        );

        // Chat events - with validation
        socket.on('chatMessage', (data) =>
            syncHandler('chatMessage', chatHandlers.chatMessage)(socket, io, data)
        );

        // Reconnection events
        socket.on('rejoinGame', (data) =>
            asyncHandler('rejoinGame', reconnectHandlers.rejoinGame)(socket, io, data)
        );

        // Over-the-shoulder view (cap shoulderView): watch one seat's hand
        // (reply: stateSnapshot reason watchHand, or watchHandRefused)
        socket.on('watchHand', (data) =>
            syncHandler('watchHand', shoulderView.watchHand)(socket, io, data)
        );

        // Snapshot v2: the table as this socket sees it (reply: stateSnapshot)
        socket.on('requestSnapshot', (data) =>
            syncHandler('requestSnapshot', snapshotHandlers.requestSnapshot)(socket, io, data)
        );

        // Profile events. getProfile / getLeaderboard / getRecords take an
        // optional {scope} (server/utils/statsScope.js); the handlers
        // normalize anything else to 'human'
        socket.on('getProfile', (data) =>
            safeHandler(profileHandlers.getProfile)(socket, io, data)
        );
        socket.on('updateProfilePic', (data) =>
            asyncHandler('updateProfilePic', profileHandlers.updateProfilePic)(socket, io, data)
        );
        socket.on('uploadProfilePic', (data) =>
            asyncHandler('uploadProfilePic', profileHandlers.uploadProfilePic)(socket, io, data)
        );
        socket.on('getLeaderboard', (data) =>
            safeHandler(profileHandlers.getLeaderboard)(socket, io, data)
        );
        socket.on('getRecords', (data) =>
            safeHandler(profileHandlers.getRecords)(socket, io, data)
        );
        socket.on('searchPlayers', (data) =>
            asyncHandler('searchPlayers', profileHandlers.searchPlayers)(socket, io, data)
        );
        // The Players page's online list pictures (2026-11-27): the search
        // rows of the named players, to this socket only
        socket.on('playerCards', (data) =>
            asyncHandler('playerCards', profileHandlers.playerCards)(socket, io, data)
        );
        // The hand history viewer (2026-11-28): the asker's own games and
        // one game's tricks, to this socket only
        socket.on('getGameHistory', (data) =>
            asyncHandler('getGameHistory', historyHandlers.getGameHistory)(socket, io, data)
        );
        socket.on('getGameDetail', (data) =>
            asyncHandler('getGameDetail', historyHandlers.getGameDetail)(socket, io, data)
        );
        // Game notes (2026-12-06): a player of a finished game adds a note
        socket.on('addGameNote', (data) =>
            asyncHandler('addGameNote', gameNotes.addGameNote)(socket, io, data)
        );
        socket.on('getPlayerProfile', (data) =>
            asyncHandler('getPlayerProfile', profileHandlers.getPlayerProfile)(socket, io, data)
        );

        // Tournament events - rate limited via their schema names
        socket.on('createTournament', () =>
            asyncHandler('createTournament', tournamentHandlers.createTournament)(socket, io, {})
        );
        socket.on('joinTournament', (data) =>
            asyncHandler('joinTournament', tournamentHandlers.joinTournament)(socket, io, data)
        );
        socket.on('leaveTournament', () =>
            asyncHandler('leaveTournament', tournamentHandlers.leaveTournament)(socket, io, {})
        );
        socket.on('tournamentReady', () =>
            asyncHandler('tournamentReady', tournamentHandlers.tournamentReady)(socket, io, {})
        );
        socket.on('tournamentUnready', () =>
            asyncHandler('tournamentUnready', tournamentHandlers.tournamentUnready)(socket, io, {})
        );
        socket.on('setTournamentRounds', (data) =>
            asyncHandler('setTournamentRounds', tournamentHandlers.setTournamentRounds)(socket, io, data)
        );
        socket.on('cutForABuckDraw', (data) =>
            asyncHandler('cutForABuckDraw', require('./cutForABuck').draw)(socket, io, data)
        );
        socket.on('beginTournament', () =>
            asyncHandler('beginTournament', tournamentHandlers.beginTournament)(socket, io, {})
        );
        socket.on('beginNextRound', () =>
            asyncHandler('beginNextRound', tournamentHandlers.beginNextRound)(socket, io, {})
        );
        socket.on('tournamentChat', (data) =>
            syncHandler('chatMessage', tournamentHandlers.tournamentChat, { event: 'tournamentChat' })(socket, io, data)
        );
        socket.on('spectateTournament', (data) =>
            asyncHandler('spectateTournament', tournamentHandlers.spectateTournament)(socket, io, data)
        );
        socket.on('spectateTournamentGame', (data) =>
            asyncHandler('spectateTournamentGame', tournamentHandlers.spectateTournamentGame)(socket, io, data)
        );
        socket.on('returnToTournament', () =>
            asyncHandler('returnToTournament', tournamentHandlers.returnToTournament)(socket, io, {})
        );
        socket.on('cancelTournament', () =>
            asyncHandler('cancelTournament', tournamentHandlers.cancelTournament)(socket, io, {})
        );

        // Safety / moderation events
        socket.on('reportUser', (data) =>
            asyncHandler('reportUser', safetyHandlers.reportUser)(socket, io, data)
        );
        socket.on('blockUser', (data) =>
            asyncHandler('blockUser', safetyHandlers.blockUser)(socket, io, data)
        );
        socket.on('unblockUser', (data) =>
            asyncHandler('unblockUser', safetyHandlers.unblockUser)(socket, io, data)
        );
        // Game notifications (2026-12-17): a device's push address; Joi in
        // the handler, answered pushDevice (a bad payload: refused)
        socket.on('setPushDevice', (data) =>
            safeHandler(pushHandlers.setPushDevice, { limit: 'setPushDevice' })(socket, io, data)
        );
        // "Send a test notification": Joi and the rate limit in the handler,
        // answered testPushResult (every press, a refusal too)
        socket.on('testPush', (data) =>
            safeHandler(pushHandlers.testPush)(socket, io, data)
        );

        // Admin panel (web only): authorized per request against the
        // database (adminHandlers.authorizeAdmin)
        socket.on('adminRequest', (data) =>
            asyncHandler('adminRequest', adminHandlers.adminRequest)(socket, io, data)
        );

        // Voice chat signaling relay (Joi, rate limit and peer checks run
        // inside voiceHandlers: a refused signal is dropped silently)
        socket.on('voiceOffer', (data) =>
            safeHandler(voiceHandlers.voiceOffer)(socket, io, data)
        );
        socket.on('voiceAnswer', (data) =>
            safeHandler(voiceHandlers.voiceAnswer)(socket, io, data)
        );
        socket.on('voiceIceCandidate', (data) =>
            safeHandler(voiceHandlers.voiceIceCandidate)(socket, io, data)
        );
        // ICE servers (Cloudflare TURN credentials, else STUN) for voice peers
        socket.on('getVoiceIceServers', (data) =>
            asyncHandler('getVoiceIceServers', voiceHandlers.getVoiceIceServers)(socket, io, data)
        );
        // Same room (server/voice/sameRoom.js): the switch, the cap, the limit
        // and Joi are checked inside voiceHandlers (a refused one is dropped)
        socket.on('getVoiceSameRoom', (data) =>
            safeHandler(voiceHandlers.getVoiceSameRoom)(socket, io, data)
        );
        socket.on('setVoiceSameRoom', (data) =>
            safeHandler(voiceHandlers.setVoiceSameRoom)(socket, io, data)
        );
        // Cloudflare SFU voice, a tournament's SFU room (VOICE_SFU=tournament):
        // the relayed API. Limit, Joi, membership and session checks run
        // inside sfuHandlers, and every refusal is an sfuReply (no serverError)
        socket.on('sfuSession', (data) =>
            safeHandler(sfuHandlers.sfuSession)(socket, io, data)
        );
        socket.on('sfuPush', (data) =>
            safeHandler(sfuHandlers.sfuPush)(socket, io, data)
        );
        socket.on('sfuPull', (data) =>
            safeHandler(sfuHandlers.sfuPull)(socket, io, data)
        );
        socket.on('sfuRenegotiate', (data) =>
            safeHandler(sfuHandlers.sfuRenegotiate)(socket, io, data)
        );
        socket.on('sfuClose', (data) =>
            safeHandler(sfuHandlers.sfuClose)(socket, io, data)
        );
        socket.on('sfuIceRestart', (data) =>
            safeHandler(sfuHandlers.sfuIceRestart)(socket, io, data)
        );
        socket.on('sfuResume', (data) =>
            safeHandler(sfuHandlers.sfuResume)(socket, io, data)
        );
        socket.on('sfuLeave', (data) =>
            safeHandler(sfuHandlers.sfuLeave)(socket, io, data)
        );
        // "Spectators can talk": the lobby host, or a casual game's controller
        socket.on('setSpectatorsCanTalk', (data) =>
            syncHandler('setSpectatorsCanTalk', voiceHandlers.setSpectatorsCanTalk)(socket, io, data)
        );
        // "Don't wait for <name>": a play-again lobby's host releases a held place
        socket.on('releaseLobbyHold', (data) =>
            asyncHandler('releaseLobbyHold', require('./playAgain').releaseLobbyHold)(socket, io, data)
        );
        // "Rotate partners": the lobby host's option (lobbyRotation.js)
        socket.on('setRotatePartners', (data) =>
            syncHandler('setRotatePartners', require('./lobbyRotation').setRotatePartners)(socket, io, data)
        );
        // Private lobbies (lobbyPrivacy.js): the host's switch and password,
        // and the main room's "Join private game"
        socket.on('setLobbyPrivate', (data) =>
            syncHandler('setLobbyPrivate', require('./lobbyPrivacy').setLobbyPrivate)(socket, io, data)
        );
        socket.on('joinPrivateLobby', (data) =>
            syncHandler('joinPrivateLobby', require('./lobbyPrivacy').joinPrivateLobby)(socket, io, data)
        );
        // Renaming a lobby or a tournament still in its lobby (lobbyNaming.js)
        socket.on('renameLobby', (data) =>
            syncHandler('renameLobby', require('./lobbyNaming').renameLobby)(socket, io, data)
        );
        socket.on('renameTournament', (data) =>
            syncHandler('renameTournament', require('./lobbyNaming').renameTournament)(socket, io, data)
        );
        // The online list for a lobby's Players button (onlinePresence.js)
        socket.on('watchOnline', (data) =>
            syncHandler('watchOnline', require('./onlinePresence').watchOnline)(socket, io, data)
        );
        // Play again: the client left the last game's results for the lobby
        // lobbyReturn kept for it (Return to Lobby); no reply
        socket.on('lobbyReturnSeen', () =>
            safeHandler(playAgain.lobbyReturnSeen, { limit: 'lobbyReturnSeen' })(socket, io, {})
        );

        // Disconnect - cleanup rate limiter and handle game state
        socket.on('disconnect', () => {
            try {
                // Clear rate limit data for this socket
                rateLimiter.clearSocket(socket.id);

                // Handle game/lobby disconnect (async: a rejection must not
                // become an unhandledRejection)
                queueHandlers.handleDisconnect(socket, io).catch(error =>
                    socketLogger.error('Error in disconnect handler', {
                        socketId: socket.id,
                        error: error.message,
                        stack: error.stack
                    })
                );
            } catch (error) {
                socketLogger.error('Error in disconnect handler', {
                    socketId: socket.id,
                    error: error.message,
                    stack: error.stack
                });
            }
        });
    });
}

module.exports = { setupSocketHandlers };
