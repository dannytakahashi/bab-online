/**
 * c2s setPushDevice -> s2c pushDevice (server/socket/pushHandlers.js) over
 * the pushDevices rows (server/push/devices.js): validation, sign-in, the
 * upsert, a token moving between accounts, on:false deleting only this
 * account's row, the stored caps / build / environment, the per-account
 * cap, and a missing or failing database.
 */

'use strict';

const { createMemoryDb } = require('../../testUtils/memoryDb');

const mockDb = { current: null };
jest.mock('../../database', () => ({
    getUsersCollection: () => mockDb.current?.users,
    getPushDevicesCollection: () => mockDb.current?.pushDevices,
}));

const gameManager = require('../../game/GameManager');
const clientInfo = require('../clientInfo');
const { setPushDevice } = require('../pushHandlers');
const devices = require('../../push/devices');
const { makeIo, makeSocket, events } = require('../../testUtils/gameDriver');
const { socketLogger } = require('../../utils/logger');

const TOKEN = '0123456789abcdef'.repeat(4);
let log;
let io;
let n = 0;

function socketOf(username, caps = ['newGamePush']) {
    const s = makeSocket(`p-${++n}`, log, io);
    if (username) gameManager.registerUser(s.id, username);
    clientInfo.handle(s, io, { client: 'ios', version: '1.2.14', build: '85', caps });
    return s;
}

const acks = (s) => events(log, 'pushDevice').filter((l) => l.to === `self:${s.id}`).map((l) => l.data);
const rows = async () => (await mockDb.current.pushDevices.find({}).toArray())
    .map(({ username, platform, token, environment }) => ({ username, platform, token, environment }));

beforeEach(() => {
    log = [];
    io = makeIo(log);
    mockDb.current = createMemoryDb();
    for (const m of ['info', 'warn', 'debug']) jest.spyOn(socketLogger, m).mockImplementation(() => {});
});

afterEach(() => {
    gameManager._resetForTests();
    jest.restoreAllMocks();
});

test('on: true stores the device with the socket\'s caps and build; the ack goes to the sender only', async () => {
    const alice = socketOf('alice', ['newGamePush', 'getYourBid', 'bogusCap']);
    const other = socketOf('bob');
    await setPushDevice(alice, io, { platform: 'ios', token: TOKEN, environment: 'sandbox', on: true });
    expect(acks(alice)).toEqual([{ on: true }]);
    expect(acks(other)).toEqual([]);
    const [row] = await mockDb.current.pushDevices.find({}).toArray();
    expect(row).toMatchObject({ username: 'alice', platform: 'ios', token: TOKEN, environment: 'sandbox', build: '85', client: 'ios', caps: ['newGamePush', 'getYourBid'] });
    expect(row.createdAt).toBeInstanceOf(Date);
    expect(row.updatedAt).toBeInstanceOf(Date);
});

test('an Apple token is kept lowercase (one row however it is spelled); a missing environment is production; android has none', async () => {
    const alice = socketOf('alice');
    await setPushDevice(alice, io, { platform: 'macos', token: TOKEN.toUpperCase(), on: true });
    await setPushDevice(alice, io, { platform: 'macos', token: TOKEN, on: true });
    await setPushDevice(alice, io, { platform: 'android', token: 'Fcm:Token_Mixed-Case', environment: 'sandbox', on: true });
    expect(await rows()).toEqual([
        { username: 'alice', platform: 'macos', token: TOKEN, environment: 'production' },
        { username: 'alice', platform: 'android', token: 'Fcm:Token_Mixed-Case', environment: null },
    ]);
});

test('a token registered by another account moves to it (a token belongs to one username)', async () => {
    await setPushDevice(socketOf('alice'), io, { platform: 'ios', token: TOKEN, on: true });
    const bob = socketOf('bob');
    await setPushDevice(bob, io, { platform: 'ios', token: TOKEN, on: true });
    expect(acks(bob)).toEqual([{ on: true }]);
    expect(await rows()).toEqual([{ username: 'bob', platform: 'ios', token: TOKEN, environment: 'production' }]);
});

test('on: false deletes the row only when it is this account\'s, and always answers {on: false}', async () => {
    const alice = socketOf('alice');
    const bob = socketOf('bob');
    await setPushDevice(alice, io, { platform: 'ios', token: TOKEN, on: true });
    await setPushDevice(bob, io, { platform: 'ios', token: TOKEN, on: false });
    expect(acks(bob)).toEqual([{ on: false }]);
    expect(await rows()).toHaveLength(1);
    await setPushDevice(alice, io, { platform: 'ios', token: TOKEN.toUpperCase(), on: false });
    expect(acks(alice)).toEqual([{ on: true }, { on: false }]);
    expect(await rows()).toEqual([]);
});

test('refusals change nothing: invalid payloads, a non-hex Apple token, a signed-out socket', async () => {
    const alice = socketOf('alice');
    const invalid = [
        undefined, {}, { platform: 'ios', token: TOKEN }, { platform: 'web', token: TOKEN, on: true },
        { platform: 'ios', token: '', on: true }, { platform: 'ios', token: 'a'.repeat(513), on: true },
        { platform: 'ios', token: TOKEN, environment: 'staging', on: true }, { platform: 'ios', token: TOKEN, on: 'yes' },
        { platform: 'ios', token: 'zz-not-hex', on: true }, { platform: 'macos', token: 'not hex', on: false },
    ];
    for (const data of invalid) await setPushDevice(alice, io, data);
    expect(acks(alice)).toEqual(invalid.map(() => ({ on: false, refused: 'Invalid device' })));
    const guest = socketOf(null);
    await setPushDevice(guest, io, { platform: 'ios', token: TOKEN, on: true });
    expect(acks(guest)).toEqual([{ on: false, refused: 'Sign in first' }]);
    expect(await rows()).toEqual([]);
});

test('no database (not connected yet) or a failing write: refused "Try again later", never a throw', async () => {
    const alice = socketOf('alice');
    const saved = mockDb.current;
    mockDb.current = null;
    await setPushDevice(alice, io, { platform: 'ios', token: TOKEN, on: true });
    mockDb.current = saved;
    jest.spyOn(saved.pushDevices, 'updateOne').mockRejectedValueOnce(new Error('down'));
    await setPushDevice(alice, io, { platform: 'ios', token: TOKEN, on: true });
    expect(acks(alice)).toEqual([{ on: false, refused: 'Try again later' }, { on: false, refused: 'Try again later' }]);
});

test(`an account keeps its ${devices.MAX_DEVICES_PER_USER} most recent devices`, async () => {
    const alice = socketOf('alice');
    // older registrations, oldest first (the handler's own is now)
    const now = Date.now();
    const count = devices.MAX_DEVICES_PER_USER + 2;
    for (let i = 0; i < count; i++) {
        await devices.register(mockDb.current.pushDevices, { username: 'alice', platform: 'ios', token: i.toString(16).padStart(64, '0'), now: new Date(now - (count - i) * 60000) });
    }
    await setPushDevice(alice, io, { platform: 'ios', token: TOKEN, on: true });
    const left = (await rows()).map((r) => r.token);
    expect(left).toHaveLength(devices.MAX_DEVICES_PER_USER);
    expect(left).toContain(TOKEN);
    expect(left).not.toContain('0'.padStart(64, '0'));
    expect(left).not.toContain('1'.padStart(64, '0'));
    expect(left).not.toContain('2'.padStart(64, '0'));
});

test('the log never carries the token', async () => {
    const alice = socketOf('alice');
    await setPushDevice(alice, io, { platform: 'ios', token: TOKEN, on: true });
    await setPushDevice(alice, io, { platform: 'ios', token: TOKEN, on: false });
    const lines = JSON.stringify([...socketLogger.info.mock.calls, ...socketLogger.warn.mock.calls]);
    expect(lines).toContain('Push device on');
    expect(lines).not.toContain(TOKEN);
});
