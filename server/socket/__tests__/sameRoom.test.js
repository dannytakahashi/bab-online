/**
 * "Same room" voice, the server (server/voice/sameRoom.js; docs/claude/voice.md
 * "Same room"), through the real handlers on stub io / sockets, the in-memory
 * DB and fake timers:
 *   - every voice room kind: a game lobby, a casual game with an admitted
 *     voice spectator, a tournament table, a tournament's mesh room, its SFU
 *     room (fake Cloudflare, VOICE_SFU=tournament, cap sfuVoice)
 *   - groups as connected components of marked pairs: transitivity, the
 *     note's Undo (one edge), a panel removal (all of a person's edges), "I am
 *     not in this room", a 2-group dissolving, the 20-person ceiling
 *   - change notes only to the people whose group changed (with `with` for
 *     the indirect ones), none for a restore or a no-op
 *   - refusals (refused: true) and silent drops (invalid, the limit, no cap,
 *     SAME_ROOM=off, not signed in)
 *   - peers (capable over every socket in the room), blocks both ways and
 *     across a merge, a block made after grouping
 *   - lifetime: the apart-grace across a reconnect, the lobby -> game start,
 *     play again, tournament tables; dropped after it when someone leaves
 *   - bootId and restore after a restart
 *   - the same-network hint: IPv4 and IPv6 /64, once per pair, the limits,
 *     never an address in a payload or a log line
 *   - a socket without the cap never gets either event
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
const tournamentHandlers = require('../tournamentHandlers');
const safety = require('../safetyHandlers');
const clientInfo = require('../clientInfo');
const voice = require('../voiceHandlers');
const gameVoice = require('../../voice/gameVoice');
const sameRoom = require('../../voice/sameRoom');
const sfuRoom = require('../../voice/sfu/sfuRoom');
const sfuConfig = require('../../voice/sfu/config');
const cf = require('../../voice/sfu/cloudflareClient');
const { bootId } = require('../../utils/instanceId');
const { rateLimiter } = require('../errorHandler');
const { Phase } = require('../../game/GamePhase');
const { gameLogger, socketLogger, authLogger, logger } = require('../../utils/logger');
const { newIo, kill, newUser, liveTables, advanceUntil } = require('../../testUtils/tournamentDriver');
const { startLobbyGame, playLobbyGame } = require('../../testUtils/playAgainDriver');
const { createFakeCloudflare } = require('../../testUtils/fakeCloudflare');

const BASE = ['avatarUrl', 'casualSpectators', 'playAgain', 'assist', 'tutorial', 'shoulderView', 'tournamentVoice', 'tournamentVoiceStatus', 'tournamentPairings', 'cutForABuck'];
const CAPS = {
    same: [...BASE, 'sameRoom'],
    old: BASE, // an app without Same room
    sfu: [...BASE, 'sfuVoice', 'sameRoom'],
};
const ENV_KEYS = ['SAME_ROOM', 'VOICE_SFU', 'CF_SFU_APP_ID', 'CF_SFU_APP_SECRET', 'CF_SFU_API_BASE', 'VOICE_SFU_GRACE_MS', 'BID_CLOCK'];
const SAME_EVENTS = new Set(['voiceSameRoom', 'voiceSameRoomHint']);
// TEST-NET / documentation addresses only
const IP_HOME = '203.0.113.7';
const IP_OTHER = '198.51.100.9';
const V6_HOME_A = '2001:db8:1:2::10';
const V6_HOME_B = '2001:db8:1:2:aaaa::20';
const V6_OTHER = '2001:db8:1:3::10';

let seq = 0;
let savedEnv;
let logs;
let ctx;
let capless;
let fake;

beforeEach(() => {
    seq++;
    jest.useFakeTimers();
    mockDb.current = createMemoryDb({ users: [] });
    savedEnv = Object.fromEntries(ENV_KEYS.map((k) => [k, process.env[k]]));
    for (const k of ENV_KEYS) delete process.env[k];
    process.env.BID_CLOCK = 'off';
    sameRoom._resetForTests();
    logs = [];
    for (const l of [gameLogger, socketLogger, authLogger, logger]) {
        for (const m of ['error', 'warn', 'info', 'debug']) jest.spyOn(l, m).mockImplementation((msg, meta) => logs.push({ level: m, msg, meta }));
    }
    for (const m of ['log', 'warn']) jest.spyOn(console, m).mockImplementation(() => {});
    ctx = newIo();
    capless = new Set();
});

afterEach(() => {
    // 11. never an emit to a socket without the cap
    const leaked = ctx.log.filter((l) => SAME_EVENTS.has(l.event) && capless.has(String(l.to).replace(/^self:/, '')));
    expect(leaked).toEqual([]);
    // no error logged by the feature
    expect(logs.filter((l) => l.level === 'error')).toEqual([]);
    for (const id of Array.from(gameManager.games.keys())) gameManager.abortGame(id);
    for (const id of Array.from(gameManager.tournaments.keys())) gameManager.deleteTournament(id);
    for (const sid of Array.from(gameManager.lobbyGrace.keys())) gameManager._clearLobbyGrace(sid);
    gameManager.lobbies.clear();
    gameManager.playerLobbies.clear();
    gameManager.spectatorGames.clear();
    tournamentHandlers._resetCleanupTimersForTests();
    sfuRoom._resetForTests();
    sameRoom._resetForTests();
    cf._setFetchForTests(null);
    rateLimiter.clearAll?.();
    for (const [k, v] of Object.entries(savedEnv)) {
        if (v === undefined) delete process.env[k];
        else process.env[k] = v;
    }
    jest.clearAllTimers();
    jest.useRealTimers();
    jest.restoreAllMocks();
});

/** A signed-in socket (block list loaded unless null) that said hello with `caps`. */
function person(name, { caps = CAPS.same, blocked = [], ip = null, username = null } = {}) {
    const s = newUser(ctx.io, ctx.log, username || name);
    s.username = username || name;
    if (blocked !== null) voice.rememberBlockList(s, blocked);
    clientInfo.handle(s, ctx.io, { client: 'web', version: '1', caps });
    if (!caps.includes('sameRoom')) capless.add(s.id);
    if (ip) s.data.clientIp = ip;
    return s;
}
const names = (k) => Array.from({ length: k }, (_, i) => `u${seq}_${i + 1}`);

/** socks[0] creates a lobby, the rest join it. */
function lobbyOf(socks) {
    mainRoomHandlers.createLobby(socks[0], ctx.io, { name: 'Family' });
    const lobby = gameManager.getPlayerLobby(socks[0].id);
    for (const s of socks.slice(1)) mainRoomHandlers.joinLobby(s, ctx.io, { lobbyId: lobby.id });
    return lobby;
}

const C = (rank, suit) => ({ rank, suit });
/** A seated casual game in PLAYING with its voice room (gameVoice.initCasualVoice). */
function casualGame(socks) {
    const game = gameManager.createGame(socks.map((s) => s.id));
    socks.forEach((s, i) => game.addPlayer(s.id, s.username, i + 1, 1, false));
    socks.forEach((s) => s.join(game.roomName));
    game.currentHand = 1;
    socks.forEach((s, i) => game.setHand(s.id, [C(String(i + 2), 'hearts')]));
    game.trump = C('A', 'spades');
    game.forcePhase('PLAYING');
    gameVoice.initCasualVoice(game, { host: socks[0].username, io: ctx.io });
    return game;
}

/** A tournament made by socks[0], joined by the rest (its lobby screen: the tournament's voice room). */
async function tournamentOf(socks) {
    tournamentHandlers.createTournament(socks[0], ctx.io);
    const t = gameManager.getPlayerTournament(socks[0].id);
    for (const s of socks.slice(1)) await tournamentHandlers.joinTournament(s, ctx.io, { tournamentId: t.tournamentId });
    return t;
}

async function startRound1(t, socks) {
    for (const s of socks) tournamentHandlers.tournamentReady(s, ctx.io);
    const creator = socks.find((s) => s.id === t.createdBy);
    const starting = tournamentHandlers.beginTournament(creator, ctx.io);
    await advanceUntil(() => liveTables(t).length > 0 &&
        liveTables(t).every((g) => [Phase.BIDDING, Phase.PLAYING].includes(g.stage)), 100, 120000);
    await starting;
    return liveTables(t);
}

const to = (l) => String(l.to).replace(/^self:/, '');
const mark = () => ctx.log.length;
/** voiceSameRoom payloads to `s` since `from`. */
const states = (s, from = 0) => ctx.log.slice(from).filter((l) => l.event === 'voiceSameRoom' && to(l) === s.id).map((l) => l.data);
const lastState = (s, from = 0) => states(s, from).pop();
const hints = (s, from = 0) => ctx.log.slice(from).filter((l) => l.event === 'voiceSameRoomHint' && to(l) === s.id).map((l) => l.data.username);
const get = (s) => voice.getVoiceSameRoom(s, ctx.io, undefined);
const set = (s, data) => voice.setVoiceSameRoom(s, ctx.io, data);
/** The tournament voice on the fake Cloudflare SFU (VOICE_SFU=tournament): rooms of up to 100. */
function sfuOn() {
    fake = createFakeCloudflare();
    cf._setFetchForTests(fake.fetch);
    Object.assign(process.env, fake.env());
    sfuConfig._resetWarningsForTests();
}
const groupOf = (s) => {
    const from = mark();
    get(s);
    return lastState(s, from)?.group;
};
const edges = () => sameRoom._edges().map((e) => `${e.a}+${e.b}`).sort();
/** Advance fake time by `ms` in sweep-sized steps (the sweep runs every 10 s). */
async function pass(ms) {
    await jest.advanceTimersByTimeAsync(ms);
}

// ==================== 1. every voice room kind ====================

describe('1. every voice room kind', () => {
    test('a game lobby: get answers group [] and peers; a mark groups both, the target gets the note', () => {
        const [a, b] = names(2).map((n) => person(n));
        lobbyOf([a, b]);
        let m = mark();
        get(a);
        expect(states(a, m)).toEqual([{ bootId, group: [], peers: [{ username: b.username, capable: true }] }]);
        expect(sameRoom.contextOf(a.id)).toMatch(/^lobby:/);
        m = mark();
        set(a, { username: b.username, on: true });
        expect(states(a, m)).toEqual([{ bootId, group: [b.username], ack: { username: b.username, on: true } }]);
        expect(states(b, m)).toEqual([{ bootId, group: [a.username], change: { by: a.username, on: true } }]);
        expect(logs.some((l) => l.msg === 'Voice same room' && l.level === 'info' && l.meta.by === a.username && l.meta.size === 2)).toBe(true);
    });

    test('a casual game: a player and an admitted voice spectator (a family lobby\'s watcher) may group', () => {
        const socks = names(5).map((n) => person(n));
        const game = casualGame(socks.slice(0, 4));
        const x = socks[4];
        gameManager.addSpectator(ctx.io, game, x.id, x.username, 1);
        expect(gameVoice.admitVoiceSpectator(ctx.io, game, x.id, { announce: true })).toBe(true);
        const m = mark();
        set(socks[0], { username: x.username, on: true });
        expect(lastState(x, m)).toEqual({ bootId, group: [socks[0].username], change: { by: socks[0].username, on: true } });
        expect(sameRoom.contextOf(x.id)).toBe(`game:${game.gameId}`);
        expect(groupOf(socks[1])).toEqual([]);
    });

    test('a tournament table: two players at one table; the context is the tournament\'s', async () => {
        const socks = names(4).map((n) => person(n));
        const t = await tournamentOf(socks);
        const [table] = await startRound1(t, socks);
        expect(sameRoom.contextOf(socks[0].id)).toBe(`tour:${t.tournamentId}`);
        expect(gameVoice.voiceRoomOf(socks[0].id)).toBe(`game:${table.gameId}`);
        const m = mark();
        set(socks[0], { username: socks[1].username, on: true });
        expect(lastState(socks[0], m).group).toEqual([socks[1].username]);
        expect(lastState(socks[1], m).change).toEqual({ by: socks[0].username, on: true });
    });

    test('a tournament\'s mesh voice room (its lobby screen)', async () => {
        const [a, b] = names(2).map((n) => person(n));
        const t = await tournamentOf([a, b]);
        expect(gameVoice.voiceRoomOf(a.id)).toBe(`tournament:${t.tournamentId}`);
        const m = mark();
        set(b, { username: a.username, on: true });
        expect(lastState(b, m).group).toEqual([a.username]);
        expect(groupOf(a)).toEqual([b.username]);
    });

    test('a tournament\'s SFU room (VOICE_SFU=tournament, cap sfuVoice)', async () => {
        fake = createFakeCloudflare();
        cf._setFetchForTests(fake.fetch);
        Object.assign(process.env, fake.env());
        sfuConfig._resetWarningsForTests();
        const [a, b] = names(2).map((n) => person(n, { caps: CAPS.sfu }));
        const t = await tournamentOf([a, b]);
        expect(gameVoice.voiceRoomOf(a.id)).toBe(`sfu:${t.tournamentId}`);
        expect(sameRoom.contextOf(a.id)).toBe(`tour:${t.tournamentId}`);
        let m = mark();
        get(a);
        expect(lastState(a, m).peers).toEqual([{ username: b.username, capable: true }]);
        m = mark();
        set(a, { username: b.username, on: true });
        expect(lastState(b, m)).toEqual({ bootId, group: [a.username], change: { by: a.username, on: true } });
        // leaving the tournament (the SFU room) drops the pair after the grace
        await tournamentHandlers.leaveTournament(b, ctx.io);
        m = mark();
        await pass(sameRoom.graceMs() + sameRoom.SWEEP_MS);
        expect(edges()).toEqual([]);
        expect(lastState(a, m).group).toEqual([]);
        expect(logs.some((l) => l.msg === 'Voice same room: dropped' && l.meta.why === 'apart')).toBe(true);
    });
});

// ==================== 2. groups: transitivity ====================

describe('2. groups are connected components', () => {
    test('A+B, then C marks A: {A, B, C}; every member gets its group; B is told by `with`', () => {
        const [a, b, c] = names(3).map((n) => person(n));
        lobbyOf([a, b, c]);
        set(a, { username: b.username, on: true });
        const m = mark();
        set(c, { username: a.username, on: true });
        expect(lastState(c, m)).toEqual({ bootId, group: [a.username, b.username].sort(), ack: { username: a.username, on: true } });
        // A was marked: the direct note
        expect(lastState(a, m)).toEqual({ bootId, group: [b.username, c.username].sort(), change: { by: c.username, on: true } });
        // B joined C through A: told who joined
        expect(lastState(b, m)).toEqual({ bootId, group: [a.username, c.username].sort(), change: { by: c.username, on: true, with: [c.username] } });
        expect(edges()).toHaveLength(2);
    });
});

describe('the 20-person ceiling', () => {
    test('a group of 20; a mark that makes 21 is refused, and a mutual restore that would is a silent no-op', async () => {
        sfuOn();
        const socks = names(21).map((n) => person(n, { caps: CAPS.sfu }));
        await tournamentOf(socks);
        const [a] = socks;
        for (const s of socks.slice(1, 20)) set(a, { username: s.username, on: true });
        expect(groupOf(a)).toHaveLength(19);
        let m = mark();
        set(a, { username: socks[20].username, on: true });
        expect(lastState(a, m)).toEqual({ bootId, group: expect.any(Array), ack: { username: socks[20].username, on: true }, refused: true });
        expect(lastState(a, m).group).toHaveLength(19);
        // both ends restore each other: the pair would make 21, so it is let go (ack, no refused)
        sameRoom._resetForTests();
        for (const x of socks) rateLimiter.clearSocket(x.id);
        for (const s of socks.slice(1, 20)) {
            set(a, { username: s.username, on: true, restore: true });
            set(s, { username: a.username, on: true, restore: true });
        }
        expect(groupOf(a)).toHaveLength(19);
        set(a, { username: socks[20].username, on: true, restore: true });
        m = mark();
        set(socks[20], { username: a.username, on: true, restore: true });
        expect(lastState(socks[20], m)).toEqual({ bootId, group: [], ack: { username: a.username, on: true } });
        expect(edges()).toHaveLength(19);
    });
});

// ==================== 3. undo ====================

describe('3. undo', () => {
    test('the note\'s Undo (link) removes only the by-me edge: the target\'s real room-mate stays', () => {
        // Dad and Grandpa sit together; Mom (remote) marks Dad by mistake
        const [mom, dad, gpa] = names(3).map((n) => person(n));
        lobbyOf([mom, dad, gpa]);
        set(dad, { username: gpa.username, on: true });
        set(mom, { username: dad.username, on: true });
        expect(groupOf(gpa)).toEqual([dad.username, mom.username].sort());
        const m = mark();
        set(dad, { username: mom.username, on: false, link: true });
        expect(lastState(dad, m)).toEqual({ bootId, group: [gpa.username], ack: { username: mom.username, on: false } });
        expect(lastState(mom, m)).toEqual({ bootId, group: [], change: { by: dad.username, on: false } });
        expect(lastState(gpa, m)).toEqual({ bootId, group: [dad.username], change: { by: dad.username, on: false, with: [mom.username] } });
        expect(edges()).toEqual([[dad.username, gpa.username].sort().join('+')]);
    });

    test('a panel tap on X: X leaves, the rest stay one group; "I am not in this room" the same; a 2-group dissolves', () => {
        const [a, b, c] = names(3).map((n) => person(n));
        lobbyOf([a, b, c]);
        set(a, { username: b.username, on: true });
        set(b, { username: c.username, on: true });
        let m = mark();
        // c removes b from the group (b's two edges): a and c stay together
        set(c, { username: b.username, on: false });
        expect(edges()).toEqual([[a.username, c.username].sort().join('+')]);
        expect(lastState(c, m)).toEqual({ bootId, group: [a.username], ack: { username: b.username, on: false } });
        expect(lastState(b, m)).toEqual({ bootId, group: [], change: { by: c.username, on: false } });
        expect(lastState(a, m)).toEqual({ bootId, group: [c.username], change: { by: c.username, on: false, with: [b.username] } });
        // b back in; then b says "I am not in this room": a and c stay
        set(a, { username: b.username, on: true });
        m = mark();
        set(b, { username: b.username, on: false });
        expect(edges()).toEqual([[a.username, c.username].sort().join('+')]);
        expect(lastState(b, m)).toEqual({ bootId, group: [], ack: { username: b.username, on: false } });
        expect(lastState(a, m)).toEqual({ bootId, group: [c.username], change: { by: b.username, on: false, with: [b.username] } });
        expect(lastState(c, m)).toEqual({ bootId, group: [a.username], change: { by: b.username, on: false, with: [b.username] } });
        // a 2-group dissolves
        m = mark();
        set(c, { username: a.username, on: false });
        expect(edges()).toEqual([]);
        expect(lastState(a, m)).toEqual({ bootId, group: [], change: { by: c.username, on: false } });
    });

    test('the hub leaves (Mom marked Dad and Grandpa): a panel tap on Mom, or Mom unmarking herself, keeps Dad and Grandpa together', () => {
        const [mom, dad, gpa] = names(3).map((n) => person(n));
        lobbyOf([mom, dad, gpa]);
        set(mom, { username: dad.username, on: true });
        set(mom, { username: gpa.username, on: true });
        let m = mark();
        set(dad, { username: mom.username, on: false });
        expect(edges()).toEqual([[dad.username, gpa.username].sort().join('+')]);
        expect(lastState(dad, m)).toEqual({ bootId, group: [gpa.username], ack: { username: mom.username, on: false } });
        expect(lastState(gpa, m)).toEqual({ bootId, group: [dad.username], change: { by: dad.username, on: false, with: [mom.username] } });
        expect(lastState(mom, m)).toEqual({ bootId, group: [], change: { by: dad.username, on: false } });
        sameRoom._resetForTests();
        set(mom, { username: dad.username, on: true });
        set(mom, { username: gpa.username, on: true });
        m = mark();
        set(mom, { username: mom.username, on: false });
        expect(edges()).toEqual([[dad.username, gpa.username].sort().join('+')]);
        expect(lastState(gpa, m)).toEqual({ bootId, group: [dad.username], change: { by: mom.username, on: false, with: [mom.username] } });
    });

    test('a relink never joins a blocked pair, and prefers people who share a room', async () => {
        // Mom marked Dad, Grandma and Uncle; Dad blocked Grandma afterwards
        const [mom, dad, gma, unc] = names(4);
        const sm = person(mom);
        const sd = person(dad);
        const sg = person(gma);
        const su = person(unc);
        lobbyOf([sm, sd, sg, su]);
        for (const x of [dad, gma, unc]) set(sm, { username: x, on: true });
        await safety.blockUser(sd, ctx.io, { username: gma });
        set(sm, { username: mom, on: false });
        // one group still (through Uncle), never a Dad-Grandma edge
        expect(edges()).not.toContain([dad, gma].sort().join('+'));
        expect(edges()).toHaveLength(2);
        expect(groupOf(su)).toEqual([dad, gma].sort());
        expect(groupOf(sd)).toEqual([unc]);
    });

    test('undoing someone not in my group is a no-op (ack, never refused, nobody else told)', () => {
        const [a, b, c] = names(3).map((n) => person(n));
        lobbyOf([a, b, c]);
        set(b, { username: c.username, on: true });
        const m = mark();
        set(a, { username: b.username, on: false });
        expect(ctx.log.slice(m).filter((l) => l.event === 'voiceSameRoom').map((l) => [to(l), l.data])).toEqual([[a.id, { bootId, group: [], ack: { username: b.username, on: false } }]]);
        expect(edges()).toHaveLength(1);
    });
});

// ==================== 4. change notes ====================

describe('4. change notes', () => {
    test('only to people whose group changed; a no-op mark (already one group) sends none', () => {
        const [a, b, c, d] = names(4).map((n) => person(n));
        lobbyOf([a, b, c, d]);
        set(a, { username: b.username, on: true });
        set(b, { username: c.username, on: true });
        const m = mark();
        set(c, { username: a.username, on: true });
        expect(edges()).toHaveLength(3);
        expect(ctx.log.slice(m).filter((l) => l.event === 'voiceSameRoom').map((l) => to(l))).toEqual([c.id]);
        expect(states(d, 0)).toEqual([]);
    });
});

// ==================== 5. refusals ====================

describe('5. refusals: refused: true to the sender only', () => {
    test('another room, myself, a name with no socket', () => {
        const [a, b, c, d] = names(4).map((n) => person(n));
        lobbyOf([a, b]);
        lobbyOf([c, d]);
        for (const target of [c.username, a.username, 'nobody_here']) {
            const m = mark();
            set(a, { username: target, on: true });
            expect(ctx.log.slice(m).filter((l) => SAME_EVENTS.has(l.event)).map((l) => [to(l), l.data])).toEqual([[a.id, { bootId, group: [], ack: { username: target, on: true }, refused: true }]]);
        }
        expect(edges()).toEqual([]);
        expect(logs.filter((l) => l.msg === 'Voice same room: refused').map((l) => l.meta.reason)).toEqual(['not_here', 'self', 'not_here']);
    });

    test('blocked either way, and an unloaded block list (fail closed)', () => {
        const [a, b, c] = names(3);
        const sa = person(a, { blocked: [b] });
        const sb = person(b);
        const sc = person(c, { blocked: null });
        lobbyOf([sa, sb, sc]);
        // sc's list is not loaded yet (the voice check loads it)
        delete sc.data.blockedUsers;
        for (const [from, target] of [[sa, b], [sb, a], [sb, c]]) {
            const m = mark();
            set(from, { username: target, on: true });
            expect(lastState(from, m).refused).toBe(true);
        }
        expect(edges()).toEqual([]);
    });

    test('a merge that would hold a blocked pair is refused (Dad blocked Grandma; Mom, grouped with Dad, marks Grandma)', () => {
        const [mom, dad, gma] = names(3);
        const sm = person(mom);
        const sd = person(dad, { blocked: [gma] });
        const sg = person(gma);
        lobbyOf([sm, sd, sg]);
        set(sm, { username: dad, on: true });
        const m = mark();
        set(sm, { username: gma, on: true });
        expect(lastState(sm, m)).toEqual({ bootId, group: [dad], ack: { username: gma, on: true }, refused: true });
        expect(states(sg, m)).toEqual([]);
    });

    test('an unmark of someone hidden by a block is a no-op, and no note ever names a blocked person', async () => {
        // Mom grouped Dad and Grandma; Dad blocked Grandma afterwards (the group stays, the pair hidden)
        const [mom, dad, gma] = names(3).map((n) => person(n));
        lobbyOf([mom, dad, gma]);
        set(mom, { username: dad.username, on: true });
        set(mom, { username: gma.username, on: true });
        await safety.blockUser(dad, ctx.io, { username: gma.username });
        let m = mark();
        set(dad, { username: gma.username, on: false });
        expect(edges()).toHaveLength(2);
        expect(states(gma, m)).toEqual([]);
        expect(lastState(dad, m)).toEqual({ bootId, group: [mom.username], ack: { username: gma.username, on: false } });
        // Dad leaving the group himself: Grandma never saw Dad in it, so she gets nothing
        m = mark();
        set(dad, { username: dad.username, on: false });
        expect(states(gma, m)).toEqual([]);
        expect(lastState(mom, m).change).toEqual({ by: dad.username, on: false, with: [dad.username] });
    });

    test('a note never names someone either side blocks: Dad taps Mom out, Grandma (blocked by Dad) gets only her group', async () => {
        const [mom, dad, gma] = names(3).map((n) => person(n));
        lobbyOf([mom, dad, gma]);
        set(mom, { username: dad.username, on: true });
        set(mom, { username: gma.username, on: true });
        await safety.blockUser(dad, ctx.io, { username: gma.username });
        const m = mark();
        set(dad, { username: mom.username, on: false });
        // Dad and Grandma cannot be linked again (the block): three apart
        expect(edges()).toEqual([]);
        expect(states(gma, m)).toEqual([{ bootId, group: [] }]);
        expect(lastState(mom, m)).toEqual({ bootId, group: [], change: { by: dad.username, on: false } });
    });

    test('a block made after grouping drops the pair at once', async () => {
        const [a, b] = names(2).map((n) => person(n));
        lobbyOf([a, b]);
        set(a, { username: b.username, on: true });
        const m = mark();
        await safety.blockUser(b, ctx.io, { username: a.username });
        expect(edges()).toEqual([]);
        expect(lastState(a, m)).toEqual({ bootId, group: [] });
        expect(lastState(b, m)).toEqual({ bootId, group: [] });
        expect(logs.some((l) => l.msg === 'Voice same room: dropped' && l.meta.why === 'blocked')).toBe(true);
    });
});

// ==================== 6. silent drops ====================

describe('6. silent drops: nothing sent', () => {
    test('an invalid payload, a socket without the cap, not signed in, not in voice', () => {
        const [a, b] = names(2).map((n) => person(n));
        const old = person('old', { caps: CAPS.old });
        lobbyOf([a, b, old]);
        const m = mark();
        for (const bad of [{}, { username: b.username }, { username: '', on: true }, { username: 'x'.repeat(51), on: true }, { username: b.username, on: 'yes' }, { username: b.username, on: true, restore: 1 }, null, 'x']) set(a, bad);
        set(old, { username: a.username, on: true });
        get(old);
        // a socket that never signed in
        const anon = require('../../testUtils/gameDriver').makeSocket(`anon${seq}`, ctx.log, ctx.io);
        clientInfo.handle(anon, ctx.io, { client: 'web', version: '1', caps: CAPS.same });
        get(anon);
        set(anon, { username: a.username, on: true });
        const lone = person('lone');
        set(lone, { username: a.username, on: true, restore: true });
        expect(ctx.log.slice(m).filter((l) => SAME_EVENTS.has(l.event))).toEqual([]);
        expect(edges()).toEqual([]);
    });

    test('a signed-in socket outside voice still gets an answer (its group, peers []): no answer means switched off', () => {
        const [a, b] = names(2).map((n) => person(n));
        lobbyOf([a, b]);
        set(a, { username: b.username, on: true });
        mainRoomHandlers.joinMainRoom(b, ctx.io);
        expect(gameVoice.voiceRoomOf(b.id)).toBeNull();
        const m = mark();
        get(b);
        expect(states(b, m)).toEqual([{ bootId, group: [a.username], peers: [] }]);
        expect(hints(b, m)).toEqual([]);
    });

    test('over the limits: getVoiceSameRoom 30 / 10 s, setVoiceSameRoom 20 / 30 s, never serverError', () => {
        expect(rateLimiter.limits.getVoiceSameRoom).toEqual({ max: 30, windowMs: 10000 });
        expect(rateLimiter.limits.setVoiceSameRoom).toEqual({ max: 20, windowMs: 30000 });
        const [a, b] = names(2).map((n) => person(n));
        lobbyOf([a, b]);
        let m = mark();
        for (let i = 0; i < 31; i++) get(a);
        expect(states(a, m)).toHaveLength(30);
        m = mark();
        for (let i = 0; i < 21; i++) set(a, { username: b.username, on: i % 2 === 0 });
        expect(states(a, m).filter((p) => p.ack)).toHaveLength(20);
        expect(ctx.log.filter((l) => l.event === 'serverError')).toEqual([]);
    });

    test('SAME_ROOM=off: no reply, no change, no sweep, no hint; nohint: everything but the hint', async () => {
        const [a, b] = names(2).map((n) => person(n, { ip: IP_HOME }));
        lobbyOf([a, b]);
        set(a, { username: b.username, on: true });
        process.env.SAME_ROOM = 'off';
        let m = mark();
        get(a);
        set(b, { username: b.username, on: false });
        await lobbyHandlers.leaveLobby(b, ctx.io);
        await pass(sameRoom.graceMs() + 20000);
        expect(ctx.log.slice(m).filter((l) => SAME_EVENTS.has(l.event))).toEqual([]);
        expect(edges()).toHaveLength(1);
        process.env.SAME_ROOM = 'nohint';
        const [c, d] = names(2).map((n) => person(`${n}x`, { ip: IP_HOME }));
        lobbyOf([c, d]);
        m = mark();
        get(c);
        expect(states(c, m)).toHaveLength(1);
        expect(hints(c, m)).toEqual([]);
        expect(hints(d, m)).toEqual([]);
    });
});

// ==================== 7. peers ====================

describe('7. peers', () => {
    test('capable over every socket in my room; blocked pairs and other rooms left out', () => {
        const [a, b, c, d, e, f] = names(6);
        const sa = person(a, { blocked: [e] });
        const sb = person(b);
        const sc = person(c, { caps: CAPS.old });
        const sd = person(d);
        const se = person(e);
        const sf = person(f, { blocked: [a] });
        lobbyOf([sa, sb, sc, sd]);
        lobbyOf([se, sf]);
        const m = mark();
        get(sa);
        const peers = lastState(sa, m).peers;
        expect(peers.find((p) => p.username === b)).toEqual({ username: b, capable: true });
        expect(peers.find((p) => p.username === c)).toEqual({ username: c, capable: false });
        expect(peers.find((p) => p.username === d)).toEqual({ username: d, capable: true });
        expect(peers.find((p) => p.username === e)).toBeUndefined();
        expect(peers.find((p) => p.username === f)).toBeUndefined();
    });
});

// ==================== 8. lifetime ====================

describe('8. lifetime: the apart-grace', () => {
    test('the grace is max(90 s, VOICE_SFU_GRACE_MS + 10 s)', () => {
        expect(sameRoom.graceMs({})).toBe(90000);
        expect(sameRoom.graceMs({ VOICE_SFU_GRACE_MS: '38000' })).toBe(90000);
        expect(sameRoom.graceMs({ VOICE_SFU_GRACE_MS: '120000' })).toBe(130000);
    });

    test('a disconnect and a reconnect within the seat grace keep the group (a casual game)', async () => {
        const socks = names(4).map((n) => person(n));
        casualGame(socks);
        set(socks[0], { username: socks[1].username, on: true });
        kill(ctx.io, socks[1]);
        await pass(50000);
        // the group is still sent while b is away (in its grace)
        expect(groupOf(socks[0])).toEqual([socks[1].username]);
        const back = person('back', { username: socks[1].username });
        const game = gameManager.getPlayerGame(socks[0].id);
        await require('../reconnectHandlers').rejoinGame(back, ctx.io, { gameId: game.gameId, username: socks[1].username });
        expect(gameVoice.voiceRoomOf(back.id)).toBe(`game:${game.gameId}`);
        await pass(sameRoom.graceMs() + 20000);
        expect(edges()).toHaveLength(1);
        expect(groupOf(back)).toEqual([socks[0].username]);
    });

    test('kept across the lobby -> game start and the play-again return', async () => {
        const socks = names(4).map((n) => person(n));
        lobbyOf(socks);
        set(socks[0], { username: socks[1].username, on: true });
        const { game } = await startLobbyGame(ctx.io, socks);
        expect(sameRoom.contextOf(socks[0].id)).toBe(`game:${game.gameId}`);
        await pass(sameRoom.graceMs() + 20000);
        expect(edges()).toHaveLength(1);
        gameManager.abortGame(game.gameId);
    });

    test('a whole lobby game and play again keep it', async () => {
        const socks = names(4).map((n) => person(n));
        lobbyOf(socks);
        set(socks[2], { username: socks[3].username, on: true });
        await playLobbyGame(ctx.io, socks);
        expect(sameRoom.contextOf(socks[2].id)).toMatch(/^lobby:/);
        await pass(sameRoom.graceMs() + 20000);
        expect(edges()).toHaveLength(1);
        expect(groupOf(socks[3])).toEqual([socks[2].username]);
    });

    test('kept across tournament tables (one context per tournament)', async () => {
        const socks = names(8).map((n) => person(n));
        const t = await tournamentOf(socks);
        set(socks[0], { username: socks[1].username, on: true });
        set(socks[2], { username: socks[5].username, on: true });
        const tables = await startRound1(t, socks);
        expect(tables).toHaveLength(2);
        await pass(sameRoom.graceMs() + 20000);
        expect(edges()).toHaveLength(2);
    });

    test('dropped graceMs() after leaveLobby / a spectator leaving / the main room, with pushes', async () => {
        const [a, b, c, d] = names(4).map((n) => person(n));
        lobbyOf([a, b, c]);
        set(a, { username: b.username, on: true });
        set(a, { username: c.username, on: true });
        await lobbyHandlers.leaveLobby(b, ctx.io);
        let m = mark();
        await pass(sameRoom.graceMs() - 15000);
        expect(edges()).toHaveLength(2);
        await pass(30000);
        expect(edges()).toEqual([[a.username, c.username].sort().join('+')]);
        expect(lastState(a, m)).toEqual({ bootId, group: [c.username] });
        expect(lastState(b, m)).toEqual({ bootId, group: [] });
        // c goes to the main room
        mainRoomHandlers.joinMainRoom(c, ctx.io);
        m = mark();
        await pass(sameRoom.graceMs() + 20000);
        expect(edges()).toEqual([]);
        expect(lastState(a, m)).toEqual({ bootId, group: [] });
        // a voice spectator leaving its game
        const socks = names(4).map((n) => person(`${n}g`));
        const game = casualGame(socks);
        gameManager.addSpectator(ctx.io, game, d.id, d.username, 1);
        gameVoice.admitVoiceSpectator(ctx.io, game, d.id, { announce: true });
        set(d, { username: socks[0].username, on: true });
        mainRoomHandlers.joinMainRoom(d, ctx.io);
        expect(gameVoice.voiceRoomOf(d.id)).toBeNull();
        m = mark();
        await pass(sameRoom.graceMs() + 20000);
        expect(edges()).toEqual([]);
        expect(lastState(socks[0], m)).toEqual({ bootId, group: [] });
    });
});

describe('8b. the hub leaves', () => {
    test('Mom marked Dad and Grandpa, then left: after the grace Dad and Grandpa (still together) stay one group, told nothing but the group', async () => {
        const [mom, dad, gpa] = names(3).map((n) => person(n));
        lobbyOf([mom, dad, gpa]);
        set(mom, { username: dad.username, on: true });
        set(mom, { username: gpa.username, on: true });
        await lobbyHandlers.leaveLobby(mom, ctx.io);
        const m = mark();
        await pass(sameRoom.graceMs() + 20000);
        expect(edges()).toEqual([[dad.username, gpa.username].sort().join('+')]);
        expect(lastState(dad, m)).toEqual({ bootId, group: [gpa.username] });
        expect(lastState(gpa, m)).toEqual({ bootId, group: [dad.username] });
        expect(lastState(mom, m)).toEqual({ bootId, group: [] });
        expect(sameRoom._edges()[0].apartSince).toBeNull();
    });

    test('a chain split across two rooms ends as one group per room', async () => {
        // a-b-c-d marked in one lobby; a and c move to one new lobby, b and d to another
        const [a, b, c, d] = names(4).map((n) => person(n));
        lobbyOf([a, b, c, d]);
        set(a, { username: b.username, on: true });
        set(b, { username: c.username, on: true });
        set(c, { username: d.username, on: true });
        for (const s of [a, b, c, d]) await lobbyHandlers.leaveLobby(s, ctx.io);
        lobbyOf([a, c]);
        lobbyOf([b, d]);
        await pass(sameRoom.graceMs() + 20000);
        expect(edges()).toEqual([[a.username, c.username].sort().join('+'), [b.username, d.username].sort().join('+')].sort());
        expect(groupOf(a)).toEqual([c.username]);
        expect(groupOf(d)).toEqual([b.username]);
    });
});

// ==================== 9. bootId and restore ====================

describe('9. bootId and restore', () => {
    test('every payload carries bootId; after a restart (state lost) both ends\' restore marks re-create the group with no note', () => {
        const [a, b] = names(2).map((n) => person(n));
        lobbyOf([a, b]);
        set(a, { username: b.username, on: true });
        sameRoom._resetForTests();
        expect(groupOf(a)).toEqual([]);
        const m = mark();
        set(a, { username: b.username, on: true, restore: true });
        // one end only: it waits, unseen (no ack: a's app keeps b applied; b is told nothing)
        expect(states(a, m)).toEqual([{ bootId, group: [] }]);
        expect(states(b, m)).toEqual([]);
        expect(edges()).toEqual([]);
        set(b, { username: a.username, on: true, restore: true });
        expect(lastState(b, m)).toEqual({ bootId, group: [a.username], ack: { username: a.username, on: true } });
        expect(lastState(a, m)).toEqual({ bootId, group: [b.username] });
        expect([...states(a, m), ...states(b, m)].some((p) => p.change)).toBe(false);
        expect(edges()).toHaveLength(1);
        expect(sameRoom._restores()).toEqual([]);
        expect(ctx.log.filter((l) => l.event === 'voiceSameRoom').every((l) => l.data.bootId === bootId)).toBe(true);
    });

    test('a restore to someone not back yet waits; their restore within the grace makes the pair; else it goes', async () => {
        const [a, b, c] = names(3).map((n) => person(n));
        lobbyOf([a, b]);
        set(a, { username: c.username, on: true, restore: true });
        expect(sameRoom._restores()).toEqual([`${a.username}>${c.username}`]);
        // c comes back into the room and restores a
        mainRoomHandlers.joinLobby(c, ctx.io, { lobbyId: gameManager.getPlayerLobby(a.id).id });
        await pass(30000);
        set(c, { username: a.username, on: true, restore: true });
        expect(edges()).toEqual([[a.username, c.username].sort().join('+')]);
        await pass(sameRoom.graceMs() + 20000);
        expect(edges()).toHaveLength(1);
        // b restores someone who never restores back: gone after the grace, nothing made
        sameRoom._resetForTests();
        set(b, { username: a.username, on: true, restore: true });
        await pass(sameRoom.graceMs() + 20000);
        expect(sameRoom._restores()).toEqual([]);
        expect(edges()).toEqual([]);
        // a blocked restore is a silent no-op (no refused)
        const n = mark();
        await safety.blockUser(a, ctx.io, { username: b.username });
        set(b, { username: a.username, on: true, restore: true });
        expect(states(b, n).some((p) => p.refused)).toBe(false);
        expect(lastState(b, n).ack).toEqual({ username: a.username, on: true });
    });

    test('a restore toward an app without the cap is one-sided: made at once when it is in my room, or when it turns up', async () => {
        const [a, b, o] = names(3);
        const sa = person(a);
        const sb = person(b);
        const so = person(o, { caps: CAPS.old });
        lobbyOf([sa, so, sb]);
        let m = mark();
        set(sa, { username: o, on: true, restore: true });
        expect(lastState(sa, m)).toEqual({ bootId, group: [o], ack: { username: o, on: true } });
        // b's restore while the old app is away: it waits, then the sweep makes it when it is back
        sameRoom._resetForTests();
        await lobbyHandlers.leaveLobby(so, ctx.io);
        m = mark();
        set(sb, { username: o, on: true, restore: true });
        expect(states(sb, m)).toEqual([{ bootId, group: [] }]);
        mainRoomHandlers.joinLobby(so, ctx.io, { lobbyId: gameManager.getPlayerLobby(sa.id).id });
        await pass(sameRoom.SWEEP_MS);
        expect(edges()).toEqual([[b, o].sort().join('+')]);
        expect(lastState(sb, m)).toEqual({ bootId, group: [o] });
    });

    test('griefing: one user restoring a room full of others groups nobody, and nobody hears of it', async () => {
        const socks = names(6).map((n) => person(n));
        await tournamentOf(socks);
        const [g, ...victims] = socks;
        const m = mark();
        for (const v of victims) set(g, { username: v.username, on: true, restore: true });
        expect(edges()).toEqual([]);
        for (const v of victims) expect(states(v, m)).toEqual([]);
        await pass(sameRoom.graceMs() * 3);
        expect(edges()).toEqual([]);
        expect(sameRoom._restores()).toEqual([]);
        for (const v of victims) expect(groupOf(v)).toEqual([]);
        // and once the restart's window is over, even a mutual restore is let go
        set(victims[0], { username: victims[1].username, on: true, restore: true });
        set(victims[1], { username: victims[0].username, on: true, restore: true });
        expect(edges()).toEqual([]);
        expect(logs.filter((l) => l.msg === 'Voice same room: refused').map((l) => l.meta.reason)).toContain('late');
    });

    test('a restore never reaches into another room: someone in another voice context, or two people elsewhere', () => {
        const [a, b, c] = names(3).map((n) => person(n));
        lobbyOf([a]);
        lobbyOf([b]);
        const m = mark();
        set(a, { username: b.username, on: true, restore: true });
        set(a, { username: c.username, on: true, restore: true });
        // b (in another lobby) is refused outright; c (not in voice) waits for a restore c can never send
        expect(states(b, m)).toEqual([]);
        expect(states(c, m)).toEqual([]);
        expect(sameRoom._restores()).toEqual([`${a.username}>${c.username}`]);
        expect(lastState(a, m)).toEqual({ bootId, group: [] });
        expect(logs.some((l) => l.msg === 'Voice same room: refused' && l.meta.reason === 'elsewhere')).toBe(true);
        // b restoring a back from its own lobby: refused the same way
        set(b, { username: a.username, on: true, restore: true });
        expect(edges()).toEqual([]);
    });
});

// ==================== 10. the same-network hint ====================

describe('10. the same-network hint', () => {
    test('IPv4: both capable sides get it once; a second sync never repeats; info log has kind and count only', () => {
        const [a, b, c] = [person(names(3)[0], { ip: IP_HOME }), person(names(3)[1], { ip: IP_HOME }), person(names(3)[2], { ip: IP_OTHER })];
        lobbyOf([a, b, c]);
        const m = mark();
        get(a);
        expect(hints(a, m)).toEqual([b.username]);
        expect(hints(b, m)).toEqual([a.username]);
        expect(hints(c, m)).toEqual([]);
        get(a);
        get(b);
        expect(hints(a, m)).toEqual([b.username]);
        expect(hints(b, m)).toEqual([a.username]);
        const lines = logs.filter((l) => l.msg === 'Voice same room: hint');
        expect(lines.map((l) => l.meta)).toEqual([{ kind: 'lobby', count: 1 }]);
    });

    test('IPv6 by its /64; never twice for a pair, even in a new context; other /64s, null IPs, grouped, blocked, incapable: none', async () => {
        const [a, b, c, d, e, f] = names(6);
        const sa = person(a, { ip: V6_HOME_A });
        const sb = person(b, { ip: V6_HOME_B });
        const sc = person(c, { ip: V6_OTHER });
        const sd = person(d); // no IP (local dev)
        const se = person(e, { ip: V6_HOME_A, caps: CAPS.old });
        const sf = person(f, { ip: V6_HOME_A, blocked: [a] });
        lobbyOf([sa, sb, sc, sd, se, sf]);
        const m = mark();
        get(sa);
        expect(hints(sa, m)).toEqual([sb.username]);
        expect(hints(sb, m)).toEqual([a]);
        for (const s of [sc, sd, se, sf]) expect(hints(s, m)).toEqual([]);
        // the pair in a new context (a game): no repeat (keyed by pair, 12 h)
        await lobbyHandlers.leaveLobby(sa, ctx.io);
        await lobbyHandlers.leaveLobby(sb, ctx.io);
        lobbyOf([sa, sb]);
        const n = mark();
        get(sa);
        expect(hints(sa, n)).toEqual([]);
        // after 12 h it may come again
        jest.setSystemTime(Date.now() + sameRoom.HINT_TTL_MS + 1000);
        get(sb);
        expect(hints(sa, n)).toEqual([sb.username]);
        // grouped: no hint
        sameRoom._resetForTests();
        set(sa, { username: b, on: true });
        const k = mark();
        get(sa);
        expect(hints(sa, k)).toEqual([]);
    });

    test('a tournament room of more than 8 people gets no hint; 8 or fewer does', async () => {
        const big = names(9).map((n) => person(n, { ip: IP_HOME }));
        await tournamentOf(big);
        let m = mark();
        get(big[0]);
        expect(hints(big[0], m)).toEqual([]);
        const small = names(2).map((n) => person(`${n}s`, { ip: IP_HOME }));
        await tournamentOf(small);
        m = mark();
        get(small[0]);
        expect(hints(small[0], m)).toEqual([small[1].username]);
    });

    test('no payload and no log line carries an address or a bucket', () => {
        const socks = [person(names(2)[0], { ip: V6_HOME_A }), person(names(2)[1], { ip: V6_HOME_B })];
        const [x, y] = [person(`${names(1)[0]}v4a`, { ip: IP_HOME }), person(`${names(1)[0]}v4b`, { ip: IP_HOME })];
        lobbyOf([...socks, x, y]);
        get(socks[0]);
        get(x);
        set(x, { username: y.username, on: true });
        const wire = JSON.stringify(ctx.log.filter((l) => SAME_EVENTS.has(l.event)));
        const logged = JSON.stringify(logs.filter((l) => /same room/i.test(l.msg)));
        expect(ctx.log.filter((l) => l.event === 'voiceSameRoomHint').length).toBeGreaterThan(0);
        for (const text of [wire, logged]) {
            for (const bad of [IP_HOME, '2001:db8', '::/64', '203.0.113']) expect(text).not.toContain(bad);
        }
    });
});

// ==================== the sweep ====================

describe('the sweep', () => {
    test('runs every 10 s while a pair exists and stops with the last one', async () => {
        const [a, b] = names(2).map((n) => person(n));
        lobbyOf([a, b]);
        const before = jest.getTimerCount();
        set(a, { username: b.username, on: true });
        expect(jest.getTimerCount()).toBe(before + 1);
        set(a, { username: a.username, on: false });
        expect(jest.getTimerCount()).toBe(before);
    });
});
