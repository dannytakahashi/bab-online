/**
 * server/socket/upgradeGate.js: the old iOS builds (MIN_IOS_BUILD 58: 1.0.0
 * build 1, 1.1.0 build 2 and every 1.2.x build 3 to 57, 1.2.8 the last) see
 * only the update message and keep their saved session; every other client
 * (1.2.9 build 58+, browsers, a missing or garbled User-Agent) is never gated.
 * The Android app has its own gate (MIN_ANDROID_BUILD 0, BAB_MIN_ANDROID_BUILD:
 * the "Android" blocks at the end). Builds 3 to 40 also get the update toast
 * (serverError), 41 to 57 (and any later build BAB_MIN_IOS_BUILD gates)
 * updateRequired instead, and both the Account sheet's refusals. User-Agents below were captured from
 * simulator builds of cc9059f (1.0.0) and f05d264 (1.1.0) against a
 * header-logging server; every later build has the same form.
 */

const http = require('http');
const bcrypt = require('bcryptjs');
const { createMemoryDb } = require('../../testUtils/memoryDb');

const mockDb = { current: null };
jest.mock('../../database', () => ({
    getUsersCollection: () => mockDb.current.users,
    getGameRecordsCollection: () => mockDb.current.gameRecords,
    getReportsCollection: () => mockDb.current.reports,
    whenReady: () => Promise.resolve(true),
}));

const { Server } = require('socket.io');
const ioClient = require('socket.io-client');
const gate = require('../upgradeGate');
const gameManager = require('../../game/GameManager');
const rateLimiter = require('../rateLimiter');
const { setupSocketHandlers } = require('../index');
const { makeSocket } = require('../../testUtils/gameDriver');
const { socketLogger } = require('../../utils/logger');
const { hashToken, verifySession, SESSION_TTL_MS } = require('../../utils/sessionTokens');

// Captured 2026-11-11 (socket.handshake.headers['user-agent'], polling handshake)
const UA_100 = 'BAB%20Online/1 CFNetwork/3896.200.61 Darwin/27.2.0';
const UA_110 = 'BAB%20Online/2 CFNetwork/3896.200.61 Darwin/27.2.0';
// 1.2.0: build 3 was uploaded but never submitted, build 4 was pulled from
// review, build 5 was replaced by 6 (+ the new app icon), the App Store build
// since 2026-11-13; 1.2.1: build 7 is on TestFlight, 8 is the next build;
// the same URLSession form
const UA_120 = 'BAB%20Online/3 CFNetwork/3896.200.61 Darwin/27.2.0';
const UA_124 = 'BAB%20Online/4 CFNetwork/3896.200.61 Darwin/27.2.0';
const UA_125 = 'BAB%20Online/5 CFNetwork/3896.200.61 Darwin/27.2.0';
const UA_126 = 'BAB%20Online/6 CFNetwork/3896.200.61 Darwin/27.2.0';
const UA_127 = 'BAB%20Online/7 CFNetwork/3896.200.61 Darwin/27.2.0';
const UA_128 = 'BAB%20Online/8 CFNetwork/3896.200.61 Darwin/27.2.0';
const ua = (b) => `BAB%20Online/${b} CFNetwork/3896.200.61 Darwin/27.2.0`;
const UA_126_40 = ua(40); // 1.2.6 (40), the last build with the toast
const UA_127_41 = ua(41); // 1.2.7 (41), the first with the update screen
const UA_128_57 = ua(57); // 1.2.8 (57), the last build MIN_IOS_BUILD 58 gates
const UA_129_58 = ua(58); // 1.2.9 (58), the floor
// The gated builds with no notice (1.0.0, 1.1.0): [label, User-Agent, build]
const OLD_BUILDS = [['1.0.0', UA_100, 1], ['1.1.0', UA_110, 2]];
// The gated 1.2.x builds (the toast): the first TestFlight build, the
// released ones (6, 9, 13, 30, 39) and 1.2.6 (40)
const TOAST_BUILDS = [['1.2.0 (3)', UA_120, 3], ['1.2.0 (6)', UA_126, 6], ['1.2.1 (9)', ua(9), 9], ['1.2.2 (13)', ua(13), 13],
    ['1.2.3 (30)', ua(30), 30], ['1.2.5 (39)', ua(39), 39], ['1.2.6 (40)', UA_126_40, 40]];
// The gated builds with the update screen: 1.2.7 (41, and 42 the released
// one) and 1.2.8 (43 its first, 49 and 50 around the restore-answer wait, 57
// the released one)
const SCREEN_BUILDS = [['1.2.7 (41)', UA_127_41, 41], ['1.2.7 (42)', ua(42), 42], ['1.2.8 (43)', ua(43), 43],
    ['1.2.8 (49)', ua(49), 49], ['1.2.8 (50)', ua(50), 50], ['1.2.8 (57)', UA_128_57, 57]];
// The Android draft (PR #490, ServerConfig.userAgent)
const UA_ANDROID = `BABOnlineAndroid/1.0.0 (build ${gate.MIN_ANDROID_BUILD + 1})`;
// A User-Agent the gate never gates (the real handlers register rejoinGame;
// a gated socket never does)
const isGated = (w) => !w.handlers.has('rejoinGame');
// The built-in browser of the live check (Chromium) and common browsers
const BROWSERS = [
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36',
    'Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Mobile/15E148 Safari/604.1',
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:133.0) Gecko/20100101 Firefox/133.0',
    'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
    'node-XMLHttpRequest',
    UA_ANDROID,
    'okhttp/4.12.0',
];
const GARBAGE = [
    undefined, null, '', ' ', 42, ['BAB%20Online/1 CFNetwork/1 Darwin/1'], {},
    'BAB%20Online/', 'BAB%20Online/1', 'BAB%20Online/1 CFNetwork/3896.200.61',
    'BAB%20Online/abc CFNetwork/3896.200.61 Darwin/27.2.0',
    'BAB%20Online/1.0 CFNetwork/3896.200.61 Darwin/27.2.0', // dotted build: never gated
    'BAB%20Online/-1 CFNetwork/3896.200.61 Darwin/27.2.0',
    'BAB%20Online/1234567890 CFNetwork/3896.200.61 Darwin/27.2.0',
    'xBAB%20Online/1 CFNetwork/3896.200.61 Darwin/27.2.0',
    ' BAB%20Online/1 CFNetwork/3896.200.61 Darwin/27.2.0',
    'BAB%20Onlinex/1 CFNetwork/3896.200.61 Darwin/27.2.0',
    'Mozilla/5.0 BAB%20Online/1 CFNetwork/3896.200.61 Darwin/27.2.0',
    'BAB%20Online/1 CFNetwork/abc Darwin/27.2.0',
    `BAB%20Online/1 CFNetwork/3896.200.61 Darwin/27.2.0 ${'x'.repeat(600)}`,
];

const MSG = gate.UPDATE_MESSAGE;
const MSG_OUT = gate.UPDATE_MESSAGE_SIGNED_OUT;

afterAll(() => rateLimiter.shutdown());

describe('parseIosUserAgent', () => {
    test('the captured simulator User-Agents', () => {
        expect(gate.parseIosUserAgent(UA_100)).toEqual({ client: 'ios', build: 1 });
        expect(gate.parseIosUserAgent(UA_110)).toEqual({ client: 'ios', build: 2 });
        expect(gate.parseIosUserAgent(UA_124)).toEqual({ client: 'ios', build: 4 });
        for (const u of [UA_100, UA_110, UA_120, UA_124, UA_125, UA_126, UA_127, UA_128, UA_126_40, UA_127_41, UA_128_57]) expect(gate.isOutdatedIosApp(u)).toBe(true);
        expect(gate.isOutdatedIosApp('BAB%20Online/17 CFNetwork/1500 Darwin/25.0.0')).toBe(true);
        expect(gate.isOutdatedIosApp(UA_129_58)).toBe(false);
        expect(gate.isOutdatedIosApp('BAB%20Online/60 CFNetwork/1500 Darwin/25.0.0')).toBe(false);
        // the same app on another iOS / CFNetwork, or the unencoded name
        for (const b of [1, 2, 40, 41, 57]) {
            expect(gate.isOutdatedIosApp(`BAB%20Online/${b} CFNetwork/1568.100.1 Darwin/24.0.0`)).toBe(true);
            expect(gate.isOutdatedIosApp(`BAB Online/${b} CFNetwork/1568.100.1 Darwin/24.0.0`)).toBe(true);
        }
        expect(gate.isOutdatedIosApp('BAB Online/58 CFNetwork/1568.100.1 Darwin/24.0.0')).toBe(false);
    });

    test('the boundary: builds 1 to 57 (1.0.0 to 1.2.8) are gated, 58 (1.2.9) and later are not', () => {
        expect(gate.MIN_IOS_BUILD).toBe(58);
        const at = (b) => gate.isOutdatedIosApp(ua(b));
        for (let b = 0; b <= 57; b++) expect([b, at(b)]).toEqual([b, true]);
        for (const b of [58, 59, 60, 61, 100]) expect([b, at(b)]).toEqual([b, false]);
    });

    test('what each gated build is told on any screen: nothing (1, 2), the toast (3 to 40), the update screen (41+)', () => {
        expect([1, 2, 3, 6, 40, 41, 42, 57, 58].map(gate.noticeKind)).toEqual([null, null, 'toast', 'toast', 'toast', 'screen', 'screen', 'screen', 'screen']);
        expect([gate.TOAST_MIN_BUILD, gate.UPDATE_SCREEN_BUILD]).toEqual([3, 41]);
    });

    test('the macOS app (Mac PR3) is the iOS app to the gate: its URLSession User-Agent has the same form', () => {
        // the same App Store record and build numbers; macOS 27.2's CFNetwork sends
        // "<CFBundleName>/<CFBundleVersion> CFNetwork/3896.200.61 Darwin/27.2.0" (captured on the
        // host, 2026-12-02), and its clientHello says client 'macos' with every iOS cap
        const mac = (b) => `BAB%20Online/${b} CFNetwork/3896.200.61 Darwin/27.2.0`;
        expect(gate.parseIosUserAgent(mac(64))).toEqual({ client: 'ios', build: 64 });
        expect(gate.isOutdatedIosApp(mac(57))).toBe(true);
        expect(gate.isOutdatedIosApp(mac(64))).toBe(false);
    });

    test('iOS 1.2.6 (40) to 1.2.9 (60) parse', () => {
        for (const b of [39, 40, 41, 57, 58, 60]) expect(gate.parseIosUserAgent(ua(b))).toEqual({ client: 'ios', build: b });
    });

    describe('BAB_MIN_IOS_BUILD raises the gate, never lowers it', () => {
        const prev = process.env.BAB_MIN_IOS_BUILD;
        afterEach(() => {
            if (prev === undefined) delete process.env.BAB_MIN_IOS_BUILD; else process.env.BAB_MIN_IOS_BUILD = prev;
        });
        const at = (b) => gate.isOutdatedIosApp(`BAB%20Online/${b} CFNetwork/3896.200.61 Darwin/27.2.0`);

        test('59 gates 58 too, not 59 or later', () => {
            process.env.BAB_MIN_IOS_BUILD = '59';
            expect(gate.minIosBuild()).toBe(59);
            expect([1, 2, 3, 40, 41, 57, 58, 59, 60].map(at)).toEqual([true, true, true, true, true, true, true, false, false]);
        });

        test.each(['58', '57', '42', '41', '40', '3', '1', '2', '0', '-5', 'abc', '', ' '])('%j cannot un-gate builds 1 to 57', (v) => {
            process.env.BAB_MIN_IOS_BUILD = v;
            expect(gate.minIosBuild()).toBe(gate.MIN_IOS_BUILD);
            expect([1, 2, 3, 40, 41, 57, 58].map(at)).toEqual([true, true, true, true, true, true, false]);
        });

        test('read per connection: a gated build 58 under the override gets the update screen, never the toast', async () => {
            jest.useFakeTimers();
            process.env.BAB_MIN_IOS_BUILD = '59';
            const w = wired(UA_129_58);
            expect(isGated(w)).toBe(true);
            expect(w.socket.data.appBuild).toBe(58);
            jest.advanceTimersByTime(2000);
            expect(w.emits('updateRequired').map((l) => l.data)).toEqual([{ message: MSG_OUT, url: gate.APP_STORE_URL }]);
            // its taps get the update screen too (it covers every screen); no toast
            for (const ev of gate.TOAST_REPLIES) w.handlers.get(ev)({});
            w.handlers.get('chatMessage')({ message: 'hi' });
            expect(w.emits('updateRequired')).toHaveLength(2 + gate.TOAST_REPLIES.length);
            expect(w.emits('serverError')).toEqual([]);
            w.handlers.get('disconnect')();
            delete process.env.BAB_MIN_IOS_BUILD;
            const ok = wired(UA_129_58);
            expect(isGated(ok)).toBe(false);
            gameManager.removeUserSocket(ok.socket.id);
        });
    });

    test.each(BROWSERS)('browser: %s', (ua) => {
        expect(gate.parseIosUserAgent(ua)).toBeNull();
        expect(gate.isOutdatedIosApp(ua)).toBe(false);
    });

    test.each(GARBAGE.map((g) => [String(g).slice(0, 60), g]))('garbage / missing: %s', (_label, ua) => {
        expect(gate.parseIosUserAgent(ua)).toBeNull();
        expect(gate.isOutdatedIosApp(ua)).toBe(false);
    });

    test('the message fits a caption line and names the App Store', () => {
        expect(MSG.length).toBeLessThanOrEqual(90);
        expect(MSG).toMatch(/^Update required\. Please update BAB Online in the App Store\./);
        expect(MSG).toMatch(/stay signed in/);
        expect(MSG_OUT).not.toMatch(/signed in/);
    });
});

// ---------- the wired handlers (stub socket, contract-checked emits) ----------

const ALAN_TOKEN = '6f1c2d3e-4b5a-4c6d-8e9f-0a1b2c3d4e5f';

beforeEach(async () => {
    jest.spyOn(socketLogger, 'info').mockImplementation(() => {});
    jest.spyOn(socketLogger, 'debug').mockImplementation(() => {});
    jest.spyOn(socketLogger, 'warn').mockImplementation(() => {});
    delete process.env.UPGRADE_GATE;
    mockDb.current = createMemoryDb({
        users: [{
            username: 'Alan', password: await bcrypt.hash('pw', 4),
            sessionTokens: [{ hash: hashToken(ALAN_TOKEN), createdAt: new Date(), lastUsedAt: new Date() }],
        }],
    });
});
afterEach(() => {
    jest.useRealTimers();
    jest.restoreAllMocks();
    delete process.env.UPGRADE_GATE;
});

let n = 0;
/** A stub socket with a handshake, wired through the real setupSocketHandlers. */
function wired(ua) {
    const log = [];
    const handlers = new Map();
    const socket = makeSocket(`gate-${++n}`, log);
    socket.handshake = { headers: ua === undefined ? {} : { 'user-agent': ua }, address: '203.0.113.9' };
    socket.on = (ev, fn) => handlers.set(ev, fn);
    socket.disconnect = jest.fn();
    setupSocketHandlers({ on: (ev, cb) => cb(socket) });
    const send = async (ev, d) => {
        const h = handlers.get(ev);
        if (h) await h(d);
        await new Promise((r) => setImmediate(r));
    };
    const emits = (event) => log.filter((l) => l.event === event);
    return { socket, log, handlers, send, emits };
}

function serverState() {
    return JSON.stringify({
        users: gameManager.currentUsers,
        online: gameManager.getOnlineUsernames(),
        main: [...gameManager.mainRoomSocketIds],
        lobbies: [...gameManager.lobbies.keys()],
        playerLobbies: [...gameManager.playerLobbies.keys()],
        games: [...gameManager.games.keys()],
        tournaments: [...gameManager.tournaments.keys()],
        messages: gameManager.mainRoomMessages.length,
    });
}

describe.each([...OLD_BUILDS, ...TOAST_BUILDS, ...SCREEN_BUILDS])('a %s socket', (_version, UA_OLD, BUILD) => {
    // null for 1.0.0 / 1.1.0, 'toast' for 3 to 40, 'screen' for 41 to 57 (upgradeGate.js noticeKind)
    const KIND = gate.noticeKind(BUILD);
    // the event the build's notice is, and the one it must never get
    const NOTICE = { toast: 'serverError', screen: 'updateRequired' }[KIND];
    const noticeData = (message) => (KIND === 'screen'
        ? { message, url: 'https://apps.apple.com/app/id6759510890' }
        : { code: 'rejected', message, handler: null });
    const never = ['serverError', 'updateRequired'].filter((e) => e !== NOTICE);
    const expectNever = (w) => { for (const e of never) expect(w.emits(e)).toEqual([]); };
    test('restoreSession: no restoreSessionResponse, a signInResponse failure; the DB token is kept, only its lastUsedAt moves', async () => {
        const users = mockDb.current.users;
        const old = new Date(Date.now() - 10 * 24 * 3600 * 1000);
        await users.updateOne({ username: 'Alan' }, { $set: { sessionTokens: [{ hash: hashToken('other-device'), createdAt: old, lastUsedAt: old },
            { hash: hashToken(ALAN_TOKEN), createdAt: old, lastUsedAt: old }] } });
        const before = await users.findOne({ username: 'Alan' });
        const writes = ['updateOne', 'updateMany', 'findOneAndUpdate', 'insertOne', 'deleteOne', 'deleteMany', 'replaceOne']
            .filter((m) => users[m]).map((m) => jest.spyOn(users, m));

        const w = wired(UA_OLD);
        expect([...w.handlers.keys()].sort()).toEqual(['chatMessage', 'disconnect', 'draw', 'joinMainRoom', 'leaveLobby', 'leaveTournament',
            'restoreSession', 'returnToTournament', 'signIn', 'signUp',
            ...(KIND ? [...gate.TOAST_REPLIES, 'deleteAccount', 'changePassword'] : [])].sort());
        await w.send('restoreSession', { username: 'Alan', sessionToken: ALAN_TOKEN });
        expect(w.emits('restoreSessionResponse')).toEqual([]);
        expect(w.emits('signInResponse').map((l) => l.data)).toEqual([{ success: false, message: MSG }]);
        expect(w.log.every((l) => l.to === `self:${w.socket.id}`)).toBe(true);
        // the one write: that entry's lastUsedAt (no socketId, no other field)
        const called = writes.filter((s) => s.mock.calls.length);
        expect(called).toHaveLength(1);
        expect(users.updateOne).toHaveBeenCalledTimes(1);
        writes.forEach((s) => s.mockRestore());
        const after = await users.findOne({ username: 'Alan' });
        expect(after.sessionTokens[1].lastUsedAt.getTime()).toBeGreaterThan(old.getTime());
        expect({ ...after, sessionTokens: after.sessionTokens.map((e, i) => (i === 1 ? { ...e, lastUsedAt: old } : e)) }).toEqual(before);
        expect(gameManager.getOnlineUsernames()).not.toContain('Alan');
        expect(w.socket.data.appBuild).toBe(BUILD);
        expect(w.socket.data.username).toBeUndefined();
        await w.send('disconnect');
    });

    test('a player who keeps opening the old build keeps the session the update restores (TTL refreshed)', async () => {
        const users = mockDb.current.users;
        const t0 = Date.now();
        const day = 24 * 3600 * 1000;
        const lastPreGate = new Date(t0 - 85 * day);
        await users.updateOne({ username: 'Alan' }, { $set: { sessionTokens: [{ hash: hashToken(ALAN_TOKEN), createdAt: lastPreGate, lastUsedAt: lastPreGate }] } });
        const w = wired(UA_OLD);
        await w.send('restoreSession', { username: 'Alan', sessionToken: ALAN_TOKEN });
        await w.send('disconnect');
        // they update 10 days later: 95 days after their last pre-gate use
        // (verifySession mutates the entry it accepts: a fresh read for each)
        expect(verifySession(await users.findOne({ username: 'Alan' }), ALAN_TOKEN, new Date(t0 + 10 * day))).not.toBeNull();
        // refreshed to now, not forever
        expect(verifySession(await users.findOne({ username: 'Alan' }), ALAN_TOKEN, new Date(t0 + SESSION_TTL_MS + day))).toBeNull();
    });

    test.each([
        ['an expired session', { token: ALAN_TOKEN, lastUsedAt: new Date(Date.now() - SESSION_TTL_MS - 1000) }],
        ['a token that is not one of the sessions (evicted)', { token: 'evicted-token', lastUsedAt: new Date() }],
        ['an unknown user', { token: ALAN_TOKEN, lastUsedAt: new Date(), username: 'Nobody' }],
    ])('%s: no write, and later pushes drop "stay signed in"', async (_l, { token, lastUsedAt, username = 'Alan' }) => {
        const users = mockDb.current.users;
        await users.updateOne({ username: 'Alan' }, { $set: { sessionTokens: [{ hash: hashToken(ALAN_TOKEN), createdAt: lastUsedAt, lastUsedAt }] } });
        const before = await users.findOne({ username: 'Alan' });
        const upd = jest.spyOn(users, 'updateOne');
        const w = wired(UA_OLD);
        await w.send('restoreSession', { username, sessionToken: token });
        expect(upd).not.toHaveBeenCalled();
        expect(await users.findOne({ username: 'Alan' })).toEqual(before);
        await w.send('signIn', { username, password: 'x' });
        expect(w.emits('signInResponse').map((l) => l.data.message)).toEqual([MSG, MSG_OUT]);
        await w.send('disconnect');
    });

    test('a database error leaves the message and the session alone', async () => {
        const users = mockDb.current.users;
        jest.spyOn(users, 'findOne').mockRejectedValue(new Error('db down'));
        const upd = jest.spyOn(users, 'updateOne');
        const w = wired(UA_OLD);
        await w.send('restoreSession', { username: 'Alan', sessionToken: ALAN_TOKEN });
        await w.send('signIn', { username: 'Alan', password: 'x' });
        expect(upd).not.toHaveBeenCalled();
        expect(w.emits('signInResponse').map((l) => l.data.message)).toEqual([MSG, MSG]);
        await w.send('disconnect');
    });

    test('signIn (even with the right password) and signUp fail with the update message', async () => {
        const w = wired(UA_OLD);
        await w.send('signIn', { username: 'Alan', password: 'pw' });
        await w.send('signUp', { username: 'Newbie', password: 'secret1' });
        expect(w.emits('signInResponse').map((l) => l.data)).toEqual([{ success: false, message: MSG_OUT }]);
        expect(w.emits('signUpResponse').map((l) => l.data)).toEqual([{ success: false, message: MSG_OUT }]);
        expect(await mockDb.current.users.findOne({ username: 'Newbie' })).toBeNull();
        expect(gameManager.getOnlineUsernames()).not.toContain('Alan');
        await w.send('disconnect');
    });

    test('every other event changes no state and never registers it as online', async () => {
        const before = serverState();
        const w = wired(UA_OLD);
        await w.send('restoreSession', { username: 'Alan', sessionToken: ALAN_TOKEN });
        for (const [ev, d] of [
            ['joinMainRoom'], ['mainRoomChat', { message: 'hi' }], ['createLobby', { name: 'x' }], ['joinQueue'],
            ['joinLobby', { lobbyId: 'nope' }], ['addBot'], ['playerReady'], ['createTournament'], ['joinTournament', { tournamentId: 't' }],
            ['rejoinGame', { gameId: 'g', username: 'Alan', sessionToken: ALAN_TOKEN }], ['playCard', { card: { suit: 'spades', rank: 'A' } }],
            ['playerBid', { bid: '1' }], ['deleteAccount', { password: 'pw' }], ['changePassword', { currentPassword: 'pw', newPassword: 'pw2pw2pw2' }],
            ['getProfile'], ['getLeaderboard'],
            ['requestSnapshot', {}], ['clientHello', { client: 'ios', version: _version, caps: ['avatarUrl'] }], ['voiceOffer', { to: 'x' }],
            ['chatMessage', { message: 'hello' }], ['blockUser', { username: 'Bob' }],
        ]) await w.send(ev, d);
        expect(serverState()).toBe(before);
        expect(gameManager.getUserBySocketId(w.socket.id)).toBeFalsy();
        expect(w.socket.data.client).toBeUndefined();
        // nothing deleted or changed by deleteAccount / changePassword
        const alan = await mockDb.current.users.findOne({ username: 'Alan' });
        expect(await bcrypt.compare('pw', alan.password)).toBe(true);
        // the only replies: the restore's update message and the empty main
        // room; a 1.2.x build also its notice for its taps and the Account
        // sheet's refusals
        expect([...new Set(w.log.map((l) => l.event))].sort()).toEqual(['mainRoomJoined', 'signInResponse',
            ...(KIND ? ['changePasswordResponse', 'deleteAccountResponse', NOTICE] : [])].sort());
        const room = w.emits('mainRoomJoined')[0].data;
        expect(room).toMatchObject({ lobbies: [], onlineCount: 0, onlineUsers: [], inProgressGames: [], tournaments: [] });
        expect(room.recentMessages).toEqual([{ username: 'BAB Online', message: MSG, timestamp: expect.any(Number) }]);
        expect(room.messages).toEqual(room.recentMessages);
        await w.send('disconnect');
    });

    test('the ways out of a stale screen land in that main room: /leave, Tap to Draw, leaveLobby, leaveTournament, returnToTournament', async () => {
        const before = serverState();
        const w = wired(UA_OLD);
        await w.send('chatMessage', { message: ' /LEAVE ' });
        // 1.1.0's Leave cannot be reached during the draw (covered by the
        // overlay on phones, disabled on the Duo's bar): Tap to Draw is the way out
        await w.send('draw', { num: 17 });
        await w.send('leaveLobby');
        await w.send('leaveTournament');
        await w.send('returnToTournament');
        expect(w.log.map((l) => [l.event, l.data])).toEqual([
            ['leftGame', undefined], ['leftGame', undefined], ['leftLobby', {}], ['tournamentLeft', {}], ['tournamentLeft', {}],
        ]);
        expect(serverState()).toBe(before);
        await w.send('disconnect');
    });

    test('back in the main room: the joinMainRoom 1.1.0 sends after each way out gets the update-only room under both keys', async () => {
        // f05d264: leftGame -> joinMainRoom (casual) or returnToTournament
        // (tournament game) -> tournamentLeft -> joinMainRoom; leftLobby ->
        // MainRoomView.onAppear -> joinMainRoom; LobbySocketHandler reads
        // recentMessages ?? messages
        const w = wired(UA_OLD);
        await w.send('restoreSession', { username: 'Alan', sessionToken: ALAN_TOKEN });
        for (const [ev, d] of [['chatMessage', { message: '/leave' }], ['draw', { num: 3 }], ['returnToTournament'], ['leaveLobby'], ['leaveTournament']]) {
            await w.send(ev, d);
            await w.send('joinMainRoom');
        }
        const rooms = w.emits('mainRoomJoined').map((l) => l.data);
        expect(rooms).toHaveLength(5);
        for (const room of rooms) {
            expect(room).toMatchObject({ lobbies: [], onlineCount: 0, onlineUsers: [], inProgressGames: [], tournaments: [] });
            expect(room.messages).toEqual([{ username: 'BAB Online', message: MSG, timestamp: expect.any(Number) }]);
            expect(room.recentMessages).toEqual(room.messages);
        }
        // (a slow runner may reach the 2 s push: its notice is the timed one)
        expect(w.log.map((l) => l.event).filter((e) => e !== 'mainRoomJoined' && e !== 'signInResponse' && e !== NOTICE))
            .toEqual(['leftGame', 'leftGame', 'tournamentLeft', 'leftLobby', 'tournamentLeft']);
        expect(w.emits('error')).toEqual([]);
        if (NOTICE) expect(w.emits(NOTICE).length).toBeLessThanOrEqual(1);
        expectNever(w);
        expect(gameManager.getOnlineUsernames()).not.toContain('Alan');
        await w.send('disconnect');
    });

    test('pushes after connect: 0.3 s, 2 s (+ main room, one log line), 5 s; none after disconnect', async () => {
        jest.useFakeTimers();
        const w = wired(UA_OLD);
        const at = () => w.log.map((l) => l.event);
        jest.advanceTimersByTime(299);
        expect(at()).toEqual([]);
        jest.advanceTimersByTime(1);
        expect(at()).toEqual(['signInResponse']);
        expect(w.log[0].data).toEqual({ success: false, message: MSG_OUT });
        // the app restores its session on connect: later pushes keep "stay signed in"
        w.handlers.get('restoreSession')({ username: 'Alan', sessionToken: ALAN_TOKEN });
        jest.advanceTimersByTime(1700);
        expect(at()).toEqual(['signInResponse', 'signInResponse', 'signInResponse', 'mainRoomJoined', ...(NOTICE ? [NOTICE] : []),
            // the update screen covers the mute and Leave: a 41+ app's calls end with it
            ...(KIND === 'screen' ? ['tournamentGameAssignment'] : [])]);
        expect(w.emits('tournamentGameAssignment').map((l) => l.data)).toEqual(KIND === 'screen'
            ? [{ gameId: 'updateRequired', tournamentId: 'updateRequired', roundNumber: 1 }] : []);
        expect(w.emits('mainRoomJoined')[0].data.recentMessages[0].message).toBe(MSG);
        // the update screen is build 41's (no handler before it): never sent to 1 to 40,
        // which get the toast instead; 41 and later never the toast
        expectNever(w);
        if (NOTICE) expect(w.emits(NOTICE)[0].data).toEqual(noticeData(MSG));
        const gated = socketLogger.info.mock.calls.filter(([m]) => m === 'Upgrade gate: outdated iOS app');
        expect(gated).toEqual([['Upgrade gate: outdated iOS app', { socketId: w.socket.id, build: BUILD, username: 'Alan', savedSession: true }]]);
        expect(JSON.stringify(gated)).not.toContain(ALAN_TOKEN);
        jest.advanceTimersByTime(3000);
        expect(w.emits('signInResponse')).toHaveLength(4);
        expect(w.emits('signInResponse').map((l) => l.data.message)).toEqual([MSG_OUT, MSG, MSG, MSG]);

        const w2 = wired(UA_OLD);
        jest.advanceTimersByTime(500);
        w2.handlers.get('disconnect')();
        jest.advanceTimersByTime(10000);
        expect(w2.log.map((l) => l.event)).toEqual(['signInResponse']);
        w.handlers.get('disconnect')();
        // dropped before the main push with no username: one debug line only
        expect(socketLogger.info.mock.calls.filter(([m, d]) => /Upgrade gate/.test(m) && d.socketId === w2.socket.id)).toEqual([]);
        expect(socketLogger.debug.mock.calls.filter(([m, d]) => /Upgrade gate/.test(m) && d.socketId === w2.socket.id))
            .toEqual([['Upgrade gate: outdated iOS app (dropped at once)', { socketId: w2.socket.id, build: BUILD, username: null, savedSession: false }]]);
        // one that sent a username before dropping is an info line
        const w3 = wired(UA_OLD);
        w3.handlers.get('signIn')({ username: 'Zed', password: 'x' });
        w3.handlers.get('disconnect')();
        expect(socketLogger.info.mock.calls.filter(([m, d]) => /Upgrade gate/.test(m) && d.socketId === w3.socket.id))
            .toEqual([['Upgrade gate: outdated iOS app', { socketId: w3.socket.id, build: BUILD, username: 'Zed', savedSession: false }]]);
        expect(JSON.stringify(socketLogger.info.mock.calls)).not.toContain('"x"');
    });

    test('after the 5 s push, signInResponse again every REPEAT_MS while connected (Register -> Sign In clears it)', () => {
        jest.useFakeTimers();
        const w = wired(UA_OLD);
        const pushes = () => w.emits('signInResponse').length;
        jest.advanceTimersByTime(5000);
        expect(pushes()).toBe(3);
        jest.advanceTimersByTime(gate.REPEAT_MS - 1);
        expect(pushes()).toBe(3);
        jest.advanceTimersByTime(1);
        expect(pushes()).toBe(4);
        jest.advanceTimersByTime(gate.REPEAT_MS * 5);
        expect(pushes()).toBe(9);
        expect(w.emits('signInResponse').every((l) => l.data.success === false && l.data.message === MSG_OUT)).toBe(true);
        w.handlers.get('disconnect')();
        jest.advanceTimersByTime(gate.REPEAT_MS * 10);
        expect(pushes()).toBe(9);
        expect(jest.getTimerCount()).toBe(0);
    });

    test('the notice (none for 1.0.0 / 1.1.0, the toast for 3 to 40, the update screen for 41 to 57): with the main push, then once a minute; no signInResponse push is lost to it', () => {
        jest.useFakeTimers();
        const w = wired(UA_OLD);
        const inWindow = () => w.log.filter((l) => Date.now() - l.at < gate.EMIT_WINDOW_MS).length;
        const minutes = 10;
        for (let s = 0; s < minutes * 60; s++) {
            jest.advanceTimersByTime(1000);
            expect(inWindow()).toBeLessThanOrEqual(gate.EMIT_LIMIT - gate.REPLY_RESERVE);
        }
        const t = minutes * 60000;
        const last = gate.PUSH_DELAYS_MS[gate.PUSH_DELAYS_MS.length - 1];
        const repeats = Math.floor((t - last) / gate.REPEAT_MS);
        expect(w.emits('signInResponse')).toHaveLength(gate.PUSH_DELAYS_MS.length + repeats);
        expectNever(w);
        if (NOTICE) {
            expect(w.emits(NOTICE)).toHaveLength(1 + Math.floor(repeats / gate.UPDATE_EVERY));
            expect(w.emits(NOTICE)[0].at).toBe(w.emits('mainRoomJoined')[0].at);
        }
        // the voice end: once per socket, never to a build whose mute stays reachable
        expect(w.emits('tournamentGameAssignment')).toHaveLength(KIND === 'screen' ? 1 : 0);
        w.handlers.get('disconnect')();
    });

    test('rate limit: at most EMIT_LIMIT emits per socket per window; the timed pushes leave REPLY_RESERVE for replies', () => {
        jest.useFakeTimers();
        const w = wired(UA_OLD);
        for (let i = 0; i < 50; i++) w.handlers.get('signIn')({ username: 'Alan', password: 'x' });
        expect(w.log).toHaveLength(gate.EMIT_LIMIT);
        jest.advanceTimersByTime(5000); // the pushes are over the limit too
        expect(w.log).toHaveLength(gate.EMIT_LIMIT);
        jest.advanceTimersByTime(gate.EMIT_WINDOW_MS);
        const n0 = w.log.length;
        w.handlers.get('signIn')({ username: 'Alan', password: 'x' });
        expect(w.log).toHaveLength(n0 + 1);
        w.handlers.get('disconnect')();

        // a quiet socket left on sign-in for 10 minutes: the timed pushes
        // never use the replies' reserve, and a burst of taps still gets
        // REPLY_RESERVE replies in any window
        const q = wired(UA_OLD);
        const inWindow = () => q.log.filter((l) => Date.now() - l.at < gate.EMIT_WINDOW_MS).length;
        for (let s = 0; s < 600; s++) {
            jest.advanceTimersByTime(1000);
            expect(inWindow()).toBeLessThanOrEqual(gate.EMIT_LIMIT - gate.REPLY_RESERVE);
        }
        const before = q.log.length;
        for (let i = 0; i < gate.REPLY_RESERVE; i++) q.handlers.get('signIn')({ username: 'Alan', password: 'x' });
        expect(q.log.length - before).toBe(gate.REPLY_RESERVE);
        q.handlers.get('disconnect')();
    });

    test.each(['off', 'OFF', 'false', '0', 'disabled'])('kill switch UPGRADE_GATE=%s: the real handlers run', async (v) => {
        process.env.UPGRADE_GATE = v;
        const w = wired(UA_OLD);
        expect(isGated(w)).toBe(false);
        await w.send('restoreSession', { username: 'Alan', sessionToken: ALAN_TOKEN });
        expect(w.emits('restoreSessionResponse').map((l) => l.data)).toEqual([expect.objectContaining({ success: true, username: 'Alan' })]);
        expect(w.socket.data.appBuild).toBe(BUILD);
        gameManager.removeUserSocket(w.socket.id);
    });

    test('UPGRADE_GATE=on (or anything else) keeps the gate', () => {
        process.env.UPGRADE_GATE = 'on';
        const w = wired(UA_OLD);
        expect(isGated(w)).toBe(true);
        w.handlers.get('disconnect')();
    });
});

// ---------- what only the gated 1.2.x builds (3 to 57) get ----------

describe.each([...TOAST_BUILDS, ...SCREEN_BUILDS])('a gated %s socket: the notice and the Account sheet', (_version, UA_OLD, BUILD) => {
    const SCREEN = gate.noticeKind(BUILD) === 'screen';
    test('every tap a stale screen allows gets the update toast / screen; nothing changes on the server', async () => {
        const before = serverState();
        const w = wired(UA_OLD);
        await w.send('restoreSession', { username: 'Alan', sessionToken: ALAN_TOKEN });
        w.log.length = 0;
        for (const ev of gate.TOAST_REPLIES) await w.send(ev, {});
        await w.send('chatMessage', { message: 'anyone here?' });
        await w.send('chatMessage', { message: '?help' });
        const notice = SCREEN
            ? ['updateRequired', { message: MSG, url: gate.APP_STORE_URL }]
            : ['serverError', { code: 'rejected', message: MSG, handler: null }];
        expect(w.log.map((l) => [l.event, l.data])).toEqual(
            Array.from({ length: gate.TOAST_REPLIES.length + 2 }, () => notice));
        // only /leave is still a way out
        await w.send('chatMessage', { message: '/leave' });
        expect(w.log[w.log.length - 1].event).toBe('leftGame');
        expect(serverState()).toBe(before);
        expect(gameManager.getOnlineUsernames()).not.toContain('Alan');
        await w.send('disconnect');
    });

    test('Delete Account and Change Password are refused with the update message; the account is untouched', async () => {
        const users = mockDb.current.users;
        const before = await users.findOne({ username: 'Alan' });
        const writes = ['updateOne', 'updateMany', 'findOneAndUpdate', 'insertOne', 'deleteOne', 'deleteMany', 'replaceOne']
            .filter((m) => users[m]).map((m) => jest.spyOn(users, m));
        const w = wired(UA_OLD);
        await w.send('deleteAccount', { password: 'pw' });
        await w.send('changePassword', { currentPassword: 'pw', newPassword: 'another-pw-1' });
        expect(w.log.map((l) => [l.event, l.data])).toEqual([
            ['deleteAccountResponse', { success: false, message: MSG_OUT }],
            ['changePasswordResponse', { success: false, message: MSG_OUT }],
        ]);
        expect(writes.filter((sp) => sp.mock.calls.length)).toEqual([]);
        writes.forEach((sp) => sp.mockRestore());
        expect(await users.findOne({ username: 'Alan' })).toEqual(before);
        await w.send('disconnect');
    });

    test('the replies share the per-socket limit: a burst of taps never exceeds EMIT_LIMIT', () => {
        jest.useFakeTimers();
        const w = wired(UA_OLD);
        for (let i = 0; i < 50; i++) w.handlers.get('playCard')({});
        expect(w.log).toHaveLength(gate.EMIT_LIMIT);
        w.handlers.get('disconnect')();
    });
});

// Builds 50 to 57 replace a connection whose restore went unanswered (SocketService.restoreSent
// at 815cddb4: after 5, 10, 20, then every 30 s; the gate never answers a restore)
describe.each(SCREEN_BUILDS.filter(([, , b]) => b >= 50))('a gated %s app rebuilding its connection', (_version, UA_OLD) => {
    test('each new connection is gated again and gets the update screen before the next rebuild; no answer that could clear the token', () => {
        jest.useFakeTimers();
        const before = serverState();
        for (const wait of [5000, 10000, 20000, 30000, 30000]) {
            const w = wired(UA_OLD);
            expect(isGated(w)).toBe(true);
            w.handlers.get('restoreSession')({ username: 'Alan', sessionToken: ALAN_TOKEN });
            jest.advanceTimersByTime(wait - 1);
            expect(w.emits('updateRequired').map((l) => l.data)).toEqual([{ message: MSG, url: gate.APP_STORE_URL }]);
            for (const ev of ['restoreSessionResponse', 'forceLogout', 'serverError', 'leftGame', 'leftLobby', 'tournamentLeft']) expect(w.emits(ev)).toEqual([]);
            expect(w.emits('tournamentGameAssignment')).toHaveLength(1);
            expect(w.emits('signInResponse').every((l) => l.data.success === false)).toBe(true);
            w.handlers.get('disconnect')();
        }
        expect(serverState()).toBe(before);
        expect(jest.getTimerCount()).toBe(0);
    });
});

describe('never gated', () => {
    test.each([['1.2.9 build 58', UA_129_58], ['1.2.9 build 59', ua(59)], ['1.2.9 build 60 (live)', ua(60)], ['a later build', ua(61)], ['build 100', ua(100)],
        ...BROWSERS.map((b) => [b.slice(0, 50), b]), ['no User-Agent', undefined], ...GARBAGE.filter((g) => typeof g === 'string').map((g) => [g.slice(0, 50), g])])(
        '%s: the real handlers', async (_l, ua) => {
            const w = wired(ua);
            expect(isGated(w)).toBe(false);
            await w.send('restoreSession', { username: 'Alan', sessionToken: ALAN_TOKEN });
            expect(w.emits('restoreSessionResponse').map((l) => l.data.success)).toEqual([true]);
            expect(w.emits('signInResponse')).toEqual([]);
            gameManager.removeUserSocket(w.socket.id);
        });

    test('a socket with no handshake at all (stubs, old harnesses)', () => {
        const log = [];
        const socket = makeSocket('no-handshake', log);
        const handlers = new Map();
        socket.on = (ev, fn) => handlers.set(ev, fn);
        setupSocketHandlers({ on: (ev, cb) => cb(socket) });
        expect(handlers.has('rejoinGame')).toBe(true);
    });

    test('every iOS socket records its build (adoption telemetry), gated or not', () => {
        const old = wired(UA_110);
        expect(old.socket.data.appBuild).toBe(2);
        expect(socketLogger.info).toHaveBeenCalledWith('iOS app connected', { socketId: old.socket.id, build: 2 });
        old.handlers.get('disconnect')();
        const web = wired(BROWSERS[0]);
        expect(web.socket.data.appBuild).toBeUndefined();
    });

    test.each([[58, UA_129_58], [59, ua(59)], [60, ua(60)]])('build %i is current: parsed, recorded, never gated', (build, u) => {
        expect(gate.parseIosUserAgent(u)).toEqual({ client: 'ios', build });
        const w = wired(u);
        expect(w.socket.data.appBuild).toBe(build);
        expect(isGated(w)).toBe(false);
        expect(socketLogger.info).toHaveBeenCalledWith('iOS app connected', { socketId: w.socket.id, build });
        gameManager.removeUserSocket(w.socket.id);
    });

    test.each([[3, UA_120], [4, UA_124], [5, UA_125], [6, UA_126], [7, UA_127], [8, UA_128], [40, UA_126_40], [41, UA_127_41], [57, UA_128_57]])('1.2.x build %i is gated now: parsed and recorded too', (build, u) => {
        const w = wired(u);
        expect(w.socket.data.appBuild).toBe(build);
        expect(isGated(w)).toBe(true);
        expect(socketLogger.info).toHaveBeenCalledWith('iOS app connected', { socketId: w.socket.id, build });
        w.handlers.get('disconnect')();
    });
});

// ---------- a real Socket.IO server: polling handshake, websocket upgrade, reconnect ----------

describe('over a real Socket.IO connection', () => {
    let httpServer;
    let io;
    let url;
    beforeAll(async () => {
        httpServer = http.createServer();
        io = new Server(httpServer);
        setupSocketHandlers(io);
        await new Promise((r) => httpServer.listen(0, '127.0.0.1', r));
        url = `http://127.0.0.1:${httpServer.address().port}`;
    });
    afterAll(async () => {
        io.close();
        await new Promise((r) => httpServer.close(r));
    });

    const connect = (ua, opts = {}) => ioClient(url, {
        transports: ['polling', 'websocket'], forceNew: true, reconnectionDelay: 50, reconnectionDelayMax: 100,
        ...(ua ? { extraHeaders: { 'User-Agent': ua } } : {}), ...opts,
    });
    const once = (c, ev, ms = 3000) => new Promise((resolve, reject) => {
        const t = setTimeout(() => reject(new Error(`timeout waiting for ${ev}`)), ms);
        c.once(ev, (d) => { clearTimeout(t); resolve(d); });
    });
    // until the SERVER side of the socket runs on the websocket transport
    const upgraded = async (c) => {
        for (let i = 0; i < 200; i++) {
            if (io.sockets.sockets.get(c.id)?.conn.transport.name === 'websocket') return;
            await new Promise((r) => setTimeout(r, 10));
        }
        throw new Error('no websocket upgrade');
    };
    const serverSocket = (c) => io.sockets.sockets.get(c.id);

    test.each([...OLD_BUILDS, ['1.2.6 (40)', UA_126_40], ['1.2.7 (42)', ua(42)], ['1.2.8 (57)', UA_128_57]])('%s: gated after the websocket upgrade and again after a reconnect', async (_v, UA_OLD) => {
        const c = connect(UA_OLD);
        await once(c, 'connect');
        await upgraded(c);
        expect(serverSocket(c).conn.transport.name).toBe('websocket');
        expect(serverSocket(c).handshake.headers['user-agent']).toBe(UA_OLD);
        const reply = once(c, 'signInResponse');
        c.emit('restoreSession', { username: 'Alan', sessionToken: ALAN_TOKEN });
        expect(await reply).toEqual({ success: false, message: MSG });
        // a dropped transport: the client reconnects with a new polling handshake
        c.io.engine.close();
        await once(c, 'connect');
        const again = once(c, 'signInResponse');
        c.emit('signIn', { username: 'Alan', password: 'pw' });
        expect(await again).toEqual({ success: false, message: MSG_OUT });
        expect(gameManager.getOnlineUsernames()).not.toContain('Alan');
        c.close();
    });

    test('1.2.6 (40): a chat line from a stale screen gets the update toast over the real transport', async () => {
        const c = connect(UA_126_40);
        await once(c, 'connect');
        await upgraded(c);
        const toast = once(c, 'serverError');
        c.emit('chatMessage', { message: 'hello?' });
        expect(await toast).toEqual({ code: 'rejected', message: MSG_OUT, handler: null });
        c.close();
    });

    test('1.2.8 (57): the update screen comes by itself and for a tap, over the real transport', async () => {
        const c = connect(UA_128_57);
        const pushed = once(c, 'updateRequired', 5000);
        await once(c, 'connect');
        await upgraded(c);
        c.emit('restoreSession', { username: 'Alan', sessionToken: ALAN_TOKEN });
        expect(await pushed).toEqual({ message: MSG, url: gate.APP_STORE_URL });
        const tapped = once(c, 'updateRequired');
        c.emit('playCard', { card: { suit: 'spades', rank: 'A' } });
        expect(await tapped).toEqual({ message: MSG, url: gate.APP_STORE_URL });
        c.close();
    });

    test.each([['1.2.9 build 58', UA_129_58], ['1.2.9 build 60', ua(60)], ['build 61', ua(61)], ['the Android app', UA_ANDROID], ['a browser', BROWSERS[0]], ['no User-Agent override', null], ['garbage', 'BAB%20Online/1.0 x']])(
        '%s: never gated, after the upgrade and after a reconnect', async (_l, ua) => {
            const c = connect(ua);
            let gated = false;
            c.on('signInResponse', (d) => { if (d && d.message === MSG) gated = true; });
            c.on('signInResponse', (d) => { if (d && d.message === MSG_OUT) gated = true; });
            await once(c, 'connect');
            await upgraded(c);
            for (let round = 0; round < 2; round++) {
                const reply = once(c, 'restoreSessionResponse');
                c.emit('restoreSession', { username: 'Alan', sessionToken: ALAN_TOKEN });
                expect((await reply).success).toBe(true);
                if (round === 0) {
                    c.io.engine.close();
                    await once(c, 'connect');
                }
            }
            expect(gated).toBe(false);
            gameManager.removeUserSocket(c.id);
            c.close();
        });
});

// ==================== Android ====================

const andUa = (build, version = '1.0.0') => `BABOnlineAndroid/${version} (build ${build})`;
const AND_MSG = "Update required. Please update BAB Online in Google Play. You'll stay signed in.";
const AND_MSG_OUT = 'Update required. Please update BAB Online in Google Play.';
const PLAY_URL = 'https://play.google.com/store/apps/details?id=com.babonline.android';
const NOT_ANDROID = [
    undefined, null, '', 42, {}, [andUa(1)],
    'BABOnlineAndroid/1.0.0', 'BABOnlineAndroid/ (build 1)', 'BABOnlineAndroid (build 1)',
    'BABOnlineAndroid/1.0.0 (build )', 'BABOnlineAndroid/1.0.0 (build abc)', 'BABOnlineAndroid/1.0.0 (build -1)',
    'BABOnlineAndroid/1.0.0 (build 1.0)', 'BABOnlineAndroid/1.0.0 (build 1', 'BABOnlineAndroid/1.0.0 (build 1) ',
    'BABOnlineAndroid/1.0.0 (build 1)\n', 'BABOnlineAndroid/1.0.0 (build 1) okhttp/4.12.0', 'BABOnlineAndroid/1.0.0  (build 1)',
    ' BABOnlineAndroid/1.0.0 (build 1)', 'xBABOnlineAndroid/1.0.0 (build 1)', 'babonlineandroid/1.0.0 (build 1)',
    'Mozilla/5.0 BABOnlineAndroid/1.0.0 (build 1)',
    andUa(0), andUa('01'), andUa(2147483648), andUa('99999999999'), andUa(1, 'a b'), andUa(1, 'x'.repeat(33)), andUa(1, 'x'.repeat(600)),
];

/**
 * The constant, and the lowest build it lets in (0 is no versionCode). The tests
 * below count from it, so raising it changes only the one that pins it.
 */
const FLOOR = gate.MIN_ANDROID_BUILD;
const LET_IN = Math.max(FLOOR, 1);

/** BAB_MIN_ANDROID_BUILD for one test, put back after it. */
const prevAndroidEnv = process.env.BAB_MIN_ANDROID_BUILD;
const setAndroidMin = (v) => {
    if (v === undefined) delete process.env.BAB_MIN_ANDROID_BUILD; else process.env.BAB_MIN_ANDROID_BUILD = String(v);
};
afterEach(() => setAndroidMin(prevAndroidEnv));

describe('Android: the User-Agent', () => {
    test.each([[1, '1.0.0'], [7, '1.2.3'], [58, '2.0'], [2147483647, '1.0.0-beta+5']])('build %i (%s) parses', (build, version) => {
        expect(gate.parseAndroidUserAgent(andUa(build, version))).toEqual({ client: 'android', build, version });
        // and is not the iOS app, as the iOS one is not Android
        expect(gate.parseIosUserAgent(andUa(build, version))).toBeNull();
        expect(gate.parseAndroidUserAgent(ua(build))).toBeNull();
    });

    test.each([...NOT_ANDROID, ...BROWSERS.filter((b) => b !== UA_ANDROID), ...GARBAGE].map((g) => [JSON.stringify(g)?.slice(0, 60), g]))('not the Android app, never gated: %s', (_l, u) => {
        setAndroidMin(FLOOR + gate.MAX_ENV_STEP);
        expect(gate.parseAndroidUserAgent(u)).toBeNull();
        expect(gate.isOutdatedAndroidApp(u)).toBe(false);
        if (typeof u === 'string' || u === undefined) {
            const w = wired(u);
            expect(w.socket.data.androidBuild).toBeUndefined();
            expect(w.emits('updateRequired')).toEqual([]);
            // (a garbled iOS User-Agent is not gated by the iOS gate either)
            expect(isGated(w)).toBe(false);
            gameManager.removeUserSocket(w.socket.id);
        }
    });
});

describe('Android: MIN_ANDROID_BUILD and BAB_MIN_ANDROID_BUILD', () => {
    const at = (b) => gate.isOutdatedAndroidApp(andUa(b));

    // The one test that pins the constant
    test('the constant: 0, nothing is gated today', () => {
        setAndroidMin(undefined);
        expect(gate.MIN_ANDROID_BUILD).toBe(0);
        expect([1, 2, 57, 58, 2147483647].map(at)).toEqual([false, false, false, false, false]);
    });

    test('without the env the constant is the gate', () => {
        setAndroidMin(undefined);
        expect(gate.minAndroidBuild()).toBe(FLOOR);
        expect([FLOOR - 1, LET_IN, FLOOR + 1].map(at)).toEqual([FLOOR > 1, false, false]);
    });

    // The rule itself, with constants other than today's: 0 can show neither that the
    // env never lowers the gate nor that the ceiling counts from the constant
    describe.each([[0], [1], [10], [250]])('the rule, constant %i', (floor) => {
        const min = (v) => gate.minAndroidBuild(v === undefined ? {} : { BAB_MIN_ANDROID_BUILD: v }, floor);
        const top = floor + gate.MAX_ENV_STEP;

        test.each([[String(floor + 1), floor + 1], [` ${floor + 5} `, floor + 5], [`00${floor + 5}`, floor + 5], [String(top - 1), top - 1], [String(top), top]])('%j raises it to %i', (v, to) => {
            expect(min(v)).toBe(to);
        });

        test('it is never lowered', () => {
            for (const v of [undefined, '0', '1', '2', '9', '99', '100', '249', String(floor - 1), String(floor)].filter((x) => x === undefined || Number(x) <= floor)) {
                expect([v, min(v)]).toEqual([v, floor]);
            }
        });

        // a typo gates nobody: letters, signs, decimals, exponents, hex, lists, and anything
        // further above the constant than MAX_ENV_STEP (a date, a store id, an iOS style 1000)
        test.each(['-1', `-${floor + 5}`, `+${floor + 5}`, 'abc', '', ' ', `${floor + 5}x`, `x${floor + 5}`, `${floor + 5}.5`, `${floor + 1}e1`, `0x${(floor + 5).toString(16)}`,
            `${floor + 5},6`, `${floor + 5} 6`, 'NaN', 'Infinity', '２', String(top + 1), '1000', '20261201', '999999', '2147483647', '99999999999999999999'])('%j changes nothing', (v) => {
            expect(min(v)).toBe(floor);
        });
    });

    test.each([[String(FLOOR + 2), FLOOR + 2], [` ${FLOOR + 5} `, FLOOR + 5], [String(FLOOR + gate.MAX_ENV_STEP), FLOOR + gate.MAX_ENV_STEP]])('process.env %j raises it to %i: the build below is gated, that one is not', (v, min) => {
        setAndroidMin(v);
        expect(gate.minAndroidBuild()).toBe(min);
        expect([min - 1, min, min + 1].map(at)).toEqual([true, false, false]);
    });

    test.each(['0', String(FLOOR - 1), '-5', 'abc', '', `${FLOOR + 5}x`, String(FLOOR + gate.MAX_ENV_STEP + 1), '20261201', '99999999999999999999'])('process.env %j: the gate is the constant', (v) => {
        setAndroidMin(v);
        expect(gate.minAndroidBuild()).toBe(FLOOR);
        expect([FLOOR - 1, LET_IN, FLOOR + 5, 2147483647].map(at)).toEqual([FLOOR > 1, false, false, false]);
        const w = wired(andUa(LET_IN));
        expect(isGated(w)).toBe(false);
        gameManager.removeUserSocket(w.socket.id);
    });

    test('read per connection', () => {
        setAndroidMin(FLOOR + 2);
        const w = wired(andUa(FLOOR + 1));
        expect(isGated(w)).toBe(true);
        w.handlers.get('disconnect')();
        setAndroidMin(undefined);
        const ok = wired(andUa(FLOOR + 1));
        expect(isGated(ok)).toBe(false);
        gameManager.removeUserSocket(ok.socket.id);
    });

    test('the two gates are apart: neither env moves the other platform, and an Android build is never compared with MIN_IOS_BUILD', () => {
        const prev = process.env.BAB_MIN_IOS_BUILD;
        try {
            process.env.BAB_MIN_IOS_BUILD = String(FLOOR + 90);
            setAndroidMin(undefined);
            for (const b of [1, 57, 58, 89].map((n) => FLOOR + n)) {
                const w = wired(andUa(b));
                expect([b, isGated(w)]).toEqual([b, false]);
                gameManager.removeUserSocket(w.socket.id);
            }
            expect(gate.minAndroidBuild()).toBe(FLOOR);
            delete process.env.BAB_MIN_IOS_BUILD;
            setAndroidMin(FLOOR + gate.MAX_ENV_STEP);
            expect(gate.minIosBuild()).toBe(gate.MIN_IOS_BUILD);
            for (const b of [58, 60, 99]) {
                const w = wired(ua(b));
                expect([b, isGated(w)]).toEqual([b, false]);
                gameManager.removeUserSocket(w.socket.id);
            }
        } finally {
            if (prev === undefined) delete process.env.BAB_MIN_IOS_BUILD; else process.env.BAB_MIN_IOS_BUILD = prev;
        }
    });

    test.each([
        [String(FLOOR + 5), 'info', 'Upgrade gate: BAB_MIN_ANDROID_BUILD set', { env: String(FLOOR + 5), minAndroidBuild: FLOOR + 5 }],
        ['abc', 'warn', 'Upgrade gate: BAB_MIN_ANDROID_BUILD ignored (not a whole number, or too high)', { env: 'abc', minAndroidBuild: FLOOR }],
        ['20261201', 'warn', 'Upgrade gate: BAB_MIN_ANDROID_BUILD ignored (not a whole number, or too high)', { env: '20261201', minAndroidBuild: FLOOR }],
    ])('startup says what %j does (%s)', (v, level, line, fields) => {
        setAndroidMin(v);
        jest.isolateModules(() => {
            const log = require('../../utils/logger').socketLogger;
            for (const l of ['info', 'warn', 'debug']) jest.spyOn(log, l).mockImplementation(() => {});
            require('../upgradeGate');
            expect(log[level]).toHaveBeenCalledWith(line, fields);
            expect(log[level === 'info' ? 'warn' : 'info']).not.toHaveBeenCalled();
        });
    });
});

describe('Android: a gated socket (BAB_MIN_ANDROID_BUILD the constant + 5, the build below it)', () => {
    const BUILD = FLOOR + 4;
    const UA = andUa(BUILD, '1.1.0');
    beforeEach(() => setAndroidMin(FLOOR + 5));
    const gatedSocket = () => {
        const w = wired(UA);
        expect(isGated(w)).toBe(true);
        return w;
    };

    test('the texts: Google Play, the same shape as the iOS ones', () => {
        expect([gate.ANDROID_UPDATE_MESSAGE, gate.ANDROID_UPDATE_MESSAGE_SIGNED_OUT, gate.PLAY_STORE_URL]).toEqual([AND_MSG, AND_MSG_OUT, PLAY_URL]);
        expect(AND_MSG.length).toBeLessThanOrEqual(90);
        expect([MSG, MSG_OUT, gate.APP_STORE_URL]).toEqual([
            "Update required. Please update BAB Online in the App Store. You'll stay signed in.",
            'Update required. Please update BAB Online in the App Store.',
            'https://apps.apple.com/app/id6759510890',
        ]);
    });

    // Everything a client can do to a gated socket, over more than two minutes: an
    // Android socket must get exactly what iOS 1.2.8 (57) gets, at the same
    // moment, but for the store's text and link and the one voice end (which would
    // move the Android app to an empty table: the upgradeGate.js header). 'early' taps
    // in the first seconds and stays under the limit; 'late' taps only once the voice
    // end has left the emit window (it takes a slot there) and goes over the limit
    test.each(['early', 'late'])('%s taps: the same handlers, replies and pushes as a gated iOS 1.2.8 (57) but the voice end, with the Google Play text and link', (when) => {
        jest.useFakeTimers();
        const run = (w) => {
            const t0 = Date.now();
            const out = [];
            const flush = () => { out.push(...w.log.map((l) => ({ event: l.event, data: l.data, to: l.to === `self:${w.socket.id}`, at: l.at - t0 }))); w.log.length = 0; };
            const on = (ev, d) => w.handlers.get(ev)?.(d);
            jest.advanceTimersByTime(when === 'early' ? 400 : 2000 + gate.EMIT_WINDOW_MS);
            on('signIn', { username: 'Alan', password: 'pw' });
            on('restoreSession', { username: 'Alan', sessionToken: ALAN_TOKEN });
            on('signUp', { username: 'Newbie', password: 'secret1' });
            jest.advanceTimersByTime(6000);
            on('joinMainRoom');
            on('chatMessage', { message: '/leave' });
            on('chatMessage', { message: 'hi' });
            jest.advanceTimersByTime(when === 'early' ? 5000 : gate.EMIT_WINDOW_MS);
            on('draw', { num: 1 }); on('leaveLobby'); on('leaveTournament'); on('returnToTournament');
            on('deleteAccount', { password: 'pw' }); on('changePassword', {});
            if (when === 'late') {
                jest.advanceTimersByTime(gate.EMIT_WINDOW_MS);
                for (const ev of gate.TOAST_REPLIES) on(ev, {});
                for (let i = 0; i < 50; i++) on('playCard', {});
                jest.advanceTimersByTime(2 * gate.EMIT_WINDOW_MS);
            }
            const keys = [...w.handlers.keys()].sort();
            on('disconnect');
            jest.advanceTimersByTime(gate.EMIT_WINDOW_MS);
            flush();
            return { keys, out };
        };
        const ios = run(wired(UA_128_57));
        const android = run(gatedSocket());
        expect(android.keys).toEqual(ios.keys);
        const asAndroid = (o) => JSON.parse(JSON.stringify(o).split(MSG).join(AND_MSG).split(MSG_OUT).join(AND_MSG_OUT).split(gate.APP_STORE_URL).join(PLAY_URL)
            .replace(/"timestamp":\d+/g, '"timestamp":0'));
        const norm = (o) => JSON.parse(JSON.stringify(o).replace(/"timestamp":\d+/g, '"timestamp":0'));
        const voiceEnds = ios.out.filter((l) => l.event === 'tournamentGameAssignment');
        expect(voiceEnds).toEqual([{ event: 'tournamentGameAssignment', to: true, at: gate.PUSH_DELAYS_MS[1],
            data: { gameId: gate.VOICE_END_ID, tournamentId: gate.VOICE_END_ID, roundNumber: 1 } }]);
        expect(norm(android.out)).toEqual(asAndroid(ios.out.filter((l) => !voiceEnds.includes(l))));
        expect(android.out.length).toBeGreaterThan(when === 'early' ? 15 : 50);
        if (when === 'early') expect(ios.out.length).toBeLessThan(gate.EMIT_LIMIT);
        expect(new Set(android.out.map((l) => l.event))).toEqual(new Set(['signInResponse', 'signUpResponse', 'mainRoomJoined', 'updateRequired',
            'leftGame', 'leftLobby', 'tournamentLeft', 'deleteAccountResponse', 'changePasswordResponse']));
        // nothing of the App Store on Android, nothing of Google Play on iOS
        expect(JSON.stringify(android.out)).not.toMatch(/App Store|apple/);
        expect(JSON.stringify(ios.out)).not.toMatch(/Google Play|play\.google/);
        expect(jest.getTimerCount()).toBe(0);
    });

    test('updateRequired: with the main push (2 s), then once a minute, inside the timed budget', () => {
        jest.useFakeTimers();
        const w = gatedSocket();
        jest.advanceTimersByTime(1999);
        expect(w.emits('updateRequired')).toEqual([]);
        jest.advanceTimersByTime(1);
        expect(w.emits('updateRequired').map((l) => l.data)).toEqual([{ message: AND_MSG_OUT, url: PLAY_URL }]);
        w.handlers.get('restoreSession')({ username: 'Alan', sessionToken: ALAN_TOKEN });
        const inWindow = () => w.log.filter((l) => Date.now() - l.at < gate.EMIT_WINDOW_MS).length;
        for (let s = 0; s < 180; s++) {
            jest.advanceTimersByTime(1000);
            // one timed push less than an iOS 41+ (no voice end), + the restore's reply
            expect(inWindow()).toBeLessThanOrEqual(gate.EMIT_LIMIT - gate.REPLY_RESERVE - 1 + 1);
        }
        expect(w.emits('tournamentGameAssignment')).toEqual([]);
        // none lost to the limit: three, then one every REPEAT_MS from 5 s to 182 s, and the restore's reply
        expect(w.emits('signInResponse')).toHaveLength(gate.PUSH_DELAYS_MS.length + Math.floor((182000 - 5000) / gate.REPEAT_MS) + 1);
        expect(w.emits('updateRequired').slice(1).map((l) => l.data)).toEqual(Array.from({ length: 2 }, () => ({ message: AND_MSG, url: PLAY_URL })));
        w.handlers.get('disconnect')();
    });

    test('restoreSession: never answered with restoreSessionResponse; the saved session stays and its lastUsedAt moves to now', async () => {
        const users = mockDb.current.users;
        const old = new Date(Date.now() - 85 * 24 * 3600 * 1000);
        await users.updateOne({ username: 'Alan' }, { $set: { sessionTokens: [{ hash: hashToken('other-device'), createdAt: old, lastUsedAt: old },
            { hash: hashToken(ALAN_TOKEN), createdAt: old, lastUsedAt: old }] } });
        const before = await users.findOne({ username: 'Alan' });
        const w = gatedSocket();
        const state = serverState();
        await w.send('restoreSession', { username: 'Alan', sessionToken: ALAN_TOKEN });
        await w.send('restoreSession', { username: 'Alan', sessionToken: ALAN_TOKEN });
        expect(w.emits('restoreSessionResponse')).toEqual([]);
        expect(w.emits('forceLogout')).toEqual([]);
        expect(w.emits('signInResponse').map((l) => l.data)).toEqual([{ success: false, message: AND_MSG }, { success: false, message: AND_MSG }]);
        const after = await users.findOne({ username: 'Alan' });
        expect(Date.now() - after.sessionTokens[1].lastUsedAt.getTime()).toBeLessThan(60000);
        expect({ ...after, sessionTokens: after.sessionTokens.map((e, i) => (i === 1 ? { ...e, lastUsedAt: old } : e)) }).toEqual(before);
        expect(serverState()).toBe(state);
        expect(gameManager.getOnlineUsernames()).not.toContain('Alan');
        await w.send('disconnect');
    });

    test('a token that is not a live session: no write, and the later messages drop "stay signed in"', async () => {
        const upd = jest.spyOn(mockDb.current.users, 'updateOne');
        const w = gatedSocket();
        await w.send('restoreSession', { username: 'Alan', sessionToken: 'evicted' });
        expect(upd).not.toHaveBeenCalled();
        await w.send('signIn', { username: 'Alan', password: 'pw' });
        expect(w.emits('signInResponse').map((l) => l.data.message)).toEqual([AND_MSG, AND_MSG_OUT]);
        await w.send('disconnect');
    });

    test('no other event does anything: never signed in, never online, no hello, no report, the account untouched', async () => {
        const before = serverState();
        const w = gatedSocket();
        for (const [ev, d] of [['clientHello', { client: 'android', version: '1.1.0', build: String(BUILD), caps: ['avatarUrl'] }],
            ['clientError', { kind: 'socket', message: 'x' }], ['rejoinGame', { gameId: 'g', username: 'Alan', sessionToken: ALAN_TOKEN }],
            ['requestSnapshot', {}], ['getProfile'], ['getLeaderboard'], ['voiceOffer', {}], ['sfuSession', {}], ['adminRequest', {}]]) {
            expect([ev, w.handlers.has(ev)]).toEqual([ev, false]);
            await w.send(ev, d);
        }
        await w.send('signIn', { username: 'Alan', password: 'pw' });
        await w.send('signUp', { username: 'Newbie', password: 'secret1' });
        await w.send('deleteAccount', { password: 'pw' });
        expect(await mockDb.current.users.findOne({ username: 'Newbie' })).toBeNull();
        expect(await mockDb.current.users.findOne({ username: 'Alan' })).not.toBeNull();
        expect(serverState()).toBe(before);
        expect(w.socket.data.client).toBeUndefined();
        expect(gameManager.getUserBySocketId(w.socket.id)).toBeFalsy();
        await w.send('disconnect');
    });

    test.each(['off', 'OFF', 'false', '0', 'disabled', 'no'])('kill switch UPGRADE_GATE=%s: the real handlers run, the build is still recorded', async (v) => {
        process.env.UPGRADE_GATE = v;
        const w = wired(UA);
        expect(isGated(w)).toBe(false);
        await w.send('restoreSession', { username: 'Alan', sessionToken: ALAN_TOKEN });
        expect(w.emits('restoreSessionResponse').map((l) => l.data.success)).toEqual([true]);
        expect(w.socket.data.androidBuild).toBe(BUILD);
        gameManager.removeUserSocket(w.socket.id);
    });

    test('the log: one connect line, one gated line with the build and username, never a token', () => {
        jest.useFakeTimers();
        const w = gatedSocket();
        w.handlers.get('restoreSession')({ username: 'Alan', sessionToken: ALAN_TOKEN });
        jest.advanceTimersByTime(10000);
        const mine = socketLogger.info.mock.calls.filter(([, d]) => d?.socketId === w.socket.id);
        expect(mine).toEqual([
            ['Android app connected', { socketId: w.socket.id, build: BUILD, version: '1.1.0' }],
            ['Upgrade gate: outdated Android app', { socketId: w.socket.id, build: BUILD, username: 'Alan', savedSession: true }],
        ]);
        w.handlers.get('disconnect')();
        const d = gatedSocket();
        d.handlers.get('disconnect')();
        expect(socketLogger.debug).toHaveBeenCalledWith('Upgrade gate: outdated Android app (dropped at once)', { socketId: d.socket.id, build: BUILD, username: null, savedSession: false });
        expect(JSON.stringify(socketLogger.info.mock.calls)).not.toContain(ALAN_TOKEN);
    });
});

describe('Android: its build is never taken for an iOS build', () => {
    // a number that would pass every iOS rule, on an app no gate touches
    test.each([4, 18, 58, 500].map((n) => FLOOR + n))('build %i is socket.data.androidBuild; appBuild stays unset', (build) => {
        const w = wired(andUa(build));
        expect(isGated(w)).toBe(false);
        expect([w.socket.data.androidBuild, w.socket.data.appBuild]).toEqual([build, undefined]);
        expect(socketLogger.info).toHaveBeenCalledWith('Android app connected', { socketId: w.socket.id, build, version: '1.0.0' });
        expect(socketLogger.info.mock.calls.filter(([m]) => m === 'iOS app connected')).toEqual([]);
        gameManager.removeUserSocket(w.socket.id);
        const i = wired(ua(60));
        expect([i.socket.data.androidBuild, i.socket.data.appBuild]).toEqual([undefined, 60]);
        gameManager.removeUserSocket(i.socket.id);
    });

    test('tournamentVoice.tableCapable: an Android build of 500 or more never counts as iOS 18 or later', () => {
        const { tableCapable } = require('../../voice/tournamentVoice');
        const capable = (socket) => tableCapable({ sockets: { sockets: new Map([[socket.id, socket]]) } }, socket.id);
        const hello = { client: 'ios', version: '1', build: null, caps: ['avatarUrl', 'casualSpectators', 'playAgain'] };
        const android = wired(andUa(FLOOR + 500)).socket;
        android.data.client = hello;
        expect(capable(android)).toBe(false);
        const ios = wired(ua(60)).socket; // the control: the same hello with an iOS build from the User-Agent
        ios.data.client = hello;
        expect(capable(ios)).toBe(true);
        for (const s of [android, ios]) gameManager.removeUserSocket(s.id);
    });

    test('a client error before the hello: android with its build in androidBuild, appBuild null', async () => {
        const w = wired(andUa(FLOOR + 58));
        await w.send('clientError', { kind: 'uncaughtException', message: 'boom' });
        const metas = () => socketLogger.warn.mock.calls.filter(([m]) => m === 'Client error').map(([, d]) => d);
        expect(metas()).toEqual([expect.objectContaining({ client: 'android', version: null, appBuild: null, androidBuild: FLOOR + 58 })]);
        gameManager.removeUserSocket(w.socket.id);
        const i = wired(ua(58));
        await i.send('clientError', { kind: 'uncaughtException', message: 'boom' });
        expect(metas()[1]).toMatchObject({ client: 'ios', appBuild: 58 });
        expect(metas()[1].androidBuild).toBeUndefined();
        gameManager.removeUserSocket(i.socket.id);
    });
});

describe('Android: over a real Socket.IO connection', () => {
    let httpServer;
    let io;
    let url;
    const clients = []; // closed whatever a test ends with, so a failure cannot hang the run
    const connect = (transports, u) => {
        const c = ioClient(url, { transports, forceNew: true, reconnectionDelay: 50, reconnectionDelayMax: 100, extraHeaders: { 'User-Agent': u } });
        clients.push(c);
        return c;
    };
    afterEach(() => { for (const c of clients.splice(0)) c.close(); });
    beforeAll(async () => {
        httpServer = http.createServer();
        // production's own options (server/index.js)
        io = new Server(httpServer, require('../serverOptions').socketServerOptions({ allowedOrigins: '*' }));
        setupSocketHandlers(io);
        await new Promise((r) => httpServer.listen(0, '127.0.0.1', r));
        url = `http://127.0.0.1:${httpServer.address().port}`;
    });
    afterAll(async () => {
        io.close();
        await new Promise((r) => httpServer.close(r));
    });
    const once = (c, ev, ms = 5000) => new Promise((resolve, reject) => {
        const t = setTimeout(() => reject(new Error(`timeout waiting for ${ev}`)), ms);
        c.once(ev, (d) => { clearTimeout(t); resolve(d); });
    });
    const TRANSPORTS = [['polling only', ['polling']], ['websocket only', ['websocket']], ['polling, then the upgrade (the app\'s)', ['polling', 'websocket']]];

    test.each(TRANSPORTS)('%s: the User-Agent reaches the handshake; gated, updateRequired pushed; gated again after a reconnect', async (_l, transports) => {
        setAndroidMin(FLOOR + 5);
        const UA = andUa(FLOOR + 4);
        const c = connect(transports, UA);
        for (let round = 0; round < 2; round++) {
            const pushed = once(c, 'updateRequired');
            await once(c, 'connect');
            const s = io.sockets.sockets.get(c.id);
            expect(s.handshake.headers['user-agent']).toBe(UA);
            expect(s.data.androidBuild).toBe(FLOOR + 4);
            expect(s.data.appBuild).toBeUndefined();
            let restored = null;
            c.once('restoreSessionResponse', (d) => { restored = d; });
            const reply = once(c, 'signInResponse');
            c.emit('restoreSession', { username: 'Alan', sessionToken: ALAN_TOKEN });
            expect(await reply).toEqual({ success: false, message: expect.stringMatching(/Google Play/) });
            expect(await pushed).toEqual({ message: AND_MSG, url: PLAY_URL });
            expect(s.conn.transport.name).toBe(transports[transports.length - 1]);
            expect(s.handshake.headers['user-agent']).toBe(UA);
            expect(restored).toBeNull();
            c.off();
            if (round === 0) c.io.engine.close();
        }
        expect(gameManager.getOnlineUsernames()).not.toContain('Alan');
        c.close();
    }, 20000);

    test.each(TRANSPORTS)('%s: the floor build, and without the env the lowest build the constant lets in', async (_l, transports) => {
        for (const [min, build] of [[FLOOR + 5, FLOOR + 5], [undefined, LET_IN]]) {
            setAndroidMin(min);
            const c = connect(transports, andUa(build));
            await once(c, 'connect');
            const reply = once(c, 'restoreSessionResponse');
            c.emit('restoreSession', { username: 'Alan', sessionToken: ALAN_TOKEN });
            expect((await reply).success).toBe(true);
            gameManager.removeUserSocket(c.id);
            c.close();
        }
    });
});
