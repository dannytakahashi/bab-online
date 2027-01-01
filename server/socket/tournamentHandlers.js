/**
 * Tournament socket event handlers.
 * Manages tournament lifecycle: create, join, ready, rounds, chat, spectating.
 */

const gameManager = require('../game/GameManager');
const { socketLogger } = require('../utils/logger');
const { emitError } = require('./serverError');
const { beginDraw, abortGame, emitLobbiesUpdated } = require('./gameLifecycle');
const { delay } = require('../utils/timing');
const { safeTimeout } = require('../utils/safeTimer');
const pacing = require('../game/pacing');
const { sendSpectatorJoin } = require('./snapshotHandlers');
const { botController, BotPlayer, personalities } = require('../game/bot');
const liveness = require('./tournamentLiveness');
const { systemLine } = liveness;
const { recordTableScores } = require('../game/tournamentScoring');
const { planRoundTables } = require('../game/tournamentPartners');
const pointerResolve = require('./pointerResolve');
const tournamentVoice = require('../voice/tournamentVoice');
const tableVoice = require('../voice/tableVoice');
const clientInfo = require('./clientInfo');
const lateJoin = require('./tournamentLateJoin');
const { PERSONALITY_LIST, getDisplayName } = personalities;

// Cut for a buck (2026-11-25): its orchestration requires this module
const cutForABuck = () => require('./cutForABuck');

/** getClientState's options for the receiving socket (the cap cutForABuck). */
const stateOpts = (socket) => ({ cutCap: clientInfo.hasCap(socket, 'cutForABuck') });

/**
 * Create a new tournament from main room
 */
function createTournament(socket, io) {
    require('./playAgain').endLingering(io, socket.id, 'createTournament');
    const user = gameManager.getUserBySocketId(socket.id);
    if (!user) {
        emitError(socket, { message: 'User not found' }, 'createTournament');
        return;
    }

    const result = gameManager.createTournament(socket.id, `${user.username}'s Tournament`);
    if (!result.success) {
        emitError(socket, { message: result.error }, 'createTournament');
        return;
    }

    const tournament = result.tournament;
    releaseStaleTournamentSeat(io, result.evicted, user.username);
    releaseStaleLobbySeatFor(io, result.evictedLobby, socket.id, user.username);

    // Leave main room Socket.IO room
    socket.leave('mainRoom');

    // Join tournament room
    tournament.joinToRoom(io, socket.id);

    // Send tournament state to creator
    socket.emit('tournamentCreated', tournament.getClientState(stateOpts(socket)));
    // Its voice room (alone for now: nobody to list)
    tournamentVoice.enter(io, tournament, socket.id);

    // Notify main room
    emitLobbiesUpdated(io);

    socketLogger.info('Tournament created', {
        socketId: socket.id,
        username: user.username,
        tournamentId: tournament.tournamentId
    });
}

/**
 * A lobby-phase tournament membership the user held from an older socket
 * was given up (GameManager.giveUpStaleTournament: creating or joining
 * another one): the old socket leaves the room and is told tournamentLeft
 * (a half-open socket never receives it); the remaining members get
 * tournamentPlayerLeft, as for a leave. The caller sends lobbiesUpdated.
 */
function releaseStaleTournamentSeat(io, evicted, username) {
    if (!evicted) return;
    const { oldSocketId, tournament, leaveResult } = evicted;
    tournamentVoice.leaveSocket(io, oldSocketId);
    tournament.leaveRoom(io, oldSocketId);
    io.to(oldSocketId).emit('tournamentLeft', {});
    if (leaveResult?.success && !leaveResult.deleted) {
        tournament.broadcast(io, 'tournamentPlayerLeft', {
            username,
            players: tournament.getClientState().players,
            newCreator: leaveResult.newCreator ? leaveResult.newCreator.username : null
        });
        liveness.refreshHostIdle(io, tournament);
    }
    socketLogger.info('Stale tournament membership given up', {
        oldSocketId, tournamentId: tournament.tournamentId, deleted: Boolean(leaveResult?.deleted)
    });
}

/**
 * A lobby seat the user held from an older socket was given up on creating
 * or joining a tournament (GameManager.evictStaleLobbySeat), told as on a
 * lobby-to-lobby move (lobbyHandlers.releaseStaleLobbySeat). The caller
 * sends lobbiesUpdated.
 */
function releaseStaleLobbySeatFor(io, evictedLobby, newSocketId, username) {
    if (!evictedLobby) return;
    require('./lobbyHandlers').releaseStaleLobbySeat(io, { ...evictedLobby, newSocketId, username });
}

// joinTournament refusals that leave the socket where it is (activityOf)
const STAYS_PUT = new Set(['Already in a tournament', 'Already in a lobby', 'Already in game']);

/**
 * Join an existing tournament. {seat: true} (a button, never a reconnect)
 * also asks for a bot's seat in the round being played (tournamentLateJoin).
 */
async function joinTournament(socket, io, data, { resolved = false } = {}) {
    require('./playAgain').endLingering(io, socket.id, 'joinTournament');
    const { tournamentId } = data;
    if (!tournamentId) {
        emitError(socket, { message: 'Tournament ID required' }, 'joinTournament');
        return;
    }

    const mine = data.seat === true ? gameManager.getPlayerTournament(socket.id) : null;
    if (mine && mine.tournamentId === tournamentId && mine.phase === 'round_active') {
        return lateJoin.ask(io, mine, socket, mine.getPlayerBySocketId(socket.id)?.username);
    }

    const hostBefore = gameManager.getTournamentById(tournamentId)?.creatorUsername;
    const result = gameManager.joinTournament(socket.id, tournamentId);
    // LIVE_PERSIST=on (deploy survival PR 6): a tournament another instance
    // saved is adopted here, or the socket parks while one still holds it
    // (never "not found" then); gone: today's failure below
    if (!result.success && result.error === 'Tournament not found' && !resolved && pointerResolve.active() &&
        gameManager.getUserBySocketId(socket.id)) {
        return pointerResolve.resolveTournamentThen(socket, tournamentId, 'joinTournament', {
            onTournament: () => joinTournament(socket, io, data, { resolved: true }),
            onGone: () => joinTournament(socket, io, data, { resolved: true })
        });
    }
    // LIVE_PERSIST=on, this process handing its tournaments off (they are
    // gone from memory already): no "not found", no pointer clear; the
    // socket closes with io.close and the client restores on the successor
    if (!result.success && result.error === 'Tournament not found' && pointerResolve.holdsPointers()) {
        socketLogger.info('joinTournament during the handoff: no answer', { socketId: socket.id, tournamentId });
        return;
    }
    if (!result.success) {
        emitError(socket, { message: result.error }, 'joinTournament');
        // An active member of another tournament (or a lobby seat or game:
        // GameManager.activityOf) stays where they are — only genuinely
        // unattached players get dropped into the main room (the clients
        // auto-emit joinTournament after sign-in, so a failure must not
        // strand them on a blank screen).
        if (STAYS_PUT.has(result.error)) {
            return;
        }
        const failedUser = gameManager.getUserBySocketId(socket.id);
        if (failedUser && !gameManager.getTournamentById(tournamentId)) {
            if (pointerResolve.active()) {
                // LIVE_PERSIST=on: scoped (a pointer to another tournament
                // stays), and never while this process hands off
                if (!pointerResolve.holdsPointers()) await gameManager.clearActiveTournament(failedUser.username, tournamentId);
            } else {
                await gameManager.clearActiveTournament(failedUser.username);
            }
        }
        sendToMainRoom(socket);
        return;
    }

    const tournament = result.tournament;
    const user = gameManager.getUserBySocketId(socket.id);
    releaseStaleTournamentSeat(io, result.evicted, user.username);
    releaseStaleLobbySeatFor(io, result.evictedLobby, socket.id, user.username);

    // Leave main room
    socket.leave('mainRoom');

    // Join tournament room
    tournament.joinToRoom(io, socket.id);

    // Back in the lobby: out of every table's voice room first
    tableVoice.leaveOtherRooms(io, tournament, user.username);
    // Send full state to joining player (isSpectator: they may have watched
    // it until now, and Android keeps the flag it has when the key is absent)
    socket.emit('tournamentJoined', { ...tournament.getClientState(stateOpts(socket)), isSpectator: false });
    // Back in a Cut for a buck (a reattach): no longer away
    cutForABuck().noteBack(io, tournament, user.username);
    // The tournament's voice room (a reattach on a new socket replaces the
    // old entry; already in it: listed again)
    tournamentVoice.enter(io, tournament, socket.id);

    // Notify existing tournament players: the roster and the scoreboard,
    // which addPlayer just gave the joiner a row on (additive; without it a
    // lobby that was open showed the joiner only from round 1 on)
    const joinedState = tournament.getClientState();
    tournament.broadcast(io, 'tournamentPlayerJoined', {
        username: user.username,
        players: joinedState.players,
        scoreboard: joinedState.scoreboard
    });
    // The host who had dropped is the host again
    liveness.announceHostChange(io, tournament, hostBefore);
    // A joiner is not ready yet
    liveness.refreshHostIdle(io, tournament);

    // Notify main room
    emitLobbiesUpdated(io);

    socketLogger.info('Player joined tournament', {
        socketId: socket.id,
        username: user.username,
        tournamentId,
        ...(result.late ? { late: true, phase: tournament.phase, round: tournament.currentRound } : {})
    });
    if (result.late) return lateJoin.arrived(io, tournament, socket, user.username, data.seat === true);
    // Back by the Join button, not by a reconnect: it asks for a seat too
    if (data.seat === true && tournament.missesRound(user.username)) return lateJoin.ask(io, tournament, socket, user.username);
    lateJoin.hint(tournament, socket, user.username);
}

/**
 * Send a player back to the main room (used after leaving a tournament or
 * when a tournament they reference no longer exists).
 */
function sendToMainRoom(socket) {
    const lists = require('./clientInfo').listOpts(socket);
    const mainRoomResult = gameManager.joinMainRoom(socket.id, lists);
    socket.join('mainRoom');
    const onlineUsers = gameManager.getOnlineUsernames();
    socket.emit('mainRoomJoined', {
        messages: mainRoomResult.messages,
        lobbies: mainRoomResult.lobbies,
        onlineCount: onlineUsers.length,
        onlineUsers,
        inProgressGames: gameManager.getInProgressGames(mainRoomResult.username, { gyb: lists.gyb }),
        tournaments: gameManager.getAllTournaments()
    });
}

/**
 * Leave a tournament
 */
async function leaveTournament(socket, io) {
    const tournament = gameManager.getPlayerTournament(socket.id);
    const user = gameManager.getUserBySocketId(socket.id);
    // Out of the tournament's voice room first (its peers drop the calls)
    tournamentVoice.leaveSocket(io, socket.id);
    // ... and out of its tables', from whichever socket they are in one
    if (tournament && user) tableVoice.leaveOtherRooms(io, tournament, user.username);

    if (!tournament) {
        // Spectators aren't in playerTournaments — resolve via spectator maps
        for (const [, t] of gameManager.tournaments) {
            if (t.isSpectator(socket.id)) {
                t.removeSpectator(socket.id);
                t.leaveRoom(io, socket.id);
                socket.emit('tournamentLeft', {});
                sendToMainRoom(socket);
                socketLogger.info('Spectator left tournament', {
                    socketId: socket.id, tournamentId: t.tournamentId
                });
                return;
            }
        }

        // Nothing to leave (e.g. tournament already cleaned up) — still land
        // the player somewhere sane instead of erroring.
        socket.emit('tournamentLeft', {});
        sendToMainRoom(socket);
        return;
    }

    const tournamentId = tournament.tournamentId;

    // Leaving the tournament leaves its live table too, like /leave would
    // (no member of a tournament they left keeps a human seat in it). Before
    // seating (the web client shows the tournament lobby until startDraw) a
    // bot takes the seat at the draw. Once the seats exist (late in
    // DRAW_RESOLVING: entrants is null, or any later stage) the seat is left
    // as with /leave, without the leftGame (tournamentLeft follows)
    const tableId = gameManager.playerGames.get(socket.id);
    const table = tableId && gameManager.tournamentGames.get(tableId) === tournamentId
        ? gameManager.getGameById(tableId)
        : null;
    if (table && !table.isTerminal()) {
        const seated = table.entrants ? null : table.seatList().find(s => s.ownerSocketId === socket.id);
        if (table.isPreSeating() && table.entrant(socket.id)) {
            require('./chatHandlers').handleDrawPhaseLeave(socket, io, table, { notify: false });
        } else if (seated) {
            require('./seatLifecycle').leaveSeat(io, table, seated.position, socket, { notify: false });
        }
    }

    // Cut for a buck: the last member leaving completes the tournament
    // first (tournamentComplete, the record), so nothing is lost
    if (tournament.phase === 'cut' && tournament.players.size === 1 && tournament.players.has(socket.id)) {
        await cutForABuck().cancel(io, tournament, null, { line: false });
    }

    // Leave tournament room
    tournament.leaveRoom(io, socket.id);

    const result = gameManager.leaveTournament(socket.id);
    if (!result.success) {
        emitError(socket, { message: result.error }, 'leaveTournament');
        return;
    }

    // The last member left: no game of a deleted tournament keeps running
    for (const game of result.orphanedGames || []) {
        abortGame(io, game, 'All players left').catch(err =>
            socketLogger.error('abortGame failed', { gameId: game.gameId, error: err.message }));
    }

    // Explicit leave is permanent — clear the DB pointer so future sign-ins
    // don't try to rejoin this tournament.
    if (user) {
        await gameManager.clearActiveTournament(user.username);
    }

    // Notify leaving player
    socket.emit('tournamentLeft', {});

    // Auto-rejoin main room
    sendToMainRoom(socket);

    if (result.deleted) {
        // Tournament was deleted — notify main room
        emitLobbiesUpdated(io);
        socketLogger.info('Player left tournament (deleted)', {
            socketId: socket.id,
            username: user?.username,
            tournamentId
        });
        return;
    }

    // Notify remaining players
    tournament.broadcast(io, 'tournamentPlayerLeft', {
        username: user?.username,
        players: tournament.getClientState().players,
        newCreator: result.newCreator ? result.newCreator.username : null
    });
    liveness.refreshHostIdle(io, tournament);
    // Out of Cut for a buck too (then the winner or the reveal, as it falls)
    cutForABuck().memberLeft(io, tournament, user?.username);

    // Notify main room
    emitLobbiesUpdated(io);

    socketLogger.info('Player left tournament', {
        socketId: socket.id,
        username: user?.username,
        tournamentId
    });
}

/**
 * Toggle ready in tournament lobby
 */
function tournamentReady(socket, io) {
    const tournament = gameManager.getPlayerTournament(socket.id);
    if (!tournament) {
        emitError(socket, { message: 'Not in a tournament' }, 'tournamentReady');
        return;
    }

    tournament.setReady(socket.id);

    tournament.broadcast(io, 'tournamentReadyUpdate', liveness.readyUpdatePayload(tournament));
    liveness.noteActivity(io, tournament, socket.id);
}

function tournamentUnready(socket, io) {
    const tournament = gameManager.getPlayerTournament(socket.id);
    if (!tournament) {
        emitError(socket, { message: 'Not in a tournament' }, 'tournamentUnready');
        return;
    }

    tournament.unsetReady(socket.id);

    tournament.broadcast(io, 'tournamentReadyUpdate', liveness.readyUpdatePayload(tournament));
    liveness.noteActivity(io, tournament, socket.id);
}

/**
 * The host picks the number of rounds, 1 to 5, in the lobby (2026-11-25).
 * Ready flags are kept. Everyone in the room gets tournamentSettingsUpdated
 * and an unstored system line; the main room's list shows the new count.
 * The same count again changes nothing and sends nothing.
 */
function setTournamentRounds(socket, io, data) {
    const tournament = gameManager.getPlayerTournament(socket.id);
    if (!tournament) {
        emitError(socket, { message: 'Not in a tournament' }, 'setTournamentRounds');
        return;
    }
    if (tournament.createdBy !== socket.id) {
        emitError(socket, { message: 'Only the host can change the number of rounds' }, 'setTournamentRounds');
        return;
    }
    if (tournament.phase !== 'lobby') {
        emitError(socket, { message: 'Rounds can only change before the tournament begins' }, 'setTournamentRounds');
        return;
    }
    const totalRounds = data?.totalRounds;
    if (totalRounds === tournament.totalRounds) {
        liveness.noteActivity(io, tournament, socket.id);
        return;
    }
    if (!tournament.setTotalRounds(totalRounds)) {
        emitError(socket, { message: 'Rounds must be from 1 to 5' }, 'setTournamentRounds');
        return;
    }
    const by = tournament.players.get(socket.id)?.username ?? null;
    tournament.broadcast(io, 'tournamentSettingsUpdated', { totalRounds, by });
    tournament.broadcast(io, 'tournamentMessage', systemLine(`${by} set the tournament to ${totalRounds} round${totalRounds === 1 ? '' : 's'}.`));
    emitLobbiesUpdated(io);
    liveness.noteActivity(io, tournament, socket.id);
}

/**
 * Begin tournament (round 1) — creator only
 */
async function beginTournament(socket, io, { withoutWaiting = false } = {}) {
    const tournament = gameManager.getPlayerTournament(socket.id);
    if (!tournament) {
        emitError(socket, { message: 'Not in a tournament' }, 'beginTournament');
        return;
    }

    if (tournament.createdBy !== socket.id) {
        emitError(socket, { message: 'Only the creator can start the tournament' }, 'beginTournament');
        return;
    }

    if (tournament.phase !== 'lobby') {
        emitError(socket, { message: 'Tournament already started' }, 'beginTournament');
        return;
    }

    // /start: the host plays, whoever is not ready sits round 1 out
    // (decided now, before any await)
    const sitOut = new Set(withoutWaiting ? tournament.notReadyUsernames() : []);
    sitOut.delete(tournament.players.get(socket.id)?.username);

    if (!withoutWaiting && !tournament.allPlayersReady()) {
        emitError(socket, { message: 'Not all players are ready' }, 'beginTournament');
        return;
    }

    // A restored lobby (deploy survival PR 6): members not back since the
    // restore leave now (tournamentPlayerLeft each, pointer cleared scoped)
    if (tournament.restored) require('../game/persist/restoreTournament').dropLobbyGhosts(io, tournament);

    // Flip the phase (and the start generation) synchronously before any
    // awaits so a double-click or retry can't pass the phase guard and start
    // round 1 twice, and so a cancel during the writes is noticed.
    const epoch = tournament.beginStart();
    const tournamentId = tournament.tournamentId;
    const usernames = Array.from(tournament.players.values(), p => p.username).filter(Boolean);

    try {
        // Set active tournament in DB for all players (one parallel batch)
        await Promise.all(usernames.map(u => gameManager.setActiveTournament(u, tournamentId)));

        // A leave or cancel may have cleared before one of these writes
        // landed: re-clear (scoped to this tournament) whoever is no longer in
        const members = new Set(tournament.isLive(epoch)
            ? Array.from(tournament.players.values(), p => p.username)
            : []);
        const gone = usernames.filter(u => !members.has(u));
        if (gone.length) await Promise.all(gone.map(u => gameManager.clearActiveTournament(u, tournamentId)));
        if (!tournament.isLive(epoch)) return;

        await startTournamentRound(io, tournament, 1, epoch, { sitOut });
    } catch (error) {
        if (tournament.phase === 'starting' && tournament.isLive(epoch)) {
            tournament.phase = 'lobby';
            tournament._changed?.();
            liveness.refreshHostIdle(io, tournament);
        }
        throw error;
    }
}

const START_COMMAND = '/start';
const isStartCommand = (message) => typeof message === 'string' && message.trim().toLowerCase() === START_COMMAND;

/**
 * The host's chat line /start, in the lobby phase: begin round 1 with the
 * host and whoever is ready. Nobody can be removed from a lobby, so one
 * member who joined and walked away would otherwise hold everybody up (the
 * ready deadline runs only between rounds). A member left out stays in the
 * tournament, like one who sits a later round out. A command, never chat,
 * so that it works in every client; refusals are private lines.
 */
async function startCommand(socket, io, tournament) {
    const tell = (line) => socket.emit('tournamentMessage', liveness.systemLine(line));
    if (tournament.createdBy !== socket.id) return tell('Only the host can use /start.');
    if (tournament.phase !== 'lobby') return tell('/start is for the first round. Use the Begin button for the next ones.');
    const host = tournament.players.get(socket.id)?.username;
    const waiting = tournament.notReadyUsernames().filter((name) => name !== host);
    const others = Array.from(tournament.players.values()).filter((p) => p.connected !== false && p.username !== host).length;
    if (others > 0 && waiting.length === others) return tell('Nobody else is ready yet.');
    if (waiting.length) {
        tournament.broadcast(io, 'tournamentMessage', liveness.systemLine(
            `${host} started without waiting for ${require('./cutForABuck').joinNames(waiting)}.`));
    }
    await beginTournament(socket, io, { withoutWaiting: true });
}

/**
 * Begin next round (rounds 2 to totalRounds) — creator only
 */
async function beginNextRound(socket, io) {
    const tournament = gameManager.getPlayerTournament(socket.id);
    if (!tournament) {
        emitError(socket, { message: 'Not in a tournament' }, 'beginNextRound');
        return;
    }

    if (tournament.createdBy !== socket.id) {
        emitError(socket, { message: 'Only the creator can start the next round' }, 'beginNextRound');
        return;
    }

    if (tournament.phase !== 'between_rounds') {
        emitError(socket, { message: 'Not between rounds' }, 'beginNextRound');
        return;
    }

    // Everyone ready, or past the ready deadline: the host and the ready
    // members play, the rest sit this round out (owner 2026-11-15)
    if (!tournament.canBegin()) {
        emitError(socket, { message: 'Not all players are ready' }, 'beginNextRound');
        return;
    }

    if (tournament.currentRound + 1 > tournament.totalRounds) {
        emitError(socket, { message: 'Tournament is complete' }, 'beginNextRound');
        return;
    }

    // Pressing Begin is the host's ready
    await startNextRound(io, tournament, { play: tournament.players.get(socket.id)?.username });
}

/**
 * Start the next round with the ready members (plus `play`, the host who
 * pressed Begin); the other connected members sit it out. Also the server's
 * own start past the deadline (tournamentLiveness), with no `play`.
 */
async function startNextRound(io, tournament, { play = null } = {}) {
    const nextRound = tournament.currentRound + 1;
    if (tournament.phase !== 'between_rounds' || nextRound > tournament.totalRounds) return false;

    // Who sits out, decided now (before any await)
    const sitOut = new Set(tournament.notReadyUsernames());
    if (play) sitOut.delete(play);

    // Same double-start protection as beginTournament
    const epoch = tournament.beginStart();

    try {
        return await startTournamentRound(io, tournament, nextRound, epoch, { sitOut });
    } catch (error) {
        if (tournament.phase === 'starting' && tournament.isLive(epoch)) {
            tournament.phase = 'between_rounds';
            tournament._changed?.();
            liveness.armReadyDeadline(io, tournament, { restart: false });
            liveness.refreshHostIdle(io, tournament);
        }
        throw error;
    }
}

// Round start timing (server/game/pacing.js): tournamentRoundStart is on
// screen ROUND_ANNOUNCE_MS before the tables exist, then every table shares
// one TABLE_COUNTDOWN_MS pre-draw countdown.

/** True while `tournament` is registered and generation `epoch` is current. */
function tournamentLive(tournament, epoch) {
    return tournament.isLive(epoch) &&
        gameManager.getTournamentById(tournament.tournamentId) === tournament;
}

/**
 * Start a tournament round: create every table, assign players, start every
 * draw together.
 *
 * Every table moves through each step at the same time:
 *   1. announce (tournamentRoundStart), wait ROUND_ANNOUNCE_MS
 *   2. create EVERY table synchronously (game, tournamentGames mapping, bots,
 *      round entry, game-room joins). The round's game set is final before
 *      any table can finish, and a cancel sees all of the tables or none
 *   3. one parallel batch of setActiveGame writes
 *   4. tournamentGameAssignment + allPlayersReady for every table
 *   5. one shared TABLE_COUNTDOWN_MS countdown (each table's game.pause)
 *   6. beginDraw for every table still alive
 * After every await the start re-checks the tournament generation: a cancel
 * or deletion stops it at once. The canceller has already aborted the tables
 * (any table still alive is aborted here); nothing more is created or sent.
 * @param {number} epoch - from tournament.beginStart()
 * @param {{sitOut?: Set<string>}} [opts] - usernames left out of this round
 * @returns {Promise<boolean>} true if the round started
 */
async function startTournamentRound(io, tournament, roundNumber, epoch = tournament.epoch, { sitOut = new Set() } = {}) {
    const live = () => tournamentLive(tournament, epoch);
    if (!live()) return false;

    // Shuffle player usernames (connected players only — disconnected members
    // keep their scores but sit out rounds until they reattach; so do the
    // members not ready when a round was begun past the ready deadline)
    const usernames = [];
    for (const [, player] of tournament.players) {
        if (player.connected !== false && !sitOut.has(player.username)) {
            usernames.push(player.username);
        }
    }
    // Tables and teams: distributePlayersIntoGames's shapes, partners
    // rotated over the rounds (game/tournamentPartners.js)
    const assignments = planRoundTables(usernames, tournament.partnerHistory());
    tournament.startRound(roundNumber);

    // Broadcast round start; pairings (additive 2026-11-25): the rounds so
    // far plus this round's plan, shown openly before the draw (a member
    // who goes during the announce is corrected by the next event)
    const planned = { roundNumber, tables: assignments.map(a => ({ gameId: null, teams: a.teams })) };
    tournament.broadcast(io, 'tournamentRoundStart', {
        roundNumber,
        totalRounds: tournament.totalRounds,
        assignments: assignments.map(a => ({ humanCount: a.humans.length, botCount: a.botCount })),
        ...tournament.pairingsField({ planned })
    });

    await delay(pacing().ROUND_ANNOUNCE_MS);
    if (!live()) return false;

    // Create every table, no await in between
    const tables = [];
    for (const assignment of assignments) {
        const table = createRoundTable(io, tournament, assignment, roundNumber);
        if (table) tables.push(table);
    }

    // If every table was skipped (everyone left during the announce delay),
    // roll the round back so the tournament isn't stuck in round_active
    // waiting on games that don't exist.
    if (tables.length === 0) {
        rollbackRound(io, tournament, roundNumber);
        return false;
    }
    // Seated members leave the tournament's voice room (private voicePeerLeft
    // both ways with everyone still in it) and the last round's score screen
    // rooms; their table's voice opens at seating (tableVoice.open)
    tournamentVoice.leave(io, tournament, tables.flatMap(({ humanSocketIds }) => humanSocketIds));
    for (const { presentHumans } of tables) {
        for (const username of presentHumans) tableVoice.leaveOtherRooms(io, tournament, username);
    }
    lateJoin.tablesSet(io, tournament);
    emitLobbiesUpdated(io);

    // The tournament is gone: abort whatever table is still alive (a cancel
    // already did; deletion stripped the mappings, so no tournament
    // follow-up runs) and stop
    const stop = () => {
        // Handed off (deploy survival PR 6): the tables are frozen and saved
        // for the successor, never aborted here
        if (tournament.frozen) return false;
        for (const { game } of tables) {
            if (game.isTerminal()) continue;
            abortGame(io, game, 'Tournament cancelled').catch(err =>
                socketLogger.error('abortGame failed', { gameId: game.gameId, error: err.message }));
        }
        socketLogger.info('Tournament round start stopped: tournament gone', {
            tournamentId: tournament.tournamentId, roundNumber
        });
        return false;
    };

    // Set active game in DB for every table's humans, one parallel batch
    await Promise.all(tables.flatMap(({ game, presentHumans }) =>
        presentHumans.map(u => gameManager.setActiveGame(u, game.gameId))));
    // A table aborted during the writes, or an entrant who left it during
    // them (leaveTournament / /leave), may have run its own clear before
    // the write landed: re-clear (scoped to that game). A disconnected
    // entrant keeps its pointer (it may still come back).
    const reclears = tables.flatMap(({ game, presentHumans, humanSocketIds }) =>
        presentHumans.filter((u, i) => game.isTerminal() ||
            game.entrant(humanSocketIds[i])?.presence === 'left')
            .map(u => gameManager.clearActiveGame(u, game.gameId)));
    if (reclears.length) await Promise.all(reclears);
    if (!live()) return stop();

    for (const { game, humanSocketIds: allSocketIds } of tables) {
        if (game.isTerminal()) continue;
        // Never assign a table to an entrant who already left it (or
        // dropped) during the writes: it already got tournamentLeft /
        // leftGame and the main room
        const humanSocketIds = allSocketIds.filter(id => game.entrant(id)?.presence === 'connected');
        for (const socketId of humanSocketIds) {
            io.to(socketId).emit('tournamentGameAssignment', {
                gameId: game.gameId,
                tournamentId: tournament.tournamentId,
                roundNumber
            });
        }
        // allPlayersReady to humans (iOS switches to the game screen)
        for (const socketId of humanSocketIds) {
            io.to(socketId).emit('allPlayersReady', {
                gameId: game.gameId
            });
        }
    }

    // One shared countdown (false: that table aborted meanwhile)
    const counted = await Promise.all(tables.map(({ game }) => game.hold('countdown', pacing(game).TABLE_COUNTDOWN_MS)));
    if (!live()) return stop();

    // Deck, startDraw, bot draws, and auto-draws for anyone who left or
    // disconnected during the countdown
    tables.forEach(({ game }, i) => {
        if (counted[i]) beginDraw(io, game);
    });

    socketLogger.info('Tournament round started', {
        tournamentId: tournament.tournamentId,
        roundNumber,
        gameCount: tables.length
    });
    return true;
}

/**
 * Create one table of a round (synchronous). A player who left or
 * disconnected during the announce delay is back-filled with a bot so the
 * game still has 4 participants; a table with no present human is skipped.
 * @returns {{ game: GameState, humanSocketIds: string[], presentHumans: string[] } | null}
 */
function createRoundTable(io, tournament, assignment, roundNumber) {
    const humanSocketIds = [];
    const presentHumans = [];
    for (const username of assignment.humans) {
        const playerInfo = tournament.getPlayerByUsername(username);
        if (playerInfo && playerInfo.connected !== false &&
            io.sockets.sockets.get(playerInfo.socketId) &&
            // Never steal a socket that is already mapped to another game
            !gameManager.playerGames.has(playerInfo.socketId)) {
            humanSocketIds.push(playerInfo.socketId);
            presentHumans.push(username);
        }
    }
    const botCount = assignment.botCount + (assignment.humans.length - presentHumans.length);

    if (humanSocketIds.length === 0) {
        // Nobody from this table is still here — skip it entirely
        socketLogger.warn('Skipping tournament game with no connected humans', {
            tournamentId: tournament.tournamentId, roundNumber
        });
        return null;
    }

    // A pure spectator (e.g. watching another tournament table) stops
    // spectating before it becomes an entrant
    for (const socketId of humanSocketIds) gameManager.leaveSpectating(io, socketId);

    // Create bot socket IDs
    const botSocketIds = [];
    const usedPersonalities = [];
    for (let i = 0; i < botCount; i++) {
        const available = PERSONALITY_LIST.filter(p => !usedPersonalities.includes(p));
        const personality = available[Math.floor(Math.random() * available.length)];
        usedPersonalities.push(personality);

        const realName = `🤖 ${getDisplayName(personality)}`;
        const bot = botController.createBot(realName, personality);
        botSocketIds.push({ socketId: bot.socketId, personality, bot });
    }

    const allSocketIds = [...humanSocketIds, ...botSocketIds.map(b => b.socketId)];

    // The planned teams by socket (a bot for a planned bot partner or a
    // member who went meanwhile); the draw seats them (GameState.drawTeams).
    // A table with one member left has nothing to plan: an ordinary draw
    const spare = botSocketIds.map(b => b.socketId);
    const socketOf = u => (u && presentHumans.includes(u) ? humanSocketIds[presentHumans.indexOf(u)] : spare.shift());
    const teams = assignment.teams?.map(team => team.map(socketOf));
    const playedTeams = assignment.teams?.map(team => team.map(u => (presentHumans.includes(u) ? u : null)));

    // Create game via GameManager
    const game = gameManager.createGame(allSocketIds);
    if (teams && presentHumans.length >= 2) game.drawTeams = teams;

    // Map game to tournament (on the game too: it outlives the map entry)
    gameManager.tournamentGames.set(game.gameId, tournament.tournamentId);
    game.tournamentId = tournament.tournamentId;

    // Register bots
    for (const botInfo of botSocketIds) {
        botInfo.bot.socketId = botInfo.socketId;
        botController.registerBot(game.gameId, botInfo.bot);
    }

    // Add game to tournament round
    tournament.addGameToRound(game.gameId, presentHumans, botCount, playedTeams);

    // Join the game room now, so an abort at any later point (a cancel
    // during the DB writes or the countdown) reaches every player here
    for (const socketId of humanSocketIds) {
        io.sockets.sockets.get(socketId)?.join(game.roomName);
    }

    return { game, humanSocketIds, presentHumans };
}

/** Undo startRound for a round that got no tables. */
function rollbackRound(io, tournament, roundNumber) {
    const startedRound = tournament.getCurrentRound();
    if (!startedRound || startedRound.roundNumber !== roundNumber || startedRound.games.size !== 0) return;
    tournament.rounds.pop();
    tournament.currentRound = roundNumber - 1;
    tournament.phase = roundNumber === 1 ? 'lobby' : 'between_rounds';
    tournament._changed?.();
    tournament.broadcast(io, 'tournamentMessage', {
        ...systemLine('Round could not start — no connected players.')
    });
    if (tournament.phase === 'between_rounds') {
        // Members who sat the round out are still here, and tournamentRoundStart
        // put their clients in the round: the same between-rounds screen as
        // when the round completed (both clients clear their own ready on
        // it, so the server does too), then the players and the deadline
        tournament.resetAllReady();
        tournament.broadcast(io, 'tournamentRoundComplete', {
            scoreboard: tournament.getScoreboard(),
            currentRound: tournament.currentRound,
            totalRounds: tournament.totalRounds,
            ...tournament.pairingsField()
        });
        tournament.broadcast(io, 'tournamentReadyUpdate', liveness.readyUpdatePayload(tournament));
    } else {
        // Whoever joined or watched during the announcement was told the
        // round is on: the waiting lobby again, with its buttons
        for (const sid of [...tournament.players.keys(), ...tournament.spectators.keys()]) {
            const socket = io.sockets.sockets.get(sid);
            if (!socket) continue;
            socket.emit('tournamentJoined', {
                ...tournament.getClientState(stateOpts(socket)),
                isSpectator: !tournament.players.has(sid)
            });
            tournamentVoice.enter(io, tournament, sid);
        }
    }
    // What is left of the ready deadline (startRound kept it), and the host clock
    liveness.armReadyDeadline(io, tournament, { restart: false });
    liveness.refreshHostIdle(io, tournament);
    socketLogger.warn('Tournament round rolled back, no games created', {
        tournamentId: tournament.tournamentId, roundNumber
    });
}

/**
 * Tournament chat
 */
function tournamentChat(socket, io, data) {
    const { message } = data;
    if (!message || message.trim().length === 0) return;

    const tournament = gameManager.getPlayerTournament(socket.id);
    // Also check if they're a spectator
    let isSpectator = false;
    let foundTournament = tournament;

    if (!foundTournament) {
        // Check spectators
        for (const [, t] of gameManager.tournaments) {
            if (t.isSpectator(socket.id)) {
                foundTournament = t;
                isSpectator = true;
                break;
            }
        }
    }

    if (!foundTournament) {
        emitError(socket, { message: 'Not in a tournament' }, 'tournamentChat');
        return;
    }

    const { filterProfanity } = require('../utils/profanityFilter');
    const user = gameManager.getUserBySocketId(socket.id);
    // /join is a command, never chat
    if (user && lateJoin.isCommand(message)) {
        lateJoin.command(io, foundTournament, socket, user.username).catch((err) =>
            socketLogger.error('/join failed', { tournamentId: foundTournament.tournamentId, error: err.message, stack: err.stack }));
        return;
    }
    // So is /start: the host begins round 1 without waiting for everyone
    if (user && isStartCommand(message)) {
        startCommand(socket, io, foundTournament).catch((err) =>
            socketLogger.error('/start failed', { tournamentId: foundTournament.tournamentId, error: err.message, stack: err.stack }));
        return;
    }
    const chatMessage = foundTournament.addMessage(
        user?.username || 'Unknown',
        filterProfanity(message.trim()),
        isSpectator
    );

    foundTournament.broadcast(io, 'tournamentMessage', {
        username: chatMessage.username,
        message: chatMessage.message,
        isSpectator: chatMessage.isSpectator,
        timestamp: chatMessage.timestamp
    });
    // A host who chats is not idle
    if (!isSpectator) liveness.noteActivity(io, foundTournament, socket.id);
}

/**
 * Spectate a tournament (join tournament room to see games list)
 */
function spectateTournament(socket, io, data, { resolved = false } = {}) {
    require('./playAgain').endLingering(io, socket.id, 'spectateTournament');
    const { tournamentId } = data;
    const tournament = gameManager.getTournamentById(tournamentId);
    if (!tournament) {
        // LIVE_PERSIST=on (PR 6): adopted here, or parked while another
        // instance holds it
        if (!resolved && tournamentId && pointerResolve.active() && gameManager.getUserBySocketId(socket.id)) {
            return pointerResolve.resolveTournamentThen(socket, tournamentId, 'spectateTournament', {
                onTournament: () => spectateTournament(socket, io, data, { resolved: true }),
                onGone: () => emitError(socket, { message: 'Tournament not found' }, 'spectateTournament')
            });
        }
        emitError(socket, { message: 'Tournament not found' }, 'spectateTournament');
        return;
    }

    const user = gameManager.getUserBySocketId(socket.id);
    if (!user) {
        emitError(socket, { message: 'User not found' }, 'spectateTournament');
        return;
    }

    // Leave main room
    socket.leave('mainRoom');
    gameManager.leaveMainRoom(socket.id);
    // A spectator is in no tournament voice room
    tournamentVoice.leaveSocket(io, socket.id);

    // Add as spectator
    tournament.addSpectator(socket.id, user.username, null);
    tournament.joinToRoom(io, socket.id);

    // Send tournament state
    socket.emit('tournamentJoined', {
        ...tournament.getClientState(stateOpts(socket)),
        isSpectator: true
    });

    tournament.broadcast(io, 'tournamentMessage', {
        ...systemLine(`${user.username} is now spectating`)
    });
    lateJoin.hint(tournament, socket, user.username);

    socketLogger.info('Player spectating tournament', {
        socketId: socket.id,
        username: user.username,
        tournamentId
    });
}

/**
 * Spectate a specific game within a tournament
 */
function spectateTournamentGame(socket, io, data, { resolved = false } = {}) {
    require('./playAgain').endLingering(io, socket.id, 'spectateTournamentGame');
    const { gameId } = data;

    // Any game id is accepted here; the ambient demo game is "not found"
    // outside its audience (AMBIENT_CHAT_USERS), as in joinAsSpectator
    const user = gameManager.getUserBySocketId(socket.id);
    const game = gameManager.getGameVisibleTo(gameId, user?.username);
    if (!game) {
        // LIVE_PERSIST=on: as joinAsSpectator (pointerResolve). A
        // tournament table is adopted with its tournament (PR 6: resolve
        // adopts the tournament first); another live instance's table
        // answers pending, and a doc nobody can adopt is gone
        if (!resolved && user && pointerResolve.active() && !gameManager.getGameById(gameId)) {
            return pointerResolve.resolveThen(socket, gameId, 'spectateTournamentGame', {
                onGame: () => spectateTournamentGame(socket, io, data, { resolved: true }),
                onGone: () => emitError(socket, { message: 'Game not found' }, 'spectateTournamentGame')
            });
        }
        emitError(socket, { message: 'Game not found' }, 'spectateTournamentGame');
        return;
    }

    if (!user) {
        emitError(socket, { message: 'User not found' }, 'spectateTournamentGame');
        return;
    }

    // A pure spectator of this one game (leaves any other game it watched)
    if (!gameManager.addSpectator(io, game, socket.id, user.username, null)) {
        socketLogger.warn('Spectate refused: socket is in a game', { socketId: socket.id, gameId });
        emitError(socket, { message: 'Leave your current game before spectating another' }, 'spectateTournamentGame');
        return;
    }

    // Watching a table is off the tournament lobby screen: out of its voice
    // room (a returnToTournament enters it again)
    tournamentVoice.leaveSocket(io, socket.id, { exceptGame: gameId });

    // The room notice (not to the joiner), then the joiner's full state
    sendSpectatorJoin(game, socket, user.username);
    // The table's voice, for a member of its tournament (tableVoice.admitWatcher)
    tableVoice.admitWatcher(io, game, socket.id);
}

/**
 * Cancel a tournament (creator only), in any phase. While a round's tables
 * are starting or playing, the round's games end: every live table goes
 * through the single abort path (gameLifecycle.abortGame).
 *
 * The whole in-memory teardown is synchronous, before the first await:
 *   1. deleteTournament: retires the tournament (its epoch goes stale, so an
 *      in-flight round start stops at its next check), drops the
 *      tournamentGames / playerTournaments entries (so no abort follow-up or
 *      late gameEnd can score or advance it) and the tournament itself (so a
 *      returnToTournament gets tournamentLeft + mainRoomJoined)
 *   2. abortGame to every live table (players at the table and its
 *      spectators get abortGame { reason: 'Tournament cancelled' })
 *   3. tournamentCancelled to the tournament room, then everyone leaves it
 *   4. lobbiesUpdated
 * Then the DB: activeTournamentId (scoped) and each abort's activeGameId.
 * Clients: abortGame first and tournamentCancelled next leaves both web and
 * iOS in the main room (iOS answers abortGame with returnToTournament, which
 * now finds no tournament).
 */
async function cancelTournament(socket, io) {
    const tournament = gameManager.getPlayerTournament(socket.id);
    if (!tournament) {
        emitError(socket, { message: 'Not in a tournament' }, 'cancelTournament');
        return;
    }

    if (tournament.createdBy !== socket.id) {
        emitError(socket, { message: 'Only the creator can cancel the tournament' }, 'cancelTournament');
        return;
    }

    // Cut for a buck (2026-11-25): Cancel (iOS 1.2.6 shows it there) ends
    // the cut early and completes the tournament; the rounds' results stand
    if (tournament.phase === 'cut') {
        await cutForABuck().cancel(io, tournament, tournament.players.get(socket.id)?.username ?? null);
        return;
    }

    const tournamentId = tournament.tournamentId;
    const phase = tournament.phase;
    const usernames = Array.from(tournament.players.values(), p => p.username).filter(Boolean);

    // 1. Unresolvable before anything can await
    const tables = gameManager.deleteTournament(tournamentId);
    cancelTournamentCleanup(tournamentId);
    // Its voice room closes (private voicePeerLeft both ways)
    tournamentVoice.closeRoom(io, tournament);

    // 2. End the round's games
    const aborts = tables.map(game => abortGame(io, game, 'Tournament cancelled'));

    // 3. Notify everyone in the tournament room, then empty it
    tournament.broadcast(io, 'tournamentCancelled', {});
    for (const [playerSocketId] of tournament.players) {
        tournament.leaveRoom(io, playerSocketId);
    }
    for (const [spectatorSocketId] of tournament.spectators) {
        tournament.leaveRoom(io, spectatorSocketId);
    }

    // 4. Update main room
    emitLobbiesUpdated(io);

    socketLogger.info('Tournament cancelled by creator', {
        socketId: socket.id,
        tournamentId,
        phase,
        abortedGames: tables.length
    });

    // DB: clear active tournament for all players (scoped: a player may
    // already be in another one) while the aborts clear their games
    await Promise.all([
        ...aborts,
        ...usernames.map(u => gameManager.clearActiveTournament(u, tournamentId))
    ]);
}

/**
 * Return to tournament lobby from game/spectating
 */
function returnToTournament(socket, io, data, { resolved = false } = {}) {
    let tournament = gameManager.getPlayerTournament(socket.id);

    // Tournament spectators aren't in playerTournaments
    if (!tournament) {
        for (const [, t] of gameManager.tournaments) {
            if (t.isSpectator(socket.id)) {
                tournament = t;
                break;
            }
        }
    }

    // Last resort: reattach by username (e.g. socket changed while in a game)
    let hostBefore;
    if (!tournament) {
        const user = gameManager.getUserBySocketId(socket.id);
        const held = user && [...gameManager.tournaments.values()].find((t) => t.getPlayerByUsername(user.username));
        if (held) {
            hostBefore = held.creatorUsername;
            tournament = gameManager.reattachTournamentPlayer(socket.id, user.username, held.tournamentId);
        }
    }

    if (!tournament && !resolved && pointerResolve.active()) {
        // LIVE_PERSIST=on (deploy survival PR 6): nothing in memory; a
        // tournament another instance saved with this user a member is
        // adopted here (or the socket parks while one still holds it)
        const user = gameManager.getUserBySocketId(socket.id);
        if (user) {
            return (async () => {
                const tid = await require('../game/persist/liveStore').getLiveStore().savedTournamentOf(user.username);
                if (!pointerResolve.isLive(socket)) return;
                if (!tid) return returnToTournament(socket, io, data, { resolved: true });
                return pointerResolve.resolveTournamentThen(socket, tid, 'returnToTournament', {
                    onTournament: () => returnToTournament(socket, io, data, { resolved: true }),
                    onGone: () => returnToTournament(socket, io, data, { resolved: true })
                });
            })();
        }
    }

    if (!tournament) {
        // Tournament is gone (completed and cleaned up, or cancelled) — land
        // the player in the main room instead of leaving them stranded.
        socket.emit('tournamentLeft', {});
        sendToMainRoom(socket);
        return;
    }

    // Stop spectating whatever game it watched
    gameManager.leaveSpectating(io, socket.id);

    // Make sure they're in tournament room
    tournament.joinToRoom(io, socket.id);

    // Back in the lobby: out of every table's voice room first
    const member = tournament.players.get(socket.id);
    if (member) tableVoice.leaveOtherRooms(io, tournament, member.username);
    // Send current tournament state
    socket.emit('tournamentJoined', { ...tournament.getClientState(stateOpts(socket)), ...(member && { isSpectator: false }) });
    // Back on the lobby screen during Cut for a buck: no longer away
    cutForABuck().noteBack(io, tournament, member?.username ?? null);
    // Back on the tournament lobby screen: its voice room (a member back from
    // a finished table, a reattach; a spectator never enters)
    tournamentVoice.enter(io, tournament, socket.id);
    // A reattach may have moved the host role or readiness
    liveness.announceHostChange(io, tournament, hostBefore);
    liveness.refreshHostIdle(io, tournament);
}

// Completed tournaments stay in memory for a grace window so players coming
// from the game-end screen can still return and see the final standings. At
// its end the lobby stays open, voice and chat too, while a member is still
// in it (joinMainRoom and a dropped socket both take them out), looked at
// every RESULTS_CHECK_MS, until RESULTS_MAX_MS after the finish (owner
// 2026-12-31: people stay to talk).
const COMPLETED_TOURNAMENT_TTL_MS = 10 * 60 * 1000;
const RESULTS_CHECK_MS = 60 * 1000;
const RESULTS_MAX_MS = 2 * 60 * 60 * 1000;
const RESULTS_CLOSED_LINE = 'This lobby is closed now. You can keep chatting in the main room.';
const cleanupTimers = new Map(); // tournamentId → timer

function scheduleTournamentCleanup(io, tournamentId, delayMs = COMPLETED_TOURNAMENT_TTL_MS) {
    if (cleanupTimers.has(tournamentId)) {
        clearTimeout(cleanupTimers.get(tournamentId));
    }
    const timer = safeTimeout(() => {
        cleanupTimers.delete(tournamentId);
        const tournament = gameManager.getTournamentById(tournamentId);
        if (!tournament) return;

        if (tournament.phase === 'complete' && tournament.getConnectedPlayerCount() > 0 &&
            Date.now() + RESULTS_CHECK_MS <= tournament.completedAt + RESULTS_MAX_MS) {
            scheduleTournamentCleanup(io, tournamentId, RESULTS_CHECK_MS);
            return;
        }

        tournament.broadcast(io, 'tournamentMessage', systemLine(RESULTS_CLOSED_LINE));
        tournamentVoice.closeRoom(io, tournament);
        for (const [playerSocketId] of tournament.players) {
            tournament.leaveRoom(io, playerSocketId);
        }
        for (const [spectatorSocketId] of tournament.spectators) {
            tournament.leaveRoom(io, spectatorSocketId);
        }
        gameManager.deleteTournament(tournamentId);

        emitLobbiesUpdated(io);
        socketLogger.info('Completed tournament cleaned up', { tournamentId });
    }, delayMs, 'tournamentCleanup');
    if (timer.unref) timer.unref();
    cleanupTimers.set(tournamentId, timer);
}

/** Drop a pending results-window cleanup (the tournament is deleted now). */
function cancelTournamentCleanup(tournamentId) {
    const timer = cleanupTimers.get(tournamentId);
    if (timer) {
        clearTimeout(timer);
        cleanupTimers.delete(tournamentId);
    }
}

/** Tests only: drop every pending results-window cleanup (a killed process's timers). */
function _resetCleanupTimersForTests() {
    for (const timer of cleanupTimers.values()) clearTimeout(timer);
    cleanupTimers.clear();
}

/**
 * The tournament's record (tournamentRecords, the tournament history),
 * once per completed tournament: profileHandlers.recordTournament (fire and
 * forget, never throws, idempotent by the tournamentId). Called through
 * module.exports by finishTournament and by the adoption of a 'complete'
 * doc after a restore (a crash between the finish and the insert), so
 * tests can see each call.
 * @param {TournamentState} tournament
 * @param {{winner, participants, rounds}|null} cut
 */
function recordTournament(tournament, cut) {
    return require('./profileHandlers').recordTournament(tournament, cut);
}

/**
 * Complete the tournament, in order: phase 'complete' (completedAt now),
 * tournamentComplete {scoreboard, winners (the snapshot taken when the last
 * round completed), cutForABuck (only when a cut ran), pairings}, the
 * members' pointers cleared, the results-window cleanup, the record, and
 * (after a cut: a no-cut finish is broadcastRoundOutcome's tail, whose
 * callers send it) lobbiesUpdated. The no-cut path is exactly the events of
 * before Cut for a buck.
 * @param {{cut?: Object|null, fromCut?: boolean}} [opts]
 */
async function finishTournament(io, tournament, { cut = null, fromCut = false } = {}) {
    tournament.clearTimer('cut');
    tournament.phase = 'complete';
    tournament.completedAt = Date.now();
    tournament.cut = null;
    tournament.cutResult = cut ? { winner: cut.winner, participants: [...cut.participants], rounds: cut.rounds } : null;
    tournament._changed();
    tournament.broadcast(io, 'tournamentComplete', {
        scoreboard: tournament.getScoreboard(),
        winners: tournament.winnersFinal(),
        ...(cut ? { cutForABuck: { winner: cut.winner, participants: [...cut.participants], rounds: cut.rounds } } : {}),
        ...tournament.pairingsField()
    });
    await gameManager.clearActiveTournamentForAll(tournament.tournamentId);
    scheduleTournamentCleanup(io, tournament.tournamentId);
    // Through the exports, so the records PR (and tests) can see each call
    module.exports.recordTournament(tournament, cut).catch((err) =>
        socketLogger.error('recordTournament failed', { tournamentId: tournament.tournamentId, error: err.message }));
    if (fromCut) emitLobbiesUpdated(io);
}

/**
 * Broadcast the outcome of a finished round: either the between-rounds prompt
 * or the final standings. Shared by the normal game-end and abort paths.
 * After the last round, Cut for a buck may start first (cutForABuck
 * maybeStart: synchronous, before any emit); it completes the tournament
 * itself when it ends.
 */
async function broadcastRoundOutcome(io, tournament) {
    if (tournament.isTournamentComplete()) {
        if (cutForABuck().maybeStart(io, tournament)) return;
        await finishTournament(io, tournament, { cut: null });
    } else {
        tournament.broadcast(io, 'tournamentRoundComplete', {
            scoreboard: tournament.getScoreboard(),
            currentRound: tournament.currentRound,
            totalRounds: tournament.totalRounds,
            ...tournament.pairingsField()
        });
        liveness.armReadyDeadline(io, tournament);
        liveness.refreshHostIdle(io, tournament);
    }
}

/**
 * A tournament game ended without reaching gameEnd (aborted/abandoned).
 * Record its round scores (tournamentScoring: running scores, a leaver at
 * most 0) and mark it complete so the round can still advance — otherwise
 * the tournament is stuck in round_active forever.
 */
async function handleAbortedTournamentGame(io, gameId, game = gameManager.getGameById(gameId)) {
    // Scored only while still mapped (a cancel unmapped it: nothing), and
    // before handleTournamentGameEnd, whose round completion scores the
    // members who missed the round from these scores
    const mappedTo = gameManager.tournamentGames.get(gameId);
    const mappedTournament = mappedTo ? gameManager.getTournamentById(mappedTo) : null;
    if (mappedTournament && game) recordTableScores(mappedTournament, game, { aborted: true });

    const result = gameManager.handleTournamentGameEnd(gameId);
    if (!result) return;

    const tournament = result.tournament;
    tournament.broadcast(io, 'tournamentGameComplete', {
        gameId,
        score: game ? game.score : { team1: 0, team2: 0 },
        aborted: true,
        activeGames: tournament.getActiveGames(),
        scoreboard: tournament.getScoreboard(),
        currentRound: tournament.currentRound,
        totalRounds: tournament.totalRounds,
        ...tournament.pairingsField()
    });

    if (result.roundComplete) {
        await broadcastRoundOutcome(io, tournament);
        // Everyone may be gone already (that's often why the game aborted);
        // a restored tournament's ghosts count as present while its
        // restored abandon holds it (deploy survival PR 6)
        gameManager.deleteTournamentIfAbandoned(tournament);
    }

    socketLogger.info('Aborted tournament game resolved', {
        gameId, tournamentId: tournament.tournamentId, roundComplete: result.roundComplete
    });
}

module.exports = {
    releaseStaleTournamentSeat,
    createTournament,
    joinTournament,
    leaveTournament,
    cancelTournament,
    tournamentReady,
    tournamentUnready,
    setTournamentRounds,
    beginTournament,
    beginNextRound,
    startNextRound,
    tournamentChat,
    spectateTournament,
    // Counted as a restore in flight for requestSnapshot's deferral (LIVE_PERSIST=on)
    spectateTournamentGame: pointerResolve.tracked(spectateTournamentGame),
    returnToTournament,
    broadcastRoundOutcome,
    finishTournament,
    recordTournament,
    rollbackRound,
    cancelTournamentCleanup,
    handleAbortedTournamentGame,
    scheduleTournamentCleanup,
    RESULTS_MAX_MS,
    RESULTS_CLOSED_LINE,
    _resetCleanupTimersForTests
};
