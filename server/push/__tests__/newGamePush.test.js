/**
 * Game notifications: the rules of server/push/newGamePush.js, through the
 * real createLobby handler (mainRoomHandlers) with recording fake senders:
 * sent at once (the next timer tick, never inside createLobby), the 5 min
 * gap per player, online players skipped, a lobby gone / private / full /
 * started / left by its host at send time (only a change in createLobby's
 * own run, or a burst in the same tick, can still stop one), demo
 * lobbies, blocks both ways, the Get Your Bid cap, the host and members
 * excluded, the kill switch, no credentials, dead tokens deleted.
 */

'use strict';

const { createMemoryDb } = require('../../testUtils/memoryDb');

const mockDb = { current: null };
jest.mock('../../database', () => ({
    getUsersCollection: () => mockDb.current?.users,
    getGameRecordsCollection: () => mockDb.current?.gameRecords,
    getReportsCollection: () => mockDb.current?.reports,
    getPasswordResetsCollection: () => mockDb.current?.passwordResets,
    getAdminAuditCollection: () => mockDb.current?.adminAudit,
    getTournamentRecordsCollection: () => mockDb.current?.tournamentRecords,
    getPushDevicesCollection: () => mockDb.current?.pushDevices,
}));

const gameManager = require('../../game/GameManager');
const pacing = require('../../game/pacing');
const mainRoomHandlers = require('../../socket/mainRoomHandlers');
const clientInfo = require('../../socket/clientInfo');
const newGamePush = require('../newGamePush');
const { makeIo, makeSocket } = require('../../testUtils/gameDriver');
const { socketLogger, logger, gameLogger, createModuleLogger } = require('../../utils/logger');

const HEX = (c) => c.repeat(64);
const DELAY = 0;
const GAP = 5 * 60 * 1000;

let log;
let io;
let sent;
let apns;
let fcm;

function fakeSender(platform, answer = () => ({ ok: true, status: 200, reason: null, remove: false })) {
    return {
        platform,
        send: jest.fn(async (device, notification) => {
            sent.push({ platform, username: device.username, token: device.token, environment: device.environment, ...notification });
            return answer(device);
        }),
        close: jest.fn()
    };
}

/** A signed-in socket of `username` (the newGamePush cap and, optionally, getYourBid). */
let socketCount = 0;
function signIn(username, { gyb = false } = {}) {
    // a fresh id each time (clientHello has a per-socket rate limit)
    const s = makeSocket(`s-${username}-${++socketCount}`, log, io);
    gameManager.registerUser(s.id, username);
    clientInfo.handle(s, io, { client: 'ios', version: '1.2.14', caps: ['casualSpectators', 'newGamePush', ...(gyb ? ['getYourBid'] : [])] });
    return s;
}

/** A signed-out account with a device (the app is closed). */
async function device(username, { platform = 'ios', token = HEX(username[0]), environment = 'production', caps = ['newGamePush'], blockedUsers = [] } = {}) {
    if (!(await mockDb.current.users.findOne({ username }))) await mockDb.current.users.insertOne({ username, blockedUsers });
    await mockDb.current.pushDevices.insertOne({ username, platform, token, environment, caps, createdAt: new Date(), updatedAt: new Date() });
}

function createLobby(socket, data = {}) {
    mainRoomHandlers.createLobby(socket, io, data);
    return gameManager.getLobbyById(gameManager.playerLobbies.get(socket.id));
}

/** Run the pending decision (the next timer tick) and let its awaits settle. */
async function fire(ms = DELAY) {
    await jest.advanceTimersByTimeAsync(ms);
    for (let i = 0; i < 20; i++) await Promise.resolve();
}

beforeEach(async () => {
    jest.useFakeTimers({ now: new Date('2026-12-17T20:00:00Z') });
    log = [];
    io = makeIo(log);
    sent = [];
    mockDb.current = createMemoryDb();
    await mockDb.current.users.insertOne({ username: 'alice', blockedUsers: [] });
    apns = fakeSender('apns');
    fcm = fakeSender('fcm');
    newGamePush._resetForTests();
    newGamePush._setSendersForTests({ apns, fcm });
    delete process.env.NEW_GAME_PUSH;
    for (const l of [socketLogger, logger, gameLogger]) for (const m of ['info', 'debug', 'warn']) jest.spyOn(l, m).mockImplementation(() => {});
});

afterEach(() => {
    newGamePush._resetForTests();
    gameManager._resetForTests();
    jest.useRealTimers();
    jest.restoreAllMocks();
    delete process.env.NEW_GAME_PUSH;
});

describe('the decision right after createLobby', () => {
    test('a signed-out player with a device gets one "<host> is starting a game!" with the lobby id at once: the next timer tick, never inside createLobby', async () => {
        await device('bob');
        const alice = signIn('alice');
        const lobby = createLobby(alice);
        expect(lobby).toBeTruthy();
        expect(pacing().NEW_GAME_PUSH_DELAY_MS).toBe(DELAY);
        // createLobby's own run sends nothing (its emits come first)
        expect(newGamePush._pending.size).toBe(1);
        for (let i = 0; i < 20; i++) await Promise.resolve();
        expect(sent).toEqual([]);
        await fire();
        expect(sent).toEqual([{ platform: 'apns', username: 'bob', token: HEX('b'), environment: 'production', body: 'alice is starting a game!', lobbyId: lobby.id, host: 'alice' }]);
    });

    test('createLobby\'s own emits are unchanged (lobbyCreated, lobbiesUpdated; nothing about push)', async () => {
        await device('bob');
        const alice = signIn('alice');
        createLobby(alice);
        await fire();
        const names = log.map((l) => l.event);
        expect(names).toContain('lobbyCreated');
        expect(names.some((n) => /push/i.test(n))).toBe(false);
    });

    test('every platform: ios and macos through APNs (sandbox kept), android through FCM; each device of a player', async () => {
        await device('bob', { platform: 'ios', token: HEX('1') });
        await device('bob', { platform: 'macos', token: HEX('2'), environment: 'sandbox' });
        await device('carol', { platform: 'android', token: 'fcm-token-carol', environment: null });
        createLobby(signIn('alice'));
        await fire();
        expect(sent.map((s) => [s.platform, s.username, s.environment]).sort()).toEqual([
            ['apns', 'bob', 'production'], ['apns', 'bob', 'sandbox'], ['fcm', 'carol', null]
        ].sort());
    });

    test('never to the host (her own other device) nor to someone already in the lobby', async () => {
        await device('alice', { token: HEX('a') });
        await device('dave');
        await device('bob');
        const alice = signIn('alice');
        const lobby = createLobby(alice);
        // dave joins and then drops: his seat is held (grace), he is offline
        const dave = signIn('dave');
        mainRoomHandlers.joinLobby(dave, io, { lobbyId: lobby.id });
        gameManager.removeUserSocket(dave.id);
        io.sockets.sockets.delete(dave.id);
        await fire();
        expect(sent.map((s) => s.username)).toEqual(['bob']);
    });
});

describe('who is skipped', () => {
    test('a player who is in the app (a connected signed-in socket) gets nothing; one whose socket closed does', async () => {
        await device('bob');
        await device('carol');
        signIn('bob');
        const carol = signIn('carol');
        // carol's socket closed (currentUsers keeps nothing for her after a
        // disconnect; a stale entry with a dead socket is not online either)
        io.sockets.sockets.delete(carol.id);
        createLobby(signIn('alice'));
        await fire();
        expect(sent.map((s) => s.username)).toEqual(['carol']);
    });

    test('at most one per player per 5 minutes (two lobbies, then a third after the gap)', async () => {
        await device('bob');
        await device('carol');
        const alice = signIn('alice');
        createLobby(alice);
        await fire();
        expect(sent.map((s) => s.username).sort()).toEqual(['bob', 'carol']);
        mainRoomHandlers.joinMainRoom(alice, io);
        // a second host 1 minute later: bob and carol were told already
        await fire(60 * 1000);
        await mockDb.current.users.insertOne({ username: 'erin', blockedUsers: [] });
        const erin = signIn('erin');
        createLobby(erin);
        await fire();
        expect(sent).toHaveLength(2);
        // after the gap they are told again
        mainRoomHandlers.joinMainRoom(erin, io);
        await fire(GAP);
        createLobby(erin);
        await fire();
        expect(sent.map((s) => s.username).sort()).toEqual(['bob', 'bob', 'carol', 'carol']);
        expect(sent.slice(2).every((s) => s.body === 'erin is starting a game!')).toBe(true);
    });

    test('blocks in either direction: the host blocked bob, carol blocked the host; dave gets it', async () => {
        await mockDb.current.users.updateOne({ username: 'alice' }, { $set: { blockedUsers: ['bob'] } });
        await device('bob');
        await device('carol', { blockedUsers: ['alice'] });
        await device('dave');
        createLobby(signIn('alice'));
        await fire();
        expect(sent.map((s) => s.username)).toEqual(['dave']);
    });

    test('an account that is gone or a tombstone gets nothing (a leftover row)', async () => {
        await mockDb.current.pushDevices.insertOne({ username: 'ghost', platform: 'ios', token: HEX('9'), caps: [] });
        await mockDb.current.users.insertOne({ username: 'merged', mergedInto: 'bob' });
        await mockDb.current.pushDevices.insertOne({ username: 'merged', platform: 'ios', token: HEX('8'), caps: [] });
        await device('bob');
        createLobby(signIn('alice'));
        await fire();
        expect(sent.map((s) => s.username)).toEqual(['bob']);
    });

    test('a Get Your Bid lobby goes only to devices that registered with the getYourBid cap', async () => {
        await device('bob', { caps: ['newGamePush', 'getYourBid'], token: HEX('1') });
        await device('bob', { caps: ['newGamePush'], token: HEX('2') });
        await device('carol', { caps: ['newGamePush'] });
        const alice = signIn('alice', { gyb: true });
        const lobby = createLobby(alice, { mode: 'gyb' });
        expect(lobby.mode).toBe('gyb');
        await fire();
        expect(sent.map((s) => [s.username, s.token])).toEqual([['bob', HEX('1')]]);
    });
});

describe('the lobby at send time', () => {
    beforeEach(async () => {
        await device('bob');
    });

    test('gone: the host left before the decision', async () => {
        const alice = signIn('alice');
        createLobby(alice);
        mainRoomHandlers.joinMainRoom(alice, io);
        await fire();
        expect(sent).toEqual([]);
    });

    test('private: the host made it private before the decision', async () => {
        const alice = signIn('alice');
        const lobby = createLobby(alice);
        lobby.private = true;
        await fire();
        expect(sent).toEqual([]);
    });

    test('full: every seat taken (bots count)', async () => {
        const alice = signIn('alice');
        const lobby = createLobby(alice);
        for (let i = 0; i < 3; i++) lobby.players.push({ socketId: `bot:x${i}`, username: `🤖 Bot${i}`, isBot: true, ready: true });
        await fire();
        expect(sent).toEqual([]);
    });

    test('a host who fills the lobby with bots and starts right after still told people (no wait: owner 2026-12-18)', async () => {
        const alice = signIn('alice');
        const lobby = createLobby(alice);
        await fire();
        for (let i = 0; i < 3; i++) lobby.players.push({ socketId: `bot:x${i}`, username: `🤖 Bot${i}`, isBot: true, ready: true });
        gameManager.lobbies.delete(lobby.id);
        await fire(60 * 1000);
        expect(sent.map((s) => s.username)).toEqual(['bob']);
    });

    test('three of four seats taken still sends (an open seat)', async () => {
        const alice = signIn('alice');
        const lobby = createLobby(alice);
        for (let i = 0; i < 2; i++) lobby.players.push({ socketId: `bot:x${i}`, username: `🤖 Bot${i}`, isBot: true, ready: true });
        await fire();
        expect(sent.map((s) => s.username)).toEqual(['bob']);
    });

    test('started: a started game deletes the lobby (startGameFromLobby)', async () => {
        const alice = signIn('alice');
        const lobby = createLobby(alice);
        gameManager.lobbies.delete(lobby.id);
        await fire();
        expect(sent).toEqual([]);
    });

    test('the App Review account (AMBIENT_CHAT_USERS, default test1) notifies nobody', async () => {
        const reviewer = signIn('Test1');
        expect(createLobby(reviewer)).toBeTruthy();
        expect(newGamePush._pending.size).toBe(0);
        await fire();
        expect(sent).toEqual([]);

        createLobby(signIn('alice'));
        await fire();
        expect(sent.map((n) => [n.username, n.host])).toEqual([['bob', 'alice']]);
    });

    test('a demo lobby and a bot persona host never arm anything', async () => {
        expect(newGamePush.lobbyCreated(io, { id: 'demo-1', createdBy: 'alice', isDemo: true, players: [] })).toBe(false);
        expect(newGamePush.lobbyCreated(io, { id: 'demo-2', createdBy: '🤖 Mary', players: [] })).toBe(false);
        expect(newGamePush._pending.size).toBe(0);
    });
});

describe('switches and credentials', () => {
    beforeEach(async () => {
        await device('bob');
    });

    test('NEW_GAME_PUSH=false arms nothing, and turning it off before the decision stops a pending one', async () => {
        process.env.NEW_GAME_PUSH = 'false';
        createLobby(signIn('alice'));
        expect(newGamePush._pending.size).toBe(0);
        await fire();
        expect(sent).toEqual([]);

        delete process.env.NEW_GAME_PUSH;
        const erin = signIn('erin');
        createLobby(erin);
        expect(newGamePush._pending.size).toBe(1);
        process.env.NEW_GAME_PUSH = 'off';
        await fire();
        expect(sent).toEqual([]);
    });

    test('no APNs and no FCM credentials: nothing is armed, nothing sent', async () => {
        newGamePush._resetForTests();
        newGamePush._setSendersForTests(null);
        createLobby(signIn('alice'));
        expect(newGamePush._pending.size).toBe(0);
        await fire();
        expect(sent).toEqual([]);
    });

    test('only FCM configured: an Apple device is skipped (and its player not charged the gap), Android still gets it', async () => {
        await device('carol', { platform: 'android', token: 'fcm-token-carol' });
        newGamePush._resetForTests();
        newGamePush._setSendersForTests({ fcm });
        createLobby(signIn('alice'));
        await fire();
        expect(sent.map((s) => [s.platform, s.username])).toEqual([['fcm', 'carol']]);
        expect(newGamePush._lastSent.has('bob')).toBe(false);
    });

    test('with no environment credentials the real senders are null and logStatus says so once', () => {
        newGamePush._resetForTests();
        for (const k of ['APNS_KEY', 'APNS_KEY_ID', 'FCM_SERVICE_ACCOUNT']) expect(process.env[k]).toBeUndefined();
        expect(newGamePush.senders()).toEqual({ apns: null, fcm: null });
        const lines = [];
        newGamePush.logStatus({ info: (m, meta) => lines.push([m, meta]), warn: (m) => lines.push([m]) });
        expect(lines).toEqual([['Game notifications', {
            sending: true,
            apns: 'off: no APNS_KEY / APNS_KEY_ID; iOS and Mac devices get none',
            fcm: 'off: no FCM_SERVICE_ACCOUNT; Android devices get none'
        }]]);
        expect(createModuleLogger).toBeDefined();
    });
});

describe('dead tokens', () => {
    test('a token the service calls dead is deleted; the others stay', async () => {
        await device('bob', { token: HEX('1') });
        await device('carol', { token: HEX('2') });
        newGamePush._setSendersForTests({
            apns: fakeSender('apns', (d) => (d.token === HEX('1') ? { ok: false, status: 410, reason: 'Unregistered', remove: true } : { ok: true, status: 200, remove: false }))
        });
        createLobby(signIn('alice'));
        await fire();
        expect(sent).toHaveLength(2);
        expect((await mockDb.current.pushDevices.find({}).toArray()).map((r) => r.username)).toEqual(['carol']);
    });
});

describe('end to end with the real APNs sender (local h2c fake)', () => {
    test('one request per device; a 410 answer deletes that row', async () => {
        jest.useRealTimers();
        const crypto = require('crypto');
        const http2 = require('http2');
        const { createApnsSender } = require('../apns');
        const { privateKey } = crypto.generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
        const paths = [];
        const server = http2.createServer();
        server.on('stream', (stream, headers) => {
            paths.push(headers[':path']);
            stream.on('data', () => {});
            stream.on('end', () => {
                const dead = headers[':path'].endsWith(HEX('1'));
                stream.respond({ ':status': dead ? 410 : 200 });
                stream.end(dead ? JSON.stringify({ reason: 'Unregistered', timestamp: 1 }) : undefined);
            });
        });
        await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
        const origin = `http://127.0.0.1:${server.address().port}`;
        const sender = createApnsSender({ key: privateKey, keyId: 'K', teamId: 'T', topic: 'com.bab-online.BABOnline', origins: { production: origin, sandbox: origin } });
        newGamePush._setSendersForTests({ apns: sender });
        try {
            await device('bob', { token: HEX('1') });
            await device('carol', { token: HEX('2') });
            const alice = signIn('alice');
            mainRoomHandlers.createLobby(alice, io, {});
            const lobby = gameManager.getLobbyById(gameManager.playerLobbies.get(alice.id));
            for (const t of newGamePush._pending.values()) clearTimeout(t);
            newGamePush._pending.clear();
            const out = await newGamePush.sendForLobby(io, lobby.id, lobby, 'alice');
            expect(out).toEqual({ recipients: expect.arrayContaining(['bob', 'carol']), sent: 1, failed: 1, removed: 1 });
            expect(paths.sort()).toEqual([`/3/device/${HEX('1')}`, `/3/device/${HEX('2')}`]);
            expect((await mockDb.current.pushDevices.find({}).toArray()).map((r) => r.username)).toEqual(['carol']);
        } finally {
            sender.close();
            await new Promise((resolve) => server.close(resolve));
        }
    });
});

describe('shutdown and scale', () => {
    test('a lobby whose decision comes during a graceful shutdown sends nothing (lobbies do not survive a deploy)', async () => {
        await device('bob');
        createLobby(signIn('alice'));
        jest.spyOn(require('../../utils/shutdown'), 'isShuttingDown').mockReturnValue(true);
        await fire();
        expect(sent).toEqual([]);
    });

    test('a shutdown that begins during the database reads stops the send too', async () => {
        await device('bob');
        const alice = signIn('alice');
        const lobby = createLobby(alice);
        for (const t of newGamePush._pending.values()) clearTimeout(t);
        newGamePush._pending.clear();
        const shutdown = require('../../utils/shutdown');
        const find = mockDb.current.users.find.bind(mockDb.current.users);
        jest.spyOn(mockDb.current.users, 'find').mockImplementation((...args) => {
            jest.spyOn(shutdown, 'isShuttingDown').mockReturnValue(true);
            return find(...args);
        });
        expect(await newGamePush.sendForLobby(io, lobby.id, lobby, 'alice')).toEqual({ skipped: 'shutdown' });
        expect(sent).toEqual([]);
        expect(newGamePush._lastSent.size).toBe(0);
    });

    test('the device query leaves out the host, members, online players and those inside the gap, and reads only the send fields', async () => {
        for (const name of ['bob', 'carol', 'dave', 'erin']) await device(name);
        signIn('carol'); // online
        newGamePush._lastSent.set('dave', Date.now()); // told a moment ago
        const alice = signIn('alice');
        const bob = signIn('bob');
        const lobby = createLobby(alice);
        // bob joined and dropped: a member, offline
        mainRoomHandlers.joinLobby(bob, io, { lobbyId: lobby.id });
        gameManager.removeUserSocket(bob.id);
        io.sockets.sockets.delete(bob.id);
        const find = jest.spyOn(mockDb.current.pushDevices, 'find');
        await fire();
        expect(find).toHaveBeenCalledTimes(1);
        const [filter, options] = find.mock.calls[0];
        expect(new Set(filter.username.$nin)).toEqual(new Set(['alice', 'bob', 'carol', 'dave']));
        expect(options.projection).toEqual({ _id: 0, username: 1, platform: 1, token: 1, environment: 1, caps: 1 });
        expect(sent.map((s) => s.username)).toEqual(['erin']);
    });

    test('sends go out at most 20 at a time, and every device still gets one', async () => {
        jest.useRealTimers();
        const names = Array.from({ length: 45 }, (_, i) => `p${String(i).padStart(2, '0')}`);
        for (const [i, name] of names.entries()) await device(name, { token: i.toString(16).padStart(64, '0') });
        let inFlight = 0;
        let most = 0;
        newGamePush._setSendersForTests({
            apns: {
                platform: 'apns',
                close() {},
                async send(d) {
                    inFlight++;
                    most = Math.max(most, inFlight);
                    await new Promise((resolve) => setTimeout(resolve, 2));
                    inFlight--;
                    sent.push(d.username);
                    return { ok: true, status: 200, reason: null, remove: false };
                }
            }
        });
        const alice = signIn('alice');
        const lobby = createLobby(alice);
        for (const t of newGamePush._pending.values()) clearTimeout(t);
        newGamePush._pending.clear();
        const out = await newGamePush.sendForLobby(io, lobby.id, lobby, 'alice');
        expect(newGamePush.SEND_CONCURRENCY).toBe(20);
        expect(most).toBe(20);
        expect(out).toMatchObject({ sent: 45, failed: 0 });
        expect([...sent].sort()).toEqual(names);
    });
});
