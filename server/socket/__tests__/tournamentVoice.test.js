/**
 * Tournament voice (owner 2026-11-24: "in a tournament nobody had voice,
 * even with two humans at the same table"; server/voice/tournamentVoice.js,
 * docs/claude/voice.md "Tournament voice"), through real tournaments on the
 * handlers (stub io / sockets, fake timers, the in-memory DB):
 *   - a round's table: its connected human owners are announced to each
 *     other at seating (one voicePeerList / voicePeerJoined per pair, from
 *     the later seat), offers relay both ways; a 1-human table, a socket
 *     without a table cap, a cached web tab and a blocked pair get nothing;
 *     iOS that starts with a live mic (12 to "17") neither; a drop during
 *     the draw is a voicePeerLeft; a reconnect lists only table-capable,
 *     unblocked owners, and nobody during the seating's reveal hold (one
 *     list per pair)
 *   - the tournament room (tournament:<id>): members on the lobby screen
 *     with the cap tournamentVoice; join / leave / disconnect / reattach,
 *     seated at a round (out), back from a finished table (in), offers in
 *     the room and refused across tournaments, cancel / complete / the
 *     results window's end, at most maxRoom() (TOURNAMENT_VOICE_MAX,
 *     default 20, 2..20) with the rest waiting in line (the over-cap notice
 *     tournamentVoiceStatus to a socket with its cap), shipped iOS (casualSpectators
 *     without tournamentVoice) never listed, a socket whose membership a
 *     table rejoin on another tab took leaves the room
 */

const { createMemoryDb } = require('../../testUtils/memoryDb');

const mockDb = { current: null };
jest.mock('../../database', () => ({
    getUsersCollection: () => mockDb.current.users,
    getGameRecordsCollection: () => mockDb.current.gameRecords,
    getReportsCollection: () => mockDb.current.reports,
}));

const gameManager = require('../../game/GameManager');
const tournamentHandlers = require('../tournamentHandlers');
const reconnectHandlers = require('../reconnectHandlers');
const mainRoomHandlers = require('../mainRoomHandlers');
const gameLifecycle = require('../gameLifecycle');
const voice = require('../voiceHandlers');
const safety = require('../safetyHandlers');
const gameVoice = require('../../voice/gameVoice');
const tournamentVoice = require('../../voice/tournamentVoice');
const { rateLimiter } = require('../errorHandler');
const { Phase } = require('../../game/GamePhase');
const { gameLogger, socketLogger, authLogger, logger } = require('../../utils/logger');
const { newIo, kill, newUser, liveTables, advanceUntil } = require('../../testUtils/tournamentDriver');

// The caps each client sends (clientHello)
const WEB = ['avatarUrl', 'casualSpectators', 'playAgain', 'assist', 'tutorial', 'shoulderView', 'tournamentVoice'];
const OLD_WEB = ['avatarUrl', 'casualSpectators', 'playAgain', 'assist', 'tutorial', 'shoulderView'];
const IOS_SHIPPED = ['avatarUrl', 'casualSpectators', 'playAgain', 'assist', 'tutorial']; // 1.2.5 (39)
const IOS_LEGACY = ['avatarUrl']; // before 1.2.2 (12)
const IOS_LIVE_MIC = ['avatarUrl', 'casualSpectators', 'playAgain']; // 1.2.2 (12) to 1.2.3 (18): mic live at the start up to 17
const KINDS = {
    web: { client: 'web', caps: WEB },
    oldWeb: { client: 'web', caps: OLD_WEB },
    ios: { client: 'ios', caps: IOS_SHIPPED },
    iosLegacy: { client: 'ios', caps: IOS_LEGACY },
    iosNext: { client: 'ios', caps: [...IOS_SHIPPED, 'tournamentVoice'] },
    // the web from 2026-11-25: renders the over-cap notice
    webStatus: { client: 'web', caps: [...WEB, 'tournamentVoiceStatus'] },
    // the App Store's 1.2.2 (13): voice at every seat with the mic live
    ios13: { client: 'ios', build: '13', caps: IOS_LIVE_MIC },
    // TestFlight's "1.2.3 (17)" is build 16's code (mic live)
    ios17: { client: 'ios', build: '17', caps: IOS_LIVE_MIC },
    // 1.2.3 (18): the first muted start, still without `assist`
    ios18: { client: 'ios', build: '18', caps: IOS_LIVE_MIC },
};
const VOICE = new Set(['voicePeerList', 'voicePeerJoined', 'voicePeerLeft', 'voiceSettings', 'tournamentVoiceStatus']);
// SDP built from obviously fake parts (never secret-shaped)
const OFFER = { type: 'offer', sdp: ['v=0', 'o=- 1 2 IN IP4 127.0.0.1', 's=-', 't=0 0', 'm=audio 9 UDP/TLS/RTP/SAVPF 111', 'a=sendrecv', ''].join('\r\n') };

let seq = 0;
let made = 0;

beforeEach(() => {
    seq++;
    jest.useFakeTimers();
    mockDb.current = createMemoryDb({ users: [] });
    for (const l of [gameLogger, socketLogger, authLogger, logger]) for (const m of ['error', 'warn', 'info', 'debug']) jest.spyOn(l, m).mockImplementation(() => {});
    jest.spyOn(console, 'log').mockImplementation(() => {});
});

afterEach(() => {
    for (const id of Array.from(gameManager.games.keys())) gameManager.abortGame(id);
    for (const id of Array.from(gameManager.tournaments.keys())) gameManager.deleteTournament(id);
    tournamentHandlers._resetCleanupTimersForTests();
    rateLimiter.clearAll?.();
    jest.clearAllTimers();
    jest.useRealTimers();
    jest.restoreAllMocks();
});

/** A signed-in socket that said hello as `kind` (block list loaded). */
function member(ctx, name, kind = 'web', blocked = []) {
    const s = newUser(ctx.io, ctx.log, name);
    s.data.client = { client: KINDS[kind].client, version: '1', build: KINDS[kind].build ?? null, caps: KINDS[kind].caps };
    voice.rememberBlockList(s, blocked);
    s.username = name;
    return s;
}

/** A tournament made by `kinds[0]`'s socket, joined by the rest in order (not ready); blocks: index -> indexes it blocked. */
async function tournament(kinds, { io = null, blocks = {} } = {}) {
    const ctx = io ? { ...io } : newIo();
    const tag = `t${seq}x${++made}`;
    const names = kinds.map((k, i) => `p${i}_${tag}`);
    const sockets = kinds.map((k, i) => member(ctx, names[i], k, (blocks[i] || []).map((j) => names[j])));
    tournamentHandlers.createTournament(sockets[0], ctx.io);
    const t = gameManager.getPlayerTournament(sockets[0].id);
    for (const s of sockets.slice(1)) await tournamentHandlers.joinTournament(s, ctx.io, { tournamentId: t.tournamentId });
    return { ...ctx, t, sockets };
}

/** Voice events after `mark`, as [event, to, data]. */
// a private emit is io.to(sid) or socket.emit (self:<sid>): both are that socket
const voiceSince = (ctx, mark) => ctx.log.slice(mark).filter((l) => VOICE.has(l.event))
    .map((l) => [l.event, typeof l.to === 'string' ? l.to.replace(/^self:/, '') : l.to, l.data]);
const listsTo = (ctx, mark, sid) => voiceSince(ctx, mark).filter(([e, to]) => e === 'voicePeerList' && to === sid).map(([, , d]) => d.peers.map((p) => p.socketId));
const joinedTo = (ctx, mark, sid) => voiceSince(ctx, mark).filter(([e, to]) => e === 'voicePeerJoined' && to === sid).map(([, , d]) => d.socketId);
const statusTo = (ctx, mark, sid) => voiceSince(ctx, mark).filter(([e, to]) => e === 'tournamentVoiceStatus' && to === sid).map(([, , d]) => d);
const leftTo = (ctx, mark, sid) => voiceSince(ctx, mark).filter(([e, to]) => e === 'voicePeerLeft' && to === sid).map(([, , d]) => d.socketId);

/** Every pair announced after `mark`: "offerer>listed" from the lists, checked against voicePeerJoined. */
function pairsSince(ctx, mark) {
    const ev = voiceSince(ctx, mark);
    const pairs = [];
    for (const [e, to, d] of ev) {
        if (e !== 'voicePeerList') continue;
        for (const p of d.peers) pairs.push(`${to}>${p.socketId}`);
    }
    const joined = ev.filter(([e]) => e === 'voicePeerJoined').map(([, to, d]) => `${d.socketId}>${to}`);
    expect(joined.sort()).toEqual([...pairs].sort());
    return pairs;
}

/** An offer from `a` to `b` reaches b? */
function relays(ctx, a, b) {
    const mark = ctx.log.length;
    voice.voiceOffer(a, ctx.io, { targetSocketId: b.id, offer: OFFER });
    return ctx.log.slice(mark).some((l) => l.event === 'voiceOffer' && l.to === b.id && l.data.fromSocketId === a.id);
}

function readyAll(ctx) {
    for (const s of ctx.sockets) {
        if (gameManager.getPlayerTournament(s.id) === ctx.t) tournamentHandlers.tournamentReady(s, ctx.io);
    }
}

/** Begin round 1 and run until every table is seated and dealt. */
async function startRound1(ctx) {
    readyAll(ctx);
    const creator = ctx.sockets.find((s) => s.id === ctx.t.createdBy);
    const starting = tournamentHandlers.beginTournament(creator, ctx.io);
    await advanceUntil(() => liveTables(ctx.t).length > 0 &&
        liveTables(ctx.t).every((g) => [Phase.BIDDING, Phase.PLAYING].includes(g.stage)), 100, 120000);
    await starting;
    return liveTables(ctx.t);
}

const humansAt = (game) => game.seatList().filter((s) => s.ownerSocketId && s.controller === 'human').map((s) => s.ownerSocketId);
const sock = (ctx, sid) => ctx.sockets.find((s) => s.id === sid);
const roomIds = (t) => tournamentVoice.admitted(t).map((p) => p.socketId);

/** A new socket of `name` (a reload, another tab) that said hello as `kind`, block list loaded. */
function again(ctx, name, kind = 'web', blocked = []) {
    const s = member(ctx, name, kind, blocked);
    ctx.sockets.push(s);
    return s;
}

/** Round 1 begun, run until its tables are dealing the draw (seats not made yet). */
async function toDraw(ctx) {
    readyAll(ctx);
    const starting = tournamentHandlers.beginTournament(sock(ctx, ctx.t.createdBy), ctx.io);
    await advanceUntil(() => liveTables(ctx.t).length > 0 && liveTables(ctx.t).every((g) => g.stage === Phase.DRAWING), 50, 60000);
    return starting;
}

/** Run every table of `ctx` to its bidding (or play). */
const toBidding = (ctx, tables) => advanceUntil(() => tables.every((g) => [Phase.BIDDING, Phase.PLAYING].includes(g.stage)), 100, 120000);

// ==================== the table ====================

describe('a tournament table', () => {
    test('2 humans + 2 bots: one pairing at seating, from the later seat, offers relay both ways, no casual voice', async () => {
        const ctx = await tournament(['web', 'ios']);
        const mark = ctx.log.length;
        const [table] = await startRound1(ctx);
        const humans = humansAt(table);
        expect(humans).toHaveLength(2);
        // shipped iOS was never in the tournament room: nothing to leave there
        expect(voiceSince(ctx, mark).filter(([e]) => e === 'voicePeerLeft')).toEqual([]);
        const seatMark = ctx.log.findIndex((l, i) => i >= mark && l.event === 'positionUpdate');
        expect(seatMark).toBeGreaterThan(-1);
        // exactly one pair, announced after positionUpdate: the later owner in seat order lists the earlier
        expect(pairsSince(ctx, seatMark)).toEqual([`${humans[1]}>${humans[0]}`]);
        expect(pairsSince(ctx, mark)).toHaveLength(1);
        // never casual voice at a tournament table
        expect(voiceSince(ctx, mark).filter(([e]) => e === 'voiceSettings')).toEqual([]);
        expect(table.casualVoice).toBeUndefined();
        const [a, b] = humans.map((sid) => sock(ctx, sid));
        expect(gameVoice.voiceRoomOf(a.id)).toBe(`game:${table.gameId}`);
        expect(relays(ctx, b, a)).toBe(true);
        expect(relays(ctx, a, b)).toBe(true);
    });

    test('4 humans: every pair exactly once (6), each listed by the later seat', async () => {
        const ctx = await tournament(['web', 'web', 'ios', 'iosNext']);
        const mark = ctx.log.length;
        const [table] = await startRound1(ctx);
        const humans = humansAt(table);
        expect(humans).toHaveLength(4);
        const seatMark = ctx.log.findIndex((l, i) => i >= mark && l.event === 'positionUpdate');
        const pairs = pairsSince(ctx, seatMark);
        expect(pairs).toHaveLength(6);
        const expected = [];
        for (let i = 1; i < 4; i++) for (let j = 0; j < i; j++) expected.push(`${humans[i]}>${humans[j]}`);
        expect(pairs.sort()).toEqual(expected.sort());
        expect(listsTo(ctx, seatMark, humans[0])).toEqual([]);
        expect(listsTo(ctx, seatMark, humans[3])).toEqual([[humans[0], humans[1], humans[2]]]);
        for (const x of humans) for (const y of humans) if (x !== y) expect(relays(ctx, sock(ctx, x), sock(ctx, y))).toBe(true);
    });

    test('a 1-human table gets no voice event at all', async () => {
        const ctx = await tournament(['web']);
        const mark = ctx.log.length;
        await startRound1(ctx);
        expect(voiceSince(ctx, mark)).toEqual([]);
    });

    test('sockets without a table cap are never announced: iOS before 1.2.2 (12), a cached web tab', async () => {
        for (const other of ['iosLegacy', 'oldWeb']) {
            const ctx = await tournament(['web', other]);
            const mark = ctx.log.length;
            await startRound1(ctx);
            expect(voiceSince(ctx, mark).filter(([e]) => e !== 'voicePeerLeft')).toEqual([]);
            for (const id of Array.from(gameManager.games.keys())) gameManager.abortGame(id);
        }
        // shipped iOS (casualSpectators, not the web) is announced
        expect(tournamentVoice.tableCapable({ sockets: { sockets: new Map([['x', { data: { client: KINDS.ios } }]]) } }, 'x')).toBe(true);
    });

    test('a blocked pair is left out; the others at the table are still paired', async () => {
        // p0 blocked p1
        const ctx = await tournament(['web', 'web', 'web'], { blocks: { 0: [1] } });
        const [p0, p1, p2] = ctx.sockets;
        const mark = ctx.log.length;
        await startRound1(ctx);
        const pairs = pairsSince(ctx, ctx.log.findIndex((l, i) => i >= mark && l.event === 'positionUpdate'));
        const unordered = pairs.map((p) => p.split('>').sort().join('|'));
        expect(unordered).not.toContain([p0.id, p1.id].sort().join('|'));
        expect(unordered.sort()).toEqual([[p0.id, p2.id].sort().join('|'), [p1.id, p2.id].sort().join('|')].sort());
        expect(relays(ctx, p0, p1)).toBe(false);
    });

    test('a drop during the draw: voicePeerLeft to the other entrant, not announced at seating; the rejoin lists it as before', async () => {
        const ctx = await tournament(['web', 'web']);
        readyAll(ctx);
        const starting = tournamentHandlers.beginTournament(ctx.sockets[0], ctx.io);
        await advanceUntil(() => liveTables(ctx.t).length > 0 && liveTables(ctx.t)[0].stage === Phase.DRAWING, 50, 60000);
        const [table] = liveTables(ctx.t);
        const [a, b] = ctx.sockets;
        const mark = ctx.log.length;
        await kill(ctx.io, b);
        expect(leftTo(ctx, mark, a.id)).toContain(b.id);
        await advanceUntil(() => [Phase.BIDDING, Phase.PLAYING].includes(table.stage), 100, 120000);
        await starting;
        expect(voiceSince(ctx, mark).filter(([e]) => e === 'voicePeerList' || e === 'voicePeerJoined')).toEqual([]);
        // back on a new socket: the reconnect's owner list (seatLifecycle.announceOwnerVoice), unchanged
        const back = newUser(ctx.io, ctx.log, b.username);
        back.data.client = { client: 'web', version: '1', build: null, caps: WEB };
        voice.rememberBlockList(back, []);
        ctx.sockets.push(back);
        const m2 = ctx.log.length;
        await reconnectHandlers.rejoinGame(back, ctx.io, { gameId: table.gameId, username: b.username });
        expect(listsTo(ctx, m2, back.id)).toEqual([[a.id]]);
        expect(joinedTo(ctx, m2, a.id)).toEqual([back.id]);
        expect(relays(ctx, back, a)).toBe(true);
        // a member at a table is never in the tournament room
        expect(roomIds(ctx.t)).toEqual([]);
    });

    test('iOS that starts voice with the mic live (1.2.2 (12) to "1.2.3 (17)") is never announced; 1.2.3 (18) and `assist` builds are', async () => {
        for (const other of ['ios13', 'ios17']) {
            const ctx = await tournament(['web', other]);
            const mark = ctx.log.length;
            await startRound1(ctx);
            expect(voiceSince(ctx, mark).filter(([e]) => e !== 'voicePeerLeft')).toEqual([]);
            for (const id of Array.from(gameManager.games.keys())) gameManager.abortGame(id);
        }
        const ctx = await tournament(['web', 'ios18']);
        const mark = ctx.log.length;
        const [table] = await startRound1(ctx);
        expect(pairsSince(ctx, mark)).toHaveLength(1);
        expect(humansAt(table)).toHaveLength(2);
        const capable = (client) => tournamentVoice.tableCapable({ sockets: { sockets: new Map([['x', { data: { client } }]]) } }, 'x');
        expect(capable({ client: 'ios', build: '13', caps: IOS_LIVE_MIC })).toBe(false);
        expect(capable({ client: 'ios', build: null, caps: IOS_LIVE_MIC })).toBe(false);
        expect(capable({ client: 'ios', build: '18', caps: IOS_LIVE_MIC })).toBe(true);
        expect(capable({ client: 'ios', build: null, caps: IOS_SHIPPED })).toBe(true);
        expect(capable({ client: 'web', build: null, caps: IOS_SHIPPED })).toBe(false);
        // the User-Agent's build when the hello sent none
        expect(tournamentVoice.tableCapable({ sockets: { sockets: new Map([['x', { data: { appBuild: 18, client: { client: 'ios', build: null, caps: IOS_LIVE_MIC } } }]]) } }, 'x')).toBe(true);
    });

    test('a reconnect at the table lists neither a socket without a table cap nor a blocked table-mate, and a non-capable rejoiner lists nobody', async () => {
        // the web seat back: the cached web tab is not listed (nor told)
        let ctx = await tournament(['web', 'oldWeb']);
        let [a, old] = ctx.sockets;
        let [table] = await startRound1(ctx);
        await kill(ctx.io, a);
        let back = again(ctx, a.username);
        let mark = ctx.log.length;
        await reconnectHandlers.rejoinGame(back, ctx.io, { gameId: table.gameId, username: a.username });
        expect(table.seat(table.seatList().find((x) => x.ownerUsername === a.username).position).ownerSocketId).toBe(back.id);
        expect(voiceSince(ctx, mark).filter(([e]) => e === 'voicePeerList' || e === 'voicePeerJoined')).toEqual([]);
        for (const id of Array.from(gameManager.games.keys())) gameManager.abortGame(id);

        // the cached web tab back: it lists nobody, and the web seat is not told
        ctx = await tournament(['web', 'oldWeb']);
        [a, old] = ctx.sockets;
        [table] = await startRound1(ctx);
        await kill(ctx.io, old);
        back = again(ctx, old.username, 'oldWeb');
        mark = ctx.log.length;
        await reconnectHandlers.rejoinGame(back, ctx.io, { gameId: table.gameId, username: old.username });
        expect(voiceSince(ctx, mark).filter(([e]) => e === 'voicePeerList' || e === 'voicePeerJoined')).toEqual([]);
        for (const id of Array.from(gameManager.games.keys())) gameManager.abortGame(id);

        // a blocked pair (p0 blocked p1): p1 back is not listed p0, p0 not told
        ctx = await tournament(['web', 'web', 'web'], { blocks: { 0: [1] } });
        const [p0, p1, p2] = ctx.sockets;
        [table] = await startRound1(ctx);
        await kill(ctx.io, p1);
        back = again(ctx, p1.username);
        mark = ctx.log.length;
        await reconnectHandlers.rejoinGame(back, ctx.io, { gameId: table.gameId, username: p1.username });
        expect(listsTo(ctx, mark, back.id)).toEqual([[p2.id]]);
        expect(joinedTo(ctx, mark, p0.id)).toEqual([]);
        expect(joinedTo(ctx, mark, p2.id)).toEqual([back.id]);
        expect(relays(ctx, back, p2)).toBe(true);
    });

    test('a rejoin during the seating\'s reveal hold: the pair is announced once (one voicePeerList), whichever seat is earlier', async () => {
        const orders = new Set();
        for (let k = 0; k < 12 && orders.size < 2; k++) {
            const ctx = await tournament(['web', 'web']);
            const [a, b] = ctx.sockets;
            const starting = await toDraw(ctx);
            const [table] = liveTables(ctx.t);
            await kill(ctx.io, b);
            // the seats are made, positionUpdate not sent yet
            await advanceUntil(() => table.entrants === null, 10, 120000);
            expect(ctx.log.some((l) => l.event === 'positionUpdate' && l.to === `game:${table.gameId}`)).toBe(false);
            const back = again(ctx, b.username);
            const mark = ctx.log.length;
            await reconnectHandlers.rejoinGame(back, ctx.io, { gameId: table.gameId, username: b.username });
            expect(table.seatList().some((x) => x.ownerSocketId === back.id)).toBe(true);
            // nobody listed during the hold
            expect(voiceSince(ctx, mark).filter(([e]) => e === 'voicePeerList' || e === 'voicePeerJoined')).toEqual([]);
            await toBidding(ctx, [table]);
            await starting;
            const pairs = pairsSince(ctx, mark);
            expect(pairs).toHaveLength(1);
            const [offerer, listed] = pairs[0].split('>');
            expect([offerer, listed].sort()).toEqual([a.id, back.id].sort());
            // the later seat offers
            const posOf = (sid) => table.seatList().find((x) => x.ownerSocketId === sid).position;
            expect(posOf(offerer)).toBeGreaterThan(posOf(listed));
            orders.add(offerer === back.id ? 'rejoiner later' : 'rejoiner earlier');
            expect(relays(ctx, back, a)).toBe(true);
            for (const id of Array.from(gameManager.games.keys())) gameManager.abortGame(id);
        }
        expect(orders).toEqual(new Set(['rejoiner later', 'rejoiner earlier']));
    }, 60000);
});

// ==================== the tournament room ====================

describe('the tournament room', () => {
    test('join: each newcomer lists the members before it; offers relay in the room; leave and disconnect tell the rest', async () => {
        const ctx = await tournament(['web', 'web', 'web']);
        const [a, b, c] = ctx.sockets;
        // the creator was alone; b listed a; c listed a and b
        expect(listsTo(ctx, 0, a.id)).toEqual([]);
        expect(listsTo(ctx, 0, b.id)).toEqual([[a.id]]);
        expect(listsTo(ctx, 0, c.id)).toEqual([[a.id, b.id]]);
        expect(joinedTo(ctx, 0, a.id)).toEqual([b.id, c.id]);
        expect(pairsSince(ctx, 0)).toHaveLength(3);
        expect(gameVoice.voiceRoomOf(a.id)).toBe(`tournament:${ctx.t.tournamentId}`);
        expect(relays(ctx, c, a)).toBe(true);
        expect(relays(ctx, a, b)).toBe(true);

        let mark = ctx.log.length;
        await tournamentHandlers.leaveTournament(c, ctx.io);
        expect(leftTo(ctx, mark, a.id)).toEqual([c.id]);
        expect(leftTo(ctx, mark, b.id)).toEqual([c.id]);
        expect(gameVoice.voiceRoomOf(c.id)).toBeNull();
        expect(relays(ctx, a, c)).toBe(false);

        mark = ctx.log.length;
        await kill(ctx.io, b);
        expect(leftTo(ctx, mark, a.id)).toEqual([b.id]);
        expect(roomIds(ctx.t)).toEqual([a.id]);
    });

    test('shipped iOS (casualSpectators, no tournamentVoice) and old web tabs are never listed in the room; offers to them are refused', async () => {
        const ctx = await tournament(['web', 'ios', 'oldWeb', 'iosLegacy', 'web']);
        const [a, ios, old, legacy, e] = ctx.sockets;
        const listed = voiceSince(ctx, 0).flatMap(([ev, to, d]) => (ev === 'voicePeerList' ? [to, ...d.peers.map((p) => p.socketId)] : ev === 'voicePeerJoined' ? [to, d.socketId] : []));
        for (const s of [ios, old, legacy]) expect(listed).not.toContain(s.id);
        expect(listsTo(ctx, 0, e.id)).toEqual([[a.id]]);
        expect(relays(ctx, a, ios)).toBe(false);
        expect(gameVoice.voiceRoomOf(ios.id)).toBeNull();
        expect(roomIds(ctx.t)).toEqual([a.id, e.id]);
    });

    test('a returnToTournament from the lobby lists the member again; another tournament\'s members are not peers', async () => {
        const one = await tournament(['web', 'web']);
        const two = await tournament(['web', 'web'], { io: { io: one.io, log: one.log } });
        const [a, b] = one.sockets;
        const mark = one.log.length;
        tournamentHandlers.returnToTournament(b, one.io, {});
        expect(listsTo(one, mark, b.id)).toEqual([[a.id]]);
        expect(joinedTo(one, mark, a.id)).toEqual([b.id]);
        expect(leftTo(one, mark, a.id)).toEqual([]);
        expect(relays(one, a, two.sockets[0])).toBe(false);
        expect(relays(two, two.sockets[1], two.sockets[0])).toBe(true);
    });

    test('at most 20 in the room by default (the ceiling): the 21st waits unlisted and is admitted when one leaves', async () => {
        expect(tournamentVoice.maxRoom()).toBe(20);
        const ctx = await tournament(Array(21).fill('web'));
        const s = ctx.sockets;
        expect(roomIds(ctx.t)).toEqual(s.slice(0, 20).map((x) => x.id));
        expect(pairsSince(ctx, 0)).toHaveLength(190);
        expect(listsTo(ctx, 0, s[20].id)).toEqual([]);
        expect(joinedTo(ctx, 0, s[0].id)).not.toContain(s[20].id);
        expect(relays(ctx, s[20], s[0])).toBe(false);
        // no cap tournamentVoiceStatus: no notice (it waits silently, as before)
        expect(statusTo(ctx, 0, s[20].id)).toEqual([]);
        const mark = ctx.log.length;
        await tournamentHandlers.leaveTournament(s[3], ctx.io);
        expect(leftTo(ctx, mark, s[0].id)).toEqual([s[3].id]);
        expect(listsTo(ctx, mark, s[20].id)).toEqual([s.slice(0, 20).filter((_, i) => i !== 3).map((x) => x.id)]);
        expect(relays(ctx, s[20], s[0])).toBe(true);
        expect(statusTo(ctx, mark, s[20].id)).toEqual([]);
    });

    describe('the room cap as a setting (env TOURNAMENT_VOICE_MAX)', () => {
        const saved = process.env.TOURNAMENT_VOICE_MAX;
        afterEach(() => {
            if (saved === undefined) delete process.env.TOURNAMENT_VOICE_MAX;
            else process.env.TOURNAMENT_VOICE_MAX = saved;
        });

        test('maxRoom: default 20 (the ceiling), clamped to 2..20, anything but a whole number is the default', () => {
            const m = (v) => tournamentVoice.maxRoom(v === undefined ? {} : { TOURNAMENT_VOICE_MAX: v });
            expect(m(undefined)).toBe(20);
            expect(tournamentVoice.MAX_ROOM_DEFAULT).toBe(20);
            expect(tournamentVoice.MAX_ROOM_DEFAULT).toBe(tournamentVoice.MAX_ROOM_MAX);
            expect([tournamentVoice.MAX_ROOM_MIN, tournamentVoice.MAX_ROOM_MAX]).toEqual([2, 20]);
            expect(m('12')).toBe(12);
            expect(m(' 12 ')).toBe(12);
            expect(m('20')).toBe(20);
            expect(m('21')).toBe(20);
            expect(m('500')).toBe(20);
            expect(m('1')).toBe(2);
            expect(m('0')).toBe(2);
            // the env can still lower it
            expect(m('8')).toBe(8);
            for (const bad of ['', ' ', 'twelve', '12abc', '-3', '9.5', '1e3']) expect(m(bad)).toBe(20);
            // read at call time
            process.env.TOURNAMENT_VOICE_MAX = '12';
            expect(tournamentVoice.maxRoom()).toBe(12);
        });

        test('at 12: the first 12 are one mesh (66 pairs, each once), the 13th waits unlisted with the notice and is let in when one leaves', async () => {
            process.env.TOURNAMENT_VOICE_MAX = '12';
            const ctx = await tournament(Array(14).fill('webStatus'));
            const s = ctx.sockets;
            expect(roomIds(ctx.t)).toEqual(s.slice(0, 12).map((x) => x.id));
            // every admitted pair announced exactly once, from the later one
            const pairs = pairsSince(ctx, 0);
            expect(pairs).toHaveLength(66);
            expect(new Set(pairs).size).toBe(66);
            for (const w of [s[12], s[13]]) {
                expect(listsTo(ctx, 0, w.id)).toEqual([]);
                expect(statusTo(ctx, 0, w.id)).toEqual([{ admitted: false, cap: 12 }]);
                expect(relays(ctx, w, s[0])).toBe(false);
            }
            // an admitted member is told it is in, once, on entry (clears a note a client carried over)
            for (const a of s.slice(0, 12)) expect(statusTo(ctx, 0, a.id)).toEqual([{ admitted: true, cap: 12 }]);
            const mark = ctx.log.length;
            await tournamentHandlers.leaveTournament(s[5], ctx.io);
            expect(statusTo(ctx, mark, s[12].id)).toEqual([{ admitted: true, cap: 12 }]);
            expect(listsTo(ctx, mark, s[12].id)).toEqual([s.slice(0, 12).filter((_, i) => i !== 5).map((x) => x.id)]);
            expect(relays(ctx, s[12], s[0])).toBe(true);
            // the next in line still waits, and is not told again
            expect(statusTo(ctx, mark, s[13].id)).toEqual([]);
            expect(roomIds(ctx.t)).toHaveLength(12);
        });

        test('a member who waited, dropped and came back on a new socket into a room with space is told it is in (no stale "Voice is full")', async () => {
            process.env.TOURNAMENT_VOICE_MAX = '2';
            const ctx = await tournament(['webStatus', 'webStatus', 'webStatus']);
            const [a, b, w] = ctx.sockets;
            expect(statusTo(ctx, 0, w.id)).toEqual([{ admitted: false, cap: 2 }]);
            const mark = ctx.log.length;
            // w's socket goes (in the lobby phase a leave), a leaves, and w's username comes back on a new socket
            await kill(ctx.io, w);
            await tournamentHandlers.leaveTournament(a, ctx.io);
            const back = again(ctx, w.username, 'webStatus');
            await tournamentHandlers.joinTournament(back, ctx.io, { tournamentId: ctx.t.tournamentId });
            expect(roomIds(ctx.t)).toEqual([b.id, back.id]);
            expect(statusTo(ctx, mark, back.id)).toEqual([{ admitted: true, cap: 2 }]);
        });

        test('at 20 (the ceiling): 190 pairs; a member waiting in line whose lobby is drawn again is told again', async () => {
            process.env.TOURNAMENT_VOICE_MAX = '99';
            const ctx = await tournament(Array(21).fill('webStatus'));
            const s = ctx.sockets;
            expect(roomIds(ctx.t)).toEqual(s.slice(0, 20).map((x) => x.id));
            expect(pairsSince(ctx, 0)).toHaveLength(190);
            expect(statusTo(ctx, 0, s[20].id)).toEqual([{ admitted: false, cap: 20 }]);
            const mark = ctx.log.length;
            tournamentHandlers.returnToTournament(s[20], ctx.io, {});
            expect(statusTo(ctx, mark, s[20].id)).toEqual([{ admitted: false, cap: 20 }]);
            expect(listsTo(ctx, mark, s[20].id)).toEqual([]);
        });

        test('at the floor of 2, a waiting member without the cap gets no notice while one with it does', async () => {
            process.env.TOURNAMENT_VOICE_MAX = '2';
            const ctx = await tournament(['web', 'web', 'web', 'webStatus']);
            const s = ctx.sockets;
            expect(roomIds(ctx.t)).toEqual([s[0].id, s[1].id]);
            expect(statusTo(ctx, 0, s[2].id)).toEqual([]);
            expect(statusTo(ctx, 0, s[3].id)).toEqual([{ admitted: false, cap: 2 }]);
            // s[2] is first in line: let in without a notice (no cap); s[3] still waits
            const mark = ctx.log.length;
            await tournamentHandlers.leaveTournament(s[0], ctx.io);
            expect(roomIds(ctx.t)).toEqual([s[1].id, s[2].id]);
            expect(statusTo(ctx, mark, s[2].id)).toEqual([]);
            expect(statusTo(ctx, mark, s[3].id)).toEqual([]);
        });
    });

    test('a newer socket of the same user (the old one half-open) takes its place in a full room', async () => {
        const ctx = await tournament(Array(21).fill('web'));
        const s = ctx.sockets;
        const back = newUser(ctx.io, ctx.log, s[2].username);
        back.data.client = { client: 'web', version: '1', build: null, caps: WEB };
        voice.rememberBlockList(back, []);
        const mark = ctx.log.length;
        await tournamentHandlers.joinTournament(back, ctx.io, { tournamentId: ctx.t.tournamentId });
        expect(roomIds(ctx.t)).toEqual([s[0].id, s[1].id, back.id].concat(s.slice(3, 20).map((x) => x.id)));
        expect(leftTo(ctx, mark, s[0].id)).toEqual([s[2].id]);
        expect(listsTo(ctx, mark, back.id)).toEqual([s.slice(0, 20).filter((_, i) => i !== 2).map((x) => x.id)]);
        // the one waiting still waits
        expect(listsTo(ctx, mark, s[20].id)).toEqual([]);
        expect(relays(ctx, s[2], s[0])).toBe(false);
    });

    test('a blocked pair in the room is never listed (both ways) and a block ends their call', async () => {
        const ctx = await tournament(['web', 'web', 'web'], { blocks: { 2: [0] } });
        const [a, b, c] = ctx.sockets;
        expect(listsTo(ctx, 0, c.id)).toEqual([[b.id]]);
        expect(relays(ctx, a, c)).toBe(false);
        // b blocks a: their room call ends
        const mark = ctx.log.length;
        await safety.blockUser(b, ctx.io, { username: a.username });
        expect(leftTo(ctx, mark, a.id)).toContain(b.id);
        expect(leftTo(ctx, mark, b.id)).toContain(a.id);
    });

    test('a round moves the seated out of the room (voicePeerLeft both ways), a finished table\'s members come back by returnToTournament while the others play', async () => {
        // 5 members: tables of 3 and 2
        const ctx = await tournament(Array(5).fill('web'));
        const mark = ctx.log.length;
        const tables = await startRound1(ctx);
        expect(tables).toHaveLength(2);
        expect(roomIds(ctx.t)).toEqual([]);
        // every room pair was told both ways
        for (const x of ctx.sockets) {
            expect(leftTo(ctx, mark, x.id).sort()).toEqual(ctx.sockets.filter((y) => y !== x).map((y) => y.id).sort());
        }
        const small = tables.find((g) => humansAt(g).length === 2);
        const big = tables.find((g) => g !== small);
        const [h1, h2] = humansAt(small).map((sid) => sock(ctx, sid));
        await gameLifecycle.abortGame(ctx.io, small, 'test');
        expect(ctx.t.phase).toBe('round_active');
        // not in the room until the client is back on the lobby screen
        expect(gameVoice.voiceRoomOf(h1.id)).toBeNull();
        const m2 = ctx.log.length;
        tournamentHandlers.returnToTournament(h1, ctx.io, {});
        tournamentHandlers.returnToTournament(h2, ctx.io, {});
        expect(listsTo(ctx, m2, h1.id)).toEqual([]);
        expect(listsTo(ctx, m2, h2.id)).toEqual([[h1.id]]);
        expect(relays(ctx, h2, h1)).toBe(true);
        // the members still playing are no peers of the room
        const player = sock(ctx, humansAt(big)[0]);
        expect(relays(ctx, h1, player)).toBe(false);
        expect(gameVoice.voiceRoomOf(player.id)).toBe(`game:${big.gameId}`);
        // spectating a table takes h1 out; returning puts it back
        const m3 = ctx.log.length;
        tournamentHandlers.spectateTournamentGame(h1, ctx.io, { gameId: big.gameId });
        expect(leftTo(ctx, m3, h2.id)).toEqual([h1.id]);
        tournamentHandlers.returnToTournament(h1, ctx.io, {});
        expect(listsTo(ctx, m3, h1.id)).toEqual([[h2.id]]);
    });

    test('a member back on a new socket between rounds (a reattach) replaces its old entry', async () => {
        const ctx = await tournament(['web', 'web']);
        const [a, b] = ctx.sockets;
        const [table] = await startRound1(ctx);
        await gameLifecycle.abortGame(ctx.io, table, 'test');
        expect(ctx.t.phase).toBe('between_rounds');
        tournamentHandlers.returnToTournament(a, ctx.io, {});
        tournamentHandlers.returnToTournament(b, ctx.io, {});
        let mark = ctx.log.length;
        await kill(ctx.io, b);
        expect(leftTo(ctx, mark, a.id)).toEqual([b.id]);
        const back = newUser(ctx.io, ctx.log, b.username);
        back.data.client = { client: 'web', version: '1', build: null, caps: WEB };
        voice.rememberBlockList(back, []);
        mark = ctx.log.length;
        await tournamentHandlers.joinTournament(back, ctx.io, { tournamentId: ctx.t.tournamentId });
        expect(listsTo(ctx, mark, back.id)).toEqual([[a.id]]);
        expect(roomIds(ctx.t)).toEqual([a.id, back.id]);
    });

    test('joinMainRoom leaves the room; cancel closes it for everyone', async () => {
        const ctx = await tournament(['web', 'web', 'web']);
        const [a, b, c] = ctx.sockets;
        let mark = ctx.log.length;
        mainRoomHandlers.joinMainRoom(c, ctx.io);
        expect(leftTo(ctx, mark, a.id)).toEqual([c.id]);
        mark = ctx.log.length;
        await tournamentHandlers.cancelTournament(a, ctx.io);
        expect(leftTo(ctx, mark, a.id)).toEqual([b.id]);
        expect(leftTo(ctx, mark, b.id)).toEqual([a.id]);
        expect(gameVoice.voiceRoomOf(a.id)).toBeNull();
        expect(relays(ctx, a, b)).toBe(false);
    });

    test('complete: no newcomers; the members already in keep the room until the results window ends', async () => {
        // 5 members, one round: tables of 3 and 2
        const ctx = await tournament(Array(5).fill('web'));
        ctx.t.totalRounds = 1;
        const tables = await startRound1(ctx);
        const small = tables.find((g) => humansAt(g).length === 2);
        const big = tables.find((g) => g !== small);
        const smallHumans = humansAt(small).map((sid) => sock(ctx, sid));
        const bigHumans = humansAt(big).map((sid) => sock(ctx, sid));
        await gameLifecycle.abortGame(ctx.io, small, 'test');
        for (const s of smallHumans) tournamentHandlers.returnToTournament(s, ctx.io, {});
        expect(roomIds(ctx.t)).toEqual(smallHumans.map((s) => s.id));
        let mark = ctx.log.length;
        await gameLifecycle.abortGame(ctx.io, big, 'test');
        expect(ctx.t.phase).toBe('complete');
        expect(leftTo(ctx, mark, smallHumans[0].id)).toEqual([]);
        tournamentHandlers.returnToTournament(bigHumans[0], ctx.io, {});
        expect(listsTo(ctx, mark, bigHumans[0].id)).toEqual([]);
        expect(roomIds(ctx.t)).toEqual(smallHumans.map((s) => s.id));
        expect(relays(ctx, smallHumans[0], smallHumans[1])).toBe(true);
        // the results window: open past its 10 minutes while members are in
        // it, and closed for everyone after 2 hours
        await jest.advanceTimersByTimeAsync(60 * 60 * 1000);
        expect(gameManager.getTournamentById(ctx.t.tournamentId)).toBe(ctx.t);
        expect(relays(ctx, smallHumans[0], smallHumans[1])).toBe(true);
        mark = ctx.log.length;
        await jest.advanceTimersByTimeAsync(60 * 60 * 1000 + 1000);
        expect(gameManager.getTournamentById(ctx.t.tournamentId)).toBeNull();
        expect(leftTo(ctx, mark, smallHumans[0].id)).toEqual([smallHumans[1].id]);
        expect(leftTo(ctx, mark, smallHumans[1].id)).toEqual([smallHumans[0].id]);
        expect(gameVoice.voiceRoomOf(smallHumans[0].id)).toBeNull();
    });

    test('a rejoin at the table on another tab takes the membership: that user\'s socket in the room leaves it', async () => {
        // 5 members: tables of 3 and 2 humans
        const ctx = await tournament(Array(5).fill('web'));
        const starting = await toDraw(ctx);
        const tables = liveTables(ctx.t);
        const humansIn = (g) => ctx.sockets.filter((s) => g.entrants?.has(s.id));
        const big = tables.find((g) => humansIn(g).length === 3);
        const small = tables.find((g) => g !== big);
        const c = humansIn(big)[0];
        // c drops during the draw; its new tab lands on the tournament lobby (in the room)
        await kill(ctx.io, c);
        const c2 = again(ctx, c.username);
        await tournamentHandlers.joinTournament(c2, ctx.io, { tournamentId: ctx.t.tournamentId });
        await toBidding(ctx, tables);
        await starting;
        expect(roomIds(ctx.t)).toEqual([c2.id]);
        // the small table ends: its members come back and are paired with c2
        const smallHumans = humansAt(small).map((sid) => sock(ctx, sid));
        await gameLifecycle.abortGame(ctx.io, small, 'test');
        for (const s of smallHumans) tournamentHandlers.returnToTournament(s, ctx.io, {});
        expect(roomIds(ctx.t)).toEqual([c2.id, ...smallHumans.map((s) => s.id)]);
        // another tab of c rejoins c's seat: the membership moves to c3
        const c3 = again(ctx, c.username);
        const mark = ctx.log.length;
        await reconnectHandlers.rejoinGame(c3, ctx.io, { gameId: big.gameId, username: c.username });
        expect(big.seatList().find((x) => x.ownerUsername === c.username).ownerSocketId).toBe(c3.id);
        expect(gameManager.playerTournaments.get(c2.id)).toBeUndefined();
        // c2 is out of the room, both ways told
        expect(roomIds(ctx.t)).toEqual(smallHumans.map((s) => s.id));
        for (const s of smallHumans) expect(leftTo(ctx, mark, s.id)).toEqual([c2.id]);
        expect(leftTo(ctx, mark, c2.id).sort()).toEqual(smallHumans.map((s) => s.id).sort());
        // a member entering again lists only the room's real members
        const m2 = ctx.log.length;
        tournamentHandlers.returnToTournament(smallHumans[1], ctx.io, {});
        expect(listsTo(ctx, m2, smallHumans[1].id)).toEqual([[smallHumans[0].id]]);
    }, 60000);

    test('the room gets TURN like any voice room (a voice peer), a member who is alone too', async () => {
        const ctx = await tournament(['web', 'ios']);
        expect(gameVoice.voiceRoomOf(ctx.sockets[0].id)).toBe(`tournament:${ctx.t.tournamentId}`);
        expect(gameVoice.voiceRoomOf(ctx.sockets[1].id)).toBeNull();
    });
});
