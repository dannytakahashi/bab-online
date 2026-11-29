/**
 * The four badges of 2026-11-28 through the real handlers (lobby, draw,
 * bids, cards, /help, /tutorial, the end of the game, the stats chain and
 * the award): Teacher's Pet, Contrarian, Faultless and Graduate.
 *
 *  - a 4-human game: seat 1 bids 0 every hand (never a fault): Faultless;
 *    seat 2 asks ?help twice on its first bid and bids the suggestion:
 *    Teacher's Pet (one counted use); seat 3 asks /help on a card choice
 *    and plays another card: Contrarian; seat 4 asks off its turn (no
 *    suggestion), then on its turn, and goes /lazy: its bot's bid earns
 *    nothing, and the bot's turn costs it Faultless. Every seat: Faultless
 *    exactly when its faults (playerStats.setsCaused) are 0 and no bot
 *    played for it
 *  - the bid clock's timeout bid after /help earns neither help badge
 *  - a game with two native bots and two tutorial players: the one who
 *    keeps it on to the end graduates (in a bot game: the one exception),
 *    the one who turns it off mid-game does not, and neither gets any
 *    other badge there
 *  - a tutorial turned off and on again on a bot's turn (no move of the
 *    seat's own while off) still loses Graduate (review 2026-11-28)
 */

const { createMemoryDb } = require('../../testUtils/memoryDb');

const mockDb = { current: null };
jest.mock('../../database', () => ({
    getUsersCollection: () => mockDb.current.users,
    getGameRecordsCollection: () => mockDb.current.gameRecords,
    getReportsCollection: () => mockDb.current.reports,
}));

jest.setTimeout(180000);

const gameManager = require('../../game/GameManager');
const gameHandlers = require('../gameHandlers');
const chatHandlers = require('../chatHandlers');
const lobbyHandlers = require('../lobbyHandlers');
const mainRoomHandlers = require('../mainRoomHandlers');
const clientInfo = require('../clientInfo');
const assistHandlers = require('../assistHandlers');
const rateLimiter = require('../rateLimiter');
const pacing = require('../../game/pacing');
const profile = require('../profileHandlers');
const { Phase } = require('../../game/GamePhase');
const { legalCards, legalBids, mulberry32 } = require('../../testUtils/gameDriver');
const { world } = require('../../testUtils/contractScenarios');
const { advanceUntil } = require('../../testUtils/tournamentDriver');
const { gameLogger, socketLogger, authLogger, logger } = require('../../utils/logger');

const realRandom = Math.random;
let errorLog;

beforeEach(() => {
    jest.useFakeTimers();
    mockDb.current = createMemoryDb({ users: [] });
    assistHandlers._resetForTests();
    errorLog = [];
    for (const l of [gameLogger, socketLogger, authLogger, logger]) {
        jest.spyOn(l, 'error').mockImplementation((msg, meta) => errorLog.push({ msg, meta }));
        for (const m of ['info', 'debug', 'warn']) jest.spyOn(l, m).mockImplementation(() => {});
    }
    jest.spyOn(console, 'log').mockImplementation(() => {});
    jest.spyOn(console, 'warn').mockImplementation(() => {});
});

afterEach(() => {
    delete process.env.BID_CLOCK;
    for (const sid of new Set([...rateLimiter.requests.keys()].map((k) => k.split(':')[0]))) rateLimiter.clearSocket(sid);
    for (const id of Array.from(gameManager.games.keys())) gameManager.abortGame(id);
    for (const id of Array.from(gameManager.lobbies.keys())) gameManager.lobbies.delete(id);
    gameManager.spectatorGames.clear();
    jest.clearAllTimers();
    jest.useRealTimers();
    jest.restoreAllMocks();
    Math.random = realRandom;
});
afterAll(() => rateLimiter.shutdown());

const CAPS = { client: 'web', version: '1.0.0', caps: ['assist', 'tutorial', 'badges'] };
const flush = () => jest.advanceTimersByTimeAsync(1);
const FOUR = ['teachers-pet', 'contrarian', 'faultless', 'graduate'];

/** A real casual game through the lobby (`bots` native bots from Add Bot), at its first open bid turn. */
async function lobbyGame(tag, { seed = 5, bots = 0 } = {}) {
    Math.random = mulberry32(seed);
    const w = world(tag);
    const names = ['ann', 'bob', 'cat', 'dan'].slice(0, 4 - bots).map((n) => `${tag}_${n}`);
    for (const n of names) mockDb.current.users._insert({ username: n, profilePic: 7 });
    const socks = names.map((n, i) => w.user(`${tag}-h${i}`, n));
    for (const s of socks) clientInfo.handle(s, w.io, CAPS);
    mainRoomHandlers.createLobby(socks[0], w.io, { name: `${tag} table` });
    const lobbyId = gameManager.getPlayerLobby(socks[0].id).id;
    for (const s of socks.slice(1)) mainRoomHandlers.joinLobby(s, w.io, { lobbyId });
    for (let i = 0; i < bots; i++) await lobbyHandlers.addBot(socks[0], w.io);
    for (const s of socks) lobbyHandlers.playerReady(s, w.io);
    await jest.advanceTimersByTimeAsync(pacing().LOBBY_START_MS);
    const game = gameManager.getPlayerGame(socks[0].id);
    await jest.advanceTimersByTimeAsync(pacing().PREDRAW_COUNTDOWN_MS);
    for (const s of socks) gameHandlers.draw(s, w.io, { num: 0 });
    await advanceUntil(() => game.stage === Phase.BIDDING && !game.resume, 100);
    await flush();
    const owner = (pos) => w.sockets.get(game.seat(pos).ownerSocketId);
    const say = (pos, message) => {
        rateLimiter.clearSocket(owner(pos).id);
        chatHandlers.chatMessage(owner(pos), w.io, { message });
    };
    const myTurn = (pos) => game.acceptsTurnInput() && !game.resume && game.currentTurn === pos && game.seat(pos).controller === 'human';
    const bid = (pos, value) => gameHandlers.playerBid(owner(pos), w.io, { bid: value });
    const play = (pos, card) => gameHandlers.playCard(owner(pos), w.io, { card });
    /** The default move: a bid of 1 (else the lowest number), or the first legal card. */
    const move = async (pos) => {
        if (game.stage === Phase.BIDDING) {
            const bids = legalBids(game);
            await bid(pos, bids.includes('1') ? '1' : bids.find((b) => /^\d+$/.test(b)));
        } else {
            await play(pos, legalCards(game, owner(pos).id)[0]);
        }
    };
    const userDoc = (n) => mockDb.current.users.docs.find((d) => d.username === n);
    return { w, game, socks, owner, say, myTurn, bid, play, move, userDoc };
}

const sg = (game, pos) => game.badgeTrack.byPos[pos].sg;
const awardedTo = (t, sid) => t.w.log.filter((l) => l.event === 'badgesAwarded' && (l.to === sid || l.to === `self:${sid}`)).map((l) => l.data.badges.map((b) => b.id));

test('a 4-human game: Faultless, Teacher\'s Pet, Contrarian; off-turn /help and a bot-made bid after /help earn nothing', async () => {
    const t = await lobbyGame('bh', { seed: 11 });
    const { game } = t;
    const done = { pet: false, contra: false, dHelp: false, dOff: false };
    let guard = 0;
    while (!game.isTerminal() && guard++ < 20000) {
        // seat 4 asks off its turn once: the status line, no suggestion
        if (!done.dOff && game.acceptsTurnInput() && game.currentTurn !== 4) {
            t.say(4, '?help');
            expect(sg(game, 4)).toBeNull();
            done.dOff = true;
        }
        // seat 4 back from its one bot turn
        if (done.dHelp && game.seat(4).controller === 'lazyBot' && game.currentTurn !== 4) t.say(4, '/active');
        const pos = game.currentTurn;
        if (!t.myTurn(pos)) {
            await jest.advanceTimersByTimeAsync(250);
            continue;
        }
        if (pos === 1 && game.stage === Phase.BIDDING) {
            await t.bid(1, '0');
        } else if (pos === 2 && !done.pet && game.stage === Phase.BIDDING) {
            t.say(2, '?help');
            const first = sg(game, 2);
            expect(first).toMatchObject({ key: game.turnKey(), bid: expect.any(String) });
            // asked again on the same decision: the latest suggestion (the same answer, not counted again)
            t.say(2, '/help');
            expect(sg(game, 2)).toEqual(first);
            expect(game.assist[2].help).toBe(1);
            await t.bid(2, first.bid);
            done.pet = true;
            expect(game.badgeTrack.byPos[2]).toMatchObject({ pet: 1, contra: 0, sg: null });
        } else if (pos === 3 && !done.contra && game.stage === Phase.PLAYING && legalCards(game, t.owner(3).id).length > 1) {
            t.say(3, '/help');
            const s = sg(game, 3);
            expect(s.card).toBeDefined();
            const other = legalCards(game, t.owner(3).id).find((c) => c.suit !== s.card.suit || c.rank !== s.card.rank);
            await t.play(3, other);
            done.contra = true;
            expect(game.badgeTrack.byPos[3]).toMatchObject({ pet: 0, contra: 1, sg: null });
        } else if (pos === 4 && !done.dHelp && game.stage === Phase.BIDDING) {
            t.say(4, '/help');
            expect(sg(game, 4)).not.toBeNull();
            // a bot takes the decision over: not the human's move
            t.say(4, '/lazy');
            done.dHelp = true;
            await advanceUntil(() => game.playerBids[3] != null, 100);
            expect(game.badgeTrack.byPos[4]).toMatchObject({ pet: 0, contra: 0, sg: null, bot: 1 });
        } else {
            await t.move(pos);
        }
        await flush();
    }
    expect(game.stage).toBe(Phase.ENDED);
    expect(done).toEqual({ pet: true, contra: true, dHelp: true, dOff: true });
    expect(game.seat(4).controller).toBe('human');

    const record = profile.buildGameEndRecord(game);
    expect(record.statsDeltas.bucket).toBe('stats');
    expect(game.handStats.totalHands).toBe(13);
    expect(game.badgeTrack.byPos[1].mv).toBeGreaterThanOrEqual(13 + 91);
    // what this game adds to each seat's lifetime counts (5 of one earn its badge)
    const sd = record.statsDeltas;
    const COUNTED = { 'teachers-pet': 'helpTaken', contrarian: 'helpIgnored', faultless: 'faultless' };
    const mine = (pos) => Object.entries(COUNTED).filter(([, key]) => sd[key]?.[pos] === 1).map(([id]) => id);
    for (const pos of [1, 2, 3, 4]) expect((sd.badges?.[pos] || []).filter((id) => FOUR.includes(id))).toEqual([]);
    const faults = [1, 2, 3, 4].map((p) => game.playerStats[p].setsCaused);
    expect(faults[0]).toBe(0);
    // at least one seat was at fault (the negative case is real), and the rule is exactly "no fault, no bot turn"
    expect(faults.some((n) => n > 0)).toBe(true);
    for (const pos of [1, 2, 3, 4]) expect(mine(pos).includes('faultless')).toBe(faults[pos - 1] === 0 && pos !== 4);
    expect(mine(1)).toContain('faultless');
    expect(mine(2)).toContain('teachers-pet');
    expect(mine(3)).toContain('contrarian');
    expect(mine(4)).toEqual([]);
    expect(mine(2)).not.toContain('contrarian');
    expect(mine(3)).not.toContain('teachers-pet');

    // the stats chain counted them: at 1 of 5 nothing is awarded and nobody is told
    await jest.advanceTimersByTimeAsync(1000);
    const doc = (pos) => t.userDoc(game.seat(pos).ownerUsername);
    for (const pos of [1, 2, 3, 4]) {
        expect((doc(pos).badges || []).map((b) => b.id).filter((id) => FOUR.includes(id))).toEqual([]);
        for (const [id, key] of Object.entries(COUNTED)) expect(doc(pos).badgeProgress?.[key] || 0).toBe(mine(pos).includes(id) ? 1 : 0);
        expect(awardedTo(t, t.owner(pos).id).flat().filter((id) => FOUR.includes(id))).toEqual([]);
    }
    expect(errorLog).toEqual([]);
});

test('the bid clock\'s timeout bid after /help earns neither help badge', async () => {
    const t = await lobbyGame('bc', { seed: 3 });
    const { game } = t;
    const pos = game.currentTurn;
    t.say(pos, '/help');
    expect(sg(game, pos)).not.toBeNull();
    // the clock bids 0 for the seat (BID_CLOCK on: 10 s + 30 s)
    await advanceUntil(() => game.playerBids[pos - 1] != null, 400);
    expect(game.playerBids[pos - 1]).toBe('0');
    expect(game.badgeTrack.byPos[pos]).toMatchObject({ pet: 0, contra: 0, sg: null, bot: 0, hb: 1 });
});

test('a bot game with the tutorial: kept on to the end graduates, turned off mid-game does not; nothing else in a bot game', async () => {
    const t = await lobbyGame('bg', { seed: 21, bots: 2 });
    const { game } = t;
    const [ann, bob] = t.socks.map((s) => game.seatByOwnerSocket(s.id));
    t.say(ann, '/tutorial on');
    t.say(bob, '/tutorial on');
    expect(game.assist[ann].tutorial && game.assist[bob].tutorial).toBe(true);
    let guard = 0;
    while (!game.isTerminal() && guard++ < 20000) {
        // bob turns it off in the 2-card hand (the 6th)
        if (game.currentHand === 2 && game.assist[bob].tutorial) t.say(bob, '/tutorial off');
        const pos = game.currentTurn;
        if (t.myTurn(pos) && (pos === ann || pos === bob)) {
            if (game.stage === Phase.BIDDING && pos === ann) await t.bid(ann, legalBids(game).includes('0') ? '0' : '1');
            else await t.move(pos);
            await flush();
        } else {
            await jest.advanceTimersByTimeAsync(250);
        }
    }
    expect(game.stage).toBe(Phase.ENDED);
    expect(game.assist[ann].tutorial).toBe(true);
    expect(game.assist[bob].tutorial).toBe(false);

    const record = profile.buildGameEndRecord(game);
    expect(record.statsDeltas.bucket).toBe('botStats');
    expect(game.handStats.totalHands).toBe(13);
    expect(game.badgeTrack.byPos[ann]).toMatchObject({ untut: 0, bot: 0 });
    expect(game.badgeTrack.byPos[bob]).toMatchObject({ untut: 1 });
    // only Graduate, whatever else the game would have earned in a human game
    expect(record.statsDeltas.badges).toEqual({ [ann]: ['graduate'] });
    await jest.advanceTimersByTimeAsync(1000);
    expect((t.userDoc(game.seat(ann).ownerUsername).badges || []).map((b) => b.id)).toEqual(['graduate']);
    expect(t.userDoc(game.seat(bob).ownerUsername).badges || []).toEqual([]);
    expect(awardedTo(t, t.owner(ann).id)).toEqual([['graduate']]);
    expect(errorLog).toEqual([]);
});

test('a /tutorial off and back on between the seat\'s own moves (no move of its own while off) still loses Graduate', async () => {
    const t = await lobbyGame('bt', { seed: 21, bots: 2 });
    const { game } = t;
    const [ann, bob] = t.socks.map((s) => game.seatByOwnerSocket(s.id));
    t.say(ann, '/tutorial on');
    t.say(bob, '/tutorial on');
    let toggled = false;
    let guard = 0;
    while (!game.isTerminal() && guard++ < 20000) {
        const pos = game.currentTurn;
        // in hand 3, on a bot's turn: ann goes off, then on again
        if (!toggled && game.currentHand >= 3 && game.acceptsTurnInput() && pos !== ann && pos !== bob) {
            const before = game.badgeTrack.byPos[ann].mv;
            t.say(ann, '/tutorial off');
            expect(game.assist[ann].tutorial).toBe(false);
            t.say(ann, '/tutorial on');
            expect(game.assist[ann].tutorial).toBe(true);
            expect(game.badgeTrack.byPos[ann].mv).toBe(before);
            toggled = true;
        }
        if (t.myTurn(pos) && (pos === ann || pos === bob)) {
            await t.move(pos);
            await flush();
        } else {
            await jest.advanceTimersByTimeAsync(250);
        }
    }
    expect(toggled).toBe(true);
    expect(game.stage).toBe(Phase.ENDED);
    expect(game.assist[ann].tutorial && game.assist[bob].tutorial).toBe(true);
    expect(game.badgeTrack.byPos[ann].untut).toBe(1);
    expect(game.badgeTrack.byPos[bob].untut).toBe(0);
    const record = profile.buildGameEndRecord(game);
    expect(record.statsDeltas.badges).toEqual({ [bob]: ['graduate'] });
    expect(errorLog).toEqual([]);
});
