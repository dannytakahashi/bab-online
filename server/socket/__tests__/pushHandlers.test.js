/**
 * c2s setPushDevice -> s2c pushDevice (server/socket/pushHandlers.js) over
 * the pushDevices rows (server/push/devices.js): validation, sign-in, the
 * upsert, a token moving between accounts, on:false deleting only this
 * account's row, the stored caps / build / environment, the per-account
 * cap, and a missing or failing database; and c2s testPush ->
 * testPushResult (the Settings button "Send a test notification") with fake
 * senders: every outcome (a device answer is rejected, a server or service
 * answer failed), the refusals, the socket and account limits, the echoed
 * press id, a sender that throws, another account's token, and the
 * dead-token cleanup.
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
    rateLimiter._resetBuckets();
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

test('testPush: only an answer about the device is rejected; the server\'s credentials, a limit or an outage are failed (and warned)', async () => {
    const T = (c) => c.repeat(64);
    const apnsBy = {
        [T('1')]: { ok: false, status: 403, reason: 'InvalidProviderToken', remove: false },
        [T('2')]: { ok: false, status: 429, reason: 'TooManyRequests', remove: false },
        [T('3')]: { ok: false, status: 503, reason: 'ServiceUnavailable', remove: false },
        [T('4')]: { ok: false, status: 410, reason: 'Unregistered', remove: true },
        [T('5')]: { ok: false, status: 400, reason: 'BadDeviceToken', remove: true },
    };
    const fcmBy = {
        'fcm-auth': { ok: false, status: 401, reason: 'THIRD_PARTY_AUTH_ERROR', remove: false },
        'fcm-down': { ok: false, status: 500, reason: 'INTERNAL', remove: false },
        'fcm-gone': { ok: false, status: 404, reason: 'UNREGISTERED', remove: true },
        'fcm-other': { ok: false, status: 403, reason: 'SENDER_ID_MISMATCH', remove: false },
    };
    newGamePush._setSendersForTests({ apns: fakeSender((row) => apnsBy[row.token]), fcm: fakeSender((row) => fcmBy[row.token]) });
    const alice = socketOf('alice');
    for (const token of Object.keys(apnsBy)) await setPushDevice(alice, io, { platform: 'ios', token, on: true });
    const bob = socketOf('bob');
    for (const token of Object.keys(fcmBy)) await setPushDevice(bob, io, { platform: 'android', token, on: true });
    await testPush(alice, io, {});
    await testPush(bob, io, {});
    const outcomes = (s) => results(s)[0].devices.map(({ outcome, reason, removed }) => [outcome, reason, !!removed]);
    expect(outcomes(alice)).toEqual([
        ['failed', 'InvalidProviderToken', false],
        ['failed', 'TooManyRequests', false],
        ['failed', 'ServiceUnavailable', false],
        ['rejected', 'Unregistered', true],
        ['rejected', 'BadDeviceToken', true],
    ]);
    expect(outcomes(bob)).toEqual([
        ['failed', 'THIRD_PARTY_AUTH_ERROR', false],
        ['failed', 'INTERNAL', false],
        ['rejected', 'UNREGISTERED', true],
        ['rejected', 'SENDER_ID_MISMATCH', false],
    ]);
    const warned = socketLogger.warn.mock.calls.filter(([m]) => m === 'Test notification: the service refused the server').map(([, d]) => d);
    expect(warned).toEqual([
        { platform: 'ios', status: 403, reason: 'InvalidProviderToken' },
        { platform: 'ios', status: 429, reason: 'TooManyRequests' },
        { platform: 'ios', status: 503, reason: 'ServiceUnavailable' },
        { platform: 'android', status: 401, reason: 'THIRD_PARTY_AUTH_ERROR' },
        { platform: 'android', status: 500, reason: 'INTERNAL' },
    ]);
    // only the dead tokens are gone
    expect((await rows()).map((r) => r.token)).toEqual([T('1'), T('2'), T('3'), 'fcm-auth', 'fcm-down', 'fcm-other']);
});

test('testPush: a sender that throws is still answered (refused "Try again later"), never left to the client\'s timeout', async () => {
    newGamePush._setSendersForTests({ apns: { send: async () => { throw new Error('boom'); } } });
    const alice = socketOf('alice');
    await setPushDevice(alice, io, { platform: 'ios', token: TOKEN, on: true });
    await expect(testPush(alice, io, { token: TOKEN, id: 4 })).resolves.not.toThrow();
    expect(results(alice)).toEqual([{ result: 'refused', refused: 'Try again later', id: 4 }]);
    expect(socketLogger.warn).toHaveBeenCalledWith('Test notification failed', { username: 'alice', error: 'boom' });
});

test('testPush echoes the press id on every answer (a refusal too); an invalid id is not echoed', async () => {
    newGamePush._setSendersForTests({ apns: fakeSender() });
    const alice = socketOf('alice');
    await setPushDevice(alice, io, { platform: 'ios', token: TOKEN, on: true });
    await testPush(alice, io, { token: TOKEN, id: 7 });
    await testPush(alice, io, { token: '', id: 8 });
    await testPush(alice, io, { token: TOKEN, id: -1 });
    await testPush(alice, io, { id: 9 });
    expect(results(alice)).toEqual([
        { result: 'tried', devices: [{ platform: 'ios', environment: 'production', outcome: 'sent' }], id: 7 },
        { result: 'refused', refused: 'Invalid device', id: 8 },
        { result: 'refused', refused: 'Invalid device' },
        { result: 'refused', refused: 'Try again in a minute', id: 9 },
    ]);
    const guest = socketOf(null);
    await testPush(guest, io, { id: 0 });
    expect(results(guest)).toEqual([{ result: 'refused', refused: 'Sign in first', id: 0 }]);
});

test('testPush: the account limit outlives the socket (a reconnect gets no fresh budget)', async () => {
    const apns = fakeSender();
    newGamePush._setSendersForTests({ apns });
    await setPushDevice(socketOf('alice'), io, { platform: 'ios', token: TOKEN, on: true });
    const answers6 = [];
    for (let i = 0; i < 6; i++) {
        const s = socketOf('alice'); // a new socket each time: the per-socket limit never bites
        await testPush(s, io, { token: TOKEN });
        answers6.push(results(s)[0].result === 'tried' ? 'sent' : results(s)[0].refused);
    }
    expect(answers6).toEqual(['sent', 'sent', 'sent', 'sent', 'sent', 'Try again in a minute']);
    expect(apns.sent).toHaveLength(5);
    expect(rateLimiter.buckets.testPushAccount).toEqual({ burst: 5, perHour: 300, maxKeys: 10000 });
    // another account is not held back by alice's presses
    const bob = socketOf('bob');
    await testPush(bob, io, {});
    expect(results(bob)).toEqual([{ result: 'noDevice' }]);
});

test('testPush with another account\'s token reaches nothing: noDevice, nothing sent, the owner\'s row untouched', async () => {
    const apns = fakeSender();
    newGamePush._setSendersForTests({ apns });
    const bob = socketOf('bob');
    await setPushDevice(bob, io, { platform: 'ios', token: TOKEN, on: true });
    const alice = socketOf('alice');
    await testPush(alice, io, { token: TOKEN });
    expect(results(alice)).toEqual([{ result: 'noDevice' }]);
    expect(apns.sent).toEqual([]);
    expect(results(bob)).toEqual([]);
    expect(await rows()).toEqual([{ username: 'bob', platform: 'ios', token: TOKEN, environment: 'production' }]);
});
