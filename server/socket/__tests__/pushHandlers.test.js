/**
 * c2s setPushDevice -> s2c pushDevice (server/socket/pushHandlers.js) over
 * the pushDevices rows (server/push/devices.js): validation, sign-in, the
 * upsert, a token moving between accounts, on:false deleting only this
 * account's row, the stored caps / build / environment, the per-account
 * cap, and a missing or failing database; and c2s testPush ->
 * testPushResult (the Settings button "Send a test notification") with fake
 * senders: every outcome, the refusals, the rate limit, and the dead-token
 * cleanup.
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
const { setPushDevice, testPush } = require('../pushHandlers');
const newGamePush = require('../../push/newGamePush');
const rateLimiter = require('../rateLimiter');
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

const answers = (s, ev) => events(log, ev).filter((l) => l.to === `self:${s.id}`).map((l) => l.data);
// Every pushDevice carries the server's caps (checked once below); the rest of the answer here
const acks = (s) => answers(s, 'pushDevice').map(({ caps, ...rest }) => rest);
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
    newGamePush._resetForTests();
    delete process.env.NEW_GAME_PUSH;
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

test('every pushDevice answer carries the server cap testPush (the apps show the test button only then)', async () => {
    const alice = socketOf('alice');
    await setPushDevice(alice, io, { platform: 'ios', token: TOKEN, on: true });
    await setPushDevice(alice, io, { platform: 'ios', token: 'zz', on: true });
    await setPushDevice(socketOf(null), io, { platform: 'ios', token: TOKEN, on: true });
    const all = events(log, 'pushDevice').map((l) => l.data);
    expect(all).toHaveLength(3);
    for (const a of all) expect(a.caps).toEqual(['testPush']);
});

// ------------------------------------------------------------------ testPush

/** A fake sender that answers `answer(row)` and records what it was sent. */
function fakeSender(answer = () => ({ ok: true, status: 200, reason: null, remove: false })) {
    const sent = [];
    return { sent, send: async (row, notification) => { sent.push({ row, notification }); return answer(row); } };
}

const results = (s) => answers(s, 'testPushResult');

test('testPush sends the test to this device only (its token), ignoring the online rule and the gap', async () => {
    const apns = fakeSender();
    newGamePush._setSendersForTests({ apns });
    const alice = socketOf('alice');
    await setPushDevice(alice, io, { platform: 'ios', token: TOKEN, environment: 'sandbox', on: true });
    await setPushDevice(alice, io, { platform: 'macos', token: 'ab'.repeat(32), on: true });
    // alice is online (her socket) and was sent one just now: neither matters
    newGamePush._lastSent.set('alice', Date.now());
    await testPush(alice, io, { token: TOKEN.toUpperCase() });
    expect(results(alice)).toEqual([{ result: 'tried', devices: [{ platform: 'ios', environment: 'sandbox', outcome: 'sent' }] }]);
    expect(apns.sent).toHaveLength(1);
    expect(apns.sent[0].row.token).toBe(TOKEN);
    expect(apns.sent[0].notification).toEqual({ kind: 'test', title: 'BAB Online', body: 'Test notification: game notifications work on this device.' });
});

test('testPush without a token goes to every device of the account, never another account\'s', async () => {
    const apns = fakeSender();
    const fcm = fakeSender();
    newGamePush._setSendersForTests({ apns, fcm });
    const alice = socketOf('alice');
    const bob = socketOf('bob');
    await setPushDevice(alice, io, { platform: 'ios', token: TOKEN, on: true });
    await setPushDevice(alice, io, { platform: 'android', token: 'fcm-alice', on: true });
    await setPushDevice(bob, io, { platform: 'ios', token: 'cd'.repeat(32), on: true });
    await testPush(alice, io, {});
    expect(results(alice)).toEqual([{ result: 'tried', devices: [
        { platform: 'ios', environment: 'production', outcome: 'sent' },
        { platform: 'android', outcome: 'sent' },
    ] }]);
    expect([...apns.sent, ...fcm.sent].map((x) => x.row.username)).toEqual(['alice', 'alice']);
    expect(results(bob)).toEqual([]);
});

test('testPush reports a refusal with its code and deletes a dead token; a timeout is failed; a platform without credentials is noSender', async () => {
    const answersBy = {
        [TOKEN]: { ok: false, status: 400, reason: 'BadDeviceToken', remove: true },
        ['ab'.repeat(32)]: { ok: false, status: 0, reason: 'timeout', remove: false },
        ['cd'.repeat(32)]: { ok: false, status: 400, reason: 'DeviceTokenNotForTopic', remove: true },
    };
    newGamePush._setSendersForTests({ apns: fakeSender((row) => answersBy[row.token]) });
    const alice = socketOf('alice');
    await setPushDevice(alice, io, { platform: 'ios', token: TOKEN, on: true });
    await setPushDevice(alice, io, { platform: 'macos', token: 'ab'.repeat(32), environment: 'sandbox', on: true });
    await setPushDevice(alice, io, { platform: 'ios', token: 'cd'.repeat(32), on: true });
    await setPushDevice(alice, io, { platform: 'android', token: 'fcm-alice', on: true });
    await testPush(alice, io, undefined);
    expect(results(alice)).toEqual([{ result: 'tried', devices: [
        { platform: 'ios', environment: 'production', outcome: 'rejected', reason: 'BadDeviceToken', removed: true },
        { platform: 'macos', environment: 'sandbox', outcome: 'failed', reason: 'timeout' },
        { platform: 'ios', environment: 'production', outcome: 'rejected', reason: 'DeviceTokenNotForTopic', removed: true },
        { platform: 'android', outcome: 'noSender' },
    ] }]);
    expect((await rows()).map((r) => r.token)).toEqual(['ab'.repeat(32), 'fcm-alice']);
    // the dead token is gone: this device now hears "not registered"
    await testPush(alice, io, { token: TOKEN });
    expect(results(alice)[1]).toEqual({ result: 'noDevice' });
});

test('testPush with nothing to send: no device, sending off, no credentials, no database', async () => {
    const alice = socketOf('alice');
    newGamePush._setSendersForTests({ apns: fakeSender() });
    await testPush(alice, io, {});
    process.env.NEW_GAME_PUSH = 'false';
    await testPush(alice, io, {});
    delete process.env.NEW_GAME_PUSH;
    newGamePush._setSendersForTests(null);
    await testPush(socketOf('bob'), io, {});
    newGamePush._setSendersForTests({ fcm: fakeSender() });
    mockDb.current = { users: mockDb.current.users };
    await testPush(alice, io, {});
    expect(results(alice)).toEqual([{ result: 'noDevice' }, { result: 'off' }, { result: 'refused', refused: 'Try again later' }]);
    expect(events(log, 'testPushResult').map((l) => l.data)).toContainEqual({ result: 'notConfigured' });
});

test('testPush refusals: an invalid payload, a signed-out socket, more than 3 a minute', async () => {
    newGamePush._setSendersForTests({ apns: fakeSender() });
    const guest = socketOf(null);
    await testPush(guest, io, {});
    expect(results(guest)).toEqual([{ result: 'refused', refused: 'Sign in first' }]);
    for (const bad of [{ token: '' }, { token: 7 }, { token: 'a'.repeat(513) }]) await testPush(socketOf('alice'), io, bad);
    expect(events(log, 'testPushResult').slice(1).map((l) => l.data)).toEqual(Array(3).fill({ result: 'refused', refused: 'Invalid device' }));
    const bob = socketOf('bob');
    for (let i = 0; i < 4; i++) await testPush(bob, io, {});
    expect(results(bob)).toEqual([{ result: 'noDevice' }, { result: 'noDevice' }, { result: 'noDevice' }, { result: 'refused', refused: 'Try again in a minute' }]);
    expect(rateLimiter.limits.testPush).toEqual({ max: 3, windowMs: 60000 });
});

test('testPush never logs or answers a token', async () => {
    newGamePush._setSendersForTests({ apns: fakeSender(() => ({ ok: false, status: 410, reason: 'Unregistered', remove: true })) });
    const alice = socketOf('alice');
    await setPushDevice(alice, io, { platform: 'ios', token: TOKEN, on: true });
    await testPush(alice, io, { token: TOKEN });
    const out = JSON.stringify([results(alice), socketLogger.info.mock.calls, socketLogger.warn.mock.calls]);
    expect(out).toContain('Test notification');
    expect(out).toContain('Unregistered');
    expect(out).not.toContain(TOKEN);
});
