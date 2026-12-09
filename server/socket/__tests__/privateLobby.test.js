/**
 * Private lobbies (owner 2026-12-08; socket/lobbyPrivacy.js): the host's
 * "Make lobby private" switch and password, the lobby and its game hidden
 * from every list for as long as they live, "Join private game" by
 * password (into the lobby, or to watch its running game), unique
 * passwords, the lobby reopened private after the game, and the codec
 * round trip.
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
const lobbyPrivacy = require('../lobbyPrivacy');
const clientInfo = require('../clientInfo');
const voice = require('../voiceHandlers');
const playAgain = require('../playAgain');
const gameCodec = require('../../game/persist/gameCodec');
const { validate } = require('../validators');
const { makeIo, makeSocket } = require('../../testUtils/gameDriver');
const { startLobbyGame, toBidding, finishGame } = require('../../testUtils/playAgainDriver');
const { gameLogger, socketLogger, authLogger, logger } = require('../../utils/logger');

const CAPS = ['avatarUrl', 'casualSpectators', 'playAgain', 'tournamentPairings', 'rotatePartners'];
const NO_MATCH = 'No private game with this password exists.';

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
            const id = `pl${seq}-${name}-${n}`;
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

const names = (k) => Array.from({ length: k }, (_, i) => `u${seq + 1}_${i + 1}`);
const setPrivate = (w, s, data) => lobbyPrivacy.setLobbyPrivate(s, w.io, data);
const joinPrivate = (w, s, password) => lobbyPrivacy.joinPrivateLobby(s, w.io, { password });
const listed = (lobby) => gameManager.getAllLobbies({ wide: true, gyb: true }).some((l) => l.id === lobby.id);

function hostLobby(w, host, { mode } = {}) {
    mainRoomHandlers.createLobby(host, w.io, { name: 'Family', ...(mode ? { mode } : {}) });
    return gameManager.getPlayerLobby(host.id);
}

describe('the host switch', () => {
    it('hides the lobby at once, tells the members, and shows the password to the host only', () => {
        const w = world();
        const [a, b, c] = names(3).map((n) => w.user(n));
        const lobby = hostLobby(w, a);
        mainRoomHandlers.joinLobby(b, w.io, { lobbyId: lobby.id });
        expect(listed(lobby)).toBe(true);
        expect(w.last(a, 'lobbyCreated')).not.toHaveProperty('private');

        const from = w.log.length;
        setPrivate(w, a, { on: true });
        expect(listed(lobby)).toBe(false);
        expect(w.to(a, 'playerReadyUpdate', from).pop().data).toMatchObject({ private: true, privatePassword: '' });
        const toB = w.to(b, 'playerReadyUpdate', from).pop().data;
        expect(toB.private).toBe(true);
        expect(toB).not.toHaveProperty('privatePassword');
        // the main room's list lost it
        expect(w.lists(c, from).lobbies).toEqual([]);

        setPrivate(w, a, { on: true, password: '  felt42 ' });
        expect(lobby.password).toBe('felt42');
        expect(w.last(a, 'playerReadyUpdate').privatePassword).toBe('felt42');
        expect(w.last(b, 'playerReadyUpdate')).not.toHaveProperty('privatePassword');
        // never in a log line
        expect(logged.join('\n')).not.toContain('felt42');

        // off: listed again, no keys, the password forgotten
        setPrivate(w, a, { on: false });
        expect(listed(lobby)).toBe(true);
        expect(lobby.password).toBeUndefined();
        expect(w.last(a, 'playerReadyUpdate')).not.toHaveProperty('private');
        expect(w.last(a, 'playerReadyUpdate')).not.toHaveProperty('privatePassword');
        expect(w.lists(c).lobbies.map((l) => l.id)).toEqual([lobby.id]);
    });

    it('is the host\'s alone, and needs a lobby', () => {
        const w = world();
        const [a, b, c] = names(3).map((n) => w.user(n));
        const lobby = hostLobby(w, a);
        mainRoomHandlers.joinLobby(b, w.io, { lobbyId: lobby.id });
        setPrivate(w, b, { on: true, password: 'x' });
        expect(w.errors(b)).toEqual(['Only the host can make the lobby private']);
        expect(lobby.private).toBeUndefined();
        setPrivate(w, c, { on: true });
        expect(w.errors(c)).toEqual(['Not in a lobby']);
    });

    it('keeps ready flags, and a new host gets the password', () => {
        const w = world();
        const [a, b] = names(2).map((n) => w.user(n));
        const lobby = hostLobby(w, a);
        mainRoomHandlers.joinLobby(b, w.io, { lobbyId: lobby.id });
        lobbyHandlers.playerReady(b, w.io);
        setPrivate(w, a, { on: true, password: 'felt42' });
        expect(lobby.readyPlayers.has(b.id)).toBe(true);
        lobbyHandlers.leaveLobby(a, w.io);
        expect(w.last(b, 'lobbyPlayerLeft')).toMatchObject({ private: true, privatePassword: 'felt42', host: b.data.username });
        expect(listed(lobby)).toBe(false);
    });

    it('works in a Get Your Bid lobby', () => {
        const w = world();
        const caps = [...CAPS, 'getYourBid'];
        const [a, b] = names(2).map((n) => w.user(n, caps));
        const lobby = hostLobby(w, a, { mode: 'gyb' });
        setPrivate(w, a, { on: true, password: 'three' });
        expect(listed(lobby)).toBe(false);
        joinPrivate(w, b, 'three');
        expect(w.last(b, 'joinPrivateLobbyResponse')).toEqual({ success: true });
        expect(w.last(b, 'lobbyCreated')).toMatchObject({ lobbyId: lobby.id, mode: 'gyb', private: true });
    });

    it('Joi: a strict boolean, a password of at most 32 characters', () => {
        expect(() => validate('setLobbyPrivate', { on: true })).not.toThrow();
        expect(() => validate('setLobbyPrivate', { on: true, password: '' })).not.toThrow();
        expect(() => validate('setLobbyPrivate', { on: 'yes' })).toThrow();
        expect(() => validate('setLobbyPrivate', { on: true, password: 'x'.repeat(33) })).toThrow();
        expect(() => validate('joinPrivateLobby', { password: '' })).toThrow();
        expect(() => validate('joinPrivateLobby', { password: 'x'.repeat(33) })).toThrow();
        expect(() => validate('joinPrivateLobby', { password: 'ok' })).not.toThrow();
    });
});

describe('unique passwords', () => {
    it('refuses one another private lobby uses: the password in effect is kept and sent back', () => {
        const w = world();
        const [a, b] = names(2).map((n) => w.user(n));
        const one = hostLobby(w, a);
        const two = hostLobby(w, b);
        setPrivate(w, a, { on: true, password: 'felt42' });
        setPrivate(w, b, { on: true, password: 'mine' });
        const from = w.log.length;
        setPrivate(w, b, { on: true, password: 'felt42' });
        expect(two.password).toBe('mine');
        expect(one.password).toBe('felt42');
        expect(w.to(b, 'playerReadyUpdate', from).pop().data.privatePassword).toBe('mine');
        expect(w.errors(b)).toEqual([]);
        // case counts; the same one again is no change; free once its lobby is public
        setPrivate(w, b, { on: true, password: 'Felt42' });
        expect(two.password).toBe('Felt42');
        setPrivate(w, a, { on: false });
        setPrivate(w, b, { on: true, password: 'felt42' });
        expect(two.password).toBe('felt42');
    });
});

describe('Join private game', () => {
    it('the right password enters the lobby as joinLobby does; a wrong one is told so', () => {
        const w = world();
        const [a, b, c] = names(3).map((n) => w.user(n));
        const lobby = hostLobby(w, a);
        setPrivate(w, a, { on: true, password: 'felt42' });

        joinPrivate(w, b, 'nope');
        expect(w.last(b, 'joinPrivateLobbyResponse')).toEqual({ success: false, message: NO_MATCH });
        expect(gameManager.getPlayerLobby(b.id)).toBeFalsy();

        joinPrivate(w, b, ' felt42 ');
        expect(w.last(b, 'joinPrivateLobbyResponse')).toEqual({ success: true });
        expect(w.last(b, 'lobbyCreated')).toMatchObject({ lobbyId: lobby.id, private: true });
        expect(w.last(b, 'lobbyCreated')).not.toHaveProperty('privatePassword');
        expect(w.last(a, 'lobbyPlayerJoined').newPlayer.username).toBe(b.data.username);
        expect(w.errors(b)).toEqual([]);

        // by id it is a lobby that is not there
        mainRoomHandlers.joinLobby(c, w.io, { lobbyId: lobby.id });
        expect(w.errors(c)).toEqual(['Lobby not found']);
        expect(lobby.players).toHaveLength(2);
    });

    it('a private lobby without a password takes nobody; an empty guess matches nothing', () => {
        const w = world();
        const [a, b] = names(2).map((n) => w.user(n));
        hostLobby(w, a);
        setPrivate(w, a, { on: true });
        joinPrivate(w, b, '   ');
        expect(w.last(b, 'joinPrivateLobbyResponse')).toEqual({ success: false, message: NO_MATCH });
    });

    it('a refused join answers with its reason, not a serverError', () => {
        const w = world();
        const [a, b] = names(2).map((n) => w.user(n));
        const [x] = ['legacy'].map((n) => w.user(`${n}${seq}`, null));
        const lobby = hostLobby(w, a);
        for (let i = 0; i < 3; i++) lobbyHandlers.addBot(a, w.io);
        setPrivate(w, a, { on: true, password: 'felt42' });
        joinPrivate(w, x, 'felt42');
        expect(w.last(x, 'joinPrivateLobbyResponse')).toEqual({ success: false, message: 'Lobby is full' });
        expect(w.errors(x)).toEqual([]);
        expect(lobby.players).toHaveLength(4);
        // a capable joiner makes it a lobby of five
        joinPrivate(w, b, 'felt42');
        expect(w.last(b, 'joinPrivateLobbyResponse')).toEqual({ success: true });
    });

    it('its own member comes back by id after a reload (the held seat)', () => {
        const w = world();
        const [a, b] = names(2).map((n) => w.user(n));
        const lobby = hostLobby(w, a);
        setPrivate(w, a, { on: true, password: 'felt42' });
        joinPrivate(w, b, 'felt42');
        // b's tab reloads: the seat is held, the new socket re-sends joinLobby
        gameManager.suspendLobbySeat(b.id);
        const b2 = w.user(b.data.username);
        mainRoomHandlers.joinLobby(b2, w.io, { lobbyId: lobby.id });
        expect(w.errors(b2)).toEqual([]);
        expect(gameManager.getPlayerLobby(b2.id)).toBe(lobby);
    });
});

describe('the game a private lobby starts', () => {
    async function privateGame(w, socks, password = 'felt42') {
        const lobby = hostLobby(w, socks[0]);
        setPrivate(w, socks[0], { on: true, password });
        for (const s of socks.slice(1)) joinPrivate(w, s, password);
        for (let i = socks.length; i < 4; i++) lobbyHandlers.addBot(socks[0], w.io);
        const { game, pending } = await startLobbyGame(w.io, socks);
        const draws = await toBidding(w.io, game, socks);
        return { lobby, game, promises: [...pending, ...draws] };
    }

    it('is in no In Progress list, refuses a stranger by id, and lets the password in to watch', async () => {
        const w = world();
        const [a, b, c, d] = names(4).map((n) => w.user(n));
        const { game, promises } = await privateGame(w, [a, b]);
        expect(game.lobbyOrigin.privacy).toEqual({ password: 'felt42' });
        expect(gameManager.getInProgressGames(null, { includeDemo: true, gyb: true })).toEqual([]);
        expect(w.lists(c)).toMatchObject({ lobbies: [], inProgressGames: [] });
        // the players still count as online
        expect(gameManager.getOnlineUsernames()).toEqual(expect.arrayContaining([a.data.username, b.data.username]));

        mainRoomHandlers.joinAsSpectator(c, w.io, { gameId: game.gameId });
        expect(w.errors(c)).toEqual(['Game not found']);
        expect(gameManager.spectatorGames.has(c.id)).toBe(false);

        joinPrivate(w, c, 'felt42');
        expect(w.last(c, 'joinPrivateLobbyResponse')).toEqual({ success: true });
        expect(gameManager.spectatorGames.get(c.id)).toBe(game.gameId);
        // after a reload the guest may come back by id
        const c2 = w.user(c.data.username);
        mainRoomHandlers.joinAsSpectator(c2, w.io, { gameId: game.gameId });
        expect(w.errors(c2)).toEqual([]);
        expect(gameManager.spectatorGames.get(c2.id)).toBe(game.gameId);

        // the password is taken while the game runs
        hostLobby(w, d);
        setPrivate(w, d, { on: true, password: 'felt42' });
        expect(gameManager.getPlayerLobby(d.id).password).toBeUndefined();

        promises.push(...await finishGame(w.io, game));
        await Promise.all(promises);
    });

    it('reopens private with the same password, the host getting it back in lobbyReturn', async () => {
        const w = world();
        const [a, b, c] = names(3).map((n) => w.user(n));
        const { game, promises } = await privateGame(w, [a, b]);
        promises.push(...await finishGame(w.io, game));
        await Promise.all(promises);
        const lobby = gameManager.getPlayerLobby(a.id);
        expect(lobby).toBeTruthy();
        expect(lobby).toMatchObject({ private: true, password: 'felt42' });
        expect(listed(lobby)).toBe(false);
        expect(w.last(a, 'lobbyReturn')).toMatchObject({ private: true, privatePassword: 'felt42' });
        expect(w.last(b, 'lobbyReturn').private).toBe(true);
        expect(w.last(b, 'lobbyReturn')).not.toHaveProperty('privatePassword');
        joinPrivate(w, c, 'felt42');
        expect(gameManager.getPlayerLobby(c.id)).toBe(lobby);
    });

    it('the codec keeps it; an ordinary game and a doc from before have none', async () => {
        const w = world();
        const [a, b, c, d] = names(4).map((n) => w.user(n));
        const { game, promises } = await privateGame(w, [a, b]);
        const doc = gameCodec.serialize(game);
        expect(doc.state.lobbyOrigin.privacy).toEqual({ password: 'felt42' });
        const copy = JSON.parse(JSON.stringify(doc));
        delete copy.state.lobbyOrigin.privacy;
        const { hydrate } = gameCodec;
        // (hydrate registers nothing: restoreGame does)
        expect(hydrate(JSON.parse(JSON.stringify(doc))).game.lobbyOrigin.privacy).toEqual({ password: 'felt42' });
        expect(hydrate(copy).game.lobbyOrigin.privacy).toBeNull();
        promises.push(...await finishGame(w.io, game));
        await Promise.all(promises);

        const lobby = hostLobby(w, c);
        mainRoomHandlers.joinLobby(d, w.io, { lobbyId: lobby.id });
        expect(lobbyPrivacy.origin(lobby)).toBeNull();
    });
});
