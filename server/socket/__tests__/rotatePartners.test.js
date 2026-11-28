/**
 * Rotate partners (owner 2026-11-28; socket/lobbyRotation.js, the rule in
 * game/lobbyPartners.js): the lobby host's option in a regular lobby, the
 * pairing history carried through play again, the planned teams at the
 * draw (startDraw.teams + rotate, the honest draw still deciding the seats
 * and who deals first), the reset when the four players change, the
 * compatibility gate (every human with the cap tournamentPairings) and the
 * codec round trip.
 *
 * Real handlers on the in-memory DB fake, stub io/sockets, fake timers; the
 * games are played to their end through playAgainDriver.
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
const lobbyRotation = require('../lobbyRotation');
const lobbyPartners = require('../../game/lobbyPartners');
const clientInfo = require('../clientInfo');
const voice = require('../voiceHandlers');
const playAgain = require('../playAgain');
const gameCodec = require('../../game/persist/gameCodec');
const { drawBeats } = require('../../game/rules');
const { makeIo, makeSocket } = require('../../testUtils/gameDriver');
const { playLobbyGame, startLobbyGame, toBidding, finishGame, advanceUntil } = require('../../testUtils/playAgainDriver');
const { Phase } = require('../../game/GamePhase');
const { gameLogger, socketLogger, authLogger, logger } = require('../../utils/logger');

const CAPS = {
    // what the web bundle and iOS after 1.2.8 (54) send for these features
    full: ['avatarUrl', 'casualSpectators', 'playAgain', 'tournamentPairings', 'rotatePartners'],
    // shipped iOS 41 to 54: the draw for first deal, but no switch
    shipped: ['avatarUrl', 'casualSpectators', 'playAgain', 'tournamentPairings'],
    // a cached web tab from before 2026-11-25: no draw for first deal
    old: ['avatarUrl', 'casualSpectators', 'playAgain'],
};

let seq = 0;
let errorLogs;
let infoLogs;

beforeEach(() => {
    jest.useFakeTimers();
    mockDb.current = createMemoryDb({ users: [] });
    errorLogs = [];
    infoLogs = [];
    for (const m of ['log', 'warn']) jest.spyOn(console, m).mockImplementation(() => {});
    for (const l of [gameLogger, socketLogger, authLogger, logger]) {
        for (const m of ['debug', 'warn']) jest.spyOn(l, m).mockImplementation(() => {});
        jest.spyOn(l, 'info').mockImplementation((msg, meta) => { infoLogs.push({ msg, meta }); });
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
    // as socket/index.js setupSocketHandlers does (lobbyRotation.settleHost)
    lobbyRotation.attach(io);
    let n = 0;
    const w = {
        log, io,
        user(name, kind = 'full') {
            n++;
            const id = `rp${seq}-${name}-${n}`;
            const s = makeSocket(id, log, io);
            gameManager.registerUser(id, name);
            s.data.username = name;
            voice.rememberBlockList(s, []);
            if (!mockDb.current.users.docs.some((d) => d.username === name)) {
                mockDb.current.users._insert({ username: name, profilePic: 3, blockedUsers: [] });
            }
            clientInfo.handle(s, io, { client: 'web', version: '1', caps: CAPS[kind] });
            mainRoomHandlers.joinMainRoom(s, io);
            return s;
        },
        to(s, event, from = 0) {
            return log.slice(from).filter((l) => (l.to === s.id || l.to === `self:${s.id}`) && l.event === event);
        },
        last(s, event) {
            return w.to(s, event).pop()?.data;
        },
        errors(s) {
            return w.to(s, 'serverError').map((l) => l.data.message);
        },
        room(game, event, from = 0) {
            return log.slice(from).filter((l) => l.to === game.roomName && l.event === event).map((l) => l.data);
        },
    };
    return w;
}

const names = (k, tag = 'p') => Array.from({ length: k }, (_, i) => `${tag}${seq + 1}_${i + 1}`);

function lobbyOf(w, socks, { bots = 0, mode } = {}) {
    mainRoomHandlers.createLobby(socks[0], w.io, { name: 'Family', ...(mode ? { mode } : {}) });
    const lobby = gameManager.getPlayerLobby(socks[0].id);
    for (const s of socks.slice(1)) mainRoomHandlers.joinLobby(s, w.io, { lobbyId: lobby.id });
    for (let i = 0; i < bots; i++) lobbyHandlers.addBot(socks[0], w.io);
    return lobby;
}

/** A game's teams by key (humans by username, bots by their lobby key), as a pairing key. */
function seatedPairing(game) {
    const key = (pos) => {
        const s = game.seat(pos);
        return s.ownerUsername ? lobbyPartners.userKey(s.ownerUsername) : game.lobbyOrigin.rotation.botKeys.get(s.seatSocketId) || s.seatSocketId;
    };
    // (by name for the humans, as startDraw.teams names them)
    return lobbyPartners.pairingKey([[key(1), key(3)], [key(2), key(4)]]);
}

/** The planned teams (startDraw.teams) by username, as a pairing key. */
const wirePairing = (teams) => lobbyPartners.pairingKey(teams.map((t) => t.map((p) => (p.isBot ? `bot-name:${p.username}` : lobbyPartners.userKey(p.username)))));

/** Play one game from the lobby the `socks` are in; returns it with what its draw looked like. */
async function playOne(w, socks, { before } = {}) {
    const from = w.log.length;
    const game = await playLobbyGame(w.io, socks, {
        before: async (g) => {
            if (before) await before(g);
        },
    });
    const startDraw = w.room(game, 'startDraw', from)[0];
    const drew = w.room(game, 'playerDrew', from);
    const firstDealer = w.to(socks[0], 'gameStart', from)[0]?.data?.dealer ?? null;
    const lines = w.room(game, 'gameLogEntry', from).map((d) => d.message);
    return { game, startDraw, lines, drew, firstDealer };
}

const back = (s) => gameManager.getPlayerLobby(s.id);

/** An ordinary draw's startDraw: no planned teams. */
function expectPlain(startDraw) {
    expect(startDraw.start).toBe(true);
    expect(startDraw).not.toHaveProperty('teams');
    expect(startDraw).not.toHaveProperty('rotate');
}

describe('the host option', () => {
    test('off by default; the host turns it on and off; everyone sees it; ready flags kept', () => {
        const w = world();
        const socks = names(4).map((n) => w.user(n));
        const lobby = lobbyOf(w, socks);
        expect(w.last(socks[1], 'lobbyPlayerJoined') || w.last(socks[0], 'lobbyPlayerJoined')).not.toHaveProperty('rotatePartners');
        lobbyHandlers.playerReady(socks[1], w.io);
        const from = w.log.length;
        lobbyRotation.setRotatePartners(socks[0], w.io, { on: true });
        expect(lobby.rotatePartners).toBe(true);
        for (const s of socks) {
            const upd = w.to(s, 'playerReadyUpdate', from).pop()?.data;
            expect(upd).toMatchObject({ rotatePartners: true });
            expect(upd).not.toHaveProperty('readySocketId');
        }
        expect(lobby.players.find((p) => p.socketId === socks[1].id).ready).toBe(true);
        // the same value again: the sender alone
        const again = w.log.length;
        lobbyRotation.setRotatePartners(socks[0], w.io, { on: true });
        expect(w.to(socks[0], 'playerReadyUpdate', again)).toHaveLength(1);
        expect(w.to(socks[1], 'playerReadyUpdate', again)).toHaveLength(0);
        // off: absent again
        const off = w.log.length;
        lobbyRotation.setRotatePartners(socks[0], w.io, { on: false });
        expect(lobby.rotatePartners).toBeUndefined();
        for (const s of socks) expect(w.to(s, 'playerReadyUpdate', off).pop().data).not.toHaveProperty('rotatePartners');
    });

    test('only the host; never in Get Your Bid; not in a lobby', () => {
        const w = world();
        const socks = names(4).map((n) => w.user(n));
        const lobby = lobbyOf(w, socks);
        lobbyRotation.setRotatePartners(socks[2], w.io, { on: true });
        expect(lobby.rotatePartners).toBeUndefined();
        expect(w.errors(socks[2])).toContain(lobbyRotation.NOT_HOST);

        const stray = w.user('stray');
        lobbyRotation.setRotatePartners(stray, w.io, { on: true });
        expect(w.errors(stray)).toContain('Not in a lobby');

        const w2 = world();
        const g = names(3, 'g').map((n) => w2.user(n));
        for (const s of g) clientInfo.handle(s, w2.io, { client: 'web', version: '1', caps: [...CAPS.full, 'getYourBid'] });
        const gyb = lobbyOf(w2, g, { mode: 'gyb' });
        expect(gyb.mode).toBe('gyb');
        lobbyRotation.setRotatePartners(g[0], w2.io, { on: true });
        expect(gyb.rotatePartners).toBeUndefined();
        expect(w2.errors(g[0])).toContain(lobbyRotation.NOT_HERE);
    });

    test('the host role passing to an app without the switch turns it off (history kept); a capable new host keeps it (review 2026-11-28)', () => {
        const w = world();
        const [a, b, c] = names(3);
        const socks = [w.user(a), w.user(b, 'shipped'), w.user(c)];
        const lobby = lobbyOf(w, socks);
        lobby.partnerHistory = [{ set: 'x', pairing: 'y' }];
        lobbyRotation.setRotatePartners(socks[0], w.io, { on: true });
        expect(lobby.rotatePartners).toBe(true);
        // the host leaves: the role passes to b, on build 54 (no switch)
        const from = w.log.length;
        lobbyHandlers.leaveLobby(socks[0], w.io);
        expect(gameManager.lobbyHost(lobby)).toBe(b);
        expect(lobby.rotatePartners).toBeUndefined();
        expect(lobby.partnerHistory).toEqual([{ set: 'x', pairing: 'y' }]);
        const seen = w.to(socks[2], 'lobbyPlayerLeft', from).concat(w.to(socks[2], 'playerReadyUpdate', from)).pop()?.data;
        expect(seen).toBeDefined();
        expect(seen.host).toBe(b);
        expect(seen).not.toHaveProperty('rotatePartners');
        expect(infoLogs.some((l) => l.msg === 'Rotate partners off: the host has no switch')).toBe(true);
        // and b can never turn it on (no switch; a crafted send is still the host's)
        // a capable host keeps it through a hand-off
        const w2 = world();
        const [d, e, f] = names(3, 'h');
        const s2 = [w2.user(d), w2.user(e), w2.user(f, 'shipped')];
        const l2 = lobbyOf(w2, s2);
        lobbyRotation.setRotatePartners(s2[0], w2.io, { on: true });
        lobbyHandlers.leaveLobby(s2[0], w2.io);
        expect(gameManager.lobbyHost(l2)).toBe(e);
        expect(l2.rotatePartners).toBe(true);
    });

    test('a held host (a reload) keeps it; a non-host on an app without the switch changes nothing', () => {
        const w = world();
        const [a, b, c] = names(3);
        const socks = [w.user(a), w.user(b, 'shipped'), w.user(c, 'shipped')];
        const lobby = lobbyOf(w, socks);
        lobbyRotation.setRotatePartners(socks[0], w.io, { on: true });
        // the host's socket drops and its seat is held: still the host
        gameManager.suspendLobbySeat(socks[0].id);
        w.io.sockets.sockets.delete(socks[0].id);
        lobbyHandlers.leaveLobby(socks[2], w.io);
        expect(gameManager.lobbyHost(lobby)).toBe(a);
        expect(lobby.rotatePartners).toBe(true);
        // no io attached (a unit run of GameManager alone): left alone
        lobbyRotation.attach(null);
        expect(lobbyRotation.settleHost(lobby)).toBe(false);
    });

    test('Joi refuses a non-boolean', () => {
        const { validate } = require('../validators');
        expect(() => validate('setRotatePartners', { on: 'yes' })).toThrow();
        expect(() => validate('setRotatePartners', {})).toThrow();
        expect(validate('setRotatePartners', { on: false })).toEqual({ on: false });
    });
});

describe('rotating through play again', () => {
    test('turned on after game 1: game 2 new partners, game 3 the remaining pairing, game 4 cycles; the draw still picks the dealer', async () => {
        const w = world();
        const socks = names(4).map((n) => w.user(n));
        lobbyOf(w, socks);

        const g1 = await playOne(w, socks);
        expectPlain(g1.startDraw);
        const seen = [seatedPairing(g1.game)];
        expect(g1.game.lobbyOrigin.rotation.history).toHaveLength(1);

        // the lobby came back remembering game 1; the host turns it on
        const lobby2 = back(socks[0]);
        expect(lobby2.partnerHistory).toHaveLength(1);
        lobbyRotation.setRotatePartners(socks[0], w.io, { on: true });

        for (let n = 2; n <= 4; n++) {
            const g = await playOne(w, socks);
            // the draw shows the planned teams, marked rotate
            expect(g.startDraw).toMatchObject({ start: true, rotate: true });
            expect(g.startDraw.teams).toHaveLength(2);
            const planned = wirePairing(g.startDraw.teams);
            // seated as planned
            expect(seatedPairing(g.game)).toBe(planned);
            // the draw decides who deals first: seat 1 holds the highest card, and deals
            const drew = g.drew;
            expect(drew).toHaveLength(4);
            const top = drew.find((d) => drawBeats(d.card, drew.map((x) => x.card)) === 3);
            expect(g.game.seat(1).ownerUsername).toBe(top.username);
            expect(g.firstDealer).toBe(1);
            expect(g.lines.filter((l) => l.startsWith('Partners rotate: '))).toHaveLength(1);
            expect(g.lines.some((l) => l.startsWith('Partners this round'))).toBe(false);
            seen.push(planned);
            expect(back(socks[0]).rotatePartners).toBe(true);
        }
        expect(new Set(seen.slice(0, 3)).size).toBe(3);
        expect(seen[3]).toBe(seen[0]);
    });

    test('on from the start: the first game is a normal draw, the second rotates', async () => {
        const w = world();
        const socks = names(4).map((n) => w.user(n));
        lobbyOf(w, socks);
        lobbyRotation.setRotatePartners(socks[0], w.io, { on: true });
        const g1 = await playOne(w, socks);
        expectPlain(g1.startDraw);
        expect(g1.lines.some((l) => l.startsWith('Partners rotate'))).toBe(false);
        expect(back(socks[0]).rotatePartners).toBe(true);
        const g2 = await playOne(w, socks);
        expect(g2.startDraw.rotate).toBe(true);
        expect(wirePairing(g2.startDraw.teams)).not.toBe(seatedPairing(g1.game));
    });

    test('turned off: back to the normal draw (the history is still kept)', async () => {
        const w = world();
        const socks = names(4).map((n) => w.user(n));
        lobbyOf(w, socks);
        lobbyRotation.setRotatePartners(socks[0], w.io, { on: true });
        await playOne(w, socks);
        await playOne(w, socks);
        lobbyRotation.setRotatePartners(socks[0], w.io, { on: false });
        const g3 = await playOne(w, socks);
        expectPlain(g3.startDraw);
        expect(back(socks[0]).partnerHistory).toHaveLength(3);
        expect(back(socks[0]).rotatePartners).toBeUndefined();
    });

    test('a change of the four players resets it: the next game is a normal draw, then it rotates again', async () => {
        const w = world();
        const socks = names(5).map((n) => w.user(n));
        lobbyOf(w, socks.slice(0, 4));
        lobbyRotation.setRotatePartners(socks[0], w.io, { on: true });
        await playOne(w, socks.slice(0, 4));
        // the fourth player leaves, a fifth joins
        lobbyHandlers.leaveLobby(socks[3], w.io);
        mainRoomHandlers.joinMainRoom(socks[3], w.io);
        mainRoomHandlers.joinLobby(socks[4], w.io, { lobbyId: back(socks[0]).id });
        const table = [socks[0], socks[1], socks[2], socks[4]];
        const g2 = await playOne(w, table);
        expectPlain(g2.startDraw);
        expect(back(socks[0]).partnerHistory).toHaveLength(1);
        const g3 = await playOne(w, table);
        expect(g3.startDraw.rotate).toBe(true);
        expect(wirePairing(g3.startDraw.teams)).not.toBe(seatedPairing(g2.game));
    });

    test('bots count by their seat: two humans and two bots rotate across play again; a new bot resets', async () => {
        const w = world();
        const socks = names(2).map((n) => w.user(n));
        lobbyOf(w, socks, { bots: 2 });
        lobbyRotation.setRotatePartners(socks[0], w.io, { on: true });
        const g1 = await playOne(w, socks);
        const lobby2 = back(socks[0]);
        // the reopened bots keep their keys (new socket ids)
        const keys2 = lobby2.players.filter((p) => p.isBot).map((p) => lobbyRotation.botKey(lobby2, p.socketId));
        expect(keys2.sort()).toEqual([...g1.game.lobbyOrigin.rotation.botKeys.values()].sort());
        const g2 = await playOne(w, socks);
        expect(g2.startDraw.rotate).toBe(true);
        expect(g2.startDraw.teams.flat().filter((p) => p.isBot)).toHaveLength(2);
        expect(seatedPairing(g2.game)).not.toBe(seatedPairing(g1.game));
        // a bot removed and another added: another player, a normal draw
        const lobby3 = back(socks[0]);
        const bot = lobby3.players.find((p) => p.isBot);
        lobbyHandlers.removeBot(socks[0], w.io, { botSocketId: bot.socketId });
        lobbyHandlers.addBot(socks[0], w.io);
        const g3 = await playOne(w, socks);
        expectPlain(g3.startDraw);
    });

    test('a human without the cap tournamentPairings at the table: an ordinary draw (logged), the history still kept', async () => {
        const w = world();
        const socks = [w.user(`o${seq}a`), w.user(`o${seq}b`), w.user(`o${seq}c`), w.user(`o${seq}d`, 'old')];
        lobbyOf(w, socks);
        lobbyRotation.setRotatePartners(socks[0], w.io, { on: true });
        await playOne(w, socks);
        const g2 = await playOne(w, socks);
        expectPlain(g2.startDraw);
        expect(infoLogs.some((l) => l.msg === 'Rotate partners skipped' && l.meta.legacyHumans === 1)).toBe(true);
        expect(back(socks[0]).partnerHistory).toHaveLength(2);
        // the room is told why (review 2026-11-28: the switch read on over a casual draw)
        const why = `Partners don't rotate this game: o${seq}d's app needs a refresh.`;
        expect(g2.lines).toContain(why);
        expect(g2.game.gameLog.some((e) => e.message === why && e.type === 'system')).toBe(true);
        expect(g2.lines.some((l) => l.startsWith('Partners rotate'))).toBe(false);
        expect(g2.game.drawRotateSkipped).toBeNull();
        // with the option off nothing is said
        lobbyRotation.setRotatePartners(socks[0], w.io, { on: false });
        const g3 = await playOne(w, socks);
        expect(g3.lines.some((l) => l.startsWith("Partners don't rotate"))).toBe(false);
    });

    test('the skipped line names everyone holding it back', () => {
        expect(lobbyRotation.skippedLine(['Ed'])).toBe("Partners don't rotate this game: Ed's app needs a refresh.");
        expect(lobbyRotation.skippedLine(['Ed', 'Flo'])).toBe("Partners don't rotate this game: Ed and Flo need to refresh their apps.");
        expect(lobbyRotation.skippedLine(['Ed', 'Flo', 'Gus'])).toBe("Partners don't rotate this game: Ed, Flo and Gus need to refresh their apps.");
        expect(lobbyRotation.skippedLine([])).toBeNull();
        expect(lobbyRotation.skippedLine(null)).toBeNull();
    });

    test('the snapshot during a rotated draw carries draw.teams and draw.rotate', async () => {
        const w = world();
        const socks = names(4).map((n) => w.user(n));
        lobbyOf(w, socks);
        lobbyRotation.setRotatePartners(socks[0], w.io, { on: true });
        await playOne(w, socks);
        const { game, pending } = await startLobbyGame(w.io, socks);
        await advanceUntil(() => game.stage === Phase.DRAWING);
        const snap = game.getSnapshotV2(socks[1].id);
        expect(snap.draw.rotate).toBe(true);
        expect(snap.draw.teams).toHaveLength(2);
        expect(snap.draw.teams.every((t) => t.length === 2)).toBe(true);
        const draws = await toBidding(w.io, game, socks);
        expect(game.drawRotate).toBe(false);
        const after = game.getSnapshotV2(socks[1].id);
        expect(after.draw).toBeNull();
        const plays = await finishGame(w.io, game);
        await Promise.all([...pending, ...draws, ...plays]);
    });
});

describe('deploy survival', () => {
    test('the game codec keeps lobbyOrigin.rotation (option, history, bot keys); a doc without it restores off', async () => {
        const w = world();
        const socks = names(3).map((n) => w.user(n));
        lobbyOf(w, socks, { bots: 1 });
        lobbyRotation.setRotatePartners(socks[0], w.io, { on: true });
        const { game, pending } = await startLobbyGame(w.io, socks);
        const draws = await toBidding(w.io, game, socks);
        const doc = gameCodec.serialize(game);
        expect(doc.state.lobbyOrigin.rotation).toEqual({
            on: true,
            history: game.lobbyOrigin.rotation.history,
            botKeys: [...game.lobbyOrigin.rotation.botKeys],
        });
        expect(doc.state.lobbyOrigin.rotation.history).toHaveLength(1);
        const { game: restored } = gameCodec.hydrate(JSON.parse(JSON.stringify(doc)));
        expect(restored.lobbyOrigin.rotation.on).toBe(true);
        expect(restored.lobbyOrigin.rotation.history).toEqual(game.lobbyOrigin.rotation.history);
        expect([...restored.lobbyOrigin.rotation.botKeys]).toEqual([...game.lobbyOrigin.rotation.botKeys]);
        // a doc from the release before (no rotation): off, no history
        const old = JSON.parse(JSON.stringify(doc));
        delete old.state.lobbyOrigin.rotation;
        const { game: r2 } = gameCodec.hydrate(old);
        expect(r2.lobbyOrigin.rotation).toEqual({ on: false, history: [], botKeys: new Map() });
        const plays = await finishGame(w.io, game);
        await Promise.all([...pending, ...draws, ...plays]);
    });
});
