/**
 * The widget nudge (server/push/widgetPush.js) through the real handlers and
 * gameLifecycle.emitLobbiesUpdated, with a recording fake sender: what counts
 * as a change, one round per burst (3 s), at most one per 2 minutes with the
 * last state always sent, a list that is back to the last one sent sends
 * nothing, dead tokens deleted, off switches, shutdown, a database that is
 * down, and a wire that stays as it was. One run goes through the real APNs
 * sender against a local h2c fake (headers: senders.test.js).
 */

'use strict';

const { createMemoryDb } = require('../../testUtils/memoryDb');

const mockDb = { current: null };
jest.mock('../../database', () => ({
    getUsersCollection: () => mockDb.current?.users,
    getGameRecordsCollection: () => mockDb.current?.gameRecords,
    getReportsCollection: () => mockDb.current?.reports,
    getWidgetDevicesCollection: () => mockDb.current?.widgetDevices,
}));

const gameManager = require('../../game/GameManager');
const pacing = require('../../game/pacing');
const { emitLobbiesUpdated } = require('../../socket/gameLifecycle');
const mainRoomHandlers = require('../../socket/mainRoomHandlers');
const lobbyHandlers = require('../../socket/lobbyHandlers');
const lobbyPrivacy = require('../../socket/lobbyPrivacy');
const widgetPush = require('../widgetPush');
const newGamePush = require('../newGamePush');
const shutdown = require('../../utils/shutdown');
const { makeIo, makeSocket } = require('../../testUtils/gameDriver');
const { startLobbyGame, toBidding } = require('../../testUtils/playAgainDriver');
const { socketLogger, gameLogger, logger } = require('../../utils/logger');

const HEX = (c) => c.repeat(64);
const COALESCE = 3000;
const GAP = 2 * 60 * 1000;

const PACING_BEFORE = process.env.BAB_PACING;
beforeAll(() => { process.env.BAB_PACING = 'standard'; });
afterAll(() => {
    if (PACING_BEFORE === undefined) delete process.env.BAB_PACING;
    else process.env.BAB_PACING = PACING_BEFORE;
});

let log;
let io;
let sent;
let answer;
let n = 0;

const apns = {
    platform: 'apns',
    send: async (row, notification) => { sent.push({ at: Date.now(), token: row.token[0], notification }); return answer(row); },
    close() {}
};
const OK = { ok: true, status: 200, reason: null, remove: false };

function user(name) {
    const s = makeSocket(`wp-${name}-${++n}`, log, io);
    gameManager.registerUser(s.id, name);
    return s;
}
const lobbyOf = (s, data = {}) => {
    mainRoomHandlers.createLobby(s, io, data);
    return gameManager.getPlayerLobby(s.id);
};
const wait = (ms) => jest.advanceTimersByTimeAsync(ms);
/** Send what is pending, so a test starts from "the widgets know the lists". */
async function settled() {
    emitLobbiesUpdated(io);
    await wait(GAP);
    sent.length = 0;
}

beforeEach(async () => {
    jest.useFakeTimers({ now: new Date('2026-12-26T20:00:00Z') });
    for (const m of ['log', 'warn']) jest.spyOn(console, m).mockImplementation(() => {});
    log = [];
    io = makeIo(log);
    sent = [];
    answer = () => OK;
    mockDb.current = createMemoryDb();
    for (const [username, c, platform] of [['bob', '1', 'ios'], ['carol', '2', 'macos']]) {
        await mockDb.current.widgetDevices.insertOne({ username, platform, token: HEX(c), environment: 'production', createdAt: new Date(), updatedAt: new Date() });
    }
    delete process.env.WIDGET_PUSH;
    // (a lobby's own notification, newGamePush, has no device rows here)
    newGamePush._resetForTests();
    newGamePush._setSendersForTests({ apns });
    widgetPush._resetForTests();
    for (const l of [socketLogger, logger, gameLogger]) for (const m of ['info', 'debug', 'warn']) jest.spyOn(l, m).mockImplementation(() => {});
});

afterEach(() => {
    widgetPush._resetForTests();
    newGamePush._resetForTests();
    gameManager._resetForTests();
    jest.useRealTimers();
    jest.restoreAllMocks();
    delete process.env.WIDGET_PUSH;
});

describe('when a round goes out', () => {
    test('a new lobby: every widget once, 3 s later, saying only that there is something to read', async () => {
        await settled();
        expect(pacing().WIDGET_PUSH_COALESCE_MS).toBe(COALESCE);
        expect(pacing().WIDGET_PUSH_GAP_MS).toBe(GAP);
        const start = Date.now();
        lobbyOf(user('alice'));
        await wait(COALESCE - 1);
        expect(sent).toEqual([]);
        await wait(1);
        expect(sent).toEqual(['1', '2'].map((token) => ({ at: start + COALESCE, token, notification: { kind: 'widgets' } })));
    });

    test('a burst is one round; what comes later waits for the gap and is then sent as it is by then', async () => {
        await settled();
        const lobby = lobbyOf(user('alice'));
        await wait(1000);
        mainRoomHandlers.joinLobby(user('dave'), io, { lobbyId: lobby.id });
        await wait(1000);
        lobbyOf(user('erin'));
        await wait(1000);
        expect(sent).toHaveLength(2);
        const first = Date.now();
        for (let i = 0; i < 5; i++) {
            await wait(10000);
            mainRoomHandlers.joinLobby(user(`f${i}`), io, { lobbyId: lobby.id });
        }
        await wait(first + GAP - 1 - Date.now());
        expect(sent).toHaveLength(2);
        await wait(1);
        expect(sent).toHaveLength(4);
        expect(sent[3].at - first).toBe(GAP);
        await wait(10 * GAP);
        expect(sent).toHaveLength(4);
    });

    test('a list that is back to the last one sent when the round is due sends nothing', async () => {
        await settled();
        const alice = user('alice');
        lobbyOf(alice);
        await wait(1000);
        lobbyHandlers.leaveLobby(alice, io);
        expect(gameManager.lobbies.size).toBe(0);
        await wait(10 * GAP);
        expect(sent).toEqual([]);
        // and it does not hold back the next real one
        lobbyOf(alice);
        await wait(COALESCE);
        expect(sent).toHaveLength(2);
    });

    test('after a boot the first list change sends a round, even to an empty list (the widgets show the last process\'s lobbies)', async () => {
        emitLobbiesUpdated(io);
        await wait(COALESCE);
        expect(sent).toHaveLength(2);
        emitLobbiesUpdated(io);
        expect(widgetPush._isArmed()).toBe(false);
    });
});

describe('a widget that read the lists between two rounds', () => {
    /** The lists: as last sent, then a lobby `read` sees, then as last sent again. */
    async function thereAndBack(read) {
        await settled();
        const alice = user('alice');
        const bore = user('bore');
        lobbyOf(alice);
        await wait(COALESCE);
        expect(sent).toHaveLength(2);
        sent.length = 0;
        lobbyOf(bore);
        await wait(20000);
        read();
        lobbyHandlers.leaveLobby(bore, io);
        await wait(10000);
    }

    test('is nudged when the lists went back to the last ones sent; the others are not', async () => {
        await thereAndBack(() => widgetPush.listsRead(HEX('2')));
        await wait(GAP);
        expect(sent.map((s) => s.token)).toEqual(['2']);
        await wait(10 * GAP);
        expect(sent).toHaveLength(1);
        emitLobbiesUpdated(io);
        expect(widgetPush._isArmed()).toBe(false);
    });

    test('and is not when it has read them again by then', async () => {
        await thereAndBack(() => widgetPush.listsRead(HEX('2')));
        widgetPush.listsRead(HEX('2'));
        await wait(10 * GAP);
        expect(sent).toEqual([]);
    });

    test('a read arms nothing by itself, and never throws', async () => {
        widgetPush.listsRead(HEX('1'));
        expect(widgetPush._isArmed()).toBe(false);
        lobbyOf(user('alice'));
        jest.spyOn(require('../../game/widgetList'), 'signature').mockImplementationOnce(() => { throw new Error('boom'); });
        expect(() => widgetPush.listsRead(HEX('1'))).not.toThrow();
    });
});

describe('after a restart', () => {
    test('the first client sends one round, with nothing changed since the boot', async () => {
        widgetPush.firstClient();
        await wait(COALESCE);
        expect(sent).toHaveLength(2);
        await wait(10 * GAP);
        expect(sent).toHaveLength(2);
    });

    test('also when a round went out before it (the widgets may have read the old process then)', async () => {
        await settled();
        widgetPush.firstClient();
        await wait(COALESCE);
        expect(sent).toHaveLength(2);
    });

    test('nothing with the nudge off', () => {
        process.env.WIDGET_PUSH = 'false';
        widgetPush.firstClient();
        expect(widgetPush._isArmed()).toBe(false);
    });
});

describe('what counts as a change', () => {
    test('a game appearing and ending do; its scores, watchers and hand do not; nor does a lobby\'s or a tournament\'s name', async () => {
        const host = user('alice');
        const lobby = lobbyOf(host);
        for (let i = 0; i < 3; i++) await lobbyHandlers.addBot(host, io);
        await settled();
        lobby.name = 'Another name';
        emitLobbiesUpdated(io);
        expect(widgetPush._isArmed()).toBe(false);

        const { game } = await startLobbyGame(io, [host]);
        await toBidding(io, game, [host]);
        await settled();
        game.score = { team1: 50, team2: -20 };
        game.currentHand = 8;
        mainRoomHandlers.joinAsSpectator(user('watcher'), io, { gameId: game.gameId });
        emitLobbiesUpdated(io);
        expect(widgetPush._isArmed()).toBe(false);
        gameManager.abortGame(game.gameId, io);
        emitLobbiesUpdated(io);
        expect(widgetPush._isArmed()).toBe(true);
        await wait(COALESCE);
        expect(sent).toHaveLength(2);
    });

    test('a tournament\'s phase, round and cut do; its name, and one over leaving the list, do not', async () => {
        const { tournament: t } = gameManager.createTournament(user('alice').id, 'Cup');
        const changes = async (fields) => {
            Object.assign(t, fields);
            emitLobbiesUpdated(io);
            const armed = widgetPush._isArmed();
            await wait(GAP);
            return armed;
        };
        expect(await changes({})).toBe(true);
        expect(await changes({ name: 'Bowl' })).toBe(false);
        expect(await changes({ phase: 'round_active', currentRound: 1 })).toBe(true);
        expect(await changes({ currentRound: 2 })).toBe(true);
        expect(await changes({ phase: 'cut' })).toBe(true);
        expect(await changes({ phase: 'complete' })).toBe(true);
        gameManager.tournaments.delete(t.tournamentId);
        expect(await changes({})).toBe(false);
    });

    test('the demo game and a private lobby never do; a lobby made private is one that went away', async () => {
        const host = user('alice');
        const lobby = lobbyOf(host);
        await settled();
        lobbyPrivacy.setLobbyPrivate(host, io, { on: true });
        await wait(COALESCE);
        expect(sent).toHaveLength(2);
        await settled();
        mainRoomHandlers.joinLobby(user('dave'), io, { lobbyId: lobby.id });
        emitLobbiesUpdated(io);
        expect(widgetPush._isArmed()).toBe(false);
        gameManager.games.set('demo', { gameId: 'demo', isDemo: true, phase: 'playing' });
        expect(gameManager.isListedGame('demo')).toBe(true);
        expect(widgetPush.listsChanged()).toBe(false);
        gameManager.games.delete('demo');
    });
});

describe('sending', () => {
    test('a dead token\'s row is deleted; one info line with counts and reasons, no token and no name', async () => {
        answer = (row) => (row.token === HEX('1') ? { ok: false, status: 410, reason: 'Unregistered', remove: true } : OK);
        const child = [];
        logger.info.mockImplementation((...args) => child.push(args));
        lobbyOf(user('alice'));
        const out = await widgetPush._round();
        expect(out).toEqual({ devices: 2, sent: 1, failed: 1, removed: 1 });
        expect(mockDb.current.widgetDevices.all().map((r) => r.username)).toEqual(['carol']);
        expect(child).toContainEqual(['Widget update sent', { devices: 2, sent: 1, failed: 1, removed: 1, reasons: ['ios 410 Unregistered'] }]);
        for (const line of child) expect(JSON.stringify(line)).not.toMatch(/1111|2222|bob|carol/);
    });

    test('through the real APNs sender: one request per widget, a 410 deletes the row', async () => {
        jest.useRealTimers();
        const crypto = require('crypto');
        const http2 = require('http2');
        const { createApnsSender } = require('../apns');
        const { privateKey } = crypto.generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
        const seen = [];
        const server = http2.createServer();
        server.on('stream', (stream, headers) => {
            const chunks = [];
            stream.on('data', (c) => chunks.push(c));
            stream.on('end', () => {
                seen.push([headers[':path'].slice(-1), headers['apns-push-type'], Buffer.concat(chunks).toString('utf8')]);
                const dead = headers[':path'].endsWith(HEX('2'));
                stream.respond({ ':status': dead ? 410 : 200 });
                stream.end(dead ? JSON.stringify({ reason: 'Unregistered' }) : undefined);
            });
        });
        await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
        const origin = `http://127.0.0.1:${server.address().port}`;
        const sender = createApnsSender({ key: privateKey, keyId: 'K', teamId: 'T', topic: 'com.bab-online.BABOnline', origins: { production: origin, sandbox: origin } });
        newGamePush._setSendersForTests({ apns: sender });
        try {
            expect(await widgetPush._round()).toEqual({ devices: 2, sent: 1, failed: 1, removed: 1 });
            const body = '{"aps":{"content-changed":true}}';
            expect(seen.sort()).toEqual([['1', 'widgets', body], ['2', 'widgets', body]]);
            expect(mockDb.current.widgetDevices.all().map((r) => r.username)).toEqual(['bob']);
        } finally {
            sender.close();
            await new Promise((resolve) => server.close(resolve));
        }
    });

    const TIMEOUT = { ok: false, status: 0, reason: 'timeout', remove: false };

    test.each([
        ['no answer', TIMEOUT],
        ['429', { ok: false, status: 429, reason: 'TooManyRequests', remove: false }],
        ['503', { ok: false, status: 503, reason: 'ServiceUnavailable', remove: false }],
    ])('a send that got %s is tried again after the gap, for that widget only', async (_what, failure) => {
        answer = (row) => (row.token === HEX('1') ? failure : OK);
        lobbyOf(user('alice'));
        await wait(COALESCE);
        expect(sent.map((s) => s.token)).toEqual(['1', '2']);
        answer = () => OK;
        await wait(GAP - 1);
        expect(sent).toHaveLength(2);
        await wait(1);
        expect(sent.map((s) => s.token)).toEqual(['1', '2', '1']);
        await wait(10 * GAP);
        expect(sent).toHaveLength(3);
    });

    test('a refusal that trying again cannot change is not tried again', async () => {
        answer = () => ({ ok: false, status: 403, reason: 'InvalidProviderToken', remove: false });
        lobbyOf(user('alice'));
        await wait(10 * GAP);
        expect(sent).toHaveLength(2);
    });

    test('an APNs that stays down is given up on until the lists change; then every widget gets its tries again', async () => {
        answer = () => TIMEOUT;
        lobbyOf(user('alice'));
        await wait(20 * GAP);
        const tries = 1 + widgetPush.MAX_RETRIES;
        expect(sent).toHaveLength(2 * tries);
        expect(widgetPush._isArmed()).toBe(false);
        lobbyOf(user('bea'));
        await wait(20 * GAP);
        expect(sent).toHaveLength(4 * tries);
    });

    test('a list change while a retry waits goes to every widget', async () => {
        answer = (row) => (row.token === HEX('1') ? TIMEOUT : OK);
        lobbyOf(user('alice'));
        await wait(COALESCE);
        answer = () => OK;
        sent.length = 0;
        lobbyOf(user('bea'));
        await wait(10 * GAP);
        expect(sent.map((s) => s.token)).toEqual(['1', '2']);
    });

    test('a database that is down: tried again after the gap, until it is sent', async () => {
        const db = mockDb.current;
        mockDb.current = null;
        lobbyOf(user('alice'));
        await wait(COALESCE);
        expect(sent).toEqual([]);
        mockDb.current = db;
        jest.spyOn(db.widgetDevices, 'find').mockImplementationOnce(() => { throw new Error('down'); });
        await wait(GAP);
        expect(sent).toEqual([]);
        await wait(GAP);
        expect(sent).toHaveLength(2);
        await wait(10 * GAP);
        expect(sent).toHaveLength(2);
    });
});

describe('off', () => {
    test.each(['false', 'off', '0', 'no', 'disabled', ' OFF '])('WIDGET_PUSH=%j arms nothing', async (value) => {
        process.env.WIDGET_PUSH = value;
        lobbyOf(user('alice'));
        expect(widgetPush._isArmed()).toBe(false);
        await wait(GAP);
        expect(sent).toEqual([]);
    });

    test('NEW_GAME_PUSH does not turn it off, and it is read again when the round is due', async () => {
        process.env.NEW_GAME_PUSH = 'false';
        lobbyOf(user('alice'));
        delete process.env.NEW_GAME_PUSH;
        expect(widgetPush._isArmed()).toBe(true);
        process.env.WIDGET_PUSH = 'false';
        await wait(GAP);
        expect(sent).toEqual([]);
    });

    test('without APNs credentials nothing is armed', () => {
        newGamePush._setSendersForTests({ apns: null, fcm: apns });
        lobbyOf(user('alice'));
        expect(widgetPush._isArmed()).toBe(false);
    });

    test('nothing during a shutdown: not armed, not sent when due, not after the rows were read', async () => {
        const down = jest.spyOn(shutdown, 'isShuttingDown').mockReturnValue(true);
        lobbyOf(user('alice'));
        expect(widgetPush._isArmed()).toBe(false);
        down.mockReturnValue(false);
        emitLobbiesUpdated(io);
        expect(widgetPush._isArmed()).toBe(true);
        down.mockReturnValue(true);
        await wait(COALESCE);
        expect(sent).toEqual([]);
        down.mockReturnValue(false);
        const find = mockDb.current.widgetDevices.find.bind(mockDb.current.widgetDevices);
        jest.spyOn(mockDb.current.widgetDevices, 'find').mockImplementation((...args) => { down.mockReturnValue(true); return find(...args); });
        expect(await widgetPush._round()).toEqual({ skipped: 'off' });
        expect(sent).toEqual([]);
    });

    test('the boot line says whether it is on and why it cannot send, never a key', () => {
        const info = jest.fn();
        const keep = [process.env.APNS_KEY, process.env.APNS_KEY_ID];
        delete process.env.APNS_KEY;
        delete process.env.APNS_KEY_ID;
        try {
            widgetPush.logStatus({ info });
            process.env.WIDGET_PUSH = 'off';
            process.env.APNS_KEY = require('crypto').generateKeyPairSync('ec', { namedCurve: 'prime256v1' }).privateKey.export({ type: 'pkcs8', format: 'pem' });
            process.env.APNS_KEY_ID = 'K';
            widgetPush.logStatus({ info });
        } finally {
            for (const [i, name] of ['APNS_KEY', 'APNS_KEY_ID'].entries()) {
                if (keep[i] === undefined) delete process.env[name];
                else process.env[name] = keep[i];
            }
        }
        expect(info.mock.calls).toEqual([
            ['Widget updates', { sending: true, apns: 'off: no APNS_KEY / APNS_KEY_ID; widgets refresh on their own schedule' }],
            ['Widget updates', { sending: false, apns: 'configured' }],
        ]);
    });
});

describe('the hook', () => {
    test('emitLobbiesUpdated sends the same events with the nudge on, off and failing', () => {
        const alice = user('alice');
        mainRoomHandlers.joinMainRoom(user('dave'), io);
        lobbyOf(alice);
        const emits = () => {
            log.length = 0;
            emitLobbiesUpdated(io);
            return JSON.stringify(log.map(({ to, event, data }) => ({ to, event, data })));
        };
        const on = emits();
        expect(on).toContain('lobbiesUpdated');
        widgetPush._resetForTests();
        process.env.WIDGET_PUSH = 'false';
        expect(emits()).toBe(on);
        delete process.env.WIDGET_PUSH;
        jest.spyOn(newGamePush, 'senders').mockImplementation(() => { throw new Error('boom'); });
        expect(emits()).toBe(on);
        expect(widgetPush._isArmed()).toBe(false);
    });

    test('a pending round never keeps the process alive', () => {
        jest.useRealTimers();
        const spy = jest.spyOn(global, 'setTimeout');
        lobbyOf(user('alice'));
        const timers = spy.mock.results.map((r) => r.value).filter((t) => t?._idleTimeout === COALESCE);
        expect(timers).toHaveLength(1);
        expect(timers[0].hasRef()).toBe(false);
    });
});
