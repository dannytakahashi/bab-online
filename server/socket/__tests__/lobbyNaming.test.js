/**
 * Renaming a lobby (socket/lobbyNaming.js: renameLobby, renameTournament)
 * and the online list off the main room (socket/onlinePresence.js:
 * watchOnline / onlineList), owner 2026-12-08, the web only.
 *
 * Real handlers on the in-memory DB fake, stub io/sockets, fake timers.
 */

const { createMemoryDb } = require('../../testUtils/memoryDb');

const mockDb = { current: null };
jest.mock('../../database', () => ({
    getUsersCollection: () => mockDb.current.users,
    getGameRecordsCollection: () => mockDb.current.gameRecords,
    getReportsCollection: () => mockDb.current.reports,
    whenReady: () => Promise.resolve(true),
}));

const gameManager = require('../../game/GameManager');
const mainRoomHandlers = require('../mainRoomHandlers');
const lobbyHandlers = require('../lobbyHandlers');
const rateLimiter = require('../rateLimiter');
const lobbyNaming = require('../lobbyNaming');
const onlinePresence = require('../onlinePresence');
const tournamentHandlers = require('../tournamentHandlers');
const { setupTournament, creatorSocket } = require('../../testUtils/tournamentDriver');
const { events } = require('../../testUtils/gameDriver');
const clientInfo = require('../clientInfo');
const voice = require('../voiceHandlers');
const playAgain = require('../playAgain');
const { validate } = require('../validators');
const { makeIo, makeSocket } = require('../../testUtils/gameDriver');
const { gameLogger, socketLogger, authLogger, logger } = require('../../utils/logger');

const CAPS = ['avatarUrl', 'casualSpectators', 'playAgain', 'tournamentPairings', 'rotatePartners'];

let seq = 0;
let errorLogs;
let logged;

beforeEach(() => {
    jest.useFakeTimers();
    mockDb.current = createMemoryDb({ users: [] });
    errorLogs = [];
    logged = [];
    for (const m of ['log', 'warn']) jest.spyOn(console, m).mockImplementation(() => {});
    for (const l of [gameLogger, socketLogger, authLogger, logger]) {
        for (const m of ['debug', 'warn', 'info']) jest.spyOn(l, m).mockImplementation((msg, meta) => { logged.push(JSON.stringify([msg, meta])); });
        jest.spyOn(l, 'error').mockImplementation((msg, meta) => { errorLogs.push({ msg, meta }); });
    }
});

afterEach(() => {
    for (const id of Array.from(gameManager.games.keys())) gameManager.abortGame(id);
    for (const id of Array.from(gameManager.tournaments.keys())) gameManager.deleteTournament(id);
    for (const sid of Array.from(gameManager.lobbyGrace.keys())) gameManager._clearLobbyGrace(sid);
    for (const lobby of gameManager.lobbies.values()) playAgain.onLobbyStart(lobby);
    gameManager.lobbies.clear();
    gameManager.playerLobbies.clear();
    gameManager.spectatorGames.clear();
    gameManager.startedLobbies.clear();
    gameManager.mainRoomSocketIds.clear();
    gameManager.currentUsers = [];
    jest.clearAllTimers();
    jest.useRealTimers();
    jest.restoreAllMocks();
    expect(errorLogs).toEqual([]);
});

function world() {
    seq++;
    const log = [];
    const io = makeIo(log);
    let n = 0;
    const w = {
        log, io,
        user(name, caps = CAPS) {
            n++;
            const id = `ln${seq}-${name}-${n}`;
            const s = makeSocket(id, log, io);
            gameManager.registerUser(id, name);
            s.data.username = name;
            voice.rememberBlockList(s, []);
            if (!mockDb.current.users.docs.some((d) => d.username === name)) {
                mockDb.current.users._insert({ username: name, profilePic: 3, blockedUsers: [] });
            }
            if (caps) clientInfo.handle(s, io, { client: 'web', version: '1', caps });
            mainRoomHandlers.joinMainRoom(s, io);
            return s;
        },
        to(s, event, from = 0) {
            return log.slice(from).filter((l) => (l.to === s.id || l.to === `self:${s.id}`) && l.event === event);
        },
        last(s, event) {
            return w.to(s, event).pop()?.data;
        },
        /** The main room's latest lists as socket `s` got them (a broadcast or its own copy). */
        lists(s, from = 0) {
            return log.slice(from).filter((l) => l.event === 'lobbiesUpdated' && (l.to === 'mainRoom' || l.to === s.id)).pop()?.data;
        },
        errors(s) {
            return w.to(s, 'serverError').map((l) => l.data.message);
        },
    };
    return w;
}


const names = (k) => Array.from({ length: k }, (_, i) => `n${seq + 1}_${i + 1}`);
const rename = (w, s, name) => lobbyNaming.renameLobby(s, w.io, { name });
const listName = (lobby) => gameManager.getAllLobbies({ wide: true, gyb: true }).find((l) => l.id === lobby.id)?.name;

function hostLobby(w, host) {
    mainRoomHandlers.createLobby(host, w.io, { name: 'Family' });
    return gameManager.getPlayerLobby(host.id);
}

describe('renameLobby', () => {
    it('the host renames: every member gets the name, the main room its list; ready flags kept', async () => {
        const w = world();
        const [a, b, c] = names(3).map((n) => w.user(n));
        const lobby = hostLobby(w, a);
        mainRoomHandlers.joinLobby(b, w.io, { lobbyId: lobby.id });
        await lobbyHandlers.playerReady(b, w.io);
        // never renamed: no name on the updates (the wire as before)
        expect(w.last(a, 'playerReadyUpdate')).not.toHaveProperty('renamedTo');
        const from = w.log.length;
        rename(w, a, '  Friday night  ');
        expect(lobby.name).toBe('Friday night');
        for (const s of [a, b]) expect(w.to(s, 'playerReadyUpdate', from).pop().data.renamedTo).toBe('Friday night');
        expect(w.lists(c, from).lobbies.find((l) => l.id === lobby.id).name).toBe('Friday night');
        expect(listName(lobby)).toBe('Friday night');
        expect(lobby.readyPlayers.has(b.id)).toBe(true);
        // every later lobby event carries it, a joiner's lobbyCreated too
        mainRoomHandlers.joinLobby(c, w.io, { lobbyId: lobby.id });
        expect(w.last(c, 'lobbyCreated')).toMatchObject({ name: 'Friday night', renamedTo: 'Friday night' });
        expect(w.errors(a)).toEqual([]);
    });

    it('the same name again answers the sender only; a member who is not the host is refused', () => {
        const w = world();
        const [a, b] = names(2).map((n) => w.user(n));
        const lobby = hostLobby(w, a);
        mainRoomHandlers.joinLobby(b, w.io, { lobbyId: lobby.id });
        rename(w, a, 'Cards');
        const from = w.log.length;
        rename(w, a, 'Cards');
        expect(w.to(a, 'playerReadyUpdate', from)).toHaveLength(1);
        expect(w.to(b, 'playerReadyUpdate', from)).toHaveLength(0);
        expect(w.lists(a, from)).toBeUndefined();
        rename(w, b, 'Mine now');
        expect(lobby.name).toBe('Cards');
        expect(w.errors(b)).toEqual([lobbyNaming.NOT_HOST]);
    });

    it('refuses only spaces and a socket in no lobby; filters profanity like a new lobby\'s name; cuts at 50', () => {
        const w = world();
        const [a, b] = names(2).map((n) => w.user(n));
        const lobby = hostLobby(w, a);
        rename(w, a, '   ');
        expect(lobby.name).toBe('Family');
        rename(w, b, 'x');
        expect([w.errors(a), w.errors(b)]).toEqual([[lobbyNaming.EMPTY], [lobbyNaming.NOT_IN_LOBBY]]);
        rename(w, a, 'shit show');
        expect(lobby.name).not.toMatch(/shit/);
        expect(lobby.name).toHaveLength('shit show'.length);
        expect(lobbyNaming.clean('y'.repeat(80))).toHaveLength(50);
    });

    it('a host hand-off: the new host may rename', () => {
        const w = world();
        const [a, b] = names(2).map((n) => w.user(n));
        const lobby = hostLobby(w, a);
        mainRoomHandlers.joinLobby(b, w.io, { lobbyId: lobby.id });
        lobbyHandlers.leaveLobby(a, w.io);
        rename(w, b, 'Second wind');
        expect(lobby.name).toBe('Second wind');
        expect(w.last(b, 'playerReadyUpdate').renamedTo).toBe('Second wind');
    });

    it('Joi: a string of 1 to 50; the limit is 10 per 30 s', () => {
        expect(validate('renameLobby', { name: 'ok' })).toEqual({ name: 'ok' });
        for (const bad of [{}, { name: '' }, { name: 'x'.repeat(51) }, { name: 7 }, null]) {
            expect(() => validate('renameLobby', bad)).toThrow();
            expect(() => validate('renameTournament', bad)).toThrow();
        }
        let allowed = 0;
        for (let i = 0; i < 15; i++) if (rateLimiter.check('s-rename-rate', 'renameLobby')) allowed++;
        expect(allowed).toBe(10);
    });
});

describe('renameTournament', () => {
    const settings = (ctx) => events(ctx.log, 'tournamentSettingsUpdated').map((l) => l.data);
    const lines = (ctx) => events(ctx.log, 'tournamentMessage').filter((l) => l.data.system === true).map((l) => l.data.message);
    const errs = (ctx, s) => ctx.log.filter((l) => l.to === `self:${s.id}` && l.event === 'serverError').map((l) => l.data.message);

    it('the host, in the lobby phase: the room gets the name with the rounds, a system line, the lists', async () => {
        const ctx = await setupTournament(3);
        const host = creatorSocket(ctx);
        const hostName = ctx.usernames[ctx.sockets.indexOf(host)];
        const lists = events(ctx.log, 'lobbiesUpdated').length;
        lobbyNaming.renameTournament(host, ctx.io, { name: ' Friday Cup ' });
        expect(ctx.t.name).toBe('Friday Cup');
        expect(settings(ctx)).toEqual([{ totalRounds: ctx.t.totalRounds, by: hostName, name: 'Friday Cup' }]);
        expect(events(ctx.log, 'tournamentSettingsUpdated')[0].to).toBe(ctx.t.roomName);
        expect(lines(ctx)).toEqual([`${hostName} renamed the tournament to "Friday Cup".`]);
        expect(events(ctx.log, 'lobbiesUpdated').length).toBe(lists + 1);
        expect(ctx.t.getClientState().name).toBe('Friday Cup');
        expect(gameManager.getAllTournaments().find((s) => s.id === ctx.t.tournamentId).name).toBe('Friday Cup');
        expect(ctx.t.allPlayersReady()).toBe(true);
        // the same name again: nothing
        const before = ctx.log.length;
        lobbyNaming.renameTournament(host, ctx.io, { name: 'Friday Cup' });
        expect(ctx.log.length).toBe(before);
        // the rounds picker's event still has no name
        tournamentHandlers.setTournamentRounds(host, ctx.io, { totalRounds: 2 });
        expect(settings(ctx).pop()).toEqual({ totalRounds: 2, by: hostName });
    });

    it('refused: not the host, only spaces, once begun, not in a tournament', async () => {
        const ctx = await setupTournament(3);
        const host = creatorSocket(ctx);
        const other = ctx.sockets.find((s) => s !== host);
        const was = ctx.t.name;
        lobbyNaming.renameTournament(other, ctx.io, { name: 'Mine' });
        lobbyNaming.renameTournament(host, ctx.io, { name: '  ' });
        ctx.t.phase = 'round_active';
        lobbyNaming.renameTournament(host, ctx.io, { name: 'Late' });
        ctx.t.phase = 'lobby';
        expect(ctx.t.name).toBe(was);
        expect(errs(ctx, other)).toEqual([lobbyNaming.NOT_TOURNAMENT_HOST]);
        expect(errs(ctx, host)).toEqual([lobbyNaming.EMPTY, lobbyNaming.TOURNAMENT_BEGUN]);
        const w = world();
        const stray = w.user('n_stray');
        lobbyNaming.renameTournament(stray, w.io, { name: 'x' });
        expect(w.errors(stray)).toEqual([lobbyNaming.NOT_IN_TOURNAMENT]);
    });
});

describe('watchOnline: the online list off the main room', () => {
    const lists = (w, s, from = 0) => w.to(s, 'onlineList', from).map((l) => l.data);

    it('on: the list at once and at every change; off, or the main room, ends it', () => {
        const w = world();
        const [a, b] = names(2).map((n) => w.user(n));
        hostLobby(w, a);
        onlinePresence.watchOnline(a, w.io, { on: true });
        expect(lists(w, a)).toEqual([{ onlineCount: 2, onlineUsers: [a.data.username, b.data.username] }]);
        expect(w.io.rooms.get(onlinePresence.WATCH_ROOM).has(a.id)).toBe(true);
        // a name comes online: the watchers' room is told with the main room
        const from = w.log.length;
        gameManager.registerUser('ln-late', 'n_late');
        onlinePresence.announceOnline(w.io, 'n_late', false);
        const told = w.log.slice(from).filter((l) => l.to === onlinePresence.WATCH_ROOM);
        expect(told.map((l) => [l.event, l.data.onlineCount, l.data.onlineUsers.includes('n_late')])).toEqual([['onlineList', 3, true]]);
        expect(w.log.slice(from).some((l) => l.to === 'mainRoom' && l.event === 'mainRoomPlayerJoined')).toBe(true);
        // and going offline
        gameManager.currentUsers = gameManager.currentUsers.filter((u) => u.username !== 'n_late');
        onlinePresence.announceOffline(w.io, 'n_late', true);
        expect(w.log.filter((l) => l.to === onlinePresence.WATCH_ROOM).pop().data.onlineCount).toBe(2);
        onlinePresence.watchOnline(a, w.io, { on: false });
        expect(w.io.rooms.get(onlinePresence.WATCH_ROOM).has(a.id)).toBe(false);
        onlinePresence.watchOnline(a, w.io, { on: true });
        mainRoomHandlers.joinMainRoom(a, w.io);
        expect(w.io.rooms.get(onlinePresence.WATCH_ROOM).has(a.id)).toBe(false);
    });

    it('a socket that is not signed in gets nothing; Joi takes a strict boolean', () => {
        const w = world();
        const { makeSocket: mk } = require('../../testUtils/gameDriver');
        const anon = mk('ln-anon', w.log, w.io);
        onlinePresence.watchOnline(anon, w.io, { on: true });
        expect(w.to(anon, 'onlineList')).toEqual([]);
        expect(w.io.rooms.get(onlinePresence.WATCH_ROOM)?.has(anon.id) ?? false).toBe(false);
        expect(validate('watchOnline', { on: true })).toEqual({ on: true });
        for (const bad of [{}, { on: 'yes' }, { on: 1 }, null]) expect(() => validate('watchOnline', bad)).toThrow();
    });
});
