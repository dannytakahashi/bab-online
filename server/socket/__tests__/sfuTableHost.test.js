/**
 * The two hosts of an SFU voice room (server/voice/sfu/sfuRoom.js header):
 * the tournament (its lobby room) and one of its tables, through the real
 * sfu* handlers and a fake Cloudflare. The table hosts here are made by hand:
 * who is in a table's room is voice/tableVoice.js's, not tested here.
 *   - lobby payloads carry exactly the keys, in the order, they always had,
 *     and lobby session tokens are signed over the bare tournament id
 *   - a table's payloads and log lines name its gameId; its roster, session,
 *     token and stats are its own
 *   - an over table leaves t.voiceTables with its last member
 */

const { createMemoryDb } = require('../../testUtils/memoryDb');

const mockDb = { current: null };
jest.mock('../../database', () => ({
    getUsersCollection: () => mockDb.current.users,
    getGameRecordsCollection: () => mockDb.current.gameRecords,
    getReportsCollection: () => mockDb.current.reports,
}));

const contract = require('../../../contract');
const gameManager = require('../../game/GameManager');
const tournamentHandlers = require('../tournamentHandlers');
const voice = require('../voiceHandlers');
const clientInfo = require('../clientInfo');
const sfu = require('../sfuHandlers');
const tableVoice = require('../../voice/tableVoice');
const tournamentVoice = require('../../voice/tournamentVoice');
const sfuRoom = require('../../voice/sfu/sfuRoom');
const cf = require('../../voice/sfu/cloudflareClient');
const sessionToken = require('../../voice/sfu/sessionToken');
const { rateLimiter } = require('../errorHandler');
const { gameLogger, socketLogger, authLogger, logger } = require('../../utils/logger');
const { newIo, kill, newUser } = require('../../testUtils/tournamentDriver');
const { createFakeCloudflare } = require('../../testUtils/fakeCloudflare');

const CAPS = ['avatarUrl', 'casualSpectators', 'tournamentVoice', 'cutForABuck', 'sfuVoice', 'sfuTables'];
const OFFER = { type: 'offer', sdp: ['v=0', 'o=- 1 2 IN IP4 127.0.0.1', 's=-', 't=0 0', 'm=audio 9 UDP/TLS/RTP/SAVPF 111', 'a=mid:0', 'a=sendonly', ''].join('\r\n') };
const ROSTER_KEYS = ['tournamentId', 'bootId', 'rev', 'status', 'cap', 'graceMs', 'self', 'members'];
const MEMBER_KEYS = ['tournamentId', 'bootId', 'rev', 'event', 'member'];
const GRACE_MS = 38000;

let fake;
let savedEnv;
let logs;
let seq = 0;
let req = 0;

beforeEach(() => {
    seq++;
    jest.useFakeTimers();
    mockDb.current = createMemoryDb({ users: [] });
    savedEnv = { ...process.env };
    fake = createFakeCloudflare();
    cf._setFetchForTests(fake.fetch);
    delete process.env.VOICE_SFU_GRACE_MS;
    Object.assign(process.env, fake.env());
    logs = [];
    for (const l of [gameLogger, socketLogger, authLogger, logger]) {
        for (const m of ['error', 'warn', 'info', 'debug']) jest.spyOn(l, m).mockImplementation((msg, meta) => logs.push({ msg, meta }));
    }
    jest.spyOn(console, 'log').mockImplementation(() => {});
});

afterEach(() => {
    for (const id of Array.from(gameManager.tournaments.keys())) gameManager.deleteTournament(id);
    tournamentHandlers._resetCleanupTimersForTests();
    sfuRoom._resetForTests();
    rateLimiter.clearAll?.();
    cf._setFetchForTests(null);
    process.env = savedEnv;
    jest.clearAllTimers();
    jest.useRealTimers();
    jest.restoreAllMocks();
});

/** `n` members of one tournament, all in its lobby's SFU room. */
async function tournament(n) {
    const ctx = newIo();
    const sockets = Array.from({ length: n }, (_, i) => {
        const s = newUser(ctx.io, ctx.log, `h${i}_${seq}`);
        s.data.client = { client: 'web', version: '1', build: null, caps: CAPS };
        s.username = `h${i}_${seq}`;
        voice.rememberBlockList(s, []);
        return s;
    });
    tournamentHandlers.createTournament(sockets[0], ctx.io);
    const t = gameManager.getPlayerTournament(sockets[0].id);
    for (const s of sockets.slice(1)) await tournamentHandlers.joinTournament(s, ctx.io, { tournamentId: t.tournamentId });
    expect(t.voiceRoom.mode).toBe('sfu');
    return { ...ctx, t, sockets };
}

/** `sockets` go from the lobby room to the room of table `gameId`. */
function table(ctx, gameId, sockets) {
    tournamentVoice.leave(ctx.io, ctx.t, sockets.map((s) => s.id));
    const host = {
        kind: 'table', tournamentId: ctx.t.tournamentId, gameId, t: ctx.t, over: false,
        voiceRoom: { mode: 'sfu', order: 0, members: new Map(), sfu: null },
    };
    ctx.t.voiceTables ??= new Map();
    ctx.t.voiceTables.set(gameId, host);
    for (const s of sockets) host.voiceRoom.members.set(s.id, { username: s.username, order: ++host.voiceRoom.order, sfu: true });
    changed(ctx, host);
    return host;
}

function changed(ctx, host) {
    sfuRoom.sync(ctx.io, host);
    tableVoice.reindex(host);
}

function out(ctx, host, s) {
    host.voiceRoom.members.delete(s.id);
    changed(ctx, host);
}

const to = (l) => (typeof l.to === 'string' ? l.to.replace(/^self:/, '') : l.to);
const sent = (ctx, mark, event, sid) => ctx.log.slice(mark).filter((l) => l.event === event && (!sid || to(l) === sid)).map((l) => l.data);

async function ask(ctx, socket, event, data = {}) {
    const requestId = `r${++req}`;
    await sfu[event](socket, ctx.io, { requestId, ...data });
    const replies = sent(ctx, 0, 'sfuReply', socket.id).filter((r) => r.requestId === requestId);
    expect(replies).toHaveLength(1);
    return replies[0];
}

/** A session with the mic pushed and announced. */
async function speak(ctx, s) {
    const r = await ask(ctx, s, 'sfuSession');
    expect(r.ok).toBe(true);
    expect((await ask(ctx, s, 'sfuPush', { sessionId: r.sessionId, offer: OFFER, mid: '0', trackName: 'mic' })).ok).toBe(true);
    await jest.advanceTimersByTimeAsync(0);
    return r;
}

test('the cap sfuTables is known and in the contract; gameId is optional on both payloads', () => {
    expect(clientInfo.KNOWN_CAPS).toContain('sfuTables');
    expect(contract.schema.$defs.clientCapSfuTables).toEqual({ const: 'sfuTables' });
    for (const ev of ['sfuRoster', 'sfuMember']) {
        const { payload } = contract.schema.s2c[ev];
        expect(payload.properties.gameId).toMatchObject({ type: 'string' });
        expect(payload.required).not.toContain('gameId');
    }
});

test('the lobby room: the payload keys in their old order, no gameId, and the token over the bare tournament id', async () => {
    const ctx = await tournament(2);
    const [a, b] = ctx.sockets;
    const s = await speak(ctx, a);
    expect(s.sessionToken).toBe(sessionToken.sign({ tournamentId: ctx.t.tournamentId, username: a.username, sessionId: s.sessionId }));
    tournamentVoice.leave(ctx.io, ctx.t, b.id);
    const rosters = sent(ctx, 0, 'sfuRoster');
    const members = sent(ctx, 0, 'sfuMember');
    expect(rosters.map((r) => r.status)).toEqual(['admitted', 'admitted', 'out']);
    expect(members.map((m) => m.event)).toEqual(['joined', 'session', 'published', 'left']);
    for (const r of rosters) expect(Object.keys(r)).toEqual(ROSTER_KEYS);
    for (const m of members) expect(Object.keys(m)).toEqual(MEMBER_KEYS);
});

test('a table\'s room beside the lobby\'s: its own roster and tracks, every payload and log line names its gameId', async () => {
    const ctx = await tournament(4);
    const [a, b, c, d] = ctx.sockets;
    const { tournamentId } = ctx.t;
    const mark = ctx.log.length;
    const host = table(ctx, 'g1', [c, d]);
    // out of the lobby room first, then the table's roster
    expect(sent(ctx, mark, 'sfuRoster', d.id).map((r) => [r.gameId, r.status])).toEqual([[undefined, 'out'], ['g1', 'admitted']]);
    expect(Object.keys(sent(ctx, mark, 'sfuRoster', d.id)[1])).toEqual(['tournamentId', 'gameId', ...ROSTER_KEYS.slice(1)]);
    expect(sent(ctx, mark, 'sfuRoster', d.id)[1].members.map((m) => m.username)).toEqual([c.username]);
    expect(sfuRoom.memberOf(c.id).t).toBe(host);
    expect(sfuRoom.memberOf(a.id).t).toBe(ctx.t);

    const lobbyMark = ctx.log.length;
    logs.length = 0;
    const sc = await speak(ctx, c);
    expect(sent(ctx, lobbyMark, 'sfuMember', d.id).map((m) => [m.tournamentId, m.gameId, m.event])).toEqual([[tournamentId, 'g1', 'session'], [tournamentId, 'g1', 'published']]);
    for (const s of [a, b]) expect(sent(ctx, lobbyMark, 'sfuMember', s.id)).toEqual([]);
    const lines = logs.filter((l) => /^Voice SFU/.test(l.msg));
    expect(lines.length).toBeGreaterThan(2);
    for (const l of lines) expect(l.meta).toMatchObject({ tournamentId, gameId: 'g1' });

    // a pull works inside the room and not from the lobby's
    const track = { sessionId: sc.sessionId, trackName: 'mic' };
    const sd = await ask(ctx, d, 'sfuSession');
    expect((await ask(ctx, d, 'sfuPull', { sessionId: sd.sessionId, tracks: [track] })).tracks[0]).toMatchObject({ username: c.username, errorCode: null });
    const sa = await ask(ctx, a, 'sfuSession');
    expect((await ask(ctx, a, 'sfuPull', { sessionId: sa.sessionId, tracks: [track] })).tracks[0]).toMatchObject({ username: null, errorCode: 'not_in_room' });

    // stats: one line per room
    logs.length = 0;
    sfuRoom.logAllStats('shutdown');
    expect(logs.filter((l) => l.msg === 'Voice SFU: room stats').map((l) => [l.meta.gameId, l.meta.members])).toEqual([[undefined, 2], ['g1', 2]]);
});

test('a session token proves nothing in another room of the same tournament', async () => {
    const ctx = await tournament(2);
    const [, b] = ctx.sockets;
    const lobby = await ask(ctx, b, 'sfuSession');
    const one = table(ctx, 'g1', [b]);
    const resume = (r) => ask(ctx, b, 'sfuResume', { sessionId: r.sessionId, sessionToken: r.sessionToken, trackName: null, mid: null });
    expect(await resume(lobby)).toMatchObject({ ok: false, error: { code: 'bad_token' } });
    const mine = await ask(ctx, b, 'sfuSession');
    expect(await resume(mine)).toMatchObject({ ok: true });
    out(ctx, one, b);
    table(ctx, 'g2', [b]);
    expect(await resume(mine)).toMatchObject({ ok: false, error: { code: 'bad_token' } });
});

test('a block made at a table parts the pair there', async () => {
    const ctx = await tournament(2);
    const [a, b] = ctx.sockets;
    table(ctx, 'g1', [a, b]);
    const mark = ctx.log.length;
    voice.rememberBlockList(a, [b.username]);
    expect(sent(ctx, mark, 'sfuMember').map((m) => [m.gameId, m.event, m.member.username])).toEqual([['g1', 'left', b.username], ['g1', 'left', a.username]]);
    expect(sfuRoom.blockedPairFound(ctx.io, a.id, b.id)).toBe(true);
});

test('an over table goes with its last member, one away only after its grace; a table still in play stays', async () => {
    const ctx = await tournament(3);
    const [a, b, c] = ctx.sockets;
    const live = table(ctx, 'g0', [c]);
    out(ctx, live, c);
    expect(ctx.t.voiceTables.get('g0')).toBe(live);

    const host = table(ctx, 'g1', [a, b]);
    host.over = true;
    await ask(ctx, a, 'sfuSession');
    out(ctx, host, b);
    expect(ctx.t.voiceTables.has('g1')).toBe(true);
    // a drops with a session: listed as reconnecting, so the room is not empty
    kill(ctx.io, a);
    out(ctx, host, a);
    expect(host.voiceRoom.sfu.entries.size).toBe(1);
    await jest.advanceTimersByTimeAsync(GRACE_MS - 1000);
    expect(ctx.t.voiceTables.has('g1')).toBe(true);
    await jest.advanceTimersByTimeAsync(2000);
    expect(ctx.t.voiceTables.has('g1')).toBe(false);
    expect(tableVoice.hosts()).toEqual([live]);
    expect(sfuRoom.memberOf(b.id)).toBeNull();
});
